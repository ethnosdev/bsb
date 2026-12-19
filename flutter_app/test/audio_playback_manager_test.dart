import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:bsb/infrastructure/audio/audio_download_service.dart';
import 'package:bsb/infrastructure/audio/audio_models.dart';
import 'package:bsb/infrastructure/audio/audio_playback_manager.dart';
import 'package:bsb/infrastructure/audio/bsb_audio_handler.dart';
import 'package:bsb/infrastructure/audio/verse_timings.dart';
import 'package:bsb/infrastructure/reference.dart';
import 'package:bsb/ui/settings/user_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:rxdart/rxdart.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeAudioDownloadService extends AudioDownloadService {
  final Set<(int, int)> downloadedChapters = <(int, int)>{};
  final List<(int, int)> downloadCalls = <(int, int)>[];
  final List<(int, int)> preDownloadCalls = <(int, int)>[];

  Future<File> Function(
    int bookId,
    int chapter,
    AudioCancelToken? cancelToken,
    void Function(double?)? onProgress,
  )?
  onDownloadChapter;

  FakeAudioDownloadService({bool preSeedJohn10And11 = true})
    : super(isApplePlatform: false) {
    if (preSeedJohn10And11) {
      downloadedChapters.add((43, 10));
      downloadedChapters.add((43, 11));
    }
  }

  @override
  Future<bool> isDownloaded(AudioVoice voice, int bookId, int chapter) async =>
      downloadedChapters.contains((bookId, chapter));

  @override
  Future<File?> getLocalFile(AudioVoice voice, int bookId, int chapter) async {
    if (!downloadedChapters.contains((bookId, chapter))) return null;
    return File('/tmp/fake_${voice.id}_${bookId}_$chapter.opus');
  }

  @override
  Future<File> downloadChapter(
    AudioVoice voice,
    int bookId,
    int chapter, {
    AudioCancelToken? cancelToken,
    void Function(double? progress)? onProgress,
    bool isBackgroundPreDownload = false,
  }) async {
    downloadCalls.add((bookId, chapter));
    if (cancelToken?.isCancelled ?? false) {
      throw const AudioDownloadException(
        AudioDownloadErrorKind.cancelled,
        'Download cancelled',
      );
    }
    if (onDownloadChapter != null) {
      return onDownloadChapter!(bookId, chapter, cancelToken, onProgress);
    }
    onProgress?.call(null);
    onProgress?.call(1.0);
    downloadedChapters.add((bookId, chapter));
    return File('/tmp/fake_${voice.id}_${bookId}_$chapter.opus');
  }

  @override
  Future<void> preDownloadChapter(
    AudioVoice voice,
    int bookId,
    int chapter,
  ) async {
    preDownloadCalls.add((bookId, chapter));
    downloadedChapters.add((bookId, chapter));
  }

  @override
  Future<void> deleteChapter(AudioVoice voice, int bookId, int chapter) async {
    final scope = AudioDeleteScope.chapter(voice, bookId, chapter);
    await onBeforeDelete?.call(scope);
    downloadedChapters.remove((bookId, chapter));
  }

  @override
  Future<void> deleteBook(AudioVoice voice, int bookId) async {
    final scope = AudioDeleteScope.book(voice, bookId);
    await onBeforeDelete?.call(scope);
    downloadedChapters.removeWhere((e) => e.$1 == bookId);
  }

  @override
  Future<void> deleteVoice(AudioVoice voice) async {
    final scope = AudioDeleteScope.voice(voice);
    await onBeforeDelete?.call(scope);
  }

  @override
  Future<void> deleteAll() async {
    const scope = AudioDeleteScope.all();
    await onBeforeDelete?.call(scope);
    downloadedChapters.clear();
  }
}

class MockAudioPlayer extends AudioPlayer {
  double currentSpeed = 1.0;
  Duration currentPosition = Duration.zero;
  Duration? currentDuration = const Duration(minutes: 5);
  bool isPlaying = false;
  int setAudioSourceCalls = 0;
  AudioSource? lastAudioSource;
  Duration? lastInitialPosition;
  ProcessingState currentProcessingState = ProcessingState.ready;
  Future<Duration?> Function(AudioSource source, Duration? initialPosition)?
  onSetAudioSource;
  Future<void> Function(Duration? position)? onSeek;

  final StreamController<Duration> positionController =
      StreamController<Duration>.broadcast();
  final StreamController<PlayerState> playerStateController =
      StreamController<PlayerState>.broadcast();
  final StreamController<PlaybackEvent> eventController =
      StreamController<PlaybackEvent>.broadcast();

  @override
  Stream<Duration> get positionStream => positionController.stream;

  @override
  Stream<Duration> get bufferedPositionStream => Stream.value(Duration.zero);

  @override
  Stream<Duration?> get durationStream => Stream.value(currentDuration);

  @override
  Stream<PlayerState> get playerStateStream => playerStateController.stream;

  @override
  Stream<PlaybackEvent> get playbackEventStream => eventController.stream;

  @override
  ProcessingState get processingState => currentProcessingState;

  @override
  double get speed => currentSpeed;

  @override
  Future<void> setSpeed(double speed) async {
    currentSpeed = speed;
  }

  LoopMode currentLoopMode = LoopMode.off;

  @override
  Future<void> setLoopMode(LoopMode mode) async {
    currentLoopMode = mode;
  }

  @override
  Duration get position => currentPosition;

  @override
  Duration? get duration => currentDuration;

