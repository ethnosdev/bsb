import 'dart:io';

import 'package:database_builder/database_builder.dart';
import 'package:database_builder/src/audio_chapter_sizes_table.dart';
import 'package:database_builder/src/database_helper.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory tempDir;
  late DatabaseHelper dbHelper;

  List<String> buildValidLines() {
    final lines = <String>[];
    var size = 100000;
    for (final entry in bookIdToChapterCountMap.entries) {
      for (var chapter = 1; chapter <= entry.value; chapter++) {
        lines.add('${entry.key * 1000 + chapter}\t${size++}');
      }
    }
    return lines;
  }

  String writeSizesFile(String filename, String content) {
    final file = File(p.join(tempDir.path, filename));
    file.writeAsStringSync(content);
    return file.path;
  }

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('audio_chapter_sizes_test_');
    dbHelper = DatabaseHelper(databaseName: p.join(tempDir.path, 'test.db'));
    dbHelper.init();
  });

  tearDown(() {
    dbHelper.dispose();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('parses valid 1189-row TSV (ignoring trailing blank lines) and inserts into DB', () async {
    final lines = buildValidLines();
    final path = writeSizesFile('valid.tsv', '${lines.join('\n')}\n\n');

    await createAudioChapterSizesTable(dbHelper, sizesFilePath: path);

    final rows = dbHelper.database.select(
      'SELECT ${Schema.acsColBookChapter}, ${Schema.acsColSizeBytes} '
      'FROM ${Schema.audioChapterSizesTable} '
      'ORDER BY ${Schema.acsColBookChapter};',
    );
    expect(rows.length, 1189);
    expect(rows.first[Schema.acsColBookChapter], 1001);
    expect(rows.first[Schema.acsColSizeBytes], 100000);
    expect(rows.last[Schema.acsColBookChapter], 66022);
    expect(rows.last[Schema.acsColSizeBytes], 101188);
  });

  test('validates committed audio_timings/hays_sizes.tsv', () async {
    final records = await parseAndValidateAudioChapterSizes();
    expect(records.length, 1189);
  });

  test('rejects missing chapter', () async {
    final lines = buildValidLines()..removeLast();
    final path = writeSizesFile('missing.tsv', lines.join('\n'));

    await expectLater(
      () => parseAndValidateAudioChapterSizes(sizesFilePath: path),
      throwsA(
        isA<AudioChapterSizesValidationException>().having(
          (e) => e.violations.join('\n'),
          'violations',
          allOf(contains('Missing sizes for 1 chapter(s)'), contains('66022')),
        ),
      ),
    );
  });

  test('rejects duplicate key', () async {
    final lines = buildValidLines();
    lines.add('1001\t123456');
    final path = writeSizesFile('duplicate.tsv', lines.join('\n'));

    await expectLater(
      () => parseAndValidateAudioChapterSizes(sizesFilePath: path),
      throwsA(
        isA<AudioChapterSizesValidationException>().having(
          (e) => e.violations.join('\n'),
          'violations',
          contains('Duplicate book_chapter: 1001'),
        ),
      ),
    );
  });

  test('rejects malformed line', () async {
    final lines = buildValidLines();
    lines[0] = '1001_bad_line';
    final path = writeSizesFile('malformed.tsv', lines.join('\n'));

    await expectLater(
      () => parseAndValidateAudioChapterSizes(sizesFilePath: path),
      throwsA(
        isA<AudioChapterSizesValidationException>().having(
          (e) => e.violations.join('\n'),
          'violations',
          contains('expected 2 tab-separated columns'),
        ),
      ),
    );
  });

  test('rejects zero and negative size_bytes', () async {
    final lines = buildValidLines();
    lines[0] = '1001\t0';
    lines[1] = '1002\t-50';
    final path = writeSizesFile('non_positive.tsv', lines.join('\n'));

    await expectLater(
      () => parseAndValidateAudioChapterSizes(sizesFilePath: path),
      throwsA(
        isA<AudioChapterSizesValidationException>().having(
          (e) => e.violations.join('\n'),
          'violations',
          allOf(
            contains('non-positive size_bytes 0 for 1001'),
            contains('non-positive size_bytes -50 for 1002'),
          ),
        ),
      ),
    );
  });
}
