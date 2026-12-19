import 'dart:io';

import 'database_helper.dart';
import 'schema.dart';

class AudioVoiceDataset {
  final int voiceId;
  final String slug;
  final String timingsFilePath;
  final String sizesFilePath;

  const AudioVoiceDataset({
    required this.voiceId,
    required this.slug,
    required this.timingsFilePath,
    required this.sizesFilePath,
  });
}

const List<AudioVoiceDataset> defaultAudioVoiceDatasets = [
  AudioVoiceDataset(
    voiceId: 1,
    slug: 'afbella',
    timingsFilePath: 'audio_timings/afbella/timings.tsv',
    sizesFilePath: 'audio_timings/afbella/sizes.tsv',
  ),
  AudioVoiceDataset(
    voiceId: 2,
    slug: 'amliam',
    timingsFilePath: 'audio_timings/amliam/timings.tsv',
    sizesFilePath: 'audio_timings/amliam/sizes.tsv',
  ),
];

class AudioTimingRecord {
  final int voiceId;
  final int reference;
  final int startMs;
  final int endMs;

  const AudioTimingRecord({
    required this.voiceId,
    required this.reference,
    required this.startMs,
    required this.endMs,
  });
}

class AudioTimingsValidationException implements Exception {
  final List<String> violations;

  const AudioTimingsValidationException(this.violations);

  @override
  String toString() {
    final preview = violations.take(25).join('\n  - ');
    final extra = violations.length > 25
        ? '\n  ...and ${violations.length - 25} more violation(s)'
        : '';
    return 'Audio timings validation failed (${violations.length} violation(s)):\n  - $preview$extra';
  }
}

/// Reads, strictly validates, and inserts all configured voice timing TSVs
/// into `audio_timings`.
Future<void> createAudioTimingsTable(
  DatabaseHelper dbHelper, {
  List<AudioVoiceDataset> voices = defaultAudioVoiceDatasets,
}) async {
  final seenVoiceIds = <int>{};
  for (final voice in voices) {
    if (!seenVoiceIds.add(voice.voiceId)) {
      throw AudioTimingsValidationException([
        'Duplicate audio voiceId configured: ${voice.voiceId}',
      ]);
    }
  }

  final allRecords = <AudioTimingRecord>[];
  for (final voice in voices) {
    final records = await parseAndValidateAudioTimings(
      dbHelper: dbHelper,
      voiceId: voice.voiceId,
      timingsFilePath: voice.timingsFilePath,
    );
    allRecords.addAll(records);
  }

  dbHelper.transaction(() {
    for (final record in allRecords) {
      dbHelper.insertAudioTiming(
        voiceId: record.voiceId,
        reference: record.reference,
        startMs: record.startMs,
        endMs: record.endMs,
      );
    }
  });
}

/// Parses and validates a single voice's headerless timing TSV
/// (`reference\tstart_ms\tend_ms`) against the `bible` table in [dbHelper].
///
/// Validates:
/// - 3 tab-separated integer columns per non-empty line
/// - Global uniqueness of `reference` within the voice
/// - Strictly increasing verse numbers within each chapter
/// - `0 <= start_ms < end_ms`
/// - Non-overlapping consecutive verse boundaries (`start_ms >= prevEndMs`)
/// - Exact 1-to-1 coverage with distinct verse references in `bible`
Future<List<AudioTimingRecord>> parseAndValidateAudioTimings({
  required DatabaseHelper dbHelper,
  required int voiceId,
  required String timingsFilePath,
}) async {
  final file = File(timingsFilePath);
  if (!await file.exists()) {
    throw AudioTimingsValidationException([
      'Audio timings file does not exist: $timingsFilePath',
    ]);
  }

  final rawLines = await file.readAsLines();
  final violations = <String>[];
  final records = <AudioTimingRecord>[];
  final seenReferences = <int>{};
  final duplicateReferences = <int>{};
  final seenBookChapters = <int>{};

  int? currentBookChapter;
  int prevVerse = 0;
  int? prevEndMs;

  for (var i = 0; i < rawLines.length; i++) {
    final lineNum = i + 1;
    final line = rawLines[i].trim();
    if (line.isEmpty) continue;

    final parts = line.split('\t');
    if (parts.length != 3) {
      violations.add(
        '$timingsFilePath:$lineNum: expected 3 tab-separated columns, got ${parts.length}',
      );
      continue;
    }

    final ref = int.tryParse(parts[0].trim());
    final startMs = int.tryParse(parts[1].trim());
    final endMs = int.tryParse(parts[2].trim());
    if (ref == null || startMs == null || endMs == null) {
      violations.add('$timingsFilePath:$lineNum: unparseable row "$line"');
      continue;
    }

    if (!seenReferences.add(ref)) {
      duplicateReferences.add(ref);
    }

    final bookChapter = ref ~/ 1000;
    final verse = ref % 1000;
    if (bookChapter != currentBookChapter) {
      if (currentBookChapter != null &&
          seenBookChapters.contains(bookChapter)) {
        violations.add(
          '$timingsFilePath:$lineNum: chapter $bookChapter appears non-contiguously (interleaved)',
        );
      }
      seenBookChapters.add(bookChapter);
      currentBookChapter = bookChapter;
      prevVerse = 0;
      prevEndMs = null;
    }

    if (verse <= prevVerse) {
      violations.add(
        '$timingsFilePath:$lineNum: verse $verse is not strictly greater than previous verse $prevVerse',
      );
    }
    prevVerse = verse;

    if (startMs < 0 || startMs >= endMs) {
      violations.add(
        '$timingsFilePath:$lineNum: invalid timing [$startMs, $endMs) for reference $ref',
      );
    }

    if (prevEndMs != null && startMs < prevEndMs) {
      violations.add(
        '$timingsFilePath:$lineNum: overlapping boundary $prevEndMs -> $startMs at reference $ref',
      );
    }
    prevEndMs = endMs;

    records.add(
      AudioTimingRecord(
        voiceId: voiceId,
        reference: ref,
        startMs: startMs,
        endMs: endMs,
      ),
    );
  }

  for (final dup in duplicateReferences.toList()..sort()) {
    violations.add('Duplicate timing reference: $dup');
  }

  final bibleRefs = dbHelper.database
      .select(
        'SELECT DISTINCT ${Schema.colReference} '
        'FROM ${Schema.bibleTextTable} '
        'WHERE ${Schema.colReference} % 1000 > 0;',
      )
      .map((row) => row[Schema.colReference] as int)
      .toSet();

  final missingTimings = bibleRefs.difference(seenReferences).toList()..sort();
  if (missingTimings.isNotEmpty) {
    final preview = missingTimings.take(10).join(', ');
    violations.add(
      'Missing timings for ${missingTimings.length} verse(s) in bible table (e.g. $preview)',
    );
  }

  final extraTimings = seenReferences.difference(bibleRefs).toList()..sort();
  if (extraTimings.isNotEmpty) {
    final preview = extraTimings.take(10).join(', ');
    violations.add(
      'Timings exist for ${extraTimings.length} nonexistent verse(s) (e.g. $preview)',
    );
  }

  if (violations.isNotEmpty) {
    throw AudioTimingsValidationException(violations);
  }

  return records;
}
