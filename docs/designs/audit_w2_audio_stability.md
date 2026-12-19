# Workstream W2 — Audio v2.10.0 Stability, Voice Switching & Test Coverage

| Field | Value |
|---|---|
| **Workstream ID** | `W2` |
| **Release Wave** | Wave 1 (`v2.10.0` Release Blocker) |
| **Audit IDs Covered** | `AUD-05`, `AUD-06`, `AUD-07`, `AUD-08`, `AUD-43`, `AUD-44`, `AUD-55` (audio suites), `AUD-56` (all sub-items, incl. Android `ic_stat_audio` & `AUD-51` voice tile) |
| **Depends On** | None (fully parallel with W1) |
| **Status** | Ready for Implementation |
| **Target Packages** | `flutter_app` |
| **Master Plan** | [audit_master_plan.md](audit_master_plan.md) |

---

## 1. Overview & Goals

Workstream W2 hardens every defect discovered in the `v2.10.0` dual-voice Kokoro Opus audio subsystem before release:

1. **Preview Player Disposal Crash (`AUD-05`):** Eliminate `FlutterError: A ValueNotifier<AudioVoice?> was used after being disposed` when closing `showFirstPlayVoiceDialog` or `showVoicePickerSheet` with the default owned `AudioVoicePreviewPlayer` by transferring disposal ownership into the dialog/sheet `State.dispose()` (stopping playback immediately on pop and scheduling disposal after descendant `ValueListenableBuilder`s unmount).
2. **Superseded Download Wedge & Pause/Interruption Handling (`AUD-06`):** Eliminate permanent `_isDownloadingChapter == true` lockouts when a chapter download is superseded by a paused-uncached swipe; honor `pause()` during downloads by checking `_pendingAutoPlay` instead of stale local `autoPlay`; include `_isDownloadingChapter` in OS audio interruption & becoming-noisy handlers.
3. **Aborted Coalescing & Connect/Header Abort (`AUD-07`):** Prevent `AudioDownloadService.downloadChapter` from coalescing onto already-aborted `_InFlightDownload` entries or letting pre-cancelled tokens abort unrelated background pre-downloads; guard `_inFlight.remove` with `identical`; wire `entry.onAbort` before HTTP connect/headers and race `getUrl`/`request.close()` against an abort completer so cancel/`delete*` completes in milliseconds instead of stalling up to 45 s.
4. **CUJ 3 Voice Switching & Voice-Scoped Resume (`AUD-08`):** Capture `wasPlayingBeforeSheet` in `showVoicePickerSheet` before preview pauses main audio and pass `autoPlayOverride` to `AudioPlaybackManager.setVoice`; reload/recompute timings in `setVoice` whenever `currentBookId != null && currentChapter != null` (including during active download or paused-uncached swipe); persist `lastAudioVoice` and `lastAudioVerse` alongside `lastAudioPositionMs` in `UserSettings` so cross-voice cold resume maps to the exact verse in the new voice's timings.
5. **Async `IOSink.done` (`ENOSPC`) & Lock-Screen Offline Errors (`AUD-43`):** Attach `sink.done.catchError(...)` immediately after `openWrite()` in `AudioDownloadService._performDownload`; catch non-cancelled `AudioDownloadException` in `BsbAudioHandler.play()` and `skipToNextVerse()` (invoking `onAutoAdvanceError` + `stop()` without duplicating snackbars from `AudioPlaybackManager`).
6. **Shared `positionDataStream` & Distinct Prev/Next Notifiers (`AUD-44`):** Cache one shared `positionDataStream` (`BehaviorSubject` + single `Rx.combineLatest3` subscription disposed in `AudioPlaybackManager.dispose()`) and expose distinct `hasPreviousVerseNotifier` / `hasNextVerseNotifier` so `AudioPlayerBottomBar` and `AudioPlayerModalSheet` stop recreating 6 Rx subscriptions on rebuild or rebuilding transport controls 5×/sec.
7. **Audio Polish & Platform Hygiene (`AUD-56`):**
   - Reject `validFrames <= 0` and non-zero `OpusHead.outputGain` in `ogg_opus_to_caf.dart`.
   - Remove dead `UserSettings.hasSeenAudioDownloadNotice` and drop `UserSettings` from `AudioDownloadService`.
   - Clear all 5 `audioHandler` callbacks in `AudioPlaybackManager.dispose()`.
   - Clean up stale MP3 comments and fake `.mp3` test paths.
   - Update `AudioDownloadDialog` titles on `interrupted`/`insufficientStorage` and distinguish offline vs server errors for single-chapter and book failures.
   - Show a loading indicator in `AudioManagerPage` before `snapshot.isInitialized`.
   - Wrap `SettingsPage`'s Audio Voice tile in `ValueListenableBuilder<AudioVoice?>`.
   - Add monochrome transparent Android notification icon `ic_stat_audio.xml` and point `service_locator.dart` to `'drawable/ic_stat_audio'`.
   - Cache active-verse vertical bounds `(minTop, maxBottom)` in `ChapterText` so manual scrolling while audio auto-scroll is paused avoids walking the `RenderPassage` tree on every frame.
8. **Comprehensive Audio Regression Suites (`AUD-55`):** Add unit and widget tests covering every bug class above.

---

## 2. Non-Goals / Out of Scope

Do **NOT** implement any of the following in this PR:

- **No `AUD-45` broad Audio accessibility overhaul:** Leave VoiceOver/TalkBack semantics for `AudioPlayerModalSheet` Play/Pause circle and voice radio traits to **W6** (except keeping/adding clean tooltips where already present).
- **No `AUD-51` Settings Text Size / landscape / font-scaling changes:** Only wrap the Audio Voice tile in `SettingsPage` with `ValueListenableBuilder<AudioVoice?>`; leave all other `SettingsPage` changes to **W6**.
- **No `AUD-53` `ChapterText` decomposition or archived Hays/Souer timing deletion:** Only add the localized `_getVerseVerticalBounds` cache in `ChapterText`; do not refactor `ChapterText` or touch `database_builder/`.
- **No `database.db` or `UserSettings` schema-breaking changes:** Keep `saveLastAudioState(bookId, chapter, positionMs, {AudioVoice? voice, int? verse})` backward-compatible with existing positional arguments and legacy `SharedPreferences` keys lacking `lastAudioVoice`/`lastAudioVerse`.

---

## 3. Architectural Invariants

1. **Flutter Unmount Ordering for Owned `AudioVoicePreviewPlayer`:** During route exit animation, `showDialog`/`showModalBottomSheet` resolves *before* the route's widget subtree unmounts. Furthermore, during `Element.unmount()`, a parent `State.dispose()` executes *before* its child `ValueListenableBuilderState.dispose()` calls `removeListener()`. Therefore:
   - Stop preview audio immediately when the route Future completes (`await player.stop()`).
   - Dispose an owned `AudioVoicePreviewPlayer` via `scheduleMicrotask(() => unawaited(widget.previewPlayer.dispose()))` inside `_FirstPlayVoiceDialogState.dispose()` / `_VoicePickerSheetState.dispose()` so every descendant `ValueListenableBuilder` removes its listener first.
