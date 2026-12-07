# Barry Hays Audio Migration and Local Download-Before-Play

*   **Author:** suragch
*   **Status:** Proposed
*   **Date:** 2026-12-07

--------------------------------------------------------------------------------

## Overview

This design replaces the Berean Standard Bible (BSB) app's Bob Souer audio recordings and per-verse timings with Barry Hays recordings across Android, iOS, and macOS, and shifts audio playback from HTTPS streaming to local download-before-play. Audio chapters are hosted as individual MP3 files at `https://bsb.ethnos.dev/audio/hays/` (~4 GB across 1,189 chapters).

Under this design, listening to a chapter that is not downloaded transfers its MP3 permanently to app-private storage (excluded from cloud and OS backups) before playback starts. Chapters downloaded during playback and chapters downloaded manually in Settings share a single library on disk. A new Audio Downloads screen in Settings credits Barry Hays, displays per-book and total storage usage alongside bundled pre-download sizes, downloads individual chapters or whole books in a foreground wake-locked progress dialog, and deletes individual chapters, whole books, or all audio.

## The Problem

1.  **Narrator replacement:** The BSB app currently points to Bob Souer audio files (`/audio/souer/`) and bundles Souer verse timings in `database.db`. Switching to Barry Hays requires updating audio URLs, replacing bundled verse timings so highlighting and verse navigation stay aligned, and handling existing users who have saved Souer playback timestamps.
2.  **No offline listening:** Because the player streams chapters directly over HTTPS, users cannot listen without an active internet connection.
3.  **Repeated server requests on re-plays:** Re-listening to a chapter, looping a verse or passage for memorization, or resuming later re-fetches audio over the network instead of reusing a local file.
4.  **No user storage control:** Moving to permanent local downloads (~3.4 MB average per chapter, up to ~4 GB across the Bible) requires giving users disk usage visibility, a way to download chapters or books ahead of time, and a way to reclaim storage without affecting cloud backups or leaving the player referencing deleted files.

## Goals

*   Replace all Bob Souer audio URLs and bundled verse timings with Barry Hays across Android, iOS, and macOS, while retaining `database_builder/audio_timings/souer/` in the repository.
*   Rebuild `database.db` from the existing `database_builder/audio_timings/hays/` files (passing all 9 validation rules), bundle static chapter byte sizes inside `database.db`, increment the app database version (`32` to `33`), and clear saved Souer playback positions once on upgrade.
*   Switch playback from streaming to local download-before-play so played chapters stay permanently on disk (until deleted by the user or app uninstall) and play offline on repeat listens with zero server requests.
*   Store downloaded audio in permanent app-private storage excluded from iCloud Backup, Time Machine, and Android Auto Backup.
*   Show a blocking one-time confirmation dialog (`Cancel` / `Download & Play`) on the first play of a chapter that is not downloaded, pointing to `Settings -> Audio Downloads`.
*   Display an in-place circular `%` download progress indicator inside the play/pause button slot without layout shift, and defer downloads when swiping chapters while paused.
*   Pre-download the next chapter near the end of the current chapter when continuous playback (`Continue after`) is active or on intermediate chapters of a multi-chapter range.
*   Provide an `Audio Downloads` screen in Settings crediting Barry Hays that displays total and per-book disk usage plus bundled pre-download sizes.
*   Support sequential foreground downloads of individual chapters or whole books in a wake-locked modal dialog (retaining completed chapters on cancel and offering `Retry Remaining` on interruption), plus deleting individual chapters, whole books, or all audio (stopping and resetting the player if the active chapter is removed).
*   Preserve all existing audio playback capabilities: live verse highlighting and auto-scroll, Chapter/Range/Verse contexts, Stop/Repeat/Continue modes, pause-between-verses countdown, playback speed, and lock-screen media controls.

## Non-Goals

*   Supporting multiple narrators or a runtime toggle between Bob Souer and Barry Hays.
*   Keeping HTTPS streaming or falling back to streaming when a chapter is not downloaded.
*   Providing a one-tap "Download Whole Bible" button (the full set is ~4 GB across 1,189 files).
*   Implementing OS-managed background download queues (`WorkManager` / `NSURLSession` background transfers).
*   Fetching chapter file sizes from a remote manifest at runtime (sizes are bundled inside `database.db`).
*   Including audio files in JSON or Markdown user-data backups.
*   Crediting Barry Hays outside the `Settings -> Audio Downloads` screen (no changes to `AboutPage` or lock-screen artist metadata).
*   Supporting web, Windows, or Linux targets.

## Open Questions

*   **Question 1 (Pre-implementation hosting verification — Phase 0 gate):** Confirm that all 1,189 live files under `https://bsb.ethnos.dev/audio/hays/` return HTTP `200`, `Content-Length`, and `audio/mpeg` headers with no redirects, and verify with `ffprobe` whether the MP3s are CBR or VBR with Xing/LAME headers so local seeking aligns with `audio_timings` on AVPlayer and ExoPlayer.

## Critical User Journeys (CUJs)

### CUJ 1: First-Time Playback of a Chapter That Is Not Downloaded

*   **Given:** A user opens the app (fresh install or first audio play after updating), has an active internet connection, and Genesis 1 is not downloaded.
*   **When:** The user taps "Play Audio" from the chapter menu (or selects a verse/passage and chooses "Play Audio").
*   **Then:** A blocking confirmation dialog explains that audio chapters are downloaded to the device for offline listening and can be managed in `Settings -> Audio Downloads`, with `Cancel` and `Download & Play` actions. Tapping `Cancel` aborts without downloading, mutating playback state, or marking the notice seen. Tapping `Download & Play` persists the seen flag, opens the player bar with a circular `%` download progress indicator in the play/pause button slot (without layout shift), downloads `BSB_01_Gen_001.mp3` atomically, and begins local playback with verse highlighting synchronized to Barry Hays timings.

### CUJ 2: Repeat and Offline Playback

*   **Given:** Genesis 1 was previously downloaded (either by playing it or via `Settings -> Audio Downloads`) and the device is offline.
*   **When:** The user taps "Play Audio" on Genesis 1 (or seeks/loops verses in Genesis 1).
*   **Then:** Playback starts immediately from the local file with zero network requests, no first-play notice, and full verse timing, speed, repeat, and lock-screen control behavior.

### CUJ 3: Continuous Playback Pre-Download and Paused Chapter Swipes

*   **Given:** The user is listening to Genesis 1 with `Continue after` enabled (or listening to a multi-chapter range spanning Genesis 1–2), and Genesis 2 is not downloaded.
*   **When:** Playback reaches the near-end threshold (30 seconds of speed-adjusted playback remaining, or immediately on chapters shorter than 30 seconds).
*   **Then:** Genesis 2 begins pre-downloading while Genesis 1 plays. If Genesis 2 finishes downloading before Genesis 1 ends, Genesis 2 starts locally immediately when Genesis 1 completes. If Genesis 2 is still downloading when Genesis 1 ends, the audio session stays active via silence keepalive until the download finishes or fails. Conversely, if the user pauses playback and swipes across chapters 3, 4, and 5 to read text, no downloads start and no stale audio from chapter 1 remains loaded until the user taps Play on a chapter.

### CUJ 4: Downloading a Book or Chapter in `Settings -> Audio Downloads`

*   **Given:** The user opens `Settings -> Audio Downloads` and sees the credit `"Audio narrated by Barry Hays"`, total storage used, and the 66-book list with per-book downloaded counts, disk usage, and bundled pre-download sizes.
*   **When:** The user taps Download on Genesis (or opens Genesis and downloads a single chapter).
*   **Then:** A non-dismissible foreground modal progress dialog opens, holds a screen wake lock while transferring without disturbing the reader's "Keep Screen Awake" preference, skips already-downloaded chapters, and downloads remaining chapters sequentially. Tapping `Cancel` stops further chapters, removes any in-progress `.part` file, releases the wake lock, and keeps chapters that already finished downloading. If the network drops or an app switch interrupts a book download midway, the modal releases the wake lock and remains open showing `"Downloaded X of Y chapters — connection interrupted"` with `Retry Remaining` and `Close` buttons.

### CUJ 5: Deleting Downloaded Audio and Active-Player Reset

*   **Given:** Genesis 1 is currently loaded or playing in the audio player, and Genesis 1–3 are downloaded on disk.
*   **When:** The user opens `Settings -> Audio Downloads` and deletes Genesis 1 directly, deletes the book of Genesis, or taps `Delete All`.
*   **Then:** Single-chapter delete runs immediately without a confirmation dialog; whole-book delete and `Delete All` show a confirmation dialog displaying the storage size to be freed (without extra text about active playback). Upon confirmation (or immediate single-chapter delete), any matching in-flight downloads are cancelled and awaited, the audio player stops and resets (hiding the player bar and releasing file handles), the MP3 files are removed from disk, and per-book and total storage counters update immediately.

### CUJ 6: Upgrading from Bob Souer to Barry Hays

