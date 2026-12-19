# Berean Standard Bible (BSB) — Phase 1 Triage Guide (Tradeoffs & Recommendations)

Companion to [phase1_audit_report.md](phase1_audit_report.md). Summarizes the issue, engineering tradeoffs, and recommendation for each of the **4 key triage decisions** and all **60 audit findings (`AUD-01`–`AUD-60`)**.

---

## Part 1: The 4 Key Triage Decisions

### Q1. Overall Scope (P0–P3 & Workstreams W1–W8)
- **Issue:** We found 60 real issues ranging from silent data loss (`AUD-01`, `AUD-03`) to architectural refactoring (`AUD-53`) and polish (`AUD-56`–`AUD-60`). Implementing everything at once creates a large queue of PRs.
- **Tradeoffs:**
  - *All P0–P2 (+ targeted P3):* Maximizes app quality and prevents recurring regressions, but requires ~7–8 PR cycles.
  - *P0–P1 only:* Faster to ship, but leaves real accessibility gaps (`AUD-45`), reading-plan/annotation edge cases (`AUD-34`–`AUD-42`), and test blind spots (`AUD-55`) that will cause regressions later.
- **Recommendation:** **Approve W1–W7 (all P0–P2 + low-effort P3 items that touch the same files as P0–P2 fixes), and defer W8 (`AUD-53`).** Grouping P3 cleanup into the same file touches costs almost nothing; pure structural refactors can wait.

### Q2. `database.db` Rebuild & Schema Bump (`v38` → `v39`) in W5 + W7
- **Issue:** Several findings live inside `database.db`: fixing BDB HTML/invalid refs & Abbott-Smith OSIS refs (`AUD-21`), recovering missing Strong's mappings (`AUD-19`), adding `lemma_norm` for 1,200 broken Hebrew `lex:` cross-links (`AUD-20`), fixing 2 BSB typos (`AUD-60`), and shrinking `database.db` from **64.2 MB** by ~12–25 MB (`AUD-33`).
- **Tradeoffs:**
  - *Bundling all DB changes into ONE `v38 → v39` bump:* Users only pay the one-time DB copy cost once on upgrade.
  - *Quick-win compression (~12–13 MB saved) vs. `WITHOUT ROWID` `interlinear` (~6–10 MB extra saved):* Zlib-compressing `lexicon_entry` (which `flutter_app` **already** decodes!), running FTS4 `'optimize'`, dropping `AUTOINCREMENT`, and `VACUUM`/`ANALYZE` requires **zero query rewrites** in `flutter_app` (low risk, huge gain). Converting `interlinear` to `WITHOUT ROWID` requires changing its primary key and rewriting 3 SQLite queries + tests (medium risk, moderate extra gain).
- **Recommendation:** **Do ONE coordinated `v38 → v39` DB rebuild covering W5 data fixes (`AUD-19`–`AUD-21`, `AUD-60`) + W7 quick-win compression (`~12–13 MB` saved) + build pipeline hardening (`AUD-54`), and skip/defer the `WITHOUT ROWID` `interlinear` rewrite** unless app bundle size is an urgent constraint.

### Q3. Architecture Refactoring (`W8` / `AUD-53`)
- **Issue:** `flutter_app` depends directly on `database_builder` (pulling `sqlite3` native hooks and `xml` into the app), `ChapterText` is 1,955 LOC, Hebrew/Greek word-detail cards are copy-pasted 3 times, ~400 LOC of dead code sits in `theme.dart`/tabs, and 9.3 MB of archived Hays/Souer timing files sit in `database_builder`.
- **Tradeoffs:**
  - *Doing W8 now:* Cleaner package boundaries and smaller files, but touches dozens of files, creates merge-conflict friction with W1–W7, and fixes zero user-facing bugs. Also, Hays/Souer timing TSVs were intentionally kept archived in [single_file_opus_audio.md](../designs/single_file_opus_audio.md).
  - *Deferring W8 (while doing small local cleanups):* Zero conflict risk with bug fixes; keeps PRs small per `CONTRIBUTING.md`.
