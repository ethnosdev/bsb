# Implementation Plan: Migrate `bsb` to `scripture ^0.18.0`

Status: **Ready to Implement**  
Date: 2026-12-10  
Scope: `bsb` repository (`database_builder`, `flutter_app`)  
Package availability: `scripture: ^0.18.0` is published on pub.dev (no local `path:` override needed).

---

## 1. Overview & Architectural Impact

`scripture 0.18.0` separates the general text-layout engine from USFM-specific models, parsing, and widgets across four strictly layered barrel exports:

| Barrel Export | Layer | Exports | Re-exports |
|---|---|---|---|
| `package:scripture/scripture_core.dart` | Pure Dart (USFM-free) | `Word`, `VerseNumber`, `Footnote`, `ParagraphElement`, `PassageElement`, `isPunctuation` | — |
| `package:scripture/scripture.dart` | Flutter Layout & Selection Engine (USFM-free) | `ScriptureSelectionController`, `HighlightRange`, `NoteMarker`, `NoteMarkerWidget`, `NoteTapCallback`, `WordWidget`, `RenderWord`, `WordWidgetCallback`, `ParagraphWidget`, `RenderParagraph`, `ParagraphParentData`, `PassageWidget`, `RenderPassage`, `PassageParentData`, `SelectableScripture`, `TextAtomWidget`, `RenderTextAtom`, `TextAtomParentData`, `VerseNumberWidget`, `RenderVerseNumber`, `FootnoteWidget`, `SpaceWidget` | `scripture_core.dart` |
| `package:scripture/usfm_core.dart` | Pure Dart USFM Models & Parser | `ParagraphFormat`, `UsfmLine`, `UsfmWord`, `UsfmWordSegment`, `UsfmParagraph`, `UsfmPassage`, `UsfmParser` | `scripture_core.dart` |
| `package:scripture/usfm.dart` | Flutter USFM Widgets & Styling | `UsfmWidget`, `UsfmParagraphStyle`, `ScriptureLogic`, `FootnoteTapCallback`, `AmbiguousTapCallback`, `UsfmStyleBuilder` | `usfm_core.dart` (and transitively `scripture_core.dart`) |

> **Important:** `package:scripture/usfm.dart` does **not** re-export `package:scripture/scripture.dart`. Files that use general Flutter layout/selection symbols (`ScriptureSelectionController`, `WordWidget`, `HighlightRange`, `NoteMarker`, `RenderPassage`, etc.) alongside `UsfmWidget` must import both `package:scripture/scripture.dart` and `package:scripture/usfm.dart`.

### Key Impacts on `bsb`

1. **Cleaner layer boundaries & fewer imports:**
   - Pure-Dart data and helper files (`database.dart`, `passage_trim_helper.dart`, `passage_range_picker_dialog.dart`, plus `database_builder` and 9 test files) collapse to a single `package:scripture/usfm_core.dart` import with no Flutter `scripture.dart` dependency.
   - `flutter_app/test/settings_page_test.dart` drops its `hide RenderParagraph` workaround because it only needs `usfm_core.dart`.
2. **No breaking API usage from `Word` → `UsfmWord`:**
   - `UsfmWord extends Word`, so all existing `is Word` and `whereType<Word>()` checks remain valid. `bsb` never directly accessed `Word.isAdded`, `Word.segments`, or `WordSegment`.
3. **Free bug fix for mid-verse trimmed playlist passages:**
   - `0.18.0` threads inline `\wj` / `\add` marker state across consecutive biblical lines and stores `isWordsOfJesus` and `isAdded` directly on `UsfmWord` / `UsfmWordSegment` instead of relying on `wordsOfJesusIds` (which skipped `id == -1`).
   - Previously, `trimPassageLines` in `passage_trim_helper.dart` set `verse = 0` on a starting line whose first word was trimmed away to suppress the verse number, which gave those words `id == -1` and dropped `\wj` red-letter styling. With `0.18.0`, mid-verse trimmed Words of Jesus passages in playlists automatically retain their red-letter styling.
4. **Included cleanup refactor (`trimPassageLines`):**
   - `trimPassageLines` in `flutter_app/lib/ui/playlists/widgets/passage_trim_helper.dart` currently duplicates `UsfmParser`'s `_outerTokenizer` and `_chunkScanner` regexes. Because `0.18.0` exposes `UsfmWord` (`isWordsOfJesus`, `isAdded`, `segments`) and `UsfmWordSegment` from `usfm_core.dart`, `trimPassageLines` should be refactored to delegate tokenization to `UsfmParser.getWords` and serialize kept `UsfmWord`s via a dedicated helper.
