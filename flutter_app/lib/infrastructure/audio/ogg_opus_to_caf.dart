import 'dart:io';
import 'dart:typed_data';

/// Exception thrown when an input byte stream is not a valid single-stream
/// Ogg Opus file supported by [remuxOggOpusToCaf].
class OggOpusFormatException implements Exception {
  final String message;

  const OggOpusFormatException(this.message);

  @override
  String toString() => 'OggOpusFormatException: $message';
}

/// Validates that [bytes] is a well-formed, single-bitstream Ogg Opus file
/// compatible with [remuxOggOpusToCaf].
///
/// Throws [OggOpusFormatException] if the stream is corrupt, truncated,
/// chained, or contains unsupported Opus headers or packets.
void validateOggOpus(Uint8List bytes) {
  _parseOggOpus(bytes, collectPackets: false);
}

/// Reads [inputPath] and validates it with [validateOggOpus].
void validateOggOpusFile(String inputPath) {
  final bytes = File(inputPath).readAsBytesSync();
  validateOggOpus(bytes);
}

/// Losslessly remuxes a single-stream Ogg Opus byte buffer into a
/// spec-compliant Core Audio Format v1 (`.caf`) container with a complete
/// `pakt` seek table and zero audio re-encoding.
///
/// Throws [OggOpusFormatException] on invalid or unsupported input.
Uint8List remuxOggOpusToCaf(Uint8List bytes) {
  final parsed = _parseOggOpus(bytes, collectPackets: true);
  return _buildCaf(parsed);
}

/// Remuxes an Ogg Opus file at [inputPath] into a CAF file at [outputPath].
void remuxOggOpusFileToCaf(String inputPath, String outputPath) {
  final inputBytes = File(inputPath).readAsBytesSync();
  final cafBytes = remuxOggOpusToCaf(inputBytes);
  final outFile = File(outputPath);
  outFile.writeAsBytesSync(cafBytes, flush: true);
}

/// RFC 6716 §3.1 Table 2: frame duration in 48 kHz samples for TOC config 0..31.
const List<int> _tocConfigFrameSamples48k = <int>[
  // SILK-only NB (10, 20, 40, 60 ms)
  480, 960, 1920, 2880,
  // SILK-only MB (10, 20, 40, 60 ms)
  480, 960, 1920, 2880,
  // SILK-only WB (10, 20, 40, 60 ms)
  480, 960, 1920, 2880,
  // Hybrid SWB (10, 20 ms)
  480, 960,
  // Hybrid FB (10, 20 ms)
  480, 960,
  // CELT-only NB (2.5, 5, 10, 20 ms)
  120, 240, 480, 960,
  // CELT-only WB (2.5, 5, 10, 20 ms)
  120, 240, 480, 960,
  // CELT-only SWB (2.5, 5, 10, 20 ms)
  120, 240, 480, 960,
  // CELT-only FB (2.5, 5, 10, 20 ms)
  120, 240, 480, 960,
];

const int _maxOpusPacketSamples48k = 5760; // 120 ms @ 48 kHz (RFC 6716 §3.2.5)

const int _oggHeaderFlagContinued = 0x01;
const int _oggHeaderFlagBos = 0x02;
const int _oggHeaderFlagEos = 0x04;

const int _cafChannelLayoutMono = 0x00640001; // kAudioChannelLayoutTag_Mono
const int _cafChannelLayoutStereo = 0x00650002; // kAudioChannelLayoutTag_Stereo

/// Precomputed CRC-32 table for Ogg (polynomial 0x04C11DB7, non-reflected).
final Uint32List _oggCrcTable = _buildOggCrcTable();

Uint32List _buildOggCrcTable() {
  final table = Uint32List(256);
  for (var i = 0; i < 256; i++) {
    var r = i << 24;
    for (var j = 0; j < 8; j++) {
      if ((r & 0x80000000) != 0) {
        r = ((r << 1) ^ 0x04C11DB7) & 0xFFFFFFFF;
      } else {
        r = (r << 1) & 0xFFFFFFFF;
      }
    }
    table[i] = r;
  }
  return table;
}

int _computeOggPageCrc(Uint8List bytes, int pageOffset, int pageLength) {
  var crc = 0;
  final end = pageOffset + pageLength;
  final crcStart = pageOffset + 22;
  final crcEnd = pageOffset + 26;
  for (var i = pageOffset; i < end; i++) {
    final b = (i >= crcStart && i < crcEnd) ? 0 : bytes[i];
    crc = ((crc << 8) ^ _oggCrcTable[((crc >> 24) ^ b) & 0xFF]) & 0xFFFFFFFF;
  }
  return crc;
}

