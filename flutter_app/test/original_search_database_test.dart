import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/infrastructure/reference.dart';
import 'package:database_builder/database_builder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Database rawDb;
  late DatabaseHelper dbHelper;

  Future<void> seedSampleData(Database db) async {
    await db.execute('''
      CREATE TABLE ${Schema.originalLanguageTable} (
        ${Schema.olColId} INTEGER PRIMARY KEY,
        ${Schema.olColWord} TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE ${Schema.interlinearTable} (
        ${Schema.ilColId} INTEGER PRIMARY KEY,
        ${Schema.ilColReference} INTEGER NOT NULL,
        ${Schema.ilColOriginal} INTEGER NOT NULL,
        ${Schema.ilColLanguage} INTEGER NOT NULL
      )
    ''');

    // Original words covering Hebrew, sof-pasuk, ZWJ, maqaf, Aramaic, Greek,
    // and Greek broken-bar compound/split tokens.
    final words = <(int, String)>[
      (1, 'בְּרֵאשִׁית'), // Gen 1:1
      (2, 'אֱ\u200Dֽלֹהִ֗ים'), // Gen 1:1 (with ZWJ), also Gen 1:2
      (3, 'הָאָֽרֶץ׃ס'), // Gen 1:1 (sof pasuk + setumah)
      (4, 'אֶחָֽד׃פ'), // Gen 1:5 (sof pasuk + petuchah)
      (5, 'עַל־'), // Gen 1:2 (maqaf)
      (6, 'שְׁמַיָּא'), // Dan 2:18 (Aramaic)
      (7, 'אֱלָהּ'), // Dan 2:18 (Aramaic)
      (8, 'λόγος'), // John 1:1 (Greek)
      (9, 'Λόγος'), // John 1:14 (Greek capital, merges with 8)
      (10, 'θεός'), // John 1:1 (Greek)
      (11, 'ὅ¦τι'), // John 1:1 (Greek broken bar)
      (12, 'ἀγαθὸν¦ποιῆσαι'), // Mark 3:4 (Greek broken bar compound)
      (13, 'Ἁρ¦μαγεδών'), // Rev 16:16 (Greek broken bar)
      (14, 'μή‿'), // Greek undertie
      (15, 'ἀλλ’'), // Greek right single quote
      (16, 'אלהים'), // Hebrew duplicate normalized form -> merges freq with 2
      (17, 'אדם'), // Lower frequency Hebrew word starting with א
    ];
    for (final (id, word) in words) {
      await db.insert(Schema.originalLanguageTable, {
        Schema.olColId: id,
        Schema.olColWord: word,
      });
    }

    // Interlinear rows
    final rows = <(int, int, int, int)>[
      // Gen 1:1 (1001001)
      (1, 1001001, 1, Language.hebrew.id),
      (2, 1001001, 2, Language.hebrew.id),
      (3, 1001001, 3, Language.hebrew.id),
      // Gen 1:2 (1001002)
      (4, 1001002, 2, Language.hebrew.id),
      (5, 1001002, 5, Language.hebrew.id),
      // Gen 1:3 (1001003) - also אלהים so freq is highest among א words
      (6, 1001003, 16, Language.hebrew.id),
      // Gen 1:5 (1001005)
      (7, 1001005, 4, Language.hebrew.id),
      (8, 1001005, 17, Language.hebrew.id),
      // Dan 2:18 (27002018) - Aramaic
      (9, 27002018, 6, Language.aramaic.id),
      (10, 27002018, 7, Language.aramaic.id),
      // John 1:1 (43001001)
      (11, 43001001, 8, Language.greek.id),
      (12, 43001001, 10, Language.greek.id),
      (13, 43001001, 11, Language.greek.id),
      // John 1:14 (43001014)
      (14, 43001014, 9, Language.greek.id),
      (15, 43001014, 14, Language.greek.id),
      (16, 43001014, 15, Language.greek.id),
      // Mark 3:4 (41003004)
      (17, 41003004, 12, Language.greek.id),
      // Rev 16:16 (66016016)
      (18, 66016016, 13, Language.greek.id),
    ];
    for (final (id, ref, origId, langId) in rows) {
      await db.insert(Schema.interlinearTable, {
        Schema.ilColId: id,
        Schema.ilColReference: ref,
        Schema.ilColOriginal: origId,
        Schema.ilColLanguage: langId,
      });
    }
  }

  setUp(() async {
    rawDb = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await seedSampleData(rawDb);
    dbHelper = DatabaseHelper()..setDatabaseForTesting(rawDb);
  });

  tearDown(() async {
    await dbHelper.close();
  });

  group('ensureOriginalSearchTablesExist', () {
    test('builds tables idempotently and handles concurrent calls', () async {
      await Future.wait([
        dbHelper.ensureOriginalSearchTablesExist(),
        dbHelper.ensureOriginalSearchTablesExist(),
      ]);
      // Calling again after ensured is a no-op.
      await dbHelper.ensureOriginalSearchTablesExist();

      final tables = await rawDb.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' "
        "AND name IN ('original_search', 'original_vocab')",
      );
      expect(tables.length, 2);

      final vocabCount =
          (await rawDb.rawQuery(
                'SELECT COUNT(*) AS c FROM original_vocab',
              )).first['c']
              as int;
      expect(vocabCount, greaterThan(0));
    });

    test('rebuilds if tables exist but original_vocab is empty', () async {
      await rawDb.execute('''
        CREATE TABLE original_search (
          original_id INTEGER NOT NULL,
          normalized TEXT NOT NULL,
          PRIMARY KEY (original_id, normalized)
        ) WITHOUT ROWID
      ''');
      await rawDb.execute('''
        CREATE TABLE original_vocab (
          script INTEGER NOT NULL,
          normalized TEXT NOT NULL,
          freq INTEGER NOT NULL,
          PRIMARY KEY (script, normalized)
        ) WITHOUT ROWID
      ''');

      // Reset flag as if fresh app launch after interrupted build.
      dbHelper.setDatabaseForTesting(rawDb);
      await dbHelper.ensureOriginalSearchTablesExist();

      final vocabCount =
          (await rawDb.rawQuery(
                'SELECT COUNT(*) AS c FROM original_vocab',
              )).first['c']
              as int;
      expect(vocabCount, greaterThan(0));
    });
  });

  group('getOriginalWordsStartingWith', () {
    test('returns frequency-ordered matches separated by script', () async {
      final hebrewMatches = await dbHelper.getOriginalWordsStartingWith(
        'א',
        isHebrew: true,
        limit: 5,
      );
      // אלהימ has freq 3 (2 from id=2 + 1 from id=16); אדם/אחד/אלה each have 1.
      expect(hebrewMatches.first, 'אלהימ');
      expect(hebrewMatches, containsAll(['אדמ', 'אחד', 'אלה']));
      expect(hebrewMatches, isNot(contains('αραγε')));

      final greekMatches = await dbHelper.getOriginalWordsStartingWith(
        'α',
        isHebrew: false,
        limit: 5,
      );
      expect(greekMatches, containsAll(['αγαθον', 'αρμαγεδων', 'αλλ']));
      expect(greekMatches, isNot(contains('אלהימ')));
    });

    test('respects limit and handles empty prefix', () async {
      final limited = await dbHelper.getOriginalWordsStartingWith(
        'א',
        isHebrew: true,
        limit: 2,
      );
      expect(limited.length, 2);

      final empty = await dbHelper.getOriginalWordsStartingWith(
        '',
        isHebrew: true,
      );
      expect(empty, isEmpty);
    });
  });

  group('searchVersesByOriginalWords', () {
    test('matches single Hebrew word including sof pasuk and ZWJ', () async {
      expect(
        await dbHelper.searchVersesByOriginalWords(['הארץ']),
        [Reference(bookId: 1, chapter: 1, verse: 1)],
      );
      expect(
        await dbHelper.searchVersesByOriginalWords(['אחד']),
        [Reference(bookId: 1, chapter: 1, verse: 5)],
      );
      expect(
        await dbHelper.searchVersesByOriginalWords(['אלהים']),
        [
          Reference(bookId: 1, chapter: 1, verse: 1),
          Reference(bookId: 1, chapter: 1, verse: 2),
          Reference(bookId: 1, chapter: 1, verse: 3),
        ],
      );
      expect(
        await dbHelper.searchVersesByOriginalWords(['על']),
        [Reference(bookId: 1, chapter: 1, verse: 2)],
      );
    });

    test('matches multi-word AND query', () async {
      final results = await dbHelper.searchVersesByOriginalWords([
        'בראשית',
        'אלהים',
      ]);
      expect(results, [Reference(bookId: 1, chapter: 1, verse: 1)]);

      final none = await dbHelper.searchVersesByOriginalWords([
        'בראשית',
        'אחד',
      ]);
      expect(none, isEmpty);
    });

    test('matches Aramaic words in Hebrew mode', () async {
      final results = await dbHelper.searchVersesByOriginalWords([
        'שמיא',
        'אלה',
      ]);
      expect(results, [Reference(bookId: 27, chapter: 2, verse: 18)]);
    });

    test('matches Greek compound and split broken-bar words', () async {
      expect(
        await dbHelper.searchVersesByOriginalWords(['οτι']),
        [Reference(bookId: 43, chapter: 1, verse: 1)],
      );
      expect(
        await dbHelper.searchVersesByOriginalWords(['αγαθον']),
        [Reference(bookId: 41, chapter: 3, verse: 4)],
      );
      expect(
        await dbHelper.searchVersesByOriginalWords(['ποιησαι']),
        [Reference(bookId: 41, chapter: 3, verse: 4)],
      );
      expect(
        await dbHelper.searchVersesByOriginalWords(['αγαθονποιησαι']),
        [Reference(bookId: 41, chapter: 3, verse: 4)],
      );
      expect(
        await dbHelper.searchVersesByOriginalWords(['αρμαγεδων']),
        [Reference(bookId: 66, chapter: 16, verse: 16)],
      );
    });

    test('matches Greek with capitals, undertie, and apostrophe', () async {
      expect(
        await dbHelper.searchVersesByOriginalWords(['λογος']),
        [
          Reference(bookId: 43, chapter: 1, verse: 1),
          Reference(bookId: 43, chapter: 1, verse: 14),
        ],
      );
      expect(
        await dbHelper.searchVersesByOriginalWords(['μη']),
        [Reference(bookId: 43, chapter: 1, verse: 14)],
      );
      expect(
        await dbHelper.searchVersesByOriginalWords(['αλλ']),
        [Reference(bookId: 43, chapter: 1, verse: 14)],
      );
    });

    test('supports non-exact prefix matching with single and multi-word AND', () async {
      // Hebrew prefix 'אלה' matches both 'אלהימ' (Gen 1:1-3) and 'אלה' (Dan 2:18).
      expect(
        await dbHelper.searchVersesByOriginalWords(['אלה'], isExact: false),
        [
          Reference(bookId: 1, chapter: 1, verse: 1),
          Reference(bookId: 1, chapter: 1, verse: 2),
          Reference(bookId: 1, chapter: 1, verse: 3),
          Reference(bookId: 27, chapter: 2, verse: 18),
        ],
      );

      // Exact 'אלה' only matches Dan 2:18.
      expect(
        await dbHelper.searchVersesByOriginalWords(['אלה'], isExact: true),
        [Reference(bookId: 27, chapter: 2, verse: 18)],
      );

      // Multi-word Hebrew prefix AND.
      expect(
        await dbHelper.searchVersesByOriginalWords(
          ['ברא', 'אלה'],
          isExact: false,
        ),
        [Reference(bookId: 1, chapter: 1, verse: 1)],
      );
      expect(
        await dbHelper.searchVersesByOriginalWords(
          ['ברא', 'אחד'],
          isExact: false,
        ),
        isEmpty,
      );

      // Greek single-word and multi-word prefix AND.
      expect(
        await dbHelper.searchVersesByOriginalWords(['λογ'], isExact: false),
        [
          Reference(bookId: 43, chapter: 1, verse: 1),
          Reference(bookId: 43, chapter: 1, verse: 14),
        ],
      );
      expect(
        await dbHelper.searchVersesByOriginalWords(
          ['λογ', 'θε'],
          isExact: false,
        ),
        [Reference(bookId: 43, chapter: 1, verse: 1)],
      );
      expect(
        await dbHelper.searchVersesByOriginalWords(['αρμα'], isExact: false),
        [Reference(bookId: 66, chapter: 16, verse: 16)],
      );
    });
  });
}