5. **Non-goals:**
   - **No `database.db` rebuild or `_databaseVersion` bump:** `ParagraphFormat` enum values/IDs and `UsfmLine` fields are unchanged.
   - **Keep per-verse `\wj` balancing in `database_builder/lib/src/bsb_table.dart`:** Even though `UsfmParser.parse` in `0.18.0` threads inline marker state across consecutive lines, keeping each database row self-contained ensures arbitrary `DatabaseHelper.getRange(...)` queries (for playlists, footnotes, and clipboard text) continue working independently.

---

## 2. Step 1 — Bump `scripture` Dependency

Update the `scripture` constraint from `^0.17.0` to `^0.18.0` in both packages:

1. `database_builder/pubspec.yaml` (line 12):
   ```yaml
   scripture: ^0.18.0
   ```
2. `flutter_app/pubspec.yaml` (line 22):
   ```yaml
   scripture: ^0.18.0
   ```

---

## 3. Step 2 — Update `database_builder` Imports (2 files)

Replace `import 'package:scripture/scripture_core.dart';` with `import 'package:scripture/usfm_core.dart';` in:

1. `database_builder/lib/src/bsb_table.dart` (uses `ParagraphFormat`)
2. `database_builder/test/database_test.dart` (uses `ParagraphFormat`)

---

## 4. Step 3 — Update `flutter_app/lib` Imports (8 files changed; 3 unchanged)

### Collapse to single `import 'package:scripture/usfm_core.dart';` (3 files)

Remove both `scripture.dart` and `scripture_core.dart` imports and replace with `import 'package:scripture/usfm_core.dart';`:

1. `flutter_app/lib/infrastructure/database.dart` (`UsfmLine`, `ParagraphFormat`, `UsfmParser`, `Word`, `isPunctuation`)
2. `flutter_app/lib/ui/playlists/widgets/passage_trim_helper.dart` (`UsfmLine`, `ParagraphFormat`, `UsfmParser`, `UsfmWord`, `UsfmWordSegment`, `Word`, `Footnote`, `isPunctuation`)
3. `flutter_app/lib/ui/playlists/widgets/passage_range_picker_dialog.dart` (`UsfmLine`, `ParagraphFormat`)

### Collapse to single `import 'package:scripture/usfm.dart';` (1 file)

Remove both `scripture.dart` and `scripture_core.dart` imports and replace with `import 'package:scripture/usfm.dart';`:

4. `flutter_app/lib/ui/shared/scripture_paragraph_style.dart` (`UsfmParagraphStyle`, `ParagraphFormat`)

### Update to `scripture.dart` + `usfm_core.dart` (1 file)

5. `flutter_app/lib/ui/text/chapter/chapter_manager.dart`:
   - Keep `import 'package:scripture/scripture.dart';` (`NoteMarker`)
   - Replace `import 'package:scripture/scripture_core.dart';` with `import 'package:scripture/usfm_core.dart';` (`UsfmLine`, `ParagraphFormat`)

### Update to `scripture.dart` + `usfm.dart` (3 files)

6. `flutter_app/lib/ui/text/chapter/chapter_text.dart`:
   - Keep `import 'package:scripture/scripture.dart';` (`NoteMarker`, `HighlightRange`, `RenderParagraph`, `ParagraphParentData`, `RenderPassage`, `PassageParentData`, `ScriptureSelectionController`, `RenderTextAtom`, `TextAtomParentData`, `RenderVerseNumber`, `RenderWord`)
   - Add `import 'package:scripture/usfm.dart';` (`UsfmWidget`, `UsfmLine`, `ScriptureLogic`)
7. `flutter_app/lib/ui/playlists/playlist_presentation_page.dart`:
   - Keep `import 'package:scripture/scripture.dart';` (`ScriptureSelectionController`)
   - Replace `import 'package:scripture/scripture_core.dart';` with `import 'package:scripture/usfm.dart';` (`UsfmWidget`, `UsfmLine`, `ParagraphFormat`)
8. `flutter_app/lib/ui/playlists/widgets/passage_trim_dialog.dart`:
   - Keep `import 'package:scripture/scripture.dart';` (`ScriptureSelectionController`)
   - Add `import 'package:scripture/usfm.dart';` (`UsfmWidget`, `UsfmLine`)

