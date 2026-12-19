import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:audio_service/audio_service.dart';
import 'package:bsb/app_state.dart';
import 'package:bsb/infrastructure/annotation_models.dart';
import 'package:bsb/infrastructure/annotation_service.dart';
import 'package:bsb/infrastructure/audio/audio_download_service.dart';
import 'package:bsb/infrastructure/audio/audio_models.dart';
import 'package:bsb/infrastructure/audio/audio_playback_manager.dart';
import 'package:bsb/infrastructure/audio/audio_voice_preview_player.dart';
import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/infrastructure/reference.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/ui/about.dart';
import 'package:bsb/ui/audio/audio_player_modal_sheet.dart';
import 'package:bsb/ui/audio/audio_voice_picker.dart';
import 'package:bsb/ui/hebrew_greek/passage_cards.dart';
import 'package:bsb/ui/home/book_chooser.dart';
import 'package:bsb/ui/home/chapter_chooser.dart';
import 'package:bsb/ui/settings/settings_page.dart';
import 'package:bsb/ui/settings/user_settings.dart';
import 'package:bsb/ui/tabs/tab_manager.dart';
import 'package:bsb/ui/text/chapter/verse_scrubber.dart';
import 'package:bsb/ui/text/highlight_palette_sheet.dart';
import 'package:bsb/ui/text/text_screen.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:rxdart/rxdart.dart';
import 'package:scripture/usfm_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeDbHelper extends DatabaseHelper {
  int getChapterCalls = 0;
  final List<int> requestedChapters = [];

  @override
  bool get useBritishSpelling => false;

  @override
  void setUseBritishSpelling(bool enabled) {}

  @override
  Future<List<UsfmLine>> getChapter(int bookId, int chapter) async {
    getChapterCalls++;
    requestedChapters.add(chapter);
    return [
      UsfmLine(
        bookChapterVerse: bookId * 1000000 + chapter * 1000 + 1,
        text: 'In the beginning God created the heavens and the earth.',
        format: ParagraphFormat.p,
      ),
    ];
  }
}

class _FakeAnnotationService extends Fake implements AnnotationService {
  @override
  final ValueNotifier<int> changeNotifier = ValueNotifier<int>(0);

  @override
  Future<List<Highlight>> getHighlights(int bookId, int chapter) async =>
      const [];

  @override
  Future<List<Note>> getNotes(int bookId, int chapter) async => const [];
}

class _FakeAudioDownloadService extends Fake implements AudioDownloadService {
  @override
  final ValueNotifier<AudioStorageSnapshot> storageNotifier =
      ValueNotifier<AudioStorageSnapshot>(
        const AudioStorageSnapshot(
          isInitialized: true,
          downloadedBytesByVoice: {},
        ),
      );

  @override
  Future<void> ensureIndexed() async {}
}

class _FakeAudioManager extends Fake implements AudioPlaybackManager {
  @override
  final ValueNotifier<AudioVoice?> voiceNotifier = ValueNotifier(
    AudioVoice.female,
  );
  @override
  final ValueNotifier<double> speedNotifier = ValueNotifier(1.0);
  @override
  final ValueNotifier<bool> hasPreviousVerseNotifier = ValueNotifier(true);
  @override
  final ValueNotifier<bool> hasNextVerseNotifier = ValueNotifier(true);
  @override
  final ValueNotifier<ChapterDownloadProgress?> downloadProgressNotifier =
      ValueNotifier(null);
  @override
  final ValueNotifier<bool> pauseBetweenVersesEnabledNotifier = ValueNotifier(
    true,
  );
  @override
  final ValueNotifier<int> pauseBetweenVersesSecondsNotifier = ValueNotifier(3);
  @override
  final ValueNotifier<VersePauseState> versePauseStateNotifier = ValueNotifier(
    VersePauseState.idle,
  );
  @override
  final ValueNotifier<AudioRepeatBehavior> repeatBehaviorNotifier =
      ValueNotifier(AudioRepeatBehavior.continueOn);
  @override
  final ValueNotifier<AudioPlayContext> playContextNotifier = ValueNotifier(
    AudioPlayContext.chapter,
  );
  @override
  final ValueNotifier<Reference?> activeRangeNotifier = ValueNotifier(null);
  @override
  final ValueNotifier<int?> currentVerseNotifier = ValueNotifier(1);

  final _playbackStateSubject = BehaviorSubject<PlaybackState>.seeded(
    PlaybackState(),
  );
  final _positionDataSubject = BehaviorSubject<PositionData>.seeded(
    const PositionData(Duration.zero, Duration.zero, Duration.zero),
  );
  final _mediaItemSubject = BehaviorSubject<MediaItem?>.seeded(null);

  @override
  Stream<PlaybackState> get playbackStateStream =>
      _playbackStateSubject.stream;

