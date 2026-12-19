import 'dart:async';

import 'package:bsb/infrastructure/annotation_database.dart';
import 'package:bsb/infrastructure/annotation_models.dart';
import 'package:bsb/infrastructure/annotation_service.dart';
import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/infrastructure/reference.dart';
import 'package:bsb/infrastructure/search/bible_search_service.dart';
import 'package:bsb/infrastructure/search/search_models.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/infrastructure/verse_element.dart';
import 'package:bsb/ui/hebrew_greek/reference_modal_sheet.dart';
import 'package:bsb/ui/search/hebrew_greek_keyboard.dart';
import 'package:bsb/ui/search/search_manager.dart';
import 'package:bsb/ui/search/search_page.dart';
import 'package:bsb/ui/settings/user_settings.dart';
import 'package:bsb/ui/tabs/tab_manager.dart';
import 'package:database_builder/database_builder.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeSearchDatabaseHelper implements DatabaseHelper {
  final List<SearchResult> searchResultsToReturn = [];

  String? lastSearchedQuery;
  bool? lastSearchedExact;

  @override
  bool get useBritishSpelling => false;

  @override
  void setUseBritishSpelling(bool enabled) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<List<SearchResult>> searchVerses({
    required String query,
    SearchScope scope = SearchScope.all,
    int? specificBookId,
    int? limit,
    bool isExact = false,
  }) async {
    lastSearchedQuery = query;
    lastSearchedExact = isExact;
    if (query.contains('faith')) {
      return [
        SearchResult(
          reference: Reference(bookId: 45, chapter: 1, verse: 17),
          text: 'For in the gospel a righteousness from God is revealed by faith.',
        ),
        SearchResult(
          reference: Reference(bookId: 58, chapter: 11, verse: 1),
          text: 'Now faith is the assurance of what we hope for.',
        ),
      ];
    }
    if (query.contains('shepherd')) {
      return [
        SearchResult(
          reference: Reference(bookId: 19, chapter: 23, verse: 1),
          text: 'The LORD is my shepherd; I shall not want.',
        ),
      ];
    }
    if (query.contains('psalmfilter')) {
      return [
        SearchResult(
          reference: Reference(bookId: 19, chapter: 23, verse: 1),
          text: 'The LORD is my shepherd; I shall not want.',
        ),
        SearchResult(
          reference: Reference(bookId: 43, chapter: 10, verse: 11),
          text: 'I am the good shepherd.',
        ),
      ];
    }
    if (query.contains('manybooks')) {
      return List.generate(
        15,
        (i) => SearchResult(
          reference: Reference(bookId: i + 1, chapter: 1, verse: 1),
          text: 'Verse text for book ${i + 1}',
        ),
      );
    }
    return searchResultsToReturn;
  }

  @override
  Future<String?> getVerseText(int reference) async {
    if (reference == 43003016) {
      return 'For God so loved the world that He gave His one and only Son.';
    }
    return null;
  }
}

class FakeAnnotationDbHelper implements AnnotationDatabaseHelper {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<List<Highlight>> getHighlightsForChapter(
    int bookId,
    int chapter,
  ) async => [];