### Unchanged (3 files — general `scripture.dart` only)

- `flutter_app/lib/infrastructure/annotation_models.dart` (`NoteMarker`, `HighlightRange`)
- `flutter_app/lib/ui/settings/theme/scripture_theme_preview_card.dart` (`FootnoteWidget`, `VerseNumberWidget`)
- `flutter_app/lib/ui/text/text_screen.dart` (`ScriptureSelectionController`)

---

## 5. Step 4 — Update `flutter_app/test` Imports (22 files changed; 1 unchanged)

### Collapse to single `import 'package:scripture/usfm_core.dart';` (9 files)

Replace existing `scripture.dart` / `scripture_core.dart` imports with a single `import 'package:scripture/usfm_core.dart';`:

1. `flutter_app/test/add_to_playlist_sheet_test.dart`
2. `flutter_app/test/bsb_text_localizer_test.dart`
3. `flutter_app/test/home_playlist_tab_test.dart`
4. `flutter_app/test/passage_range_picker_test.dart`
5. `flutter_app/test/passage_trim_helper_test.dart`
6. `flutter_app/test/playlist_editor_test.dart`
7. `flutter_app/test/playlists_page_test.dart`
8. `flutter_app/test/screen_wake_test.dart`
9. `flutter_app/test/settings_page_test.dart` — **Note:** Remove both `import 'package:scripture/scripture.dart' hide RenderParagraph;` and `import 'package:scripture/scripture_core.dart';`, replacing them with `import 'package:scripture/usfm_core.dart';`. `RenderParagraph` in this test comes from `package:flutter/rendering.dart`, so the `hide RenderParagraph` workaround is no longer needed.

### Collapse to single `import 'package:scripture/usfm.dart';` (3 files)

Replace both `scripture.dart` and `scripture_core.dart` imports with `import 'package:scripture/usfm.dart';`:

10. `flutter_app/test/chapter_header_test.dart`
11. `flutter_app/test/home_tabs_test.dart`
12. `flutter_app/test/passage_trim_dialog_test.dart`

### Update to `scripture.dart` + `usfm.dart` (4 files)

Keep `import 'package:scripture/scripture.dart';` and replace `import 'package:scripture/scripture_core.dart';` with `import 'package:scripture/usfm.dart';`:

13. `flutter_app/test/audio_player_ui_test.dart`
14. `flutter_app/test/chapter_footnote_reference_test.dart`
15. `flutter_app/test/chapter_text_scroll_test.dart`
16. `flutter_app/test/playlist_presentation_test.dart`

### Update to `scripture.dart` + `usfm_core.dart` (6 files)

Keep `import 'package:scripture/scripture.dart';` and replace `import 'package:scripture/scripture_core.dart';` (or add `usfm_core.dart` where missing) with `import 'package:scripture/usfm_core.dart';`:

17. `flutter_app/test/chapter_text_footnote_punctuation_test.dart`
18. `flutter_app/test/real_db_usfm_integration_test.dart`
19. `flutter_app/test/safe_area_bottom_nav_test.dart` *(currently only imports `scripture.dart`; add `usfm_core.dart` for `UsfmLine`)*
20. `flutter_app/test/text_menu_more_test.dart` *(currently only imports `scripture.dart`; add `usfm_core.dart` for `UsfmLine`)*
21. `flutter_app/test/verse_scrubber_test.dart`
22. `flutter_app/test/words_of_jesus_test.dart`

### Unchanged (1 file)

- `flutter_app/test/theme_settings_test.dart` (`FootnoteWidget`, `VerseNumberWidget` from `scripture.dart`)

---

## 6. Step 5 — Refactor `trimPassageLines` in `passage_trim_helper.dart`

File: `flutter_app/lib/ui/playlists/widgets/passage_trim_helper.dart`

Replace the duplicated `outerTokenizer` / `chunkScanner` regexes and manual tag-tracking loop in `trimPassageLines` (lines 179–307) by delegating tokenization to `UsfmParser.getWords(line, currentWordOffset)` and re-serializing kept `UsfmWord` elements via a private `_serializeUsfmWords` helper.

### Replacement Implementation

Replace `trimPassageLines` (and add `_serializeUsfmWords` immediately below it) with:

