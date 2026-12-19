import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:database_builder/src/book_id.dart';
import 'package:path/path.dart' as p;

const List<({String sourceDir, String slug})> _voices = [
  (sourceDir: 'af_bella', slug: 'afbella'),
  (sourceDir: 'am_liam', slug: 'amliam'),
];

Future<void> main(List<String> args) async {
  String? corpusRoot;
  for (final arg in args) {
    if (arg.startsWith('--corpus-root=')) {
      corpusRoot = arg.substring('--corpus-root='.length).trim();
    } else if (!arg.startsWith('-')) {
      corpusRoot = arg.trim();
    }
  }
  corpusRoot ??= Platform.environment['BSB_AUDIO_CORPUS_ROOT']?.trim();
  if (corpusRoot == null || corpusRoot.isEmpty) {
    stderr.writeln(
      'Usage: dart run bin/import_kokoro_audio.dart <corpus_root>\n'
      '   or: BSB_AUDIO_CORPUS_ROOT=/path/to/output dart run bin/import_kokoro_audio.dart',
    );
    exitCode = 64;
    return;
  }

  final outDir = Directory('audio_timings');
  if (!outDir.existsSync()) {
    throw StateError(
      'Run from database_builder/ directory (audio_timings/ not found).',
    );
  }

  for (final voice in _voices) {
    await _importVoice(
      corpusRoot: corpusRoot,
      sourceDirName: voice.sourceDir,
      slug: voice.slug,
      outDir: outDir.path,
    );
  }

  print('Done! Generated Kokoro timing and size TSVs in ${outDir.path}/');
}

Future<void> _importVoice({
  required String corpusRoot,
  required String sourceDirName,
  required String slug,
  required String outDir,
}) async {
  final voiceDir = Directory(p.join(corpusRoot, sourceDirName));
  if (!voiceDir.existsSync()) {
    throw StateError('Voice directory not found: ${voiceDir.path}');
  }

  final timingRows = <({int reference, int startMs, int endMs})>[];
  final sizeRows = <({int bookChapter, int sizeBytes})>[];
  var maxGapMs = 0;
  var totalBytes = 0;
  var chapterCount = 0;

  for (final entry in bookIdToChapterCountMap.entries) {
    final bookId = entry.key;
    final chapterCountForBook = entry.value;
    final abbr = bookIdToAbbreviationMap[bookId]!;
    final bookFolder = '${bookId.toString().padLeft(2, '0')}_$abbr';

    for (var chapter = 1; chapter <= chapterCountForBook; chapter++) {
      final stem = '${bookFolder}_${chapter.toString().padLeft(3, '0')}';
      final opusFile = File(p.join(voiceDir.path, bookFolder, '$stem.opus'));
      final timingsFile = File(
        p.join(voiceDir.path, bookFolder, '$stem.timings.json'),
      );

      if (!opusFile.existsSync()) {
        throw StateError('Missing opus file: ${opusFile.path}');
      }
      if (!timingsFile.existsSync()) {
        throw StateError('Missing timings file: ${timingsFile.path}');
      }

      // Verify OpusHead invariants on the first Ogg page (output_gain == 0).
      _verifyOpusHead(opusFile);

      final sizeBytes = opusFile.lengthSync();
      if (sizeBytes <= 0) {
        throw StateError('Empty opus file: ${opusFile.path}');
      }
      totalBytes += sizeBytes;
      sizeRows.add((
        bookChapter: bookId * 1000 + chapter,
        sizeBytes: sizeBytes,
      ));
      chapterCount++;

      final jsonMap =
          jsonDecode(await timingsFile.readAsString()) as Map<String, dynamic>;
      final items = jsonMap['items'] as List<dynamic>;

      var prevVerse = 0;
      int? prevEndMs;
      for (final rawItem in items) {
        final item = rawItem as Map<String, dynamic>;
        if (item['type'] != 'verse') continue;

        final verse = item['verse'] as int?;
        if (verse == null || verse <= 0) {
          throw StateError(
            '${timingsFile.path}: verse item missing positive verse number: $item',
          );
        }
        if (verse <= prevVerse) {
          throw StateError(
            '${timingsFile.path}: verse $verse <= previous $prevVerse',
          );
        }

        final startSec = (item['start'] as num).toDouble();
        final endSec = (item['end'] as num).toDouble();
        final startMs = (startSec * 1000).round();
        final endMs = (endSec * 1000).round();
        if (startMs < 0 || startMs >= endMs) {
          throw StateError(
            '${timingsFile.path}: invalid timing [$startMs, $endMs) for verse $verse',
          );
        }
        if (prevEndMs != null) {
          if (startMs < prevEndMs) {
            throw StateError(
              '${timingsFile.path}: overlapping verse $verse ($startMs < $prevEndMs)',
            );
          }
          final gap = startMs - prevEndMs;
          if (gap > maxGapMs) maxGapMs = gap;
        }

        final reference = bookId * 1000000 + chapter * 1000 + verse;
        timingRows.add((
          reference: reference,
          startMs: startMs,
          endMs: endMs,
        ));
        prevVerse = verse;
        prevEndMs = endMs;
      }
    }
  }

  timingRows.sort((a, b) => a.reference.compareTo(b.reference));
  sizeRows.sort((a, b) => a.bookChapter.compareTo(b.bookChapter));

  final slugDir = Directory(p.join(outDir, slug))..createSync(recursive: true);

  final timingsOut = File(p.join(slugDir.path, 'timings.tsv'));
  final timingsBuf = StringBuffer();
  for (final r in timingRows) {
    timingsBuf
      ..write(r.reference)
      ..write('\t')
      ..write(r.startMs)
      ..write('\t')
      ..write(r.endMs)
      ..writeln();
  }
  await timingsOut.writeAsString(timingsBuf.toString());

  final sizesOut = File(p.join(slugDir.path, 'sizes.tsv'));
  final sizesBuf = StringBuffer();
  for (final r in sizeRows) {
    sizesBuf
      ..write(r.bookChapter)
      ..write('\t')
      ..write(r.sizeBytes)
      ..writeln();
  }
  await sizesOut.writeAsString(sizesBuf.toString());

  final totalMb = (totalBytes / (1024 * 1024)).toStringAsFixed(2);
  print(
    '[$slug] chapters=$chapterCount verses=${timingRows.length} '
    'size=$totalMb MB maxGap=${maxGapMs}ms output_gain=0 verified',
  );
}

