# Evaluation Report: Playlist Highlights & Markdown Formatting for Playlist Notes

**Date:** December 31, 2026  
**Scope:**
1. Evaluating options for showing (and optionally creating/sharing) **highlights**—and optionally **note markers**—in `PlaylistPresentationPage`.
2. Evaluating **Markdown authoring ergonomics** for **Playlist notes** (keeping Scripture annotation notes plain text).

**Platform Priority:** Mobile-first (iOS/Android), with desktop ergonomics (mouse selection, keyboard shortcuts) as a secondary bonus.

---

## Executive Summary

| Initiative | Recommended Approach | Difficulty | Estimated Effort | Schema / Backup Migration? |
| :--- | :--- | :--- | :--- | :--- |
| **Playlist Highlights (Phase 1)** | **Option A: Read-only main-text highlights** (+ optional main-text note markers) with a quick visibility toggle & global default | **Low–Medium** (Low if skipping mid-verse trims; Medium with clean `scripture` fix) | **1–2.5 days** | **None** |
| **Playlist Highlights (Phase 2, optional)** | **Option B: Edit/create main-text highlights** directly inside playlists | **Medium–High** | **+2–3 days** | **None** |
| **Playlist Highlights (Only if validated)** | **Option C: Separate playlist-specific highlights** (traveling with shared playlists) | **High** | **4–6 days** | **Yes** (`user_annotations.db` v6, `AnnotationBackup` v4, `.bsbplaylist` JSON) |
| **Playlist Notes Markdown UX** | **Full-screen editor (`PlaylistNoteEditorPage`) + lightweight Markdown toolbar + Write/Preview toggle** + clean stripped previews in `PlaylistEditorPage` | **Low–Medium** | **1–2 days** | **None** (Playlist notes *already* render Markdown!) |

### Bottom-Line Recommendations
1. **Playlist Highlights:** Start with **Option A (Read-only main-text highlights + visibility toggle, optionally including main-text note markers)**. Without further clarification from the requesting user, showing their existing Bible highlights inside playlists is by far the most common mental model ("I already highlighted these verses in the Bible—why did my highlights disappear when I view them in a playlist?"). It requires **zero database or backup schema changes**, preserves distraction-free presentation mode cleanly, and lays the exact word-ID mapping foundation needed if you later expand to Option B or Option C. Only build **Option C (playlist-specific highlights)** if users explicitly ask for *shareable study/sermon emphasis* that stays isolated from their personal Bible highlights.
2. **Playlist Notes Markdown Formatting:** **Strong yes—very high value for low effort.** `PlaylistPresentationPage._buildNoteView` *already* renders Playlist notes as Markdown via `flutter_markdown_plus`, so the rendering pipeline, theme stylesheet, image blocking, and link confirmation are already done. The gap is purely authoring UX: upgrading `PlaylistNoteEditorDialog` from a cramped `AlertDialog` into a full-screen editor with a compact formatting toolbar (bold, italic, strikethrough, heading, bullet/numbered list, quote, divider) and a **Write / Preview** toggle makes an already-built capability discoverable and pleasant for non-technical users—with **zero new dependencies** and **zero schema changes**.

---

# Part 1: Highlights (and Note Markers) in Playlists

## 1.1 Why the Request Is Ambiguous

When a user asks to "show highlights in the playlist," they could mean one of three very different workflows:

1. **Personal Study Continuity (Main-Text Highlights, Read-Only or Editable):**  
   *"I highlighted John 3:16 yellow in my Bible. I added John 3:16 to my 'Promises' playlist. When I open the playlist, my highlight isn't there!"*  
   Here, the playlist is a **lens over the user's Bible**—annotations belong to the canonical text and should automatically appear wherever those verses are read.
