import 'dart:convert';
import 'dart:typed_data';

import 'package:bsb/infrastructure/audio/ogg_opus_to_caf.dart';
import 'package:flutter_test/flutter_test.dart';

/// Test helper: builds a single Ogg page with valid CRC-32.
Uint8List _buildOggPage({
  required int headerType,
  required int granulePosition,
  required int serial,
  required int sequence,
  required List<int> lacing,
  required Uint8List body,
}) {
  final headerSize = 27 + lacing.length;
  final page = Uint8List(headerSize + body.length);
  final bd = ByteData.sublistView(page);

  // 'OggS'
  page.setRange(0, 4, ascii.encode('OggS'));
  page[4] = 0; // version
  page[5] = headerType;
  bd.setInt64(6, granulePosition, Endian.little);
  bd.setUint32(14, serial, Endian.little);
  bd.setUint32(18, sequence, Endian.little);
  bd.setUint32(22, 0, Endian.little); // CRC placeholder
  page[26] = lacing.length;
  for (var i = 0; i < lacing.length; i++) {
    page[27 + i] = lacing[i];
  }
  page.setRange(headerSize, headerSize + body.length, body);

  final crc = _oggCrc(page);
  bd.setUint32(22, crc, Endian.little);
  return page;
}

int _oggCrc(Uint8List bytes) {
  var crc = 0;
  for (final b in bytes) {
    crc ^= (b << 24);
    for (var j = 0; j < 8; j++) {
      if ((crc & 0x80000000) != 0) {
        crc = ((crc << 1) ^ 0x04C11DB7) & 0xFFFFFFFF;
      } else {
        crc = (crc << 1) & 0xFFFFFFFF;
      }
    }
  }
  return crc;
}

List<int> _lacingForPacket(int length) {
  final segs = <int>[];
  var rem = length;
  while (rem >= 255) {
    segs.add(255);
    rem -= 255;
  }
  segs.add(rem);
  return segs;
}

Uint8List _opusHead({
  int version = 1,
  int channels = 1,
  int preSkip = 312,
  int inputSampleRate = 24000,
  int outputGain = 0,
  int mappingFamily = 0,
}) {
  final out = Uint8List(19);
  final bd = ByteData.sublistView(out);
  out.setRange(0, 8, ascii.encode('OpusHead'));
  out[8] = version;
  out[9] = channels;
  bd.setUint16(10, preSkip, Endian.little);
  bd.setUint32(12, inputSampleRate, Endian.little);
  bd.setInt16(16, outputGain, Endian.little);
  out[18] = mappingFamily;
  return out;
}

Uint8List _opusTags({String vendor = 'test'}) {
  final vendorBytes = utf8.encode(vendor);
  final out = Uint8List(8 + 4 + vendorBytes.length + 4);
  final bd = ByteData.sublistView(out);
  out.setRange(0, 8, ascii.encode('OpusTags'));
  bd.setUint32(8, vendorBytes.length, Endian.little);
  out.setRange(12, 12 + vendorBytes.length, vendorBytes);
  bd.setUint32(12 + vendorBytes.length, 0, Endian.little);
  return out;
}

/// Builds a synthetic Opus packet with given TOC config (0..31), code (0..3),
/// and payload length.
Uint8List _fakeOpusPacket({
  int config = 13, // Hybrid SWB 20 ms -> 960 samples
  int code = 0, // 1 frame
  int? code3FrameCount,
  int length = 40,
  int fillByte = 0xAA,
}) {
  final out = Uint8List(length);
  out.fillRange(0, length, fillByte);
  out[0] = ((config & 0x1F) << 3) | (code & 0x03);
  if (code == 3 && length >= 2) {
    out[1] = (code3FrameCount ?? 1) & 0x3F;
  }
  return out;
}

Uint8List _buildOggOpus({
  int serial = 0x12345678,
  int channels = 1,
  int preSkip = 312,
  int? granulePosition,
  required List<Uint8List> audioPackets,
}) {
  final pages = BytesBuilder(copy: false);
  final head = _opusHead(channels: channels, preSkip: preSkip);
  pages.add(
    _buildOggPage(
      headerType: 0x02, // BOS
      granulePosition: 0,
      serial: serial,
      sequence: 0,
      lacing: _lacingForPacket(head.length),
      body: head,
    ),
  );

  final tags = _opusTags();
  pages.add(
    _buildOggPage(
      headerType: 0x00,
      granulePosition: 0,
      serial: serial,
      sequence: 1,
      lacing: _lacingForPacket(tags.length),
      body: tags,
    ),
  );

  final audioLacing = <int>[];
  final audioBody = BytesBuilder(copy: false);
  for (final pkt in audioPackets) {
    audioLacing.addAll(_lacingForPacket(pkt.length));
    audioBody.add(pkt);
  }
  final finalGranule = granulePosition ?? (audioPackets.length * 960);
  pages.add(
    _buildOggPage(
      headerType: 0x04, // EOS
      granulePosition: finalGranule,
      serial: serial,
      sequence: 2,
      lacing: audioLacing,
      body: audioBody.takeBytes(),
    ),
  );

  return pages.takeBytes();
}

