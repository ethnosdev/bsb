import 'package:bsb/app_state.dart';
import 'package:bsb/infrastructure/annotation_database.dart';
import 'package:bsb/infrastructure/annotation_models.dart';
import 'package:bsb/infrastructure/annotation_service.dart';
import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/ui/home/home.dart';
import 'package:bsb/ui/settings/user_settings.dart';
import 'package:bsb/ui/tabs/tab_manager.dart';
import 'package:bsb/ui/text/chapter/chapter_manager.dart';
import 'package:bsb/ui/text/chapter/chapter_text.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scripture/usfm.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeSwipeDbHelper implements DatabaseHelper {
  @override
  bool get useBritishSpelling => false;

  @override
  void setUseBritishSpelling(bool enabled) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<List<UsfmLine>> getChapter(int bookId, int chapter) async {
    return List.generate(
      12,
      (i) => UsfmLine(
        bookChapterVerse: bookId * 1000000 + chapter * 1000 + (i + 1),
        text:
            'Book $bookId chapter $chapter verse ${i + 1} with enough words to overflow the screen comfortably. ' *
            3,
        format: ParagraphFormat.p,
      ),
    );
  }
}

class _FakeSwipeAnnotationDbHelper implements AnnotationDatabaseHelper {
  final List<Highlight> highlights = [];
  final List<Note> notes = [];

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
  Future<List<Note>> getNotesForChapter(int bookId, int chapter) async =>
      notes.where((n) => n.bookId == bookId && n.chapter == chapter).toList();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late UserSettings userSettings;
  late TabManager tabManager;
  late AppState appState;
  late AnnotationService annotationService;
  late _FakeSwipeAnnotationDbHelper annotationDb;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    getIt.reset();

    userSettings = UserSettings();
    await userSettings.init();
    getIt.registerSingleton<UserSettings>(userSettings);

    getIt.registerSingleton<DatabaseHelper>(_FakeSwipeDbHelper());

    annotationDb = _FakeSwipeAnnotationDbHelper();
    getIt.registerSingleton<AnnotationDatabaseHelper>(annotationDb);
    annotationService = AnnotationService(dbHelper: annotationDb);
    getIt.registerSingleton<AnnotationService>(annotationService);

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

  test(
    'ChapterManager batches text and annotations into a single contentNotifier emission',
    () async {
      final manager = ChapterManager();
      addTearDown(manager.dispose);

      int contentNotifications = 0;
      int highlightNotifications = 0;
      int noteNotifications = 0;
      manager.contentNotifier.addListener(() => contentNotifications++);
      manager.highlightsNotifier.addListener(() => highlightNotifications++);
      manager.noteMarkersNotifier.addListener(() => noteNotifications++);

      await manager.requestText(bookId: 1, chapter: 1);

      expect(contentNotifications, equals(1));
      expect(manager.contentNotifier.value.lines, hasLength(12));
      // Empty-to-empty lists should not fire spurious notifications.
      expect(highlightNotifications, equals(0));
      expect(noteNotifications, equals(0));

      // Trigger an annotation change elsewhere with no changes for Gen 1.
      annotationService.changeNotifier.value++;
      await Future<void>.delayed(Duration.zero);

      expect(contentNotifications, equals(1));
    },
  );

  testWidgets(
    'swiping across many chapters bounds kept-alive ChapterText widgets',
    (tester) async {
      tabManager.openTab(1, 1); // Genesis 1

      await tester.pumpWidget(const MaterialApp(home: HomePage()));
      await tester.pumpAndSettle();

      // Swipe forward 6 chapters: Gen 1 -> Gen 7.
      for (var i = 0; i < 6; i++) {
        await tester.fling(find.byType(PageView), const Offset(-400, 0), 1200);
        await tester.pumpAndSettle();
      }

      expect(tabManager.activeTab?.bookId, equals(1));
      expect(tabManager.activeTab?.chapter, equals(7));

      // Only the active chapter and its immediate neighbors should be mounted
      // (at most 3), not all 7+ visited chapters.
      final mountedChapters = tester.widgetList<ChapterText>(
        find.byType(ChapterText, skipOffstage: false),
      );
      expect(mountedChapters.length, lessThanOrEqualTo(3));
      expect(
        mountedChapters.map((c) => c.chapter),
        isNot(contains(1)),
      );
      expect(
        mountedChapters.map((c) => c.chapter),
        contains(7),
      );
    },
  );

  testWidgets(
    'swiping backwards from Genesis 1 wraps smoothly to Revelation 22 without jumping mid-swipe',
    (tester) async {
      tabManager.openTab(1, 1); // Genesis 1

      await tester.pumpWidget(const MaterialApp(home: HomePage()));
      await tester.pumpAndSettle();

      final pageView = tester.widget<PageView>(find.byType(PageView));
      final controller = pageView.controller!;
      final initialPage = controller.page!.round();

      // Swipe right (backwards) from Genesis 1 to Revelation 22.
      await tester.fling(find.byType(PageView), const Offset(400, 0), 1200);
      await tester.pumpAndSettle();

      expect(tabManager.activeTab?.bookId, equals(66));
      expect(tabManager.activeTab?.chapter, equals(22));
      expect(find.text('REV 22'), findsOneWidget);

      // Should have stayed at initialPage - 1 instead of calling jumpToPage(11188).
      expect(controller.page?.round(), equals(initialPage - 1));
    },
  );
}