2. **Generation Monotonicity & Clean Download UI Reset:** Every method in `BsbAudioHandler` that increments `_loadGeneration` (`playChapter`, `navigateToChapter`, `reloadCurrentChapterForVoice`, `_prepareChapterInPlayer`, `playFromVerse`, `stop`) **must** immediately call `_clearDownloadUiState()` so `_isDownloadingChapter`, `_isHoldingSessionForDownload`, `_activeDownloadToken`, and `_downloadProgressSubject` can never remain wedged when a download is superseded.
3. **No Surprise Downloads on Paused Voice Switch:** Switching voices while in deferred-paused state (`!hasLoadedSource && !effectiveAutoPlay`) must update `_currentTimings`, `_deferredStartPosition`, `_currentVerseSubject`, and `MediaItem.artist` without initiating a network download if the new voice's chapter is not yet cached (loading paused into `_player` only if already cached).
4. **Single Error Notification Path (`AUD-43`):** `BsbAudioHandler.play()` and `skipToNextVerse()` catch non-cancelled `AudioDownloadException`, invoke `onAutoAdvanceError?.call(e)` and `await stop()`, and return normally—preventing duplicate snackbars when invoked via `AudioPlaybackManager` while still handling OS lock-screen / media-button triggers cleanly.
5. **Single Upstream Rx Subscription (`AUD-44`):** `AudioPlaybackManager.positionDataStream` exposes a broadcast `ValueStream<PositionData>` backed by one `BehaviorSubject` + one `Rx.combineLatest3` subscription (lazily attached or created once and closed in `dispose()`).

---

## 4. Ordered File-by-File Implementation Plan

### Step 1: Ogg Opus Strict Validation (`AUD-56`)

**File:** `flutter_app/lib/infrastructure/audio/ogg_opus_to_caf.dart`

1. In `_parseOggOpus` inside `finishPacket` when `packetIndex == 0` (lines 174–196), read and validate `OpusHead.outputGain` (signed 16-bit LE Q7.8 dB at offset 16):
   ```dart
   final headData = ByteData.sublistView(header);
   preSkip = headData.getUint16(10, Endian.little);
   final outputGain = headData.getInt16(16, Endian.little);
   if (outputGain != 0) {
     throw OggOpusFormatException(
       'Unsupported non-zero OpusHead output_gain: $outputGain',
     );
   }
   final channelMappingFamily = header[18];
   ```
2. At the end of `_parseOggOpus` (lines 380–388), reject streams whose clamped `validFrames <= 0`:
   ```dart
   final maxValid = totalDecodedFrames - preSkip;
   final rawValid = lastAudioGranule - preSkip;
   final validFrames = rawValid < 0
       ? 0
       : (rawValid > maxValid ? maxValid : rawValid);
   if (validFrames <= 0) {
     throw const OggOpusFormatException(
       'Ogg Opus stream contains zero valid frames after pre_skip',
     );
   }
   final remainderFrames = maxValid - validFrames;
   ```

---

### Step 2: `UserSettings` Voice-Scoped Resume & Dead Key Removal (`AUD-08`, `AUD-56`)

**File:** `flutter_app/lib/ui/settings/user_settings.dart`

1. **Remove dead `hasSeenAudioDownloadNotice` (`AUD-56`):**
   - Delete `_hasSeenAudioDownloadNoticeKey` (line 329), `hasSeenAudioDownloadNotice` getter (lines 366–367), and `setHasSeenAudioDownloadNotice` method (lines 369–375).
2. **Add `lastAudioVoice` and `lastAudioVerse` (`AUD-08`):**
   - Add keys alongside `_lastAudioPositionMsKey`:
     ```dart
     static const _lastAudioVoiceKey = 'lastAudioVoice';
     static const _lastAudioVerseKey = 'lastAudioVerse';
     ```
   - Add getters:
     ```dart
     AudioVoice? get lastAudioVoice =>
         AudioVoice.tryFromId(_prefs.getString(_lastAudioVoiceKey));
     int? get lastAudioVerse => _prefs.getInt(_lastAudioVerseKey);
     ```
   - Update `migrateAudioNarratorIfNeeded()` (lines 379–385) to also remove `_lastAudioVoiceKey` and `_lastAudioVerseKey`:
     ```dart
     Future<void> migrateAudioNarratorIfNeeded() async {
       if (audioNarratorVersion == 'kokoro') return;
       await _prefs.remove(_lastAudioBookIdKey);
       await _prefs.remove(_lastAudioChapterKey);
       await _prefs.remove(_lastAudioPositionMsKey);
       await _prefs.remove(_lastAudioVoiceKey);
       await _prefs.remove(_lastAudioVerseKey);
       await _prefs.setString(_audioNarratorVersionKey, 'kokoro');
     }
     ```
   - Update `saveLastAudioState` (lines 387–395) keeping existing positional signature intact:
     ```dart
     Future<void> saveLastAudioState(
       int bookId,
       int chapter,
       int positionMs, {
       AudioVoice? voice,
       int? verse,
     }) async {
       await _prefs.setInt(_lastAudioBookIdKey, bookId);
       await _prefs.setInt(_lastAudioChapterKey, chapter);
       await _prefs.setInt(_lastAudioPositionMsKey, positionMs);
       if (voice != null) {
         await _prefs.setString(_lastAudioVoiceKey, voice.id);
       }
       if (verse != null) {
         await _prefs.setInt(_lastAudioVerseKey, verse);
       } else {
         await _prefs.remove(_lastAudioVerseKey);
       }
     }
     ```

---

### Step 3: `AudioDownloadService` Coalescing, HTTP Connect/Header Abort, `IOSink.done` & Cleanup (`AUD-07`, `AUD-43`, `AUD-56`)

**File:** `flutter_app/lib/infrastructure/audio/audio_download_service.dart`

1. **Drop dead `UserSettings` dependency (`AUD-56`):**
   - Remove `import 'package:bsb/ui/settings/user_settings.dart';` (line 9).
   - Remove `final UserSettings? _userSettings;` (line 42) and constructor parameter `this._userSettings` (line 49).
   - Remove the `hasSeenAudioDownloadNotice` blocks in `downloadChapter` (lines 280–284) and `downloadBook` (lines 410–412).
2. **Fix coalescing onto aborted entries & pre-cancelled token bug (`AUD-07`):**
   - Replace lines 291–307 of `downloadChapter` with:
     ```dart
     final key = (voice, bookId, chapter);
     late final _InFlightDownload entry;
     while (true) {
       if (cancelToken?.isCancelled ?? false) {
         throw const AudioDownloadException(
           AudioDownloadErrorKind.cancelled,
           'Download cancelled',
         );
       }

       final existing = _inFlight[key];
       if (existing != null && existing.isAborted) {
         await existing.doneFuture.catchError((_) => File(''));
         final completedFile = await getLocalFile(voice, bookId, chapter);
         if (completedFile != null) return completedFile;
         continue;
       }

       if (existing != null) {
         entry = existing;
         break;
       }

       final fresh = _InFlightDownload(
         voice: voice,
         bookId: bookId,
         chapter: chapter,
       );
       _inFlight[key] = fresh;
       fresh.start(() => _performDownload(voice, bookId, chapter, fresh));
       entry = fresh;
       break;
     }
     ```
   - Notice: a pre-cancelled `cancelToken` throws immediately without calling `maybeAbortIfNoInteractiveCallers()` on an unrelated background pre-download, and if an existing entry is aborted, we await its cleanup, re-check `getLocalFile`, and spawn a fresh `_InFlightDownload`.