void _verifyOpusHead(File file) {
  final raf = file.openSync(mode: FileMode.read);
  try {
    final header = raf.readSync(128);
    if (header.length < 47) {
      throw StateError('${file.path}: file too short for Ogg OpusHead');
    }
    if (String.fromCharCodes(header.sublist(0, 4)) != 'OggS') {
      throw StateError('${file.path}: missing OggS magic');
    }
    final pageSegments = header[26];
    final bodyOffset = 27 + pageSegments;
    if (header.length < bodyOffset + 19) {
      throw StateError('${file.path}: truncated OpusHead page');
    }
    if (String.fromCharCodes(header.sublist(bodyOffset, bodyOffset + 8)) !=
        'OpusHead') {
      throw StateError('${file.path}: missing OpusHead signature');
    }
    final bd = ByteData.sublistView(header);
    final version = header[bodyOffset + 8];
    final channels = header[bodyOffset + 9];
    final outputGain = bd.getInt16(bodyOffset + 16, Endian.little);
    final mappingFamily = header[bodyOffset + 18];

    if (version != 1) {
      throw StateError('${file.path}: unexpected OpusHead version $version');
    }
    if (channels != 1) {
      throw StateError('${file.path}: expected mono, got $channels channels');
    }
    if (outputGain != 0) {
      throw StateError(
        '${file.path}: non-zero OpusHead.output_gain=$outputGain',
      );
    }
    if (mappingFamily != 0) {
      throw StateError(
        '${file.path}: unexpected channelMappingFamily=$mappingFamily',
      );
    }
  } finally {
    raf.closeSync();
  }
}