  @override
  bool get playing => isPlaying;

  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    int? initialIndex,
    Duration? initialPosition,
    bool preload = true,
  }) async {
    setAudioSourceCalls++;
    lastAudioSource = source;
    lastInitialPosition = initialPosition;
    if (onSetAudioSource != null) {
      final duration = await onSetAudioSource!(source, initialPosition);
      currentPosition = initialPosition ?? Duration.zero;
      currentProcessingState = ProcessingState.ready;
      return duration;
    }
    currentPosition = initialPosition ?? Duration.zero;
    currentProcessingState = ProcessingState.ready;
    return currentDuration;
  }

  bool holdPlayFutureUntilPaused = false;
  Completer<void>? _playCompleter;

  void _completePendingPlay() {
    if (_playCompleter != null && !_playCompleter!.isCompleted) {
      _playCompleter!.complete();
    }
    _playCompleter = null;
  }

  @override
  Future<void> play() async {
    isPlaying = true;
    playerStateController.add(PlayerState(true, ProcessingState.ready));
    if (holdPlayFutureUntilPaused) {
      _completePendingPlay();
      _playCompleter = Completer<void>();
      return _playCompleter!.future;
    }
  }

  @override
  Future<void> pause() async {
    isPlaying = false;
    _completePendingPlay();
    playerStateController.add(PlayerState(false, ProcessingState.ready));
  }

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    if (onSeek != null) {
      await onSeek!(position);
    }
    if (position != null) {
      currentPosition = position;
      positionController.add(position);
    }
  }

  @override
  Future<void> stop() async {
    isPlaying = false;
    currentProcessingState = ProcessingState.idle;
    _completePendingPlay();
  }

  void emitPosition(Duration pos) {
    currentPosition = pos;
    positionController.add(pos);
  }

  void emitCompleted() {
    playerStateController.add(PlayerState(false, ProcessingState.completed));
  }

  @override
  Future<void> dispose() async {
    _completePendingPlay();
    await positionController.close();
    await playerStateController.close();
    await eventController.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const john10Timings = ChapterTimings(
    bookId: 43,
    chapter: 10,
    verses: [
      VerseTiming(
        verse: 1,
        start: Duration(milliseconds: 4700),
        end: Duration(milliseconds: 12950),
      ),
      VerseTiming(
        verse: 2,
        start: Duration(milliseconds: 12950),
        end: Duration(milliseconds: 16690),
      ),
      VerseTiming(
        verse: 3,
        start: Duration(milliseconds: 16690),
        end: Duration(milliseconds: 24830),
      ),
    ],
  );

  const john11Timings = ChapterTimings(
    bookId: 43,
    chapter: 11,
    verses: [
      VerseTiming(
        verse: 1,
        start: Duration(milliseconds: 4000),
        end: Duration(milliseconds: 10000),
      ),
      VerseTiming(
        verse: 2,
        start: Duration(milliseconds: 10000),
        end: Duration(milliseconds: 15000),
      ),
    ],
  );

  late UserSettings userSettings;
  late MockAudioPlayer mockPlayer;
  late MockAudioPlayer mockSilencePlayer;
  late FakeAudioDownloadService fakeDownloadService;
  late BsbAudioHandler audioHandler;
  late AudioPlaybackManager manager;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    userSettings = UserSettings();
    await userSettings.init();

    mockPlayer = MockAudioPlayer();
    mockSilencePlayer = MockAudioPlayer();
    fakeDownloadService = FakeAudioDownloadService();
    audioHandler = BsbAudioHandler(
      player: mockPlayer,
      silencePlayer: mockSilencePlayer,
      downloadService: fakeDownloadService,
      timingsLoader: (voiceId, bookId, chapter) async {
        if (bookId == 43 && chapter == 10) return john10Timings;
        if (bookId == 43 && chapter == 11) return john11Timings;
        return ChapterTimings.empty(bookId, chapter);
      },
    );
    manager = AudioPlaybackManager(
      audioHandler: audioHandler,
      userSettings: userSettings,
      downloadService: fakeDownloadService,
    );
  });

  tearDown(() async {
    manager.dispose();
    await audioHandler.dispose();
    fakeDownloadService.dispose();
  });

  group('AudioPlaybackManager logic', () {
    test('default settings are loaded from userSettings', () {
      expect(manager.speedNotifier.value, 1.0);
      expect(manager.playContextNotifier.value, AudioPlayContext.chapter);
      expect(
        manager.repeatBehaviorNotifier.value,
        AudioRepeatBehavior.continueOn,
      );
      expect(manager.audioTabIdNotifier.value, isNull);
    });

    test('setRepeatBehavior in Chapter context persists and migrates legacy keys', () {
      expect(
        AudioRepeatBehavior.fromString('continuous'),
        AudioRepeatBehavior.continueOn,
      );
      expect(
        AudioRepeatBehavior.fromString('repeatChapter'),
        AudioRepeatBehavior.repeat,
      );
      expect(
        AudioRepeatBehavior.fromString('stopAfterChapter'),
        AudioRepeatBehavior.stop,
      );

      manager.setRepeatBehavior(AudioRepeatBehavior.repeat);
      expect(
        manager.repeatBehaviorNotifier.value,
        AudioRepeatBehavior.repeat,
      );
      expect(audioHandler.repeatBehavior, AudioRepeatBehavior.repeat);
      expect(userSettings.audioPlayMode, 'repeat');

      manager.setRepeatBehavior(AudioRepeatBehavior.stop);
      expect(userSettings.audioPlayMode, 'stop');

      // Transient Repeat changes in Verse context do not overwrite chapter-level preference
      manager.setPlayContext(AudioPlayContext.verse);
      manager.setRepeatBehavior(AudioRepeatBehavior.continueOn);
      expect(userSettings.audioPlayMode, 'stop');
    });

    test('setSpeed updates handler, notifier, and persists to userSettings', () async {
      await manager.setSpeed(1.5);
      expect(manager.speedNotifier.value, 1.5);
      expect(mockPlayer.currentSpeed, 1.5);
      expect(userSettings.audioSpeed, 1.5);
    });

    test('closePlayer clears audioTabIdNotifier and hides player', () async {
      manager.audioTabIdNotifier.value = 'tab-1';
      manager.isPlayerVisible.value = true;
      await manager.closePlayer();
      expect(manager.isPlayerVisible.value, isFalse);
      expect(manager.audioTabIdNotifier.value, isNull);
    });

    test('playFromVerse starts verse 1 at 0:00 and verse N at start_ms, reusing loaded chapter', () async {
      await manager.playFromVerse(43, 10, 1);
      expect(mockPlayer.setAudioSourceCalls, 1);
      expect(mockPlayer.lastInitialPosition, Duration.zero);
      expect(manager.isPlayerVisible.value, isTrue);

      // Same chapter: seeks directly without calling setAudioSource again
      await manager.playFromVerse(43, 10, 2);
      await Future<void>.delayed(Duration.zero);
      expect(mockPlayer.setAudioSourceCalls, 1);
      expect(mockPlayer.currentPosition, const Duration(milliseconds: 12950));
      expect(manager.currentVerseNotifier.value, 2);

      // Different chapter: calls setAudioSource again
      await manager.playFromVerse(1, 1, 1);
      expect(mockPlayer.setAudioSourceCalls, 2);
      expect(mockPlayer.lastInitialPosition, Duration.zero);
    });

    test('skipToNextVerse and skipToPreviousVerse respect timings and 2-second rule', () async {
      await audioHandler.playChapter(43, 10);
      expect(manager.currentVerseNotifier.value, isNull); // announcement

      // Announcement -> Next Verse goes to verse 1 start
      await manager.skipToNextVerse();
      await Future<void>.delayed(Duration.zero);
      expect(mockPlayer.currentPosition, const Duration(milliseconds: 4700));
      expect(manager.currentVerseNotifier.value, 1);

      // Verse 1 -> Next Verse goes to verse 2 start
      await manager.skipToNextVerse();
      await Future<void>.delayed(Duration.zero);
      expect(mockPlayer.currentPosition, const Duration(milliseconds: 12950));
      expect(manager.currentVerseNotifier.value, 2);

      // > 2s into verse 2 -> Previous restarts verse 2
      mockPlayer.emitPosition(const Duration(milliseconds: 15500));
      await manager.skipToPreviousVerse();
      expect(mockPlayer.currentPosition, const Duration(milliseconds: 12950));

      // <= 2s into verse 2 -> Previous goes to verse 1
      await manager.skipToPreviousVerse();
      expect(mockPlayer.currentPosition, const Duration(milliseconds: 4700));
    });

    test('MediaItem title updates on verse change do not re-trigger onChapterChanged', () async {
      int chapterNotifications = 0;
      manager.onChapterChanged = (b, c) {
        chapterNotifications++;
      };

      await audioHandler.playChapter(43, 10);
      await Future<void>.delayed(Duration.zero);
      expect(chapterNotifications, 1);
      expect(audioHandler.mediaItem.value?.title, 'John 10');
      expect(audioHandler.mediaItem.value?.artist, 'Berean Standard Bible (Female)');

      mockPlayer.emitPosition(const Duration(milliseconds: 5000));
      await Future<void>.delayed(Duration.zero);
      expect(audioHandler.mediaItem.value?.title, 'John 10:1');
      expect(audioHandler.mediaItem.value?.artist, 'Berean Standard Bible (Female)');
      expect(chapterNotifications, 1);

      mockPlayer.emitPosition(const Duration(milliseconds: 13500));
      await Future<void>.delayed(Duration.zero);
      expect(audioHandler.mediaItem.value?.title, 'John 10:2');
      expect(chapterNotifications, 1);

      // Back to announcement restores plain chapter title without firing onChapterChanged
      mockPlayer.emitPosition(const Duration(milliseconds: 1000));
      await Future<void>.delayed(Duration.zero);
      expect(audioHandler.mediaItem.value?.title, 'John 10');
      expect(chapterNotifications, 1);
    });

    test('Verse context with Repeat loops verse and Continue advances to Chapter context', () async {
      await audioHandler.playChapter(43, 10);
      await manager.setPlayContext(AudioPlayContext.verse);
      manager.setRepeatBehavior(AudioRepeatBehavior.repeat);

      // Move into verse 1, then past verse 1 end -> loops back to v1 start_ms (4.7s), not 0:00
      await manager.seek(const Duration(milliseconds: 6000));
      mockPlayer.emitPosition(const Duration(milliseconds: 13000));
      await Future<void>.delayed(Duration.zero);
      expect(mockPlayer.currentPosition, const Duration(milliseconds: 4700));
      expect(manager.playContextNotifier.value, AudioPlayContext.verse);

      // Seek to last verse (v3) and emit completed -> seeks back to v3 start_ms (16.69s)
      await manager.seek(const Duration(milliseconds: 18000));
      mockPlayer.emitCompleted();
      await Future<void>.delayed(Duration.zero);
      expect(audioHandler.currentBookId, 43);
      expect(audioHandler.currentChapter, 10);
      expect(mockPlayer.currentPosition, const Duration(milliseconds: 16690));
      expect(mockPlayer.isPlaying, isTrue);

      // Switching to Continue advances past verse 1 end into Chapter context seamlessly
      await manager.seek(const Duration(milliseconds: 6000));
      manager.setRepeatBehavior(AudioRepeatBehavior.continueOn);
      mockPlayer.emitPosition(const Duration(milliseconds: 13000));
      await Future<void>.delayed(Duration.zero);
      expect(manager.playContextNotifier.value, AudioPlayContext.chapter);
      expect(mockPlayer.isPlaying, isTrue);
    });

    test('pauseBetweenVerses and speed persist and operate independently', () async {
      await manager.setSpeed(1.5);
      expect(manager.speedNotifier.value, 1.5);
      expect(manager.pauseBetweenVersesEnabledNotifier.value, isFalse);

      await manager.setPauseBetweenVerses(enabled: true, seconds: 8);
      expect(manager.pauseBetweenVersesEnabledNotifier.value, isTrue);
      expect(manager.pauseBetweenVersesSecondsNotifier.value, 8);
      expect(manager.speedNotifier.value, 1.5);
      expect(mockPlayer.currentSpeed, 1.5);
      expect(userSettings.audioPauseBetweenVersesEnabled, isTrue);
      expect(userSettings.audioPauseBetweenVersesSeconds, 8);

      // Clamping checks
      await manager.setPauseBetweenVerses(enabled: true, seconds: 120);
      expect(userSettings.audioPauseBetweenVersesSeconds, kMaxVersePauseSeconds);

      // Changing speed leaves pauseBetweenVerses enabled
      await manager.setSpeed(1.25);
      expect(manager.pauseBetweenVersesEnabledNotifier.value, isTrue);
      expect(userSettings.audioPauseBetweenVersesEnabled, isTrue);
      expect(mockPlayer.currentSpeed, 1.25);
    });

    test('pauseBetweenVerses plays verse 1 immediately, pauses with silence after v1, and resumes at v2', () async {
      await manager.setPauseBetweenVerses(enabled: true, seconds: 2);
      await audioHandler.playChapter(43, 10);
      expect(mockPlayer.isPlaying, isTrue);

      // Enter verse 1, then cross verse 1 end boundary (12950 ms)
      mockPlayer.emitPosition(const Duration(milliseconds: 6000));
      await Future<void>.delayed(Duration.zero);
      expect(manager.versePauseStateNotifier.value.isPaused, isFalse);

      mockPlayer.emitPosition(const Duration(milliseconds: 13000));
      await Future<void>.delayed(Duration.zero);

      // Main player paused & pre-seeked to verse 2 start; silence player plays; UI stays "playing"
      expect(mockPlayer.isPlaying, isFalse);
      expect(mockPlayer.currentPosition, const Duration(milliseconds: 12950));
      expect(mockSilencePlayer.isPlaying, isTrue);
      expect(mockSilencePlayer.currentLoopMode, LoopMode.one);
      expect(audioHandler.playbackState.value.playing, isTrue);
      expect(manager.versePauseStateNotifier.value.isPaused, isTrue);
      expect(manager.versePauseStateNotifier.value.remainingSeconds, 2);
      expect(manager.currentVerseNotifier.value, 2);
      expect(audioHandler.mediaItem.value?.title, 'John 10:2 (2s)');
      expect(audioHandler.mediaItem.value?.artist, 'Berean Standard Bible (Female)');

      // After >2s countdown finishes, silence pauses and main player resumes at verse 2 start
      await Future<void>.delayed(const Duration(milliseconds: 2200));
      expect(mockSilencePlayer.isPlaying, isFalse);
      expect(mockPlayer.isPlaying, isTrue);
      expect(mockPlayer.currentPosition, const Duration(milliseconds: 12950));
      expect(manager.versePauseStateNotifier.value.isPaused, isFalse);
      expect(audioHandler.mediaItem.value?.title, 'John 10:2');
    });

    test('pausing manually during between-verse pause cancels silence and parks at upcoming verse', () async {
      await manager.setPauseBetweenVerses(enabled: true, seconds: 5);
      await audioHandler.playChapter(43, 10);
      mockPlayer.emitPosition(const Duration(milliseconds: 6000));
      mockPlayer.emitPosition(const Duration(milliseconds: 13000));
      await Future<void>.delayed(Duration.zero);

      expect(audioHandler.isInVersePause, isTrue);
      expect(mockSilencePlayer.isPlaying, isTrue);

      await manager.pause();
      await Future<void>.delayed(Duration.zero);

      expect(audioHandler.isInVersePause, isFalse);
      expect(mockSilencePlayer.isPlaying, isFalse);
      expect(mockPlayer.isPlaying, isFalse);
      expect(audioHandler.playbackState.value.playing, isFalse);
      expect(mockPlayer.currentPosition, const Duration(milliseconds: 12950));
    });

    test('changing pause duration mid-countdown restarts countdown with new duration', () async {
      await manager.setPauseBetweenVerses(enabled: true, seconds: 2);
      await audioHandler.playChapter(43, 10);
      mockPlayer.emitPosition(const Duration(milliseconds: 6000));
      mockPlayer.emitPosition(const Duration(milliseconds: 13000));
      await Future<void>.delayed(Duration.zero);

      expect(audioHandler.isInVersePause, isTrue);
      expect(manager.versePauseStateNotifier.value.remainingSeconds, 2);

      // Update duration to 3s mid-countdown -> restarts at 3s
      await manager.setPauseBetweenVerses(enabled: true, seconds: 3);
      expect(manager.versePauseStateNotifier.value.isPaused, isTrue);
      expect(manager.versePauseStateNotifier.value.totalSeconds, 3);
      expect(manager.versePauseStateNotifier.value.remainingSeconds, 3);

      // After 2.2s (past old 2s deadline), still paused with 1s remaining
      await Future<void>.delayed(const Duration(milliseconds: 2200));
      expect(audioHandler.isInVersePause, isTrue);
      expect(manager.versePauseStateNotifier.value.remainingSeconds, 1);
      expect(mockPlayer.isPlaying, isFalse);

      // After final ~1s tick completes, narrator resumes
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      expect(audioHandler.isInVersePause, isFalse);
      expect(mockPlayer.isPlaying, isTrue);
    });

    test('Range context supports Stop, Repeat (single/cross-chapter), Continue, and Chapter Skip reset', () async {
      // Single-chapter selection from long-press starts in (Range, Stop) and stops after end
      final singleRange = Reference(
        bookId: 43,
        chapter: 10,
        verse: 1,
        endVerse: 2,
      );
      await manager.playSelection(singleRange);
      await Future<void>.delayed(Duration.zero);

      expect(manager.playContextNotifier.value, AudioPlayContext.range);
      expect(manager.repeatBehaviorNotifier.value, AudioRepeatBehavior.stop);
      expect(manager.activeRangeNotifier.value, singleRange);
      expect(mockPlayer.currentPosition, const Duration(milliseconds: 4700)); // v1 start, skipping announcement
      expect(mockPlayer.isPlaying, isTrue);

      // Finish verse 2 -> stops cleanly at range start (4700ms)
      mockPlayer.emitPosition(const Duration(milliseconds: 13500));
      mockPlayer.emitPosition(const Duration(milliseconds: 16800));
      await Future<void>.delayed(Duration.zero);
      expect(mockPlayer.isPlaying, isFalse);
      expect(mockPlayer.currentPosition, const Duration(milliseconds: 4700));

      // Switch to Repeat -> loops cross-chapter range John 10:2-11:1 cleanly
      final crossRange = Reference(
        bookId: 43,
        chapter: 10,
        verse: 2,
        endChapter: 11,
        endVerse: 1,
      );
      await manager.playSelection(crossRange);
      manager.setRepeatBehavior(AudioRepeatBehavior.repeat);
      await Future<void>.delayed(Duration.zero);
      expect(mockPlayer.currentPosition, const Duration(milliseconds: 12950));

      // Advance into last verse (John 10:3, ends at 24830ms) and finish -> moves to John 11:1 start (4000ms)
      mockPlayer.emitPosition(const Duration(milliseconds: 17000));
      mockPlayer.emitPosition(const Duration(milliseconds: 25000));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(audioHandler.currentChapter, 11);
      expect(mockPlayer.currentPosition, const Duration(milliseconds: 4000));

      // Finish John 11:1 -> loops back to John 10:2 start (12950ms)
      mockPlayer.emitPosition(const Duration(milliseconds: 10100));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(audioHandler.currentChapter, 10);
      expect(mockPlayer.currentPosition, const Duration(milliseconds: 12950));

      // Switch to Continue -> passing end transitions Context to Chapter cleanly
      manager.setRepeatBehavior(AudioRepeatBehavior.continueOn);
      mockPlayer.emitPosition(const Duration(milliseconds: 17000));
      mockPlayer.emitPosition(const Duration(milliseconds: 25000));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(audioHandler.currentChapter, 11);
      mockPlayer.emitPosition(const Duration(milliseconds: 10100));
      await Future<void>.delayed(Duration.zero);
      expect(manager.playContextNotifier.value, AudioPlayContext.chapter);

      // System player skipToNext skips verse within Range (preserving Range mode),
      // while navigating chapters resets activeRange and restores saved chapter Repeat preference.
      manager.setRepeatBehavior(AudioRepeatBehavior.repeat);
      await manager.playSelection(singleRange);
      expect(manager.playContextNotifier.value, AudioPlayContext.range);
      await audioHandler.skipToNext();
      await Future<void>.delayed(Duration.zero);
      expect(manager.playContextNotifier.value, AudioPlayContext.range);
      expect(mockPlayer.currentPosition, const Duration(milliseconds: 12950));

      await manager.navigateTabToChapter(43, 11);
      await Future<void>.delayed(Duration.zero);
      expect(manager.playContextNotifier.value, AudioPlayContext.chapter);
      expect(manager.activeRangeNotifier.value, isNull);
      expect(manager.repeatBehaviorNotifier.value, AudioRepeatBehavior.repeat);
      expect(audioHandler.currentChapter, 11);
    });

    test('OS player mirrors app controls and syncs speed, pause, and stop back to manager', () async {
      final localPlayer = MockAudioPlayer();
      final localSilencePlayer = MockAudioPlayer();
      final localDownloadService = FakeAudioDownloadService();
      final artUri = Uri.file('/tmp/test_logo.png');
      final customHandler = BsbAudioHandler(
        player: localPlayer,
        silencePlayer: localSilencePlayer,
        downloadService: localDownloadService,
        artworkUriLoader: () async => artUri,
        timingsLoader: (voiceId, bookId, chapter) async {
          if (bookId == 43 && chapter == 10) {
            return const ChapterTimings(
              bookId: 43,
              chapter: 10,
              verses: [
                VerseTiming(verse: 1, start: Duration(seconds: 4), end: Duration(seconds: 12)),
                VerseTiming(verse: 2, start: Duration(seconds: 12), end: Duration(seconds: 18)),
              ],
            );
          }
          return ChapterTimings.empty(bookId, chapter);
        },
      );
      final customManager = AudioPlaybackManager(
        audioHandler: customHandler,
        userSettings: userSettings,
        downloadService: localDownloadService,
      );

      await customManager.playOrToggleChapter(43, 10);
      await Future<void>.delayed(Duration.zero);

      expect(customHandler.mediaItem.value?.artUri, artUri);
      expect(customHandler.playbackState.value.controls, const [
        MediaControl.skipToPrevious,
        MediaControl.pause,
        MediaControl.skipToNext,
      ]);
      expect(customHandler.playbackState.value.systemActions, const {
        MediaAction.seek,
        MediaAction.setSpeed,
      });

      // OS skipToNext/skipToPrevious move verse-by-verse
      await customHandler.skipToNext();
      expect(localPlayer.currentPosition, const Duration(seconds: 4));
      await customHandler.skipToNext();
      expect(localPlayer.currentPosition, const Duration(seconds: 12));
      await customHandler.skipToPrevious();
      expect(localPlayer.currentPosition, const Duration(seconds: 4));

      // OS setSpeed syncs speedNotifier & userSettings
      await customHandler.setSpeed(1.5);
      await Future<void>.delayed(Duration.zero);
      expect(customManager.speedNotifier.value, 1.5);
      expect(userSettings.audioSpeed, 1.5);

      // OS pause saves position immediately
      localPlayer.emitPosition(const Duration(seconds: 15));
      await customHandler.pause();
      await Future<void>.delayed(Duration.zero);
      expect(userSettings.lastAudioBookId, 43);
      expect(userSettings.lastAudioChapter, 10);
      expect(userSettings.lastAudioPositionMs, 15000);

      // OS task removal / stop hides player UI
      expect(customManager.isPlayerVisible.value, isTrue);
      await customHandler.onTaskRemoved();
      expect(customManager.isPlayerVisible.value, isFalse);

      customManager.dispose();
      await customHandler.dispose();
    });

    test('playSelection plays 1 verse once; AppBar playOrToggleChapter restores Chapter & saved repeat', () async {
      // Save chapter repeat = repeat
      manager.setRepeatBehavior(AudioRepeatBehavior.repeat);
      expect(userSettings.audioPlayMode, 'repeat');

      // Long-press 1 verse -> Verse + Stop (does not overwrite saved chapter repeat)
      await manager.playSelection(Reference(bookId: 43, chapter: 10, verse: 2));
      await Future<void>.delayed(Duration.zero);
      expect(manager.playContextNotifier.value, AudioPlayContext.verse);
      expect(manager.repeatBehaviorNotifier.value, AudioRepeatBehavior.stop);
      expect(manager.lockedVerseNotifier.value, 2);
      expect(mockPlayer.currentPosition, const Duration(milliseconds: 12950));
      expect(userSettings.audioPlayMode, 'repeat');

      // Crossing verse 2 end stops playback cleanly at verse 2 start
      mockPlayer.emitPosition(const Duration(milliseconds: 16800));
      await Future<void>.delayed(Duration.zero);
      expect(mockPlayer.isPlaying, isFalse);
      expect(mockPlayer.currentPosition, const Duration(milliseconds: 12950));

      // AppBar Play Audio resets to Chapter and restores saved chapter repeat
      await manager.playOrToggleChapter(43, 10);
      await Future<void>.delayed(Duration.zero);
      expect(manager.playContextNotifier.value, AudioPlayContext.chapter);
      expect(manager.repeatBehaviorNotifier.value, AudioRepeatBehavior.repeat);
      expect(mockPlayer.currentPosition, Duration.zero);
      expect(mockPlayer.isPlaying, isTrue);
    });

    test('pauseBetweenVerses works with just_audio play() future contract and avoids boundary double-pause', () async {
      mockPlayer.holdPlayFutureUntilPaused = true;
      mockSilencePlayer.holdPlayFutureUntilPaused = true;

      await manager.setPauseBetweenVerses(enabled: true, seconds: 1);
      await audioHandler.playChapter(43, 10);
      expect(mockPlayer.isPlaying, isTrue);

      // Enter verse 1, then cross end boundary (12950 ms)
      mockPlayer.emitPosition(const Duration(milliseconds: 6000));
      mockPlayer.emitPosition(const Duration(milliseconds: 13000));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(mockPlayer.isPlaying, isFalse);
      expect(mockSilencePlayer.isPlaying, isTrue);
      expect(audioHandler.isInVersePause, isTrue);

      // Countdown finishes even when silencePlayer.play() never resolved on its own
      await Future<void>.delayed(const Duration(milliseconds: 1150));
      expect(mockSilencePlayer.isPlaying, isFalse);
      expect(mockPlayer.isPlaying, isTrue);
      expect(audioHandler.isInVersePause, isFalse);

      // Simulate Opus/CAF frame alignment landing 15ms before boundary right after resume -> no second pause
      mockPlayer.emitPosition(const Duration(milliseconds: 12935));
      mockPlayer.emitPosition(const Duration(milliseconds: 12960));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(audioHandler.isInVersePause, isFalse);
      expect(mockPlayer.isPlaying, isTrue);
    });

    test('navigateTabToChapter plays when playing, cues paused when paused, and resets Context to Chapter', () async {
      // Save chapter repeat preference = repeat, then enter a Range + Stop session
      manager.setRepeatBehavior(AudioRepeatBehavior.repeat);
      await manager.playSelection(
        Reference(bookId: 43, chapter: 10, verse: 2, endChapter: 10, endVerse: 3),
      );
      await Future<void>.delayed(Duration.zero);
      expect(manager.playContextNotifier.value, AudioPlayContext.range);
      expect(manager.repeatBehaviorNotifier.value, AudioRepeatBehavior.stop);
      expect(mockPlayer.isPlaying, isTrue);

      // Navigating while playing auto-plays the new chapter and restores Chapter + repeat
      await manager.navigateTabToChapter(43, 11);
      await Future<void>.delayed(Duration.zero);
      expect(audioHandler.currentBookId, 43);
      expect(audioHandler.currentChapter, 11);
      expect(mockPlayer.isPlaying, isTrue);
      expect(mockPlayer.currentPosition, Duration.zero);
      expect(manager.playContextNotifier.value, AudioPlayContext.chapter);
      expect(manager.activeRangeNotifier.value, isNull);
      expect(manager.repeatBehaviorNotifier.value, AudioRepeatBehavior.repeat);

      // Pause playback, then navigate to chapter 10 at verse 2 -> cues paused at verse 2 start
      await manager.pause();
      await Future<void>.delayed(Duration.zero);
      expect(mockPlayer.isPlaying, isFalse);

      await manager.navigateTabToChapter(43, 10, targetVerse: 2);
      await Future<void>.delayed(Duration.zero);
      expect(audioHandler.currentBookId, 43);
      expect(audioHandler.currentChapter, 10);
      expect(mockPlayer.isPlaying, isFalse);
      expect(mockPlayer.currentPosition, const Duration(milliseconds: 12950));
      expect(manager.currentVerseNotifier.value, 2);
    });

    test('failed audio load clears state so retrying the same chapter succeeds', () async {
      mockPlayer.onSetAudioSource = (_, _) async {
        throw Exception('Offline');
      };

      await manager.playOrToggleChapter(43, 10);
      expect(manager.isPlayerVisible.value, isFalse);
      expect(manager.playbackErrorNotifier.value, isNotNull);
      expect(audioHandler.hasLoadedSource, isFalse);
      expect(audioHandler.currentBookId, isNull);
      expect(audioHandler.currentChapter, isNull);

      // Retrying the exact same chapter once online reloads and starts playing
      mockPlayer.onSetAudioSource = null;
      await manager.playOrToggleChapter(43, 10);
      expect(manager.isPlayerVisible.value, isTrue);
      expect(manager.playbackErrorNotifier.value, isNull);
      expect(audioHandler.hasLoadedSource, isTrue);
      expect(mockPlayer.isPlaying, isTrue);
      expect(mockPlayer.setAudioSourceCalls, 2);

      // Failed playFromVerse on a new chapter also allows retrying that verse
      mockPlayer.onSetAudioSource = (_, _) async {
        throw Exception('Offline');
      };
      await manager.playFromVerse(43, 11, 2);
      expect(manager.isPlayerVisible.value, isFalse);
      expect(manager.playbackErrorNotifier.value, isNotNull);
      expect(audioHandler.hasLoadedSource, isFalse);

      mockPlayer.onSetAudioSource = null;
      await manager.playFromVerse(43, 11, 2);
      expect(manager.isPlayerVisible.value, isTrue);
      expect(manager.playbackErrorNotifier.value, isNull);
      expect(audioHandler.hasLoadedSource, isTrue);
      expect(mockPlayer.isPlaying, isTrue);
      expect(mockPlayer.currentPosition, const Duration(seconds: 10));
    });

    test('closePlayer followed by playOrToggleChapter on same chapter reloads and resumes saved position', () async {
      await manager.playOrToggleChapter(43, 10);
      mockPlayer.emitPosition(const Duration(milliseconds: 14000));

      await manager.closePlayer();
      expect(audioHandler.hasLoadedSource, isFalse);
      expect(manager.isPlayerVisible.value, isFalse);
      expect(userSettings.lastAudioBookId, 43);
      expect(userSettings.lastAudioChapter, 10);
      expect(userSettings.lastAudioPositionMs, 14000);

      final callsBefore = mockPlayer.setAudioSourceCalls;
      await manager.playOrToggleChapter(43, 10);
      expect(mockPlayer.setAudioSourceCalls, callsBefore + 1);
      expect(
        mockPlayer.lastInitialPosition,
        const Duration(milliseconds: 14000),
      );
      expect(mockPlayer.isPlaying, isTrue);
    });

    test('rapid navigateTabToChapter suppresses PlayerInterruptedException and preserves autoPlay from verse pause', () async {
      await manager.setPauseBetweenVerses(enabled: true, seconds: 5);
      await manager.playOrToggleChapter(43, 10);
      mockPlayer.emitPosition(const Duration(milliseconds: 6000));
      mockPlayer.emitPosition(const Duration(milliseconds: 13000));
      await Future<void>.delayed(Duration.zero);
      expect(audioHandler.isInVersePause, isTrue);

      final firstLoadStarted = Completer<void>();
      final firstLoadCompleter = Completer<Duration?>();
      mockPlayer.onSetAudioSource = (_, _) {
        if (!firstLoadStarted.isCompleted) {
          firstLoadStarted.complete();
        }
        return firstLoadCompleter.future;
      };

      final firstNav = manager.navigateTabToChapter(43, 11);
      await firstLoadStarted.future;

      mockPlayer.onSetAudioSource = null;
      final secondNav = manager.navigateTabToChapter(43, 12);
      firstLoadCompleter.completeError(
        PlayerInterruptedException('Connection aborted'),
      );

      await Future.wait([firstNav, secondNav]);
      expect(manager.playbackErrorNotifier.value, isNull);
      expect(manager.isPlayerVisible.value, isTrue);
      expect(audioHandler.currentBookId, 43);
      expect(audioHandler.currentChapter, 12);
      expect(mockPlayer.isPlaying, isTrue);
    });

    test('skipToNextVerse, skipToPreviousVerse, and seek during verse pause cancel countdown and resume playback', () async {
      await manager.setPauseBetweenVerses(enabled: true, seconds: 5);
      await manager.playOrToggleChapter(43, 10);

      // Enter verse pause before verse 2
      mockPlayer.emitPosition(const Duration(milliseconds: 6000));
      mockPlayer.emitPosition(const Duration(milliseconds: 13000));
      await Future<void>.delayed(Duration.zero);
      expect(audioHandler.isInVersePause, isTrue);
      expect(mockPlayer.isPlaying, isFalse);

      await manager.skipToNextVerse();
      expect(audioHandler.isInVersePause, isFalse);
      expect(mockSilencePlayer.isPlaying, isFalse);
      expect(mockPlayer.isPlaying, isTrue);
      expect(mockPlayer.currentPosition, const Duration(milliseconds: 16690));

      // Enter verse pause before verse 2 again, then skip backward
      await manager.seek(const Duration(milliseconds: 6000));
      mockPlayer.emitPosition(const Duration(milliseconds: 13000));
      await Future<void>.delayed(Duration.zero);
      expect(audioHandler.isInVersePause, isTrue);

      await manager.skipToPreviousVerse();
      expect(audioHandler.isInVersePause, isFalse);
      expect(mockSilencePlayer.isPlaying, isFalse);
      expect(mockPlayer.isPlaying, isTrue);
      expect(mockPlayer.currentPosition, const Duration(milliseconds: 4700));

      // Enter verse pause again, then scrub directly
      mockPlayer.emitPosition(const Duration(milliseconds: 6000));
      mockPlayer.emitPosition(const Duration(milliseconds: 13000));
      await Future<void>.delayed(Duration.zero);
      expect(audioHandler.isInVersePause, isTrue);

      await manager.seek(const Duration(milliseconds: 17500));
      expect(audioHandler.isInVersePause, isFalse);
      expect(mockSilencePlayer.isPlaying, isFalse);
      expect(mockPlayer.isPlaying, isTrue);
      expect(mockPlayer.currentPosition, const Duration(milliseconds: 17500));
    });

    test('audio interruptions and becomingNoisy during verse pause cancel countdown and stay paused', () async {
      final localPlayer = MockAudioPlayer();
      final localSilencePlayer = MockAudioPlayer();
      final localDownloadService = FakeAudioDownloadService();
      final interruptionController =
          StreamController<AudioInterruptionEvent>.broadcast();
      final noisyController = StreamController<void>.broadcast();
      final customHandler = BsbAudioHandler(
        player: localPlayer,
        silencePlayer: localSilencePlayer,
        downloadService: localDownloadService,
        interruptionEvents: interruptionController.stream,
        becomingNoisyEvents: noisyController.stream,
        timingsLoader: (voiceId, bookId, chapter) async {
          if (bookId == 43 && chapter == 10) return john10Timings;
          return ChapterTimings.empty(bookId, chapter);
        },
      );
      final customManager = AudioPlaybackManager(
        audioHandler: customHandler,
        userSettings: userSettings,
        downloadService: localDownloadService,
      );

      await customManager.setPauseBetweenVerses(enabled: true, seconds: 5);
      await customManager.playOrToggleChapter(43, 10);
      localPlayer.emitPosition(const Duration(milliseconds: 6000));
      localPlayer.emitPosition(const Duration(milliseconds: 13000));
      await Future<void>.delayed(Duration.zero);
      expect(customHandler.isInVersePause, isTrue);

      // Ducking does not cancel verse pause
      interruptionController.add(
        AudioInterruptionEvent(true, AudioInterruptionType.duck),
      );
      await Future<void>.delayed(Duration.zero);
      expect(customHandler.isInVersePause, isTrue);

      // Non-duck interruption cancels verse pause and leaves player paused
      interruptionController.add(
        AudioInterruptionEvent(true, AudioInterruptionType.pause),
      );
      await Future<void>.delayed(Duration.zero);
      expect(customHandler.isInVersePause, isFalse);
      expect(localSilencePlayer.isPlaying, isFalse);
      expect(localPlayer.isPlaying, isFalse);

      // Re-enter verse pause, then simulate headphone unplug (becomingNoisy)
      await customHandler.play();
      localPlayer.emitPosition(const Duration(milliseconds: 6000));
      localPlayer.emitPosition(const Duration(milliseconds: 13000));
      await Future<void>.delayed(Duration.zero);
      expect(customHandler.isInVersePause, isTrue);

      noisyController.add(null);
      await Future<void>.delayed(Duration.zero);
      expect(customHandler.isInVersePause, isFalse);
      expect(localSilencePlayer.isPlaying, isFalse);
      expect(localPlayer.isPlaying, isFalse);

      customManager.dispose();
      await customHandler.dispose();
      await interruptionController.close();
      await noisyController.close();
    });

    test('Verse and Range stop/repeat boundaries never emit verse + 1 on stream or MediaItem', () async {
      final emittedVerses = <int?>[];
      final emittedTitles = <String>[];
      final verseSub = audioHandler.currentVerseStream.listen(emittedVerses.add);
      final mediaSub = audioHandler.mediaItem.listen((item) {
        if (item != null) emittedTitles.add(item.title);
      });

      // Verse 2 with Stop
      await manager.playSelection(Reference(bookId: 43, chapter: 10, verse: 2));
      await Future<void>.delayed(Duration.zero);
      emittedVerses.clear();
      emittedTitles.clear();

      mockPlayer.emitPosition(const Duration(milliseconds: 16800));
      await Future<void>.delayed(Duration.zero);
      expect(emittedVerses, isNot(contains(3)));
      expect(emittedTitles, isNot(contains('John 10:3')));

      // Verse 2 with Repeat
      manager.setRepeatBehavior(AudioRepeatBehavior.repeat);
      await manager.play();
      await Future<void>.delayed(Duration.zero);
      emittedVerses.clear();
      emittedTitles.clear();

      mockPlayer.emitPosition(const Duration(milliseconds: 16800));
      await Future<void>.delayed(Duration.zero);
      expect(emittedVerses, isNot(contains(3)));
      expect(emittedTitles, isNot(contains('John 10:3')));

      // Range 10:1-2 with Stop and Repeat
      await manager.playSelection(
        Reference(bookId: 43, chapter: 10, verse: 1, endChapter: 10, endVerse: 2),
      );
      await Future<void>.delayed(Duration.zero);
      emittedVerses.clear();
      emittedTitles.clear();

      mockPlayer.emitPosition(const Duration(milliseconds: 13500));
      mockPlayer.emitPosition(const Duration(milliseconds: 16800));
      await Future<void>.delayed(Duration.zero);
      expect(emittedVerses, isNot(contains(3)));
      expect(emittedTitles, isNot(contains('John 10:3')));

      manager.setRepeatBehavior(AudioRepeatBehavior.repeat);
      await manager.play();
      await Future<void>.delayed(Duration.zero);
      emittedVerses.clear();
      emittedTitles.clear();

      mockPlayer.emitPosition(const Duration(milliseconds: 13500));
      mockPlayer.emitPosition(const Duration(milliseconds: 16800));
      await Future<void>.delayed(Duration.zero);
      expect(emittedVerses, isNot(contains(3)));
      expect(emittedTitles, isNot(contains('John 10:3')));

      await verseSub.cancel();
      await mediaSub.cancel();
    });

    test('scrubbing to end of chapter while paused does not trigger verse-pause countdown or advance chapters', () async {
      await manager.setPauseBetweenVerses(enabled: true, seconds: 5);
      await manager.playOrToggleChapter(43, 10);
      await manager.pause();
      expect(mockPlayer.isPlaying, isFalse);

      await manager.seek(const Duration(milliseconds: 25000));
      await Future<void>.delayed(Duration.zero);

      expect(audioHandler.isInVersePause, isFalse);
      expect(mockSilencePlayer.isPlaying, isFalse);
      expect(audioHandler.currentChapter, 10);
      expect(mockPlayer.isPlaying, isFalse);
      expect(manager.currentVerseNotifier.value, 3);
    });

    test('first-play voice selection gates downloads, guards re-entrancy, and avoids pre-select state mutation', () async {
      fakeDownloadService.downloadedChapters.clear();
      var promptCalls = 0;
      final promptCompleter = Completer<AudioVoice?>();
      manager.selectFirstVoice = () {
        promptCalls++;
        return promptCompleter.future;
      };

      // Start two concurrent play attempts: only one prompt should open.
      final first = manager.playOrToggleChapter(1, 1);
      final second = manager.playOrToggleChapter(1, 1);
      await Future<void>.delayed(Duration.zero);

      expect(promptCalls, 1);
      expect(manager.isPlayerVisible.value, isFalse);
      expect(fakeDownloadService.downloadCalls, isEmpty);

      // Cancel: no download, voice remains unset, player stays hidden.
      promptCompleter.complete(null);
      await Future.wait([first, second]);
      expect(manager.isPlayerVisible.value, isFalse);
      expect(userSettings.audioVoice, isNull);
      expect(fakeDownloadService.downloadCalls, isEmpty);

      // Cancel on playSelection too: range/context state must not mutate.
      manager.selectFirstVoice = () async {
        promptCalls++;
        return null;
      };
      await manager.playSelection(
        Reference(bookId: 1, chapter: 2, verse: 1, endChapter: 2, endVerse: 5),
      );
      expect(promptCalls, 2);
      expect(manager.isPlayerVisible.value, isFalse);
      expect(manager.activeRangeNotifier.value, isNull);
      expect(manager.playContextNotifier.value, AudioPlayContext.chapter);

      // Confirm on playFromVerse: persists voice and downloads/plays.
      manager.selectFirstVoice = () async {
        promptCalls++;
        return AudioVoice.male;
      };
      await manager.playFromVerse(43, 10, 2);
      expect(promptCalls, 3);
      expect(userSettings.audioVoice, AudioVoice.male);
      expect(manager.voiceNotifier.value, AudioVoice.male);
      expect(audioHandler.voice, AudioVoice.male);
      expect(manager.isPlayerVisible.value, isTrue);
      expect(fakeDownloadService.downloadCalls, [(43, 10)]);
      expect(mockPlayer.isPlaying, isTrue);

      // Subsequent uncached play does not prompt again.
      await manager.playOrToggleChapter(43, 11);
      expect(promptCalls, 3);
      expect(fakeDownloadService.downloadCalls, [(43, 10), (43, 11)]);
    });

    test('paused chapter swipe defers download, preserves targetVerse, skips saving state, and downloads on play()', () async {
      // Load John 10 (cached) and pause it.
      await manager.playOrToggleChapter(43, 10);
      await manager.pause();
      await mockPlayer.seek(const Duration(seconds: 20));
      expect(mockPlayer.isPlaying, isFalse);

      // Mark book 1 chapter 1 as not downloaded.
      fakeDownloadService.downloadedChapters.remove((1, 1));
      fakeDownloadService.downloadCalls.clear();
      await userSettings.saveLastAudioState(43, 10, 20000);

      // Swipe to uncached chapter while paused with targetVerse 3.
      await manager.navigateTabToChapter(43, 11, targetVerse: 2);
      // Wait: 43:11 was preSeeded; remove it first for uncached swipe.
      fakeDownloadService.downloadedChapters.remove((43, 11));
      fakeDownloadService.downloadCalls.clear();
      await manager.navigateTabToChapter(43, 11, targetVerse: 2);

      // No download started; player stopped; !hasLoadedSource; state not overwritten.
      expect(fakeDownloadService.downloadCalls, isEmpty);
      expect(audioHandler.hasLoadedSource, isFalse);
      expect(audioHandler.currentBookId, 43);
      expect(audioHandler.currentChapter, 11);
      expect(manager.currentVerseNotifier.value, 2);
      expect(audioHandler.playbackState.value.processingState, AudioProcessingState.idle);
      expect(userSettings.lastAudioBookId, 43);
      expect(userSettings.lastAudioChapter, 10);

      // Pause/seek while !hasLoadedSource are no-ops.
      await manager.seek(const Duration(seconds: 5));
      await manager.skipToNextVerse();
      await manager.skipToPreviousVerse();
      await manager.pause();
      expect(userSettings.lastAudioChapter, 10);

      // Lock-screen / app play() downloads and resumes at targetVerse 2 position (10000ms).
      await audioHandler.play();
      expect(fakeDownloadService.downloadCalls, [(43, 11)]);
      expect(audioHandler.hasLoadedSource, isTrue);
      expect(mockPlayer.lastInitialPosition, const Duration(milliseconds: 10000));
      expect(mockPlayer.isPlaying, isTrue);
    });

    test('rapid active-swipe download cancellation keeps player visible without snackbar', () async {
      fakeDownloadService.downloadedChapters.remove((1, 1));
      fakeDownloadService.downloadedChapters.remove((1, 2));

      final ch1Started = Completer<void>();
      final ch1TokenHold = Completer<File>();
      fakeDownloadService.onDownloadChapter = (bookId, chapter, token, onProgress) {
        if (chapter == 1) {
          onProgress?.call(0.25);
          if (!ch1Started.isCompleted) ch1Started.complete();
          token?.addListener(() {
            if (!ch1TokenHold.isCompleted) {
              ch1TokenHold.completeError(
                const AudioDownloadException(
                  AudioDownloadErrorKind.cancelled,
                  'cancelled',
                ),
              );
            }
          });
          return ch1TokenHold.future;
        }
        fakeDownloadService.downloadedChapters.add((bookId, chapter));
        return Future.value(File('/tmp/fake_${bookId}_$chapter.opus'));
      };

      await manager.playOrToggleChapter(43, 10);
      expect(manager.isPlayerVisible.value, isTrue);

      final swipe1 = manager.navigateTabToChapter(1, 1);
      await ch1Started.future;
      expect(manager.downloadProgressNotifier.value?.chapter, 1);

      // Rapidly swipe to chapter 2 while chapter 1 is downloading.
      await manager.navigateTabToChapter(1, 2);
      await swipe1;

      expect(manager.isPlayerVisible.value, isTrue);
      expect(manager.playbackErrorNotifier.value, isNull);
      expect(audioHandler.currentBookId, 1);
      expect(audioHandler.currentChapter, 2);
      expect(mockPlayer.isPlaying, isTrue);
    });

    test('near-end pre-download triggers for short/long chapters, Continue after, multi-chapter Range, and empty timings', () async {
      // 1. Short chapter (<30s) in Continue after triggers immediately even with empty timings.
      mockPlayer.currentDuration = const Duration(seconds: 20);
      await manager.playOrToggleChapter(1, 1);
      fakeDownloadService.preDownloadCalls.clear();
      mockPlayer.emitPosition(const Duration(seconds: 1));
      await Future<void>.delayed(Duration.zero);
      expect(fakeDownloadService.preDownloadCalls, [(1, 2)]);

      // 2. Long chapter (>30s) in Continue after does not trigger until <= 30s remaining (speed-adjusted).
      mockPlayer.currentDuration = const Duration(minutes: 4);
      await manager.playOrToggleChapter(43, 10);
      fakeDownloadService.preDownloadCalls.clear();
      mockPlayer.emitPosition(const Duration(minutes: 2));
      await Future<void>.delayed(Duration.zero);
      expect(fakeDownloadService.preDownloadCalls, isEmpty);

      // At 2x speed, 50s remaining audio = 25s real time <= 30s -> triggers!
      await manager.setSpeed(2.0);
      mockPlayer.emitPosition(const Duration(minutes: 3, seconds: 10));
      await Future<void>.delayed(Duration.zero);
      expect(fakeDownloadService.preDownloadCalls, [(43, 11)]);

      // 3. Multi-chapter Range with Stop repeat still pre-downloads intermediate next chapter.
      await manager.setSpeed(1.0);
      mockPlayer.currentDuration = const Duration(minutes: 4);
      await manager.playSelection(
        Reference(bookId: 43, chapter: 10, verse: 1, endChapter: 11, endVerse: 2),
      );
      fakeDownloadService.preDownloadCalls.clear();
      mockPlayer.emitPosition(const Duration(minutes: 3, seconds: 40));
      await Future<void>.delayed(Duration.zero);
      expect(fakeDownloadService.preDownloadCalls, [(43, 11)]);
    });

    test('holds silence keepalive during cross-chapter download and verse-pause, and reports auto-advance errors', () async {
      await manager.playOrToggleChapter(43, 10);
      fakeDownloadService.downloadedChapters.remove((43, 11));

      final downloadStarted = Completer<void>();
      final downloadCompleter = Completer<File>();
      var silenceActiveDuringDownload = false;
      fakeDownloadService.onDownloadChapter = (bookId, chapter, token, _) {
        if (bookId == 43 && chapter == 11) {
          silenceActiveDuringDownload = mockSilencePlayer.isPlaying;
          if (!downloadStarted.isCompleted) downloadStarted.complete();
          return downloadCompleter.future;
        }
        fakeDownloadService.downloadedChapters.add((bookId, chapter));
        return Future.value(File('/tmp/fake_${bookId}_$chapter.opus'));
      };

      // Enable pause-between-verses and trigger cross-chapter verse pause at end of John 10.
      await manager.setPauseBetweenVerses(enabled: true, seconds: 5);
      mockPlayer.emitPosition(const Duration(milliseconds: 17500));
      mockPlayer.emitPosition(const Duration(milliseconds: 25000));
      await downloadStarted.future;

      expect(silenceActiveDuringDownload, isTrue);

      // Simulate network failure on auto-advance.
      downloadCompleter.completeError(
        const AudioDownloadException(AudioDownloadErrorKind.offline, 'offline'),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(manager.isPlayerVisible.value, isFalse);
      expect(
        manager.playbackErrorNotifier.value,
        'Unable to download audio. Check your internet connection (downloaded chapters still play offline).',
      );
      expect(mockSilencePlayer.isPlaying, isFalse);
    });

    test('isScopeActive resets active player on active-voice delete and ignores inactive voice', () async {
      await manager.setVoice(AudioVoice.female);
      // Delete while playing John 10 in Female
      await manager.playOrToggleChapter(43, 10);
      expect(manager.isPlayerVisible.value, isTrue);

      // Deleting the inactive Male copy must NOT stop Female playback.
      expect(
        audioHandler.isScopeActive(
          const AudioDeleteScope.chapter(AudioVoice.male, 43, 10),
        ),
        isFalse,
      );
      await fakeDownloadService.deleteChapter(AudioVoice.male, 43, 10);
      expect(manager.isPlayerVisible.value, isTrue);
      expect(audioHandler.hasLoadedSource, isTrue);

      // Deleting the active Female copy stops playback.
      fakeDownloadService.downloadedChapters.add((43, 10));
      await fakeDownloadService.deleteChapter(AudioVoice.female, 43, 10);
      expect(manager.isPlayerVisible.value, isFalse);
      expect(audioHandler.hasLoadedSource, isFalse);

      // Delete target chapter during cross-chapter verse pause (John 10 -> John 11)
      fakeDownloadService.downloadedChapters.add((43, 10));
      fakeDownloadService.downloadedChapters.add((43, 11));
      await manager.setPauseBetweenVerses(enabled: true, seconds: 5);
      await manager.playOrToggleChapter(43, 10);
      mockPlayer.emitPosition(const Duration(milliseconds: 17500));
      mockPlayer.emitPosition(const Duration(milliseconds: 25000));
      await Future<void>.delayed(Duration.zero);

      expect(
        audioHandler.isScopeActive(
          const AudioDeleteScope.chapter(AudioVoice.female, 43, 11),
        ),
        isTrue,
      );
      await fakeDownloadService.deleteBook(AudioVoice.female, 43);
      expect(manager.isPlayerVisible.value, isFalse);
      expect(audioHandler.isInVersePause, isFalse);
    });

    test('maps typed download errors and suppresses cancelled errors', () async {
      fakeDownloadService.downloadedChapters.clear();

      AudioDownloadErrorKind nextError = AudioDownloadErrorKind.offline;
      fakeDownloadService.onDownloadChapter = (_, _, _, _) async {
        throw AudioDownloadException(nextError, 'test error');
      };

      await manager.playOrToggleChapter(1, 1);
      expect(
        manager.playbackErrorNotifier.value,
        'Unable to download audio. Check your internet connection (downloaded chapters still play offline).',
      );

      nextError = AudioDownloadErrorKind.insufficientStorage;
      await manager.playOrToggleChapter(1, 1);
      expect(
        manager.playbackErrorNotifier.value,
        'Not enough storage space to download audio. Free up space or delete chapters in Settings -> Audio Downloads.',
      );

      nextError = AudioDownloadErrorKind.corruptResponse;
      await manager.playOrToggleChapter(1, 1);
      expect(
        manager.playbackErrorNotifier.value,
        'Unable to download audio. Please try again.',
      );

      nextError = AudioDownloadErrorKind.cancelled;
      await manager.playOrToggleChapter(1, 1);
      expect(manager.playbackErrorNotifier.value, isNull);
    });

    test('migrateAudioNarratorIfNeeded clears saved Souer resume position once', () async {
      SharedPreferences.setMockInitialValues({
        'lastAudioBookId': 1,
        'lastAudioChapter': 1,
        'lastAudioPositionMs': 45000,
      });
      final upgradedSettings = UserSettings();
      await upgradedSettings.init();

      await upgradedSettings.migrateAudioNarratorIfNeeded();
      expect(upgradedSettings.audioNarratorVersion, 'kokoro');
      expect(upgradedSettings.lastAudioBookId, isNull);
      expect(upgradedSettings.lastAudioChapter, isNull);
      expect(upgradedSettings.lastAudioPositionMs, isNull);

      // Saving new Kokoro position later is preserved on subsequent launches.
      await upgradedSettings.saveLastAudioState(43, 10, 12000);
      await upgradedSettings.migrateAudioNarratorIfNeeded();
      expect(upgradedSettings.lastAudioBookId, 43);
      expect(upgradedSettings.lastAudioChapter, 10);
      expect(upgradedSettings.lastAudioPositionMs, 12000);
    });

    test('completing a chapter with duplicate completed events advances exactly one chapter', () async {
      fakeDownloadService.downloadedChapters.clear();
      fakeDownloadService.downloadedChapters.add((43, 10));

      final ch11Started = Completer<void>();
      final ch11Completer = Completer<File>();
      fakeDownloadService.onDownloadChapter = (bookId, chapter, token, _) {
        if (bookId == 43 && chapter == 11) {
          if (!ch11Started.isCompleted) ch11Started.complete();
          return ch11Completer.future;
        }
        fakeDownloadService.downloadedChapters.add((bookId, chapter));
        return Future.value(File('/tmp/fake_${bookId}_$chapter.opus'));
      };

      await manager.playOrToggleChapter(43, 10);
      expect(audioHandler.currentBookId, 43);
      expect(audioHandler.currentChapter, 10);

      // Simulate just_audio completing while playing=true, followed by a
      // secondary completed event (e.g. from playing->false transition) while
      // chapter 11 is downloading.
      mockPlayer.currentProcessingState = ProcessingState.completed;
      mockPlayer.playerStateController.add(
        PlayerState(true, ProcessingState.completed),
      );
      await ch11Started.future;

      mockPlayer.playerStateController.add(
        PlayerState(false, ProcessingState.completed),
      );
      await Future<void>.delayed(Duration.zero);

      ch11Completer.complete(File('/tmp/fake_43_11.opus'));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(fakeDownloadService.downloadCalls, [(43, 11)]);
      expect(audioHandler.currentBookId, 43);
      expect(audioHandler.currentChapter, 11);
      expect(mockPlayer.isPlaying, isTrue);
    });

    test('skipToNextVerse and skipToPreviousVerse advance cleanly even when player seek lands short of verse start', () async {
      await manager.playOrToggleChapter(43, 10);
      await manager.pause();

      // Seek to verse 1 (4700 ms), then simulate player landing 1 ms early (4699 ms).
      await manager.skipToNextVerse();
      expect(manager.currentVerseNotifier.value, 1);
      mockPlayer.emitPosition(const Duration(milliseconds: 4699));
      await Future<void>.delayed(Duration.zero);
      expect(manager.currentVerseNotifier.value, 1);

      // Next verse advances to verse 2 (12950 ms) instead of re-seeking verse 1.
      await manager.skipToNextVerse();
      expect(manager.currentVerseNotifier.value, 2);
      expect(mockPlayer.currentPosition, const Duration(milliseconds: 12950));

      // Simulate VBR TOC seek landing 1200 ms early (11750 ms).
      mockPlayer.emitPosition(const Duration(milliseconds: 11750));
      await Future<void>.delayed(Duration.zero);
      expect(manager.currentVerseNotifier.value, 2);

      // Next verse advances to verse 3 (16690 ms).
      await manager.skipToNextVerse();
      expect(manager.currentVerseNotifier.value, 3);
      expect(mockPlayer.currentPosition, const Duration(milliseconds: 16690));

      // Simulate landing 500 ms short of last verse (16190 ms): hasNextVerse is false.
      mockPlayer.emitPosition(const Duration(milliseconds: 16190));
      await Future<void>.delayed(Duration.zero);
      expect(manager.currentVerseNotifier.value, 3);
      expect(manager.hasNextVerse(mockPlayer.currentPosition), isFalse);

      // Previous verse steps back cleanly to verse 2 (12950 ms).
      await manager.skipToPreviousVerse();
      expect(manager.currentVerseNotifier.value, 2);
      expect(mockPlayer.currentPosition, const Duration(milliseconds: 12950));
    });

    test('loads local Opus with precise Darwin timing and no MP3 extractor flags', () async {
      await manager.playOrToggleChapter(43, 10);

      final source = mockPlayer.lastAudioSource;
      expect(source, isA<ProgressiveAudioSource>());
      final progressive = source! as ProgressiveAudioSource;
      expect(progressive.uri, Uri.file('/tmp/fake_afbella_43_10.opus'));
      expect(
        progressive.options?.darwinAssetOptions?.preferPreciseDurationAndTiming,
        isTrue,
      );
      expect(progressive.options?.androidExtractorOptions, isNull);
    });

    test('switching voices mid-playback reloads current verse and preserves play/pause state', () async {
      await manager.setVoice(AudioVoice.female);
      await manager.playFromVerse(43, 10, 2);
      expect(manager.currentVerseNotifier.value, 2);
      expect(mockPlayer.isPlaying, isTrue);

      await manager.setVoice(AudioVoice.male);
      expect(userSettings.audioVoice, AudioVoice.male);
      expect(audioHandler.voice, AudioVoice.male);
      expect(manager.currentVerseNotifier.value, 2);
      expect(mockPlayer.isPlaying, isTrue);
      expect(
        (mockPlayer.lastAudioSource! as ProgressiveAudioSource).uri,
        Uri.file('/tmp/fake_amliam_43_10.opus'),
      );

      // Pause then switch back to Female: stays paused at verse 2.
      await manager.pause();
      await manager.setVoice(AudioVoice.female);
      expect(mockPlayer.isPlaying, isFalse);
      expect(manager.currentVerseNotifier.value, 2);
      expect(
        (mockPlayer.lastAudioSource! as ProgressiveAudioSource).uri,
        Uri.file('/tmp/fake_afbella_43_10.opus'),
      );
    });

    test('handles Kokoro non-contiguous inter-verse silence gaps cleanly', () async {
      // Simulate ~1 second silence gaps between verses (like af_bella).
      const gappedTimings = ChapterTimings(
        bookId: 1,
        chapter: 1,
        verses: [
          VerseTiming(
            verse: 1,
            start: Duration(milliseconds: 3650),
            end: Duration(milliseconds: 7100),
          ),
          VerseTiming(
            verse: 2,
            start: Duration(milliseconds: 8100),
            end: Duration(milliseconds: 18120),
          ),
          VerseTiming(
            verse: 3,
            start: Duration(milliseconds: 19045),
            end: Duration(milliseconds: 22295),
          ),
        ],
      );

      final localPlayer = MockAudioPlayer();
      final localSilence = MockAudioPlayer();
      final localDownload = FakeAudioDownloadService()
        ..downloadedChapters.add((1, 1));
      final localHandler = BsbAudioHandler(
        player: localPlayer,
        silencePlayer: localSilence,
        downloadService: localDownload,
        timingsLoader: (_, _, _) async => gappedTimings,
      );
      final localManager = AudioPlaybackManager(
        audioHandler: localHandler,
        userSettings: userSettings,
        downloadService: localDownload,
      );
      addTearDown(() {
        localManager.dispose();
        localHandler.dispose();
      });

      // Continuous play holds verse 1 highlight across the 7100..8100 ms gap.
      await localHandler.playFromVerse(1, 1, 1, skipAnnouncement: true);
      expect(localManager.currentVerseNotifier.value, 1);
      localPlayer.emitPosition(const Duration(milliseconds: 7500));
      await Future<void>.delayed(Duration.zero);
      expect(localManager.currentVerseNotifier.value, 1);
      localPlayer.emitPosition(const Duration(milliseconds: 8150));
      await Future<void>.delayed(Duration.zero);
      expect(localManager.currentVerseNotifier.value, 2);

      // Pause After Verse pauses right when speech ends at 7100 ms and resumes
      // cleanly at verse 2 start (8100 ms), skipping the dead silence.
      await localManager.setPauseBetweenVerses(enabled: true, seconds: 5);
      await localHandler.playFromVerse(1, 1, 1, skipAnnouncement: true);
      localPlayer.emitPosition(const Duration(milliseconds: 7200));
      await Future<void>.delayed(Duration.zero);
      expect(localHandler.isInVersePause, isTrue);
      expect(localManager.versePauseStateNotifier.value.nextVerse, 2);
      await localManager.setPauseBetweenVerses(enabled: false);

      // Repeat Verse loops back to verse 1 start (3650 ms) at end (7100 ms).
      await localHandler.playFromVerse(1, 1, 1, skipAnnouncement: true);
      await localManager.setPlayContext(AudioPlayContext.verse);
      localManager.setRepeatBehavior(AudioRepeatBehavior.repeat);
      localPlayer.emitPosition(const Duration(milliseconds: 7150));
      await Future<void>.delayed(Duration.zero);
      expect(
        localPlayer.currentPosition,
        const Duration(milliseconds: 3650),
      );
    });

    test('stale pre-seek position during backward skipToPreviousVerse does not falsely end target verse', () async {
      await manager.setPauseBetweenVerses(enabled: true, seconds: 5);
      await manager.playOrToggleChapter(43, 10);

      // Move to verse 3 (16690 ms).
      await manager.skipToNextVerse(); // v1
      await manager.skipToNextVerse(); // v2
      await manager.skipToNextVerse(); // v3
      expect(manager.currentVerseNotifier.value, 3);

      // Simulate a stale pre-seek position tick (17000 ms, >= verse 2 end 16690 ms)
      // arriving while seeking backward to verse 2 (12950 ms).
      mockPlayer.onSeek = (_) async {
        mockPlayer.emitPosition(const Duration(milliseconds: 17000));
      };

      await manager.skipToPreviousVerse();
      expect(audioHandler.isInVersePause, isFalse);
      expect(manager.currentVerseNotifier.value, 2);
      expect(mockPlayer.currentPosition, const Duration(milliseconds: 12950));
    });

    test('superseded download clears isDownloadingChapter and play downloads new chapter', () async {
      final dl = FakeAudioDownloadService(preSeedJohn10And11: false);
      final ch10Started = Completer<void>();
      final ch10Completer = Completer<File>();
      dl.onDownloadChapter = (bookId, chapter, cancelToken, onProgress) {
        if (bookId == 43 && chapter == 10) {
          if (!ch10Started.isCompleted) ch10Started.complete();
          cancelToken?.addListener(() {
            if (!ch10Completer.isCompleted) {
              ch10Completer.completeError(
                const AudioDownloadException(
                  AudioDownloadErrorKind.cancelled,
                  'cancelled',
                ),
              );
            }
          });
          return ch10Completer.future;
        }
        return Future.value(File('/tmp/fake_${bookId}_$chapter.opus'));
      };
      final localPlayer = MockAudioPlayer();
      final localHandler = BsbAudioHandler(
        player: localPlayer,
        silencePlayer: MockAudioPlayer(),
        downloadService: dl,
        timingsLoader: (voiceId, bookId, chapter) async {
          if (bookId == 43 && chapter == 10) return john10Timings;
          if (bookId == 43 && chapter == 11) return john11Timings;
          return ChapterTimings.empty(bookId, chapter);
        },
      );
      final localManager = AudioPlaybackManager(
        audioHandler: localHandler,
        userSettings: userSettings,
        downloadService: dl,
      );
      addTearDown(() async {
        localManager.dispose();
        await localHandler.dispose();
        dl.dispose();
      });

      // Start uncached chapter 10 download
      final ch10Future = localManager.playOrToggleChapter(43, 10);
      await ch10Started.future;
      expect(localHandler.isDownloadingChapter, isTrue);

      // Pause then swipe to uncached chapter 11 (deferred-paused)
      await localManager.pause();
      await localManager.navigateTabToChapter(43, 11);
      await ch10Future;

      expect(localHandler.isDownloadingChapter, isFalse);
      expect(localManager.downloadProgressNotifier.value, isNull);

      // Calling play() downloads and starts chapter 11 (not wedged!)
      await localManager.play();
      expect(localHandler.currentChapter, 11);
      expect(localPlayer.isPlaying, isTrue);
    });

    test('pause and OS interruptions during active download load chapter paused', () async {
      final dl = FakeAudioDownloadService(preSeedJohn10And11: false);
      final interruptionController =
          StreamController<AudioInterruptionEvent>.broadcast();
      final noisyController = StreamController<void>.broadcast();
      Completer<void>? currentStarted;
      Completer<File>? currentCompleter;
      dl.onDownloadChapter = (bookId, chapter, cancelToken, onProgress) {
        currentCompleter = Completer<File>();
        if (currentStarted != null && !currentStarted.isCompleted) {
          currentStarted.complete();
        }
        return currentCompleter!.future;
      };
      final localPlayer = MockAudioPlayer();
      final localHandler = BsbAudioHandler(
        player: localPlayer,
        silencePlayer: MockAudioPlayer(),
        downloadService: dl,
        interruptionEvents: interruptionController.stream,
        becomingNoisyEvents: noisyController.stream,
        timingsLoader: (voiceId, bookId, chapter) async => john10Timings,
      );
      addTearDown(() async {
        await localHandler.dispose();
        await interruptionController.close();
        await noisyController.close();
        dl.dispose();
      });

      // Case 1: pause() during active download
      currentStarted = Completer<void>();
      final f1 = localHandler.playChapter(43, 10);
      await currentStarted.future;
      expect(localHandler.isDownloadingChapter, isTrue);
      await localHandler.pause();
      currentCompleter!.complete(File('/tmp/fake_43_10.opus'));
      await f1;
      expect(localPlayer.isPlaying, isFalse);

      // Case 2: OS interruption during active download
      currentStarted = Completer<void>();
      final f2 = localHandler.playChapter(43, 10);
      await currentStarted.future;
      interruptionController.add(
        AudioInterruptionEvent(true, AudioInterruptionType.pause),
      );
      await Future<void>.delayed(Duration.zero);
      expect(localHandler.pendingAutoPlay, isFalse);
      currentCompleter!.complete(File('/tmp/fake_43_10.opus'));
      await f2;
      expect(localPlayer.isPlaying, isFalse);

      // Case 3: becomingNoisy during active download
      currentStarted = Completer<void>();
      final f3 = localHandler.playChapter(43, 10);
      await currentStarted.future;
      noisyController.add(null);
      await Future<void>.delayed(Duration.zero);
      expect(localHandler.pendingAutoPlay, isFalse);
      currentCompleter!.complete(File('/tmp/fake_43_10.opus'));
      await f3;
      expect(localPlayer.isPlaying, isFalse);
    });

    test('CUJ 3 voice switch resumes playback and paused-uncached switch avoids download', () async {
      final maleDownloaded = <(int, int)>{};
      final femaleDownloaded = <(int, int)>{(43, 10)};
      final dl = FakeAudioDownloadService(preSeedJohn10And11: false);
      final localPlayer = MockAudioPlayer();
      final customDl = _VoiceScopedFakeDownloadService(
        byVoice: {
          AudioVoice.female: femaleDownloaded,
          AudioVoice.male: maleDownloaded,
        },
      );
      final localHandler = BsbAudioHandler(
        player: localPlayer,
        silencePlayer: MockAudioPlayer(),
        downloadService: customDl,
        timingsLoader: (voiceId, bookId, chapter) async {
          if (voiceId == AudioVoice.male.dbId) {
            return const ChapterTimings(
              bookId: 43,
              chapter: 10,
              verses: [
                VerseTiming(
                  verse: 1,
                  start: Duration(milliseconds: 2000),
                  end: Duration(milliseconds: 6000),
                ),
                VerseTiming(
                  verse: 2,
                  start: Duration(milliseconds: 6000),
                  end: Duration(milliseconds: 10000),
                ),
                VerseTiming(
                  verse: 3,
                  start: Duration(milliseconds: 14000),
                  end: Duration(milliseconds: 20000),
                ),
              ],
            );
          }
          return john10Timings;
        },
      );
      final localManager = AudioPlaybackManager(
        audioHandler: localHandler,
        userSettings: userSettings,
        downloadService: customDl,
      );
      addTearDown(() async {
        localManager.dispose();
        await localHandler.dispose();
        dl.dispose();
        customDl.dispose();
      });

      // Play Female John 10 -> pause (simulating preview) -> setVoice(male, autoPlayOverride: true)
      await localManager.playOrToggleChapter(43, 10);
      await localManager.skipToNextVerse(); // v1
      await localManager.pause();
      expect(localPlayer.isPlaying, isFalse);

      await localManager.setVoice(AudioVoice.male, autoPlayOverride: true);
      expect(localHandler.voice, AudioVoice.male);
      expect(localPlayer.isPlaying, isTrue);
      expect(localPlayer.currentPosition, const Duration(milliseconds: 2000));

      // Paused-uncached swipe then switch back to uncached voice -> no download!
      await localManager.pause();
      femaleDownloaded.clear();
      customDl.downloadCalls.clear();
      await localManager.navigateTabToChapter(43, 11);
      expect(customDl.downloadCalls, isEmpty);

      await localManager.setVoice(AudioVoice.female);
      expect(localHandler.voice, AudioVoice.female);
      expect(customDl.downloadCalls, isEmpty);
      expect(localHandler.mediaItem.value?.artist, contains('Female'));
    });

    test('voice-scoped cold resume maps verse across voices', () async {
      final dl = FakeAudioDownloadService();
      final localPlayer = MockAudioPlayer();
      final localHandler = BsbAudioHandler(
        player: localPlayer,
        silencePlayer: MockAudioPlayer(),
        downloadService: dl,
        timingsLoader: (voiceId, bookId, chapter) async {
          if (voiceId == AudioVoice.male.dbId) {
            return const ChapterTimings(
              bookId: 43,
              chapter: 10,
              verses: [
                VerseTiming(
                  verse: 1,
                  start: Duration(milliseconds: 3000),
                  end: Duration(milliseconds: 8000),
                ),
                VerseTiming(
                  verse: 2,
                  start: Duration(milliseconds: 8000),
                  end: Duration(milliseconds: 14000),
                ),
                VerseTiming(
                  verse: 3,
                  start: Duration(milliseconds: 14000),
                  end: Duration(milliseconds: 21000),
                ),
              ],
            );
          }
          return john10Timings;
        },
      );
      final localManager = AudioPlaybackManager(
        audioHandler: localHandler,
        userSettings: userSettings,
        downloadService: dl,
      );
      addTearDown(() async {
        localManager.dispose();
        await localHandler.dispose();
        dl.dispose();
      });

      await userSettings.saveLastAudioState(
        43,
        10,
        20000,
        voice: AudioVoice.female,
        verse: 3,
      );
      await localManager.setVoice(AudioVoice.male, reloadIfLoaded: false);
      await localManager.playOrToggleChapter(43, 10);

      expect(localPlayer.currentPosition, const Duration(milliseconds: 14000));
    });

    test('lock-screen play and skipToNext offline errors report once without duplicate', () async {
      final dl = FakeAudioDownloadService(preSeedJohn10And11: false);
      dl.onDownloadChapter = (bookId, chapter, cancelToken, onProgress) async {
        throw const AudioDownloadException(
          AudioDownloadErrorKind.offline,
          'offline',
        );
      };
      final localPlayer = MockAudioPlayer();
      final localHandler = BsbAudioHandler(
        player: localPlayer,
        silencePlayer: MockAudioPlayer(),
        downloadService: dl,
        timingsLoader: (voiceId, bookId, chapter) async {
          if (bookId == 43 && chapter == 10) return john10Timings;
          if (bookId == 43 && chapter == 11) return john11Timings;
          return ChapterTimings.empty(bookId, chapter);
        },
      );
      final localManager = AudioPlaybackManager(
        audioHandler: localHandler,
        userSettings: userSettings,
        downloadService: dl,
      );
      addTearDown(() async {
        localManager.dispose();
        await localHandler.dispose();
        dl.dispose();
      });

      var errorEvents = 0;
      localManager.playbackErrorNotifier.addListener(() {
        if (localManager.playbackErrorNotifier.value != null) errorEvents++;
      });

      // Deferred-paused uncached chapter -> manager.play() triggers handler.play()
      localManager.isPlayerVisible.value = true;
      await localManager.navigateTabToChapter(43, 10);
      await localManager.play();
      expect(errorEvents, 1);

      // Cross-chapter range skipToNext offline
      errorEvents = 0;
      dl.downloadedChapters.add((43, 10));
      localManager.playbackErrorNotifier.value = null;
      await localManager.playSelection(
        Reference(bookId: 43, chapter: 10, verse: 3, endChapter: 11, endVerse: 1),
      );
      await localHandler.skipToNext();
      expect(errorEvents, 1);
      expect(localHandler.hasLoadedSource, isFalse);
    });

    test('positionDataStream is shared ValueStream, prev/next notify on change, dispose clears callbacks', () async {
      final localPlayer = MockAudioPlayer();
      final localDl = FakeAudioDownloadService();
      final localHandler = BsbAudioHandler(
        player: localPlayer,
        silencePlayer: MockAudioPlayer(),
        downloadService: localDl,
        timingsLoader: (voiceId, bookId, chapter) async => john10Timings,
      );
      final localManager = AudioPlaybackManager(
        audioHandler: localHandler,
        userSettings: userSettings,
        downloadService: localDl,
      );
      addTearDown(() async {
        await localHandler.dispose();
        localDl.dispose();
      });

      final streamA = localManager.positionDataStream;
      final streamB = localManager.positionDataStream;
      expect(streamA, isA<ValueStream<PositionData>>());
      expect(identical(streamA, streamB), isTrue);

      var prevChanges = 0;
      var nextChanges = 0;
      localManager.hasPreviousVerseNotifier.addListener(() => prevChanges++);
      localManager.hasNextVerseNotifier.addListener(() => nextChanges++);

      await localManager.playOrToggleChapter(43, 10);
      localPlayer.emitPosition(const Duration(milliseconds: 5000));
      localPlayer.emitPosition(const Duration(milliseconds: 6000));
      localPlayer.emitPosition(const Duration(milliseconds: 7000));
      await Future<void>.delayed(Duration.zero);

      expect(prevChanges, 1);
      expect(nextChanges, 1);

      localManager.dispose();
      expect(localHandler.onAutoAdvanceError, isNull);
      expect(localHandler.onModeChanged, isNull);
      expect(localHandler.onSpeedChanged, isNull);
      expect(localHandler.onPaused, isNull);
      expect(localHandler.onStopped, isNull);
    });
  });
}

