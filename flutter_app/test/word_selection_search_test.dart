import 'package:bsb/app_state.dart';
import 'package:bsb/infrastructure/annotation_database.dart';
import 'package:bsb/infrastructure/annotation_models.dart';
import 'package:bsb/infrastructure/annotation_service.dart';
import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/infrastructure/reference.dart';
import 'package:bsb/infrastructure/search/bible_search_service.dart';
import 'package:bsb/infrastructure/search/search_models.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/infrastructure/verse_element.dart';
import 'package:bsb/infrastructure/word_cluster.dart';
import 'package:bsb/ui/hebrew_greek/hebrew_greek_screen.dart';
import 'package:bsb/ui/search/search_manager.dart';
import 'package:bsb/ui/search/search_page.dart';
import 'package:bsb/ui/settings/user_settings.dart';
import 'package:bsb/ui/tabs/tab_manager.dart';
import 'package:bsb/ui/text/chapter/chapter_text.dart';
import 'package:bsb/ui/text/text_screen.dart';
import 'package:database_builder/database_builder.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scripture/scripture.dart';
import 'package:scripture/usfm.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeDatabaseHelper implements DatabaseHelper {
  @override
  bool get useBritishSpelling => false;

  @override
  void setUseBritishSpelling(bool enabled) {}

  @override
  Future<List<UsfmLine>> getChapter(int bookId, int chapter) async {
    if (bookId == 1 && chapter == 1) {
      return [
        UsfmLine(
          bookChapterVerse: 1001001,
          text: 'In the beginning God created the heavens and the earth.',
          format: ParagraphFormat.p,
        ),
        UsfmLine(
          bookChapterVerse: 1001002,
          text: 'Now the earth was formless and void.',
          format: ParagraphFormat.p,
        ),
      ];
    }
    return [
      UsfmLine(
        bookChapterVerse: bookId * 1000000 + chapter * 1000 + 1,
        text: 'The LORD is my shepherd; I shall not want.',
        format: ParagraphFormat.p,
      ),
    ];
  }

  @override
  Future<List<SearchResult>> searchVerses({
    required String query,
    SearchScope scope = SearchScope.all,
    int? specificBookId,
    int? limit,
    bool isExact = false,
  }) async {
    return [
      SearchResult(
        reference: Reference(bookId: 1, chapter: 1, verse: 1),
        text: 'In the beginning God created the heavens and the earth.',
      ),
    ];
  }

  @override
  Future<int> getVerseCount(int bookId, int chapter) async => 1;

  @override
  Future<List<VerseElement>> getOriginalLanguageData(
    Reference reference,
  ) async {
    return resolveWordClusters([
      OriginalWord(
        language: Language.hebrew,
        word: 'בְּרֵאשִׁית',
        transliteration: 'bə·rê·šîṯ',
        englishGloss: 'In the beginning',
        strongsNumber: 7225,
        partOfSpeech: 'n',
        bsbSort: 1,
        originalId: 101,
      ),
      OriginalWord(
        language: Language.hebrew,
        word: 'בָּרָא',
        transliteration: 'bā·rā',
        englishGloss: 'created',
        strongsNumber: 1254,
        partOfSpeech: 'v',
        bsbSort: 2,
        originalId: 102,
      ),
      OriginalWord(
        language: Language.hebrew,
        word: 'אֱלֹהִים',
        transliteration: '’ĕ·lō·hîm',
        englishGloss: 'God',
        strongsNumber: 430,
        partOfSpeech: 'n',
        bsbSort: 3,
        originalId: 103,
      ),
    ]);
  }

  @override
  Future<String?> getLexiconContent(
    Language language,
    int strongsNumber,
  ) async {
    return 'Lexicon $strongsNumber';
  }

  @override
  Future<int> getExactWordCount(int originalId) async => 1;

  @override
  Future<int> getStrongNumberCount(
    Language language,
    int strongsNumber,
  ) async =>
      1;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAnnotationDbHelper implements AnnotationDatabaseHelper {
  @override
  Future<List<Highlight>> getHighlightsForChapter(
    int bookId,
    int chapter,
  ) async =>
      [];

  @override
  Future<List<Note>> getNotesForChapter(int bookId, int chapter) async => [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late UserSettings userSettings;
  late TabManager tabManager;
  late SearchManager searchManager;
  final List<String> hapticCalls = [];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await getIt.reset();
    hapticCalls.clear();

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        hapticCalls.add('${call.arguments}');
      }
      return null;
    });

    userSettings = UserSettings();
    await userSettings.init();
    getIt.registerSingleton<UserSettings>(userSettings);

    final dbHelper = _FakeDatabaseHelper();
    getIt.registerSingleton<DatabaseHelper>(dbHelper);

    final annotationDb = _FakeAnnotationDbHelper();
    getIt.registerSingleton<AnnotationDatabaseHelper>(annotationDb);
    getIt.registerSingleton<AnnotationService>(
      AnnotationService(dbHelper: annotationDb),
    );

    final searchService = BibleSearchService(dbHelper: dbHelper);
    getIt.registerSingleton<BibleSearchService>(searchService);

    searchManager = SearchManager(
      searchService: searchService,
      userSettings: userSettings,
    );
    getIt.registerSingleton<SearchManager>(searchManager);

    tabManager = TabManager();
    await tabManager.init();
    getIt.registerSingleton<TabManager>(tabManager);

    getIt.registerSingleton<AppState>(AppState());
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    await getIt.reset();
  });

  Widget buildTextScreen({int bookId = 1, int chapter = 1}) {
    return MaterialApp(
      home: Scaffold(
        body: TextScreen(bookId: bookId, chapter: chapter),
      ),
    );
  }

  /// Finds a reliable point inside the rendered [UsfmWidget] text.
  Offset usfmWordOffset(WidgetTester tester, {int bookId = 1, int chapter = 1}) {
    final chapterFinder = find.byKey(ValueKey('chapter_${bookId}_$chapter'));
    final usfmFinder = chapterFinder.evaluate().isNotEmpty
        ? find.descendant(
            of: chapterFinder,
            matching: find.byType(UsfmWidget),
          )
        : find.byType(UsfmWidget).first;
    final box = tester.renderObject<RenderBox>(usfmFinder);
    return box.localToGlobal(const Offset(48, 18));
  }

  group('Two-stage long press & bottom bar Search', () {
    testWidgets(
      'normal long press (500ms then release) highlights whole verse and shows More',
      (tester) async {
        await tester.pumpWidget(buildTextScreen());
        await tester.pumpAndSettle();

        final pos = usfmWordOffset(tester);
        final gesture = await tester.startGesture(pos);
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
        await gesture.up();
        await tester.pumpAndSettle();

        expect(find.text('More'), findsOneWidget);
        expect(find.text('Search'), findsNothing);
        expect(hapticCalls, isEmpty);
      },
    );

    testWidgets(
      'continued long press (500ms + 500ms) narrows to single word, triggers haptic, and swaps More to Search',
      (tester) async {
        ScriptureSelectionController? activeController;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ChapterText(
                bookId: 1,
                chapter: 1,
                onSelectionChanged: (c) => activeController = c,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final pos = usfmWordOffset(tester);
        final gesture = await tester.startGesture(pos);
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));

        // Stage 1: whole verse selected
        expect(activeController?.hasSelection, isTrue);
        expect(
          activeController!.endId! - activeController!.startId!,
          greaterThan(0),
        );

        // Stage 2: hold additional 500ms
        await tester.pump(
          ChapterText.continuedLongPressDuration +
              const Duration(milliseconds: 50),
        );
        await gesture.up();
        await tester.pumpAndSettle();

        expect(activeController!.startId, equals(activeController!.endId));
        expect(hapticCalls, isNotEmpty);
      },
    );

    testWidgets(
      'continued long press swaps More to Search in TextScreen',
      (tester) async {
        await tester.pumpWidget(buildTextScreen());
        await tester.pumpAndSettle();

        final pos = usfmWordOffset(tester);
        final gesture = await tester.startGesture(pos);
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
        expect(find.text('More'), findsOneWidget);

        await tester.pump(
          ChapterText.continuedLongPressDuration +
              const Duration(milliseconds: 50),
        );
        await gesture.up();
        await tester.pumpAndSettle();

        expect(find.text('Search'), findsOneWidget);
        expect(find.text('More'), findsNothing);
      },
    );

    testWidgets(
      'pointer movement past kTouchSlop during extra hold cancels escalation',
      (tester) async {
        await tester.pumpWidget(buildTextScreen());
        await tester.pumpAndSettle();

        final pos = usfmWordOffset(tester);
        final gesture = await tester.startGesture(pos);
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));

        await gesture.moveBy(const Offset(kTouchSlop + 10, 0));
        await tester.pump(
          ChapterText.continuedLongPressDuration +
              const Duration(milliseconds: 50),
        );
        await gesture.up();
        await tester.pumpAndSettle();

        expect(find.text('More'), findsOneWidget);
        expect(find.text('Search'), findsNothing);
      },
    );

    testWidgets(
      'multi-touch during extra hold cancels escalation',
      (tester) async {
        await tester.pumpWidget(buildTextScreen());
        await tester.pumpAndSettle();

        final pos = usfmWordOffset(tester);
        final g1 = await tester.startGesture(pos);
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));

        final g2 = await tester.startGesture(pos + const Offset(40, 40));
        await tester.pump(
          ChapterText.continuedLongPressDuration +
              const Duration(milliseconds: 50),
        );
        await g2.up();
        await g1.up();
        await tester.pumpAndSettle();

        expect(find.text('More'), findsOneWidget);
        expect(find.text('Search'), findsNothing);
      },
    );

    testWidgets(
      'sticky mode: expanding word selection keeps Search; shrinking verse selection keeps More',
      (tester) async {
        await tester.pumpWidget(buildTextScreen());
        await tester.pumpAndSettle();

        final chapterText = tester.widget<ChapterText>(
          find.byKey(const ValueKey('chapter_1_1')),
        );

        // Start in word-selection mode
        final wordController = ScriptureSelectionController();
        wordController.selectWord(1001001004);
        chapterText.onWordSelectionModeChanged!(true);
        chapterText.onSelectionChanged!(wordController);
        await tester.pumpAndSettle();
        expect(find.text('Search'), findsOneWidget);

        // Expand range to a phrase -> still Search
        wordController.selectRange(1001001004, 1001001006);
        chapterText.onSelectionChanged!(wordController);
        await tester.pumpAndSettle();
        expect(find.text('Search'), findsOneWidget);

        // Start in verse mode
        final verseController = ScriptureSelectionController();
        verseController.selectRange(1001001001, 1001001010);
        chapterText.onWordSelectionModeChanged!(false);
        chapterText.onSelectionChanged!(verseController);
        await tester.pumpAndSettle();
        expect(find.text('More'), findsOneWidget);

        // Shrink range -> still More
        verseController.selectRange(1001001002, 1001001005);
        chapterText.onSelectionChanged!(verseController);
        await tester.pumpAndSettle();
        expect(find.text('More'), findsOneWidget);
      },
    );

    testWidgets(
      'tapping Search with single word clears selection and launches SearchPage with Exact ON',
      (tester) async {
        await tester.pumpWidget(buildTextScreen());
        await tester.pumpAndSettle();

        final pos = usfmWordOffset(tester);
        final gesture = await tester.startGesture(pos);
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
        await tester.pump(
          ChapterText.continuedLongPressDuration +
              const Duration(milliseconds: 50),
        );
        await gesture.up();
        await tester.pumpAndSettle();

        expect(find.text('Search'), findsOneWidget);
        await tester.tap(find.text('Search'));
        await tester.pumpAndSettle();

        expect(find.byType(SearchPage), findsOneWidget);
        expect(searchManager.isExactNotifier.value, isTrue);
        expect(searchManager.selectedBookIdNotifier.value, isNull);
        expect(searchManager.currentQuery, isNotEmpty);
        expect(searchManager.currentQuery.contains(' '), isFalse);
      },
    );

    testWidgets(
      'tapping Search with multi-word phrase appends trailing space and clears selection',
      (tester) async {
        await tester.pumpWidget(buildTextScreen());
        await tester.pumpAndSettle();

        final pos = usfmWordOffset(tester);
        final gesture = await tester.startGesture(pos);
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
        await tester.pump(
          ChapterText.continuedLongPressDuration +
              const Duration(milliseconds: 50),
        );
        await gesture.up();
        await tester.pumpAndSettle();

        // Simulate handle drag expanding to multi-word phrase via UsfmWidget's controller
        final usfmWidget = tester.widget<UsfmWidget>(
          find.descendant(
            of: find.byKey(const ValueKey('chapter_1_1')),
            matching: find.byType(UsfmWidget),
          ),
        );
        usfmWidget.selectionController.selectRange(1001001000, 1001001002);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Search'));
        await tester.pumpAndSettle();

        expect(find.byType(SearchPage), findsOneWidget);
        expect(searchManager.isExactNotifier.value, isTrue);
        expect(searchManager.currentQuery, equals('In the beginning '));
      },
    );

    testWidgets(
      'tapping Search with punctuation-only selection shows SnackBar and preserves selection',
      (tester) async {
        await tester.pumpWidget(buildTextScreen());
        await tester.pumpAndSettle();

        final chapterText = tester.widget<ChapterText>(
          find.byKey(const ValueKey('chapter_1_1')),
        );
        final controller = _PunctuationOnlySelectionController();
        controller.selectWord(1001001001);
        chapterText.onWordSelectionModeChanged!(true);
        chapterText.onSelectionChanged!(controller);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Search'));
        await tester.pumpAndSettle();

        expect(find.byType(SearchPage), findsNothing);
        expect(find.text('No searchable word selected'), findsOneWidget);
        expect(controller.hasSelection, isTrue);
      },
    );

    testWidgets(
      'tapping Hebrew in word-selection mode pre-selects word, while verse mode opens on first word',
      (tester) async {
        await tester.pumpWidget(buildTextScreen());
        await tester.pumpAndSettle();

        final pos = usfmWordOffset(tester);
        final gesture = await tester.startGesture(pos);
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
        await tester.pump(
          ChapterText.continuedLongPressDuration +
              const Duration(milliseconds: 50),
        );
        await gesture.up();
        await tester.pumpAndSettle();

        final usfmWidget = tester.widget<UsfmWidget>(
          find.descendant(
            of: find.byKey(const ValueKey('chapter_1_1')),
            matching: find.byType(UsfmWidget),
          ),
        );
        // Select "created" (0-based word index 4 in Gen 1:1)
        usfmWidget.selectionController.selectWord(1001001004);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Hebrew'));
        await tester.pumpAndSettle();

        final hgScreen = tester.widget<HebrewGreekScreen>(
          find.byType(HebrewGreekScreen),
        );
        expect(hgScreen.initialWordText, equals('created'));
        expect(hgScreen.initialWordIndex, equals(4));
        expect(find.text('bā·rā'), findsOneWidget);

        // Pop back and test normal verse mode
        await tester.pageBack();
        await tester.pumpAndSettle();

        final g2 = await tester.startGesture(pos);
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
        await g2.up();
        await tester.pumpAndSettle();

        await tester.tap(find.text('Hebrew'));
        await tester.pumpAndSettle();

        final hgScreenVerse = tester.widget<HebrewGreekScreen>(
          find.byType(HebrewGreekScreen),
        );
        expect(hgScreenVerse.initialWordText, isNull);
        expect(hgScreenVerse.initialWordIndex, isNull);
        expect(find.text('bə·rê·šîṯ'), findsOneWidget);
      },
    );

    testWidgets('swiping chapter page clears word-selection mode', (
      tester,
    ) async {
      await tester.pumpWidget(buildTextScreen());
      await tester.pumpAndSettle();

      final pos = usfmWordOffset(tester);
      final gesture = await tester.startGesture(pos);
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      await tester.pump(
        ChapterText.continuedLongPressDuration +
            const Duration(milliseconds: 50),
      );
      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.text('Search'), findsOneWidget);

      // Fling to next chapter
      await tester.fling(find.byType(PageView), const Offset(-500, 0), 1000);
      await tester.pumpAndSettle();

      expect(find.text('Search'), findsNothing);
    });
  });
}

class _PunctuationOnlySelectionController
    extends ScriptureSelectionController {
  @override
  String getSelectedText() => '—';
}