3. **Wire `entry.onAbort` before HTTP connect/headers + attach `sink.done.catchError` (`AUD-07`, `AUD-43`):**
   - In `_performDownload` (lines 600–842):
     - Declare `final abortCompleter = Completer<Never>();` (call `abortCompleter.future.ignore();` so unawaited errors never leak) and `Completer<void>? streamCompleter;` and `Future<void>? sinkDone;` and `Object? sinkWriteError;` at the top of `_performDownload`.
     - Define `void triggerAbort()` and assign `entry.onAbort = triggerAbort;` **before** `client.getUrl(uri)`:
       ```dart
       void triggerAbort() {
         stallTimer?.cancel();
         subscription?.cancel();
         request?.abort();
         if (!abortCompleter.isCompleted) {
           abortCompleter.completeError(
             const AudioDownloadException(
               AudioDownloadErrorKind.cancelled,
               'Download cancelled',
             ),
           );
         }
         if (streamCompleter != null && !streamCompleter.isCompleted) {
           streamCompleter.completeError(
             const AudioDownloadException(
               AudioDownloadErrorKind.cancelled,
               'Download cancelled',
             ),
           );
         }
       }

       entry.onAbort = triggerAbort;
       if (entry.isAborted) {
         triggerAbort();
       }
       ```
     - Race both `client.getUrl(uri)` and `request.close().timeout(_readTimeout)` against `abortCompleter.future`:
       ```dart
       final reqFuture = client.getUrl(uri);
       reqFuture.then((r) {
         if (entry.isAborted) {
           try {
             r.abort();
           } catch (_) {}
         }
       }, onError: (_) {});
       request = await Future.any<HttpClientRequest>([
         reqFuture,
         abortCompleter.future,
       ]);
       request.followRedirects = false;

       if (entry.isAborted) {
         request.abort();
         throw const AudioDownloadException(
           AudioDownloadErrorKind.cancelled,
           'Download cancelled',
         );
       }

       final respFuture = request.close().timeout(_readTimeout);
       respFuture.ignore();
       final response = await Future.any<HttpClientResponse>([
         respFuture,
         abortCompleter.future,
       ]);
       ```
     - Immediately after `sink = opusPartFile.openWrite();` (line 687), attach `sink.done.catchError` (`AUD-43`):
       ```dart
       streamCompleter = Completer<void>();
       sink = opusPartFile.openWrite();
       sinkDone = sink.done.catchError((Object error, StackTrace st) {
         sinkWriteError = error;
         stallTimer?.cancel();
         subscription?.cancel();
         request?.abort();
         if (!streamCompleter!.isCompleted) {
           streamCompleter.completeError(error, st);
         }
       });
       ```
     - Remove the duplicate late `entry.onAbort = ...` assignment at lines 705–718 (since `triggerAbort` already handles `streamCompleter`!).
     - After `await streamCompleter.future;`:
       ```dart
       if (sinkWriteError != null) {
         throw sinkWriteError!;
       }
       await sink.flush();
       await sink.close();
       await sinkDone;
       sink = null;
       if (sinkWriteError != null) {
         throw sinkWriteError!;
       }
       ```
     - In `catch (e)`: when closing `sink`, also `if (sinkDone != null) { try { await sinkDone; } catch (_) {} }`.
     - In `finally` (line 840): guard `_inFlight.remove` with `identical`:
       ```dart
       final key = (voice, bookId, chapter);
       if (identical(_inFlight[key], entry)) {
         _inFlight.remove(key);
       }
       ```

---

### Step 4: `BsbAudioHandler` Wedge Fix, Interruptions, Voice Reload & Lock-Screen Offline Errors (`AUD-06`, `AUD-08`, `AUD-43`, `AUD-56`)

**File:** `flutter_app/lib/infrastructure/audio/bsb_audio_handler.dart`

1. **Expose read-only state getters for `AudioPlaybackManager` (`AUD-08`):**
   ```dart
   bool get isDownloadingChapter => _isDownloadingChapter;
   bool get pendingAutoPlay => _pendingAutoPlay;
   ```
2. **Add `_clearDownloadUiState()` helper (`AUD-06`):**
   ```dart
   void _clearDownloadUiState() {
     _activeDownloadToken?.cancel();
     _activeDownloadToken = null;
     _isDownloadingChapter = false;
     _isHoldingSessionForDownload = false;
     if (!_downloadProgressSubject.isClosed &&
         _downloadProgressSubject.value != null) {
       _downloadProgressSubject.add(null);
     }
     unawaited(_syncSilenceAudio());
   }
   ```
   Call `_clearDownloadUiState()` right after incrementing `_loadGeneration` in:
   - `playChapter` (line 1288)
   - `navigateToChapter` (line 1308)
   - `reloadCurrentChapterForVoice` (line 1380)
   - `_prepareChapterInPlayer` (line 1412)
   - `playFromVerse` (line 1594)
   - `stop()` (line 1835 — replaces the 7 duplicated lines)
3. **Honor `pause()` during download (`AUD-06`):**
   - At `_prepareChapterInPlayer` lines 1518–1536:
     ```dart
     final shouldAutoPlay = _pendingAutoPlay;
     _hasLoadedSource = true;
     _pendingAutoPlay = false;
     if (duration != null) {
       final latest = mediaItem.value ?? item;
       mediaItem.add(latest.copyWith(duration: duration));
     }
     if (shouldAutoPlay) {
       _playFireAndForget(_player);
       _syncVerseBoundaryTimer(playing: true);
     } else {
       if (_player.playing) {
         await _player.pause();
       }
       _syncVerseBoundaryTimer(playing: false);
       _broadcastState();
     }
     ```
4. **Include `_isDownloadingChapter` in OS interruption & becoming-noisy handlers (`AUD-06`):**
   - Lines 487–501:
     ```dart
     void _handleAudioInterruption(AudioInterruptionEvent event) {
       if (event.begin &&
           event.type != AudioInterruptionType.duck &&
           (_isInVersePause ||
               _isHoldingSessionForDownload ||
               _isDownloadingChapter)) {
         _isHoldingSessionForDownload = false;
         unawaited(pause());
       }
     }

     void _handleBecomingNoisy() {
       if (_isInVersePause ||
           _isHoldingSessionForDownload ||
           _isDownloadingChapter) {
         _isHoldingSessionForDownload = false;
         unawaited(pause());
       }
     }
     ```
