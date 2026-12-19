# Berean Standard Bible (BSB) — App Audit Remediation Master Plan

* **Status:** Approved for Implementation
* **Date:** 2026-12-18
* **Baseline Commit:** `5b6592e` (`master`, `v2.10.0+40` unpublished)
* **Source Audit:** [phase1_audit_report.md](../audit/phase1_audit_report.md) · [phase1_triage_guide.md](../audit/phase1_triage_guide.md)
* **Target Implementers:** AI coding agents (one self-contained design doc = one PR / agent run)

---

## 1. Executive Summary

Following a 360° audit of `flutter_app` and `database_builder` across correctness, UX/accessibility, architecture, data integrity, performance/storage, and testing/release hygiene, this master plan sequences **8 focused, PR-sized workstreams** across **two release waves**:

- **Wave 1 (`v2.10.0` Release Blockers — 4 PRs):** Fixes startup crash/backup-quota P0s, v2.10.0 dual-voice Opus audio regressions, playlist-duplication & backup-restore data-loss bugs, v2.10.0 search regressions, and two high-visibility runtime interlinear bugs (`LEFT JOIN pos`, Hebrew `Yah·weh` transliteration).
- **Wave 2 (`v2.10.1` / `v2.11.0` Follow-Ups — 4 PRs):** Delivers remaining annotations/playlists/reading-plans polish (including `NoteViewerSheet` consolidation and Android `content://` support), a single coordinated `database.db` `v38 → v39` rebuild (`WITHOUT ROWID` `interlinear` with covering indexes, deduplicated `lexicon_entry` + `lemma_norm`, BDB/Abbott-Smith cleanup, FTS4 `optimize`/`VACUUM`/`ANALYZE`), Hebrew/Greek interlinear & lexicon UX/perf improvements (including `WordDetailsCard` dedup and `SimilarVersesPage` filtering/pagination), and full VoiceOver/TalkBack accessibility + core UI polish.

