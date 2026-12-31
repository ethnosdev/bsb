# Implementation Plan: Playlist Notes Markdown UX & Playlist Main-Text Highlights (Phase 1)

**Date:** December 31, 2026  
**Based on:** [playlist_highlights_and_markdown_notes_evaluation.md](playlist_highlights_and_markdown_notes_evaluation.md)  
**Scope:** Two independent, shippable tracks implementing the evaluation's bottom-line recommendations:
- **Track 1:** Playlist Notes Markdown Authoring UX (full-screen editor, lightweight formatting toolbar, Write/Preview toggle, clean note tile previews; Scripture notes stay plain text).
- **Track 2:** Playlist Highlights Phase 1 (read-only main-text highlights + main-text note markers + visibility controls + clean `scripture` mid-verse trim fix).

No database migrations (`user_annotations.db` stays at v5), no `AnnotationBackup` schema bump, and no new pub dependencies are required for either track.

---

## Track 1: Playlist Notes Markdown Authoring UX

**Goal:** Make the Markdown rendering already present in `PlaylistPresentationPage._buildNoteView` easy to write for non-technical users on mobile (with desktop keyboard shortcuts as a bonus) and clean up raw Markdown syntax in `PlaylistEditorPage` note tiles.

### Step 1.1 — Extract Shared Playlist Note Markdown Renderer
**New file:** `flutter_app/lib/ui/playlists/widgets/playlist_note_markdown_view.dart`  
**Modified file:** `flutter_app/lib/ui/playlists/playlist_presentation_page.dart`

- Extract the `MarkdownBody` + `imageBuilder` + `_handleNoteLinkTap` + note title column from `PlaylistPresentationPage._buildNoteView` (`playlist_presentation_page.dart:683-778`) into a reusable `PlaylistNoteMarkdownView` widget:
  ```dart
  class PlaylistNoteMarkdownView extends StatelessWidget {
    const PlaylistNoteMarkdownView({
      super.key,
      this.title,
      required this.data,
      required this.textSize,
      this.selectable = false,
      this.textColor,
    });
  }
  ```
- Reuse existing `markdownStyleSheetFromTheme(theme)` (`flutter_app/lib/ui/shared/markdown_style.dart`) with the same `noteColor` (`textColor ?? theme.colorScheme.primary`), `textSize * 0.95` body scaling, safe `imageBuilder` (no remote image fetches), and `http`/`https` confirmation dialog on link tap.
- When `selectable == true` (used in editor preview if desired), wrap `MarkdownBody` in `material_ui`'s `SelectionArea`—**never** `MarkdownBody(selectable: true)` (which throws `No MaterialLocalizations found` under `package:material_ui`).
- Update `PlaylistPresentationPage._buildNoteView` to delegate directly to `PlaylistNoteMarkdownView` (zero visual regression in presentation mode).

### Step 1.2 — Pure Dart Markdown Formatting & Plain-Text Stripping Helpers
**New file:** `flutter_app/lib/ui/playlists/widgets/markdown_format_helper.dart`

Implement pure, stateless helpers operating on `TextEditingValue` and `String`:

