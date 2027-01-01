import 'dart:io';

import 'package:bsb/app_state.dart';
import 'package:bsb/infrastructure/annotation_database.dart';
import 'package:bsb/infrastructure/annotation_models.dart';
import 'package:bsb/infrastructure/annotation_service.dart';
import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/infrastructure/playlist_models.dart';
import 'package:bsb/infrastructure/playlist_service.dart';
import 'package:bsb/infrastructure/reference.dart';
import 'package:bsb/infrastructure/search/bible_search_service.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/infrastructure/verse_element.dart';
import 'package:database_builder/database_builder.dart';
import 'package:bsb/ui/playlists/playlist_presentation_page.dart';
import 'package:bsb/ui/settings/user_settings.dart';
import 'package:bsb/ui/tabs/tab_manager.dart';
import 'package:bsb/ui/text/chapter/chapter_manager.dart';
import 'package:bsb/ui/text/chapter/chapter_text.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scripture/scripture.dart';
import 'package:scripture/usfm.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakeAnnotationDbHelper implements AnnotationDatabaseHelper {
  final List<Highlight> highlights = [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<List<Highlight>> getHighlightsForChapter(
    int bookId,
    int chapter,
  ) async => highlights
      .where((h) => h.bookId == bookId && h.chapter == chapter)
      .toList();

  @override
  Future<void> insertHighlight(Highlight highlight) async {
    highlights.removeWhere((h) => h.id == highlight.id);
    highlights.add(highlight);
  }

  @override
  Future<List<Note>> getNotesForChapter(int bookId, int chapter) async => [];

  @override
  Future<List<Playlist>> getAllPlaylists() async => [];

  @override
  Future<Playlist?> getPlaylistById(String id) async => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Database rawDb;
  late DatabaseHelper dbHelper;
  late UserSettings userSettings;
  late AppState appState;

  setUpAll(() async {
    final dbPath = '${Directory.current.path}/assets/database/database.db';
    rawDb = await databaseFactoryFfi.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(readOnly: true),
    );
  });

  tearDownAll(() async {
    await rawDb.close();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await getIt.reset();

    dbHelper = DatabaseHelper();
    dbHelper.setDatabaseForTesting(rawDb);
    getIt.registerSingleton<DatabaseHelper>(dbHelper);

    userSettings = UserSettings();
    await userSettings.init();
    getIt.registerSingleton<UserSettings>(userSettings);

    appState = AppState();
    await appState.init();
    getIt.registerSingleton<AppState>(appState);

    final annotationDb = _FakeAnnotationDbHelper();
    getIt.registerSingleton<AnnotationDatabaseHelper>(annotationDb);
    getIt.registerSingleton<AnnotationService>(
      AnnotationService(dbHelper: annotationDb),
    );
    getIt.registerSingleton<PlaylistService>(
      PlaylistService(dbHelper: annotationDb),
    );

    final tabManager = TabManager();
    await tabManager.init();
    getIt.registerSingleton<TabManager>(tabManager);
  });

  tearDown(() async {
    await getIt.reset();
  });

  Future<void> pumpUntilWordsLoaded(WidgetTester tester) async {
    for (int i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
      if (find.byType(WordWidget).evaluate().isNotEmpty) {
        await tester.pump();
        return;
      }
    }
    fail('Timed out waiting for WordWidget to load from database.db');
  }

  group('Real Database UI & Query Integration Tests', () {
    testWidgets(
      r'Matthew 5:15 renders nested \wj + \add in red italics only when setting is enabled',
      (tester) async {
        await appState.setWordsOfJesusInRed(true);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.light(),
            home: const Scaffold(body: ChapterText(bookId: 40, chapter: 5)),
          ),
        );
        await pumpUntilWordsLoaded(tester);

        // Default: addedWordsInItalics is false -> "people" stays upright in red
        var neither = tester.widget<WordWidget>(
          find.byWidgetPredicate(
            (w) => w is WordWidget && w.id == 40005015000,
          ),
        );
        var people = tester.widget<WordWidget>(
          find.byWidgetPredicate(
            (w) => w is WordWidget && w.id == 40005015002,
          ),
        );
        var light = tester.widget<WordWidget>(
          find.byWidgetPredicate(
            (w) => w is WordWidget && w.id == 40005015003,
          ),
        );

        expect(neither.text, equals('Neither'));
        expect(
          neither.style.color,
          isNot(equals(ThemeData.light().colorScheme.onSurface)),
        );
        expect(neither.style.fontStyle, isNot(FontStyle.italic));
        expect(people.text, equals('people'));
        expect(people.style.color, equals(neither.style.color));
        expect(people.style.fontStyle, isNot(FontStyle.italic));
        expect(light.text, equals('light'));
        expect(light.style.color, equals(neither.style.color));
        expect(light.style.fontStyle, isNot(FontStyle.italic));

        // Enable translator-added words in italics dynamically
        await appState.setAddedWordsInItalics(true);
        await tester.pump();

        neither = tester.widget<WordWidget>(
          find.byWidgetPredicate(
            (w) => w is WordWidget && w.id == 40005015000,
          ),
        );
        people = tester.widget<WordWidget>(
          find.byWidgetPredicate(
            (w) => w is WordWidget && w.id == 40005015002,
          ),
        );
        light = tester.widget<WordWidget>(
          find.byWidgetPredicate(
            (w) => w is WordWidget && w.id == 40005015003,
          ),
        );

        expect(neither.style.fontStyle, isNot(FontStyle.italic));
        expect(people.style.color, equals(neither.style.color));
        expect(people.style.fontStyle, equals(FontStyle.italic));
        expect(light.style.color, equals(neither.style.color));
        expect(light.style.fontStyle, isNot(FontStyle.italic));
      },
    );

    testWidgets(
      '1 Samuel 13:1 renders forty-two as one WordWidget with italic/upright spans',
      (tester) async {
        await appState.setAddedWordsInItalics(true);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.light(),
            home: const Scaffold(body: ChapterText(bookId: 9, chapter: 13)),
          ),
        );
        await pumpUntilWordsLoaded(tester);

        final fortyTwo = tester.widget<WordWidget>(
          find.byWidgetPredicate(
            (w) => w is WordWidget && w.text == 'forty-two',
          ),
        );
        expect(fortyTwo.spans, isNotNull);
        expect(fortyTwo.spans!.length, equals(2));
        expect(fortyTwo.spans![0].text, equals('forty-'));
        expect(fortyTwo.spans![0].style?.fontStyle, equals(FontStyle.italic));
        expect(fortyTwo.spans![1].text, equals('two'));
        expect(fortyTwo.spans![1].style?.fontStyle, isNot(FontStyle.italic));
      },
    );

    testWidgets(
      r'Psalm 9:1 \d title stays italic when setting is off and reverses italics on \add words when on',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.light(),
            home: const Scaffold(body: ChapterText(bookId: 19, chapter: 9)),
          ),
        );
        await pumpUntilWordsLoaded(tester);

        var wordWidgets = tester
            .widgetList<WordWidget>(find.byType(WordWidget))
            .toList();
        // Title starts with: "For the choirmaster. To \add the tune of\add* “The Death of the Son.”"
        var tune = wordWidgets.firstWhere((w) => w.text == 'tune');
        var death = wordWidgets.firstWhere((w) => w.text == 'Death');
        var son = wordWidgets.firstWhere((w) => w.text == 'Son.”');

        // Default OFF: entire \d title stays italic
        expect(tune.style.fontStyle, equals(FontStyle.italic));
        expect(death.style.fontStyle, equals(FontStyle.italic));
        expect(son.style.fontStyle, equals(FontStyle.italic));

        // Enable ON: \add words reverse to upright inside \d title
        await appState.setAddedWordsInItalics(true);
        await tester.pump();

        wordWidgets = tester
            .widgetList<WordWidget>(find.byType(WordWidget))
            .toList();
        tune = wordWidgets.firstWhere((w) => w.text == 'tune');
        death = wordWidgets.firstWhere((w) => w.text == 'Death');
        son = wordWidgets.firstWhere((w) => w.text == 'Son.”');

        expect(tune.style.fontStyle, equals(FontStyle.normal));
        expect(death.style.fontStyle, equals(FontStyle.italic));
        expect(son.style.fontStyle, equals(FontStyle.italic));
      },
    );

    testWidgets(
      '1 Corinthians 3:5 renders italic "role" with upright "." in a single WordWidget',
      (tester) async {
        await appState.setAddedWordsInItalics(true);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.light(),
            home: const Scaffold(body: ChapterText(bookId: 46, chapter: 3)),
          ),
        );
        await pumpUntilWordsLoaded(tester);

        final rolePeriod = tester.widget<WordWidget>(
          find.byWidgetPredicate(
            (w) =>
                w is WordWidget &&
                w.id ~/ 1000 == 46003005 &&
                w.text == 'role.',
          ),
        );
        expect(rolePeriod.spans, isNotNull);
        expect(rolePeriod.spans!.length, equals(2));
        expect(rolePeriod.spans![0].text, equals('role'));
        expect(rolePeriod.spans![0].style?.fontStyle, equals(FontStyle.italic));
        expect(rolePeriod.spans![1].text, equals('.'));
        expect(rolePeriod.spans![1].style?.fontStyle, isNot(FontStyle.italic));
      },
    );

    testWidgets(
      r'Matthew 20:1 unwraps chapter-opening \add “\add* so opening quote is upright',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.light(),
            home: const Scaffold(body: ChapterText(bookId: 40, chapter: 20)),
          ),
        );
        await pumpUntilWordsLoaded(tester);

        final opening = tester.widget<WordWidget>(
          find.byWidgetPredicate(
            (w) => w is WordWidget && w.id == 40020001000,
          ),
        );
        expect(opening.text, equals('“For'));
        expect(opening.style.fontStyle, isNot(FontStyle.italic));
        expect(opening.spans, isNull);
      },
    );

    test('Genesis 1 (pmo), Judges 1:6, Habakkuk 3:19, and Jeremiah 22:24 load with expected structure and text', () async {
      final gen1 = await dbHelper.getChapter(1, 1);
      expect(gen1.any((l) => l.format == ParagraphFormat.pmo), isTrue);

      final jdg1 = await dbHelper.getChapter(7, 1);
      final jdg16 = jdg1.where((l) => l.verse == 6).toList();
      expect(jdg16, isNotEmpty);
      expect(jdg16.first.format, equals(ParagraphFormat.p));
      expect(jdg16.first.text, startsWith('As Adoni-bezek fled,'));

      final hab3 = await dbHelper.getChapter(35, 3);
      final habLastTwo = hab3.sublist(hab3.length - 2);
      expect(habLastTwo[0].format, equals(ParagraphFormat.b));
      expect(habLastTwo[1].format, equals(ParagraphFormat.d));
      expect(
        habLastTwo[1].text,
        equals('For the choirmaster. With stringed instruments.'),
      );

      final jer22 = await dbHelper.getChapter(24, 22);
      final jer2224 = jer22.where((l) => l.verse == 24).map((l) => l.text).join(' ');
      expect(jer2224, contains('“even if you, Coniah'));
      expect(jer2224, isNot(contains('evenif')));
    });

    test('Interlinear Genesis 35:18 and Numbers 24:11 have clean glosses', () async {
      final gen3518 = await dbHelper.getOriginalLanguageData(
        Reference(bookId: 1, chapter: 35, verse: 18),
      );
      final genWords = gen3518.whereType<OriginalWord>().toList();
      expect(genWords.any((w) => w.englishGloss == 'him'), isTrue);
      expect(genWords.any((w) => w.englishGloss.contains('vvv')), isFalse);

      final num2411 = await dbHelper.getOriginalLanguageData(
        Reference(bookId: 4, chapter: 24, verse: 11),
      );
      final numWords = num2411.whereType<OriginalWord>().toList();
      expect(numWords.any((w) => w.englishGloss == 'Therefore, flee'), isTrue);
      expect(
        numWords.any((w) => w.englishGloss.contains('Therefore , flee')),
        isFalse,
      );
    });

    test('Search finds Genesis 2:18 and Matthew 5:15 across US and British modes', () async {
      final searchService = BibleSearchService(dbHelper: dbHelper);
      for (final isBritish in [false, true]) {
        dbHelper.setUseBritishSpelling(isBritish);
        final gen218 = await searchService.searchVerses(
          query: 'It is not good for the man',
          isExact: true,
        );
        expect(gen218.map((r) => r.reference.packedVerse), equals([1002018]));

        final matt515 = await searchService.searchVerses(
          query: 'Neither do people light a lamp',
          isExact: true,
        );
        expect(matt515.map((r) => r.reference.packedVerse), equals([40005015]));
      }
    });

    testWidgets(
      r'British spelling mode converts \add words while preserving italic styling',
      (tester) async {
        await appState.setUseBritishSpelling(true);
        await appState.setAddedWordsInItalics(true);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.light(),
            home: const Scaffold(body: ChapterText(bookId: 19, chapter: 101)),
          ),
        );
        await pumpUntilWordsLoaded(tester);

        // Psalm 101:6 contains "\add favor\add*" -> "favour" in italics
        final favour = tester.widget<WordWidget>(
          find.byWidgetPredicate(
            (w) =>
                w is WordWidget &&
                w.id ~/ 1000 == 19101006 &&
                w.text == 'favour',
          ),
        );
        expect(favour.style.fontStyle, equals(FontStyle.italic));
      },
    );

    testWidgets(
      r'PlaylistPresentationPage renders real Matthew 5:14-16 with \add italics toggled by setting and stripped footnotes',
      (tester) async {
        await appState.setWordsOfJesusInRed(true);

        final playlist = Playlist(
          id: 'real-db-test',
          title: 'Light of the World',
          createdAt: DateTime(2026, 12, 10),
          updatedAt: DateTime(2026, 12, 10),
          items: [
            PlaylistItem.reference(
              id: 'item-1',
              orderIndex: 0,
              reference: Reference(
                bookId: 40,
                chapter: 5,
                verse: 14,
                endVerse: 16,
              ),
              startWordId: 40005015000, // "Neither"
              endWordId: 40005015005, // "lamp"
            ),
          ],
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.light(),
            home: PlaylistPresentationPage(playlist: playlist),
          ),
        );
        await pumpUntilWordsLoaded(tester);

        var words = tester
            .widgetList<WordWidget>(find.byType(WordWidget))
            .toList();
        expect(
          words.map((w) => w.text).toList(),
          equals(['Neither', 'do', 'people', 'light', 'a', 'lamp']),
        );
        expect(words[2].style.fontStyle, isNot(FontStyle.italic));
        expect(
          words[0].style.color,
          isNot(equals(ThemeData.light().colorScheme.onSurface)),
        );
        expect(words[0].style.color, equals(words[2].style.color));

        await appState.setAddedWordsInItalics(true);
        await tester.pump();

        words = tester
            .widgetList<WordWidget>(find.byType(WordWidget))
            .toList();
        expect(words[2].style.fontStyle, equals(FontStyle.italic));
        expect(words[0].style.color, equals(words[2].style.color));
      },
    );

    testWidgets(
      r'PlaylistPresentationPage retains red-letter \wj and \add italics on mid-verse trimmed passage (verse == 0 / id == -1)',
      (tester) async {
        await appState.setWordsOfJesusInRed(true);
        await appState.setAddedWordsInItalics(true);

        final playlist = Playlist(
          id: 'real-db-mid-verse-test',
          title: 'Light of the World Mid-Verse',
          createdAt: DateTime(2026, 12, 10),
          updatedAt: DateTime(2026, 12, 10),
          items: [
            PlaylistItem.reference(
              id: 'item-1',
              orderIndex: 0,
              reference: Reference(
                bookId: 40,
                chapter: 5,
                verse: 14,
                endVerse: 16,
              ),
              startWordId: 40005015001, // "do"
              endWordId: 40005015005, // "lamp"
            ),
          ],
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.light(),
            home: PlaylistPresentationPage(playlist: playlist),
          ),
        );
        await pumpUntilWordsLoaded(tester);

        expect(find.byType(VerseNumberWidget), findsNothing);

        final words = tester
            .widgetList<WordWidget>(find.byType(WordWidget))
            .toList();
        expect(
          words.map((w) => w.text).toList(),
          equals(['do', 'people', 'light', 'a', 'lamp']),
        );

        final defaultColor = ThemeData.light().colorScheme.onSurface;
        for (final word in words) {
          expect(word.style.color, isNot(equals(defaultColor)));
          expect(word.style.color, equals(words[0].style.color));
        }

        expect(words[1].style.fontStyle, equals(FontStyle.italic));
        expect(words[0].style.fontStyle, isNot(equals(FontStyle.italic)));
        expect(words[2].style.fontStyle, isNot(equals(FontStyle.italic)));
      },
    );

    testWidgets(
      r'PlaylistPresentationPage maps real-DB main-text highlight onto mid-verse trimmed Matthew 5:15',
      (tester) async {
        await getIt<AnnotationService>().addHighlight(
          bookId: 40,
          chapter: 5,
          startWordId: 40005015003, // "light"
          endWordId: 40005015005, // "lamp"
          color: HighlightColor.yellow,
        );

        final playlist = Playlist(
          id: 'real-db-mid-verse-hl-test',
          title: 'Highlighted Mid-Verse',
          createdAt: DateTime(2026, 12, 31),
          updatedAt: DateTime(2026, 12, 31),
          items: [
            PlaylistItem.reference(
              id: 'item-1',
              orderIndex: 0,
              reference: Reference(
                bookId: 40,
                chapter: 5,
                verse: 14,
                endVerse: 16,
              ),
              startWordId: 40005015001, // "do"
              endWordId: 40005015005, // "lamp"
            ),
          ],
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.light(),
            home: PlaylistPresentationPage(playlist: playlist),
          ),
        );
        await pumpUntilWordsLoaded(tester);

        expect(find.byType(VerseNumberWidget), findsNothing);
        final usfm = tester.widget<UsfmWidget>(find.byType(UsfmWidget));
        expect(usfm.highlights.length, equals(1));
        expect(usfm.highlights.single.startId, equals(40005015002));
        expect(usfm.highlights.single.endId, equals(40005015004));
      },
    );

    test('v39 adapter: getLexiconContent, homographs, fallback, lemma_norm, and Psalm 119 heading', () async {
      final h5375 = await dbHelper.getLexiconContent(Language.hebrew, 5375);
      expect(h5375, isNotNull);
      expect(h5375, contains('נָשָׂא'));

      final h4725 = await dbHelper.getLexiconContent(Language.hebrew, 4725);
      expect(h4725, isNotNull);
      expect(h4725, contains('מָקוֺם'));

      final g4412 = await dbHelper.getLexiconContent(Language.greek, 4412);
      expect(g4412, isNotNull);
      expect(g4412, contains('πρῶτος'));

      final h2416 = await dbHelper.getLexiconContent(Language.hebrew, 2416);
      expect(h2416, isNotNull);
      expect(h2416, contains('\n\n---\n\n'));

      expect(await dbHelper.getLexiconContent(Language.hebrew, -1), isNull);

      final pointedEl = await dbHelper.getLexiconContentByLemma(
        Language.hebrew,
        'אֵל',
      );
      expect(pointedEl, isNotNull);
      expect(pointedEl, isNot(contains('אֲבִיאֵל')));

      final unpointedEl = await dbHelper.getLexiconContentByLemma(
        Language.hebrew,
        'אל',
      );
      expect(unpointedEl, isNotNull);

      final aramaicElah = await dbHelper.getLexiconContentByLemma(
        Language.aramaic,
        'אלה',
      );
      expect(aramaicElah, isNotNull);

      final psalmHeadings = await dbHelper.getSectionHeadings(19);
      final lampHeading = psalmHeadings.firstWhere(
        (h) => h.chapter == 119 && h.text == 'Your Word Is a Lamp to My Feet',
      );
      expect(lampHeading.verse, equals(1));
    });

    testWidgets(
      'Ruth 3:9 second footnote popup for Leviticus 25:25-55 spaces every paragraph',
      (tester) async {
        // Verify normalized lines directly from ChapterManager against real DB
        final manager = ChapterManager();
        final details = await tester.runAsync(
          () => manager.lookupFootnoteDetails('Leviticus 25:25–55'),
        );
        manager.dispose();
        expect(details, isNotNull);
        expect(
          details!.where((l) => l.format == ParagraphFormat.b).length,
          equals(9),
        );
        expect(
          details.any((l) => !l.format.isBiblicalText),
          isFalse,
        );

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(body: ChapterText(bookId: 8, chapter: 3)),
          ),
        );
        await pumpUntilWordsLoaded(tester);

        // Tap the second footnote in Ruth 3:9 (links to Leviticus 25:25–55)
        final levFootnoteFinder = find.byWidgetPredicate(
          (w) =>
              w is FootnoteWidget && w.text.contains('Leviticus 25:25–55'),
        );
        expect(levFootnoteFinder, findsOneWidget);
        await tester.ensureVisible(levFootnoteFinder);
        await tester.pump();
        await tester.tap(levFootnoteFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        final selectableWidget = tester.widget<SelectableText>(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(SelectableText),
          ),
        );
        TextSpan? levSpan;
        selectableWidget.textSpan!.visitChildren((span) {
          if (span is TextSpan && span.text == 'Leviticus 25:25–55') {
            levSpan = span;
            return false;
          }
          return true;
        });
        expect(levSpan, isNotNull);
        (levSpan!.recognizer as TapGestureRecognizer).onTap!();

        for (int i = 0; i < 40; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
          if (find.byType(Dialog).evaluate().isNotEmpty) {
            await tester.pump(const Duration(milliseconds: 300));
            break;
          }
        }

        expect(find.byType(Dialog), findsOneWidget);
        final passageWidget = tester.widget<PassageWidget>(
          find.descendant(
            of: find.byType(Dialog),
            matching: find.byType(PassageWidget),
          ),
        );

        // Leviticus 25:25-55 has 10 paragraphs -> 10 ParagraphWidgets alternating with 9 SizedBox(height: 16.0)
        expect(passageWidget.children.length, equals(19));
        for (var i = 0; i < passageWidget.children.length; i++) {
          if (i.isEven) {
            expect(passageWidget.children[i], isA<ParagraphWidget>());
          } else {
            final spacer = passageWidget.children[i];
            expect(spacer, isA<SizedBox>());
            expect((spacer as SizedBox).height, equals(16.0));
          }
        }
      },
    );
  });
}