5. **Extract `_cueDeferredPausedChapter` and handle paused-uncached voice switching cleanly (`AUD-08`):**
   - Extract the deferred-paused setup from `navigateToChapter` (lines 1321–1356) into:
     ```dart
     Future<void> _cueDeferredPausedChapter({
       required int entryGeneration,
       required int bookId,
       required int chapter,
       required ChapterTimings timings,
       required Duration initialPosition,
       int? targetVerse,
     }) async {
       await _player.stop();
       if (entryGeneration != _loadGeneration || _isDisposed) return;
       _hasLoadedSource = false;
       _pendingAutoPlay = false;
       _currentBookId = bookId;
       _currentChapter = chapter;
       _currentTimings = timings;
       _lockedVerse = null;
       _deferredStartPosition = initialPosition;
       final initialVerse = targetVerse ?? timings.verseAt(initialPosition);
       _expectedActiveVerse =
           initialVerse != null ? timings.timingFor(initialVerse) : null;
       _currentVerseSubject.add(initialVerse);
       if (_playContext == AudioPlayContext.verse) {
         _lockedVerse = targetVerse ?? _resolveLoopVerse(initialPosition);
         _notifyModeChanged();
       }
       final artUri = await _resolveArtworkUri();
       if (entryGeneration != _loadGeneration || _isDisposed) return;
       final url = _urlResolver.getChapterUrl(_voice, bookId, chapter);
       final chapterTitle = _urlResolver.getChapterTitle(bookId, chapter);
       mediaItem.add(
         MediaItem(
           id: url,
           album: 'Berean Standard Bible',
           title: _formatMediaTitle(chapterTitle, verse: initialVerse),
           artist: _artistLabel,
           artUri: artUri,
           extras: {
             'bookId': bookId,
             'chapter': chapter,
             'chapterTitle': chapterTitle,
           },
         ),
       );
       _syncVerseBoundaryTimer(playing: false);
       _broadcastState();
     }
     ```
   - Call `_cueDeferredPausedChapter` from `navigateToChapter` when `!wasPlaying && !await _downloadService.isDownloaded(_voice, bookId, chapter)`.
   - In `reloadCurrentChapterForVoice(AudioVoice voice, {int? targetVerse, required bool autoPlay})` (lines 1369–1399):
     ```dart
     Future<void> reloadCurrentChapterForVoice(
       AudioVoice voice, {
       int? targetVerse,
       required bool autoPlay,
     }) async {
       _voice = voice;
       final bookId = _currentBookId;
       final chapter = _currentChapter;
       if (bookId == null || chapter == null) return;

       final entryGeneration = ++_loadGeneration;
       _clearDownloadUiState();
       _pendingAutoPlay = autoPlay;
       await _cancelVersePause(resumePlayer: false);
       if (entryGeneration != _loadGeneration || _isDisposed) return;

       final timings = await _loadTimings(bookId, chapter);
       if (entryGeneration != _loadGeneration || _isDisposed) return;

       final seekPos = (targetVerse != null && targetVerse > 1)
           ? (timings.timingFor(targetVerse)?.start ?? Duration.zero)
           : Duration.zero;

       if (!autoPlay &&
           !(await _downloadService.isDownloaded(_voice, bookId, chapter))) {
         if (entryGeneration != _loadGeneration || _isDisposed) return;
         await _cueDeferredPausedChapter(
           entryGeneration: entryGeneration,
           bookId: bookId,
           chapter: chapter,
           timings: timings,
           initialPosition: seekPos,
           targetVerse: targetVerse,
         );
         return;
       }

       await _prepareChapterInPlayer(
         bookId,
         chapter,
         targetVerse: targetVerse,
         seekPositionHint: seekPos,
         preloadedTimings: timings,
         autoPlay: autoPlay,
       );
     }
     ```
     > Note on `targetVerse == 1`: using `(targetVerse != null && targetVerse > 1) ? ... : Duration.zero` matches `navigateToChapter` and `playFromVerse` so verse 1 preserves the spoken chapter announcement unless in Verse/Range mode (where `_prepareChapterInPlayer` resolves `timingFor(targetVerse)` when `startPos == Duration.zero`). Wait—if switching voice mid-verse-1 while actively playing (e.g. `targetVerse == 1` in Chapter mode), seeking to `timings.timingFor(1)?.start ?? Duration.zero` avoids replaying the chapter title announcement mid-verse! So keep `final seekPos = targetVerse != null ? (timings.timingFor(targetVerse)?.start ?? Duration.zero) : Duration.zero;` in `reloadCurrentChapterForVoice`! That preserves exact verse 1 behavior while mapping `targetVerse == null` (chapter announcement) to `Duration.zero`.
6. **Catch non-cancelled `AudioDownloadException` in `play()` and `skipToNextVerse()` (`AUD-43`):**
   - In `play()` (lines 1781–1798):
     ```dart
     if (!_hasLoadedSource && _currentBookId != null && _currentChapter != null) {
       try {
         await playChapter(
           _currentBookId!,
           _currentChapter!,
           initialPosition: _deferredStartPosition,
         );
       } on AudioDownloadException catch (e) {
         if (!_isCancelledError(e)) {
           onAutoAdvanceError?.call(e);
           await stop();
         }
       }
       return;
     }
     ```
   - In `skipToNextVerse()` (lines 1666–1706), wrap the cross-chapter range calls (`playPassageStart`, `_jumpToTargetPaused`, `_prepareChapterInPlayer`) in:
     ```dart
     try {
       // existing cross-chapter range transitions
     } on AudioDownloadException catch (e) {
       if (!_isCancelledError(e)) {
         onAutoAdvanceError?.call(e);
         await stop();
       }
     }
     ```
7. **Clean up stale MP3 comments (`AUD-56`):**
   - Line 615: change `'// Ignore backward position jitter (<5 s) from MP3 frame alignment or'` / `'// VBR TOC seek imprecision...'` to `'// Ignore backward position jitter (<5 s) from Opus/CAF frame alignment or'` / `'// seek-table imprecision right after seeking/resuming at a verse boundary.'`
   - Line 1641: change `'due to MP3 frame or VBR TOC alignment.'` to `'due to Opus/CAF frame or seek-table alignment.'`

---

### Step 5: `AudioPlaybackManager` Shared Stream, Distinct Prev/Next Notifiers, Voice Switching & Cleanup (`AUD-08`, `AUD-44`, `AUD-56`)

**File:** `flutter_app/lib/infrastructure/audio/audio_playback_manager.dart`

1. **Add cached `positionDataStream` & distinct `hasPreviousVerseNotifier`/`hasNextVerseNotifier` (`AUD-44`):**
   - Add fields:
     ```dart
     final BehaviorSubject<PositionData> _positionDataSubject =
         BehaviorSubject<PositionData>.seeded(
           const PositionData(Duration.zero, Duration.zero, Duration.zero),
         );
     StreamSubscription<PositionData>? _positionDataSub;
     StreamSubscription<PlaybackState>? _playbackStateSub;

     final ValueNotifier<bool> hasPreviousVerseNotifier = ValueNotifier<bool>(
       false,
     );
     final ValueNotifier<bool> hasNextVerseNotifier = ValueNotifier<bool>(false);
     ```
   - Replace getter `positionDataStream` (lines 288–295) with:
     ```dart
     ValueStream<PositionData> get positionDataStream =>
         _positionDataSubject.stream;
     ```
   - In the constructor, wire the single upstream subscription and verse-navigation sync helper:
     ```dart
     _positionDataSub =
         Rx.combineLatest3<Duration, Duration, Duration?, PositionData>(
           audioHandler.player.positionStream,
           audioHandler.player.bufferedPositionStream,
           audioHandler.player.durationStream,
           (position, buffered, duration) =>
               PositionData(position, buffered, duration ?? Duration.zero),
         ).listen((data) {
           if (!_positionDataSubject.isClosed) {
             _positionDataSubject.add(data);
           }
           _syncVerseNavigationFlags(data.position);
         });

     _playbackStateSub = audioHandler.playbackState.listen((_) {
       _syncVerseNavigationFlags();
     });
     ```
   - Add `_syncVerseNavigationFlags([Duration? position])`:
     ```dart
     void _syncVerseNavigationFlags([Duration? position]) {
       final pos = position ?? audioHandler.player.position;
       final hasPrev = audioHandler.hasPreviousVerse(pos);
       final hasNext = audioHandler.hasNextVerse(pos);
       if (hasPreviousVerseNotifier.value != hasPrev) {
         hasPreviousVerseNotifier.value = hasPrev;
       }
       if (hasNextVerseNotifier.value != hasNext) {
         hasNextVerseNotifier.value = hasNext;
       }
     }
     ```
   - Also call `_syncVerseNavigationFlags()` inside `onModeChanged`, `onStopped`, `_mediaItemSub`, and `_verseSub` so loading, stopping, or switching Context/Range updates prev/next immediately even while paused.