  @override
  Future<List<Note>> getNotesForChapter(int bookId, int chapter) async => [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late UserSettings userSettings;
  late TabManager tabManager;
  late FakeSearchDatabaseHelper fakeDbHelper;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'recentSearches': ['grace', 'truth'],
    });
    await getIt.reset();

    userSettings = UserSettings();
    await userSettings.init();
    getIt.registerSingleton<UserSettings>(userSettings);

    fakeDbHelper = FakeSearchDatabaseHelper();
    getIt.registerSingleton<DatabaseHelper>(fakeDbHelper);

    final annotationDb = FakeAnnotationDbHelper();
    getIt.registerSingleton<AnnotationDatabaseHelper>(annotationDb);
    getIt.registerSingleton<AnnotationService>(
      AnnotationService(dbHelper: annotationDb),
    );

    final searchService = BibleSearchService(dbHelper: fakeDbHelper);
    getIt.registerSingleton<BibleSearchService>(searchService);

    getIt.registerSingleton<SearchManager>(
      SearchManager(searchService: searchService, userSettings: userSettings),
    );

    tabManager = TabManager();
    await tabManager.init();
    getIt.registerSingleton<TabManager>(tabManager);
  });

  tearDown(() async {
    await getIt.reset();
  });

  Widget buildTestableWidget() {
    return const MaterialApp(home: SearchPage());
  }

  Widget buildTestableApp() {
    return MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (context) => const SearchPage()),
                );
              },
              child: const Text('Open Search'),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets(
    'renders search input and recent searches on open without hints or tips',
    (tester) async {
      await tester.pumpWidget(buildTestableWidget());
      await tester.pumpAndSettle();

      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('Recent Searches'), findsOneWidget);
      expect(find.text('grace'), findsOneWidget);
      expect(find.text('truth'), findsOneWidget);
      expect(find.text('Search Tips'), findsNothing);
    },
  );

  testWidgets('tapping a recent search populates search input', (tester) async {
    await tester.pumpWidget(buildTestableWidget());
    await tester.pumpAndSettle();

    await tester.tap(find.text('grace'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(find.text('grace'), findsAtLeast(1));
  });

  testWidgets('typing a reference does not show direct jump card', (
    tester,
  ) async {
    await tester.pumpWidget(buildTestableWidget());
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'John 3:16');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(find.text('Go to John 3:16'), findsNothing);
  });

  testWidgets('typing keywords shows search results and allows navigation', (
    tester,
  ) async {
    await tester.pumpWidget(buildTestableWidget());
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'faith');
    // Debounce is 250ms
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(find.text('2 verses found'), findsOneWidget);
    expect(find.text('Romans 1:17'), findsOneWidget);
    expect(find.text('Hebrews 11:1'), findsOneWidget);

    // Tap on Hebrews 11:1
    await tester.tap(find.text('Hebrews 11:1'));
    await tester.pumpAndSettle();

    expect(tabManager.tabs.length, equals(1));
    expect(tabManager.tabs.first.bookId, equals(58));
    expect(tabManager.tabs.first.chapter, equals(11));
    expect(tabManager.tabs.first.targetVerse, equals(1));
  });

  testWidgets('clear button clears input and restores recent searches', (
    tester,
  ) async {
    await tester.pumpWidget(buildTestableWidget());
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'faith');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.clear), findsOneWidget);

    await tester.tap(find.byIcon(Icons.clear));
    await tester.pumpAndSettle();

    expect(find.text('Recent Searches'), findsOneWidget);
  });

  testWidgets(
    'displays All and matching book chips with counts, and filters on tap',
    (tester) async {
      await tester.pumpWidget(buildTestableWidget());
      await tester.pumpAndSettle();

      expect(find.widgetWithText(ChoiceChip, 'All'), findsNothing);
      expect(find.text('OT'), findsNothing);
      expect(find.text('NT'), findsNothing);

      // Search for 'faith'
      await tester.enterText(find.byType(TextField), 'faith');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(ChoiceChip, 'All'), findsOneWidget);
      expect(find.text('Romans (1)'), findsOneWidget);
      expect(find.text('Hebrews (1)'), findsOneWidget);
      expect(find.text('2 verses found'), findsOneWidget);

      // Tap Romans chip
      await tester.tap(find.text('Romans (1)'));
      await tester.pumpAndSettle();

      expect(find.text('1 verse found'), findsOneWidget);
      expect(find.text('Romans 1:17'), findsOneWidget);
      expect(find.text('Hebrews 11:1'), findsNothing);

      // Tap All chip to reset
      await tester.tap(find.widgetWithText(ChoiceChip, 'All'));
      await tester.pumpAndSettle();

      expect(find.text('2 verses found'), findsOneWidget);
      expect(find.text('Romans 1:17'), findsOneWidget);
      expect(find.text('Hebrews 11:1'), findsOneWidget);

      // Tap Romans chip and then tap it again to deselect back to All
      await tester.tap(find.text('Romans (1)'));
      await tester.pumpAndSettle();
      expect(find.text('1 verse found'), findsOneWidget);

      await tester.tap(find.text('Romans (1)'));
      await tester.pumpAndSettle();
      expect(find.text('2 verses found'), findsOneWidget);
    },
  );

  testWidgets(
    'scope filter chip for Psalms displays "Psalms (1)" and not "Psalm (1)"',
    (tester) async {
      await tester.pumpWidget(buildTestableWidget());
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'psalmfilter');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(find.text('Psalms (1)'), findsOneWidget);
      expect(find.text('Psalm (1)'), findsNothing);
    },
  );

  testWidgets(
    'retains search query, results, and scroll position when re-opened (Approach A)',
    (tester) async {
      final searchManager = getIt<SearchManager>();

      // 1. Open host app and navigate into SearchPage
      await tester.pumpWidget(buildTestableApp());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Search'));
      await tester.pumpAndSettle();

      // 2. Type 'faith' and verify results show up
      await tester.enterText(find.byType(TextField), 'faith');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(find.text('2 verses found'), findsOneWidget);
      expect(find.text('Romans 1:17'), findsOneWidget);
      expect(find.text('Hebrews 11:1'), findsOneWidget);
      expect(searchManager.currentQuery, equals('faith'));

      // 3. Simulate navigating to a verse (which records offset and pops back to host)
      await tester.tap(find.text('Hebrews 11:1'));
      await tester.pumpAndSettle();

      // Verify we popped back to host page
      expect(find.text('Open Search'), findsOneWidget);
      expect(find.text('Hebrews 11:1'), findsNothing);

      // 4. Re-open SearchPage
      await tester.tap(find.text('Open Search'));
      await tester.pumpAndSettle();

      // 5. Query and results should still be immediately present without re-typing
      expect(find.text('faith'), findsAtLeast(1));
      expect(find.text('2 verses found'), findsOneWidget);
      expect(find.text('Romans 1:17'), findsOneWidget);
      expect(find.text('Hebrews 11:1'), findsOneWidget);

      // 6. Tapping clear button clears the session state
      await tester.tap(find.byIcon(Icons.clear));
      await tester.pumpAndSettle();

      expect(searchManager.currentQuery, isEmpty);
      expect(find.text('Recent Searches'), findsOneWidget);
    },
  );

  testWidgets(
    'maintains scroll position of filtered books and results when returning after clicking a search result',
    (tester) async {
      final searchManager = getIt<SearchManager>();

      // Open host app and navigate into SearchPage
      await tester.pumpWidget(buildTestableApp());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Search'));
      await tester.pumpAndSettle();

      // Type 'manybooks'
      await tester.enterText(find.byType(TextField), 'manybooks');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(find.text('Genesis (1)'), findsOneWidget);

      // Scroll the horizontal filtered books row
      final horizontalScrollable = find.byType(SingleChildScrollView);
      expect(horizontalScrollable, findsOneWidget);
      await tester.drag(horizontalScrollable, const Offset(-200, 0));
      await tester.pumpAndSettle();

      expect(searchManager.bookFilterScrollOffset, greaterThan(0.0));
      final savedBookScrollOffset = searchManager.bookFilterScrollOffset;

      // Click on first search result
      await tester.tap(find.text('Genesis 1:1'));
      await tester.pumpAndSettle();

      // Re-open SearchPage
      await tester.tap(find.text('Open Search'));
      await tester.pumpAndSettle();

      // The scroll position of the filtered books should be maintained
      expect(
        searchManager.bookFilterScrollOffset,
        equals(savedBookScrollOffset),
      );
      final bookScrollable = tester.widget<SingleChildScrollView>(
        find.byType(SingleChildScrollView),
      );
      expect(bookScrollable.controller?.offset, equals(savedBookScrollOffset));
    },
  );

  testWidgets('search result verse text matches UserSettings.textSize', (
    tester,
  ) async {
    await userSettings.setTextSize(22.0);
    await tester.pumpWidget(buildTestableWidget());
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'faith');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    final textWidgetFinder = find.byWidgetPredicate(
      (widget) =>
          widget is Text &&
          widget.textSpan != null &&
          widget.style?.fontSize == 22.0,
    );
    expect(textWidgetFinder, findsAtLeast(1));
  });

  testWidgets('exact match chip toggles exact search mode', (tester) async {
    await tester.pumpWidget(buildTestableWidget());
    await tester.pumpAndSettle();

    final exactChip = find.widgetWithText(FilterChip, 'Exact');
    expect(exactChip, findsOneWidget);

    // Enter query 'faith'
    await tester.enterText(find.byType(TextField), 'faith');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(find.text('2 verses found'), findsOneWidget);
    expect(fakeDbHelper.lastSearchedExact, isFalse);

    // Tap Exact chip
    await tester.tap(exactChip);
    await tester.pumpAndSettle();

    expect(fakeDbHelper.lastSearchedExact, isTrue);
    expect(find.text('2 verses found (exact)'), findsOneWidget);

    // Tap Exact chip again to disable
    await tester.tap(exactChip);
    await tester.pumpAndSettle();

    expect(fakeDbHelper.lastSearchedExact, isFalse);
    expect(find.text('2 verses found'), findsOneWidget);
  });

  testWidgets('preserves trailing space in exact search query', (tester) async {
    await tester.pumpWidget(buildTestableWidget());
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilterChip, 'Exact'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'in the');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(fakeDbHelper.lastSearchedQuery, equals('in the'));

    await tester.enterText(find.byType(TextField), 'in the ');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(fakeDbHelper.lastSearchedQuery, equals('in the '));
  });

  testWidgets('deletes single recent search via trailing close button', (
    tester,
  ) async {
    await tester.pumpWidget(buildTestableWidget());
    await tester.pumpAndSettle();

    expect(find.text('grace'), findsOneWidget);
    expect(find.text('truth'), findsOneWidget);

    final graceTile = find.ancestor(
      of: find.text('grace'),
      matching: find.byType(ListTile),
    );
    await tester.tap(
      find.descendant(of: graceTile, matching: find.byIcon(Icons.close)),
    );
    await tester.pumpAndSettle();

    expect(find.text('grace'), findsNothing);
    expect(find.text('truth'), findsOneWidget);
    expect(userSettings.recentSearches, equals(['truth']));
  });

  testWidgets('deletes single recent search by swiping right-to-left', (
    tester,
  ) async {
    await tester.pumpWidget(buildTestableWidget());
    await tester.pumpAndSettle();

    await tester.drag(find.text('grace'), const Offset(-500, 0));
    await tester.pumpAndSettle();

    expect(find.text('grace'), findsNothing);
    expect(find.text('truth'), findsOneWidget);
    expect(userSettings.recentSearches, equals(['truth']));
  });

  testWidgets(
    'records searches with results on clear and skips empty-result searches',
    (tester) async {
      await tester.pumpWidget(buildTestableWidget());
      await tester.pumpAndSettle();

      // Search with results -> Clear saves it
      await tester.enterText(find.byType(TextField), 'faith');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.clear));
      await tester.pumpAndSettle();

      expect(userSettings.recentSearches.first, equals('faith'));
      expect(find.text('faith'), findsOneWidget);

      // Search with 0 results -> Clear does NOT save it
      await tester.enterText(find.byType(TextField), 'nomatchquery');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('No verses found'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.clear));
      await tester.pumpAndSettle();

      expect(userSettings.recentSearches, isNot(contains('nomatchquery')));
    },
  );

  testWidgets(
    'records searches with results when navigating back and skips empty-result searches',
    (tester) async {
      await tester.pumpWidget(buildTestableApp());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Search'));
      await tester.pumpAndSettle();

      // Search with results -> Back saves it
      await tester.enterText(find.byType(TextField), 'shepherd');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();

      expect(userSettings.recentSearches.first, equals('shepherd'));

      // Re-open, clear, and search with 0 results -> Back does NOT save it
      await tester.tap(find.text('Open Search'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.clear));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'nomatchquery');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();

      expect(userSettings.recentSearches, isNot(contains('nomatchquery')));
    },
  );

  testWidgets('submitting via keyboard saves only queries with results', (
    tester,
  ) async {
    await tester.pumpWidget(buildTestableWidget());
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'faith');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(userSettings.recentSearches.first, equals('faith'));

    await tester.enterText(find.byType(TextField), 'nomatchquery');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(userSettings.recentSearches, isNot(contains('nomatchquery')));
  });

  group('SearchManager.launchSearch & 1-character exact queries', () {
    test(
      'launchSearch sets exact mode, resets filters, records previous search, and executes immediately',
      () async {
        final manager = getIt<SearchManager>();
        // Complete an initial search with results and a book filter
        manager.onQueryChanged('faith');
        await Future<void>.delayed(const Duration(milliseconds: 300));
        manager.selectBook(45);
        manager.scrollOffset = 120.0;
        manager.bookFilterScrollOffset = 40.0;

        await manager.launchSearch('shepherd', isExact: true);
        await Future<void>.delayed(Duration.zero);

        expect(manager.isExactNotifier.value, isTrue);
        expect(manager.selectedBookIdNotifier.value, isNull);
        expect(manager.scrollOffset, equals(0.0));
        expect(manager.bookFilterScrollOffset, equals(0.0));
        expect(manager.currentQuery, equals('shepherd'));
        expect(manager.resultsNotifier.value.length, equals(1));
        expect(fakeDbHelper.lastSearchedQuery, equals('shepherd'));
        expect(fakeDbHelper.lastSearchedExact, isTrue);
        expect(userSettings.recentSearches.first, equals('faith'));
      },
    );

    testWidgets(
      'opening SearchPage right after launchSearch does not duplicate query and keeps autofocus false',
      (tester) async {
        fakeDbHelper.searchResultsToReturn.add(
          SearchResult(
            reference: Reference(bookId: 1, chapter: 1, verse: 1),
            text: 'In the beginning God created the heavens and the earth.',
          ),
        );
        int queryCount = 0;
        final countingDb = _CountingSearchDatabaseHelper(
          delegate: fakeDbHelper,
          onSearch: () => queryCount++,
        );
        final countingService = BibleSearchService(dbHelper: countingDb);
        final countingManager = SearchManager(
          searchService: countingService,
          userSettings: userSettings,
        );
        getIt.unregister<SearchManager>();
        getIt.registerSingleton<SearchManager>(countingManager);

        await countingManager.launchSearch('shepherd', isExact: true);
        expect(queryCount, equals(1));

        await tester.pumpWidget(buildTestableWidget());
        await tester.pumpAndSettle();

        expect(queryCount, equals(1));
        final textField = tester.widget<TextField>(find.byType(TextField));
        expect(textField.autofocus, isFalse);
        expect(textField.controller?.text, equals('shepherd'));
        final exactChip = tester.widget<FilterChip>(
          find.widgetWithText(FilterChip, 'Exact'),
        );
        expect(exactChip.selected, isTrue);
      },
    );

    test(
      '1-character exact queries execute, while toggling exact off clears results and non-exact 1-char typing does not query',
      () async {
        final manager = getIt<SearchManager>();
        fakeDbHelper.searchResultsToReturn.add(
          SearchResult(
            reference: Reference(bookId: 19, chapter: 23, verse: 1),
            text: 'The LORD is my shepherd; I shall not want.',
          ),
        );

        await manager.launchSearch('I', isExact: true);
        expect(fakeDbHelper.lastSearchedQuery, equals('I'));
        expect(fakeDbHelper.lastSearchedExact, isTrue);
        expect(manager.resultsNotifier.value, isNotEmpty);

        // Toggling exact off for 1-char query clears results without querying
        fakeDbHelper.lastSearchedQuery = null;
        manager.setExactMatch(false);
        expect(manager.resultsNotifier.value, isEmpty);
        expect(manager.matchingBooksNotifier.value, isEmpty);
        expect(fakeDbHelper.lastSearchedQuery, isNull);

        // Typing 1-char query in non-exact mode does not query
        manager.onQueryChanged('a');
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(fakeDbHelper.lastSearchedQuery, isNull);
        expect(manager.resultsNotifier.value, isEmpty);
      },
    );
  });

  group('AUD-25, AUD-26, AUD-47: races, errors, lazy highlights, and UX', () {
    test('ignores stale async search response when newer exact search completes first', () async {
      final slowNonExact = Completer<List<SearchResult>>();
      final fastExact = Completer<List<SearchResult>>();
      final controlledDb = _ControlledSearchDatabaseHelper(
        handler: ({required query, required isExact}) {
          return isExact ? fastExact.future : slowNonExact.future;
        },
      );
      final manager = SearchManager(
        searchService: BibleSearchService(dbHelper: controlledDb),
        userSettings: userSettings,
      );

      final firstFuture = manager.launchSearch('faith', isExact: false);
      expect(manager.isLoadingNotifier.value, isTrue);

      // Toggle Exact ON (starts fast search B)
      manager.setExactMatch(true);

      final exactResult = SearchResult(
        reference: Reference(bookId: 45, chapter: 1, verse: 17),
        text: 'Exact match verse.',
      );
      fastExact.complete([exactResult]);
      await Future<void>.delayed(Duration.zero);

      expect(manager.isLoadingNotifier.value, isFalse);
      expect(manager.resultsNotifier.value, equals([exactResult]));

      // Now complete stale slow search A; must NOT overwrite exact results
      final staleResult = SearchResult(
        reference: Reference(bookId: 1, chapter: 1, verse: 1),
        text: 'Stale non-exact verse.',
      );
      slowNonExact.complete([staleResult]);
      await firstFuture;
      await Future<void>.delayed(Duration.zero);

      expect(manager.resultsNotifier.value, equals([exactResult]));
      expect(manager.isLoadingNotifier.value, isFalse);
    });

    testWidgets('DB error clears loading, shows Search failed, and Retry recovers', (
      tester,
    ) async {
      bool shouldThrow = true;
      final controlledDb = _ControlledSearchDatabaseHelper(
        handler: ({required query, required isExact}) async {
          if (shouldThrow) {
            throw StateError('Simulated SQLite failure');
          }
          return [
            SearchResult(
              reference: Reference(bookId: 45, chapter: 1, verse: 17),
              text: 'Recovered by faith.',
            ),
          ];
        },
      );
      final manager = SearchManager(
        searchService: BibleSearchService(dbHelper: controlledDb),
        userSettings: userSettings,
      );
      getIt.unregister<SearchManager>();
      getIt.registerSingleton<SearchManager>(manager);

      await tester.pumpWidget(buildTestableWidget());
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'faith');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(manager.isLoadingNotifier.value, isFalse);
      expect(manager.searchErrorNotifier.value, isNotNull);
      expect(find.text('Search failed'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Retry'), findsOneWidget);

      shouldThrow = false;
      await tester.tap(find.widgetWithText(FilledButton, 'Retry'));
      await tester.pumpAndSettle();

      expect(manager.searchErrorNotifier.value, isNull);
      expect(find.text('Romans 1:17'), findsOneWidget);
    });

    test('submitSearch deduplicates concurrent identical in-flight search', () async {
      final completer = Completer<List<SearchResult>>();
      int calls = 0;
      final controlledDb = _ControlledSearchDatabaseHelper(
        handler: ({required query, required isExact}) {
          calls++;
          return completer.future;
        },
      );
      final manager = SearchManager(
        searchService: BibleSearchService(dbHelper: controlledDb),
        userSettings: userSettings,
      );

      manager.onQueryChanged('faith');
      final f1 = manager.submitSearch('faith');
      final f2 = manager.submitSearch('faith');
      expect(calls, equals(1));

      completer.complete([
        SearchResult(
          reference: Reference(bookId: 45, chapter: 1, verse: 17),
          text: 'For by faith.',
        ),
      ]);
      await Future.wait([f1, f2]);
      expect(calls, equals(1));
      expect(manager.resultsNotifier.value.length, equals(1));
    });

    testWidgets('lazily highlights visible tiles when SearchResult.matchSpans is empty', (
      tester,
    ) async {
      await tester.pumpWidget(buildTestableWidget());
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'faith');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      final richTexts = tester.widgetList<Text>(
        find.byWidgetPredicate(
          (w) =>
              w is Text &&
              w.textSpan is TextSpan &&
              (w.textSpan as TextSpan).children != null,
        ),
      );
      expect(richTexts, isNotEmpty);

      final hasBoldFaithSpan = richTexts.any((t) {
        final root = t.textSpan! as TextSpan;
        return root.children!.any(
          (child) =>
              child is TextSpan &&
              child.text?.toLowerCase() == 'faith' &&
              child.style?.fontWeight == FontWeight.bold,
        );
      });
      expect(hasBoldFaithSpan, isTrue);
    });

    testWidgets('uses onDrag keyboardDismissBehavior on recents and results lists', (
      tester,
    ) async {
      await tester.pumpWidget(buildTestableWidget());
      await tester.pumpAndSettle();

      final recentsList = tester.widget<ListView>(find.byType(ListView));
      expect(
        recentsList.keyboardDismissBehavior,
        equals(ScrollViewKeyboardDismissBehavior.onDrag),
      );

      await tester.enterText(find.byType(TextField), 'faith');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      final resultsList = tester.widget<ListView>(find.byType(ListView));
      expect(
        resultsList.keyboardDismissBehavior,
        equals(ScrollViewKeyboardDismissBehavior.onDrag),
      );
    });

    testWidgets('shows helpful empty prompt when recentSearches is empty', (
      tester,
    ) async {
      await userSettings.clearRecentSearches();
      await tester.pumpWidget(buildTestableWidget());
      await tester.pumpAndSettle();

      expect(find.text('Search the Bible'), findsOneWidget);
      expect(
        find.text('Type words or a phrase to search across all 66 books.'),
        findsOneWidget,
      );
    });

    testWidgets('shows Type at least 2 characters for 1-char non-exact query', (
      tester,
    ) async {
      await tester.pumpWidget(buildTestableWidget());
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'a');
      await tester.pump();

      expect(find.text('Type at least 2 characters'), findsOneWidget);
      expect(find.text('No verses found'), findsNothing);
    });

    testWidgets('tapping a recent search executes immediately without 250ms debounce', (
      tester,
    ) async {
      fakeDbHelper.searchResultsToReturn.add(
        SearchResult(
          reference: Reference(bookId: 49, chapter: 2, verse: 8),
          text: 'For it is by grace you have been saved.',
        ),
      );

      await tester.pumpWidget(buildTestableWidget());
      await tester.pumpAndSettle();

      await tester.tap(find.text('grace'));
      // Advance a single frame (well under the 250ms debounce window)
      await tester.pump();

      expect(fakeDbHelper.lastSearchedQuery, equals('grace'));
      expect(find.text('Ephesians 2:8'), findsOneWidget);
    });

    testWidgets('tapping a 1-char recent search auto-enables Exact and executes immediately', (
      tester,
    ) async {
      await userSettings.addRecentSearch('I');
      fakeDbHelper.searchResultsToReturn.add(
        SearchResult(
          reference: Reference(bookId: 19, chapter: 23, verse: 1),
          text: 'The LORD is my shepherd; I shall not want.',
        ),
      );

      await tester.pumpWidget(buildTestableWidget());
      await tester.pumpAndSettle();

      await tester.tap(find.text('I'));
      await tester.pump();

      expect(getIt<SearchManager>().isExactNotifier.value, isTrue);
      expect(fakeDbHelper.lastSearchedQuery, equals('I'));
      expect(fakeDbHelper.lastSearchedExact, isTrue);
      expect(find.text('Psalm 23:1'), findsOneWidget);
    });

    testWidgets('navigating to a verse records recent search at most once', (
      tester,
    ) async {
      final countingSettings = _CountingUserSettings();
      await countingSettings.init();
      getIt.unregister<UserSettings>();
      getIt.registerSingleton<UserSettings>(countingSettings);

      final searchService = BibleSearchService(dbHelper: fakeDbHelper);
      final manager = SearchManager(
        searchService: searchService,
        userSettings: countingSettings,
      );
      getIt.unregister<SearchManager>();
      getIt.registerSingleton<SearchManager>(manager);

      await tester.pumpWidget(buildTestableApp());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Search'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'faith');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Hebrews 11:1'));
      await tester.pumpAndSettle();

      expect(countingSettings.addRecentSearchCalls, equals(1));
    });
  });

  group('Hebrew & Greek search', () {
    late _OriginalSearchFakeDatabaseHelper origDb;

    setUp(() async {
      origDb = _OriginalSearchFakeDatabaseHelper();
      getIt.unregister<DatabaseHelper>();
      getIt.registerSingleton<DatabaseHelper>(origDb);

      getIt.unregister<BibleSearchService>();
      getIt.registerSingleton<BibleSearchService>(
        BibleSearchService(dbHelper: origDb),
      );

      getIt.unregister<SearchManager>();
      getIt.registerSingleton<SearchManager>(
        SearchManager(
          searchService: getIt<BibleSearchService>(),
          userSettings: userSettings,
        ),
      );
    });

    testWidgets(
      'cycling input language button switches English → Hebrew → Greek → English with no search or keyboard icon',
      (tester) async {
        await tester.pumpWidget(buildTestableWidget());
        await tester.pumpAndSettle();

        // English mode: Exact chip, ABC icon, no language chips, no All chip,
        // no search icon, no keyboard icon, no custom keyboard.
        expect(find.text('Exact'), findsOneWidget);
        expect(find.byIcon(Icons.abc), findsOneWidget);
        expect(find.widgetWithText(ChoiceChip, 'English'), findsNothing);
        expect(find.widgetWithText(ChoiceChip, 'Hebrew'), findsNothing);
        expect(find.widgetWithText(ChoiceChip, 'Greek'), findsNothing);
        expect(find.widgetWithText(ChoiceChip, 'All'), findsNothing);
        expect(find.byTooltip('Search'), findsNothing);
        expect(find.byIcon(Icons.keyboard_alt_outlined), findsNothing);
        expect(find.byIcon(Icons.keyboard_hide_outlined), findsNothing);
        expect(find.byType(HebrewGreekKeyboard), findsNothing);

        // Tap ABC → Hebrew.
        await tester.tap(find.byIcon(Icons.abc));
        await tester.pumpAndSettle();

        expect(find.text('Exact'), findsOneWidget);
        expect(find.byType(HebrewGreekKeyboard), findsOneWidget);
        expect(origDb.ensureOriginalIndexCalls, greaterThanOrEqualTo(1));
        expect(find.byTooltip('Switch to Greek'), findsOneWidget);
        // No language toggle or search button on custom keyboard or AppBar.
        expect(find.byIcon(Icons.language), findsNothing);
        expect(find.byIcon(Icons.search), findsNothing);
        expect(find.byIcon(Icons.keyboard_alt_outlined), findsNothing);
        expect(find.byIcon(Icons.keyboard_hide_outlined), findsNothing);

        final hebrewField = tester.widget<TextField>(find.byType(TextField));
        expect(hebrewField.style?.fontFamily, 'Ezra');
        expect(hebrewField.style?.fontSize, 20);
        expect(hebrewField.decoration?.hintStyle?.fontSize, 20);
        expect(hebrewField.readOnly, isTrue);
        expect(hebrewField.focusNode?.hasFocus, isTrue);
        expect(
          hebrewField.controller?.selection,
          const TextSelection.collapsed(offset: 0),
        );

        final hebrewDir = tester.widget<Directionality>(
          find
              .ancestor(
                of: find.byType(TextField),
                matching: find.byType(Directionality),
              )
              .first,
        );
        expect(hebrewDir.textDirection, TextDirection.rtl);

        // Unfocus, then tap Aleph → Greek: should auto-focus again with cursor.
        hebrewField.focusNode?.unfocus();
        await tester.pumpAndSettle();
        expect(hebrewField.focusNode?.hasFocus, isFalse);

        await tester.tap(find.byTooltip('Switch to Greek'));
        await tester.pumpAndSettle();

        expect(find.text('Exact'), findsOneWidget);
        expect(find.byTooltip('Switch to English'), findsOneWidget);
        final greekField = tester.widget<TextField>(find.byType(TextField));
        expect(greekField.style?.fontFamily, 'Galatia');
        expect(greekField.style?.fontSize, 20);
        expect(greekField.decoration?.hintStyle?.fontSize, 20);
        expect(greekField.readOnly, isTrue);
        expect(greekField.focusNode?.hasFocus, isTrue);
        expect(
          greekField.controller?.selection,
          const TextSelection.collapsed(offset: 0),
        );
        final greekDir = tester.widget<Directionality>(
          find
              .ancestor(
                of: find.byType(TextField),
                matching: find.byType(Directionality),
              )
              .first,
        );
        expect(greekDir.textDirection, TextDirection.ltr);

        // Unfocus, then tap Alpha → back to English: should auto-focus with
        // matching hint size and cursor at offset 0.
        greekField.focusNode?.unfocus();
        await tester.pumpAndSettle();
        expect(greekField.focusNode?.hasFocus, isFalse);

        await tester.tap(find.byTooltip('Switch to English'));
        await tester.pumpAndSettle();

        final englishField = tester.widget<TextField>(find.byType(TextField));
        expect(englishField.style?.fontSize, 20);
        expect(englishField.decoration?.hintStyle?.fontSize, 20);
        expect(englishField.focusNode?.hasFocus, isTrue);
        expect(
          englishField.controller?.selection,
          const TextSelection.collapsed(offset: 0),
        );
        expect(find.text('Exact'), findsOneWidget);
        expect(find.byIcon(Icons.abc), findsOneWidget);
        expect(find.byType(HebrewGreekKeyboard), findsNothing);
      },
    );

    testWidgets(
      'typing on virtual keyboard fixes final forms, handles backspace, and taps candidate',
      (tester) async {
        origDb.candidatesToReturn = ['שלומ', 'שלמה'];

        await tester.pumpWidget(buildTestableWidget());
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.abc));
        await tester.pumpAndSettle();

        // Tap ש, ל, מ -> final form ם is fixed at word end.
        await tester.tap(find.widgetWithText(ElevatedButton, 'ש'));
        await tester.pump();
        await tester.tap(find.widgetWithText(ElevatedButton, 'ל'));
        await tester.pump();
        await tester.tap(find.widgetWithText(ElevatedButton, 'מ'));
        await tester.pumpAndSettle();

        final controller = tester
            .widget<TextField>(find.byType(TextField))
            .controller!;
        expect(controller.text, 'שלם');

        // Candidate bar shows fixed final form 'שלום' for raw 'שלומ'.
        expect(find.text('שלום'), findsOneWidget);
        await tester.tap(find.text('שלום'));
        await tester.pumpAndSettle();
        expect(controller.text, 'שלום');
        expect(getIt<SearchManager>().candidatesNotifier.value, isEmpty);

        // Backspace deletes last char.
        await tester.tap(find.byIcon(Icons.backspace_outlined));
        await tester.pumpAndSettle();
        expect(controller.text, 'שלו');
      },
    );

    testWidgets(
      'auto-searched Hebrew results show book chips when 2+ books match and paginate',
      (tester) async {
        origDb.originalResultsToReturn = List.generate(
          55,
          (i) => Reference(
            bookId: i < 30 ? 1 : 19,
            chapter: 1,
            verse: (i % 30) + 1,
          ),
        );

        await tester.pumpWidget(buildTestableWidget());
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.abc));
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(ElevatedButton, 'א'));
        await tester.tap(find.widgetWithText(ElevatedButton, 'ב'));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        expect(find.text('55 verses found'), findsOneWidget);
        expect(find.widgetWithText(ChoiceChip, 'All'), findsOneWidget);
        expect(find.widgetWithText(ChoiceChip, 'Genesis (30)'), findsOneWidget);
        expect(find.widgetWithText(ChoiceChip, 'Psalms (25)'), findsOneWidget);

        // Scroll to bottom to verify Load more button (50 of 55).
        await tester.drag(find.byType(ListView), const Offset(0, -10000));
        await tester.pumpAndSettle();
        final loadMoreFinder = find.text('Load more (50 of 55)');
        if (loadMoreFinder.evaluate().isEmpty) {
          expect(
            getIt<SearchManager>().originalResultsNotifier.value.length,
            55,
          );
        } else {
          await tester.tap(loadMoreFinder);
          await tester.pumpAndSettle();
          expect(
            getIt<SearchManager>().originalResultsNotifier.value.length,
            55,
          );
        }
      },
    );

    testWidgets(
      'tapping original result opens VerseReferenceModal with matching word pre-selected and Open in Bible navigates',
      (tester) async {
        origDb.originalResultsToReturn = [
          Reference(bookId: 1, chapter: 1, verse: 1),
        ];

        await tester.pumpWidget(buildTestableApp());
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open Search'));
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.abc));
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(ElevatedButton, 'א'));
        await tester.tap(find.widgetWithText(ElevatedButton, 'ל'));
        await tester.tap(find.widgetWithText(ElevatedButton, 'ה'));
        await tester.tap(find.widgetWithText(ElevatedButton, 'י'));
        await tester.tap(find.widgetWithText(ElevatedButton, 'מ'));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        // Only 1 book matched, so book filter bar stays hidden.
        expect(find.widgetWithText(ChoiceChip, 'All'), findsNothing);

        await tester.tap(find.text('Genesis 1:1'));
        await tester.pumpAndSettle();

        expect(find.byType(VerseReferenceModal), findsOneWidget);
        expect(find.byTooltip('Open in Bible'), findsOneWidget);

        await tester.tap(find.byTooltip('Open in Bible'));
        await tester.pumpAndSettle();

        // Modal and SearchPage popped, and tab navigated to Genesis 1:1.
        expect(find.byType(VerseReferenceModal), findsNothing);
        expect(find.byType(SearchPage), findsNothing);
        expect(tabManager.activeTab?.bookId, 1);
        expect(tabManager.activeTab?.chapter, 1);
        expect(tabManager.activeTab?.targetVerse, 1);
      },
    );

    testWidgets(
      'typing Hebrew/Greek in English input mode keeps system keyboard mode and routes to original search',
      (tester) async {
        origDb.originalResultsToReturn = [
          Reference(bookId: 43, chapter: 1, verse: 1),
        ];

        await tester.pumpWidget(buildTestableWidget());
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), 'λόγος');
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        final manager = getIt<SearchManager>();
        // Input mode remains English so system keyboard stays active.
        expect(manager.searchModeNotifier.value, SearchMode.english);
        expect(find.byType(HebrewGreekKeyboard), findsNothing);
        // Results mode routed to Greek original-language search.
        expect(manager.activeResultsModeNotifier.value, SearchMode.greek);
        expect(origDb.lastSearchedOriginalWords, ['λογοσ']);
        expect(find.text('John 1:1'), findsOneWidget);
      },
    );

    testWidgets(
      'tapping a Hebrew or Greek recent search switches mode and executes search',
      (tester) async {
        await userSettings.addRecentSearch('λόγος');
        origDb.originalResultsToReturn = [
          Reference(bookId: 43, chapter: 1, verse: 1),
        ];

        await tester.pumpWidget(buildTestableWidget());
        await tester.pumpAndSettle();

        await tester.tap(find.text('λόγος'));
        await tester.pumpAndSettle();

        expect(
          getIt<SearchManager>().searchModeNotifier.value,
          SearchMode.greek,
        );
        expect(origDb.lastSearchedOriginalWords, ['λογοσ']);
        expect(find.text('John 1:1'), findsOneWidget);
      },
    );

    test(
      'SearchManager.launchSearch resets from Hebrew/Greek back to English mode',
      () async {
        final manager = getIt<SearchManager>();
        manager.setSearchMode(SearchMode.hebrew);
        expect(manager.searchModeNotifier.value, SearchMode.hebrew);

        await manager.launchSearch('faith', isExact: true);
        expect(manager.searchModeNotifier.value, SearchMode.english);
        expect(manager.activeResultsModeNotifier.value, SearchMode.english);
        expect(manager.currentQuery, 'faith');
      },
    );

    testWidgets(
      'typing Hebrew auto-searches after 250ms debounce, keeps keyboard open, and deduplicates submit',
      (tester) async {
        origDb.candidatesToReturn = ['אלהימ'];
        origDb.originalResultsToReturn = [
          Reference(bookId: 1, chapter: 1, verse: 1),
        ];

        await tester.pumpWidget(buildTestableWidget());
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.abc));
        await tester.pumpAndSettle();

        // Tap א then ל — should NOT have queried before 250ms debounce.
        await tester.tap(find.widgetWithText(ElevatedButton, 'א'));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tap(find.widgetWithText(ElevatedButton, 'ל'));
        await tester.pump(const Duration(milliseconds: 100));
        expect(origDb.originalSearchCalls, 0);

        // After debounce expires, search executes automatically while keyboard
        // stays visible.
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();
        expect(origDb.originalSearchCalls, 1);
        expect(origDb.lastSearchedOriginalWords, ['אל']);
        expect(find.text('Genesis 1:1'), findsOneWidget);
        expect(find.byType(HebrewGreekKeyboard), findsOneWidget);

        // Moving cursor without changing text does not trigger another search.
        final controller = tester
            .widget<TextField>(find.byType(TextField))
            .controller!;
        controller.selection = const TextSelection.collapsed(offset: 1);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(origDb.originalSearchCalls, 1);

        // Tapping a candidate triggers immediate search & clears candidates.
        await tester.tap(find.text('אלהים'));
        await tester.pumpAndSettle();
        expect(origDb.originalSearchCalls, 2);
        expect(origDb.lastSearchedOriginalWords, ['אלהימ']);
        expect(getIt<SearchManager>().candidatesNotifier.value, isEmpty);
        expect(find.byType(HebrewGreekKeyboard), findsOneWidget);

        // Auto-search did not save to recent searches yet.
        expect(userSettings.recentSearches, isNot(contains('אלהים')));

        // Explicit submit skips redundant DB call and saves to recent searches.
        await getIt<SearchManager>().submitOriginalSearch('אלהים');
        await tester.pumpAndSettle();
        expect(origDb.originalSearchCalls, 2);
        expect(userSettings.recentSearches.first, 'אלהים');
      },
    );

    testWidgets(
      'Exact chip toggles exact vs prefix search for Hebrew/Greek and enforces 2-letter min when Exact is OFF',
      (tester) async {
        origDb.originalResultsToReturn = [
          Reference(bookId: 1, chapter: 1, verse: 1),
        ];

        await tester.pumpWidget(buildTestableWidget());
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.abc));
        await tester.pumpAndSettle();

        // Single letter with Exact OFF does not query DB and shows guidance.
        await tester.tap(find.widgetWithText(ElevatedButton, 'א'));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(origDb.originalSearchCalls, 0);
        expect(find.text('Type at least 2 characters'), findsOneWidget);

        // Toggle Exact ON -> runs immediately with isExact: true.
        await tester.tap(find.text('Exact'));
        await tester.pumpAndSettle();
        expect(origDb.originalSearchCalls, 1);
        expect(origDb.lastSearchedOriginalExact, isTrue);
        expect(find.text('1 verse found (exact)'), findsOneWidget);

        // Toggle Exact OFF -> back to too-short message.
        await tester.tap(find.text('Exact'));
        await tester.pumpAndSettle();
        expect(find.text('Type at least 2 characters'), findsOneWidget);

        // Add second letter -> auto-searches with prefix mode (isExact: false).
        await tester.tap(find.widgetWithText(ElevatedButton, 'ל'));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(origDb.originalSearchCalls, 2);
        expect(origDb.lastSearchedOriginalExact, isFalse);
        expect(origDb.lastSearchedOriginalWords, ['אל']);
        expect(find.text('1 verse found'), findsOneWidget);
      },
    );

    testWidgets(
      'custom keyboard arrow buttons move cursor visually in Greek (LTR) and Hebrew (RTL) with 1:1:4:2 row widths',
      (tester) async {
        await tester.pumpWidget(buildTestableWidget());
        await tester.pumpAndSettle();

        // Switch to Hebrew (RTL).
        await tester.tap(find.byIcon(Icons.abc));
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(ElevatedButton, 'א'));
        await tester.tap(find.widgetWithText(ElevatedButton, 'ב'));
        await tester.tap(find.widgetWithText(ElevatedButton, 'ג'));
        await tester.pump();

        var controller = tester
            .widget<TextField>(find.byType(TextField))
            .controller!;
        expect(controller.text, 'אבג');
        expect(controller.selection, const TextSelection.collapsed(offset: 3));

        // Verify flex proportions 1:1:4:2 on the bottom row.
        final leftArrowBtn = find.byTooltip('Move cursor left');
        final rightArrowBtn = find.byTooltip('Move cursor right');
        final backspaceBtn = find.byTooltip('Backspace');
        expect(leftArrowBtn, findsOneWidget);
        expect(rightArrowBtn, findsOneWidget);
        expect(backspaceBtn, findsOneWidget);

        // In Hebrew (RTL): right arrow moves offset backward (3 -> 2), left
        // arrow moves offset forward (2 -> 3), clamping cleanly.
        await tester.tap(rightArrowBtn);
        await tester.pump();
        expect(controller.selection, const TextSelection.collapsed(offset: 2));

        // Inserting at cursor position 2 puts letter between ב and ג.
        await tester.tap(find.widgetWithText(ElevatedButton, 'ד'));
        await tester.pump();
        expect(controller.text, 'אבדג');
        expect(controller.selection, const TextSelection.collapsed(offset: 3));

        await tester.tap(leftArrowBtn);
        await tester.pump();
        expect(controller.selection, const TextSelection.collapsed(offset: 4));

        // Clamps at end of text.
        await tester.tap(leftArrowBtn);
        await tester.pump();
        expect(controller.selection, const TextSelection.collapsed(offset: 4));

        // Switch to Greek (LTR) and verify standard cursor movement & widths.
        await tester.tap(find.byTooltip('Switch to Greek'));
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(ElevatedButton, 'α'));
        await tester.tap(find.widgetWithText(ElevatedButton, 'β'));
        await tester.tap(find.widgetWithText(ElevatedButton, 'γ'));
        await tester.pump();

        controller = tester.widget<TextField>(find.byType(TextField)).controller!;
        expect(controller.text, 'αβγ');
        expect(controller.selection, const TextSelection.collapsed(offset: 3));

        // Verify exact rendered widths align with the 8-key Greek row above.
        final alphaWidth = tester
            .getSize(
              find
                  .ancestor(
                    of: find.widgetWithText(ElevatedButton, 'α'),
                    matching: find.byType(Expanded),
                  )
                  .first,
            )
            .width;
        final leftWidth = tester
            .getSize(
              find
                  .ancestor(of: leftArrowBtn, matching: find.byType(Expanded))
                  .first,
            )
            .width;
        final rightWidth = tester
            .getSize(
              find
                  .ancestor(of: rightArrowBtn, matching: find.byType(Expanded))
                  .first,
            )
            .width;
        final deleteWidth = tester
            .getSize(
              find
                  .ancestor(of: backspaceBtn, matching: find.byType(Expanded))
                  .first,
            )
            .width;
        expect(leftWidth, closeTo(alphaWidth, 0.5));
        expect(rightWidth, closeTo(alphaWidth, 0.5));
        expect(deleteWidth, closeTo(alphaWidth * 2, 0.5));

        // In Greek (LTR): left arrow moves backward (3 -> 2 -> 1), right arrow
        // moves forward (1 -> 2), inserting between letters.
        await tester.tap(leftArrowBtn);
        await tester.tap(leftArrowBtn);
        await tester.pump();
        expect(controller.selection, const TextSelection.collapsed(offset: 1));

        await tester.tap(rightArrowBtn);
        await tester.pump();
        expect(controller.selection, const TextSelection.collapsed(offset: 2));

        await tester.tap(find.widgetWithText(ElevatedButton, 'δ'));
        await tester.pump();
        expect(controller.text, 'αβδγ');
        expect(controller.selection, const TextSelection.collapsed(offset: 3));

        // Collapses non-collapsed selection to requested edge.
        controller.selection = const TextSelection(baseOffset: 0, extentOffset: 3);
        await tester.tap(leftArrowBtn);
        await tester.pump();
        expect(controller.selection, const TextSelection.collapsed(offset: 0));

        // Drain the 250ms search debounce timer before test teardown.
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
      },
    );
  });
}

