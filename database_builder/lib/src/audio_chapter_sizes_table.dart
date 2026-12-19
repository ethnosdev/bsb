import 'dart:io';

import 'audio_timings_table.dart';
import 'book_id.dart';
import 'database_helper.dart';

class AudioChapterSizeRecord {
  final int voiceId;
  final int bookChapter;
  final int sizeBytes;

  const AudioChapterSizeRecord({
    required this.voiceId,
    required this.bookChapter,
    required this.sizeBytes,
  });
}

class AudioChapterSizesValidationException implements Exception {
  final List<String> violations;

  const AudioChapterSizesValidationException(this.violations);

  @override
  String toString() {
    final preview = violations.take(25).join('\n  - ');
    final extra = violations.length > 25
        ? '\n  ...and ${violations.length - 25} more violation(s)'
        : '';
    return 'Audio chapter sizes validation failed (${violations.length} violation(s)):\n  - $preview$extra';
  }
}

/// Reads, strictly validates, and inserts all configured voice chapter sizes
/// into `audio_chapter_sizes`.
Future<void> createAudioChapterSizesTable(
  DatabaseHelper dbHelper, {
  List<AudioVoiceDataset> voices = defaultAudioVoiceDatasets,
}) async {
  final seenVoiceIds = <int>{};
  for (final voice in voices) {
    if (!seenVoiceIds.add(voice.voiceId)) {
      throw AudioChapterSizesValidationException([
        'Duplicate audio voiceId configured: ${voice.voiceId}',
      ]);
    }
  }

  final allRecords = <AudioChapterSizeRecord>[];
  for (final voice in voices) {
    final records = await parseAndValidateAudioChapterSizes(
      voiceId: voice.voiceId,
      sizesFilePath: voice.sizesFilePath,
    );
    allRecords.addAll(records);
  }

  dbHelper.transaction(() {
    for (final record in allRecords) {
      dbHelper.insertAudioChapterSize(
        voiceId: record.voiceId,
        bookChapter: record.bookChapter,
        sizeBytes: record.sizeBytes,
      );
    }
  });
}

/// Parses and validates the headerless chapter sizes TSV file at [sizesFilePath].
Future<List<AudioChapterSizeRecord>> parseAndValidateAudioChapterSizes({
  required int voiceId,
  required String sizesFilePath,
}) async {
  final file = File(sizesFilePath);
  if (!await file.exists()) {
    throw AudioChapterSizesValidationException([
      'Audio chapter sizes file does not exist: $sizesFilePath',
    ]);
  }

  final expectedBookChapters = <int>{};
  for (final entry in bookIdToChapterCountMap.entries) {
    for (var chapter = 1; chapter <= entry.value; chapter++) {
      expectedBookChapters.add(entry.key * 1000 + chapter);
    }
  }

  final rawLines = await file.readAsLines();
  final violations = <String>[];
  final records = <AudioChapterSizeRecord>[];
  final seenBookChapters = <int>{};
  final duplicateBookChapters = <int>{};

  for (var i = 0; i < rawLines.length; i++) {
    final line = rawLines[i].trim();
    if (line.isEmpty) continue;

    final parts = line.split('\t');
    if (parts.length != 2) {
      violations.add(
        'Line ${i + 1}: expected 2 tab-separated columns, got ${parts.length}',
      );
      continue;
    }

    final bookChapter = int.tryParse(parts[0].trim());
    final sizeBytes = int.tryParse(parts[1].trim());
    if (bookChapter == null || sizeBytes == null) {
      violations.add('Line ${i + 1}: unparseable row "$line"');
      continue;
    }

    if (sizeBytes <= 0) {
      violations.add(
        'Line ${i + 1}: non-positive size_bytes $sizeBytes for $bookChapter',
      );
    }

    if (!seenBookChapters.add(bookChapter)) {
      duplicateBookChapters.add(bookChapter);
    }

    records.add(
      AudioChapterSizeRecord(
        voiceId: voiceId,
        bookChapter: bookChapter,
        sizeBytes: sizeBytes,
      ),
    );
  }

  for (final dup in duplicateBookChapters.toList()..sort()) {
    violations.add('Duplicate book_chapter: $dup');
  }

  final missing = expectedBookChapters.difference(seenBookChapters).toList()
    ..sort();
  if (missing.isNotEmpty) {
    final preview = missing.take(10).join(', ');
    violations.add(
      'Missing sizes for ${missing.length} chapter(s) (e.g. $preview)',
    );
  }

  final extra = seenBookChapters.difference(expectedBookChapters).toList()
    ..sort();
  if (extra.isNotEmpty) {
    final preview = extra.take(10).join(', ');
    violations.add(
      'Unexpected sizes for ${extra.length} nonexistent chapter(s) (e.g. $preview)',
    );
  }

  if (violations.isNotEmpty) {
    throw AudioChapterSizesValidationException(violations);
  }

  return records;
}