2. **Update `setVoice` for CUJ 3 + mid-download / paused-swipe reload (`AUD-08`):**
   ```dart
   Future<void> setVoice(
     AudioVoice voice, {
     bool reloadIfLoaded = true,
     bool? autoPlayOverride,
   }) async {
     if (voiceNotifier.value == voice) return;

     final hasActiveChapter =
         audioHandler.currentBookId != null &&
         audioHandler.currentChapter != null;
     final shouldReload = reloadIfLoaded && hasActiveChapter;
     final targetVerse = currentVerseNotifier.value;
     final wasPlaying =
         audioHandler.player.playing ||
         audioHandler.isInVersePause ||
         (audioHandler.isDownloadingChapter && audioHandler.pendingAutoPlay);
     final effectiveAutoPlay = autoPlayOverride ?? wasPlaying;

     voiceNotifier.value = voice;
     audioHandler.setVoice(voice);
     await _effectiveSettings?.setAudioVoice(voice);

     if (!shouldReload) return;
     playbackErrorNotifier.value = null;
     try {
       await audioHandler.reloadCurrentChapterForVoice(
         voice,
         targetVerse: targetVerse,
         autoPlay: effectiveAutoPlay,
       );
     } catch (e) {
       _handlePlaybackError(e);
     }
   }
   ```
3. **Persist `voice` and `verse` in `_saveCurrentState` & honor cross-voice resume in `playOrToggleChapter` (`AUD-08`):**
   - Update `_saveCurrentState` (lines 200–209):
     ```dart
     void _saveCurrentState([Duration? pos]) {
       if (!audioHandler.hasLoadedSource) return;
       final settings = _effectiveSettings;
       final bookId = audioHandler.currentBookId;
       final chap = audioHandler.currentChapter;
       if (settings != null && bookId != null && chap != null) {
         final currentPos = pos ?? audioHandler.player.position;
         settings.saveLastAudioState(
           bookId,
           chap,
           currentPos.inMilliseconds,
           voice: audioHandler.voice,
           verse: currentVerseNotifier.value,
         );
       }
     }
     ```
   - Update resume block in `playOrToggleChapter` (lines 368–386):
     ```dart
     final settings = _effectiveSettings;
     final activeVoice = voiceNotifier.value ?? audioHandler.voice;
     Duration? resumePos;
     if (settings != null &&
         settings.lastAudioBookId == bookId &&
         settings.lastAudioChapter == chapter) {
       final savedVoice = settings.lastAudioVoice;
       if (savedVoice == null || savedVoice == activeVoice) {
         final ms = settings.lastAudioPositionMs ?? 0;
         if (ms > 3000) {
           resumePos = Duration(milliseconds: ms);
         }
       } else {
         final savedVerse = settings.lastAudioVerse;
         if (savedVerse != null && savedVerse > 1) {
           await audioHandler.playFromVerse(
             bookId,
             chapter,
             savedVerse,
             skipAnnouncement: true,
           );
           return;
         }
       }
     }

     await audioHandler.playChapter(
       bookId,
       chapter,
       initialPosition: resumePos,
     );
     ```
4. **Clear all 5 `audioHandler` callbacks & dispose new streams/notifiers in `dispose()` (`AUD-44`, `AUD-56`):**
   ```dart
   void dispose() {
     _downloadService?.onBeforeDelete = null;
     audioHandler.onAutoAdvanceError = null;
     audioHandler.onModeChanged = null;
     audioHandler.onSpeedChanged = null;
     audioHandler.onPaused = null;
     audioHandler.onStopped = null;
     _mediaItemSub?.cancel();
     _positionSaveSub?.cancel();
     _verseSub?.cancel();
     _versePauseSub?.cancel();
     _downloadProgressSub?.cancel();
     _positionDataSub?.cancel();
     _playbackStateSub?.cancel();
     _positionDataSubject.close();
     hasPreviousVerseNotifier.dispose();
     hasNextVerseNotifier.dispose();
     // ...existing ValueNotifier disposals...
   }
   ```

---

### Step 6: `AudioVoicePicker` Safe Owned-Player Disposal & CUJ 3 Capture (`AUD-05`, `AUD-08`)

**File:** `flutter_app/lib/ui/audio/audio_voice_picker.dart`

1. Update `showFirstPlayVoiceDialog`:
   - Pass `ownsPlayer: ownsPlayer` to `_FirstPlayVoiceDialog`.
   - Track `var ownershipTransferred = false;` set to `true` inside `builder: (_)`.
   - In `finally`: call `await player.stop();` and ONLY call `await player.dispose();` if `ownsPlayer && !ownershipTransferred` (defensive fallback if `showDialog` threw before building).
2. Update `showVoicePickerSheet`:
   - Capture `wasPlayingBeforeSheet` **before** opening the sheet:
     ```dart
     final wasPlayingBeforeSheet =
         manager != null &&
         (manager.audioHandler.player.playing ||
             manager.audioHandler.isInVersePause ||
             (manager.audioHandler.isDownloadingChapter &&
                 manager.audioHandler.pendingAutoPlay));
     ```
   - Update callback signature to support passing `autoPlay` (or keep optional named parameter / clean 2-arg callback):
     ```dart
     Future<void> showVoicePickerSheet(
       BuildContext context, {
       required AudioVoice? currentVoice,
       required FutureOr<void> Function(AudioVoice voice, bool shouldAutoPlay)
       onSelected,
       AudioPlaybackManager? manager,
       AudioVoicePreviewPlayer? previewPlayer,
     }) async {
       final ownsPlayer = previewPlayer == null;
       final player = previewPlayer ?? _createPreviewPlayer(manager);
       final wasPlayingBeforeSheet =
           manager != null &&
           (manager.audioHandler.player.playing ||
               manager.audioHandler.isInVersePause ||
               (manager.audioHandler.isDownloadingChapter &&
                   manager.audioHandler.pendingAutoPlay));
       var ownershipTransferred = false;
       try {
         final chosen = await showModalBottomSheet<AudioVoice>(
           context: context,
           builder: (_) {
             ownershipTransferred = true;
             return _VoicePickerSheet(
               currentVoice: currentVoice,
               previewPlayer: player,
               ownsPlayer: ownsPlayer,
             );
           },
         );
         if (chosen != null) {
           await player.stop();
           await onSelected(chosen, wasPlayingBeforeSheet);
         }
       } finally {
         await player.stop();
         if (ownsPlayer && !ownershipTransferred) {
           await player.dispose();
         }
       }
     }
     ```