*   **Given:** An existing user previously streamed Bob Souer audio and has a saved `lastAudioPositionMs` in `UserSettings` alongside DB version 32.
*   **When:** The user launches the updated app (DB version 33).
*   **Then:** `DatabaseHelper` replaces the installed `database.db` with DB v33 containing Barry Hays verse timings and chapter byte sizes (without modifying `annotations.db`), and `UserSettings` clears the saved Souer resume position once so the next play starts at 0:00 rather than seeking to a misaligned Souer offset.

## Technical Plan (Architecture)

### 1. Component Architecture

Download, storage, backup-exclusion, and deletion coordination live behind a single public `AudioDownloadService` singleton registered in `service_locator.dart`. Consolidating storage and download orchestration behind one facade keeps `BsbAudioHandler` focused on audio playback and makes the `Cancel -> Stop -> Delete` ordering invariant structural rather than relying on caller discipline.

```text
+---------------------------------------------------------------------------+
| UI Layer                                                                  |
|  HomePage / TextScreen        AudioPlayerBottomBar & AudioPlayerModalSheet|
|   - First-play confirm dialog  - In-place circular % download indicator   |
|   - Paused chapter swipe       - Close cancels active chapter download    |
|                                                                           |
|  SettingsPage -> AudioManagerPage -> BookAudioPage -> AudioDownloadDialog |
|   - "Audio narrated by Barry Hays", per-book & total sizes, delete flows  |
|   - Sequential wake-locked foreground modal (Cancel / Retry Remaining)    |
+--------------------+---------------------------+--------------------------+
                     |                           |
                     v                           v
+--------------------------------+   +--------------------------------------+
| AudioPlaybackManager           |   | AudioDownloadService (Single Facade) |
|  - First-play notice gating    |   |  - Shared dart:io HttpClient         |
|  - Typed error mapping         |<->|  - Single-flight Map<(book, ch)>     |
|  - Active-delete closePlayer   |   |  - Atomic .part -> .mp3 writes       |
|  - Chapter download progress   |   |  - Sequential book download loop     |
+---------------+----------------+   |  - <AppSupport>/audio/hays/ storage  |
                |                    |  - Native backup exclusion hook      |
                v                    |  - Lazy async byte index & .part     |
+--------------------------------+   |    cleanup (skips active transfers)  |
| BsbAudioHandler                |   |  - Cancel -> Stop -> Delete order    |
|  - Local file playback only    |   +--------------------------------------+
|  - Download loading & keepalive|
|  - Paused swipe stop + defer   |   +--------------------------------------+
|  - Near-end pre-download helper|   | ScreenWakeService (Lease-Based)      |
|  - isScopeActive(deleteScope)  |   |  - 'reader' lease (TextScreen)       |
+---------------+----------------+   |  - 'audio_download' lease (Modal)    |
                |                    +--------------------------------------+
                v
+--------------------------------+
| DatabaseHelper (DB v33)        |
|  - audio_timings (Hays)        |
|  - audio_chapter_sizes (Hays)  |
+--------------------------------+
```

### 2. Data Pipeline, Bundled Chapter Sizes, and Upgrade Migration

*   **Hays timings and shared prefixes:** `database_builder/audio_timings/hays/` is already checked into the repository alongside `audio_timings/souer/` (which remains archived). `database_builder` switches its default timings input to `audio_timings/hays` and validates all 1,189 files against all 9 existing rules. The 66-book canonical audio prefix map (including Titus `BSB_56_Tts`) moves into `database_builder` so both the size-fetching script and `flutter_app`'s `AudioUrlResolver` share a single mapping.
*   **Bundled chapter byte sizes:** A one-time CLI utility in `database_builder` builds a committed headerless 1,189-row TSV file (`hays_sizes.tsv`) from local Hays MP3s or HTTP `HEAD` requests to `https://bsb.ethnos.dev/audio/hays/`. `database_builder` validates 1,189-chapter parity and writes those sizes into a new `audio_chapter_sizes` table in `database.db`.
*   **App database and saved-position upgrade:** `DatabaseHelper` increments its version from `32` to `33` (re-copying read-only `database.db` without modifying `annotations.db`) and exposes a memoized lookup for chapter byte sizes. On first launch after upgrading from Souer, `UserSettings` clears saved audio resume state (`lastAudioBookId`, `lastAudioChapter`, `lastAudioPositionMs`) once via a narrator version key.

### 3. Permanent Backup-Excluded Storage and Lazy Indexing

*   **Storage path and backup exclusion:** Downloaded chapters live under `<ApplicationSupportDirectory>/audio/hays/`, persisting across app updates until deleted by the user or app uninstall. When the directory is first created, the app excludes the parent `<ApplicationSupportDirectory>/audio/` directory from OS backups:
    *   **iOS & macOS:** A native Swift `MethodChannel` marks the `audio/` directory with `NSURLIsExcludedFromBackupKey = true`. `deleteAll()` deletes files inside `audio/hays/` without removing the `audio/` directory so the backup-exclusion attribute persists.
    *   **Android:** `AndroidManifest.xml` links `backup_rules.xml` and `data_extraction_rules.xml` excluding the `audio/` file directory from Auto Backup, cloud backup, and device transfer.
*   **Async path resolution and lazy indexing:** Because `path_provider` resolves `<ApplicationSupportDirectory>` asynchronously, chapter existence and local-file lookups are async and await only a cheap memoized directory-resolution future (not a full directory scan). Full directory indexing runs lazily on first `SettingsPage` or `AudioManagerPage` open (never in `main.dart`), sweeps leftover `.part` and 0-byte `.mp3` files while skipping any chapter currently in flight, merges scan results without overwriting newer incremental mutations, and keeps `SettingsPage`'s subtitle omitted until indexing finishes.

### 4. Download Engine, Single-Flight Deduplication, and Coordinated Deletion

*   **HTTP transfers (zero new dependencies):** `AudioDownloadService` uses `dart:io` `HttpClient` directly (reused keep-alive client, 15s connect timeout, 30s read-stall timeout). Requests disable redirects (`followRedirects = false`) to block captive-portal redirects and HTTP downgrades, validate HTTP `200`, validate `Content-Type` against an allowlist (`audio/mpeg`, `audio/mp3`, `application/octet-stream`), enforce a 100 MB sanity cap on chunked transfers, stream to `<filename>.part` via `IOSink`, explicitly await flush/close to capture `ENOSPC`, verify non-zero bytes and `Content-Length` match when provided, and atomically rename `.part` to `.mp3`.
*   **Single-flight deduplication and cancellation:** Concurrent requests for the same `(bookId, chapter)` join one in-flight download. Interactive callers hold reference-counted cancellation tokens; fire-and-forget pre-downloads attach without pinning interactive cancellation so closing the player or cancelling a modal still aborts the transfer.
*   **Sequential book downloads:** Book downloads skip already-downloaded chapters and transfer remaining chapters sequentially. Each chapter allows 1 automatic retry after a 1-second delay on transient socket, timeout, or 5xx errors (honoring cancellation) before stopping in the modal's interrupted recovery state. Cancelling stops further chapters, removes the active `.part` file, and retains all completed `.mp3` files.
*   **Coordinated deletion (`Cancel -> Stop -> Delete`):** Every delete operation (`deleteChapter`, `deleteBook`, `deleteAll`) runs three strict steps: (1) force-cancel matching in-flight downloads and await their termination (re-checking cancellation immediately before `rename()` so a cancelled transfer cannot resurrect a deleted file), (2) invoke `onBeforeDelete(scope)` on `AudioPlaybackManager`, which asks `BsbAudioHandler.isScopeActive(scope)` and awaits `closePlayer()` if the active or pending verse-pause chapter matches, and (3) unlink files and update the in-memory byte index.

### 5. Playback Integration and State-Machine Invariants

