import 'dart:async';

import 'package:bsb/infrastructure/annotation_database.dart';
import 'package:bsb/infrastructure/annotation_models.dart';
import 'package:bsb/infrastructure/annotation_service.dart';
import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/infrastructure/reference.dart';
import 'package:bsb/infrastructure/search/bible_search_service.dart';
import 'package:bsb/infrastructure/search/search_models.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/ui/search/search_manager.dart';
import 'package:bsb/ui/search/search_page.dart';
import 'package:bsb/ui/settings/user_settings.dart';
import 'package:bsb/ui/tabs/tab_manager.dart';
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

      expect(find.widgetWithText(ChoiceChip, 'All'), findsOneWidget);
      expect(find.text('OT'), findsNothing);
      expect(find.text('NT'), findsNothing);

      // Search for 'faith'
      await tester.enterText(find.byType(TextField), 'faith');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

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

      await tester.enterText(find.byType(TextField), 'shepherd');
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