```dart
List<UsfmLine> trimPassageLines(
  List<UsfmLine> lines,
  int? startWordId,
  int? endWordId,
) {
  if (startWordId == null && endWordId == null) {
    return lines;
  }

  final effectiveStart = startWordId ?? 0;
  final effectiveEnd = endWordId ?? 99999999999;

  final trimmedLines = <UsfmLine>[];
  int currentVerseNum = -1;
  int currentWordOffset = 0;

  for (final line in lines) {
    // Drop footnote lines
    if (line.format == ParagraphFormat.r) continue;

    // Handle non-biblical lines (e.g. paragraph spacing)
    if (!line.format.isBiblicalText || line.verse <= 0) {
      if (trimmedLines.isNotEmpty && line.format == ParagraphFormat.b) {
        trimmedLines.add(line);
      }
      continue;
    }

    if (line.verse != currentVerseNum) {
      currentVerseNum = line.verse;
      currentWordOffset = 0;
    }

    final elements = UsfmParser.getWords(line, currentWordOffset);
    int lineWordCount = 0;
    final keptWords = <(UsfmWord word, bool attachToPrevious)>[];
    bool prevWasFootnote = false;

    for (final element in elements) {
      if (element is Footnote) {
        prevWasFootnote = true;
        continue;
      }
      if (element is UsfmWord) {
        lineWordCount++;
        final attach = prevWasFootnote && isPunctuation(element.text);
        prevWasFootnote = false;
        if (element.id >= effectiveStart && element.id <= effectiveEnd) {
          keptWords.add((element, attach));
        }
      } else {
        prevWasFootnote = false;
      }
    }
    currentWordOffset += lineWordCount;

    if (keptWords.isEmpty) continue;

    final trimmedText = _serializeUsfmWords(keptWords);

    // Check if the first word of this verse was trimmed away
    final wasFirstWordOfVerseTrimmed =
        startWordId != null &&
        (startWordId % 1000 > 0) &&
        (startWordId ~/ 1000 == line.bookChapterVerse);

    final resolvedBookChapterVerse = wasFirstWordOfVerseTrimmed
        ? (line.bookChapterVerse ~/ 1000) * 1000 +
              0 // verse 0 suppresses verse number
        : line.bookChapterVerse;

    trimmedLines.add(
      UsfmLine(
        bookChapterVerse: resolvedBookChapterVerse,
        text: trimmedText,
        format: line.format,
      ),
    );
  }

  return trimmedLines;
}

String _serializeUsfmWords(
  List<(UsfmWord word, bool attachToPrevious)> words,
) {
  final buffer = StringBuffer();
  bool wjOpen = false;
  bool addOpen = false;

  void closeTagsFor(bool wantWj, bool wantAdd) {
    if (addOpen && (!wantAdd || wantWj != wjOpen)) {
      buffer.write(r'\add*');
      addOpen = false;
    }
    if (wjOpen && !wantWj) {
      buffer.write(r'\wj*');
      wjOpen = false;
    }
  }

  void openTagsFor(bool wantWj, bool wantAdd) {
    if (wantWj && !wjOpen) {
      buffer.write(r'\wj ');
      wjOpen = true;
    }
    if (wantAdd && !addOpen) {
      buffer.write(r'\add ');
      addOpen = true;
    }
  }

  for (final (word, attachToPrevious) in words) {
    final segments =
        word.segments ??
        [
          UsfmWordSegment(
            text: word.text,
            isAdded: word.isAdded,
            isWordsOfJesus: word.isWordsOfJesus,
          ),
        ];

    if (buffer.isNotEmpty) {
      final first = segments.first;
      closeTagsFor(first.isWordsOfJesus, first.isAdded);
      if (!attachToPrevious) {
        buffer.write(' ');
      }
    }

    for (final seg in segments) {
      closeTagsFor(seg.isWordsOfJesus, seg.isAdded);
      openTagsFor(seg.isWordsOfJesus, seg.isAdded);
      buffer.write(seg.text);
    }
  }

  closeTagsFor(false, false);
  return buffer.toString();
}
```

### Invariants Preserved by This Refactor