- **Recommendation:** **Defer full W8 (`bsb_core` extraction & `ChapterText` split) to a separate post-v2.10.0 milestone.** Keep the archived Hays/Souer files if you still want them in-tree (git history preserves them if you'd rather prune). Only do small zero-risk dead-code pruning where W1–W7 already edit those files.

### Q4. Release Sequencing for Unpublished `v2.10.0`
- **Issue:** `v2.10.0` is unpublished on `master` and introduces dual-voice Opus audio, USFM v5.24, and search updates—several of our P0/P1 findings are direct regressions in `v2.10.0` (`AUD-05`–`AUD-08`, `AUD-23`, `AUD-24`) or severe pre-existing data-loss/backup bugs (`AUD-01`–`AUD-04`).
- **Tradeoffs:**
  - *Holding `v2.10.0` for all 8 workstreams:* Delays shipping the big Opus audio release by weeks.
  - *Two-wave execution:* Ship **Wave 1 (v2.10.0 Blockers: W1 + W2 + critical W3/W4 fixes)** before releasing `v2.10.0`, then ship **Wave 2 (v2.10.1 / v2.11.0: remaining W3, W4, W5, W6, W7)** cleanly without rushing.
- **Recommendation:** **Adopt a Two-Wave roadmap in the Phase 2 master overview**—clearly tagging Wave 1 (`v2.10.0` blockers) vs. Wave 2 (`v2.10.1`/`v2.11.0` follow-ups).

---

## Part 2: Item-by-Item Breakdown (`AUD-01` – `AUD-60`)

### W1 — Startup, DB Resilience & Platform Backup

- **`AUD-02` [P0] Non-atomic 64 MB `database.db` RAM copy & unrecovered corruption crash**
  - **Issue:** `rootBundle.load()` pulls the entire 64 MB DB into RAM and writes directly to `database.db`; an interrupted install/upgrade leaves a corrupt file that crashes `main()` permanently before `runApp()`.
  - **Tradeoffs:** Streaming to `database.db.tmp` + atomic `rename()` temporarily requires ~2× DB disk space during an upgrade (mitigated by shrinking the DB via `AUD-33` and deleting old DB first only if low-space fallback is needed), vs. permanent app bricking today.
  - **Recommendation:** **Include (Wave 1 — v2.10.0 Blocker).**

- **`AUD-03` [P0] 64 MB `database.db` not excluded from Android Auto Backup or iOS iCloud Backup**
  - **Issue:** Android Auto Backup has a hard 25 MB quota, so backing up the 64 MB read-only `database.db` silently aborts backup of users' `user_annotations.db` and `SharedPreferences`. On iOS, backing up static bundled assets violates App Store Guideline 2.23.
  - **Tradeoffs:** Virtually zero downside; just ensure XML rules exclude `database.db*` while leaving `user_annotations.db` included.
  - **Recommendation:** **Include (Wave 1 — v2.10.0 Blocker).**

- **`AUD-04` [P0] Unvalidated persisted tab JSON crashes `HomePage` on startup**
  - **Issue:** Corrupt/malformed tab JSON (null/out-of-range `bookId`/`chapter`) crashes `HomePage` on `activeTab.bookId!` every launch.
  - **Tradeoffs:** Dropping invalid entries could hide a bug during development unless logged via `debugPrint`; trivial code (~15 LOC).
  - **Recommendation:** **Include (Wave 1 — v2.10.0 Blocker).**

- **`AUD-32` (Startup half) [P1] Cold-start opens `database.db` twice & runs 7 serial `await`s before `runApp()`**
  - **Issue:** Every launch opens `database.db`, checks `user_version`, closes it, re-opens it, and awaits 7 independent services serially before first frame.
  - **Tradeoffs:** Parallelizing with `Future.wait` requires verifying exact init dependencies (e.g., `UserSettings` before `AppState`/`TabManager`/`migrateAudioNarratorIfNeeded`); single-open DB check is completely safe and drops redundant I/O.
  - **Recommendation:** **Include (Wave 1 or 2 — clean quick win in W1).**

- **`AUD-50` (Shell half) [P2] `DeepLinkHandler` dispose race & `TabManager` `_isAddingTab` / `_saveToPrefs` bugs**
  - **Issue:** `DeepLinkHandler` leaks subscription if disposed during `getInitialLink()` and omits `onError`; `TabManager.openTabOrReuse()` leaves `_isAddingTab = true`; `_saveToPrefs()` can drop the active duplicate tab or write out of order.
  - **Tradeoffs:** Very small, surgical fixes; negligible risk.
  - **Recommendation:** **Include (Wave 2 — in W1).**

- **`AUD-58` (Platform half) [P3] `Info.plist` export compliance, Android `<queries>` / multi-dot `.bsbplaylist` `pathPattern`, R8 `keep.xml`**
  - **Issue:** Missing `ITSAppUsesNonExemptEncryption = false` adds manual App Store prompts; Android's `.*\\.bsbplaylist` fails on dotted filenames (`my.study.bsbplaylist`); duplicate `<queries>` blocks; `res/raw/keep.xml` exists without explicit R8 config in `build.gradle.kts`.
  - **Tradeoffs:** Enabling R8 minification (`isMinifyEnabled = true`) can break reflection/plugins if not tested on a real Android release APK—better to just clean up `Info.plist`, `<queries>`, and `pathPattern`/`pathSuffix`, and leave R8 opt-in unless tested on a release build.
  - **Recommendation:** **Include `Info.plist` + `AndroidManifest.xml` fixes (Wave 1); defer enabling R8 unless release-tested.**

---

### W2 — Audio v2.10.0 Stability & Voice Switching

- **`AUD-05` [P1] `AudioVoicePicker` disposes `playingVoiceNotifier` during route exit transition**
  - **Issue:** `showFirstPlayVoiceDialog` and `showVoicePickerSheet` dispose their owned `AudioVoicePreviewPlayer` in `finally` immediately on `Navigator.pop()`, while the dialog/sheet is still animating out—throwing `ValueNotifier used after being disposed` on every production dismissal.
  - **Tradeoffs:** Moving player disposal into the dialog/sheet `State.dispose()` is tiny and clean; zero downside.
  - **Recommendation:** **Include (Wave 1 — v2.10.0 Blocker).**

- **`AUD-06` [P1] Superseded download permanently wedges `_isDownloadingChapter` & ignores pause/interruptions**
  - **Issue:** Navigating to a paused uncached chapter while another chapter is downloading leaves `_isDownloadingChapter == true` forever (Play stops working until closing the player); tapping Pause, unplugging headphones, or getting a phone call during download still blasts audio when the download finishes.
  - **Tradeoffs:** Touches `BsbAudioHandler`'s central load state machine; needs careful unit tests for generation handoff, but directly prevents a stuck player.
  - **Recommendation:** **Include (Wave 1 — v2.10.0 Blocker).**

- **`AUD-07` [P1] `AudioDownloadService` coalesces onto already-aborted entries & cannot abort HTTP connect/headers**
  - **Issue:** Re-requesting a chapter right after cancelling attaches to the dying entry and silently fails with `cancelled`; deleting/cancelling during a hung connection blocks up to 45s because `onAbort` is wired after `request.close()`.
  - **Tradeoffs:** Moderate concurrency logic in `_performDownload`/`downloadChapter`, easily verified with fake HTTP client tests.
  - **Recommendation:** **Include (Wave 1 — v2.10.0 Blocker).**

- **`AUD-08` [P1] Voice switching regressions (preview breaks CUJ 3 resume, mid-download/paused-swipe desync, unscoped resume ms)**
  - **Issue:** Previewing a voice pauses main audio so selecting it doesn't resume; switching mid-download plays the old voice under the new label; switching while closed resumes at the old voice's ms offset (~14% off between Female and Male).
  - **Tradeoffs:** Storing `lastAudioVerse` (alongside `lastAudioVoice` and `lastAudioPositionMs`) adds 2 tiny prefs keys and makes cross-voice resume jump cleanly to the exact verse instead of resetting to v1.
  - **Recommendation:** **Include (Wave 1 — v2.10.0 Blocker).**

- **`AUD-43` [P2] Unhandled async `IOSink.done` (`ENOSPC`) & unhandled offline lock-screen `play()`/`skipToNext()`**
  - **Issue:** Running out of disk space mid-download triggers an uncaught async zone error instead of `insufficientStorage`; pressing Play/Next on headphones/lock-screen while offline throws an unhandled exception to `audio_service`.
  - **Tradeoffs:** Small, localized error-handling improvements; zero downside.
  - **Recommendation:** **Include (Wave 1 — low-effort reliability win in W2).**

- **`AUD-44` [P2] `positionDataStream` recreates `Rx.combineLatest3` on every access & triggers 5 Hz full control-row rebuilds**
  - **Issue:** Every `build()` (including every scrub drag) tears down/recreates 6 Rx subscriptions; all transport buttons rebuild 5×/sec just for prev/next booleans.
  - **Tradeoffs:** Caching a broadcast/replay stream requires ensuring clean disposal in `AudioPlaybackManager.dispose()`, otherwise straightforward perf win.
  - **Recommendation:** **Include (Wave 2 — or Wave 1 if convenient in W2).**

- **`AUD-55` (Audio tests) [P2] Zero tests for `AudioVoicePreviewPlayer`, `downloadBook`, coalescing, `ownsPlayer`, or voice UI**
  - **Issue:** Blind spots directly hid `AUD-05`, `AUD-06`, and `AUD-07`.
  - **Tradeoffs:** Test-only code; slows CI by <2 seconds while protecting the newest subsystem.
  - **Recommendation:** **Include (Wave 1 alongside W2 fixes).**

- **`AUD-56` [P3] Audio polish (`ogg_opus_to_caf` 0-frame/`outputGain`, dead notice flag, error dialog title, 0 B flash, Android notification icon, paused-scroll tree walk)**
  - **Issue:** Six small audio rough edges: 0-valid-frame Ogg accepted silently; unused `hasSeenAudioDownloadNotice` coupling; `dispose()` leaves 4 callbacks attached; error dialog keeps "Downloading" title; `AudioManagerPage` flashes `0 B`; Android status-bar icon is a solid white silhouette (`mipmap/ic_launcher`); manual scroll walks render tree every frame while audio auto-scroll is paused.
  - **Tradeoffs:** Creating a monochrome Android notification vector icon needs a quick visual check on Android; the rest are tiny 5–15 line cleanups.
  - **Recommendation:** **Include all except defer Android notification icon if you prefer to design the icon manually.**

---

### W3 — Annotations, Playlists & Reading Plans Integrity

- **`AUD-01` [P0] `PlaylistService.duplicatePlaylist` empties the original playlist in SQLite**
  - **Issue:** `i.copyWith(id: null)` keeps original item UUIDs; `ConflictAlgorithm.replace` steals every item from the original playlist into the copy.
  - **Tradeoffs:** One-line fix (`const Uuid().v4()`) + real SQLite test; zero downside.
  - **Recommendation:** **Include (Wave 1 — v2.10.0 Blocker).**

- **`AUD-09` [P1] Importing a shared playlist overwrites existing playlists & steals matching item IDs**
  - **Issue:** Re-importing a shared playlist overwrites local edits; crafted item IDs overwrite items in unrelated playlists.
  - **Tradeoffs:** Always regenerating fresh UUIDs on import means re-importing an updated version of a friend's playlist creates a second copy rather than updating in place (much safer than silent overwrites; an optional Replace vs. Copy prompt can be added later if desired).
  - **Recommendation:** **Include — always regenerate fresh playlist & item UUIDs on import (Wave 1).**

- **`AUD-10` [P1] `PassageTrimDialog` word IDs desync on footnote-adjacent punctuation**
  - **Issue:** Dialog renders footnote-stripped lines while extracting word IDs from unstripped lines, shifting word IDs whenever a footnote touches punctuation (e.g., Mark 12:11).
  - **Tradeoffs:** Standardizing on footnote-stripped tokenization everywhere is clean and simple, though any pre-existing trimmed playlist item on one of those specific verses would shift by 1 token (it was already cut at the wrong word).
  - **Recommendation:** **Include (Wave 2 — in W3).**

- **`AUD-11` [P1] Non-transactional `restoreBackup` & duplicate active reading plans on merge**
  - **Issue:** Replace mode runs 4 `clearAll*` + 4 `batchInsert*` outside a transaction (crash mid-restore wipes all data); Merge mode can leave multiple `is_active = 1` reading plans.
  - **Tradeoffs:** Refactoring `restoreBackup` into one `db.transaction(...)` method requires updating `AnnotationDatabaseHelper` fakes/tests—which pairs cleanly with real `sqflite_common_ffi` tests (`AUD-55`).
  - **Recommendation:** **Include (Wave 1 — protects user data).**

- **`AUD-12` [P1] Unbounded `zlib.decode` bomb & lax JSON validation (`{}` wipes data in Replace mode)**
  - **Issue:** Crafted share code can OOM-crash via zip bomb; `{}` is accepted as a valid empty backup (wiping all data in Replace mode); malformed `PlaylistItem` crashes release builds on `item.reference!`.
  - **Tradeoffs:** Strict validation rejects malformed/future-version backups (`version > currentVersion`), while preserving backward compatibility with all genuine v1–v3 BSB backups (which always wrote `app: 'bsb'` and backup keys).
  - **Recommendation:** **Include (Wave 1 — protects user data & crash safety).**

- **`AUD-13` [P1] Splitting or trimming a highlight retains stale full-passage `text`**
  - **Issue:** Partially clearing or re-coloring a highlight leaves its cached `text` snippet showing the old untrimmed passage in Highlights & Notes and exports.
  - **Tradeoffs:** Clearing `text` causes `_fetchSnippets` to re-fetch it once on next view—tiny cost for accurate snippets.
  - **Recommendation:** **Include (Wave 2 — in W3).**

- **`AUD-14` [P1] `restoreBackup` never notifies `PlaylistService` or reconciles open playlist tabs**
  - **Issue:** After backup restore, `PlaylistsPage` and open playlist tabs show stale/deleted data until app restart.
  - **Tradeoffs:** Small wiring change; zero downside.
  - **Recommendation:** **Include (Wave 1 alongside `AUD-11`).**

- **`AUD-15` [P1] Android `content://` playlist file URIs always fail silently**
  - **Issue:** `File(uri.toFilePath())` unconditionally throws `UnsupportedError` on `content://` URIs (silently swallowed), so tapping `.bsbplaylist` files in Android messaging/email/files apps never works.
  - **Tradeoffs:** Adds ~25 lines of Kotlin (`ContentResolver.openInputStream`) in `MainActivity.kt` (no new plugin dependency needed), plus a size cap to prevent loading huge files.
  - **Recommendation:** **Include (Wave 2 — in W3).**

- **`AUD-34` [P2] `AnnotationFileHandler` ignores `readingPlans`, misleads on Replace wipe, lacks `try/catch`**
  - **Issue:** Replace dialog only warns that "highlights & notes" will be deleted (omitting playlists and reading plans!); reading-plan-only users are blocked from exporting; I/O failures crash unhandled.
  - **Tradeoffs:** Pure UX/safety fix; zero downside.
  - **Recommendation:** **Include (Wave 1 alongside `AUD-11`).**

- **`AUD-35` [P2] Clearing playlist note title silently fails; `PlaylistPresentationPage` infinite spinner on missing playlist**
  - **Issue:** Once set, a playlist note title can never be removed; deleted/missing playlist tabs spin forever.
  - **Tradeoffs:** Tiny surgical fixes; zero downside.
  - **Recommendation:** **Include (Wave 2 — in W3).**

- **`AUD-36` [P2] `PassageRangePickerDialog` truncates whole-chapter refs to v1, desyncs selector on trim, races previews**
  - **Issue:** Editing a whole-chapter item (`Psalm 23`) shrinks it to `Psalm 23:1`; trimming doesn't sync chapter/verse pickers; rapid edits can show stale previews.
  - **Tradeoffs:** Syncing pickers after trim means trimming to a sub-verse updates the shown verse range cleanly; low complexity.
  - **Recommendation:** **Include (Wave 2 — in W3).**

- **`AUD-37` [P2] Reading-plan merge desync, missing `dayNumber >= 1`, false `"Day X completed!"` toast, legacy IDs & corrupt JSON startup crash**
  - **Issue:** Merging backups can check all readings of a day without marking the day complete; `"Finished"` on the last chapter announces day complete even if earlier readings are unread; legacy plan IDs are invisible in catalog; corrupt JSON row crashes `main()` before `runApp()`.
  - **Tradeoffs:** Auto-migrating legacy plan IDs in `init()` and guarding `fromMap` makes upgrades bulletproof with no user-visible downside.
  - **Recommendation:** **Include (Wave 2 — in W3; or pull corrupt-JSON startup guard into Wave 1).**

- **`AUD-38` [P2] `HighlightsAndNotesPage._formatDate` fails on the 1st of every month & mislabels future dates as `"Yesterday"`**
  - **Issue:** `now.day - dt.day == 1` breaks across every month boundary and matches clock-skewed future dates.
  - **Tradeoffs:** 5-line fix; zero downside.
  - **Recommendation:** **Include (Wave 2 — in W3).**

- **`AUD-39` [P2] Unsaved-draft loss, unconfirmed delete in `NoteEditorSheet`, unawaited saves & dialog keyboard overflow**
  - **Issue:** One accidental tap on trash or swipe-down permanently loses a note; saving pops before DB write completes; `PlaylistNoteEditorDialog` overflows with soft keyboard.
  - **Tradeoffs:** Adding a discard confirmation adds one extra tap only when there are actual unsaved edits; strongly prevents accidental data loss.
  - **Recommendation:** **Include (Wave 2 — in W3).**

- **`AUD-40` [P2] `resetPlan` switches to another plan/catalog; nested `Scaffold` in `ActivePlanDashboard`; `'1 days remaining'`**
  - **Issue:** Resetting progress unexpectedly jumps the user to a different plan or the catalog; nested `Scaffold` interferes with SnackBars/SafeArea.
  - **Tradeoffs:** Keeping the reset plan active at 0% matches the confirmation dialog text ("reset your progress for this plan"); low risk.
  - **Recommendation:** **Include (Wave 2 — in W3).**

- **`AUD-41` [P2] `user_annotations.db` pragma/schema gaps, init race, N+1 queries & unused `TabManager.updatePlaylistTitle`**
  - **Issue:** `PRAGMA foreign_keys = ON` is never enabled; `highlights.color` declared `INTEGER` while storing `String`; unmemoized DB init race; N+1 chapter queries in `_fetchSnippets` & backup merge; renaming a playlist leaves open tab chip stale.
  - **Tradeoffs:** Fixing `highlights.color` column type in SQLite requires a table-copy migration (`v5 → v6`), whereas SQLite's dynamic typing already works safely at runtime—so enabling `PRAGMA foreign_keys = ON`, memoizing `_initFuture`, fixing N+1 queries, and wiring `updatePlaylistTitle` give 99% of the benefit with zero schema migration risk.
  - **Recommendation:** **Include all runtime/perf/FK fixes (Wave 2), and skip the `v5 → v6` `highlights.color` table rebuild migration (document it for whenever a real v6 schema change is needed).**

- **`AUD-42` [P2] Imported playlist `MarkdownBody` fetches untrusted remote images (privacy/IP leak)**
  - **Issue:** `![](https://...)` in shared playlists silently sends HTTP requests when viewed, contradicting the app's strict offline/privacy posture.
  - **Tradeoffs:** Blocking remote images disables image embedding in playlist notes (unlikely to be used intentionally, and keeps the app 100% offline/private).
  - **Recommendation:** **Include (Wave 2 — 5-line fix in W3).**

- **`AUD-55` (Annotations tests) [P2] Zero real `sqflite_common_ffi` tests for `AnnotationDatabaseHelper`**
  - **Issue:** Duplicated in-memory `List` fakes missed `AUD-01` (P0!) and FK/migration bugs despite `sqflite_common_ffi` already being in `dev_dependencies`.
  - **Tradeoffs:** Medium effort to write a thorough real-SQLite test file, massive payoff in permanent regression protection.
  - **Recommendation:** **Include (Wave 1/2 alongside W3).**

- **`AUD-57` [P3] Annotations/Playlists/Reading Plans polish**
  - **Issue:** Swallowed DB load errors (infinite spinners), leaked `TextEditingController`, double-tap duplicates in `AddToPlaylistSheet`, trailing blank lines in trim, duplicated `NoteEditorSheet`/`NoteViewerSheet`, broken multi-line blockquotes & missing `noteTitle` in `toMarkdown()`, dead code.
  - **Tradeoffs:** Consolidating `NoteEditorSheet` into `NoteViewerSheet` touches both files and widget tests (medium effort, cleans up UX drift); the rest are tiny surgical fixes.
  - **Recommendation:** **Include the small bug fixes (controller leak, double-tap guard, error states, `toMarkdown()` fixes, trailing blank line) in W3; make `NoteEditorSheet` consolidation optional.**

---

### W4 — Search Accuracy, Localization & Performance

- **`AUD-23` [P1] British English non-exact search drops `near`, `not`, `and`, `or` → 0 results**
  - **Issue:** Searching `"near"` (326 verses) or `"not"` (5,244 verses) in British mode returns zero results.
  - **Tradeoffs:** None—SQLite FTS4 operators are strictly uppercase, so emitting lowercase/quoted terms fixes the bug cleanly. (Requires updating one inverted unit test.)
  - **Recommendation:** **Include (Wave 1 — v2.10.0 Blocker).**

- **`AUD-24` [P1] Hyphenated words, contractions/possessives, and straight `'` vs curly `’` fail or return wrong results**
  - **Issue:** `self-control`, `Ben-oni`, `don't` return 0 results; `God's` searches for pagan `"gods"`; `God's favour` in Exact mode gets 0 highlights in US and 0 results in UK.
  - **Tradeoffs:** Building one shared query tokenizer/matcher between `DatabaseHelper` and `BibleSearchService` requires careful unit testing across US/UK × exact/non-exact × quoted phrases, but permanently eliminates parser drift.
  - **Recommendation:** **Include (Wave 1 — v2.10.0 Blocker, since v2.10.0 explicitly advertises "Better search results, including exact phrases and words next to quotes and dashes").**

- **`AUD-25` [P1] `SearchManager._executeSearch` async race overwrites `Exact`-toggle results & lacks `try/finally`**
  - **Issue:** Toggling `Exact` while a slower non-exact query is in flight lets stale non-exact results overwrite exact results; exceptions leave the spinner stuck forever.
  - **Tradeoffs:** Tiny monotonic `_searchId` fix; zero downside.
  - **Recommendation:** **Include (Wave 1 — quick win alongside `AUD-23`/`AUD-24`).**

- **`AUD-26` [P1] Unbounded 27,621-row main-isolate search & up to 55,242 `RegExp` recompilations per keystroke**
  - **Issue:** Typing `"th"` fetches 27,621 verses and recompiles regexes up to 55k times on the UI thread, eagerly computing off-screen highlight spans.
  - **Tradeoffs:** Pre-compiling regexes once + computing highlight spans lazily in `SearchPage` for visible tiles keeps **100% exact total match counts & book filters** while eliminating almost all UI jank (no need to artificially cap results or lose accurate counts).
  - **Recommendation:** **Include pre-compiled regexes + lazy visible-tile spans (Wave 2 — or Wave 1 in W4); skip artificial result capping.**

- **`AUD-47` [P2] Exact-mode raw `*`/punctuation, US mid-word highlight matches, and Search UX friction**
  - **Issue:** `god*` in Exact mode returns 4,130 unhighlighted rows; US non-exact highlights `be**love**d`; keyboard stays open while scrolling; blank empty state; 1-char/error says `"No verses found"`; duplicate `recordSearch` writes; recent taps wait 250ms debounce.
  - **Tradeoffs:** All clean, user-visible UX improvements with zero architectural risk.
  - **Recommendation:** **Include (Wave 2 — in W4).**

- **`AUD-55` (Search tests) [P2] Missing adversarial FTS, hyphen/apostrophe, and async-race search tests**
  - **Issue:** Allowed `AUD-23`–`AUD-25` and `AUD-47` to slip through.
  - **Tradeoffs:** Pure test additions; negligible runtime.
  - **Recommendation:** **Include (alongside W4).**

- **`AUD-59` (Search half) [P3] Redundant `ensureSearchTableExists()` query on every search**
  - **Issue:** Queries `sqlite_master` on every single search call even after `init()` verified it.
  - **Tradeoffs:** 3-line boolean memoization; zero downside.
  - **Recommendation:** **Include (in W4).**

---

### W5 — Interlinear, Lexicons & Text Data Quality

- **`AUD-16` [P1] `interlinear.pos = -1` + `INNER JOIN pos` silently drops 292 words across 248 verses**
  - **Issue:** Matt 3:11 drops `ὑμᾶς` ("you"), 1 Sam 21:11 drops 6 consecutive words, Gen 14:18 drops `וּמַלְכִּי־` because `INNER JOIN pos` excludes `pos = -1`.
  - **Tradeoffs:** Switching `database.dart` to `LEFT JOIN pos` fixes all 292 words **immediately even without a DB rebuild**; also populating `columns[8]` fallback in `database_builder` restores the missing POS tag for Matt 3:11 on next DB rebuild.
  - **Recommendation:** **Include (Wave 1 for the 2-line `LEFT JOIN pos` fix; Wave 2 for `database_builder` fallback + join-count test).**

- **`AUD-17` [P1] `transliterateHebrew` mis-transliterates 162 non-YHWH forms (268×: Judah, Joshua, Jonathan…) as `Yah·weh`**
  - **Issue:** `word.contains('יהו')` turns Judah, Joshua, Jonathan, Jehoshaphat, "his mouth", etc. into `Yah·weh` at runtime.
  - **Tradeoffs:** Runs at runtime in `flutter_app` (no DB rebuild needed!); requires verifying the consonant-stripped regex against all YHWH prefixed forms (`בַּיהוָה`, `לַיהוָה`, `וַיהוָה`, `מֵיהוָה`, `כַּיהוָה`, `שֶׁיהוָה`) in `bsb_tables.tsv` via the existing benchmark test.
  - **Recommendation:** **Include (Wave 1 — embarrassing visible error, runtime-only fix).**

- **`AUD-18` [P1] Mixed Hebrew/Aramaic chapters & verses (Dan 2:4, Ezra 4/6/7, Jer 10) use chapter-level `language`**
  - **Issue:** Opening Daniel 2:4 or swiping across Hebrew/Aramaic chapter boundaries breaks lexicon entries and Strong's counts.
  - **Tradeoffs:** Runtime-only fix; small and self-contained.
  - **Recommendation:** **Include (Wave 2 — in W5).**

- **`AUD-19` [P1] 84 missing Strong's lexicon entries (incl. H5375 655×, H4725 401×) & `LIMIT 1` hiding 1,278 homographs**
  - **Issue:** Common words show `"No lexicon entry available"`; homographs (like H2416 "life/animal/living", H4428 "king/Molech") silently drop entries 2..N.
  - **Tradeoffs:** Returning all rows for a Strong's key makes a few homograph cards longer (e.g., H5526 has 9 entries, separated by `---`), vs. silently hiding the definition the user needs. Runtime Hebrew↔Aramaic fallback immediately recovers H5375 (655×) without a DB rebuild; recovering untagged entries like H4725 (401×) & G4412 (58×) needs the `v39` DB rebuild.
  - **Recommendation:** **Include both runtime fix + `v39` curated Strong's supplement (Wave 2 — in W5).**

- **`AUD-20` [P1] 36.7% (1,584/4,317) of `lex:` cross-references fail & 140 open the WRONG entry**
  - **Issue:** Unordered `OR lemma LIKE '%...%'` sends `lex:אֵל` to `אֲבִיאֵל` (140 wrong targets); asymmetric language fallback breaks 62% of Aramaic links; unpointed `<reflink>` vs pointed `lemma` breaks 32.5% of Hebrew links and bypasses `idx_lex_lemma`.
  - **Tradeoffs:** Fixing query order + symmetric Hebrew↔Aramaic fallback works at runtime immediately; adding indexed `lemma_norm` (~0.5 MB) fixes the remaining ~1,200 unpointed Hebrew links as part of the `v39` DB rebuild.
  - **Recommendation:** **Include both runtime fix + `lemma_norm` in `v39` (Wave 2 — in W5).**

- **`AUD-21` [P1] BDB leaks 835 `<div class="remarks">` HTML tags & `******`; Abbott-Smith/UI break 441 canonical OSIS refs**
  - **Issue:** 395 Hebrew lexicon entries render raw HTML & broken `******` Markdown; 441 Greek lexicon scripture links fail to open; ~2,843 Apocrypha links look clickable but do nothing.
  - **Tradeoffs:** Requires `v39` DB rebuild to clean stored lexicon Markdown; rendering Apocrypha refs as plain text (rather than dead links) is much cleaner UX, while `resolveReferenceString` can still show a friendly SnackBar for any unresolvable link.
  - **Recommendation:** **Include (Wave 2 — in W5 / `v39` DB rebuild).**

- **`AUD-22` [P1] Unmapped `strongs == -1` tokens (6,038 rows) show bogus `"Lexical Form (4785)"`**
  - **Issue:** Tapping any untagged OT word offers 4,785 unrelated verses with zero highlights.
  - **Tradeoffs:** Tiny guard (`strongsNumber > 0`); zero downside.
  - **Recommendation:** **Include (Wave 2 — in W5).**

- **`AUD-27` [P1] Post-dispose notifier crashes & stale async races in Hebrew/Greek managers**
  - **Issue:** Fast navigation/swiping or rapid word/mode taps throw disposed-notifier errors or show mismatched definitions/verses; `HebrewGreekManager` leaks 3 notifiers.
  - **Tradeoffs:** Standard lifecycle hardening; zero downside.
  - **Recommendation:** **Include (Wave 2 — in W5).**

- **`AUD-46` [P2] Interlinear English drops punctuation from 6,000+ untranslated tokens**
  - **Issue:** Thousands of interlinear English verses (e.g. Gen 1:7, 1:11) are missing sentence periods and commas.
  - **Tradeoffs:** Carrying skipped-token punctuation onto the preceding displayed chip is a small shared helper; only attach trailing punctuation (`. , ; : ? ! ” ’ ) ]`) so leading opening quotes aren't misattached.
  - **Recommendation:** **Include (Wave 2 — in W5).**

- **`AUD-48` [P2] `SimilarVersesPage` unbounded lists (6,978 verses), unbounded cache, duplicate in-flight queries & scroll jitter**
  - **Issue:** High-frequency words load up to 6,978 verses at once, duplicate SQLite JOINs on rebuild, retain all `TextSpan`s forever, render blank on error, and run O(W²·C) matching.
  - **Tradeoffs:** Caching in-flight futures with an LRU cap (200), fixing O(W²·C), and showing error states is low-risk and high-payoff; full pagination/book-filter UI is optional if you want to keep UI unchanged.
  - **Recommendation:** **Include LRU in-flight cache + O(W) lookup + error state (Wave 2); make book-filter/pagination UI optional.**

- **`AUD-49` [P2] `getSectionHeadings` omits `'qa'`/`'mr'` (Psalm 119 → `verse: 0`) & latent `bsb_table.dart` USFM bugs**
  - **Issue:** Psalm 119 heading reports `verse: 0`; `bsb_table.dart` silently returns mid-transaction on `format == null` and carries `oldMarker` across `\c`.
  - **Tradeoffs:** Tiny fixes; makes future USFM updates safer.
  - **Recommendation:** **Include (Wave 2 — in W5/W7).**

- **`AUD-55` (Interlinear tests) & `AUD-59` (H-G debt) [P2/P3]**
  - **Issue:** No real-DB Hebrew/Greek integration tests; unused `showEnglishNotifier`, undisposed fallback notifiers in `build()`, per-call regex allocation.
  - **Tradeoffs:** Pure quality/hygiene wins.
  - **Recommendation:** **Include (Wave 2 — in W5).**

---

### W6 — Accessibility, Theming & Core UI Polish

- **`AUD-28` [P1] VoiceOver/TalkBack blockers in `BookChooser`, `_RenderNumberGrid`, `VerseScrubber`, and hidden bars**
  - **Issue:** Screen-reader users cannot select books in default Grid `BookChooser` or pick chapters/verses in Grid mode, and traverse hidden off-screen buttons/scrubber numbers on every chapter.
  - **Tradeoffs:** Fixing `BookItem`, `VerseScrubber`, `TextScreen` bottom bar, and `HomePage` AppBar is straightforward (`Semantics` + `ExcludeSemantics`). For `_RenderNumberGrid` (coupled with `AUD-32`), replacing the custom `RenderBox` with a lightweight widget grid fixes both accessibility and paint/layout bugs cleanly, **provided** we preserve the touch-and-drag scrubbing gesture via a parent hit-test alongside semantic tap actions on each tile.
  - **Recommendation:** **Include (Wave 2 — highest-impact accessibility workstream).**

- **`AUD-29` [P1] `MyApp` rebuilds `MaterialApp` & reallocates `ThemeData` on every non-theme `AppState` change**
  - **Issue:** Dragging Text Size slider or pinch-zooming rebuilds `MaterialApp` and constructs 2 full `ThemeData` trees every frame.
  - **Tradeoffs:** Caching `lightThemeData`/`darkThemeData` in `AppState` and narrowing `MyApp`'s listenable is ~20 lines with zero behavioral change.
  - **Recommendation:** **Include (Wave 2 — quick perf win in W6).**

- **`AUD-30` [P1] Core reader lifecycle & disposal crashes (`TextScreen`, `TextScreenManager`, `AboutPage`, `ChapterText`)**
  - **Issue:** Synchronous parent notifier mutation in `TextScreen.dispose()`; disposed notifier crashes in `TextScreenManager`/`AboutPage`; leaked `ScriptureSelectionController` & missing `mounted` in footnote dialog.
  - **Tradeoffs:** All surgical, zero-risk stability fixes.
  - **Recommendation:** **Include (Wave 1 or early Wave 2).**

- **`AUD-31` [P1] `ThemeSelectionPage` Light/Dark segmented toggle silently ignored under default `ThemeMode.system`**
  - **Issue:** Default users tapping Light/Dark on Color Theme settings see nothing apply.
  - **Tradeoffs:** Adding a 3rd `Device` segment (matching `SettingsPage`) makes it an honest mode selector, whereas labeling it `"Preview: Light / Dark"` preserves `ThemeMode.system` while letting users preview both themes.
  - **Recommendation:** **Include — add a 3rd `Device` segment (matching `SettingsPage`) so Light/Dark always applies what the user taps (Wave 2).**

- **`AUD-32` (`_RenderNumberGrid` half) [P1] Dry-layout mutation, div-by-0, 176 `TextPainter`s/frame**
  - **Issue:** Speculative layout corrupts live state; `itemCount == 0` yields `NaN`; scrubbing Psalms/Ps 119 allocates/leaks 150–176 `TextPainter`s per frame.
  - **Tradeoffs:** Solved cleanly alongside `AUD-28` (either cache/dispose `TextPainter`s + add `assembleSemanticsNode`, or replace with a widget grid keeping drag-scrubbing).
  - **Recommendation:** **Include alongside `AUD-28` (Wave 2).**

- **`AUD-45` [P2] Remaining VoiceOver/TalkBack, touch targets & RTL gaps across Audio, Annotations/Playlists/Plans & Hebrew/Greek**
  - **Issue:** Unlabeled 64×64 Play/Pause, voice radio state, highlight circles, modal close buttons; 20×20px edit/delete buttons; hidden distraction-free playlist bar; undersized `PassageWordChip`; missing RTL `textDirection`/right-alignment in Hebrew/Greek.
  - **Tradeoffs:** Restoring ≥48dp tap targets on `HighlightsAndNotesPage` and larger hit targets on `PassageWordChip` slightly increases spacing/padding (use `minimumSize` / `MaterialTapTargetSize.padded` / hit-area padding so visual layout stays crisp).
  - **Recommendation:** **Include (Wave 2 — in W6).**

- **`AUD-50` (UI half) [P2] Missing `mounted`/`isAnimating` guards, untracked 30ms `Timer`, keypad Back, `SnappyScrollPhysics`, `ZoomWrapper`**
  - **Issue:** Small edge-case crashes and inconsistent Back behavior in keypad verse chooser.
  - **Tradeoffs:** Pure defensive fixes; ~30 lines total.
  - **Recommendation:** **Include (Wave 2 — in W6).**

- **`AUD-51` [P2] Settings, OS font-scaling & landscape viewport issues**
  - **Issue:** Text Size dialog overflows 150px at 50pt; `setTextSize` unawaited; Audio Voice tile stale; tab chips clip at large OS font scales (`height: 36`, `RichText`, missing `textScalerOf`); portrait→landscape dead top space; `VerseScrubber` overflows short landscape viewports.
  - **Tradeoffs:** Letting chips grow vertically (`minHeight: 36`) slightly thickens the AppBar at extreme OS font scales (which is the right a11y behavior vs. clipping text).
  - **Recommendation:** **Include (Wave 2 — in W6).**

- **`AUD-52` [P2] Core reader perf (unbounded `_chapterWordsCache`, per-tap footnote regex, per-build `sortedVerses`)**
  - **Issue:** Gradual memory growth and avoidable CPU churn during audio playback and footnote taps.
  - **Tradeoffs:** Small, isolated optimizations; zero behavioral change.
  - **Recommendation:** **Include (Wave 2 — in W6).**

- **`AUD-58` (UI half) [P3] Chip/picker/drawer semantics, `titleMedium!.color!` force-unwrap, hardcoded 200px `AppDrawer`**
  - **Issue:** Minor screen-reader labels, fragile `!` color unwrap, cramped drawer at large font scale.
  - **Tradeoffs:** Trivial fixes; zero downside.
  - **Recommendation:** **Include (Wave 2 — in W6).**

---

### W7 — Database Size Reduction & `database_builder` Pipeline

- **`AUD-33` [P1] `database.db` is 64.2 MiB (~12–13 MB quick wins; ~20–25 MB with `WITHOUT ROWID` `interlinear`)**
  - **Issue:** Uncompressed + duplicated `lexicon_entry` (17.93 MB despite `flutter_app` already supporting zlib BLOBs!), unmerged FTS4 segments, `AUTOINCREMENT`, no `VACUUM`/`ANALYZE`, unclustered `interlinear`.
  - **Tradeoffs:**
    - *Quick wins (~12–13 MB saved):* Zlib-compress `lexicon_entry`, FTS4 `'optimize'`, drop `AUTOINCREMENT`, run `ANALYZE` + `VACUUM` → **zero query changes in `flutter_app`**, low risk, cuts app install size & first-launch DB copy time by ~20%.
    - *`WITHOUT ROWID` `interlinear` (~6–10 MB more):* Requires rewriting 3 SQLite queries + updating tests; medium risk.
  - **Recommendation:** **Include Quick Wins in the `v39` DB rebuild (Wave 2); defer `WITHOUT ROWID` `interlinear` unless you specifically want the extra ~6–10 MB reduction.**

- **`AUD-54` [P2] Non-atomic DB rebuild, missing `ROLLBACK`, unawaited `main()`, `user_version = 0`, no asset-parity check**
  - **Issue:** Failed build leaves half-built `database.db`; `PRAGMA user_version` is `0`; hardcoded `/Users/suragch/...` path in `import_kokoro_audio.dart`; no automated check that `database_builder/database.db` matches `flutter_app/assets/database/database.db`.
  - **Tradeoffs:** Pure engineering reliability improvement for builds/contributors; zero runtime risk.
  - **Recommendation:** **Include (Wave 2 — in W7).**

- **`AUD-55` (DB tests) [P2] Skipped `test_bdb_clean.dart` & missing builder/join/parity tests**
  - **Issue:** `test_bdb_clean.dart` isn't discovered by `dart test`; `database_test.dart` omits lexicon/FTS4/join completeness checks.
  - **Tradeoffs:** Test-only; directly prevents regressions in `AUD-16`–`AUD-21`.
  - **Recommendation:** **Include (Wave 2 — in W7).**

- **`AUD-60` [P3] `database_builder` minor hygiene**
  - **Issue:** 2 remaining BSB spacing typos (`Num 6:23` `sons:This`, `Jer 29:19` `LORD,which`), audio chapter-interleaving validation gap, `transliterateGreek` dead entries/`‿`, `bsb_tables_loader` RAM peak, outdated `pubspec.yaml`/docs.
  - **Tradeoffs:** Low-effort polish that rides cleanly along with the `v39` DB rebuild (loader RAM optimization is optional since builds only run on dev machines).
  - **Recommendation:** **Include typos, audio validator, `pubspec.yaml`/docs (Wave 2 — in W7); skip `bsb_tables_loader` RAM optimization.**

---

### W8 — Architecture Modularization & Tech Debt

- **`AUD-53` [P2] `bsb_core` extraction, `ChapterText` (1,955 LOC) decomposition, Hebrew/Greek card dedup, dead code & 9.3 MB archived Hays/Souer timings**
  - **Issue:** `flutter_app` pulls `sqlite3`/`xml` via `database_builder`; duplicated constants (`voiceId`, `_osisBookToId`, `nonVerseFormats`, `packReference`); 1,955-LOC `ChapterText`; 3 drifted copies of word-details/lexicon UI; ~400 LOC dead code in `theme.dart`/tabs; 9.3 MB archived audio TSVs.
  - **Tradeoffs:** Extracting `bsb_core` and splitting `ChapterText` are high-churn refactors that conflict with feature/bugfix PRs and deliver no immediate user-facing fix. Conversely, pruning dead code in `theme.dart`/empty `app_bar.dart` and extracting `WordDetailsCard` are localized and low-risk.
  - **Recommendation:** **Defer full W8 (`bsb_core` extraction, `ChapterText` split, and Hays/Souer deletion) until after W1–W7 land.** Optionally pull the small dead-code cleanup into W6 and `WordDetailsCard` dedup into W5.