2. **Active Study Inside a Playlist (Main-Text Highlights, Editable):**  
   *"I'm reading through a playlist and want to highlight a phrase right here without tapping 'Open in Bible Reader tab' first."*  
   Still a single source of truth (the user's Bible `highlights` table), just editable from two views.
3. **Curated Presentation / Teaching Emphasis (Playlist-Specific Highlights):**  
   *"I'm preparing a sermon or small-group study playlist. I want to highlight specific phrases just for this lesson—without cluttering my personal Bible—and when I share this `.bsbplaylist` with my group, they should see my emphasis."*  
   Here, highlights belong to the **playlist item**, not the user's personal Bible.

**Product Reality Check:** In Bible apps, **#1 is the default expectation ~80% of the time** when a user says *"show highlights in the playlist"* (note the verb *"show"*, implying highlights that already exist). **#3** is a compelling power-user feature for teachers/preachers sharing playlists, but it carries dramatically higher architectural, migration, and UX complexity.

---

## 1.2 Current Architecture & Hidden Technical Constraints

`PlaylistPresentationPage` (`flutter_app/lib/ui/playlists/playlist_presentation_page.dart`) **already renders every passage using `UsfmWidget`** (lines 662–680)—the exact same rendering engine used by `ChapterText` (`flutter_app/lib/ui/text/chapter/chapter_text.dart:1923-1956`), which natively accepts `highlights: List<HighlightRange>` and `noteMarkers: List<NoteMarker>`.

However, four concrete architectural differences between `ChapterText` and `PlaylistPresentationPage` determine the real difficulty of every option:

### Constraint 1: Footnote Stripping Shifts Word IDs (`BBCCCVVVWWW`)
- **In `ChapterText`:** `UsfmLine`s are passed **unstripped** (inline `\f ... \f*` footnotes remain). When punctuation immediately follows a footnote (e.g., `eyes’\f + ...\f*?”`), `UsfmParser.getWords` tokenizes `eyes’` and `?”` as two separate `UsfmWord` tokens, incrementing `WWW` for all subsequent words in that verse. Main-text `highlights` and `notes` store these **raw (unstripped)** word IDs.
- **In `PlaylistPresentationPage`:** `_loadPassages()` calls `trimPassageLines(...)` (`playlist_presentation_page.dart:322-331`), which unconditionally calls `stripFootnotesFromLines(lines)` (`passage_trim_helper.dart:36-57, 206-211`). Stripping merges footnote-adjacent punctuation (`eyes’?”`), **shifting subsequent `WWW` word IDs down by 1+** on verses containing inline footnotes.
- **Impact:**
  - **Read-only display (Option A):** Easy to solve! `passage_trim_helper.dart:59-99` already implements `canonicalizeWordId(rawLines, rawWordId)` (raw → stripped), originally written for `AddToPlaylistSheet`. We can batch-map every raw `Highlight` / `Note` word ID in a single pass over the passage's raw `UsfmLine`s before passing `HighlightRange`s to `UsfmWidget`.
  - **Editing main-text highlights from a playlist (Option B):** Requires the **inverse mapping** (stripped → raw) so highlights created in a playlist line up cleanly in `ChapterText` without being off by 1 word on footnote-bearing verses. Writing `decanonicalizeWordId(rawLines, strippedWordId)` is straightforward (~30 lines, mirroring `canonicalizeWordId`), though it must be unit-tested carefully when a stripped word absorbed a trailing punctuation token (map end-of-range to the punctuation's raw ID so trailing punctuation stays highlighted in `ChapterText`).

### Constraint 2: Mid-Verse Trimmed Passages Zero Out `verse = 0` → `word.id = -1`
Look at `passage_trim_helper.dart:273-286`:
```dart
final wasFirstWordOfVerseTrimmed =
    startWordId != null &&
    (startWordId % 1000 > 0) &&
    (startWordId ~/ 1000 == line.bookChapterVerse);

final resolvedBookChapterVerse = wasFirstWordOfVerseTrimmed
    ? (line.bookChapterVerse ~/ 1000) * 1000 + 0 // verse 0 suppresses verse number
    : line.bookChapterVerse;
```
This creates **two compounding problems** on any playlist passage whose start is trimmed mid-verse:
1. Setting `verse = 0` causes `UsfmParser` to emit **`word.id == -1`** for every word on that starting line (`docs/designs/scripture_0_18_migration.md:325-327`). Neither `HighlightRange` nor `NoteMarker` nor `ScriptureSelectionController` can match `word.id == -1`.
2. Even if `verse` were preserved, removing leading words from `line.text` causes `UsfmParser.getWords` to start numbering kept words at **`WWW = 0`** instead of `startWordId % 1000` (shifting every word ID on that starting verse).

#### Comparing Ways to Fix Mid-Verse Trimming

| Approach | How It Works | Pros | Cons |
| :--- | :--- | :--- | :--- |
| **A. Clean fix in `scripture` package (Recommended)** | Add two optional fields to `UsfmLine` (defaulting to existing behavior): `int initialWordIndex = 0` (passed as starting offset to `UsfmParser.getWords`) and `bool showVerseNumber = true` (hides the `VerseNumberWidget` without setting `verse = 0`). | 1-to-1 canonical `BBCCCVVVWWW` IDs on *all* lines including mid-verse trims; keeps high-level `UsfmWidget`; works seamlessly for display, note markers, AND selection/editing; tiny, backwards-compatible change in `scripture`. | Requires bumping/publishing `scripture` (e.g., `^0.20.0`) and updating `pubspec.yaml`. |
| **B. `flutter_app`-only workaround (synthetic ID mapping)** | Stop setting `verse = 0` only if `UsfmWidget` hides verse numbers (can't hide only the first verse without changing `scripture`!), OR bypass `UsfmWidget` and build `PassageWidget` / `SelectableScripture` directly from pre-parsed `UsfmParser.getWords` tokens where we keep original `word.id` and omit the first `VerseNumber`. | No `scripture` release needed. | Duplicates `UsfmWidget`'s parsing, paragraph grouping, footnote/note marker injection, and selection plumbing inside `flutter_app`—brittle and high maintenance. |
| **C. Defer mid-verse starting line** | Keep `trimPassageLines` unchanged; highlights render on all untrimmed verses and all verses *after* a mid-verse trimmed starting verse, while silently omitting highlights on the trimmed starting line itself. | Zero `scripture` changes, fastest path to ship Phase 1. | Noticeable visual bug whenever a user trims a single verse mid-verse (a very common playlist action!). |

**Verdict:** Since you maintain `scripture`, **Approach A (`initialWordIndex` + `showVerseNumber` on `UsfmLine`) is dramatically cleaner** than duplicating `UsfmWidget` in `flutter_app`. It is ~30 lines of code in `scripture`, fully backwards-compatible, and permanently eliminates the `verse == 0` hack.

### Constraint 3: Multi-Chapter Playlist Items vs. Chapter-Scoped `highlights` Table
- A `PlaylistItem` `Reference` can span multiple chapters (e.g., `Luke 23:50–24:12` via `chapter` and `endChapter`).
- `AnnotationDatabaseHelper.getHighlightsForChapter(bookId, chapter)` (`annotation_database.dart:191-202`) and `AnnotationService.addHighlight` / `clearHighlightsInRange` (`annotation_service.dart:66-222`) operate strictly on a **single `(bookId, chapter)`**.
- **Impact:**
  - **Display (Option A):** Trivial—for each playlist item, query every `(bookId, c)` for `c` in `ref.chapter .. (ref.endChapter ?? ref.chapter)` (deduplicating chapter queries across the whole playlist so a playlist with 10 passages from Romans 8 only queries `(45, 8)` once!).
  - **Editing main-text highlights (Option B):** If a user selects across a chapter boundary inside a multi-chapter playlist item, we must split the selection into per-chapter `(startWordId, endWordId)` sub-ranges before calling `AnnotationService.addHighlight` / `clearHighlightsInRange`.

### Constraint 4: Interaction, Selection & Embedded Tab Layout
- **Distraction-free tap behavior:** Today, `PlaylistPresentationPage` binds `onTap` on the body, passage container, `onTapWhitespace`, and `onWordTapped` to toggle distraction-free mode (`playlist_presentation_page.dart:652-669`).
  - **Read-only highlights (Option A)** do not disturb this at all.
  - **Main-text note markers** add `onNoteTapped: _onNoteTapped` (opening `NoteViewerSheet`), which cleanly intercepts taps *only* on the note icon while keeping word/whitespace taps toggling distraction-free mode.
  - **Editable highlights (Options B & C)** require enabling `showSelectionHandles: true`, wiring `onSelectionRequested` (long-press to select verse, continued 500ms hold for word selection, matching `ChapterText`), managing **one `ScriptureSelectionController` per `PlaylistItem`** (because a single shared controller breaks if the same passage/verse appears twice in a playlist, and selecting in Item 2 must clear Item 1's selection), and rendering a sliding selection action bar.
- **Embedded tab + `AudioPlayerBottomBar`:** `PlaylistPresentationPage` runs both standalone (pushed from `PlaylistsPage`) and embedded inside `HomePage` (`home.dart:97-113`), where `HomePage` owns the `AppBar`, distraction-free toggle, and `AudioPlayerBottomBar`. Any bottom selection bar (Options B/C) or presentation toolbar toggle must integrate cleanly in *both* standalone and embedded modes!
- **Reactive updates:** `PlaylistPresentationPage` currently listens to `PlaylistService.changeNotifier` and `useBritishSpellingNotifier`, with a lazy dirty flag when `!widget.isTabActive` (`playlist_presentation_page.dart:141-194`). Adding main-text highlights means subscribing to `AnnotationService.changeNotifier` with the exact same `_annotationsDirty` pattern used in `ChapterManager` (`chapter_manager.dart:66-92`), so editing a highlight in a Bible tab immediately reflects when switching back to a playlist tab.

---

## 1.3 Detailed Option Comparison

### Option A: Show Main-Text Highlights (Read-Only) + Visibility Toggle
**What the user gets:** Highlights from the user's Bible automatically appear inside playlists (with a quick way to hide/show them for clean reading or presenting).

- **How it works:**
  1. Cache both raw `UsfmLine`s (for raw→stripped word-ID mapping) and trimmed `UsfmLine`s per `PlaylistItem.id` (or compute a lightweight `Map<int, int>` / helper during `_loadPassages`).
  2. Collect unique `(bookId, chapter)` pairs across all reference items in the playlist and fetch highlights via `AnnotationService.getHighlights(bookId, chapter)`.
  3. Map each `Highlight`'s `(startWordId, endWordId)` from raw → stripped (and if using the `scripture` fix, mid-verse trimmed lines keep real canonical IDs!), clip to the item's `[item.startWordId, item.endWordId]`, convert via `toHighlightRange(brightness)`, and pass `highlights:` to `UsfmWidget`.
  4. Subscribe to `AnnotationService.changeNotifier` (respecting `widget.isTabActive` with an `_annotationsDirty` flag).
  5. *(Optional, tiny incremental effort)* Do the exact same thing for `Note` → `NoteMarker` + `onNoteTapped` → `NoteViewerSheet`.
- **Pros:**
  - Zero DB migration, zero backup format changes, zero playlist sharing regressions.
  - Solves the most likely user expectation ("where did my Bible highlights go?").
  - Preserves distraction-free presentation UX with zero selection clutter.
  - Works seamlessly with dark/light themes (`HighlightColor.resolve(brightness)`).
  - Cleanly reusable foundation for Option B (and hybrid Option D).
- **Cons:**
  - Cannot create/edit highlights directly in the playlist (must tap `Icons.open_in_new` to jump to the Bible tab—though that button is already right next to every passage header!).
  - Highlights do not travel when sharing a `.bsbplaylist` with someone else (each recipient sees their own Bible highlights).
- **Difficulty / Effort:** **Low–Medium** (~1 day without mid-verse trim fix; ~1.5–2.5 days including the clean `scripture` `UsfmLine` update, visibility toggle, note markers, and tests).

---

### Option B: View & Edit/Create Main-Text Highlights Inside Playlists
**What the user gets:** Everything in Option A, **plus** long-pressing a verse/word in `PlaylistPresentationPage` selects text and opens a compact bottom bar (`Highlight | Copy`—or even `Highlight | Note | Copy`) that writes directly back to `AnnotationService` (syncing immediately with the main Bible reader).

- **Additional work beyond Option A:**
  1. **Per-item `ScriptureSelectionController` registry** (`Map<String, ScriptureSelectionController>`), clearing other items whenever one acquires a selection, and clearing on tap/tab-deactivate.
  2. **Inverse word-ID mapping (`decanonicalizeWordId`)**: Convert stripped/rendered selection `(startId, endId)` back to raw `ChapterText` word IDs before calling `AnnotationService.addHighlight` / `clearHighlightsInRange`.
  3. **Mid-verse trim fix becomes mandatory** (otherwise users can't select/highlight words on a mid-verse trimmed starting line).
  4. **Cross-chapter selection splitting**: If a selection spans chapters inside a multi-chapter passage, split into per-chapter ranges before saving to `AnnotationService`.
  5. **Selection Bottom Bar & `HighlightPaletteSheet`**: Reuse `HighlightPaletteSheet` (`highlight_palette_sheet.dart`) and mirror the sliding bottom bar from `TextScreen` (`text_screen.dart:677-745`), ensuring it layers properly above `SafeArea` in both standalone and embedded `HomePage` tabs.
  6. **Long-press gesture handling**: Port the 500ms verse→word escalation (`_handlePointerDown/Move/Up`, `_handleSelectionRequested`) or extract a shared mixin/helper from `ChapterText` so Bible reader and Playlist selection feel identical.
- **Pros:**
  - Single source of truth—no confusion about "which highlight layer am I editing?"
  - Still **zero DB schema or backup format changes**.
  - Big ergonomic win for users who study inside topical playlists (e.g., reading a study list and highlighting as they go).
  - Unlocks `Copy` and `Add Note` from playlists almost for free!
- **Cons:**
  - Noticeably more UI/gesture surface area in `PlaylistPresentationPage` (needs care not to interfere with `ListView` scrolling, distraction-free tap, or `HomePage`'s bottom audio bar).
  - Still doesn't allow sharing highlights inside a `.bsbplaylist`.
  - Subtle edge case: if a user highlights a trimmed phrase in a playlist, it appears in their main Bible too—usually desired, occasionally surprising if they expected playlist-only emphasis.
- **Difficulty / Effort:** **Medium–High** (~2–3 additional days on top of Option A; ~4–5 days total).

---

### Option C: Separate Playlist-Specific Highlights (Travel with Shared Playlists)
**What the user gets:** Highlights scoped strictly to a specific `PlaylistItem` (e.g., a teacher highlights three key phrases in a sermon playlist without touching their personal Bible highlights, and when they share the `.bsbplaylist` or `bsb://playlist?data=...` link, recipients get those highlights too).

- **Architecture & Hidden Pitfalls:**
  1. **Database Schema Migration (`user_annotations.db` v5 → v6):**
     - **Option C1 (JSON column on `playlist_items`):** Add `highlights_json TEXT` to `playlist_items`. *Big advantage:* `AnnotationDatabaseHelper._savePlaylistInTxn` (`annotation_database.dart:688-710`) currently **deletes all `playlist_items` for a playlist and re-inserts them on every save** (including reorder, edit, or title change!). Storing highlights as a serialized list directly on `PlaylistItem` (e.g., `List<PlaylistHighlight>`) automatically survives `savePlaylist`, `copyWithFreshIds`, JSON serialization, and `AnnotationBackup` without fragile cascade/orphan bugs!
     - **Option C2 (Separate `playlist_item_highlights` table):** Normalized SQL, but `_savePlaylistInTxn` currently wipes `playlist_items`, which would `ON DELETE CASCADE` all highlights unless `_savePlaylistInTxn` is refactored to diff/upsert items instead of delete-all-and-reinsert.
     - Therefore, if Option C is ever built, **embedding `List<PlaylistHighlight>` on `PlaylistItem` (JSON column in SQLite + array in `.bsbplaylist`)** is far safer than a separate table.
  2. **Overlap/Merge Logic Duplication:** You need the same overlap-merging/splitting/clearing logic as `AnnotationService.addHighlight` (`annotation_service.dart:66-222`), extracted into a pure Dart range-merger usable by both `AnnotationService` and `PlaylistItem` highlights (and because a `PlaylistItem` can span multiple chapters, range merging operates across the item's full canonical word-ID range rather than a single chapter!).
  3. **Playlist Sharing & Payload Limits:**
     - `PlaylistShareHandler` (`playlist_share_handler.dart:54-56`) enforces `maxCompressedBytes = 256 KB` and `maxInflatedBytes = 1 MB` for URL share codes (`bsb://playlist?data=...`), and `2 MB` for `.bsbplaylist` files.
     - Keep `PlaylistHighlight` compact (`{s: startWordId, e: endWordId, c: colorName}` or `{start_word_id, end_word_id, color}`)—no redundant text snippets or timestamps needed per highlight—so even 100 highlights add <1 KB compressed.
     - **Backwards compatibility:** Older app versions ignore unknown keys in `PlaylistItem.fromMap`, so old apps can still import newer playlists cleanly (just without highlights). `AnnotationBackup` must bump `currentVersion` from `3` to `4` (or keep v3 if `highlights` is an optional field on `PlaylistItem`, though bumping version is cleaner if you want older apps to warn on restore).
  4. **Editing Interaction & Re-trimming Hazard:**
     - Requires the **entire selection + bottom bar + mid-verse trim machinery from Option B**.
     - **Re-trimming edge case:** If a user edits a passage in `PlaylistEditorPage` (changes verse range or trims it further), any playlist highlights falling outside the new `[startWordId, endWordId]` must be clipped or pruned.
     - **Word-ID coordinate system:** Because `PlaylistItem.startWordId`/`endWordId` already store **canonical (footnote-stripped)** word IDs, `PlaylistHighlight` should also store canonical stripped word IDs—avoiding raw↔stripped conversion *for playlist highlights*, though still requiring the `scripture` mid-verse trim fix.
  5. **UX Conflict with Main-Text Highlights:**
     - What if a user has *both* personal Bible highlights and playlist highlights? Three possible rules:
       - *Layered (Recommended if hybrid):* Show playlist highlights on top of main-text highlights (playlist highlight wins on overlapping words), with a toggle to hide personal Bible highlights.
       - *Mutually exclusive:* If a playlist has its own highlights, suppress main-text highlights automatically.
       - *Strictly separate:* Playlists never show main-text highlights at all (bad for the 80% user who just wanted to see their Bible highlights!).
- **Pros:**
  - Unlocks a genuinely unique teaching/preaching/small-group sharing workflow (highlighted study guides!).
  - Keeps personal Bible highlights clean and separate from temporary sermon/lesson emphasis.
- **Cons:**
  - **Highest complexity by far:** DB migration, backup versioning, share format validation, selection UI, re-trim clipping, and dual-layer UX mental model ("Why didn't this highlight show up in my main Bible?").
  - High risk of building the *wrong* thing if the user actually just wanted to see their existing Bible highlights.
- **Difficulty / Effort:** **High** (~4–6 days, plus careful migration/import/export testing).

---

### Option D: Hybrid / Phased Path (Recommended Architecture)
Options A, B, and C are **not mutually exclusive**—they stack cleanly if you design the presentation layer with a thin `PlaylistHighlightProvider` / resolution step:

1. **Phase 1 (Ship Now):** **Option A** — Read-only main-text highlights (+ optional main-text note markers) + visibility toggle + clean `scripture` mid-verse trim fix.
2. **Phase 2 (If users ask to highlight while reading playlists):** **Option B** — Add per-item selection + bottom bar + inverse word-ID mapping to edit main-text highlights directly.
3. **Phase 3 (Only if users specifically request shareable / separate playlist emphasis):** **Option C** — Add optional `List<PlaylistHighlight>` on `PlaylistItem` with a layered display rule (playlist highlights take precedence over main-text highlights on overlap; toggle lets presenters show "Playlist highlights only" vs. "Include my Bible highlights" vs. "Hide all").

---

## 1.4 Evaluating Main-Text Note Markers Alongside Highlights

Once Option A's word-ID mapping and `AnnotationService` subscription are in place, **showing main-text `NoteMarker`s in playlists is almost free (~0.5 day extra)**:

- **How it works:**
  - Fetch `AnnotationService.getNotes(bookId, chapter)` in the same `Future.wait` batch as highlights.
  - Map each `Note.endWordId` from raw → stripped, keep notes whose anchor falls within `[item.startWordId, item.endWordId]`, and pass `noteMarkers:` to `UsfmWidget`.
  - Pass `onNoteTapped: _onNoteTapped` to `UsfmWidget`, opening the existing `NoteViewerSheet` (`note_viewer_sheet.dart`)—which already supports reading, editing, and deleting the note!
  - Because playlists strip footnotes (`stripFootnotesFromLines`), there are **no footnote-vs-note ambiguity collisions** (`onAmbiguousTapped` is not even needed).
- **UX consideration:** For someone presenting a playlist on a projector or reading aloud, inline note icons might feel noisier than subtle color highlights. Two clean solutions:
  - Tie both highlights and note markers to a single "Show my annotations" toggle (simplest), **or**
  - Provide independent toggles in Settings ("Show Bible highlights in playlists" / "Show Bible notes in playlists") with a single quick hide/show eye icon in presentation mode.

---

## 1.5 Visibility Controls for Distraction-Free Presentation Mode

Playlists have a dedicated distraction-free mode (`_isDistractionFree` in `PlaylistPresentationPage` / `HomePage`), commonly used for reading aloud, preaching, or sharing a screen. Showing personal highlights *always* without an off-switch can hurt that workflow.

**Recommended 2-tier visibility control:**
1. **Global Default (`UserSettings` + `AppState`):**  
   A boolean setting `showHighlightsInPlaylists` (default **`true`**—so users immediately discover the feature when they already have highlights, and users with zero highlights see no visual change at all). Optionally a companion `showNotesInPlaylists` (default `true` or `false` depending on how minimal you want presentation mode).
2. **Quick Toggle in Presentation Mode:**
   - **Standalone `PlaylistPresentationPage`:** An `IconButton` in the `AppBar` next to the Edit button (e.g., `Icons.format_color_fill` / `Icons.highlight_outlined` or a subtle overflow item `"Hide highlights"` / `"Show highlights"`).
   - **Embedded `HomePage` playlist tab:** Put the toggle in `HomePage`'s existing overflow/AppBar actions when the active tab is a playlist tab (`home.dart`), so both standalone and tab views behave identically.
   - **Session vs. Per-Playlist Persistence:** Start with a **session override** (or updating the global default) rather than persisting a per-playlist boolean column in SQLite. That keeps the DB schema untouched in Phase 1 while still letting a presenter hide highlights in 1 tap. If Option C is ever added, per-playlist visibility preferences can be stored alongside playlist highlights in that migration.

---

## 1.6 Playlist Highlights Comparison Matrix

| Criterion | Option A: Main-Text (Read-Only) | Option B: Main-Text (View + Edit) | Option C: Separate Playlist Highlights |
| :--- | :---: | :---: | :---: |
| **Matches "show highlights in playlist"?** | **Exact match** | Strong match | Partial (only if user meant separate/shareable) |
| **Implementation Difficulty** | **Low–Medium** | **Medium–High** | **High** |
| **Estimated Effort** | **1–2.5 days** | **4–5 days total** | **4–6 days** |
| **DB / Backup Migration** | None | None | Required (`db` v6, backup v4) |
| **`.bsbplaylist` Sharing Impact** | None | None | Must serialize, validate, stay under 256 KB URL cap |
| **Needs `scripture` mid-verse trim fix?** | Recommended (cleaner) | **Mandatory** | **Mandatory** |
| **Needs inverse raw↔stripped ID map?** | No (raw→stripped only) | **Yes** | No (stores stripped IDs directly) |
| **Distraction-free UX impact** | Minimal (clean toggle) | Moderate (selection handles + bottom bar) | High (selection bar + 2-layer mental model) |
| **Desktop Bonus Effort** | Free | Small (mouse drag selection already in `scripture`) | Small (same) |

### Tip Before Starting Implementation
Because the user gave minimal context, a single quick reply to them can confirm whether Phase 1 is all they ever need:
> *"When you say showing highlights in a playlist, are you hoping to see the highlights you already made in the main Bible text, or to create separate highlights just for that playlist (for example, to share with others)?"*

Even if you don't hear back, **Option A is the safest, highest-ROI move** because it ships fast, never requires a risky schema migration, and is 100% forward-compatible with Options B and C.

---

# Part 2: Markdown Formatting for Playlist Notes

## 2.1 Surprising Codebase Reality: Rendering Already Exists!

Inspecting the codebase reveals a crucial head start:

1. **Playlist notes ALREADY render Markdown** in `PlaylistPresentationPage._buildNoteView` (`flutter_app/lib/ui/playlists/playlist_presentation_page.dart:701-754`) using `flutter_markdown_plus: ^1.0.12` (`MarkdownBody`) and the app's custom `markdownStyleSheetFromTheme(theme)` (`flutter_app/lib/ui/shared/markdown_style.dart`).
2. **Security & `material_ui` workarounds are already solved:**
   - Custom `markdownStyleSheetFromTheme(theme)` avoids `MarkdownStyleSheet.fromTheme` (which breaks with `package:material_ui`).
   - Wrapping `MarkdownBody` in `SelectionArea` instead of `MarkdownBody(selectable: true)` avoids `No MaterialLocalizations found` crashes (`lexicon_markdown_view.dart:35-40`).
   - Custom `imageBuilder` blocks remote image loads (preventing tracking pixels/network calls) and renders alt/title fallback text.
   - `_handleNoteLinkTap` restricts links to `http`/`https` and shows an `AlertDialog` confirmation before opening.
3. **Where the experience currently falls short:**
   - `PlaylistNoteEditorDialog` (`flutter_app/lib/ui/playlists/widgets/playlist_note_editor_dialog.dart`) is a cramped `AlertDialog` with a plain 3–6 line `TextField`. Users have **zero indication** that Markdown is supported, no formatting buttons, and no way to preview their formatting before saving and exiting the editor!
   - `PlaylistEditorPage._buildNoteTile` (`flutter_app/lib/ui/playlists/playlist_editor_page.dart:456-478`) renders raw `item.noteText` in the 2-line subtitle, so formatted notes leak ugly raw syntax like `## **Introduction**` and `> - point 1`.

---

## 2.2 Evaluation: Is This a Good Idea?

**Yes—it's a clear win and one of the best effort-to-impact polish improvements available in the app.**

- **Why it fits Playlists especially well:** Playlist notes act as sermon outlines, study questions, transition commentary, and devotional headers between Scripture passages. Formatting (headings, **bold** emphasis, *italics*, bullet/numbered lists, blockquotes, and horizontal dividers) dramatically improves readability in `PlaylistPresentationPage`—especially on mobile screens and when playlists are shared with others.
- **Why keeping plain Markdown underneath (instead of rich-text JSON/Delta) is the right call:**
  - **Zero migration:** Existing playlist notes, `.bsbplaylist` files, `bsb://playlist` compressed URLs, and `AnnotationBackup` JSON/Markdown exports stay 100% compatible.
  - **Zero new dependencies:** `flutter_markdown_plus` is already bundled. No heavy WYSIWYG dependency (`flutter_quill`, `fleather`, `appflowy_editor`) that would conflict with `package:material_ui` or inflate app size.
  - **Human-readable & portable:** Users who know Markdown can type it directly; users who don't can tap toolbar icons and still get clean, portable text.

---

## 2.3 Recommended Authoring UX & Architecture

### Target Formatting Features
Keep the toolbar focused and uncluttered for mobile screens:

| Toolbar Action | Icon | Markdown Inserted / Toggled | Behavior |
| :--- | :--- | :--- | :--- |
| **Bold** | `Icons.format_bold` | `**selection**` | Wraps/unwraps selection; if collapsed, inserts `****` and places caret between them |
| **Italic** | `Icons.format_italic` | `*selection*` | Wraps/unwraps selection (careful not to confuse `*` with `**`) |
| **Strikethrough** | `Icons.format_strikethrough` | `~~selection~~` | Wraps/unwraps selection |
| **Heading** | `Icons.title` | `# ` → `## ` → `### ` → *(none)* | Cycles heading level on current line(s) |
| **Bulleted List** | `Icons.format_list_bulleted` | `- ` | Toggles `- ` prefix on each selected line |
| **Numbered List** | `Icons.format_list_numbered` | `1. `, `2. `, … | Toggles incremental numbering on selected lines |
| **Blockquote** | `Icons.format_quote` | `> ` | Toggles `> ` prefix on selected lines |
| **Horizontal Rule** | `Icons.horizontal_rule` | `\n---\n` | Inserts a divider on its own line (with blank lines around it so it doesn't turn the previous line into a Setext heading!) |

> **Subtle Markdown Gotcha:** Inserting `---` directly under a line of text without a preceding blank line turns that line into an `<h2>` Setext heading in CommonMark! The helper must ensure a blank line before `---` whenever the preceding line is non-empty.

### Editor Surface: Upgrade from `AlertDialog` to Full-Screen `PlaylistNoteEditorPage`
The current `PlaylistNoteEditorDialog` (`AlertDialog`, `maxLines: 6`) works for 1-sentence plain notes, but becomes painful on phones once you add a formatting toolbar and a Write/Preview toggle above the soft keyboard.

**Recommended layout (`PlaylistNoteEditorPage`, pushed as a full-screen Material route):**
- **AppBar:** Close (`X`) with existing `_confirmDiscard()` dirty guard, title (`Edit Note` / `Add Note`), segmented **Write / Preview** toggle (or `Icons.visibility_outlined` / `Icons.edit_outlined`), Delete action (when editing), and **Save** button.
- **Write Mode:**
  - Optional **Title** `TextField` at the top (collapsible/scrollable with content).
  - **Expanded multi-line `TextField`** (`expands: true` or generous scrollable area) filling all remaining space above the keyboard.
  - **Sticky Single-Row Scrollable Formatting Toolbar** pinned right above the keyboard (`bottom` inside `SafeArea` / `viewInsets.bottom`), horizontally scrollable (`SingleChildScrollView(scrollDirection: Axis.horizontal)`) with 44–48px touch targets and `Tooltip`s (which double as discoverability hints on long-press/hover, e.g., `"Bold"`).
- **Preview Mode:**
  - Renders the exact same extracted **`PlaylistNoteMarkdownView`** widget used by `PlaylistPresentationPage._buildNoteView` (wrapped in `SelectionArea`, using `markdownStyleSheetFromTheme`, safe `imageBuilder`, and `_handleNoteLinkTap`), including the optional note title above it—so preview matches presentation mode 1:1.
- **Desktop Bonus (~15 lines of code):**
  - Wrap the editor in `CallbackShortcuts` supporting `Cmd/Ctrl + B` (bold), `Cmd/Ctrl + I` (italic), `Cmd/Ctrl + Shift + X` (strikethrough), and `Cmd/Ctrl + Enter` (save).

### Pure Dart Formatting Helper (`MarkdownFormatHelper`)
Keep all text-editing logic in a pure Dart helper operating on `TextEditingValue` (taking `(text, selection)` and returning a new `TextEditingValue`):
- `toggleInline(TextEditingValue value, String marker)` — handles collapsed caret, selected range, and unwrapping when already wrapped (including when the user selected the inner word without the markers, e.g., selecting `hello` inside `**hello**` unwraps cleanly!).
- `toggleLinePrefix(TextEditingValue value, String prefix)` / `cycleHeading(TextEditingValue value)` / `toggleNumberedList(TextEditingValue value)` — handles single-line and multi-line selections, preserving caret/selection offsets accurately.
- `insertHorizontalRule(TextEditingValue value)` — guarantees blank-line separation from prior text.
- *(Optional polish)* **Smart list continuation on Enter:** If the user presses Enter at the end of `- item`, automatically insert `- ` on the next line; pressing Enter on an empty `- ` removes the bullet. Very pleasant on mobile keyboards!
- Because it operates purely on `TextEditingValue`, every edge case can be exhaustively unit-tested in `flutter_app/test/` without needing widget pump overhead.

### Clean Note Previews in `PlaylistEditorPage`
In `PlaylistEditorPage._buildNoteTile` (`playlist_editor_page.dart:456-478`), replace raw `item.noteText ?? ''` in the 2-line `subtitle` with a lightweight `stripMarkdownToPlainText(String md)` helper (removes leading `#`s, `>` quotes, `- ` / `1. ` list markers, `**`/`*`/`~~` inline markers, `---` rules, and collapses blank lines) so note cards read cleanly while editing a playlist.

### Export & Backup Check
- **JSON Backup (`AnnotationBackup`) & Sharing (`.bsbplaylist`, `bsb://playlist`):** No changes needed; `note_text` is already a UTF-8 Markdown string.
- **Markdown Export (`AnnotationBackup.toMarkdown()` in `annotation_backup.dart:239-250`):** Playlist notes are currently emitted inside a blockquote (`_formatBlockquote(...)`). Basic Markdown (`**bold**`, `*italic*`, `- lists`, `> nested quotes`) renders cleanly inside a Markdown blockquote, and headings inside a blockquote won't collide with the export file's `## Playlists` / `### Title` outline.

---

## 2.4 Alternatives Considered for Playlist Note Editing

| Approach | Pros | Cons | Verdict |
| :--- | :--- | :--- | :--- |
| **1. Keep `AlertDialog` + add tiny toolbar row** | Smallest diff (~0.5–1 day). | Cramped on phones when keyboard is open (barely 2–3 lines of visible text); awkward for previewing longer outlines. | Viable fallback if minimizing UI churn, but noticeably worse mobile UX. |
| **2. Full-screen `PlaylistNoteEditorPage` + custom lightweight toolbar + Write/Preview toggle** | Comfortable mobile typing; zero new dependencies; 100% compatible with `material_ui` and existing `MarkdownBody`; easy to unit-test; desktop shortcuts come nearly free. | Slightly more UI boilerplate than a dialog (~1–2 days total). | **Recommended** |
| **3. WYSIWYG rich-text editor package (`flutter_quill` / `fleather` / `super_editor`)** | Users never see `**` or `#` markers. | Heavy dependency footprint; frequent breakage with `package:material_ui` (expects `flutter/material.dart`); fragile Delta ↔ Markdown round-tripping; overkill for simple study notes. | **Not recommended** |

---

# Part 3: Recommended Roadmap & Sequencing

If you plan to tackle both areas, here is the highest value-to-effort order:

1. **Step 1 — Playlist Notes Markdown Authoring (`~1–2 days`)**
   - Extract shared `PlaylistNoteMarkdownView` from `PlaylistPresentationPage._buildNoteView`.
   - Build pure Dart `MarkdownFormatHelper` + `stripMarkdownToPlainText` with full unit tests.
   - Replace `PlaylistNoteEditorDialog` with `PlaylistNoteEditorPage` (toolbar + Write/Preview toggle + discard guard + desktop shortcuts).
   - Clean up `PlaylistEditorPage._buildNoteTile` previews.
   - *Zero external package or DB changes; immediate, unambiguous user value.*

2. **Step 2 — Playlist Highlights Phase 1: Read-Only Main-Text Highlights & Note Markers (`~1.5–2.5 days`)**
   - Add optional `initialWordIndex` + `showVerseNumber` to `UsfmLine` in `scripture` (removing the `verse = 0` → `word.id = -1` limitation in `trimPassageLines`).
   - Add raw→stripped batch highlight & note-marker mapping in `passage_trim_helper.dart`.
   - Wire `AnnotationService` loading + `changeNotifier` (with `_annotationsDirty` tab-awareness) into `PlaylistPresentationPage`.
   - Add `showHighlightsInPlaylists` global setting (`UserSettings` / `AppState`) + quick presentation toggle in both standalone and embedded `HomePage` AppBars.
   - Wire `onNoteTapped` → `NoteViewerSheet` if including main-text note markers.

3. **Step 3 — Validate User Feedback Before Going Further**
   - If users ask *"Can I highlight directly inside a playlist?"* → build **Option B** (per-item selection + inverse ID map + bottom bar, ~2–3 days, still zero DB migration).
   - Only if users explicitly ask for *"highlights that only live in this playlist and share with others"* → build **Option C** (embedded `List<PlaylistHighlight>` on `PlaylistItem`, DB v6 migration, layered conflict rules, ~4–6 days).