3. Convert `_VoicePickerSheet` to a `StatefulWidget` and add `dispose()` to both `_FirstPlayVoiceDialogState` and `_VoicePickerSheetState`:
   ```dart
   @override
   void dispose() {
     if (widget.ownsPlayer) {
       // Defer disposal until after Flutter finishes unmounting descendant
       // ValueListenableBuilders so their removeListener() calls succeed.
       scheduleMicrotask(() => unawaited(widget.previewPlayer.dispose()));
     } else {
       unawaited(widget.previewPlayer.stop());
     }
     super.dispose();
   }
   ```
4. Update the 2 production call sites of `showVoicePickerSheet`:
   - `flutter_app/lib/ui/audio/audio_player_modal_sheet.dart:813`:
     ```dart
     onPressed: () => showVoicePickerSheet(
       context,
       currentVoice: voice,
       manager: manager,
       onSelected: (selected, shouldAutoPlay) => manager.setVoice(
         selected,
         autoPlayOverride: shouldAutoPlay,
       ),
     ),
     ```
   - `flutter_app/lib/ui/settings/settings_page.dart:452` (combined with Step 8 below).

---

### Step 7: Narrow Rebuilds in `AudioPlayerBottomBar` & `AudioPlayerModalSheet` (`AUD-44`)

#### 7A. `flutter_app/lib/ui/audio/audio_player_bottom_bar.dart`
Replace the `StreamBuilder<PositionData>` wrapping the `Prev / Play-Pause / Next` row (lines 140–248) with a plain `Row(mainAxisSize: MainAxisSize.min, children: [...])` where:
- ONLY the `Previous Verse` `IconButton` is wrapped in `ValueListenableBuilder<bool>(valueListenable: manager.hasPreviousVerseNotifier, builder: (context, hasPrevVerse, _) => IconButton(...))`.
- The center `Play / Pause / Buffering / Downloading` `SizedBox(width: 40, height: 40, ...)` sits directly in the `Row` (zero position-stream rebuilds!).
- ONLY the `Next Verse` `IconButton` is wrapped in `ValueListenableBuilder<bool>(valueListenable: manager.hasNextVerseNotifier, builder: (context, hasNextVerse, _) => IconButton(...))`.

#### 7B. `flutter_app/lib/ui/audio/audio_player_modal_sheet.dart`
Replace the `StreamBuilder<PositionData>` wrapping the 5-button primary control cluster (lines 629–788) with a plain `Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [...])` where:
- `Playback Speed`, large circular `Play/Pause`, and `Pause After Verse` sit directly in the `Row` (zero 5 Hz rebuilds!).
- ONLY `Previous Verse` is wrapped in `ValueListenableBuilder<bool>(valueListenable: manager.hasPreviousVerseNotifier, ...)` and ONLY `Next Verse` is wrapped in `ValueListenableBuilder<bool>(valueListenable: manager.hasNextVerseNotifier, ...)`.

---

### Step 8: `AudioDownloadDialog`, `AudioManagerPage`, `SettingsPage`, Android Notification Icon & `ChapterText` Bounds Cache (`AUD-56`)

#### 8A. `flutter_app/lib/ui/settings/audio/audio_download_dialog.dart`
1. Add field `AudioDownloadErrorKind? _errorKind;` (reset to `null` at the start of `_startAttempt()`).
2. Store `_errorKind = result.errorKind;` on `BookDownloadStatus.interrupted` and `_errorKind = e.kind;` in `on AudioDownloadException catch (e)` (and `AudioDownloadErrorKind.serverError` in generic `catch (_)`).
3. Update `AlertDialog.title` (line 237):
   ```dart
   String _dialogTitle(String targetName) {
     switch (_phase) {
       case _DialogPhase.downloading:
         return 'Downloading $targetName';
       case _DialogPhase.interrupted:
         final isConnectionError =
             _errorKind == null ||
             _errorKind == AudioDownloadErrorKind.offline ||
             _errorKind == AudioDownloadErrorKind.timeout;
         return isConnectionError ? 'Download Interrupted' : 'Download Failed';
       case _DialogPhase.insufficientStorage:
         return 'Not Enough Storage';
     }
   }
   ```
4. Update `_buildContent()` for `_DialogPhase.interrupted` (lines 277–282) to distinguish offline/timeout vs server/corrupt errors:
   ```dart
   case _DialogPhase.interrupted:
     final isConnectionError =
         _errorKind == null ||
         _errorKind == AudioDownloadErrorKind.offline ||
         _errorKind == AudioDownloadErrorKind.timeout;
     if (_isSingleChapter) {
       return Text(
         isConnectionError
             ? 'Unable to download ${_titleText()}. Check your internet connection and try again.'
             : 'Unable to download ${_titleText()} due to a server error. Please try again.',
       );
     }
     return Text(
       isConnectionError
           ? 'Downloaded $_interruptedCompleted of $_interruptedTotal chapters — connection interrupted'
           : 'Downloaded $_interruptedCompleted of $_interruptedTotal chapters — server error',
     );
   ```

#### 8B. `flutter_app/lib/ui/settings/audio/audio_manager_page.dart`
Inside `ValueListenableBuilder<AudioStorageSnapshot>` (line 148), before returning the `Column`, check `!snapshot.isInitialized`:
```dart
if (!snapshot.isInitialized) {
  return const Center(
    child: CircularProgressIndicator(
      semanticsLabel: 'Loading audio downloads',
    ),
  );
}
```

#### 8C. `flutter_app/lib/ui/settings/settings_page.dart`
Replace the non-reactive Audio Voice `Builder` block (lines 437–468) with a `ValueListenableBuilder<AudioVoice?>` when `AudioPlaybackManager` is registered:
```dart
if (getIt.isRegistered<UserSettings>())
  Builder(
    builder: (context) {
      final manager = getIt.isRegistered<AudioPlaybackManager>()
          ? getIt<AudioPlaybackManager>()
          : null;

      Widget buildVoiceTile(AudioVoice? currentVoice) {
        return ListTile(
          key: const ValueKey('settings_audio_voice_tile'),
          leading: const Icon(Icons.record_voice_over_outlined),
          title: const Text('Audio Voice'),
          subtitle: Text(currentVoice?.label ?? 'Not selected'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => showVoicePickerSheet(
            context,
            currentVoice: currentVoice,
            manager: manager,
            onSelected: (selected, shouldAutoPlay) async {
              if (manager != null) {
                await manager.setVoice(
                  selected,
                  autoPlayOverride: shouldAutoPlay,
                );
              } else {
                await getIt<UserSettings>().setAudioVoice(selected);
                if (mounted) setState(() {});
              }
            },
          ),
        );
      }

      if (manager != null) {
        return ValueListenableBuilder<AudioVoice?>(
          valueListenable: manager.voiceNotifier,
          builder: (context, currentVoice, _) => buildVoiceTile(currentVoice),
        );
      }
      return buildVoiceTile(getIt<UserSettings>().audioVoice);
    },
  ),
```

#### 8D. Monochrome Android Notification Icon (`AUD-56`)
1. **Create new file** `flutter_app/android/app/src/main/res/drawable/ic_stat_audio.xml`:
   ```xml
   <vector xmlns:android="http://schemas.android.com/apk/res/android"
       android:width="24dp"
       android:height="24dp"
       android:viewportWidth="24"
       android:viewportHeight="24">
       <path
           android:fillColor="#FFFFFFFF"
           android:pathData="M12,3C7.03,3 3,7.03 3,12v7c0,1.1 0.9,2 2,2h4v-8H5v-1c0,-3.87 3.13,-7 7,-7s7,3.13 7,7v1h-4v8h4c1.1,0 2,-0.9 2,-2v-7C21,7.03 16.97,3 12,3z" />
   </vector>
   ```