class _ParsedOggOpus {
  final int channelCount;
  final int preSkip;
  final int constantFramesPerPacket; // 0 if variable
  final int packetCount;
  final int validFrames;
  final int remainderFrames;
  final int totalAudioBytes;
  final List<int> packetLengths;
  final List<int> packetFrames; // Empty if constantFramesPerPacket != 0
  final List<Uint8List> packetDataChunks;

  const _ParsedOggOpus({
    required this.channelCount,
    required this.preSkip,
    required this.constantFramesPerPacket,
    required this.packetCount,
    required this.validFrames,
    required this.remainderFrames,
    required this.totalAudioBytes,
    required this.packetLengths,
    required this.packetFrames,
    required this.packetDataChunks,
  });
}

_ParsedOggOpus _parseOggOpus(Uint8List bytes, {required bool collectPackets}) {
  if (bytes.isEmpty) {
    throw const OggOpusFormatException('Empty input');
  }

  final data = ByteData.sublistView(bytes);
  var offset = 0;
  var pageIndex = 0;
  var expectedSerial = 0;
  var sawEos = false;
  var lastAudioGranule = -1;

  // Packet reassembly state.
  var pendingPacketBuilder = BytesBuilder(copy: false);
  var hasPendingPacket = false;

  // Header state.
  var packetIndex = 0;
  var channelCount = 0;
  var preSkip = 0;

  // Audio packet state.
  var packetCount = 0;
  var totalDecodedFrames = 0;
  var totalAudioBytes = 0;
  var firstPacketFrames = 0;
  var hasVariableFrames = false;
  final packetLengths = <int>[];
  final packetFramesList = <int>[];
  final packetDataChunks = <Uint8List>[];

  // Track the first byte(s) of the pending packet for TOC parsing when
  // collectPackets is false.
  var pendingFirstByte = 0;
  var pendingSecondByte = 0;
  var pendingLength = 0;

  void finishPacket(Uint8List? fullPacket, int packetLen, int b0, int b1) {
    if (packetIndex == 0) {
      final header = fullPacket!;
      if (header.length < 19 || !_matchesAscii(header, 0, 'OpusHead')) {
        throw const OggOpusFormatException('Invalid or missing OpusHead');
      }
      final version = header[8];
      if (version != 1) {
        throw OggOpusFormatException('Unsupported OpusHead version: $version');
      }
      channelCount = header[9];
      if (channelCount != 1 && channelCount != 2) {
        throw OggOpusFormatException(
          'Unsupported channel count: $channelCount (only mono/stereo supported)',
        );
      }
      final headData = ByteData.sublistView(header);
      preSkip = headData.getUint16(10, Endian.little);
      final outputGain = headData.getInt16(16, Endian.little);
      if (outputGain != 0) {
        throw OggOpusFormatException(
          'Unsupported non-zero OpusHead output_gain: $outputGain',
        );
      }
      final channelMappingFamily = header[18];
      if (channelMappingFamily != 0) {
        throw OggOpusFormatException(
          'Unsupported channel mapping family: $channelMappingFamily',
        );
      }
    } else if (packetIndex == 1) {
      final tags = fullPacket!;
      if (tags.length < 8 || !_matchesAscii(tags, 0, 'OpusTags')) {
        throw const OggOpusFormatException('Invalid or missing OpusTags');
      }
    } else {
      if (packetLen == 0) {
        throw const OggOpusFormatException('Empty Opus audio packet');
      }
      final frames = _computeOpusPacketFrames48k(b0, b1, packetLen);
      totalDecodedFrames += frames;
      totalAudioBytes += packetLen;

      if (packetCount == 0) {
        firstPacketFrames = frames;
      } else if (!hasVariableFrames && frames != firstPacketFrames) {
        hasVariableFrames = true;
      }
      packetCount++;

      if (collectPackets) {
        packetLengths.add(packetLen);
        packetFramesList.add(frames);
        packetDataChunks.add(fullPacket!);
      }
    }
    packetIndex++;
  }

  while (offset < bytes.length) {
    if (sawEos) {
      throw const OggOpusFormatException(
        'Trailing bytes or chained bitstream after EOS page',
      );
    }
    if (offset + 27 > bytes.length) {
      throw const OggOpusFormatException('Truncated Ogg page header');
    }
    if (!_matchesAscii(bytes, offset, 'OggS')) {
      throw OggOpusFormatException('Missing OggS capture pattern at $offset');
    }
    final version = bytes[offset + 4];
    if (version != 0) {
      throw OggOpusFormatException('Unsupported Ogg page version: $version');
    }

    final headerType = bytes[offset + 5];
    final granulePosition = data.getInt64(offset + 6, Endian.little);
    final bitstreamSerial = data.getUint32(offset + 14, Endian.little);
    final pageSequence = data.getUint32(offset + 18, Endian.little);
    final storedCrc = data.getUint32(offset + 22, Endian.little);
    final pageSegments = bytes[offset + 26];

    final headerSize = 27 + pageSegments;
    if (offset + headerSize > bytes.length) {
      throw const OggOpusFormatException('Truncated Ogg lacing table');
    }

    var bodySize = 0;
    for (var i = 0; i < pageSegments; i++) {
      bodySize += bytes[offset + 27 + i];
    }
    final pageSize = headerSize + bodySize;
    if (offset + pageSize > bytes.length) {
      throw const OggOpusFormatException('Truncated Ogg page body');
    }

    final computedCrc = _computeOggPageCrc(bytes, offset, pageSize);
    if (computedCrc != storedCrc) {
      throw OggOpusFormatException(
        'Ogg CRC mismatch on page $pageIndex '
        '(expected 0x${storedCrc.toRadixString(16)}, '
        'got 0x${computedCrc.toRadixString(16)})',
      );
    }

    final isContinued = (headerType & _oggHeaderFlagContinued) != 0;
    final isBos = (headerType & _oggHeaderFlagBos) != 0;
    final isEos = (headerType & _oggHeaderFlagEos) != 0;

    if (pageIndex == 0) {
      if (!isBos) {
        throw const OggOpusFormatException('First Ogg page missing BOS flag');
      }
      if (isContinued) {
        throw const OggOpusFormatException(
          'First Ogg page cannot have continued flag',
        );
      }
      expectedSerial = bitstreamSerial;
    } else {
      if (isBos) {
        throw const OggOpusFormatException(
          'Unexpected second BOS page (chained bitstream not supported)',
        );
      }
      if (bitstreamSerial != expectedSerial) {
        throw const OggOpusFormatException(
          'Mismatched bitstream serial number (multiplexed/chained stream)',
        );
      }
      if (isContinued != hasPendingPacket) {
        throw OggOpusFormatException(
          'Invalid continued-packet flag on page $pageIndex',
        );
      }
    }

    if (pageSequence != pageIndex) {
      throw OggOpusFormatException(
        'Unexpected Ogg page sequence $pageSequence (expected $pageIndex)',
      );
    }

    var bodyOffset = offset + headerSize;
    final packetCountBeforePage = packetCount;
    for (var i = 0; i < pageSegments; i++) {
      final segLen = bytes[offset + 27 + i];
      final segEnd = bodyOffset + segLen;
      final needBytes = collectPackets || packetIndex < 2;

      if (needBytes) {
        if (!hasPendingPacket && segLen < 255) {
          // Fast path: whole packet resides in a single segment.
          final slice = Uint8List.sublistView(bytes, bodyOffset, segEnd);
          final b0 = slice.isNotEmpty ? slice[0] : 0;
          final b1 = slice.length > 1 ? slice[1] : 0;
          finishPacket(slice, segLen, b0, b1);
        } else {
          if (segLen > 0) {
            pendingPacketBuilder.add(
              Uint8List.sublistView(bytes, bodyOffset, segEnd),
            );
          }
          hasPendingPacket = true;
          if (segLen < 255) {
            final full = pendingPacketBuilder.takeBytes();
            pendingPacketBuilder = BytesBuilder(copy: false);
            hasPendingPacket = false;
            final b0 = full.isNotEmpty ? full[0] : 0;
            final b1 = full.length > 1 ? full[1] : 0;
            finishPacket(full, full.length, b0, b1);
          }
        }
      } else {
        if (!hasPendingPacket) {
          pendingLength = 0;
          pendingFirstByte = 0;
          pendingSecondByte = 0;
        }
        if (segLen > 0) {
          if (pendingLength == 0) {
            pendingFirstByte = bytes[bodyOffset];
            if (segLen > 1) {
              pendingSecondByte = bytes[bodyOffset + 1];
            }
          } else if (pendingLength == 1) {
            pendingSecondByte = bytes[bodyOffset];
          }
          pendingLength += segLen;
        }
        hasPendingPacket = true;
        if (segLen < 255) {
          final len = pendingLength;
          final b0 = pendingFirstByte;
          final b1 = pendingSecondByte;
          hasPendingPacket = false;
          pendingLength = 0;
          finishPacket(null, len, b0, b1);
        }
      }

      bodyOffset = segEnd;
    }

    // Track last non--1 granule position belonging to a page that completed
    // at least one audio packet.
    final completedAudioOnPage = packetCount > packetCountBeforePage;
    if (completedAudioOnPage && granulePosition != -1) {
      if (granulePosition < 0) {
        throw const OggOpusFormatException('Invalid negative granule position');
      }
      lastAudioGranule = granulePosition;
    }

    if (isEos) {
      sawEos = true;
    }

    offset += pageSize;
    pageIndex++;
  }

  if (!sawEos) {
    throw const OggOpusFormatException('Truncated Ogg stream (missing EOS)');
  }
  if (hasPendingPacket) {
    throw const OggOpusFormatException(
      'Truncated Ogg stream (incomplete trailing packet)',
    );
  }
  if (packetIndex < 2) {
    throw const OggOpusFormatException('Missing OpusHead or OpusTags header');
  }
  if (packetCount == 0) {
    throw const OggOpusFormatException('Ogg Opus stream contains no audio');
  }
  if (lastAudioGranule < 0) {
    throw const OggOpusFormatException(
      'Missing final audio granule position',
    );
  }
  if (totalDecodedFrames < preSkip) {
    throw const OggOpusFormatException(
      'OpusHead pre_skip exceeds total decoded samples',
    );
  }

  final maxValid = totalDecodedFrames - preSkip;
  final rawValid = lastAudioGranule - preSkip;
  final validFrames = rawValid < 0
      ? 0
      : (rawValid > maxValid ? maxValid : rawValid);
  if (validFrames <= 0) {
    throw const OggOpusFormatException(
      'Ogg Opus stream contains zero valid frames after pre_skip',
    );
  }
  final remainderFrames = maxValid - validFrames;

  return _ParsedOggOpus(
    channelCount: channelCount,
    preSkip: preSkip,
    constantFramesPerPacket: hasVariableFrames ? 0 : firstPacketFrames,
    packetCount: packetCount,
    validFrames: validFrames,
    remainderFrames: remainderFrames,
    totalAudioBytes: totalAudioBytes,
    packetLengths: packetLengths,
    packetFrames: hasVariableFrames ? packetFramesList : const <int>[],
    packetDataChunks: packetDataChunks,
  );
}