  @override
  ValueStream<PositionData> get positionDataStream =>
      _positionDataSubject.stream;

  @override
  Stream<MediaItem?> get mediaItemStream => _mediaItemSubject.stream;

  @override
  String formatDisplayTitle(MediaItem? item, int? verse) => 'Genesis 1:1';

  @override
  Future<void> play() async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> skipToPreviousVerse() async {}

  @override
  Future<void> skipToNextVerse() async {}

  @override
  Future<void> dispose() async {
    voiceNotifier.dispose();
    speedNotifier.dispose();
    hasPreviousVerseNotifier.dispose();
    hasNextVerseNotifier.dispose();
    downloadProgressNotifier.dispose();
    pauseBetweenVersesEnabledNotifier.dispose();
    pauseBetweenVersesSecondsNotifier.dispose();
    versePauseStateNotifier.dispose();
    repeatBehaviorNotifier.dispose();
    playContextNotifier.dispose();
    activeRangeNotifier.dispose();
    currentVerseNotifier.dispose();
    await _playbackStateSubject.close();
    await _positionDataSubject.close();
    await _mediaItemSubject.close();
  }
}

class _FakePreviewPlayer extends AudioVoicePreviewPlayer {
  @override
  Future<void> togglePreview(AudioVoice voice) async {}

  @override
  Future<void> stop() async {}
}

class _CountingMaterialAppHarness extends StatefulWidget {
  const _CountingMaterialAppHarness({
    required this.appState,
    required this.onBuild,
  });

  final AppState appState;
  final VoidCallback onBuild;

  @override
  State<_CountingMaterialAppHarness> createState() =>
      _CountingMaterialAppHarnessState();
}