*   **Local-only playback and loading state:** `BsbAudioHandler` downloads uncached chapters via `AudioDownloadService` and loads `AudioSource.file(path)` (no streaming fallback, and no speculative delete-and-retry on `PlayerException`, which could destroy valid offline files during transient OS audio-session interruptions). While downloading, an explicit download-active flag pins `AudioProcessingState.loading` (and `playing: false`) inside `_broadcastState()` so pausing `_player` or receiving `just_audio` events cannot overwrite the loading/progress state. Initial progress is `null` (indeterminate) before the first bytes arrive and is not emitted when a chapter is already on disk.
*   **Deferred paused chapter swipes:** When `navigateToChapter` runs while paused and the destination chapter is not downloaded, the handler stops `_player` (clearing previous-chapter duration/position), loads destination metadata and timings, records a single deferred start position (preserving any `targetVerse`), and guards `seek()`, `skipToNextVerse()`, `skipToPreviousVerse()`, and `AudioPlaybackManager._saveCurrentState()` while no source is loaded. Pressing Play in the app or on the OS lock screen downloads and starts the cued chapter at the deferred position.
*   **Blocking first-play confirmation:** All user-initiated playback entry points (`playOrToggleChapter`, `playFromVerse`, `playSelection`, `setPlayContext(range)` when jumping to an uncached passage start, and `play()` on a deferred paused chapter) check whether the chapter is not downloaded and the notice is unseen *before* mutating tab binding, play context, or player visibility. A re-entrancy guard prevents stacking duplicate dialogs; manual downloads in Settings also mark the notice seen; a null confirmation callback auto-confirms for headless tests; and automatic chapter transitions never trigger the dialog.
*   **Near-end pre-download and background session continuity:** A small pre-download helper called near the top of position updates (before timing-dependent early returns) triggers once per chapter load when actively playing in `Continue after` mode or on intermediate chapters of a multi-chapter range with `<= 30s` of speed-adjusted playback remaining (or immediately on shorter chapters). `BsbAudioHandler` already holds a separate silent `AudioPlayer` (`assets/audio/silence.wav`) used during pause-between-verses; updating its guard via a single `_syncSilenceAudio()` helper covering both verse-pause and download-keepalive keeps the iOS/Android background audio session alive if chapter N finishes while N+1 is still downloading (including cross-chapter verse-pause transitions, where silence now starts before loading N+1). All four cross-chapter auto-advance paths catch non-cancelled download failures and forward them to `AudioPlaybackManager` via `onAutoAdvanceError`.
*   **Typed error reporting:** Download and storage errors map to distinct messages for offline/timeout, storage full (`ENOSPC`), and server/transfer failures, while intentional cancellations produce no snackbar and do not hide the player bar when superseding a chapter switch.

### 6. Lease-Based Wake Lock and UI Flows

*   **Lease-based `ScreenWakeService`:** Replaces the single boolean toggle with a set of named leases (`'reader'` for `TextScreen`, `'audio_download'` for `AudioDownloadDialog`) and chains async `WakelockPlus` calls on a single `Future<void>`. `AudioDownloadDialog` holds `'audio_download'` only during active download attempts (releasing on cancel, completion, or idle error states and re-acquiring on retry).
*   **In-player circular `%` download progress:** Both the mini-player bar and expanded player sheet display a shared circular `%` progress widget in the exact play/pause button slot (disabling Play tap while downloading, with zero layout shift); closing the mini-player cancels any active chapter download.
*   **Settings `Audio Downloads`:** Adds an `Audio` section in `SettingsPage` linking to `AudioManagerPage` (header credit `"Audio narrated by Barry Hays"`, total storage used, `Delete All` button, and a 66-book list showing 3-state download/delete actions) and `BookAudioPage` (per-chapter download and immediate delete). Whole-book deletes and `Delete All` require a confirmation dialog displaying freed size (with no extra active-playback warning text); single-chapter deletes run immediately without confirmation.

## Alternatives Considered

### Alternative A: Keep HTTPS Streaming or Use `just_audio`'s `LockCachingAudioSource`

*   **Pros:** Fast initial playback on long chapters; no custom HTTP download or file management code.
*   **Cons:** Streaming fails offline and re-fetches audio on every repeat or verse loop. `LockCachingAudioSource` is experimental across iOS, Android, and macOS and ties cache eviction to player internals instead of permanent user-managed storage.
*   **Reason for Rejection:** Does not satisfy offline playback, zero-repeat-request, or user-controlled storage goals.

### Alternative B: Include a One-Tap "Download Whole Bible" Button

*   **Pros:** Lets offline-focused users fetch all 1,189 chapters in one action.
*   **Cons:** The Barry Hays audio set totals ~4 GB across 1,189 individual files; a single foreground transfer of that scale creates storage-exhaustion, cellular-data, and mid-transfer interruption risk.
*   **Reason for Rejection:** Excluded in favor of per-chapter and per-book downloads.

### Alternative C: OS-Managed Background Downloads (`WorkManager` / `NSURLSession`)

*   **Pros:** Large book downloads continue if the user switches apps or locks the screen.
*   **Cons:** Introduces native background transfer queues, notification channels, background isolate lifecycle management, and cross-platform state sync across Android, iOS, and macOS.
*   **Reason for Rejection:** Adds high platform complexity not justified without whole-Bible downloads; a wake-locked foreground modal with cancellation that retains completed chapters and `Retry Remaining` covers chapter and book downloads.

### Alternative D: Keep Bob Souer Alongside Barry Hays with a Narrator Picker

*   **Pros:** Existing users could switch between narrators.
*   **Cons:** Doubles bundled timing tables, complicates `AudioUrlResolver`, and requires per-narrator download tracking and Settings UI.
*   **Reason for Rejection:** Barry Hays is a complete replacement for Bob Souer; multi-narrator playback is out of scope.

### Alternative E: Track Downloaded Files in a SQLite Table or JSON Manifest

*   **Pros:** Metadata queries do not touch the filesystem.
*   **Cons:** Introduces a second source of truth that drifts after crashes, partial deletes, or external file deletion on macOS.
*   **Reason for Rejection:** The filesystem is already authoritative; an asynchronous scan into an incrementally updated in-memory index renders Audio Downloads counts and sizes from memory without cross-store synchronization.

### Alternative F: Store Bundled Chapter Sizes in a Dart `const Map` or Remote Manifest

*   **Pros:** A generated Dart `const Map` enables synchronous O(1) lookups without SQLite queries; a remote manifest avoids app rebuilds if MP3s are re-encoded.
*   **Cons:** A Dart `const Map` adds ~25 KB to compiled code and separates sizes from `database.db` (allowing drift if only one artifact is rebuilt); a remote manifest adds a runtime network dependency and fails offline.
*   **Reason for Rejection:** A new `audio_chapter_sizes` table in `database.db` keeps Barry Hays timings and chapter byte sizes versioned together in one offline artifact produced by `database_builder`.

### Alternative G: Add Third-Party HTTP or Downloader Packages (`dio`, `http`, `flutter_downloader`)

*   **Pros:** Convenience wrappers for interceptors or download tasks.
*   **Cons:** Adds dependency overhead, plugin maintenance, and native build complexity for static-file HTTP GETs.
*   **Reason for Rejection:** Dart's built-in `dart:io` `HttpClient` already supports streaming to `IOSink`, `Content-Length` progress, keep-alive reuse, timeouts, and abort across Android, iOS, and macOS with zero new `pubspec.yaml` dependencies.

### Alternative H: Store Downloaded Audio in OS Cache/Temporary Directories

*   **Pros:** Automatically excluded from iCloud and Android Auto Backup with zero native code.
*   **Cons:** Android and iOS evict cache directories unpredictably under storage pressure, breaking offline reliability for user-downloaded chapters.
*   **Reason for Rejection:** Violates the permanent-until-deleted requirement; `<ApplicationSupportDirectory>` paired with explicit backup exclusion satisfies both persistence and platform backup policies.

### Alternative I: Parallel Book Downloads (2–3 Concurrent Files)

*   **Pros:** Shorter wall-clock time on high-latency mobile connections for large books like Psalms (150 chapters).
*   **Cons:** Complicates chapter-level progress display and cancellation (discarding multiple partial `.part` files on cancel) and increases concurrent connection load on `bsb.ethnos.dev`.
*   **Reason for Rejection:** Sequential downloads over a reused keep-alive `HttpClient` avoid repeated TLS handshakes while keeping progress, cancellation, and origin load simple.

### Alternative J: Non-Blocking First-Play Banner Instead of Blocking Confirmation Dialog

*   **Pros:** Begins downloading immediately without an extra tap on first play.
*   **Cons:** Returning users who previously streamed Bob Souer—or users on metered cellular data—would start downloading permanent MP3s before reading the notice or having a chance to cancel.
*   **Reason for Rejection:** A blocking confirmation dialog (`Cancel` / `Download & Play`) ensures informed consent before the first file download starts.

## Risks & Mitigations

*   **Server egress spikes on `bsb.ethnos.dev`:** Shifting from partial streaming to full-chapter downloads, near-end pre-downloads, and whole-book downloads increases burst bandwidth per user (up to ~4 GB across the Bible).
    *   *Mitigation:* Whole-Bible download is excluded, book downloads run sequentially (1 connection per device) with keep-alive, and downloads are stored permanently so repeat plays generate zero further requests. Confirm `bsb.ethnos.dev/audio/hays/` sits behind zero-egress object storage/CDN (e.g., Cloudflare R2) before release.
*   **VBR MP3 seeking drift (Open Question 1):** If Barry Hays MP3s are VBR without Xing/LAME seek headers, `AVPlayer` and `ExoPlayer` can miscalculate byte offsets when seeking to verse timestamps.
    *   *Mitigation:* Phase 0 runs an `ffprobe` spot-check across sample Hays files before code implementation; if Xing headers are missing, re-mux/re-encode the hosted MP3s to CBR or VBR-with-Xing before shipping.
