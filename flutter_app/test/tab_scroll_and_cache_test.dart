import 'dart:convert';

import 'package:bsb/app_state.dart';
import 'package:bsb/infrastructure/annotation_database.dart';
import 'package:bsb/infrastructure/annotation_models.dart';
import 'package:bsb/infrastructure/annotation_service.dart';
import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/infrastructure/playlist_models.dart';
import 'package:bsb/infrastructure/playlist_service.dart';
import 'package:bsb/infrastructure/reference.dart';
import 'package:bsb/infrastructure/screen_wake_service.dart';
import 'package:bsb/infrastructure/section_heading.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/ui/home/book_chooser.dart';
import 'package:bsb/ui/home/home.dart';
import 'package:bsb/ui/playlists/playlist_presentation_page.dart';
import 'package:bsb/ui/settings/user_settings.dart';
import 'package:bsb/ui/tabs/bible_tab.dart';
import 'package:bsb/ui/tabs/tab_manager.dart';
import 'package:bsb/ui/text/chapter/chapter_text.dart';
import 'package:bsb/ui/text/text_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scripture/usfm.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TrackingFakeDbHelper implements DatabaseHelper {
  final List<(int, int)> requestedChapters = [];

  @override
  bool get useBritishSpelling => false;

  @override
  void setUseBritishSpelling(bool enabled) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<List<UsfmLine>> getChapter(int bookId, int chapter) async {
    requestedChapters.add((bookId, chapter));
    return List.generate(
      30,
      (i) => UsfmLine(
        bookChapterVerse: bookId * 1000000 + chapter * 1000 + (i + 1),
        text:
            'Book $bookId chapter $chapter verse ${i + 1} with enough text to overflow the viewport and allow reliable scrolling across verses. ' *
            3,
        format: ParagraphFormat.p,
      ),
    );
  }

  @override
  Future<List<UsfmLine>> getRange(Reference reference) async {
    return List.generate(
      8,
      (i) => UsfmLine(
        bookChapterVerse: reference.bookId * 1000000 +
            reference.chapter * 1000 +
            (i + 1),
        text:
            'Playlist passage ${reference.bookId}:${reference.chapter}:${i + 1} repeated text to make the playlist scroll tall. ' *
            4,
        format: ParagraphFormat.p,
      ),
    );
  }

  @override
  Future<List<SectionHeading>> getSectionHeadings(int bookId) async => [];
}

class _FakeAnnotationDbHelper implements AnnotationDatabaseHelper {
  final List<Playlist> playlists = [];
  int highlightQueryCount = 0;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<List<Highlight>> getHighlightsForChapter(
    int bookId,
    int chapter,
  ) async {
    highlightQueryCount++;
    return [];
  }

  @override
  Future<List<Note>> getNotesForChapter(int bookId, int chapter) async => [];

  @override
  Future<List<Playlist>> getAllPlaylists() async => List.of(playlists);

