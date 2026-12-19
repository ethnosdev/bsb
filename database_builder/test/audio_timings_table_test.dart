import 'dart:io';

import 'package:database_builder/database_builder.dart';
import 'package:database_builder/src/audio_timings_table.dart';
import 'package:database_builder/src/bsb_table.dart';
import 'package:database_builder/src/database_helper.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory tempDir;
  late DatabaseHelper dbHelper;

  void seedBibleVerses(List<(int book, int chapter, int verse)> verses) {
    dbHelper.beginTransaction();
    for (final (b, c, v) in verses) {
      dbHelper.insertBsbLine(
        bookId: b,
        chapter: c,
        verse: v,
        text: 'Verse $b:$c:$v',
        format: 'p',
      );
    }
    dbHelper.commitTransaction();
  }

  String writeTsv(String filename, String content) {
    final file = File(p.join(tempDir.path, filename));
    file.writeAsStringSync(content);
    return file.path;
  }

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('audio_timings_test_');
    dbHelper = DatabaseHelper(databaseName: p.join(tempDir.path, 'test.db'));
    dbHelper.init();
  });

  tearDown(() {
    dbHelper.dispose();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('inserts multiple voices into WITHOUT ROWID table and allows silence gaps', () async {
    seedBibleVerses([
      (1, 1, 1),
      (1, 1, 2),
      (43, 10, 1),
    ]);

    final v1Path = writeTsv(
      'v1.tsv',
      '1001001\t3650\t7100\n'
          '1001002\t8100\t18120\n' // 1000 ms natural silence gap
          '43010001\t2000\t6000\n\n',
    );
    final v2Path = writeTsv(
      'v2.tsv',
      '1001001\t3225\t6375\n'
          '1001002\t7200\t16500\n' // 825 ms gap
          '43010001\t1800\t5400\n',
    );

    await createAudioTimingsTable(
      dbHelper,
      voices: [
        AudioVoiceDataset(
          voiceId: 1,
          slug: 'afbella',
          timingsFilePath: v1Path,
          sizesFilePath: '',
        ),
        AudioVoiceDataset(
          voiceId: 2,
          slug: 'amliam',
          timingsFilePath: v2Path,
          sizesFilePath: '',
        ),
      ],
    );

    final rows = dbHelper.database.select(
      'SELECT voice_id, reference, start_ms, end_ms '
      'FROM ${Schema.audioTimingsTable} '
      'ORDER BY voice_id, reference;',
    );
    expect(rows.length, 6);
    expect(rows.first['voice_id'], 1);
    expect(rows.first['start_ms'], 3650);
    expect(rows.last['voice_id'], 2);
    expect(rows.last['reference'], 43010001);
    expect(rows.last['end_ms'], 5400);
  });

  test('rejects overlapping verse boundaries within a chapter', () async {
    seedBibleVerses([(43, 10, 1), (43, 10, 2)]);
    final path = writeTsv(
      'overlap.tsv',
      '43010001\t4000\t10000\n'
          '43010002\t9999\t15000\n',
    );

    await expectLater(
      () => parseAndValidateAudioTimings(
        dbHelper: dbHelper,
        voiceId: 1,
        timingsFilePath: path,
      ),
      throwsA(
        isA<AudioTimingsValidationException>().having(
          (e) => e.violations.join('\n'),
          'violations',
          contains('overlapping boundary'),
        ),
      ),
    );
  });

  test('rejects duplicate references', () async {
    seedBibleVerses([(9, 1, 1)]);
    final path = writeTsv(
      'dup.tsv',
      '9001001\t4000\t10000\n'
          '9001001\t10500\t12000\n',
    );

    await expectLater(
      () => parseAndValidateAudioTimings(
        dbHelper: dbHelper,
        voiceId: 1,
        timingsFilePath: path,
      ),
      throwsA(
        isA<AudioTimingsValidationException>().having(
          (e) => e.violations.join('\n'),
          'violations',
          contains('Duplicate timing reference: 9001001'),
        ),
      ),
    );
  });

  test('rejects non-increasing verse numbers', () async {
    seedBibleVerses([(43, 10, 1), (43, 10, 2)]);
    final path = writeTsv(
      'order.tsv',
      '43010002\t4000\t8000\n'
          '43010001\t8500\t12000\n',
    );

    await expectLater(
      () => parseAndValidateAudioTimings(
        dbHelper: dbHelper,
        voiceId: 1,
        timingsFilePath: path,
      ),
      throwsA(
        isA<AudioTimingsValidationException>().having(
          (e) => e.violations.join('\n'),
          'violations',
          contains('not strictly greater'),
        ),
      ),
    );
  });

  test('rejects invalid timing bounds (negative or start >= end)', () async {
    seedBibleVerses([(2, 16, 1), (2, 16, 2)]);
    final path = writeTsv(
      'bounds.tsv',
      '2016001\t-1\t1000\n'
          '2016002\t5000\t5000\n',
    );

    await expectLater(
      () => parseAndValidateAudioTimings(
        dbHelper: dbHelper,
        voiceId: 1,
        timingsFilePath: path,
      ),
      throwsA(
        isA<AudioTimingsValidationException>().having(
          (e) => e.violations.join('\n'),
          'violations',
          contains('invalid timing'),
        ),
      ),
    );
  });

  test('reports missing and nonexistent verses', () async {
    seedBibleVerses([(40, 17, 20), (40, 17, 22)]);
    final path = writeTsv(
      'mismatch.tsv',
      '40017020\t4000\t10000\n'
          '40017021\t10500\t15000\n',
    );

    await expectLater(
      () => parseAndValidateAudioTimings(
        dbHelper: dbHelper,
        voiceId: 1,
        timingsFilePath: path,
      ),
      throwsA(
        isA<AudioTimingsValidationException>().having(
          (e) => e.violations.join('\n'),
          'violations',
          allOf(
            contains('Missing timings for 1 verse(s)'),
            contains('40017022'),
            contains('nonexistent verse(s)'),
            contains('40017021'),
          ),
        ),
      ),
    );
  });

  test('validates both committed Kokoro timing TSVs against BSB bible table', () async {
    await createBsbTable(dbHelper);
    for (final voice in defaultAudioVoiceDatasets) {
      final records = await parseAndValidateAudioTimings(
        dbHelper: dbHelper,
        voiceId: voice.voiceId,
        timingsFilePath: voice.timingsFilePath,
      );
      expect(records.length, 31086, reason: 'voice=${voice.slug}');
    }
  });

  test('rejects non-contiguous (interleaved) chapters', () async {
    seedBibleVerses([(1, 1, 1), (1, 1, 2), (1, 2, 1)]);
    final path = writeTsv(
      'interleaved.tsv',
      '1001001\t1000\t2000\n'
          '1002001\t2000\t3000\n'
          '1001002\t3000\t4000\n',
    );

    await expectLater(
      () => parseAndValidateAudioTimings(
        dbHelper: dbHelper,
        voiceId: 1,
        timingsFilePath: path,
      ),
      throwsA(
        isA<AudioTimingsValidationException>().having(
          (e) => e.violations.join('\n'),
          'violations',
          contains('non-contiguously'),
        ),
      ),
    );
  });

  test('rejects duplicate voiceId across configured audio datasets', () async {
    await expectLater(
      () => createAudioTimingsTable(
        dbHelper,
        voices: const [
          AudioVoiceDataset(
            voiceId: 1,
            slug: 'a',
            timingsFilePath: '',
            sizesFilePath: '',
          ),
          AudioVoiceDataset(
            voiceId: 1,
            slug: 'b',
            timingsFilePath: '',
            sizesFilePath: '',
          ),
        ],
      ),
      throwsA(
        isA<AudioTimingsValidationException>().having(
          (e) => e.violations.join('\n'),
          'violations',
          contains('Duplicate audio voiceId configured: 1'),
        ),
      ),
    );
  });
}