*   **Captive-portal payloads, cleartext downgrades, and disk exhaustion (`ENOSPC`):** Public Wi-Fi portals can return HTTP 200 HTML/JSON or 302 redirects to `http://`, and large books (~500 MB for Psalms) can fill low-storage devices.
    *   *Mitigation:* Disable HTTP redirects (`followRedirects = false`), enforce a `Content-Type` allowlist (`audio/mpeg`, `audio/mp3`, `application/octet-stream`), enforce `Content-Length` match and a 100 MB sanity cap, stream to `.part` with explicit `IOSink` flush/close error handling, and stop book downloads immediately on `ENOSPC` with a storage-full message.
*   **iOS/Android background suspension during foreground book downloads:** Switching apps or locking the screen mid-book can kill foreground sockets.
    *   *Mitigation:* Keep the screen awake with the `'audio_download'` wake-lock lease during active transfers, perform 1 bounded per-chapter retry on transient drops, keep all completed chapters on disk, and leave the modal open with `Retry Remaining` so users resume without re-downloading finished chapters.
*   **Cloud backup policy rejection (iCloud / Android Auto Backup):** Storing up to ~4 GB of re-downloadable MP3s in backed-up directories risks Apple App Store rejection and exceeds Android's 25 MB Auto Backup cap.
    *   *Mitigation:* Exclude `<ApplicationSupportDirectory>/audio/` via `NSURLIsExcludedFromBackupKey = true` on iOS/macOS and XML rules on Android, verified explicitly on all three platforms before release.

## Non-Functional Requirements

*   **Privacy & Network Behavior:** Consistent with `AboutPage`, the app collects no personal telemetry or analytics. Audio downloads issue unauthenticated HTTPS GET requests for static MP3 files at `https://bsb.ethnos.dev/audio/hays/` with no user identifiers. Diagnostic events log locally via `dart:developer` `log(..., name: 'bsb.audio')`.
*   **Storage & Backup Compliance:** Downloaded MP3s reside under `<ApplicationSupportDirectory>/audio/hays/` and are excluded from iCloud Backup, Time Machine, and Android Auto Backup.
*   **Performance & Startup Latency:** Cold startup performs zero directory scans across `audio/hays/`. Single-chapter existence checks await only memoized path resolution plus direct `File.exists()`; full indexing runs lazily on first `SettingsPage` / `AudioManagerPage` open and updates incrementally in O(1). Streaming chunks to `IOSink` keeps download RAM constant regardless of chapter file size.
*   **Rollout & Backward Compatibility:** Incrementing `DatabaseHelper._databaseVersion` (`32` to `33`) replaces only the read-only `database.db` and does not modify `annotations.db`. `UserSettings.migrateAudioNarratorIfNeeded()` resets stale Souer `lastAudioBookId`/`Chapter`/`PositionMs` once on upgrade.

## Future Improvements

*   **Optional Wi-Fi-only download guard:** Warn users before starting a large book download on metered cellular connections.
*   **OS-managed background book downloads:** If whole-Bible or unattended multi-book downloads are later requested, introduce platform-native background transfer queues (`WorkManager` / `NSURLSession`).
*   **Pre-download free-space warning:** Check available device storage against the remaining book size from `audio_chapter_sizes` before opening a book download modal.

--------------------------------------------------------------------------------

## Detailed Implementation Plan

Work is partitioned into six incremental phases (Phase 0 through Phase 5). Each phase leaves both packages buildable and passes its checkpoint before moving on. All Flutter UI files follow the repository convention of importing `package:material_ui/material_ui.dart`.

### Phase 0: Pre-Implementation Hosting Verification & Size Generation

#### 1. `database_builder/lib/src/book_id.dart` (Modify)

*   **Type / Scope:** Canonical Book Metadata (`database_builder`)
*   **Proposed Changes:** Move `const Map<int, String> bookIdToAudioPrefix` (66 entries `1: 'BSB_01_Gen'` through `66: 'BSB_66_Rev'`, including `56: 'BSB_56_Tts'`) into `book_id.dart` (already exported by `database_builder/lib/database_builder.dart`) so `database_builder` scripts and `flutter_app` share one canonical map.

#### 2. `database_builder/bin/fetch_hays_audio_sizes.dart` (Create)

*   **Type / Scope:** Dart CLI Utility (`database_builder`)
*   **Proposed Changes:** Create a CLI script accepting `--local-dir <path>` (reads file lengths from local Hays MP3s), `--base-url <url>` (defaults to `https://bsb.ethnos.dev/audio/hays/`), and `--output <path>` (defaults to `audio_timings/hays_sizes.tsv`). When fetching remotely, issue HTTP `HEAD` requests with `followRedirects = false` for all 1,189 chapters derived from `bookIdToAudioPrefix` and `bookIdToChapterCountMap`; assert HTTP `200`, `Content-Type` in `{audio/mpeg, audio/mp3, application/octet-stream}`, and `Content-Length > 0`. Exit with non-zero status on any missing or invalid chapter; otherwise write the headerless 1,189-line TSV file.

#### 3. `database_builder/audio_timings/hays_sizes.tsv` (Create)

*   **Type / Scope:** Vendored Data Asset (`database_builder`)
*   **Proposed Changes:** Commit the generated headerless 1,189-line tab-separated file (`book_chapter\tsize_bytes`, sorted ascending from `1001` to `66022`). Retain `database_builder/audio_timings/souer/` untouched in the repository.

*   **Phase 0 Checkpoint:**
    *   Run `cd database_builder && dart run bin/fetch_hays_audio_sizes.dart` and verify exit code `0` and `wc -l audio_timings/hays_sizes.tsv` == `1189`.
    *   Spot-check MP3 encoding on sample chapters (e.g., Genesis 1, Psalm 119, Revelation 22) using `ffprobe` to confirm CBR or VBR-with-Xing headers. Stop and remediate hosted MP3s if headers are missing.

---

### Phase 1: Database Builder Pipeline & DB v33 Asset

#### 4. `database_builder/lib/src/schema.dart` (Modify)

*   **Type / Scope:** Shared SQLite Schema (`database_builder`)
*   **Proposed Changes:** Add `audioChapterSizesTable = 'audio_chapter_sizes'`, `acsColBookChapter = 'book_chapter'`, `acsColSizeBytes = 'size_bytes'`, `createAudioChapterSizesTable` (`CREATE TABLE IF NOT EXISTS audio_chapter_sizes (book_chapter INTEGER PRIMARY KEY, size_bytes INTEGER NOT NULL)`), and `insertAudioChapterSize`.

#### 5. `database_builder/lib/src/database_helper.dart` (Modify)

*   **Type / Scope:** SQLite Build Helper (`database_builder`)
*   **Proposed Changes:** Execute `Schema.createAudioChapterSizesTable` in `_createTables()`, prepare and close `_insertAudioChapterSizeStmt`, and add `void insertAudioChapterSize({required int bookChapter, required int sizeBytes})`.

#### 6. `database_builder/lib/src/audio_timings_table.dart` (Modify)

*   **Type / Scope:** Timings Ingestion & Validation (`database_builder`)
*   **Proposed Changes:** Change `createAudioTimingsTable` default `timingsDirPath` from `'audio_timings/souer'` to `'audio_timings/hays'` and update doc comments from Souer to Barry Hays. Retain all 9 validation rules unchanged.

#### 7. `database_builder/lib/src/audio_chapter_sizes_table.dart` (Create)

*   **Type / Scope:** Chapter Size Ingestion & Validation (`database_builder`)
*   **Proposed Changes:** Implement `createAudioChapterSizesTable(DatabaseHelper dbHelper, {String sizesFilePath = 'audio_timings/hays_sizes.tsv'})` and `parseAndValidateAudioChapterSizes(...)`. Parse the headerless TSV (ignoring trailing blank lines), validate 1,189-chapter parity against `bookIdToChapterCountMap`, zero duplicates, and `size_bytes > 0`, throw `AudioChapterSizesValidationException` on any violation, and insert all rows in a single transaction.

#### 8. `database_builder/lib/src/create_database.dart` (Modify)

*   **Type / Scope:** Database Build Entrypoint (`database_builder`)
*   **Proposed Changes:** Call `await createAudioChapterSizesTable(dbHelper)` immediately after `await createAudioTimingsTable(dbHelper)`.

#### 9. `database_builder/test/audio_timings_table_test.dart` (Modify)

*   **Type / Scope:** Unit Tests (`database_builder`)
*   **Proposed Changes:** Retain existing timing tests and add a verification test that seeds `bible` via `await createBsbTable(dbHelper)` and runs `parseAndValidateAudioTimings` against `audio_timings/hays`.

#### 10. `database_builder/test/audio_chapter_sizes_table_test.dart` (Create)

*   **Type / Scope:** Unit Tests (`database_builder`)
*   **Proposed Changes:** Test valid 1,189-row parsing, missing chapter violation, duplicate key violation, malformed line violation, and zero/negative byte rejection.

#### 11. `flutter_app/assets/database/database.db` (Modify)

*   **Type / Scope:** Bundled SQLite Database Asset (`flutter_app`)
*   **Proposed Changes:** Run `cd database_builder && dart run bin/main.dart` and copy `database_builder/database.db` to `flutter_app/assets/database/database.db`.