class _VoiceScopedFakeDownloadService extends AudioDownloadService {
  final Map<AudioVoice, Set<(int, int)>> byVoice;
  final List<(AudioVoice, int, int)> downloadCalls = [];

  _VoiceScopedFakeDownloadService({required this.byVoice})
    : super(isApplePlatform: false);

  @override
  Future<bool> isDownloaded(AudioVoice voice, int bookId, int chapter) async =>
      byVoice[voice]?.contains((bookId, chapter)) ?? false;

  @override
  Future<File?> getLocalFile(AudioVoice voice, int bookId, int chapter) async {
    if (!(byVoice[voice]?.contains((bookId, chapter)) ?? false)) return null;
    return File('/tmp/fake_${voice.id}_${bookId}_$chapter.opus');
  }

  @override
  Future<File> downloadChapter(
    AudioVoice voice,
    int bookId,
    int chapter, {
    AudioCancelToken? cancelToken,
    void Function(double? progress)? onProgress,
    bool isBackgroundPreDownload = false,
  }) async {
    downloadCalls.add((voice, bookId, chapter));
    byVoice.putIfAbsent(voice, () => <(int, int)>{}).add((bookId, chapter));
    return File('/tmp/fake_${voice.id}_${bookId}_$chapter.opus');
  }
}