  @override
  Future<Playlist?> getPlaylistById(String id) async {
    for (final p in playlists) {
      if (p.id == id) return p;
    }
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late UserSettings userSettings;
  late TabManager tabManager;
  late AppState appState;
  late _TrackingFakeDbHelper dbHelper;
  late _FakeAnnotationDbHelper annotationDb;
  late AnnotationService annotationService;
  late ScreenWakeService wakeService;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    getIt.reset();

    userSettings = UserSettings();
    await userSettings.init();
    getIt.registerSingleton<UserSettings>(userSettings);

    dbHelper = _TrackingFakeDbHelper();
    getIt.registerSingleton<DatabaseHelper>(dbHelper);

    annotationDb = _FakeAnnotationDbHelper();
    getIt.registerSingleton<AnnotationDatabaseHelper>(annotationDb);
    annotationService = AnnotationService(dbHelper: annotationDb);
    getIt.registerSingleton<AnnotationService>(annotationService);

    getIt.registerSingleton<PlaylistService>(
      PlaylistService(dbHelper: annotationDb),
    );

    wakeService = ScreenWakeService();
    getIt.registerSingleton<ScreenWakeService>(wakeService);

    tabManager = TabManager();
    await tabManager.init();
    getIt.registerSingleton<TabManager>(tabManager);

    appState = AppState();
    await appState.init();
    getIt.registerSingleton<AppState>(appState);
  });

  tearDown(() {
    getIt.reset();
  });

  group('TabManager scroll anchor store', () {
    test('keeps per-tab per-chapter anchors isolated and LRU-capped', () {
      tabManager.openTab(1, 1);
      final tabA = tabManager.activeTab!.id;
      tabManager.openTab(43, 1);
      final tabB = tabManager.activeTab!.id;

      tabManager.saveChapterScrollAnchor(
        tabA,
        1,
        1,
        const ChapterScrollAnchor(verse: 10, verseOffset: 12.0),
      );
      tabManager.saveChapterScrollAnchor(
        tabB,
        1,
        1,
        const ChapterScrollAnchor(verse: 4, verseOffset: 3.0),
      );

      expect(
        tabManager.getChapterScrollAnchor(tabA, 1, 1),
        equals(const ChapterScrollAnchor(verse: 10, verseOffset: 12.0)),
      );
      expect(
        tabManager.getChapterScrollAnchor(tabB, 1, 1),
        equals(const ChapterScrollAnchor(verse: 4, verseOffset: 3.0)),
      );

      // Fill past maxChapterScrollAnchorsPerTab and verify oldest evicted.
      for (var c = 2; c <= TabManager.maxChapterScrollAnchorsPerTab + 2; c++) {
        tabManager.saveChapterScrollAnchor(
          tabA,
          19,
          c,
          ChapterScrollAnchor(verse: c, verseOffset: 1.0),
        );
      }
      expect(
        tabManager.chapterScrollAnchorCountForTab(tabA),
        equals(TabManager.maxChapterScrollAnchorsPerTab),
      );
      expect(tabManager.getChapterScrollAnchor(tabA, 1, 1), isNull);
    });

    test('disposes scroll state on closeTab, closeAllTabs, reconcilePlaylistTabs', () {
      tabManager.openTab(1, 1);
      final tabA = tabManager.activeTab!.id;
      tabManager.saveChapterScrollAnchor(
        tabA,
        1,
        1,
        const ChapterScrollAnchor(verse: 7),
      );
      tabManager.openPlaylistTab('p1', 'Playlist 1');
      final pTabId = tabManager.activeTab!.id;
      tabManager.savePlaylistScrollOffset(pTabId, 240.0);

      tabManager.closeTab(tabA);
      expect(tabManager.hasAnyScrollStateForTab(tabA), isFalse);
      expect(tabManager.getPlaylistScrollOffset(pTabId), equals(240.0));

      tabManager.reconcilePlaylistTabs({});
      expect(tabManager.hasAnyScrollStateForTab(pTabId), isFalse);

      tabManager.openTab(1, 2);
      final tabC = tabManager.activeTab!.id;
      tabManager.saveChapterScrollAnchor(
        tabC,
        1,
        2,
        const ChapterScrollAnchor(verse: 5),
      );
      tabManager.closeAllTabs();
      expect(tabManager.hasAnyScrollStateForTab(tabC), isFalse);
    });

    test('scroll anchors are never persisted to SharedPreferences', () async {
      tabManager.openTab(1, 1);
      final tabId = tabManager.activeTab!.id;
      tabManager.saveChapterScrollAnchor(
        tabId,
        1,
        1,
        const ChapterScrollAnchor(verse: 15, verseOffset: 22.0),
      );
      await tabManager.flushPendingSaves();

      final saved = userSettings.savedTabsJson;
      expect(saved, isNotNull);
      expect(saved!.single, isNot(contains('verseOffset')));
      expect(saved.single, isNot(contains('scroll')));
    });
  });

  group('HomePage live tab cache and scroll preservation', () {
    ScrollableState activeChapterScrollable(WidgetTester tester) {
      final scrollViewFinder = find.descendant(
        of: find.byType(TextScreen), // skips offstage -> active tab only
        matching: find.byType(SingleChildScrollView),
      );
      final scrollables = tester.stateList<ScrollableState>(
        find.descendant(
          of: scrollViewFinder,
          matching: find.byType(Scrollable),
        ),
      );
      return scrollables.first;
    }

    ScrollableState activeChapterScrollableFor(
      WidgetTester tester,
      int bookId,
      int chapter,
    ) {
      final chapterFinder = find.byKey(ValueKey('chapter_${bookId}_$chapter'));
      return tester.state<ScrollableState>(
        find.descendant(
          of: chapterFinder,
          matching: find.byType(Scrollable),
        ),
      );
    }

    testWidgets('session restore is lazy and only mounts the active tab', (
      tester,
    ) async {
      final t1 = BibleTab(id: 't1', bookId: 1, chapter: 1);
      final t2 = BibleTab(id: 't2', bookId: 19, chapter: 1);
      final t3 = BibleTab(id: 't3', bookId: 43, chapter: 1);
      final t4 = BibleTab(id: 't4', bookId: 45, chapter: 1);
      await userSettings.setSavedTabsJson([
        jsonEncode(t1.toJson()),
        jsonEncode(t2.toJson()),
        jsonEncode(t3.toJson()),
        jsonEncode(t4.toJson()),
      ]);
      await userSettings.setSavedActiveTabId('t3');
      await tabManager.init();

      await tester.pumpWidget(const MaterialApp(home: HomePage()));
      await tester.pumpAndSettle();

      final mountedScreens = tester.widgetList<TextScreen>(
        find.byType(TextScreen, skipOffstage: false),
      );
      expect(mountedScreens.length, equals(1));
      expect(mountedScreens.single.bookId, equals(43));

      // Active tab (John 1) preloads its ±1 neighbors (Luke 24, John 2),
      // while unvisited restored tabs are never mounted or queried.
      expect(dbHelper.requestedChapters, contains((43, 1)));
      expect(dbHelper.requestedChapters, contains((42, 24)));
      expect(dbHelper.requestedChapters, contains((43, 2)));
      expect(dbHelper.requestedChapters, isNot(contains((1, 1))));
      expect(dbHelper.requestedChapters, isNot(contains((19, 1))));
      expect(dbHelper.requestedChapters, isNot(contains((45, 1))));
    });

    testWidgets(
      'keeps at most 3 live tabs and drops ±1 neighbors on inactive tabs',
      (tester) async {
        tabManager.openTab(1, 5); // Gen 5
        final id1 = tabManager.activeTab!.id;
        await tester.pumpWidget(const MaterialApp(home: HomePage()));
        await tester.pumpAndSettle();

        tabManager.openTab(19, 5); // Ps 5
        final id2 = tabManager.activeTab!.id;
        await tester.pumpAndSettle();

        tabManager.openTab(43, 5); // John 5
        final id3 = tabManager.activeTab!.id;
        await tester.pumpAndSettle();

        final screensAfter3 = tester.widgetList<TextScreen>(
          find.byType(TextScreen, skipOffstage: false),
        );
        expect(screensAfter3.length, equals(3));

        // Exactly 5 mounted ChapterText widgets across 3 live tabs
        // (active ±1 = 3, plus 2 inactive current chapters = 2).
        final chapterTextsAfter3 = tester.widgetList<ChapterText>(
          find.byType(ChapterText, skipOffstage: false),
        );
        expect(chapterTextsAfter3.length, equals(5));

        // Opening a 4th tab evicts the LRU tab (Gen 5 / id1).
        tabManager.openTab(45, 5); // Rom 5
        final id4 = tabManager.activeTab!.id;
        await tester.pumpAndSettle();

        final screensAfter4 = tester
            .widgetList<TextScreen>(
              find.byType(TextScreen, skipOffstage: false),
            )
            .map((w) => w.tabId)
            .toSet();
        expect(screensAfter4.length, equals(3));
        expect(screensAfter4, isNot(contains(id1)));
        expect(screensAfter4, containsAll([id2, id3, id4]));

        final chapterTextsAfter4 = tester.widgetList<ChapterText>(
          find.byType(ChapterText, skipOffstage: false),
        );
        expect(chapterTextsAfter4.length, equals(5));
      },
    );

    testWidgets(
      'preserves scroll position across cached switch, LRU eviction, and remount',
      (tester) async {
        tabManager.openTab(1, 1); // Gen 1
        final tabA = tabManager.activeTab!.id;
        await tester.pumpWidget(const MaterialApp(home: HomePage()));
        await tester.pumpAndSettle();

        // Scroll Tab A down.
        await tester.drag(
          find.byKey(const ValueKey('chapter_1_1')),
          const Offset(0, -600),
        );
        await tester.pumpAndSettle();
        final savedOffsetA = activeChapterScrollableFor(tester, 1, 1)
            .position
            .pixels;
        expect(savedOffsetA, greaterThan(200.0));

        // Open Tab B, switch back to Tab A (cached!).
        tabManager.openTab(19, 1);
        await tester.pumpAndSettle();
        tabManager.selectTab(tabA);
        await tester.pumpAndSettle();
        expect(
          activeChapterScrollableFor(tester, 1, 1).position.pixels,
          closeTo(savedOffsetA, 2.0),
        );

        // Open Tabs C and D and E to evict Tab A from the 3-tab LRU cache.
        tabManager.openTab(43, 1);
        await tester.pumpAndSettle();
        tabManager.openTab(45, 1);
        await tester.pumpAndSettle();
        tabManager.openTab(46, 1);
        await tester.pumpAndSettle();

        final liveIds = tester
            .widgetList<TextScreen>(
              find.byType(TextScreen, skipOffstage: false),
            )
            .map((w) => w.tabId)
            .toSet();
        expect(liveIds, isNot(contains(tabA)));

        // Revisit evicted Tab A — scroll position should be restored via anchor.
        tabManager.selectTab(tabA);
        await tester.pumpAndSettle();
        expect(
          activeChapterScrollableFor(tester, 1, 1).position.pixels,
          closeTo(savedOffsetA, 25.0),
        );
      },
    );

    testWidgets(
      'preserves per-chapter scroll position when swiping away and back within a tab',
      (tester) async {
        tabManager.openTab(1, 1);
        await tester.pumpWidget(const MaterialApp(home: HomePage()));
        await tester.pumpAndSettle();

        // Scroll Gen 1 down.
        await tester.drag(
          find.byKey(const ValueKey('chapter_1_1')),
          const Offset(0, -550),
        );
        await tester.pumpAndSettle();
        final gen1Offset = activeChapterScrollableFor(tester, 1, 1)
            .position
            .pixels;
        expect(gen1Offset, greaterThan(200.0));

        // Swipe forward 2 chapters so Gen 1 is disposed by PageView.
        await tester.fling(find.byType(PageView), const Offset(-400, 0), 1200);
        await tester.pumpAndSettle();
        await tester.fling(find.byType(PageView), const Offset(-400, 0), 1200);
        await tester.pumpAndSettle();
        expect(tabManager.activeTab?.chapter, equals(3));

        // Swipe back to Gen 1.
        await tester.fling(find.byType(PageView), const Offset(400, 0), 1200);
        await tester.pumpAndSettle();
        await tester.fling(find.byType(PageView), const Offset(400, 0), 1200);
        await tester.pumpAndSettle();
        expect(tabManager.activeTab?.chapter, equals(1));

        expect(
          activeChapterScrollableFor(tester, 1, 1).position.pixels,
          closeTo(gen1Offset, 25.0),
        );
      },
    );

    testWidgets(
      'explicit targetVerse overrides a saved scroll anchor when reopening chapter',
      (tester) async {
        tabManager.openTab(1, 1);
        final tabA = tabManager.activeTab!.id;
        await tester.pumpWidget(const MaterialApp(home: HomePage()));
        await tester.pumpAndSettle();

        // Scroll Tab A down far from verse 1.
        await tester.drag(
          find.byKey(const ValueKey('chapter_1_1')),
          const Offset(0, -800),
        );
        await tester.pumpAndSettle();
        expect(
          activeChapterScrollableFor(tester, 1, 1).position.pixels,
          greaterThan(300.0),
        );

        // Re-open same chapter explicitly targeting verse 1.
        tabManager.openTab(1, 1, null, 1);
        await tester.pumpAndSettle();

        expect(
          activeChapterScrollable(tester).position.pixels,
          closeTo(0.0, 2.0),
        );
        expect(tabManager.getChapterScrollAnchor(tabA, 1, 1)?.verse, equals(1));
      },
    );

    testWidgets(
      'BookChooser (isAdding) keeps cached tabs mounted behind overlay',
      (tester) async {
        tabManager.openTab(1, 1);
        await tester.pumpWidget(const MaterialApp(home: HomePage()));
        await tester.pumpAndSettle();

        tabManager.openTab(19, 1);
        await tester.pumpAndSettle();

        tabManager.startAddingTab();
        await tester.pumpAndSettle();

        expect(find.byType(BookChooser), findsOneWidget);
        expect(
          find.byType(TextScreen, skipOffstage: false),
          findsNWidgets(2),
        );

        tabManager.cancelAddingTab();
        await tester.pumpAndSettle();
        expect(find.byType(BookChooser), findsNothing);
        expect(
          find.byType(TextScreen, skipOffstage: false),
          findsNWidgets(2),
        );
      },
    );

    testWidgets(
      'closing an inactive tab does not release wakelock held by active tab',
      (tester) async {
        tabManager.openTab(1, 1);
        final inactiveId = tabManager.activeTab!.id;
        await tester.pumpWidget(const MaterialApp(home: HomePage()));
        await tester.pumpAndSettle();

        tabManager.openTab(43, 1);
        await tester.pumpAndSettle();
        expect(wakeService.isAwake, isTrue);

        // Close the inactive tab; active tab's per-tab lease must remain active.
        tabManager.closeTab(inactiveId);
        await tester.pumpAndSettle();
        expect(wakeService.isAwake, isTrue);
      },
    );

    testWidgets(
      'annotation changes defer SQLite reloads for inactive cached tabs',
      (tester) async {
        tabManager.openTab(1, 1);
        final tabA = tabManager.activeTab!.id;
        await tester.pumpWidget(const MaterialApp(home: HomePage()));
        await tester.pumpAndSettle();

        tabManager.openTab(43, 1);
        await tester.pumpAndSettle();

        final before = annotationDb.highlightQueryCount;
        // Trigger an annotation change while Tab A is inactive.
        annotationService.changeNotifier.value++;
        await tester.pumpAndSettle();
        final afterWhileInactive = annotationDb.highlightQueryCount;

        // Only the active tab's mounted ChapterTexts (<= 3) should re-query,
        // not the inactive tab's ChapterText.
        expect(afterWhileInactive - before, lessThanOrEqualTo(3));

        // Returning to Tab A flushes its deferred annotation reload.
        tabManager.selectTab(tabA);
        await tester.pumpAndSettle();
        expect(annotationDb.highlightQueryCount, greaterThan(afterWhileInactive));
      },
    );

    testWidgets(
      'font-size change while inactive restores tab position via verse anchor on return',
      (tester) async {
        tabManager.openTab(1, 1);
        final tabA = tabManager.activeTab!.id;
        await tester.pumpWidget(const MaterialApp(home: HomePage()));
        await tester.pumpAndSettle();

        // Scroll Tab A down past the top.
        await tester.drag(
          find.byKey(const ValueKey('chapter_1_1')),
          const Offset(0, -650),
        );
        await tester.pumpAndSettle();
        final anchorBefore = tabManager.getChapterScrollAnchor(tabA, 1, 1);
        expect(anchorBefore, isNotNull);
        expect(anchorBefore!.verse, greaterThan(1));

        // Switch to Tab B and change font size significantly.
        final pixelsBefore = activeChapterScrollableFor(tester, 1, 1)
            .position
            .pixels;
        tabManager.openTab(43, 1);
        await tester.pumpAndSettle();
        await appState.setTextSize(appState.textSize + 8.0);
        await tester.pumpAndSettle();

        // Return to Tab A: larger font pushes the same verse further down,
        // so restored pixels must move beyond pixelsBefore and match the verse.
        tabManager.selectTab(tabA);
        await tester.pumpAndSettle();
        final restoredPixels = activeChapterScrollableFor(tester, 1, 1)
            .position
            .pixels;
        expect(restoredPixels, greaterThan(pixelsBefore + 50.0));

        // Trigger a tiny scroll end or tab switch to record the new anchor
        // and verify it stayed on the same verse.
        tabManager.openTab(19, 1);
        await tester.pumpAndSettle();
        final anchorAfter = tabManager.getChapterScrollAnchor(tabA, 1, 1);
        expect(anchorAfter, isNotNull);
        expect((anchorAfter!.verse - anchorBefore.verse).abs(), lessThanOrEqualTo(1));
      },
    );

    testWidgets(
      'evicting an inactive tab after font-size change preserves its original verse anchor',
      (tester) async {
        tabManager.openTab(1, 1);
        final tabA = tabManager.activeTab!.id;
        await tester.pumpWidget(const MaterialApp(home: HomePage()));
        await tester.pumpAndSettle();

        await tester.drag(
          find.byKey(const ValueKey('chapter_1_1')),
          const Offset(0, -700),
        );
        await tester.pumpAndSettle();
        await tester.drag(
          find.byKey(const ValueKey('chapter_1_1')),
          const Offset(0, -700),
        );
        await tester.pumpAndSettle();
        final anchorBefore = tabManager.getChapterScrollAnchor(tabA, 1, 1);
        expect(anchorBefore, isNotNull);
        expect(anchorBefore!.verse, greaterThan(4));

        // Switch away and increase font size while Tab A is offstage.
        tabManager.openTab(19, 1);
        await tester.pumpAndSettle();
        await appState.setTextSize(appState.textSize + 10.0);
        await tester.pumpAndSettle();

        // Evict Tab A from the 3-tab LRU without revisiting it first.
        tabManager.openTab(43, 1);
        await tester.pumpAndSettle();
        tabManager.openTab(45, 1);
        await tester.pumpAndSettle();

        // Tab A's dispose() must not have overwritten the saved verse anchor
        // with the wrong verse from the reflowed offstage layout.
        final anchorAfterEvict = tabManager.getChapterScrollAnchor(tabA, 1, 1);
        expect(anchorAfterEvict, equals(anchorBefore));
      },
    );

    testWidgets(
      'opening and cancelling BookChooser does not clamp bottom scroll position',
      (tester) async {
        tabManager.openTab(1, 1);
        await tester.pumpWidget(const MaterialApp(home: HomePage()));
        await tester.pumpAndSettle();

        final scrollable = activeChapterScrollableFor(tester, 1, 1);
        final bottomOffset = scrollable.position.maxScrollExtent;
        expect(bottomOffset, greaterThan(200.0));
        scrollable.position.jumpTo(bottomOffset);
        await tester.pumpAndSettle();
        expect(scrollable.position.pixels, closeTo(bottomOffset, 1.0));

        tabManager.startAddingTab();
        await tester.pumpAndSettle();
        tabManager.cancelAddingTab();
        await tester.pumpAndSettle();

        expect(
          activeChapterScrollableFor(tester, 1, 1).position.pixels,
          closeTo(bottomOffset, 1.0),
        );
      },
    );

    testWidgets(
      'playlist tab defers reload while inactive and preserves scroll offset on reload',
      (tester) async {
        final playlistService = getIt<PlaylistService>();
        final playlist = Playlist(
          id: 'pl_reload',
          title: 'Reload Study',
          items: List.generate(
            4,
            (i) => PlaylistItem.reference(
              id: 'item_$i',
              reference: Reference(bookId: 1, chapter: i + 1),
              orderIndex: i,
            ),
          ),
        );
        annotationDb.playlists.add(playlist);

        tabManager.openPlaylistTab('pl_reload', 'Reload Study');
        final pTabId = tabManager.activeTab!.id;
        await tester.pumpWidget(const MaterialApp(home: HomePage()));
        await tester.pumpAndSettle();

        await tester.drag(find.byType(ListView), const Offset(0, -500));
        await tester.pumpAndSettle();
        final savedOffset = tester
            .state<ScrollableState>(
              find.descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              ),
            )
            .position
            .pixels;
        expect(savedOffset, greaterThan(200.0));

        // Switch away to a chapter tab, then trigger a playlist service change
        // and a British spelling change while the playlist tab is inactive.
        tabManager.openTab(1, 1);
        await tester.pumpAndSettle();
        playlistService.changeNotifier.value++;
        await appState.setUseBritishSpelling(true);
        await tester.pumpAndSettle();

        // Stored scroll offset must still be preserved while inactive.
        expect(
          tabManager.getPlaylistScrollOffset(pTabId),
          closeTo(savedOffset, 2.0),
        );

        // Returning to the playlist tab flushes the deferred reload and
        // restores the previous scroll offset instead of resetting to 0.
        tabManager.selectTab(pTabId);
        await tester.pumpAndSettle();
        final restoredOffset = tester
            .state<ScrollableState>(
              find.descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              ),
            )
            .position
            .pixels;
        expect(restoredOffset, closeTo(savedOffset, 5.0));

        // Triggering an active localization reload also preserves scroll offset.
        await appState.setUseBritishSpelling(false);
        await tester.pumpAndSettle();
        final afterActiveReload = tester
            .state<ScrollableState>(
              find.descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              ),
            )
            .position
            .pixels;
        expect(afterActiveReload, closeTo(savedOffset, 5.0));
      },
    );

    testWidgets(
      'playlist scroll restore converges when short notes precede long passages',
      (tester) async {
        final playlist = Playlist(
          id: 'pl_mixed',
          title: 'Mixed Heights',
          items: [
            for (var i = 0; i < 6; i++)
              PlaylistItem.note(
                id: 'note_$i',
                noteTitle: 'Short note $i',
                text: 'Brief.',
                orderIndex: i,
              ),
            for (var i = 0; i < 8; i++)
              PlaylistItem.reference(
                id: 'ref_$i',
                reference: Reference(bookId: 1, chapter: i + 1),
                orderIndex: 6 + i,
              ),
          ],
        );
        annotationDb.playlists.add(playlist);

        tabManager.openPlaylistTab('pl_mixed', 'Mixed Heights');
        final pTabId = tabManager.activeTab!.id;
        await tester.pumpWidget(const MaterialApp(home: HomePage()));
        await tester.pumpAndSettle();

        // Scroll deep into the long passages section.
        for (var i = 0; i < 6; i++) {
          await tester.drag(find.byType(ListView), const Offset(0, -600));
          await tester.pumpAndSettle();
        }
        final deepOffset = tester
            .state<ScrollableState>(
              find.descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              ),
            )
            .position
            .pixels;
        expect(deepOffset, greaterThan(1500.0));

        // Evict playlist tab from the 3-tab LRU cache.
        tabManager.openTab(1, 1);
        await tester.pumpAndSettle();
        tabManager.openTab(19, 1);
        await tester.pumpAndSettle();
        tabManager.openTab(43, 1);
        await tester.pumpAndSettle();

        // Return and verify it restores close to the deep offset without
        // undershooting on initial ListView extent estimation.
        tabManager.selectTab(pTabId);
        await tester.pumpAndSettle();
        final restoredOffset = tester
            .state<ScrollableState>(
              find.descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              ),
            )
            .position
            .pixels;
        expect(restoredOffset, closeTo(deepOffset, 25.0));
      },
    );

    testWidgets(
      'inactive tabs unmount bottom selection bar and verse scrubber so they cannot flash on return',
      (tester) async {
        tabManager.openTab(1, 1);
        final tabA = tabManager.activeTab!.id;
        await tester.pumpWidget(const MaterialApp(home: HomePage()));
        await tester.pumpAndSettle();

        expect(find.byType(BottomNavigationBar), findsOneWidget);

        // Switch to Tab B: Tab A's offstage TextScreen must unmount its
        // BottomNavigationBar so TickerMode cannot freeze a slide-out animation.
        tabManager.openTab(19, 1);
        await tester.pumpAndSettle();

        final allBottomBars = find.byType(
          BottomNavigationBar,
          skipOffstage: false,
        );
        expect(allBottomBars, findsOneWidget);

        // Return to Tab A cleanly.
        tabManager.selectTab(tabA);
        await tester.pumpAndSettle();
        expect(
          find.byType(BottomNavigationBar, skipOffstage: false),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'playlist tab preserves scroll offset across LRU eviction and remount',
      (tester) async {
        final playlist = Playlist(
          id: 'pl1',
          title: 'Study List',
          items: List.generate(
            4,
            (i) => PlaylistItem.reference(
              id: 'item_$i',
              reference: Reference(bookId: 1, chapter: i + 1),
              orderIndex: i,
            ),
          ),
        );
        annotationDb.playlists.add(playlist);

        tabManager.openPlaylistTab('pl1', 'Study List');
        final pTabId = tabManager.activeTab!.id;
        await tester.pumpWidget(const MaterialApp(home: HomePage()));
        await tester.pumpAndSettle();

        await tester.drag(find.byType(ListView), const Offset(0, -500));
        await tester.pumpAndSettle();
        final savedOffset = tester
            .state<ScrollableState>(
              find.descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              ),
            )
            .position
            .pixels;
        expect(savedOffset, greaterThan(200.0));

        // Open 3 chapter tabs to evict the playlist tab from the 3-tab LRU.
        tabManager.openTab(1, 1);
        await tester.pumpAndSettle();
        tabManager.openTab(19, 1);
        await tester.pumpAndSettle();
        tabManager.openTab(43, 1);
        await tester.pumpAndSettle();

        expect(
          find.byType(PlaylistPresentationPage, skipOffstage: false),
          findsNothing,
        );
        expect(
          tabManager.getPlaylistScrollOffset(pTabId),
          closeTo(savedOffset, 2.0),
        );

        // Return to playlist tab and verify offset is restored.
        tabManager.selectTab(pTabId);
        await tester.pumpAndSettle();
        final restoredOffset = tester
            .state<ScrollableState>(
              find.descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              ),
            )
            .position
            .pixels;
        expect(restoredOffset, closeTo(savedOffset, 2.0));
      },
    );
  });
}