*   **Phase 1 Checkpoint:**
    *   Run `cd database_builder && dart test` (all timing and size tests pass).
    *   Run `cd database_builder && dart run bin/main.dart` (0 validation errors; `database.db` built and copied).

---

### Phase 2: App Database, Preferences, URL Resolver, Wake Lock, and Native Backup Exclusion

#### 12. `flutter_app/lib/infrastructure/database.dart` (Modify)

*   **Type / Scope:** App SQLite Helper (`flutter_app`)
*   **Proposed Changes:** Increment `_databaseVersion` from `32` to `33`. Add memoized `Future<Map<int, int>> getAudioChapterSizes()` querying `SELECT book_chapter, size_bytes FROM audio_chapter_sizes`. Clear `_audioChapterSizesCache = null` inside `setDatabaseForTesting(Database db)` alongside `_chapterWordsCache.clear()`.

#### 13. `flutter_app/lib/ui/settings/user_settings.dart` (Modify)

*   **Type / Scope:** Persistent Preferences (`flutter_app`)
*   **Proposed Changes:** Add `_audioNarratorVersionKey = 'audioNarratorVersion'` and `_hasSeenAudioDownloadNoticeKey = 'hasSeenAudioDownloadNotice'`, getters/setters (`audioNarratorVersion`, `hasSeenAudioDownloadNotice`, `setHasSeenAudioDownloadNotice(bool)`), and `Future<void> migrateAudioNarratorIfNeeded()`: when `audioNarratorVersion != 'hays'`, remove `_lastAudioBookIdKey`, `_lastAudioChapterKey`, and `_lastAudioPositionMsKey`, then store `'hays'`.

#### 14. `flutter_app/lib/infrastructure/audio/audio_url_resolver.dart` (Modify)

*   **Type / Scope:** Audio URL & Filename Resolver (`flutter_app`)
*   **Proposed Changes:** Update `defaultBaseUrl` to `'https://bsb.ethnos.dev/audio/hays/'`, replace local `bookIdToSouerPrefix` with `bookIdToAudioPrefix` imported from `package:database_builder/database_builder.dart`, and add `String getChapterFileName(int bookId, int chapter)` returning `'${prefix}_$paddedChapter.mp3'`.

#### 15. `flutter_app/lib/infrastructure/screen_wake_service.dart` (Modify)

*   **Type / Scope:** Wake Lock Service (`flutter_app`)
*   **Proposed Changes:** Replace `bool _isAwake` and legacy `enable()`/`disable()`/`setAwake(bool)` methods with `final Set<String> _leases = <String>{}`, `bool get isAwake => _leases.isNotEmpty`, `Future<void> acquire(String lease)`, and `Future<void> release(String lease)`. Chain async `WakelockPlus.enable()`/`disable()` calls on a single `Future<void> _pendingOp` field, re-evaluating `_leases.isNotEmpty` on each step so out-of-order unawaited calls cannot race.

#### 16. `flutter_app/lib/ui/text/text_screen.dart` (Modify)

*   **Type / Scope:** Reader Screen Wake Lock Integration (`flutter_app`)
*   **Proposed Changes:** Update `_updateWakelock(bool isVisible)` and `dispose()` to call `acquire('reader')` or `release('reader')` on `ScreenWakeService`.

#### 17. `flutter_app/ios/Runner/AppDelegate.swift` (Modify)

*   **Type / Scope:** Native iOS Platform Channel (`flutter_app/ios`)
*   **Proposed Changes:** Inside `didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge)`, register `FlutterMethodChannel(name: "dev.ethnos.bsb/audio_storage", binaryMessenger: engineBridge.applicationRegistrar.messenger())` handling `"excludeFromBackup"` with `path: String`: set `URLResourceValues.isExcludedFromBackup = true` on `URL(fileURLWithPath: path)`, return `result(nil)` on success, `FlutterError` on invalid arguments or `setResourceValues` failure, and `FlutterMethodNotImplemented` for unknown methods.

#### 18. `flutter_app/macos/Runner/MainFlutterWindow.swift` (Modify)

*   **Type / Scope:** Native macOS Platform Channel (`flutter_app/macos`)
*   **Proposed Changes:** After `RegisterGeneratedPlugins(registry: flutterViewController)`, register the `"dev.ethnos.bsb/audio_storage"` `FlutterMethodChannel` on `flutterViewController.engine.binaryMessenger` with identical `"excludeFromBackup"` handling and reply contract as iOS.

#### 19. `flutter_app/android/app/src/main/AndroidManifest.xml` (Modify)

*   **Type / Scope:** Native Android Manifest (`flutter_app/android`)
*   **Proposed Changes:** Add `android:fullBackupContent="@xml/backup_rules"` and `android:dataExtractionRules="@xml/data_extraction_rules"` to `<application>`.

#### 20. `flutter_app/android/app/src/main/res/xml/backup_rules.xml` (Create)

*   **Type / Scope:** Android Legacy Auto Backup Config (`flutter_app/android`)
*   **Proposed Changes:** Exclude the audio directory (`<full-backup-content><exclude domain="file" path="audio/"/></full-backup-content>`).

#### 21. `flutter_app/android/app/src/main/res/xml/data_extraction_rules.xml` (Create)

*   **Type / Scope:** Android API 31+ Backup & Transfer Config (`flutter_app/android`)
*   **Proposed Changes:** Exclude `<exclude domain="file" path="audio/"/>` inside both `<cloud-backup>` and `<device-transfer>`.

#### 22. `flutter_app/test/audio_url_resolver_test.dart` (Modify)

*   **Type / Scope:** Unit Tests (`flutter_app`)
*   **Proposed Changes:** Update URL assertions from `/audio/souer/` to `/audio/hays/`, and add unit tests for `bookIdToAudioPrefix` and `getChapterFileName`.

#### 23. `flutter_app/test/screen_wake_test.dart` (Modify)

*   **Type / Scope:** Unit Tests (`flutter_app`)
*   **Proposed Changes:** Migrate existing tests to `acquire('reader')`/`release('reader')` and add tests for overlapping `'reader'` + `'audio_download'` leases, release ordering, idempotent acquire/release, and serialized async calls.

*   **Phase 2 Checkpoint:**
    *   Run `cd flutter_app && flutter analyze && flutter test test/audio_url_resolver_test.dart test/screen_wake_test.dart`.

---

### Phase 3: Consolidated `AudioDownloadService` & Domain Models

#### 24. `flutter_app/lib/infrastructure/audio/audio_models.dart` (Modify)

*   **Type / Scope:** Audio Domain Models (`flutter_app`)
*   **Proposed Changes:** Add immutable models and helpers:
    *   `ChapterDownloadProgress({required int bookId, required int chapter, double? progress})`
    *   `BookDownloadProgress({required int bookId, required int completedInBatch, required int totalInBatch, required int currentChapter, double? currentChapterProgress})`
    *   `enum BookDownloadStatus { completed, cancelled, interrupted, insufficientStorage }`
    *   `BookDownloadResult({required BookDownloadStatus status, required int completedInBatch, required int totalInBatch, AudioDownloadErrorKind? errorKind})`
    *   `enum AudioDownloadErrorKind { offline, timeout, serverError, insufficientStorage, corruptResponse, cancelled }`
    *   `AudioDownloadException(AudioDownloadErrorKind kind, String message, {int? statusCode})`
    *   `AudioDeleteScope` with factories `.chapter(int bookId, int chapter)`, `.book(int bookId)`, `.all()` and `bool matches(int bookId, int chapter)`
    *   `AudioStorageSnapshot({required bool isInitialized, required Map<int, Map<int, int>> downloadedBytesByBook})` with getters `totalDownloadedBytes`, `totalDownloadedChapters`, `bookDownloadedBytes(int bookId)`, `bookDownloadedChapterCount(int bookId)`, `isChapterIndexed(int bookId, int chapter)`
    *   `AudioCancelToken` (`bool get isCancelled`, `void cancel()`, `void addListener(VoidCallback)`, `void removeListener(VoidCallback)`)
    *   `String formatAudioBytes(int bytes)`: decimal base-1000 units (`0 B` for 0, `< 1 KB` for 1–999 B, integer `KB` under 1 MB, 1 decimal `MB` under 10 MB e.g. `3.4 MB`, integer `MB` from 10 MB to 999 MB e.g. `168 MB`, 2 decimals `GB` at `>= 1 GB` e.g. `1.25 GB`).

#### 25. `flutter_app/lib/infrastructure/audio/audio_download_service.dart` (Create)