- **Strict tag nesting:** `\wj` is always the outer span and `\add` is always the inner span (`\add*` always closes before `\wj*`, and if `wj` changes state while `addOpen` is true, `\add*` closes before `\wj`/`\wj*` and reopens cleanly on the next segment).
- **Space placement matches existing tests:** Closing tags (`\add*`, `\wj*`) are emitted *before* the separating space between words, and opening tags (`\wj `, `\add `) are emitted *after* the separating space—matching all existing assertions in `flutter_app/test/passage_trim_helper_test.dart`.
- **Footnote-adjacent punctuation attachment:** Trailing punctuation immediately following a dropped inline `\f ... \f*` footnote (e.g., `eyes’\f + ...\f*?”`) attaches directly to the preceding kept word (`eyes’?”`) instead of inserting a stray space, while standalone tokens retain their separating space.
- **Guaranteed ID parity:** Both `extractWordsFromLines` and `trimPassageLines` now tokenize via `UsfmParser.getWords`, guaranteeing 1-to-1 `BBCCCVVVWWW` word-ID parity with `UsfmWidget`.

---

## 7. Step 6 — New & Updated Tests

### 1. `flutter_app/test/passage_trim_helper_test.dart`

Keep all existing tests unmodified and passing. Add two unit tests:

1. **Footnote-adjacent punctuation attachment:**
   - Test a line with an inline footnote followed immediately by punctuation, such as Mark 12:11 (`r'in our eyes’\f + \fr 12:11 \ft Psalm 118:22–23\f*?”'`), verifying that trimming across `eyes’` and `?”` produces `'in our eyes’?”'` without a stray space.
   - Also test the same pattern inside `\wj ... \wj*` so `\wj` wrapping stays balanced and free of stray spaces.
2. **Nested `\wj` + `\add` state transitions:**
   - Test a verse where `\add` continues across a `\wj` boundary (e.g., `\add before \wj inside\wj* after\add*`), trim it, and parse the trimmed output with `UsfmParser.parse` to assert every kept `UsfmWord` / `UsfmWordSegment` preserves the exact original `isWordsOfJesus` and `isAdded` flags.

### 2. `flutter_app/test/real_db_usfm_integration_test.dart`

Add a widget integration test after the existing `PlaylistPresentationPage` test (around line 395) covering the `0.18.0` `verse == 0` / `id == -1` fix:

- Build `PlaylistPresentationPage` with `appState.setWordsOfJesusInRed(true)` and Matthew 5:14–16 trimmed **mid-verse** in verse 15 (`startWordId: 40005015001` `"do"`, `endWordId: 40005015005` `"lamp"`).
- This triggers `trimPassageLines` to set `verse = 0` on the trimmed line, which makes `UsfmParser` assign `id == -1` to those words.
- Assert:
  - `find.byType(VerseNumberWidget)` finds nothing (confirming the verse number is suppressed).
  - Rendered `WordWidget` texts equal `['do', 'people', 'light', 'a', 'lamp']`.
  - All 5 `WordWidget`s render in the red Words of Jesus color (not `ThemeData.light().colorScheme.onSurface`).
  - `words[1]` (`"people"`) has `FontStyle.italic`, while `words[0]` (`"do"`) and `words[2]` (`"light"`) do not.

---

## 8. Verification Checklist & Pitfalls

Run the following checks from the repository root after implementing all steps:

1. **Verify `database_builder`:**
   ```sh
   cd database_builder && dart pub get && dart analyze && dart test
   ```
   - Expected: resolves `scripture 0.18.0`, 0 analyzer issues, all tests pass.

2. **Verify `flutter_app`:**
   ```sh
   cd flutter_app && flutter pub get && flutter analyze && flutter test
   ```
   - Expected: resolves `scripture 0.18.0`, 0 analyzer issues, all tests pass (including the new unit and integration tests).

3. **Verify no stale `scripture_core.dart` imports remain:**
   ```sh
   grep -rn "scripture_core.dart" database_builder/ flutter_app/lib flutter_app/test
   ```
   - Expected: 0 matches.

4. **Verify lockfiles:**
   - Confirm both `database_builder/pubspec.lock` and `flutter_app/pubspec.lock` pin `scripture` to `0.18.0` from `https://pub.dev`.

### Pitfalls to Avoid

- Do **not** drop `package:scripture/scripture.dart` from files that use `ScriptureSelectionController`, `WordWidget`, `VerseNumberWidget`, `FootnoteWidget`, `HighlightRange`, `NoteMarker`, `RenderPassage`, `RenderParagraph`, etc. alongside `usfm.dart` or `usfm_core.dart` — `usfm.dart` does not re-export `scripture.dart`.
- Do **not** rebuild `flutter_app/assets/database/database.db` or bump `_databaseVersion`.
- Do **not** remove `_normalizeUsfmLine`'s per-verse `\wj` splitting in `database_builder/lib/src/bsb_table.dart`.