int _computeOpusPacketFrames48k(int toc, int secondByte, int packetLength) {
  final config = (toc >> 3) & 0x1F;
  final frameSamples = _tocConfigFrameSamples48k[config];
  final code = toc & 0x03;
  final int frameCount;
  switch (code) {
    case 0:
      frameCount = 1;
      break;
    case 1:
    case 2:
      frameCount = 2;
      break;
    default: // code == 3
      if (packetLength < 2) {
        throw const OggOpusFormatException(
          'Truncated Opus code-3 packet (missing frame count byte)',
        );
      }
      frameCount = secondByte & 0x3F;
      if (frameCount < 1 || frameCount > 48) {
        throw OggOpusFormatException(
          'Invalid Opus code-3 frame count: $frameCount',
        );
      }
      break;
  }
  final total = frameSamples * frameCount;
  if (total > _maxOpusPacketSamples48k) {
    throw OggOpusFormatException(
      'Opus packet duration exceeds 120 ms limit ($total samples)',
    );
  }
  return total;
}

bool _matchesAscii(Uint8List bytes, int offset, String ascii) {
  if (offset + ascii.length > bytes.length) return false;
  for (var i = 0; i < ascii.length; i++) {
    if (bytes[offset + i] != ascii.codeUnitAt(i)) return false;
  }
  return true;
}