*   **Type / Scope:** Consolidated Storage, Indexing, HTTP Download, and Delete Facade (`flutter_app`)
*   **Proposed Changes:** Implement one public singleton `AudioDownloadService` accepting optional `AudioUrlResolver`, `Future<Directory> Function()? rootDirectoryProvider` (defaults to `getApplicationSupportDirectory`), `bool? isApplePlatform` (for Linux CI testing), and `UserSettings?` (to set `hasSeenAudioDownloadNotice = true` on manual downloads):
    *   **Path & Backup Exclusion:** Memoize `_ensureBaseDir()` creating `<ApplicationSupportDirectory>/audio/hays/` before invoking `MethodChannel('dev.ethnos.bsb/audio_storage').invokeMethod('excludeFromBackup', {'path': audioParentDir.path})` on Apple platforms (catching and ignoring `MissingPluginException` in tests). Preserve `<ApplicationSupportDirectory>/audio/` on `deleteAll()`.
    *   **Async Lookups & Lazy Index:** Provide `Future<bool> isDownloaded(int bookId, int chapter)` and `Future<File?> getLocalFile(int bookId, int chapter)` (awaiting only `_ensureBaseDir()` + `File.exists()` + `length() > 0`). Expose `ValueNotifier<AudioStorageSnapshot> storageNotifier` and memoized `Future<void> ensureIndexed()`: asynchronously lists `audio/hays/`, deletes `.part` files whose `(bookId, chapter)` is **not** in `_inFlight` and deletes 0-byte `.mp3` files, parses valid chapters via `RegExp(r'^BSB_(\d{2})_(\w{3})_(\d{3})\.mp3$')` (validated against `bookIdToChapterCountMap`), and merges scanned entries without overwriting newer incremental mutations.
    *   **HTTP Transfers (`dart:io` `HttpClient`):** Lazily create one `HttpClient` (`connectionTimeout = Duration(seconds: 15)`). In `downloadChapter(int bookId, int chapter, {AudioCancelToken? cancelToken, void Function(double? progress)? onProgress, bool isBackgroundPreDownload = false})`:
        *   Return existing file if `getLocalFile` succeeds.
        *   Coalesce concurrent calls via `_inFlight[(bookId, chapter)]`. Track interactive caller tokens separately so `isBackgroundPreDownload: true` never prevents an interactive caller's cancel from aborting the socket.
        *   Set `request.followRedirects = false`, validate HTTP `200`, validate `Content-Type` in `{audio/mpeg, audio/mp3, application/octet-stream}`, enforce 30s per-chunk `Stream.timeout`, enforce a 100 MB sanity cap on chunked transfers, write to `<filename>.part` via `IOSink`, explicitly `await sink.flush(); await sink.close();` (mapping OS error 28 / `ENOSPC` to `insufficientStorage`), verify `bytesWritten > 0` and `bytesWritten == contentLength` (when `contentLength > 0`), re-check cancellation immediately before `await partFile.rename(targetPath)`, update `storageNotifier`, and log lifecycle events via `dart:developer` `log(..., name: 'bsb.audio')`.
    *   **Pre-Download & Sequential Book Download:**
        *   `Future<void> preDownloadChapter(int bookId, int chapter)` calls `downloadChapter(..., isBackgroundPreDownload: true)` and catches/logs all errors.
        *   `Future<BookDownloadResult> downloadBook(int bookId, {required AudioCancelToken cancelToken, void Function(BookDownloadProgress)? onProgress})` builds the list of chapters in `1..chapterCount` that are not downloaded (`totalInBatch`), downloads each sequentially with 1 automatic retry after a 1-second delay on transient `offline`/`timeout`/`serverError` (honoring `cancelToken`), and stops immediately on cancel or `insufficientStorage`, retaining all completed `.mp3` files.
    *   **Coordinated Deletion (`Cancel -> Stop -> Delete`):** Expose `Future<void> Function(AudioDeleteScope scope)? onBeforeDelete`. In `deleteChapter`, `deleteBook`, and `deleteAll`: (1) force-cancel matching in-flight downloads and `await` its cleanup future, (2) `await onBeforeDelete?.call(scope)`, (3) delete matching `.mp3` and stray `.part` files inside `audio/hays/` (preserving `audio/`) and update `storageNotifier`.

#### 26. `flutter_app/test/audio_download_service_test.dart` (Create)

*   **Type / Scope:** Unit & Local `HttpServer` Integration Tests (`flutter_app`)
*   **Proposed Changes:** Start a local `dart:io` `HttpServer` pointed to by `AudioUrlResolver(baseUrl: ...)` and test: directory creation before `excludeFromBackup` `MethodChannel` call (with `isApplePlatform: true`), lazy `ensureIndexed()` sweeping orphaned `.part`/0-byte `.mp3` while skipping active `_inFlight` `.part` files, atomic `.part -> .mp3` writes, HTTP 404/500 rejection, redirect rejection (`302`), non-audio `Content-Type` rejection (`text/html`, `text/plain`, `application/json`), `Content-Length` truncation rejection, single-flight deduplication with ref-counted cancellation (confirming `preDownloadChapter` does not block interactive cancel), sequential `downloadBook` skipping existing chapters with 1 transient retry, cancel keeping completed chapters, mid-book interruption reporting `completedInBatch`/`totalInBatch`, and `Cancel -> Stop -> Delete` ordering (verifying cancelled download cannot resurrect file via `rename`).

*   **Phase 3 Checkpoint:**
    *   Run `cd flutter_app && flutter analyze && flutter test test/audio_download_service_test.dart`.

---

### Phase 4: Playback Handler, Playback Manager, DI Wiring, and Startup

#### 27. `flutter_app/lib/infrastructure/audio/audio_pre_download_scheduler.dart` (Create)

*   **Type / Scope:** Playback Pre-Download Helper (`flutter_app`)
*   **Proposed Changes:** Extract near-end pre-download decision logic from `BsbAudioHandler`: tracks `_triggeredGeneration`, exposes `void maybeSchedule({required int generation, required bool playing, required bool hasLoadedSource, required bool isLoopSeeking, required Duration position, required Duration? duration, required double speed, required int? bookId, required int? chapter, required AudioPlayContext playContext, required AudioRepeatBehavior repeatBehavior, required Reference? activeRange})`. Guards synchronously (`if (!playing || !hasLoadedSource || isLoopSeeking || duration == null || duration <= Duration.zero || speed <= 0 || generation == _triggeredGeneration) return;`), determines the next chapter (`getNextChapter` for `continueOn` or `(bookId, chapter + 1)` for intermediate chapters of a multi-chapter `range`), checks `(duration - position).inMilliseconds / speed <= 30000`, sets `_triggeredGeneration = generation` synchronously, and calls `unawaited(downloadService.preDownloadChapter(nextBook, nextChapter))`.

#### 28. `flutter_app/lib/infrastructure/audio/bsb_audio_handler.dart` (Modify)

*   **Type / Scope:** Audio Service Handler (`flutter_app`)
*   **Proposed Changes:**
    *   Accept optional `AudioDownloadService? downloadService` (falling back to `getIt<AudioDownloadService>()` if registered, or constructing a default instance when omitted).
    *   Add `BehaviorSubject<ChapterDownloadProgress?> _downloadProgressSubject`, `ValueStream<ChapterDownloadProgress?> get downloadProgressStream`, `bool _isDownloadingChapter = false`, `bool _isHoldingSessionForDownload = false`, `Duration _deferredStartPosition = Duration.zero`, `AudioCancelToken? _activeDownloadToken`, and `void Function(Object error)? onAutoAdvanceError`.
    *   Add `bool isScopeActive(AudioDeleteScope scope)` checking both `(_currentBookId, _currentChapter)` and `_pendingPauseTarget` (during cross-chapter verse-pause).
    *   Update `_broadcastState()` so when `_isDownloadingChapter` is true, `processingState` stays `AudioProcessingState.loading` and `playing` is `false` (preventing `_player.pause()` or player events from overwriting loading mid-download).
    *   Replace `_startSilenceAudio()`'s `if (!_isInVersePause) return;` with a single `_syncSilenceAudio()` helper running silence whenever `_isInVersePause || _isHoldingSessionForDownload`, and stopping silence when neither flag is true (clearing `_isHoldingSessionForDownload` in `finally`, `pause()`, `stop()`, `dispose()`, and audio interruptions). In `_enterVersePause()`, call `await _syncSilenceAudio()` *before* `_prepareChapterInPlayer()` for cross-chapter transitions.
    *   Update `_prepareChapterInPlayer(..., {bool holdSessionDuringDownload = false})`: abort any prior `_activeDownloadToken`, pause `_player`, check `await downloadService.isDownloaded(bookId, chapter)`; only when not downloaded set `_isDownloadingChapter = true`, emit `ChapterDownloadProgress(bookId, chapter, null)`, enable `_isHoldingSessionForDownload` if `holdSessionDuringDownload`, and await `downloadChapter(...)`; load `AudioSource.file(file.path)` (no `PlayerException` auto-delete/retry); clear `_isDownloadingChapter`, `_isHoldingSessionForDownload`, and `_downloadProgressSubject` in `finally`.
    *   Update `navigateToChapter` when `wasPlaying == false` and the chapter is not downloaded: call `await _player.stop()`, load timings and update `_currentBookId`, `_currentChapter`, `mediaItem`, and `_currentVerseSubject`, set `_hasLoadedSource = false`, store `_deferredStartPosition` (from `targetVerse` if provided, else `Duration.zero`), and broadcast `AudioProcessingState.idle`. Guard `seek()`, `skipToNextVerse()`, and `skipToPreviousVerse()` with `if (!_hasLoadedSource) return;`. In `BsbAudioHandler.play()`, if `!_hasLoadedSource && _currentBookId != null && _currentChapter != null`, invoke `playChapter(_currentBookId!, _currentChapter!, initialPosition: _deferredStartPosition)` so OS lock-screen Play downloads and plays the cued chapter.
    *   Invoke `AudioPreDownloadScheduler.maybeSchedule(...)` near the top of `_onPositionUpdated` (before timing-dependent early returns).
    *   Wrap all four cross-chapter auto-advance paths (`_advanceOrPauseToNextChapter`, `_handleAudioCompleted` Range, `_onVerseEnded` Range, and cross-chapter `_enterVersePause`) to pass `holdSessionDuringDownload: true`, catch non-cancelled errors, call `onAutoAdvanceError?.call(e)`, and stop cleanly.