1. **Inline toggles:**
   - `toggleBold(TextEditingValue value)` → `**`
   - `toggleItalic(TextEditingValue value)` → `*` (handles distinguishing `*` from `**` / `***` so bold isn't corrupted when toggling italic)
   - `toggleStrikethrough(TextEditingValue value)` → `~~`
   - Rules:
     - Collapsed caret: inserts `<marker><marker>` and places caret in the middle (or unwraps if caret sits right between empty markers).
     - Non-empty selection: if selection itself starts & ends with `<marker>`, unwraps; if characters immediately outside the selection are `<marker>` (user selected the inner word), unwraps those outer markers; otherwise wraps and keeps the inner text selected.
2. **Block / line toggles:**
   - `cycleHeading(TextEditingValue value)` — cycles active line(s) through `# ` → `## ` → `### ` → *(no heading prefix)*, stripping any conflicting list/quote prefix if needed or toggling cleanly per line.
   - `toggleBulletedList(TextEditingValue value)` — toggles `- ` across all lines touched by the selection (if every non-empty selected line already starts with `- `, removes `- `; otherwise adds `- ` to lines lacking it, replacing `1. ` if switching list styles).
   - `toggleNumberedList(TextEditingValue value)` — toggles `1. `, `2. `, … across selected lines.
   - `toggleBlockquote(TextEditingValue value)` — toggles `> ` across selected lines.
3. **Divider insertion:**
   - `insertHorizontalRule(TextEditingValue value)` — inserts `---` on its own line with a preceding blank line whenever the line before it is non-empty (preventing CommonMark Setext `<h2>` conversion) and a trailing newline, placing the caret on the new line below.
4. **Smart Enter continuation (optional `TextInputFormatter` or helper):**
   - `handleNewlineContinuation(TextEditingValue oldValue, TextEditingValue newValue)` — when pressing Enter at the end of a non-empty `- item`, `1. item`, or `> quote`, auto-inserts `- `, `2. `, or `> ` on the next line; pressing Enter on an empty prefix (`- `, `1. `, `> `) clears the prefix instead.
5. **Compact preview stripper:**
   - `stripMarkdownToPlainText(String markdown)` — strips ATX headings (`# `), blockquote prefixes (`> `), unordered/ordered list markers (`- `, `* `, `1. `), horizontal rules (`---`, `***`, `___`), inline emphasis (`**`, `__`, `*`, `_`, `~~`, `` ` ``), and `[label](url)` → `label`, collapsing extra whitespace/newlines into clean readable prose for 2-line tile subtitles.

### Step 1.3 — Full-Screen `PlaylistNoteEditorPage` (Replacing Cramped `AlertDialog`)
**New file:** `flutter_app/lib/ui/playlists/widgets/playlist_note_editor_page.dart`  
**Modified files:**
- `flutter_app/lib/ui/playlists/playlist_editor_page.dart`
- `flutter_app/lib/ui/playlists/widgets/playlist_note_editor_dialog.dart` (either remove once replaced or keep `PlaylistNoteEditorResult` exported / migrated cleanly)

- **API:** Keep the exact result shape (`PlaylistNoteEditorResult(title, text, isDeleted)`) and a static `PlaylistNoteEditorPage.show(BuildContext context, {String? initialTitle, String? initialText, bool isEditing = false})` pushing a `MaterialPageRoute` (with `fullscreenDialog: true`).
- **AppBar:**
  - Close button (`Icons.close`) guarded by `PopScope` + `_confirmDiscard()` whenever `_isDirty` is true (preserving existing unsaved-change protection).
  - Title: `Add Note` / `Edit Note`.
  - **Write / Preview** toggle action (e.g., `IconButton` switching between `Icons.visibility_outlined` `"Preview"` and `Icons.edit_outlined` `"Edit"`, or a compact `SegmentedButton`).
  - Delete button (`Icons.delete_outline`) when `isEditing == true`, with existing confirmation dialog.
  - Primary `FilledButton` / `TextButton` **`Save`** action, disabled when `_textController.text.trim().isEmpty`.
- **Write Mode Body:**
  - Optional Title `TextField` (`labelText: 'Title (optional)'`, no `hintText`).
  - Expanded multi-line Markdown body `TextField` (`labelText: 'Note'`, no `hintText`, `maxLines: null`, `expands: true`, `textAlignVertical: TextAlignVertical.top`, `keyboardType: TextInputType.multiline`, `textCapitalization: TextCapitalization.sentences`), autofocused for new notes.
  - **Sticky Single-Row Scrollable Formatting Toolbar** docked above the soft keyboard (`bottomSheet` or bottom of `Column` inside `Scaffold(resizeToAvoidBottomInset: true)` + `SafeArea(top: false)`):
    - `SingleChildScrollView(scrollDirection: Axis.horizontal)` containing 8 compact `IconButton`s (44×44 touch targets, each with descriptive `tooltip`):
      1. Bold (`Icons.format_bold`)
      2. Italic (`Icons.format_italic`)
      3. Strikethrough (`Icons.format_strikethrough`)
      4. Heading (`Icons.title`)
      5. Bulleted list (`Icons.format_list_bulleted`)
      6. Numbered list (`Icons.format_list_numbered`)
      7. Blockquote (`Icons.format_quote`)
      8. Horizontal rule (`Icons.horizontal_rule`)
    - Each button applies the corresponding `MarkdownFormatHelper` transform to `_textController.value` and keeps focus on the body `TextField` (disabled when focus is in the Title field so tapping Bold doesn't accidentally mutate the body unexpectedly—or explicitly transfers focus to body).
- **Preview Mode Body:**
  - Scrollable `Padding` rendering `PlaylistNoteMarkdownView(title: ..., data: _textController.text, textSize: currentTextSize)` (using `AppState.textSizeNotifier.value` when registered, falling back to `FontScale.defaultBaseSize`), or a muted `"Nothing to preview yet"` message if blank.
- **Desktop Keyboard Shortcuts Bonus:**
  - Wrap the editor body in `CallbackShortcuts`:
    - `Cmd/Ctrl + B` → Bold
    - `Cmd/Ctrl + I` → Italic
    - `Cmd/Ctrl + Shift + X` → Strikethrough
    - `Cmd/Ctrl + Enter` → Save (when non-blank)

### Step 1.4 — Clean Note Previews in `PlaylistEditorPage`
**Modified file:** `flutter_app/lib/ui/playlists/playlist_editor_page.dart`

- Update `_addNote()` and `_editNote()` (`playlist_editor_page.dart:168-199`) to call `PlaylistNoteEditorPage.show(...)`.
- Update `_buildNoteTile` (`playlist_editor_page.dart:456-478`) to display `stripMarkdownToPlainText(item.noteText ?? '')` in the 2-line `subtitle`.

### Step 1.5 — Track 1 Tests
- **New unit tests:** `flutter_app/test/markdown_format_helper_test.dart`
  - Every inline toggle (collapsed, wrapped, unwrapped, outer-wrapped, bold+italic interaction).
  - Heading cycling (`#` → `##` → `###` → none) on single & multi-line selections.
  - Bulleted/numbered list toggling, switching between bulleted and numbered, blockquote toggling.
  - Horizontal rule blank-line safety (never creates a Setext heading).
  - Smart Enter list continuation and empty-item exit.
  - `stripMarkdownToPlainText` across headings, bold/italic/strikethrough, lists, blockquotes, horizontal rules, and links.
- **New widget tests:** `flutter_app/test/playlist_note_editor_page_test.dart`
  - Toolbar buttons mutate text and preserve caret/selection.
  - Write ↔ Preview toggle renders `MarkdownBody` without `material_ui` crashes.
  - Save disabled on blank/whitespace, dirty discard guard, delete flow, desktop shortcut (`Ctrl+B` / `Cmd+B`).
- **Updated existing tests:** `flutter_app/test/playlist_editor_test.dart`
  - Update the `AlertDialog` descendant finder (`playlist_editor_test.dart:113-122`) to match `PlaylistNoteEditorPage`, and add a test verifying formatted Markdown note tiles display stripped plain-text previews in `PlaylistEditorPage`.

---

## Track 2: Playlist Highlights Phase 1 (Main-Text Highlights + Note Markers + Visibility Controls)

**Goal:** Automatically display the user's existing Bible highlights (and main-text note markers, tapping to open `NoteViewerSheet`) inside `PlaylistPresentationPage`—including on mid-verse trimmed passages—with a global default setting and a 1-tap presentation toggle.

### Step 2.1 — Clean Mid-Verse Trim Fix in `scripture` Package
**Target repo:** `../scripture` (bump to next minor/patch version, e.g., `^0.20.0`)  
**Modified files in `bsb`:** `flutter_app/pubspec.yaml`, `database_builder/pubspec.yaml`, `flutter_app/lib/ui/playlists/widgets/passage_trim_helper.dart`

1. **In `scripture` (`UsfmLine` & `UsfmParser`):**
   - Add two backwards-compatible optional fields to `UsfmLine`:
     ```dart
     class UsfmLine {
       final int bookChapterVerse;
       final String text;
       final ParagraphFormat format;
       final int initialWordIndex;   // default: 0
       final bool showVerseNumber;   // default: true
     }
     ```
   - In `UsfmParser.parse(...)`:
     - When starting a new verse on a `UsfmLine`, initialize `currentWordOffset = line.initialWordIndex` (instead of unconditionally `0`) so trimmed lines start numbering at their true canonical `WWW` index!
     - Only emit a `VerseNumber` element when `line.showVerseNumber == true` (in addition to existing `verse > 0` / `showVerseNumbers` checks).
   - Add unit & widget tests in `scripture` verifying:
     - `UsfmLine(bookChapterVerse: 40005015, text: 'do people light a lamp', format: ParagraphFormat.p, initialWordIndex: 1, showVerseNumber: false)` suppresses `VerseNumberWidget` AND assigns word IDs `40005015001 .. 40005015005` AND matches `HighlightRange(startId: 40005015001, endId: 40005015005, ...)` and `NoteMarker(id: 'n1', wordId: 40005015005)`.
   - Publish/bump `scripture` and update constraints in `flutter_app/pubspec.yaml` and `database_builder/pubspec.yaml`.

2. **In `flutter_app/lib/ui/playlists/widgets/passage_trim_helper.dart`:**
   - Replace the `verse = 0` hack in `trimPassageLines` (`passage_trim_helper.dart:273-288`) with:
     ```dart
     final firstKeptWordIndex = keptWords.first.$1.id % 1000;
     final wasFirstWordOfVerseTrimmed =
         startWordId != null &&
         (startWordId % 1000 > 0) &&
         (startWordId ~/ 1000 == line.bookChapterVerse);

     trimmedLines.add(
       UsfmLine(
         bookChapterVerse: line.bookChapterVerse,
         text: trimmedText,
         format: line.format,
         initialWordIndex: firstKeptWordIndex,
         showVerseNumber: !wasFirstWordOfVerseTrimmed,
       ),
     );
     ```
   - *(Note: Verify multi-line verses—e.g. poetry lines `\q1`/`\q2` within the same verse—so `initialWordIndex` is applied on the first emitted line of a verse and subsequent lines of that same verse continue incrementing naturally without resetting!)*

### Step 2.2 — Batch Raw → Stripped Word-ID Mapping for Highlights & Note Markers
**Modified file:** `flutter_app/lib/ui/playlists/widgets/passage_trim_helper.dart`

- Right now `canonicalizeWordId(rawLines, rawWordId)` rescans `rawLines` per word ID. Add a batch mapper that builds a single per-passage `Map<int, int>` (or maps a list of `Highlight`s / `Note`s in one pass over `rawLines`):
  - `Map<int, int> buildRawToCanonicalWordIdMap(List<UsfmLine> rawLines)` — runs the exact footnote-punctuation merge logic from `canonicalizeWordId` once for all verses in `rawLines`, producing `rawWordId -> canonicalStrippedWordId`.
  - `List<HighlightRange> mapHighlightsToPassage({required List<Highlight> highlights, required Map<int, int> rawToCanonical, required Brightness brightness, int? itemStartWordId, int? itemEndWordId, required int passageMinWordId, required int passageMaxWordId})`:
    1. Maps `h.startWordId` and `h.endWordId` via `rawToCanonical[id] ?? id` (handles cross-verse highlights cleanly too, including when a highlight starts *before* the passage or ends *after* the passage: clamp mapped `[start, end]` to `[effectiveMin, effectiveMax]` and skip if `end < effectiveMin || start > effectiveMax`).
    2. Converts each overlapping mapped range into `HighlightRange(startId: clampedStart, endId: clampedEnd, color: h.color.resolve(brightness))`.
  - `List<NoteMarker> mapNotesToPassage({required List<Note> notes, required Map<int, int> rawToCanonical, required int effectiveMinWordId, required int effectiveMaxWordId})`:
    1. Maps `note.endWordId` via `rawToCanonical[note.endWordId] ?? note.endWordId`.
    2. Includes `NoteMarker(id: note.id, wordId: mappedEndWordId)` if `mappedEndWordId` lies within `[effectiveMinWordId, effectiveMaxWordId]` (and falls back cleanly if a note's `startWordId..endWordId` overlaps a trimmed passage—anchor at `min(mappedEndWordId, effectiveMaxWordId)` only if `mappedEndWordId` is within range so phantom notes from later verses don't appear).

### Step 2.3 — Settings & AppState Visibility Preference
**Modified files:**
- `flutter_app/lib/ui/settings/user_settings.dart`
- `flutter_app/lib/app_state.dart`
- `flutter_app/lib/ui/settings/settings_page.dart`

- **`UserSettings`:** Add `showHighlightsInPlaylists` (default **`true`**, key `'showHighlightsInPlaylists'`, removing the key when set to `true` to match `keepScreenAwake`'s default-true storage pattern in `user_settings.dart:322-335`).
- **`AppState`:** Add `showHighlightsInPlaylistsNotifier = ValueNotifier<bool>(true)`, getter `showHighlightsInPlaylists`, `init()` hydration, `setShowHighlightsInPlaylists(bool value)`, and `dispose()` cleanup.
- **`SettingsPage`:** Add a `SwitchListTile` under the **Appearance** (or **Bible Text**) section:
  - Title: `'Show Highlights & Notes in Playlists'` (or `'Show Highlights in Playlists'` if notes share the toggle—keep wording clear that it displays main Bible annotations).
  - Subtitle: `'Display your Bible highlights and notes when viewing playlists'`
  - Value: `appState.showHighlightsInPlaylists`

### Step 2.4 — Load, Render & Reactively Update Annotations in `PlaylistPresentationPage`
**Modified files:**
- `flutter_app/lib/ui/playlists/playlist_presentation_page.dart`
- `flutter_app/lib/ui/home/home.dart`

1. **Per-passage cache structure in `_PlaylistPresentationPageState`:**
   - Alongside `_passageCache` (`Map<String, List<UsfmLine>>`), cache per item:
     - `_rawToCanonicalMap[item.id]` (`Map<int, int>`)
     - `_passageBounds[item.id]` (`({int minWordId, int maxWordId})`)
   - Deduplicate chapter queries across all `PlaylistItem.reference` items in the playlist:
     - Collect `Set<(int bookId, int chapter)>` across every `ref.chapter .. (ref.endChapter ?? ref.chapter)`.
     - Fetch `AnnotationService.getHighlights(bookId, chapter)` and `AnnotationService.getNotes(bookId, chapter)` in parallel (`Future.wait`), guarded by a `_loadGeneration` counter to prevent stale async races (matching `HighlightsAndNotesPage`).
   - Store loaded `Map<(int, int), List<Highlight>> _chapterHighlights` and `Map<(int, int), List<Note>> _chapterNotes`.
2. **Reactive `AnnotationService` subscription:**
   - Subscribe to `getIt<AnnotationService>().changeNotifier` in `initState` (when registered) and remove in `dispose`.
   - Use an `_annotationsDirty` flag when `!widget.isTabActive` (mirroring `_playlistDirty` / `_localizationDirty` and `ChapterManager._annotationsDirty`), reloading only annotations (without re-fetching Scripture lines or resetting scroll!) when the tab becomes active or while active.
3. **Pass `highlights`, `noteMarkers`, and `onNoteTapped` to `UsfmWidget`:**
   - Compute resolved `List<HighlightRange>` and `List<NoteMarker>` for each passage when annotations are visible (`_effectiveShowAnnotations`).
   - Pass them to `UsfmWidget` in `_buildPassageView` (`playlist_presentation_page.dart:662-680`):
     ```dart
     UsfmWidget(
       verseLines: lines,
       selectionController: _selectionController,
       showSelectionHandles: false,
       showHeadings: false,
       showVerseNumbers: true,
       highlights: showAnnotations ? passageHighlights : const [],
       noteMarkers: showAnnotations ? passageNoteMarkers : const [],
       onNoteTapped: showAnnotations ? _onNoteTapped : null,
       onTapWhitespace: toggleDistraction,
       onWordTapped: (_) => toggleDistraction?.call(),
       ...
     )
     ```
   - Implement `_onNoteTapped(String noteId)` (mirroring `ChapterText._onNoteTapped` in `chapter_text.dart:2119-2156`): fetches the `Note`, resolves `passageText` if missing, and opens `NoteViewerSheet.show(...)` so users can read/edit/delete the note directly from the playlist without leaving presentation mode.
4. **Quick Visibility Toggle (Standalone + Embedded `HomePage` Tab):**
   - Listen to `appState.showHighlightsInPlaylistsNotifier` as the default visibility state, with a local session override `bool? _sessionShowAnnotationsOverride` (or directly toggle `appState.setShowHighlightsInPlaylists` if we want the toolbar toggle to stay synced across tabs—**recommendation:** have the quick toggle update a session override in standalone mode OR toggle `appState.showHighlightsInPlaylists` directly; actually, toggling `appState.setShowHighlightsInPlaylists(!current)` directly works cleanly in *both* standalone `PlaylistPresentationPage` AND `HomePage`'s overflow menu without needing a separate controller/callback bridge between `HomePage` and `PlaylistPresentationPage`!).
   - **Standalone `PlaylistPresentationPage` AppBar:** Add an `IconButton` next to Edit (`Icons.border_color` / `Icons.format_color_reset_outlined`, tooltip `'Hide highlights & notes'` / `'Show highlights & notes'`).
   - **Embedded `HomePage` playlist tab (`home.dart:548-573`):** Add a `PopupMenuItem(value: 'toggle_playlist_highlights', ...)` in the playlist tab's `more_vert` menu showing `'Hide Highlights & Notes'` / `'Show Highlights & Notes'` that calls `appState.setShowHighlightsInPlaylists(!appState.showHighlightsInPlaylists)`.

### Step 2.5 — Track 2 Tests
- **In `scripture` package:** Unit + widget tests for `UsfmLine(initialWordIndex: ..., showVerseNumber: false)` word IDs, `HighlightRange`, and `NoteMarker`.
- **Unit tests (`flutter_app/test/passage_trim_helper_test.dart`):**
  - `buildRawToCanonicalWordIdMap` on verses with inline footnotes followed by punctuation (e.g., Mark 12:11).
  - `mapHighlightsToPassage` & `mapNotesToPassage`:
    - Untrimmed single verse & multi-verse passage.
    - Highlight starting before or ending after the passage (clamping).
    - Multi-chapter playlist item.
    - Mid-verse trimmed passage (verifying `initialWordIndex` + `showVerseNumber: false` keeps real word IDs instead of `verse == 0`).
    - Multi-line poetry verse with mid-verse trim.
- **Widget tests (`flutter_app/test/playlist_presentation_test.dart` & `flutter_app/test/home_playlist_tab_test.dart`):**
  - Highlights and note markers from `AnnotationService` render in `PlaylistPresentationPage`.
  - Tapping a note marker opens `NoteViewerSheet` and saving updates reactively.
  - Editing/adding a highlight via `AnnotationService` updates an active playlist tab immediately, and defers reload on an inactive tab until reactivated.
  - Quick visibility toggle hides and restores highlights & note markers in both standalone mode and embedded `HomePage` playlist tab.
- **Integration test (`flutter_app/test/real_db_usfm_integration_test.dart`):**
  - Update the existing mid-verse trim test (`Matthew 5:14–16`, verse 15 trimmed to `do people light a lamp`) to assert both: verse number is still suppressed AND a `Highlight` on `"light a lamp"` renders with highlight background on the mid-verse trimmed starting line!
- **Settings test (`flutter_app/test/settings_page_test.dart`):**
  - Verify the new `Show Highlights & Notes in Playlists` switch toggles and persists via `UserSettings`.

---

## Verification Checklist

Run after each track:

1. **If Track 2 modifies `scripture`:**
   ```sh
   cd ../scripture && dart analyze && flutter test
   cd /Users/suragch/Dev/ethnosdev/bsb/database_builder && dart pub get && dart analyze && dart test
   ```
2. **In `flutter_app` (after Track 1 and after Track 2):**
   ```sh
   cd /Users/suragch/Dev/ethnosdev/bsb/flutter_app
   flutter pub get
   flutter analyze
   flutter test
   ```
3. **Manual Smoke Checks (Mobile + Desktop):**
   - **Track 1:** Add/edit a playlist note with headings, bold, italic, strikethrough, bullet/numbered lists, blockquote, and `---`; verify Write/Preview parity, unsaved-change discard prompt, stripped preview in `PlaylistEditorPage`, and `Cmd/Ctrl+B`/`I` on desktop.
   - **Track 2:** Highlight verses (including a verse with an inline footnote, a mid-verse trimmed passage, and a cross-chapter passage) in the Bible reader; open a playlist containing them in both standalone view and a `HomePage` tab; verify light/dark highlight colors, note marker tap → `NoteViewerSheet`, and 1-tap hide/show toggle for presentation mode.