Uint8List _buildCaf(_ParsedOggOpus parsed) {
  // Encode 'pakt' base-128 big-endian varint entries.
  final paktVarints = BytesBuilder(copy: false);
  final isConstant = parsed.constantFramesPerPacket != 0;
  for (var i = 0; i < parsed.packetCount; i++) {
    _writeCafVarInt(paktVarints, parsed.packetLengths[i]);
    if (!isConstant) {
      _writeCafVarInt(paktVarints, parsed.packetFrames[i]);
    }
  }
  final varintBytes = paktVarints.takeBytes();

  // Chunk sizes (payload only, excluding 12-byte chunk header).
  const descPayloadSize = 32;
  const chanPayloadSize = 12;
  final paktPayloadSize = 24 + varintBytes.length;
  final dataPayloadSize = 4 + parsed.totalAudioBytes;

  final totalSize =
      8 + // CAF file header
      (12 + descPayloadSize) +
      (12 + chanPayloadSize) +
      (12 + paktPayloadSize) +
      (12 + dataPayloadSize);

  final out = Uint8List(totalSize);
  final bd = ByteData.sublistView(out);
  var pos = 0;

  // CAF File Header: 'caff', version=1, flags=0.
  _writeFourCC(out, pos, 'caff');
  pos += 4;
  bd.setUint16(pos, 1, Endian.big);
  pos += 2;
  bd.setUint16(pos, 0, Endian.big);
  pos += 2;

  // 'desc' chunk.
  _writeFourCC(out, pos, 'desc');
  pos += 4;
  bd.setInt64(pos, descPayloadSize, Endian.big);
  pos += 8;
  bd.setFloat64(pos, 48000.0, Endian.big); // mSampleRate
  pos += 8;
  _writeFourCC(out, pos, 'opus'); // mFormatID
  pos += 4;
  bd.setUint32(pos, 0, Endian.big); // mFormatFlags
  pos += 4;
  bd.setUint32(pos, 0, Endian.big); // mBytesPerPacket (VBR)
  pos += 4;
  bd.setUint32(pos, parsed.constantFramesPerPacket, Endian.big); // mFramesPerPacket
  pos += 4;
  bd.setUint32(pos, parsed.channelCount, Endian.big); // mChannelsPerFrame
  pos += 4;
  bd.setUint32(pos, 0, Endian.big); // mBitsPerChannel
  pos += 4;

  // 'chan' chunk.
  _writeFourCC(out, pos, 'chan');
  pos += 4;
  bd.setInt64(pos, chanPayloadSize, Endian.big);
  pos += 8;
  bd.setUint32(
    pos,
    parsed.channelCount == 1 ? _cafChannelLayoutMono : _cafChannelLayoutStereo,
    Endian.big,
  ); // mChannelLayoutTag
  pos += 4;
  bd.setUint32(pos, 0, Endian.big); // mChannelBitmap
  pos += 4;
  bd.setUint32(pos, 0, Endian.big); // mNumberChannelDescriptions
  pos += 4;

  // 'pakt' chunk.
  _writeFourCC(out, pos, 'pakt');
  pos += 4;
  bd.setInt64(pos, paktPayloadSize, Endian.big);
  pos += 8;
  bd.setInt64(pos, parsed.packetCount, Endian.big); // mNumberPackets
  pos += 8;
  bd.setInt64(pos, parsed.validFrames, Endian.big); // mNumberValidFrames
  pos += 8;
  bd.setInt32(pos, parsed.preSkip, Endian.big); // mPrimingFrames
  pos += 4;
  bd.setInt32(pos, parsed.remainderFrames, Endian.big); // mRemainderFrames
  pos += 4;
  out.setRange(pos, pos + varintBytes.length, varintBytes);
  pos += varintBytes.length;

  // 'data' chunk.
  _writeFourCC(out, pos, 'data');
  pos += 4;
  bd.setInt64(pos, dataPayloadSize, Endian.big);
  pos += 8;
  bd.setUint32(pos, 0, Endian.big); // mEditCount
  pos += 4;
  for (final chunk in parsed.packetDataChunks) {
    out.setRange(pos, pos + chunk.length, chunk);
    pos += chunk.length;
  }

  return out;
}

void _writeFourCC(Uint8List out, int offset, String tag) {
  for (var i = 0; i < 4; i++) {
    out[offset + i] = tag.codeUnitAt(i);
  }
}

void _writeCafVarInt(BytesBuilder builder, int value) {
  if (value < 0) {
    throw OggOpusFormatException('Negative CAF varint value: $value');
  }
  if (value < 0x80) {
    builder.addByte(value);
    return;
  }
  // Base-128 big-endian encoding: highest groups have MSB set, last has MSB clear.
  final tmp = <int>[];
  var v = value;
  tmp.add(v & 0x7F);
  v >>= 7;
  while (v > 0) {
    tmp.add((v & 0x7F) | 0x80);
    v >>= 7;
  }
  for (var i = tmp.length - 1; i >= 0; i--) {
    builder.addByte(tmp[i]);
  }
}