2. **Update `flutter_app/lib/infrastructure/service_locator.dart`:**
   - Line 50: change `AudioDownloadService(userSettings: getIt<UserSettings>())` to `AudioDownloadService()`.
   - Line 63: change `androidNotificationIcon: 'mipmap/ic_launcher',` to `androidNotificationIcon: 'drawable/ic_stat_audio',`.

#### 8E. Active-Verse Bounds Cache in `ChapterText` (`AUD-56`)
**File:** `flutter_app/lib/ui/text/chapter/chapter_text.dart`

1. Add cache fields to `_ChapterTextState` (near line 110):
   ```dart
   RenderPassage? _cachedBoundsPassage;
   int? _cachedBoundsVerse;
   Size? _cachedBoundsPassageSize;
   double? _cachedBoundsPassageOffset;
   (double, double)? _cachedVerseBounds;

   void _invalidateVerseBoundsCache() {
     _cachedBoundsPassage = null;
     _cachedBoundsVerse = null;
     _cachedBoundsPassageSize = null;
     _cachedBoundsPassageOffset = null;
     _cachedVerseBounds = null;
   }
   ```
2. Call `_invalidateVerseBoundsCache()` in:
   - `didUpdateWidget` whenever `oldWidget.bookId != widget.bookId || oldWidget.chapter != widget.chapter`
   - The `manager.textParagraphNotifier` listener (when chapter lines reload, e.g., spelling toggle or initial load)
   - Whenever `_lastRenderedTextSize` changes during build/resize.
3. At the top of `_getVerseVerticalBounds(RenderPassage passage, int verse)` (line 1011):
   ```dart
   final passageOffset = _getPassageOffsetInColumn(passage);
   final passageSize = passage.size;
   if (_cachedVerseBounds != null &&
       identical(_cachedBoundsPassage, passage) &&
       _cachedBoundsVerse == verse &&
       _cachedBoundsPassageSize == passageSize &&
       _cachedBoundsPassageOffset == passageOffset) {
     return _cachedVerseBounds;
   }
   ```
   And before returning `(minTop!, maxBottom!)` at line 1069:
   ```dart
   final result = (minTop!, maxBottom!);
   _cachedBoundsPassage = passage;
   _cachedBoundsVerse = verse;
   _cachedBoundsPassageSize = passageSize;
   _cachedBoundsPassageOffset = passageOffset;
   _cachedVerseBounds = result;
   return result;
   ```

---

## 5. Automated Test Plan (`AUD-55`)

### 5.1 New File: `flutter_app/test/audio_voice_preview_player_test.dart`
Unit tests for `AudioVoicePreviewPlayer` using a fake `AudioPlayer` factory and temp directory:
1. `togglePreview(voice)` invokes `onBeforePlay`, writes `.opus` on Android (or remuxed `.caf` starting with `'caff'` on Apple), sets `playingVoiceNotifier.value = voice`, calls `setAudioSource` + `play()`, and caches the temp file across calls.
2. Tapping `togglePreview` for the same voice stops playback and resets `playingVoiceNotifier.value = null`.
3. Rapidly switching `togglePreview(female)` -> `togglePreview(male)` cancels the earlier generation cleanly.
4. `ProcessingState.completed` event resets `playingVoiceNotifier.value = null`.
5. `dispose()` cancels stream subscription, stops & disposes underlying `AudioPlayer`, and subsequent `togglePreview()`/`stop()` calls are safe no-ops without touching the disposed `ValueNotifier`.

### 5.2 Expand `flutter_app/test/audio_download_service_test.dart`
Remove unused `userSettings` arg from `createService` (`AUD-56`) and add tests for:
1. **`downloadBook` full lifecycle:**
   - Downloads only missing chapters, reports `BookDownloadProgress`, returns `completed` with accurate `completedInBatch`/`totalInBatch`.
   - Retries once on transient HTTP 500/offline error and succeeds on 2nd attempt.
   - Returns `interrupted` with `errorKind` after 2nd failure.
   - Cancels cleanly mid-batch and during 1 s retry backoff (`BookDownloadStatus.cancelled`).
   - Returns `insufficientStorage` immediately without retrying on `ENOSPC`.
2. **Coalesced cancel-then-rejoin race (`AUD-07`):**
   - Start `downloadChapter(female, 1, 1, cancelToken: t1)` with a slow/delayed server response.
   - Cancel `t1` while `_performDownload` is cleaning up, and immediately call `downloadChapter(female, 1, 1, cancelToken: t2)` with a fresh token.
   - Assert the second caller does **not** receive `cancelled`, spawns a fresh request after cleanup, and succeeds with the valid file!
   - Also assert a pre-cancelled token passed to `downloadChapter` does **not** abort an already-running `preDownloadChapter` background transfer.
3. **HTTP connect/header abort (`AUD-07`):**
   - Server accepts connection and holds headers indefinitely (never calls `request.response.close()`).
   - Start `downloadChapter` with `cancelToken` and cancel after 50 ms (and test `deleteChapter` while headers hang).
   - Assert `downloadChapter` fails with `AudioDownloadErrorKind.cancelled` in `< 1 second` (proving it does NOT stall for the 30 s `_readTimeout`).
4. **`Content-Length` truncation:**
   - Server declares `contentLength = validOpusBytes.length` but closes socket after writing half the bytes -> throws `AudioDownloadException(corruptResponse)` and removes `.part` files.
5. **Async `IOSink.done` `ENOSPC` handling (`AUD-43`):**
   - Verify `_mapDownloadError` / `FileSystemException(..., OSError('No space left on device', 28))` maps cleanly to `AudioDownloadErrorKind.insufficientStorage` and no unhandled async zone error escapes when a write fails asynchronously on `sink.done` (can test via a read-only/failing directory or injected failing `HttpClient`/storage path).

### 5.3 Expand `flutter_app/test/audio_playback_manager_test.dart`
Update stale `.mp3` paths (`lines 1259, 1329, 1465, 1486`) & comment (`line 811`) to `.opus` (`AUD-56`) and add tests for:
1. **Superseded download wedge (`AUD-06`):**
   - Start downloading uncached chapter A (`playOrToggleChapter`), pause (`pause()`), swipe to uncached chapter B (`navigateTabToChapter` -> deferred-paused early return), then call `play()`.
   - Assert `_isDownloadingChapter` was cleared, `downloadProgressNotifier.value == null`, and `play()` downloads & starts chapter B (not permanently wedged!).
2. **`pause()` and OS interruptions during active download (`AUD-06`):**
   - Start downloading chapter A with `autoPlay: true`; call `pause()` before download completes -> when download finishes, `mockPlayer.isPlaying` is `false` (respects `_pendingAutoPlay`).
   - Emit `AudioInterruptionEvent(begin: true, type: AudioInterruptionType.pause)` and `becomingNoisy` during an active foreground download -> assert `_pendingAutoPlay` becomes `false` so chapter loads paused on completion.
