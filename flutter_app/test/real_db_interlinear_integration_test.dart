import 'dart:io';

import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/ui/hebrew_greek/verse_page_manager.dart';
import 'package:database_builder/database_builder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Database rawDb;
  late DatabaseHelper dbHelper;

  setUpAll(() async {
    final dbPath = '${Directory.current.path}/assets/database/database.db';
    rawDb = await databaseFactoryFfi.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(readOnly: true),
    );
    dbHelper = DatabaseHelper()..setDatabaseForTesting(rawDb);
    if (getIt.isRegistered<DatabaseHelper>()) {
      getIt.unregister<DatabaseHelper>();
    }
    getIt.registerSingleton<DatabaseHelper>(dbHelper);
  });

  tearDownAll(() async {
    if (getIt.isRegistered<DatabaseHelper>()) {
      getIt.unregister<DatabaseHelper>();
    }
    await rawDb.close();
  });

  group('Real DB interlinear integration tests (W5)', () {
    test('AUD-18: Daniel 2:4 mixed Hebrew/Aramaic resolves both languages accurately', () async {
      final manager = VersePageManager(Language.aramaic);
      await manager.requestVerseContent(bookId: 27, chapter: 2, verse: 4);

      expect(manager.displayLanguageLabel, equals('Hebrew & Aramaic'));

      final hebrewWord = manager.originalWords.firstWhere(
        (w) => w.strongsNumber == 1696,
      );
      expect(hebrewWord.language, equals(Language.hebrew));
      await manager.selectWord(hebrewWord);
      expect(manager.lexiconContent, isNotNull);
      expect(manager.strongsCount, greaterThan(1000));

      final aramaicWord = manager.originalWords.firstWhere(
        (w) => w.strongsNumber == 4430,
      );
      expect(aramaicWord.language, equals(Language.aramaic));
      await manager.selectWord(aramaicWord);
      expect(manager.lexiconContent, isNotNull);
      expect(manager.strongsCount, greaterThan(100));

      manager.dispose();
    });

    test('AUD-18: Ezra 4:7 (Hebrew) and Ezra 4:8 (Aramaic) derive exact verse language', () async {
      final ezra47 = VersePageManager(Language.hebrew);
      await ezra47.requestVerseContent(bookId: 15, chapter: 4, verse: 7);
      expect(ezra47.displayLanguage, equals(Language.hebrew));
      ezra47.dispose();

      final ezra48 = VersePageManager(Language.hebrew);
      await ezra48.requestVerseContent(bookId: 15, chapter: 4, verse: 8);
      expect(ezra48.displayLanguage, equals(Language.aramaic));
      final rechum = ezra48.originalWords.firstWhere(
        (w) => w.strongsNumber == 7348,
      );
      await ezra48.selectWord(rechum);
      expect(ezra48.lexiconContent, isNotNull);
      expect(ezra48.strongsCount, greaterThan(0));
      ezra48.dispose();
    });

    test('AUD-46: Genesis 1:7 and 1:11 preserve skipped-token punctuation', () async {
      final gen17 = VersePageManager(Language.hebrew);
      await gen17.requestVerseContent(bookId: 1, chapter: 1, verse: 7);
      final gen17Text = gen17.englishWords
          .map((w) => '${w.englishGloss}${w.punctuation ?? ''}')
          .join(' ');
      expect(gen17Text, contains('above. And it was so.'));
      gen17.dispose();

      final gen111 = VersePageManager(Language.hebrew);
      await gen111.requestVerseContent(bookId: 1, chapter: 1, verse: 11);
      final gen111Text = gen111.englishWords
          .map((w) => '${w.englishGloss}${w.punctuation ?? ''}')
          .join(' ');
      expect(gen111Text, contains('according to its kind. And it was so.'));
      gen111.dispose();
    });

    test('AUD-22: real strongs == -1 token in Genesis 1:11 returns null lexicon and 0 strongs count', () async {
      final gen111 = VersePageManager(Language.hebrew);
      await gen111.requestVerseContent(bookId: 1, chapter: 1, verse: 11);
      final untagged = gen111.originalWords.firstWhere(
        (w) => w.strongsNumber == -1,
      );
      await gen111.selectWord(untagged);
      expect(gen111.lexiconContent, isNull);
      expect(gen111.strongsCount, equals(0));
      expect(gen111.exactCount, greaterThan(0));
      gen111.dispose();
    });

    test('AUD-16: Matthew 3:11 ὑμᾶς is present with recovered PPro-A2P POS', () async {
      final matt311 = VersePageManager(Language.greek);
      await matt311.requestVerseContent(bookId: 40, chapter: 3, verse: 11);
      final hymas = matt311.originalWords.firstWhere(
        (w) => w.word == 'ὑμᾶς',
      );
      expect(hymas.partOfSpeech, equals('PPro-A2P'));
      matt311.dispose();
    });

    test('AUD-20: lex: lemma lookup resolves pointed, unpointed, and Aramaic entries', () async {
      final pointed = await dbHelper.getLexiconContentByLemma(
        Language.hebrew,
        'אֵל',
      );
      expect(pointed, isNotNull);
      expect(pointed, isNot(contains('אֲבִיאֵל')));

      final unpointed = await dbHelper.getLexiconContentByLemma(
        Language.hebrew,
        'אל',
      );
      expect(unpointed, isNotNull);

      final aramaic = await dbHelper.getLexiconContentByLemma(
        Language.aramaic,
        'אלה',
      );
      expect(aramaic, isNotNull);
    });
  });
}