class _CountingMaterialAppHarnessState
    extends State<_CountingMaterialAppHarness> {
  late final Listenable _themeListenable;

  @override
  void initState() {
    super.initState();
    _themeListenable = Listenable.merge([
      widget.appState.themeNotifier,
      widget.appState.appThemeIdNotifier,
      widget.appState.customThemeNotifier,
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _themeListenable,
      builder: (context, _) {
        widget.onBuild();
        return MaterialApp(
          theme: widget.appState.lightThemeData,
          darkTheme: widget.appState.darkThemeData,
          themeMode: widget.appState.themeMode,
          home: const SizedBox.shrink(),
        );
      },
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late UserSettings userSettings;
  late AppState appState;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'textSize': 20.0,
      'themeMode': 'system',
    });
    PackageInfo.setMockInitialValues(
      appName: 'Berean Standard Bible',
      packageName: 'dev.ethnos.bsb',
      version: '2.10.1',
      buildNumber: '41',
      buildSignature: '',
    );
    await getIt.reset();
    userSettings = UserSettings();
    await userSettings.init();
    getIt.registerSingleton<UserSettings>(userSettings);
    appState = AppState(userSettings: userSettings);
    await appState.init();
    getIt.registerSingleton<AppState>(appState);
  });

  tearDown(() async {
    await getIt.reset();
  });

  group('Accessibility semantics', () {
    testWidgets('BookChooser exposes full book names and tap activation', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BookChooser(
              onSelected: (bookId, chapter, [section]) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final chroniclesNode = find.bySemanticsLabel('1 Chronicles');
      final nahumNode = find.bySemanticsLabel('Nahum');
      expect(chroniclesNode, findsOneWidget);
      expect(nahumNode, findsOneWidget);

      final semantics = tester.getSemantics(nahumNode);
      expect(semantics.flagsCollection.isButton, isTrue);
      tester.semantics.tap(find.semantics.byLabel('Nahum'));
      await tester.pumpAndSettle();

      // Nahum is a 3-chapter book (bookId 34); chapter chooser opens.
      expect(find.byType(ChapterChooser), findsOneWidget);
      handle.dispose();
    });

    testWidgets(
      'GridChapterChooser and GridVerseChooser expose cell semantics and guard empty count',
      (tester) async {
        final handle = tester.ensureSemantics();
        int? selectedChapter;
        int? selectedVerse;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: GridChapterChooser(
                bookName: 'Ruth',
                chapterCount: 4,
                onChapterSelected: (c) => selectedChapter = c,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        for (var i = 1; i <= 4; i++) {
          expect(find.semantics.byLabel('Chapter $i'), findsOneWidget);
        }
        tester.semantics.tap(find.semantics.byLabel('Chapter 3'));
        await tester.pump();
        expect(selectedChapter, 3);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: GridVerseChooser(
                bookName: 'Psalm',
                chapter: 23,
                verseCount: 6,
                onVerseSelected: (v) => selectedVerse = v,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        for (var i = 1; i <= 6; i++) {
          expect(find.semantics.byLabel('Verse $i'), findsOneWidget);
        }
        tester.semantics.tap(find.semantics.byLabel('Verse 5'));
        await tester.pump();
        expect(selectedVerse, 5);

        // Edge case: itemCount == 0 should not divide by zero.
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: GridChapterChooser(
                bookName: 'Empty',
                chapterCount: 0,
                onChapterSelected: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        handle.dispose();
      },
    );

    testWidgets(
      'VerseScrubber excludes hidden state, exposes slider semantics, and clamps short viewport',
      (tester) async {
        final handle = tester.ensureSemantics();
        int? selectedVerse;
        final verses = List.generate(20, (i) => i + 1);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 400,
                height: 600,
                child: VerseScrubber(
                  verses: verses,
                  isVisible: false,
                  canScroll: true,
                  onVerseSelected: (v) => selectedVerse = v,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.semantics.byLabel('Verse scrubber'), findsNothing);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 400,
                height: 600,
                child: VerseScrubber(
                  verses: verses,
                  isVisible: true,
                  canScroll: true,
                  onVerseSelected: (v) => selectedVerse = v,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final scrubberFinder = find.semantics.byLabel('Verse scrubber');
        expect(scrubberFinder, findsOneWidget);
        tester.semantics.performAction(
          scrubberFinder,
          SemanticsAction.increase,
        );
        await tester.pump();
        expect(selectedVerse, 2);

        // Ultra-short viewport hides cleanly without overflow.
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 400,
                height: 80,
                child: VerseScrubber(
                  verses: verses,
                  isVisible: true,
                  canScroll: true,
                  onVerseSelected: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        handle.dispose();
      },
    );

    testWidgets(
      'HighlightPaletteSheet exposes descriptive color labels and clear button',
      (tester) async {
        final handle = tester.ensureSemantics();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: HighlightPaletteSheet(
                onColorSelected: (_) {},
                onClear: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.semantics.byLabel('Highlight Yellow'), findsOneWidget);
        expect(find.semantics.byLabel('Highlight Green'), findsOneWidget);
        expect(find.semantics.byLabel('Highlight Blue'), findsOneWidget);
        expect(find.semantics.byLabel('Highlight Pink'), findsOneWidget);
        expect(find.semantics.byLabel('Highlight Purple'), findsOneWidget);
        expect(find.semantics.byLabel('Remove highlight'), findsOneWidget);
        handle.dispose();
      },
    );

    testWidgets('PassageWordChip exposes button and selected semantics', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PassageWordChip(
              text: 'בְּרֵאשִׁית',
              isSelected: true,
              textDirection: TextDirection.rtl,
              onTap: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final chipSemantics = tester.getSemantics(find.byType(PassageWordChip));
      expect(chipSemantics.flagsCollection.isButton, isTrue);
      expect(chipSemantics.flagsCollection.isSelected, Tristate.isTrue);
      handle.dispose();
    });

    testWidgets(
      'AudioVoicePicker exposes selected and mutually exclusive flags',
      (tester) async {
        final handle = tester.ensureSemantics();
        final preview = _FakePreviewPlayer();
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => showVoicePickerSheet(
                    context,
                    currentVoice: AudioVoice.male,
                    previewPlayer: preview,
                    onSelected: (_, _) {},
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        final maleNode = tester.getSemantics(
          find.byKey(ValueKey('voice_option_${AudioVoice.male.id}')),
        );
        expect(maleNode.flagsCollection.isSelected, Tristate.isTrue);
        final groupNode = maleNode.parent;
        expect(
          maleNode.flagsCollection.isInMutuallyExclusiveGroup ||
              (groupNode?.flagsCollection.isInMutuallyExclusiveGroup ?? false),
          isTrue,
        );
        handle.dispose();
      },
    );

    testWidgets('AudioPlayerModalSheet exposes accessible control labels', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final audioManager = _FakeAudioManager();
      addTearDown(audioManager.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AudioPlayerModalSheet(manager: audioManager),
          ),
        ),
      );
      await tester.pump();

      expect(find.semantics.byLabel('Play'), findsOneWidget);
      expect(find.semantics.byLabel('Playback speed, 1.0x'), findsOneWidget);
      expect(
        find.semantics.byLabel('Pause after verse, 3 seconds'),
        findsOneWidget,
      );
      expect(
        find.semantics.byLabel('Audio voice, ${AudioVoice.female.label}'),
        findsOneWidget,
      );
      expect(
        find.semantics.byLabel(
          'Repeat behavior, ${AudioRepeatBehavior.continueOn.label}',
        ),
        findsOneWidget,
      );
      expect(
        find.semantics.byLabel('Playback scope, Chapter'),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('TextScreen excludes hidden bottom menu bar from semantics', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      getIt.registerSingleton<DatabaseHelper>(_FakeDbHelper());
      getIt.registerSingleton<AnnotationService>(_FakeAnnotationService());
      final tabManager = TabManager();
      await tabManager.init();
      getIt.registerSingleton<TabManager>(tabManager);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: TextScreen(bookId: 1, chapter: 1),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.semantics.byLabel('Highlight'), findsNothing);
      expect(find.semantics.byLabel('Note'), findsNothing);
      expect(find.semantics.byLabel('Copy'), findsNothing);
      handle.dispose();
    });
  });

  group('Theme caching and root rebuild isolation', () {
    test(
      'AppState caches ThemeData across reads and non-theme changes',
      () async {
        final first = appState.lightThemeData;
        final second = appState.lightThemeData;
        expect(identical(first, second), isTrue);

        await appState.setTextSize(28.0);
        expect(identical(first, appState.lightThemeData), isTrue);

        await appState.setAppThemeId('paper');
        expect(identical(first, appState.lightThemeData), isFalse);
      },
    );

    testWidgets('MaterialApp rebuilds only on theme notifier changes', (
      tester,
    ) async {
      var buildCount = 0;
      await tester.pumpWidget(
        _CountingMaterialAppHarness(
          appState: appState,
          onBuild: () => buildCount++,
        ),
      );
      expect(buildCount, 1);

      await appState.setTextSize(26.0);
      await appState.setWordsOfJesusInRed(true);
      await tester.pump();
      expect(buildCount, 1);

      await appState.setAppThemeId('paper');
      await tester.pump();
      expect(buildCount, 2);

      await appState.setThemeMode(ThemeMode.dark);
      await tester.pump();
      expect(buildCount, 3);
    });
  });

  group('Core lifecycle and edge-case guards', () {
    testWidgets('TextScreen.dispose does not mutate parent chooser notifier', (
      tester,
    ) async {
      getIt.registerSingleton<DatabaseHelper>(_FakeDbHelper());
      getIt.registerSingleton<AnnotationService>(_FakeAnnotationService());
      final tabManager = TabManager();
      await tabManager.init();
      getIt.registerSingleton<TabManager>(tabManager);

      final chooserNotifier = ValueNotifier<(int, int, int?)?>((1, 50, null));
      var notified = false;
      chooserNotifier.addListener(() => notified = true);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TextScreen(
              bookId: 1,
              chapter: 1,
              chapterChooserNotifier: chooserNotifier,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      expect(notified, isFalse);
      expect(chooserNotifier.value, (1, 50, null));
      chooserNotifier.dispose();
    });

    testWidgets(
      'AboutPage survives immediate unmount before version resolves',
      (tester) async {
        final completer = Completer<Map<String, dynamic>>();
        const channel = MethodChannel('dev.fluttercommunity.plus/package_info');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (_) => completer.future);
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
        });

        await tester.pumpWidget(const MaterialApp(home: AboutPage()));
        await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
        completer.complete({
          'appName': 'BSB',
          'packageName': 'dev.ethnos.bsb',
          'version': '2.10.1',
          'buildNumber': '41',
        });
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('NumericKeypadChooser invokes onBackPressed on system back', (
      tester,
    ) async {
      var backCalled = false;
      var dismissCalled = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NumericKeypadChooser(
              title: 'Genesis 1',
              label: 'Verse',
              maxCount: 31,
              onBackPressed: () => backCalled = true,
              onDismiss: () => dismissCalled = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      await navigator.maybePop();
      await tester.pumpAndSettle();

      expect(backCalled, isTrue);
      expect(dismissCalled, isFalse);
    });

    testWidgets('SettingsPage Text Size dialog does not overflow at 50pt', (
      tester,
    ) async {
      getIt.registerSingleton<AudioDownloadService>(
        _FakeAudioDownloadService(),
      );
      await appState.setTextSize(50.0);

      await tester.pumpWidget(
        const MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(1.5)),
          child: MaterialApp(home: SettingsPage()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Text Size'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    test(
      'DatabaseHelper._chapterWordsCache evicts LRU entries past 20',
      () async {
        final db = _FakeDbHelper();
        for (var ch = 1; ch <= 20; ch++) {
          await db.getChapterWords(1, ch);
        }
        expect(db.chapterWordsCacheLength, 20);
        expect(db.getChapterCalls, 20);

        // Promote chapter 1 as most-recently used.
        await db.getChapterWords(1, 1);
        expect(db.getChapterCalls, 20);

        // Loading chapter 21 should evict chapter 2 (not chapter 1).
        await db.getChapterWords(1, 21);
        expect(db.chapterWordsCacheLength, 20);
        expect(db.getChapterCalls, 21);

        // Chapter 1 must still be cached.
        await db.getChapterWords(1, 1);
        expect(db.getChapterCalls, 21);

        // Chapter 2 must have been evicted and reloaded.
        await db.getChapterWords(1, 2);
        expect(db.getChapterCalls, 22);
      },
    );
  });
}