3. **CUJ 3 preview-then-switch & mid-download / paused-swipe voice switch (`AUD-08`):**
   - Playing Female -> preview pauses main playback -> `setVoice(AudioVoice.male, autoPlayOverride: true)` resumes playing in Male at the same verse.
   - Switching voice while Female chapter is mid-download cancels Female download and downloads + plays Male.
   - Switching voice while in deferred-paused state (swiped while paused onto uncached chapter) updates `_currentTimings`, `_deferredStartPosition`, and `MediaItem.artist` to Male **without** downloading Male if uncached, and subsequent `play()` downloads Male at the Male verse timestamp.
4. **Voice-scoped cross-voice resume (`AUD-08`):**
   - Save state for Female John 10 at verse 3 (`20000 ms`, `voice: AudioVoice.female, verse: 3`).
   - Close player, switch voice to Male (where verse 3 starts at a different timestamp, e.g. `14000 ms`), call `playOrToggleChapter(43, 10)` -> assert Male starts at `14000 ms` (Male's verse 3), NOT `20000 ms`!
5. **Lock-screen offline errors without duplicate snackbars (`AUD-43`):**
   - Trigger `audioHandler.play()` on a deferred-paused uncached chapter while offline -> assert `onAutoAdvanceError` fires once (`playbackErrorNotifier.value != null`), player stops cleanly, and calling `manager.play()` produces **exactly 1** notification on `playbackErrorNotifier` (no duplicate).
   - Trigger `audioHandler.skipToNext()` across a multi-chapter Range boundary while offline -> assert `onAutoAdvanceError` fires once and player stops cleanly.
6. **Shared `positionDataStream`, distinct prev/next notifiers & `dispose()` callback cleanup (`AUD-44`, `AUD-56`):**
   - Assert multiple listeners on `manager.positionDataStream` share the same `ValueStream` instance; `hasPreviousVerseNotifier` and `hasNextVerseNotifier` notify ONLY when their boolean value flips.
   - After `manager.dispose()`, assert all 5 `audioHandler` callbacks (`onAutoAdvanceError`, `onModeChanged`, `onSpeedChanged`, `onPaused`, `onStopped`) are `null`.

### 5.4 Expand `flutter_app/test/ogg_opus_to_caf_test.dart`
Add tests (`AUD-56`):
1. Rejects Ogg Opus stream where `granulePosition <= preSkip` (`validFrames == 0`) with `OggOpusFormatException`.
2. Rejects Ogg Opus stream with non-zero `OpusHead.outputGain` (e.g. `outputGain: 256`) with `OggOpusFormatException`.

### 5.5 Expand Widget Tests
1. **`flutter_app/test/audio_voice_picker_test.dart` (`AUD-05`, `AUD-08`):**
   - Update existing `showVoicePickerSheet` test for `(voice, shouldAutoPlay)` signature.
   - Add **default `ownsPlayer == true` teardown regression tests** for BOTH `showFirstPlayVoiceDialog(context)` and `showVoicePickerSheet(context, ...)` (passing NO `previewPlayer`!): open dialog/sheet, tap Cancel / select voice, `await tester.pumpAndSettle()` (completing exit animation + microtasks), and assert `tester.takeException()` is `null`!
   - Add CUJ 3 widget test: with a `FakeAudioPlaybackManager` where `playing == true`, open `showVoicePickerSheet`, tap preview (pausing main playback), select Male -> assert `onSelected` receives `(AudioVoice.male, true)`!
2. **`flutter_app/test/audio_player_ui_test.dart` (`AUD-44`, `AUD-08`):**
   - Update `FakeAudioPlaybackManager` with `hasPreviousVerseNotifier`, `hasNextVerseNotifier`, and `setVoice(..., {bool? autoPlayOverride})`.
   - Add widget test tapping `audio_voice_chip` in `AudioPlayerModalSheet` to verify it opens the picker and passes `autoPlayOverride` to `manager.setVoice`.
3. **`flutter_app/test/settings_page_test.dart` (`AUD-56` / `AUD-51`):**
   - Add widget test for `settings_audio_voice_tile`: register `AudioPlaybackManager`, verify tile shows initial voice label, mutate `manager.voiceNotifier.value = AudioVoice.male` externally, `await tester.pump()`, and assert tile subtitle reactively updates to `'Male'`.
4. **`flutter_app/test/audio_manager_page_test.dart` (`AUD-56`):**
   - Test `AudioManagerPage` renders a `CircularProgressIndicator` (and NOT `'0 B used'`) while `storageNotifier.value.isInitialized == false`, then transitions to the book list once initialized.
   - Test `AudioDownloadDialog` error & retry phases:
     - Single-chapter offline error shows title `'Download Interrupted'`, connection message, `'Close'` and `'Retry'` buttons; tapping `'Retry'` restarts download and closes on success.
     - Single-chapter server error shows title `'Download Failed'` and server error message.
     - `insufficientStorage` shows title `'Not Enough Storage'`, `'Not enough storage space'`, and only `'Close'`.

---

## 6. Verification & Acceptance Checklist

Run all commands below and verify zero errors/warnings and 100% passing tests:

```bash
# 1. Static analysis
cd flutter_app && flutter analyze

# 2. Targeted W2 audio test suites
cd flutter_app && flutter test \
  test/audio_voice_preview_player_test.dart \
  test/audio_voice_picker_test.dart \
  test/audio_download_service_test.dart \
  test/audio_playback_manager_test.dart \
  test/audio_player_ui_test.dart \
  test/audio_manager_page_test.dart \
  test/ogg_opus_to_caf_test.dart \
  test/settings_page_test.dart

# 3. Full test suites (both packages)
cd flutter_app && flutter test
cd database_builder && dart analyze && dart test
```

### Final Acceptance Criteria
- [ ] Closing `showFirstPlayVoiceDialog` and `showVoicePickerSheet` with `previewPlayer == null` produces zero `ValueNotifier` use-after-dispose exceptions during route exit transitions.
- [ ] `BsbAudioHandler` clears download UI state whenever `_loadGeneration` advances, honors `pause()` and OS interruptions/becoming-noisy during downloads, and never wedges `_isDownloadingChapter`.
- [ ] `AudioDownloadService` never coalesces onto an aborted entry, guards `_inFlight.remove` with `identical`, never lets pre-cancelled tokens abort unrelated pre-downloads, aborts hung HTTP connect/headers immediately, and catches async `IOSink.done` `ENOSPC` errors.
- [ ] Voice switching preserves playback after preview (CUJ 3), handles mid-download and deferred-paused states cleanly, and maps cross-voice cold resume via `lastAudioVoice` + `lastAudioVerse`.
- [ ] Lock-screen `play()` and `skipToNext()` offline errors report once via `onAutoAdvanceError` + `stop()` with no duplicate snackbars.
- [ ] `AudioPlaybackManager.positionDataStream` is a single cached `ValueStream` and transport controls use distinct `hasPreviousVerseNotifier`/`hasNextVerseNotifier`.
- [ ] `ogg_opus_to_caf.dart` rejects `validFrames <= 0` and non-zero `outputGain`; dead `hasSeenAudioDownloadNotice` and `AudioDownloadService._userSettings` are removed; all 5 `audioHandler` callbacks are cleared on `dispose()`; stale MP3 comments/paths are cleaned; `AudioDownloadDialog` titles/errors and `AudioManagerPage` loading state work; `SettingsPage` Audio Voice tile is reactive; `ic_stat_audio.xml` exists and is wired in `service_locator.dart`; `ChapterText` caches active-verse bounds.