int _readVarInt(Uint8List bytes, List<int> cursor) {
  var value = 0;
  while (true) {
    final b = bytes[cursor[0]++];
    value = (value << 7) | (b & 0x7F);
    if ((b & 0x80) == 0) return value;
  }
}

void main() {
  group('remuxOggOpusToCaf', () {
    test('produces valid CAF header, desc, chan, pakt, data for mono 20ms', () {
      final pkt1 = _fakeOpusPacket(length: 40, fillByte: 0x11);
      final pkt2 = _fakeOpusPacket(length: 55, fillByte: 0x22);
      final pkt3 = _fakeOpusPacket(length: 30, fillByte: 0x33);
      // 3 packets * 960 = 2880 samples; preSkip = 312; valid = 2200 -> remainder = 368
      final ogg = _buildOggOpus(
        channels: 1,
        preSkip: 312,
        granulePosition: 312 + 2200,
        audioPackets: [pkt1, pkt2, pkt3],
      );

      final caf = remuxOggOpusToCaf(ogg);
      final bd = ByteData.sublistView(caf);

      // File header
      expect(ascii.decode(caf.sublist(0, 4)), 'caff');
      expect(bd.getUint16(4, Endian.big), 1);
      expect(bd.getUint16(6, Endian.big), 0);

      // 'desc'
      expect(ascii.decode(caf.sublist(8, 12)), 'desc');
      expect(bd.getInt64(12, Endian.big), 32);
      expect(bd.getFloat64(20, Endian.big), 48000.0);
      expect(ascii.decode(caf.sublist(28, 32)), 'opus');
      expect(bd.getUint32(32, Endian.big), 0); // flags
      expect(bd.getUint32(36, Endian.big), 0); // bytesPerPacket
      expect(bd.getUint32(40, Endian.big), 960); // constant framesPerPacket
      expect(bd.getUint32(44, Endian.big), 1); // mono
      expect(bd.getUint32(48, Endian.big), 0); // bitsPerChannel

      // 'chan'
      expect(ascii.decode(caf.sublist(52, 56)), 'chan');
      expect(bd.getInt64(56, Endian.big), 12);
      expect(bd.getUint32(64, Endian.big), 0x00640001); // Mono tag

      // 'pakt'
      expect(ascii.decode(caf.sublist(76, 80)), 'pakt');
      final paktSize = bd.getInt64(80, Endian.big);
      expect(paktSize, 24 + 3); // 3 single-byte varints
      expect(bd.getInt64(88, Endian.big), 3); // mNumberPackets
      expect(bd.getInt64(96, Endian.big), 2200); // mNumberValidFrames
      expect(bd.getInt32(104, Endian.big), 312); // mPrimingFrames
      expect(bd.getInt32(108, Endian.big), 368); // mRemainderFrames
      expect(caf[112], 40);
      expect(caf[113], 55);
      expect(caf[114], 30);

      // 'data'
      const dataOffset = 115;
      expect(ascii.decode(caf.sublist(dataOffset, dataOffset + 4)), 'data');
      expect(bd.getInt64(dataOffset + 4, Endian.big), 4 + 125);
      expect(bd.getUint32(dataOffset + 12, Endian.big), 0); // edit count
      final payload = caf.sublist(dataOffset + 16);
      expect(payload, [...pkt1, ...pkt2, ...pkt3]);
    });

    test('sets stereo channel layout tag for 2-channel OpusHead', () {
      final ogg = _buildOggOpus(
        channels: 2,
        preSkip: 312,
        granulePosition: 960,
        audioPackets: [_fakeOpusPacket()],
      );
      final caf = remuxOggOpusToCaf(ogg);
      final bd = ByteData.sublistView(caf);
      expect(bd.getUint32(44, Endian.big), 2);
      expect(bd.getUint32(64, Endian.big), 0x00650002); // Stereo tag
    });

    test('encodes varints for lengths <128, 128, and >=16384', () {
      final pktSmall = _fakeOpusPacket(length: 127);
      final pktMed = _fakeOpusPacket(length: 128);
      final pktExact = _fakeOpusPacket(length: 255); // multi-segment lacing
      final pktLarge = _fakeOpusPacket(length: 16384); // 3-byte varint
      final ogg = _buildOggOpus(
        preSkip: 0,
        granulePosition: 4 * 960,
        audioPackets: [pktSmall, pktMed, pktExact, pktLarge],
      );
      final caf = remuxOggOpusToCaf(ogg);
      final cursor = [112];
      expect(_readVarInt(caf, cursor), 127);
      expect(_readVarInt(caf, cursor), 128);
      expect(_readVarInt(caf, cursor), 255);
      expect(_readVarInt(caf, cursor), 16384);
      // 1 + 2 + 2 + 3 = 8 bytes
      expect(cursor[0] - 112, 8);
      // Check exact big-endian base-128 encoding for 128 and 16384
      expect(caf.sublist(113, 115), [0x81, 0x00]);
      expect(caf.sublist(117, 120), [0x81, 0x80, 0x00]);
    });

    test('handles variable frames per packet (mFramesPerPacket = 0)', () {
      // pkt1: config 13 (960 samples), code 0 (1 frame) = 960
      // pkt2: config 12 (480 samples), code 1 (2 frames) = 960
      // pkt3: config 14 (480 samples), code 3 (3 frames) = 1440
      final pkt1 = _fakeOpusPacket(config: 13, code: 0, length: 40);
      final pkt2 = _fakeOpusPacket(config: 12, code: 1, length: 35);
      final pkt3 = _fakeOpusPacket(
        config: 14,
        code: 3,
        code3FrameCount: 3,
        length: 60,
      );
      final ogg = _buildOggOpus(
        preSkip: 312,
        granulePosition: 960 + 960 + 1440,
        audioPackets: [pkt1, pkt2, pkt3],
      );
      final caf = remuxOggOpusToCaf(ogg);
      final bd = ByteData.sublistView(caf);
      expect(bd.getUint32(40, Endian.big), 0); // variable framesPerPacket
      final cursor = [112];
      expect(_readVarInt(caf, cursor), 40);
      expect(_readVarInt(caf, cursor), 960);
      expect(_readVarInt(caf, cursor), 35);
      expect(_readVarInt(caf, cursor), 960);
      expect(_readVarInt(caf, cursor), 60);
      expect(_readVarInt(caf, cursor), 1440);
    });

    test('reassembles a packet spanning multiple Ogg pages', () {
      final head = _opusHead();
      final tags = _opusTags();
      final bigPkt = _fakeOpusPacket(length: 600, fillByte: 0x5A);
      final part1 = bigPkt.sublist(0, 255);
      final part2 = bigPkt.sublist(255);

      final pages = BytesBuilder(copy: false)
        ..add(
          _buildOggPage(
            headerType: 0x02,
            granulePosition: 0,
            serial: 7,
            sequence: 0,
            lacing: _lacingForPacket(head.length),
            body: head,
          ),
        )
        ..add(
          _buildOggPage(
            headerType: 0x00,
            granulePosition: 0,
            serial: 7,
            sequence: 1,
            lacing: _lacingForPacket(tags.length),
            body: tags,
          ),
        )
        ..add(
          _buildOggPage(
            headerType: 0x00,
            granulePosition: -1,
            serial: 7,
            sequence: 2,
            lacing: [255],
            body: part1,
          ),
        )
        ..add(
          _buildOggPage(
            headerType: 0x05, // continued + EOS
            granulePosition: 960,
            serial: 7,
            sequence: 3,
            lacing: _lacingForPacket(part2.length),
            body: part2,
          ),
        );

      final caf = remuxOggOpusToCaf(pages.takeBytes());
      final bd = ByteData.sublistView(caf);
      expect(bd.getInt64(88, Endian.big), 1); // 1 packet
      // varint for 600 = [0x84, 0x58] -> 2 bytes
      const dataOffset = 114;
      expect(bd.getInt64(dataOffset + 4, Endian.big), 4 + 600);
      expect(caf.sublist(dataOffset + 16), bigPkt);
    });

    test('validateOggOpus accepts valid stream and matches remux checks', () {
      final ogg = _buildOggOpus(
        audioPackets: [_fakeOpusPacket(), _fakeOpusPacket(length: 256)],
      );
      expect(() => validateOggOpus(ogg), returnsNormally);
    });

    test('rejects empty, corrupt, truncated, and non-Ogg payloads', () {
      expect(
        () => remuxOggOpusToCaf(Uint8List(0)),
        throwsA(isA<OggOpusFormatException>()),
      );
      expect(
        () => remuxOggOpusToCaf(Uint8List.fromList(utf8.encode('<html>nope'))),
        throwsA(isA<OggOpusFormatException>()),
      );

      final valid = _buildOggOpus(audioPackets: [_fakeOpusPacket()]);
      // Truncated
      expect(
        () => remuxOggOpusToCaf(valid.sublist(0, valid.length - 5)),
        throwsA(isA<OggOpusFormatException>()),
      );
      // CRC corruption
      final badCrc = Uint8List.fromList(valid);
      badCrc[badCrc.length - 1] ^= 0xFF;
      expect(
        () => validateOggOpus(badCrc),
        throwsA(isA<OggOpusFormatException>()),
      );
    });

    test('rejects chained Ogg bitstreams (trailing bytes after EOS)', () {
      final first = _buildOggOpus(
        serial: 1,
        audioPackets: [_fakeOpusPacket()],
      );
      final second = _buildOggOpus(
        serial: 2,
        audioPackets: [_fakeOpusPacket()],
      );
      final chained = Uint8List.fromList([...first, ...second]);
      expect(
        () => remuxOggOpusToCaf(chained),
        throwsA(isA<OggOpusFormatException>()),
      );
    });

    test('rejects mismatched serial number and unsupported mapping family', () {
      final head = _opusHead(mappingFamily: 1);
      final tags = _opusTags();
      final badMapping = BytesBuilder(copy: false)
        ..add(
          _buildOggPage(
            headerType: 0x02,
            granulePosition: 0,
            serial: 1,
            sequence: 0,
            lacing: _lacingForPacket(head.length),
            body: head,
          ),
        )
        ..add(
          _buildOggPage(
            headerType: 0x00,
            granulePosition: 0,
            serial: 1,
            sequence: 1,
            lacing: _lacingForPacket(tags.length),
            body: tags,
          ),
        )
        ..add(
          _buildOggPage(
            headerType: 0x04,
            granulePosition: 960,
            serial: 1,
            sequence: 2,
            lacing: [40],
            body: _fakeOpusPacket(),
          ),
        );
      expect(
        () => remuxOggOpusToCaf(badMapping.takeBytes()),
        throwsA(isA<OggOpusFormatException>()),
      );

      final mismatched = BytesBuilder(copy: false)
        ..add(
          _buildOggPage(
            headerType: 0x02,
            granulePosition: 0,
            serial: 1,
            sequence: 0,
            lacing: _lacingForPacket(_opusHead().length),
            body: _opusHead(),
          ),
        )
        ..add(
          _buildOggPage(
            headerType: 0x04,
            granulePosition: 0,
            serial: 2,
            sequence: 1,
            lacing: _lacingForPacket(tags.length),
            body: tags,
          ),
        );
      expect(
        () => remuxOggOpusToCaf(mismatched.takeBytes()),
        throwsA(isA<OggOpusFormatException>()),
      );
    });

    test('rejects zero valid frames after pre_skip and non-zero output_gain', () {
      // granulePosition <= preSkip -> validFrames == 0
      final zeroValid = _buildOggOpus(
        preSkip: 312,
        granulePosition: 312,
        audioPackets: [_fakeOpusPacket()],
      );
      expect(
        () => remuxOggOpusToCaf(zeroValid),
        throwsA(isA<OggOpusFormatException>()),
      );

      // Non-zero outputGain (e.g. 256 = +1 dB in Q7.8)
      final head = _opusHead(outputGain: 256);
      final tags = _opusTags();
      final nonZeroGain = BytesBuilder(copy: false)
        ..add(
          _buildOggPage(
            headerType: 0x02,
            granulePosition: 0,
            serial: 9,
            sequence: 0,
            lacing: _lacingForPacket(head.length),
            body: head,
          ),
        )
        ..add(
          _buildOggPage(
            headerType: 0x00,
            granulePosition: 0,
            serial: 9,
            sequence: 1,
            lacing: _lacingForPacket(tags.length),
            body: tags,
          ),
        )
        ..add(
          _buildOggPage(
            headerType: 0x04,
            granulePosition: 960,
            serial: 9,
            sequence: 2,
            lacing: [40],
            body: _fakeOpusPacket(),
          ),
        );
      expect(
        () => remuxOggOpusToCaf(nonZeroGain.takeBytes()),
        throwsA(isA<OggOpusFormatException>()),
      );
    });
  });
}