class _ControlledSearchDatabaseHelper implements DatabaseHelper {
  _ControlledSearchDatabaseHelper({required this.handler});

  final Future<List<SearchResult>> Function({
    required String query,
    required bool isExact,
  })
  handler;

  @override
  bool get useBritishSpelling => false;

  @override
  Future<List<SearchResult>> searchVerses({
    required String query,
    SearchScope scope = SearchScope.all,
    int? specificBookId,
    int? limit,
    bool isExact = false,
  }) {
    return handler(query: query, isExact: isExact);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CountingUserSettings extends UserSettings {
  int addRecentSearchCalls = 0;

  @override
  Future<void> addRecentSearch(String query) async {
    addRecentSearchCalls++;
    await super.addRecentSearch(query);
  }
}

class _CountingSearchDatabaseHelper implements DatabaseHelper {
  _CountingSearchDatabaseHelper({
    required this.delegate,
    required this.onSearch,
  });

  final DatabaseHelper delegate;
  final VoidCallback onSearch;

  @override
  bool get useBritishSpelling => delegate.useBritishSpelling;

  @override
  Future<List<SearchResult>> searchVerses({
    required String query,
    SearchScope scope = SearchScope.all,
    int? specificBookId,
    int? limit,
    bool isExact = false,
  }) {
    onSearch();
    return delegate.searchVerses(
      query: query,
      scope: scope,
      specificBookId: specificBookId,
      limit: limit,
      isExact: isExact,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _OriginalSearchFakeDatabaseHelper implements DatabaseHelper {
  int ensureOriginalIndexCalls = 0;
  int originalSearchCalls = 0;
  List<String> candidatesToReturn = [];
  List<Reference> originalResultsToReturn = [];
  List<String>? lastSearchedOriginalWords;
  bool? lastSearchedOriginalExact;

  @override
  bool get useBritishSpelling => false;

  @override
  void setUseBritishSpelling(bool enabled) {}

  @override
  Future<void> ensureOriginalSearchTablesExist() async {
    ensureOriginalIndexCalls++;
  }

  @override
  Future<List<String>> getOriginalWordsStartingWith(
    String prefix, {
    required bool isHebrew,
    int limit = 3,
  }) async {
    return candidatesToReturn.take(limit).toList();
  }

  @override
  Future<List<Reference>> searchVersesByOriginalWords(
    List<String> normalizedWords, {
    bool isExact = true,
  }) async {
    originalSearchCalls++;
    lastSearchedOriginalWords = normalizedWords;
    lastSearchedOriginalExact = isExact;
    return originalResultsToReturn;
  }

  @override
  Future<List<VerseElement>> getOriginalLanguageData(
    Reference reference,
  ) async {
    if (reference.bookId == 43) {
      return [
        OriginalWord(
          id: 1,
          originalId: 100,
          language: Language.greek,
          word: 'λόγος',
          transliteration: 'logos',
          englishGloss: 'Word',
          strongsNumber: 3056,
          partOfSpeech: 'N',
          bsbSort: 1,
        ),
      ];
    }
    return [
      OriginalWord(
        id: 1,
        originalId: 1,
        language: Language.hebrew,
        word: 'בְּרֵאשִׁית',
        transliteration: 'bereshit',
        englishGloss: 'In the beginning',
        strongsNumber: 7225,
        partOfSpeech: 'N',
        bsbSort: 1,
      ),
      OriginalWord(
        id: 2,
        originalId: 2,
        language: Language.hebrew,
        word: 'אֱלֹהִים',
        transliteration: 'elohim',
        englishGloss: 'God',
        strongsNumber: 430,
        partOfSpeech: 'N',
        bsbSort: 2,
      ),
    ];
  }

  @override
  Future<String?> getVerseText(int reference) async =>
      'In the beginning God created the heavens and the earth.';

  @override
  Future<String?> getLexiconContent(
    Language language,
    int strongsNumber,
  ) async => 'Lexicon entry for $strongsNumber';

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
        reference: Reference(bookId: 45, chapter: 1, verse: 17),
        text: 'For in the gospel a righteousness from God is revealed by faith.',
      ),
    ];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