#### 29. `flutter_app/lib/infrastructure/audio/audio_playback_manager.dart` (Modify)

*   **Type / Scope:** Audio Playback Facade (`flutter_app`)
*   **Proposed Changes:**
    *   Accept optional `AudioDownloadService? downloadService` (falling back to `getIt<AudioDownloadService>()` if registered).
    *   Wire `downloadService.onBeforeDelete` to check `audioHandler.isScopeActive(scope)` and `await closePlayer()` when true.
    *   Expose `Future<bool> Function()? confirmFirstDownload` and `ValueNotifier<ChapterDownloadProgress?> downloadProgressNotifier` (bridged from `audioHandler.downloadProgressStream`).
    *   Implement `_ensureFirstDownloadConfirmed(int bookId, int chapter)` with a `_pendingConfirmation` re-entrancy guard: if `await downloadService.isDownloaded(bookId, chapter)` is false and `!userSettings.hasSeenAudioDownloadNotice`, await `confirmFirstDownload?.call() ?? true`; persist `setHasSeenAudioDownloadNotice(true)` only on `true`. Run this check *before* mutating `isPlayerVisible`, `audioTabIdNotifier`, `activeRange`, or `playContext` in `playOrToggleChapter`, `playFromVerse`, `playSelection`, `setPlayContext(AudioPlayContext.range)` (when jumping to the start of a passage whose starting chapter is not downloaded), and `play()` (when `!audioHandler.hasLoadedSource` after a deferred paused swipe, preserving the handler's `_deferredStartPosition`).
    *   Guard `_saveCurrentState()` with `if (!audioHandler.hasLoadedSource) return;`.
    *   Wrap `play()`, `skipToNextVerse()`, and `skipToPreviousVerse()` plus the existing 5 playback entry points with a shared `formatAudioError(Object error)` mapper:
        *   `AudioDownloadErrorKind.cancelled` -> suppress snackbar and skip `_clearPlayerUiState()` (so superseding chapter switches keep the player bar visible).
        *   `offline` / `timeout` -> `'Unable to download audio. Check your internet connection (downloaded chapters still play offline).'`
        *   `insufficientStorage` -> `'Not enough storage space to download audio. Free up space or delete chapters in Settings -> Audio Downloads.'`
        *   `serverError` / `corruptResponse` / other -> `'Unable to download audio. Please try again.'`
    *   Forward `audioHandler.onAutoAdvanceError` through `formatAudioError` to `playbackErrorNotifier`.
    *   In `dispose()`, cancel `_downloadProgressSub`, dispose `downloadProgressNotifier`, and clear `downloadService?.onBeforeDelete`.

#### 30. `flutter_app/lib/infrastructure/service_locator.dart` (Modify)

*   **Type / Scope:** Dependency Injection (`flutter_app`)
*   **Proposed Changes:** Register `AudioDownloadService` as a lazy singleton in `setupServiceLocator()`. In `initAudioService()`, pass `getIt<AudioDownloadService>()` into `BsbAudioHandler` and `AudioPlaybackManager` on both the primary `AudioService.init` path and the `catch` fallback path (which creates a standalone `BsbAudioHandler` when platform media-service initialization fails).

#### 31. `flutter_app/lib/main.dart` (Modify)

*   **Type / Scope:** App Startup (`flutter_app`)
*   **Proposed Changes:** Call `await getIt<UserSettings>().migrateAudioNarratorIfNeeded()` immediately after `await getIt<UserSettings>().init()`. Do not run any audio directory scan during startup.

#### 32. `flutter_app/test/audio_playback_manager_test.dart` (Modify)

*   **Type / Scope:** Playback Unit Tests (`flutter_app`)
*   **Proposed Changes:** Update all three `BsbAudioHandler` construction sites (`setUp()`, line 581 OS-mirror test, line 887 interruption test) to inject a fake `AudioDownloadService`. Add tests covering: blocking first-play confirmation (`Cancel` vs. `Download & Play`, re-entrancy guard, no pre-confirmation state mutation), paused chapter swipe stopping `_player` and preserving `targetVerse` for both app and lock-screen `play()`, `_saveCurrentState()` skipped while `!hasLoadedSource`, rapid active-swipe download cancellation keeping player visible, near-end pre-download (chapters `< 30s` and `> 30s`, `Continue after` and multi-chapter `Range`, empty timings), download keepalive silence across auto-advance and cross-chapter verse-pause, `isScopeActive` delete-while-playing and delete-during-verse-pause reset, typed error messages (including cancel suppression), and Souer -> Hays `lastAudioPositionMs` migration reset.

*   **Phase 4 Checkpoint:**
    *   Run `cd flutter_app && flutter analyze && flutter test test/audio_playback_manager_test.dart`.

---

### Phase 5: Player UI, Settings `Audio Downloads`, Help Copy, and Widget Tests

#### 33. `flutter_app/lib/ui/home/home.dart` (Modify)

*   **Type / Scope:** Root Audio UI Wiring (`flutter_app`)
*   **Proposed Changes:** Remove the redundant pre-call `audioManager?.audioTabIdNotifier.value = activeTab.id` assignment before `playOrToggleChapter` so tab binding occurs only after confirmation passes. In `_attachAudioManager` (and cleanup in `dispose`), wire `manager.confirmFirstDownload` to display a non-dismissible `AlertDialog` (`barrierDismissible: false`) titled `"Download Audio"` stating that chapters are downloaded to the device for offline listening and can be managed in `Settings -> Audio Downloads`, with `Cancel` (`false`) and `Download & Play` (`true`) actions.

#### 34. `flutter_app/lib/ui/audio/audio_download_progress_indicator.dart` (Create)

*   **Type / Scope:** Shared Player Download Progress Widget (`flutter_app`)
*   **Proposed Changes:** Create `AudioDownloadProgressIndicator` accepting `double? progress`, `double indicatorSize`, `double strokeWidth`, `double fontSize`, `Color color`, and optional `Color? backgroundColor`. Clamp `progress` to `0.0..1.0` when non-null; render a `Stack(alignment: Alignment.center)` with `CircularProgressIndicator(value: clamped)` and centered `Text('${(clamped * 100).round()}%')` (omitting text when `progress == null`).

#### 35. `flutter_app/lib/ui/audio/audio_player_bottom_bar.dart` (Modify)

*   **Type / Scope:** Mini Player Bar UI (`flutter_app`)
*   **Proposed Changes:** Wrap the play/pause `IconButton` and loading/downloading indicator in a fixed `SizedBox(width: 40, height: 40)`, setting `padding: EdgeInsets.zero`, `constraints: const BoxConstraints.tightFor(width: 40, height: 40)`, and `tapTargetSize: MaterialTapTargetSize.shrinkWrap` on the `IconButton` so Material 3's default 48x48 tap target does not cause an 8px layout shift. Listen to `manager.downloadProgressNotifier`: while downloading, render `AudioDownloadProgressIndicator(indicatorSize: 30, strokeWidth: 2.5, fontSize: 9, ...)` inside the 40x40 slot.

#### 36. `flutter_app/lib/ui/audio/audio_player_modal_sheet.dart` (Modify)

*   **Type / Scope:** Expanded Player Sheet UI (`flutter_app`)
*   **Proposed Changes:** Listen to `manager.downloadProgressNotifier` inside the existing 64x64 circular primary play/pause button. Disable `onTap` whenever `isLoading || downloadProgress != null`, and render `AudioDownloadProgressIndicator(indicatorSize: 44, strokeWidth: 3, fontSize: 12, color: colorScheme.onPrimary)` inside that 64x64 circle without layout shift.

#### 37. `flutter_app/lib/ui/settings/settings_page.dart` (Modify)

*   **Type / Scope:** Settings Screen (`flutter_app`)
*   **Proposed Changes:** Insert an `Audio` section between `Bible Text` and `Backup` (guarded by `getIt.isRegistered<AudioDownloadService>()`). Trigger `unawaited(downloadService.ensureIndexed())` in `initState`. Render an `"Audio Downloads"` `ListTile` listening to `downloadService.storageNotifier`: omit the subtitle while `!snapshot.isInitialized`, display `'No audio downloaded'` when 0 bytes, or display `'${formatAudioBytes(total)} downloaded'` when `> 0`; tapping pushes `AudioManagerPage`.

#### 38. `flutter_app/lib/ui/settings/audio/audio_manager_page.dart` (Create)

*   **Type / Scope:** Settings Audio Downloads Main Screen (`flutter_app`)
*   **Proposed Changes:** AppBar title `'Audio Downloads'`. Call `ensureIndexed()` and load bundled chapter sizes via `DatabaseHelper.getAudioChapterSizes()`. Render a header displaying `'Audio narrated by Barry Hays'`, `'${formatAudioBytes(total)} used'`, and a `'Delete All'` button (disabled at 0 bytes; opens confirmation dialog `'Delete all downloaded audio (${formatAudioBytes(total)})?'` with `Cancel` / `Delete` buttons and no active-playback warning text). Render a 66-book `ListView.builder` (using `bookIdToBookNameMap` and `bookIdToChapterCountMap`) with 3-state subtitles:
    *   Not downloaded: `'0 / N chapters · ${formatAudioBytes(bundledBookBytes)}'` (trailing Download button).
    *   Partially downloaded: `'K / N chapters · ${formatAudioBytes(diskBookBytes)} used'` (trailing Download Remaining + Delete Book buttons).
    *   Fully downloaded: `'N / N chapters · ${formatAudioBytes(diskBookBytes)}'` (trailing Delete Book button).
    Whole-book delete opens `'Delete $bookName (${formatAudioBytes(diskBookBytes)})?'` with `Cancel` / `Delete` buttons and no active-playback warning text. Tapping a book pushes `BookAudioPage(bookId)`.

#### 39. `flutter_app/lib/ui/settings/audio/book_audio_page.dart` (Create)

*   **Type / Scope:** Per-Book Chapter Downloads Screen (`flutter_app`)
*   **Proposed Changes:** AppBar title `bookIdToBookNameMap[bookId]`. Render chapters `1..N` with titles from `AudioUrlResolver.getChapterTitle(bookId, chapter)` (e.g., `'Psalm 1'`), showing actual disk size when downloaded or bundled size when not downloaded, a single-chapter Download button (opens `AudioDownloadDialog`), and a single-chapter Delete button (executes immediately with no confirmation dialog).

#### 40. `flutter_app/lib/ui/settings/audio/audio_download_dialog.dart` (Create)

*   **Type / Scope:** Foreground Download Progress Modal (`flutter_app`)
*   **Proposed Changes:** Render a non-dismissible `AlertDialog` wrapped in `PopScope(canPop: false)` (`barrierDismissible: false`). Acquire `'audio_download'` on `ScreenWakeService` when starting a download attempt and release it immediately in `finally` (and `dispose()`) whenever an attempt completes, cancels, or enters an error state; re-acquire if the user taps `Retry` / `Retry Remaining`. Auto-pop the dialog when `status == BookDownloadStatus.completed`. For book downloads, show `'Chapter ${completedInBatch + 1} of $totalInBatch'` (counting remaining chapters in the current batch), overall linear progress `(completedInBatch + (currentChapterProgress ?? 0.0)) / totalInBatch`, `'Keep app open while downloading'`, and `Cancel`. On interruption, stay open showing `'Downloaded $completedInBatch of $totalInBatch chapters — connection interrupted'` with `Retry Remaining` + `Close` (for books) or `'Download interrupted'` with `Retry` + `Close` (for single chapters); on `insufficientStorage`, show `'Not enough storage space'` with `Close`.

#### 41. `flutter_app/lib/ui/help.dart` (Modify)

*   **Type / Scope:** In-App Help Copy (`flutter_app`)
*   **Proposed Changes:** Update the `'Audio playback'` card to note that chapters download locally for offline listening and can be managed in `Settings -> Audio Downloads`, and align the existing `'pause-before-verse'` phrase to `'Pause After Verse'`.

#### 42. `docs/designs/audio_verse_timings.md` (Modify)

*   **Type / Scope:** Design Documentation (`docs`)
*   **Proposed Changes:** Add a one-line status note at the top noting that Barry Hays timings replaced Bob Souer in DB v33 (referencing `docs/designs/barry_hays_audio_downloads.md`).

#### 43. `flutter_app/test/audio_player_ui_test.dart` (Modify)

*   **Type / Scope:** Player Widget Tests (`flutter_app`)
*   **Proposed Changes:** Update `FakeAudioPlaybackManager` to implement `downloadProgressNotifier`, `confirmFirstDownload`, and `downloadService` (disposing `downloadProgressNotifier`). Add tests verifying fixed-size `AudioDownloadProgressIndicator` rendering `%` in both `AudioPlayerBottomBar` (40x40) and `AudioPlayerModalSheet` (64x64) without layout shift, disabled Play tap in modal sheet while downloading, and Close button cancelling an active download.

#### 44. `flutter_app/test/settings_page_test.dart` (Modify)

*   **Type / Scope:** Settings Widget Tests (`flutter_app`)
*   **Proposed Changes:** Verify `SettingsPage` renders without error when `AudioDownloadService` is unregistered and renders the `Audio` section / `Audio Downloads` tile with omitted subtitle before indexing, `'No audio downloaded'` at 0 bytes, and formatted storage size when chapters exist.

#### 45. `flutter_app/test/audio_manager_page_test.dart` (Create)

*   **Type / Scope:** Audio Downloads Widget Tests (`flutter_app`)
*   **Proposed Changes:** Test `'Audio narrated by Barry Hays'` credit, 3 book states, single-chapter immediate delete vs. book/`Delete All` confirmation dialogs (asserting freed size text, `Cancel`/`Delete` buttons, and absence of active-playback warning text), and `AudioDownloadDialog` auto-pop on completion, cancel keeping finished chapters, wake-lock release on idle error, and `Retry Remaining` / single-chapter `Retry` flows.

*   **Phase 5 Checkpoint:**
    *   Run `cd flutter_app && flutter analyze` (zero errors or warnings).
    *   Run `cd flutter_app && flutter test` (all unit, `HttpServer`, and widget tests pass with no external network access).

### Verification Plan

*   **Automated Gates:** All Phase 0–5 checkpoints pass (`dart test`, `dart run bin/main.dart`, `flutter analyze`, `flutter test`).
*   **Manual Platform Verification Checklist (Android, iOS, macOS):**
    1.  **Upgrade migration:** Install over a previous Souer build with a saved `lastAudioPositionMs`. Launch the app, verify `database.db` upgrades to v33, verify saved resume position resets to 0:00 once, and verify Genesis 1 plays Barry Hays audio with verse highlighting advancing in sync with spoken verses.
    2.  **First-play confirmation and player progress:** Tap Play on a chapter that is not downloaded. Verify `Cancel` initiates zero downloads, leaves `hasSeenAudioDownloadNotice` false, and keeps the player bar closed. Tap `Download & Play`. Verify the circular `%` progress indicator occupies the play/pause button slot without layout shift in both the bottom bar and expanded sheet. Tap Close mid-download and verify the request aborts, `.part` is removed, the player closes, and no error snackbar appears.
    3.  **Offline replay and paused swipe:** Enable Airplane Mode. Verify a downloaded chapter plays with zero network requests. Pause playback and swipe across 5 chapters that are not downloaded. Verify zero downloads start, the scrubber resets to 0:00, and no error snackbar appears until Play is tapped.
    4.  **Continuous pre-download and lock screen:** Play a short chapter (`< 30s`, Psalm 117) and a chapter longer than 30s (e.g., Genesis 1) in `Continue after` mode with the screen locked on iOS and Android. Verify chapter N+1 pre-downloads and starts playback after chapter N ends without dropping the lock-screen audio session.
    5.  **Audio Downloads and delete reset:** Download a multi-chapter book in `Settings -> Audio Downloads`. Verify the screen stays awake during transfer, cancelling retains completed chapters and releases the wake lock, dropping network shows `Retry Remaining` and releases the wake lock, deleting a single chapter skips confirmation, deleting a book or tapping `Delete All` shows a freed-size confirmation dialog (without active-playback warning text), and deleting the active chapter stops and resets the player.
    6.  **Backup exclusion verification:**
        *   **iOS/macOS:** Confirm `NSURLIsExcludedFromBackupKey == true` on `<ApplicationSupportDirectory>/audio` (e.g., `xattr -p com.apple.metadata:com_apple_backup_excludeItem` on macOS and iOS Simulator container), including after `Delete All`.
        *   **Android:** Verify `backup_rules.xml` and `data_extraction_rules.xml` are linked in the built manifest and exclude `audio/` via `adb shell bmgr backupnow dev.ethnos.bsb`.

--------------------------------------------------------------------------------

<!-- Provenance: Indicates initial structural drafting via EGM. -->

*Drafted with EGM*