### Explicitly Excluded / Deferred Scope
Do **not** implement the following in any Wave 1 or Wave 2 PR:
- **`AUD-31` (Dropped):** `ThemeSelectionPage` Light/Dark segmented toggle behavior under `ThemeMode.system` is intentional (preview-only so users aren't kicked out of System mode).
- **`AUD-53` / W8 Core (Deferred):** Extracting a `bsb_core` package, decomposing the 1,955-LOC `ChapterText` widget, and deleting the 9.3 MB archived Hays/Souer timing files are deferred to a separate post-Wave-2 milestone. *(Only two localized cleanups are folded in: dead-code pruning in W6 and `WordDetailsCard` dedup in W5.)*
- **`AUD-33` Per-Row Zlib on `lexicon_entry` (Excluded):** Live benchmarking showed per-row zlib *increases* APK/IPA zipped download size by ~1.9 MB (`23.25 MB → 25.15 MB`). W7 instead deduplicates `lexicon_entry` content + uses `WITHOUT ROWID` `interlinear` + FTS4 `optimize` + `VACUUM`/`ANALYZE`, reducing **both** installed size (`64.23 MB → ~57–58 MB`) and store download size (`23.25 MB → ~21–22 MB`).
- **`AUD-41` `highlights.color` Table Rebuild Migration (Skipped):** SQLite's dynamic typing handles `String` values safely; defer the `v5 → v6` `user_annotations.db` column-type migration until a genuine schema bump is required.
- **`AUD-58` Android R8 Minification (Skipped):** Do not enable `isMinifyEnabled = true` without manual release APK verification.
- **`AUD-60` `bsb_tables_loader` Build-Time RAM Rewrite (Skipped):** Build-only dev-machine optimization; not needed.

---

## 2. Workstream Catalog & Execution Order

### Dependency Graph

```mermaid
flowchart TD
    subgraph Wave1["Wave 1 — v2.10.0 Release Blockers"]
        W1["W1: Startup, DB Resilience, Backup & Runtime Hotfixes"]
        W2["W2: Audio v2.10.0 Stability & Voice Switching"]
        W3A["W3A: Backup, Playlist Safety & SQLite Tests"]
        W4["W4: Search Accuracy, Localization & Performance"]
    end

    subgraph Wave2["Wave 2 — v2.10.1 / v2.11.0 Follow-Ups"]
        W3B["W3B: Annotations, Playlists & Reading Plans Polish"]
        W7["W7: database.db v38→v39 & Builder Pipeline"]
        W5["W5: Interlinear, Lexicons & Similar Verses"]
        W6["W6: Accessibility, Core UI & Dead-Code Cleanup"]
    end

    W1 --> W3A
    W1 --> W4
    W1 --> W6
    W1 --> W7
    W3A --> W3B
    W7 --> W5
    W5 --> W6
    W2 -. "independent" .-> W6
```

### PR Schedule

| Order | Wave | Design Document | Primary Focus | Audit IDs Covered | Depends On |
| :---: | :---: |---|---|---| :---: |
| **1** | Wave 1 | [audit_w1_startup_db_backup.md](audit_w1_startup_db_backup.md) | Atomic streaming DB copy + corruption recovery, Android/iOS `database.db` backup exclusion, tab & reading-plan startup validation, single-open cold-start parallelism, `DeepLinkHandler`/`TabManager` fixes, `Info.plist`/`AndroidManifest`, runtime `LEFT JOIN pos` & `transliterateHebrew` hotfixes | `AUD-02`, `AUD-03`, `AUD-04`, `AUD-16` (runtime), `AUD-17`, `AUD-32` (startup), `AUD-37` (startup guard), `AUD-50` (shell), `AUD-58` (platform) | None |
| **2** | Wave 1 | [audit_w2_audio_stability.md](audit_w2_audio_stability.md) | `AudioVoicePicker` preview disposal, `_isDownloadingChapter` wedge & pause/interruption handling, download coalescing & HTTP connect/header abort, CUJ 3 voice switching & voice-scoped resume, `IOSink.done` & lock-screen offline errors, `positionDataStream` caching, monochrome `ic_stat_audio`, audio test suites | `AUD-05`, `AUD-06`, `AUD-07`, `AUD-08`, `AUD-43`, `AUD-44`, `AUD-55` (audio), `AUD-56` | None (parallel with W1) |
| **3** | Wave 1 | [audit_w3a_backup_and_playlist_safety.md](audit_w3a_backup_and_playlist_safety.md) | `duplicatePlaylist` P0 PK fix, shared-playlist UUID regeneration, transactional `restoreBackup` + single-active-plan invariant, `PlaylistService`/tab sync, zlib cap & strict JSON validation, `AnnotationFileHandler` warnings/error handling, real `sqflite_common_ffi` test suite | `AUD-01`, `AUD-09`, `AUD-11`, `AUD-12`, `AUD-14`, `AUD-34`, `AUD-55` (annotations) | W1 (recommended, minor overlap in `TabManager`) |
| **4** | Wave 1 | [audit_w4_search_accuracy_and_perf.md](audit_w4_search_accuracy_and_perf.md) | British `near`/`not`/`and`/`or` fix, unified hyphen/possessive/apostrophe tokenizer, `SearchManager` async race & `try/finally`, pre-compiled regexes & lazy visible-tile spans, exact `*` & US `\b`, Search UX polish, `ensureSearchTableExists` memoization, adversarial search tests | `AUD-23`, `AUD-24`, `AUD-25`, `AUD-26`, `AUD-47`, `AUD-55` (search), `AUD-59` (search) | W1 (`database.dart`) |
| **5** | Wave 2 | [audit_w3b_annotations_playlists_plans_polish.md](audit_w3b_annotations_playlists_plans_polish.md) | `PassageTrimDialog` footnote word-ID alignment, stale trimmed highlight text, Android `content://` `MainActivity.kt` reader, playlist editor/presentation/range picker fixes, reading-plan merge/legacy IDs/`resetPlan`/nested `Scaffold`, `_formatDate`, `NoteViewerSheet` consolidation + unsaved-draft/delete guards, `user_annotations.db` FK/init-race/N+1/`updatePlaylistTitle`, Markdown remote-image block, `toMarkdown()` fixes | `AUD-10`, `AUD-13`, `AUD-15`, `AUD-35`, `AUD-36`, `AUD-37` (merge/legacy/toast), `AUD-38`, `AUD-39`, `AUD-40`, `AUD-41`, `AUD-42`, `AUD-57` | W3A |
| **6** | Wave 2 | [audit_w7_database_v39_and_pipeline.md](audit_w7_database_v39_and_pipeline.md) | Coordinated `database.db` `v38 → v39` rebuild + minimal `database.dart` v39 adapter: `WITHOUT ROWID` `interlinear` (non-partial covering indexes), `lexicon_content` deduplication + `lemma_norm` column/index, BDB/Abbott-Smith parser fixes + curated Strong's supplement + `columns[8]` POS fallback + Num 6:23 / Jer 29:19 typos, FTS4 `'optimize'` + drop `AUTOINCREMENT` + `ANALYZE` + `VACUUM`, atomic `.tmp` rebuild + `ROLLBACK` + `PRAGMA user_version = 39` + SHA-256 parity test + `test_bdb_clean.dart` rename | `AUD-16` (builder), `AUD-19`, `AUD-20`, `AUD-21` (builder), `AUD-33`, `AUD-49`, `AUD-54`, `AUD-55` (DB builder), `AUD-60` | W1, W4 (`database.dart`) |
| **7** | Wave 2 | [audit_w5_interlinear_and_lexicons.md](audit_w5_interlinear_and_lexicons.md) | Mixed Hebrew/Aramaic per-word language, `strongs == -1` guard, `resolveReferenceString` OSIS ranges/Apocrypha feedback, interlinear skipped-token punctuation carry-over, Hebrew/Greek manager lifecycle/races, `WordDetailsCard`/`LexiconMarkdownView` dedup, `SimilarVersesPage` LRU in-flight cache + O(W) + book-filter/pagination UI, dead `showEnglishNotifier`/fallback cleanup, real-DB integration tests | `AUD-18`, `AUD-21` (UI), `AUD-22`, `AUD-27`, `AUD-46`, `AUD-48`, `AUD-53` (`WordDetailsCard`), `AUD-55` (interlinear), `AUD-59` (H-G) | W7 |
| **8** | Wave 2 | [audit_w6_accessibility_and_core_ui.md](audit_w6_accessibility_and_core_ui.md) | VoiceOver/TalkBack for `BookChooser`, `_RenderNumberGrid` (plus dry-layout/TextPainter fix), `VerseScrubber`, hidden bars, Audio/Annotations/Playlists/Plans/Hebrew-Greek RTL a11y, `MyApp` theme rebuild isolation, core reader lifecycle/dispose fixes, UI `mounted`/keypad/physics/zoom guards, Settings/font-scaling/landscape fixes, core reader perf, chip/drawer polish, dead-code pruning | `AUD-28`, `AUD-29`, `AUD-30`, `AUD-32` (`_RenderNumberGrid`), `AUD-45`, `AUD-50` (UI), `AUD-51`, `AUD-52`, `AUD-53` (dead code), `AUD-55` (core/a11y), `AUD-58` (UI) | W1, W2, W3B, W5 (touches shared UI widgets cleanly last) |

---

## 3. Shared Cross-Workstream Contracts

Implementing agents **must** honor these exact cross-workstream interfaces so PRs compose without merge breakage:

1. **iOS / macOS Backup Exclusion Channel (Owned by existing `AppDelegate.swift`, consumed by W1 & Audio):**
   - Channel: `dev.ethnos.bsb/audio_storage`
   - Method: `excludeFromBackup` with args `{'path': absolutePath}`
   - W1 calls this on `database.db` in `DatabaseHelper.init()` (swallowing `MissingPluginException` on Android/tests).
2. **Android `content://` File Reader Channel (Introduced by W3B in `MainActivity.kt`):**
   - Channel: `dev.ethnos.bsb/content_uri`
   - Method: `readContentUri` with args `{'uri': uri.toString(), 'maxBytes': 2 * 1024 * 1024}` returning `Uint8List?`.
3. **`database.db` `v38 → v39` Schema Contract (Introduced by W7, consumed by W5):**
   - `Schema.databaseVersion = 39` (in `database_builder/lib/src/schema.dart`, referenced by `DatabaseHelper._databaseVersion` and stamped into `PRAGMA user_version = 39`).
   - `Schema.nonVerseFormats = ['s1', 's2', 'r', 'd', 'ms', 'mr', 'qa', 'b']`.
   - `interlinear`: `PRIMARY KEY (reference, _id) WITHOUT ROWID` where `_id` is per-verse `1..N`; **non-partial** covering indexes `idx_il_strongs(language, strongs)` and `idx_il_original(original)`; `idx_il_ref` removed. *(Never use a partial `WHERE strongs > 0` index—SQLite falls back to a full table scan on parameterized `strongs = ?` queries.)*
   - `lexicon_content(_id INTEGER PRIMARY KEY, content TEXT NOT NULL)` (deduplicated uncompressed Markdown text) + `lexicon_entry(_id INTEGER PRIMARY KEY, language INTEGER NOT NULL, strongs INTEGER NOT NULL, lemma TEXT NOT NULL, lemma_norm TEXT NOT NULL, content_id INTEGER NOT NULL)` with indexes `idx_lex_strongs(language, strongs)`, `idx_lex_lemma(lemma)`, and `idx_lex_lemma_norm(language, lemma_norm)`.
   - `DatabaseHelper.getLexiconContent` and `getLexiconContentByLemma` are updated in **W7** alongside the `v39` DB so `flutter test` remains 100% green on W7 before W5 lands.
4. **Architectural Guardrails (All Workstreams):**
   - Keep existing lightweight patterns (`GetIt` + `ValueNotifier`/`ChangeNotifier`). Do **not** introduce Riverpod, BLoC, or new native/FFI dependencies.
   - Preserve 100% backward compatibility with existing users' `user_annotations.db` (v1–v5), `SharedPreferences`, and v1–v3 JSON backups.
   - Keep the app 100% offline-first with zero telemetry/analytics or unintended outbound network requests.

---

## 4. Global Verification Protocol

Every workstream PR **must** pass all of the following before completion (plus any workstream-specific `sqlite3` / targeted test checks listed in its doc):

```bash
cd flutter_app && flutter analyze
cd flutter_app && flutter test
cd database_builder && dart analyze
cd database_builder && dart test
```
