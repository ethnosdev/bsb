# Design Doc: USFM `\add` Support in `scripture`

Status: **Proposed**  
Date: 2026-12-09  
Target repository: `../scripture` (currently `0.16.0`)  
Triggered by: Newer BSB USFM files introducing `\add ... \add*` (supplied words, sometimes nested inside `\wj ... \wj*`).  
*(Note: `\lf` in the upstream USFM files is mapped back to `\pmo` by the `bsb` database builder, so no `ParagraphFormat` changes are needed in `scripture`.)*

---

## 1. Goals

1. **Support `\add ... \add*`:** Parse `\add` / `\add*` spans cleanly (never rendering literal `"add"` / `"add*"` tokens), track added words (and sub-word runs) in the passage model, and render them in italics—composing cleanly when nested inside `\wj ... \wj*` Words of Jesus spans and flipping back to upright ("reverse italics") inside already-italic `\d` paragraphs.
2. **Preserve existing invariants:** Keep `ParagraphFormat`, word-ID numbering (`BBCCCVVVWWW`), spacing, line wrapping, selection, copy/paste (`getSelectedText`), highlighting, footnote punctuation attachment (`TextAtomWidget`), RTL layout, and `wordsOfJesusIds` behavior unchanged for all existing callers.

### Non-goals
- Adding `ParagraphFormat.lf` (keep `ParagraphFormat` unchanged; `pmo` continues to be used for embedded/indented blocks).
- Changing how `Footnote` (`\f...\f*`) or `\fqa` italics work (though `\add` inside footnotes is safely stripped if it ever appears).

---

## 2. Current Architecture & Gaps

| File | Current Behavior | Gap for `\add` |
|---|---|---|
| `lib/src/core/models.dart` | `Word(text, id)`, `UsfmParagraph(content, format, wordsOfJesusIds)`, `UsfmPassage`. | No representation for added (`\add`) words or sub-word mixed runs. |
| `lib/src/flutter/usfm/usfm_parser.dart` | `getWords()` uses tokenizer `r'(\\f.+?\\f\*)|(\\wj\*)|(\\wj(?![*a-zA-Z]))|(\s+)|([^\s\\]+)'`. | `getWords()` skips `\` in `\add`/`\add*` and emits `"add"` and `"add*"` as visible `Word` tokens! Also, splitting a whitespace token on `\add`/`\add*` mid-token would break `BBCCCVVVWWW` word IDs, `UsfmWidget` spacing (`isCurrentPunct`), line wrapping, and selection copy across 2,563 verses. |
| `lib/src/flutter/usfm/usfm_paragraph_style.dart` | `UsfmParagraphStyle` holds `textStyle`, `verseNumberStyle`, `wordsOfJesusStyle`, indent, alignment, `selectable`. | Needs an optional `addedWordStyle` (including on `usfmDefaults` and `copyWith`) plus reverse-italic handling for already-italic paragraphs (`\d`). |
| `lib/src/flutter/word.dart` | `WordWidget` / `RenderWord` paints a single `TextSpan(text: _text, style: _style)`. | Needs optional styled child `TextSpan`s so a single `Word` can render mixed added/non-added runs (e.g., `“\add Is\add*`, `\add enemies\add*,`, `\add forty-\add*two`). |
| `lib/src/flutter/usfm/usfm_widget.dart` | `wordStyle(word)` chooses between `pStyle.wordsOfJesusStyle` and `pStyle.textStyle`. | Needs to apply italics (or reverse italics) for added words, compose with `wordsOfJesusStyle` when `\add` is nested inside `\wj`, and pass styled `TextSpan`s when `word.segments != null`. |

---

## 3. Detailed Design

### 3.1 Data Model for `\add` (`lib/src/core/models.dart`)

Keep **1 whitespace-delimited token = 1 `Word` (1 `wordId`)**.

Define a lightweight `WordSegment` and add `isAdded` + optional `segments` to `Word`:

```dart
class WordSegment {
  final String text;
  final bool isAdded;
  const WordSegment({required this.text, this.isAdded = false});
}

class Word extends ParagraphElement {
  final String text;
  final int id;
  final bool isAdded;
  final List<WordSegment>? segments;

  Word({
    required this.text,
    required this.id,
    this.isAdded = false,
    this.segments,
  });
}
```

- **Uniform words (~90%+ of words):** `segments` is `null` and `isAdded` indicates whether the entire token is added.
- **Mixed sub-word tokens:** When `\add` or `\add*` begins or ends mid-token (e.g., `“\add Is\add*`, `\add Noah\add*.`, `\add forty-\add*two`), `Word.text` remains the full plain token (`"“Is"`, `"Noah."`, `"forty-two"`), `isAdded` is `false` (or `true` only if all segments are added), and `segments` holds the ordered non-empty runs—e.g.:
  - `\add Noah\add*.` → `Word(text: 'Noah.', id: ..., segments: [WordSegment(text: 'Noah', isAdded: true), WordSegment(text: '.', isAdded: false)])`
  - `\add forty-\add*two` → `Word(text: 'forty-two', id: ..., segments: [WordSegment(text: 'forty-', isAdded: true), WordSegment(text: 'two', isAdded: false)])`

**Why 1 whitespace token = 1 `Word` is required (and naive token-splitting fails on BSB):**
1. **Word-ID stability (`BBCCCVVVWWW`):** Splitting on `\add`/`\add*` shifts word IDs in **2,563 verses** (+2,788 extra `Word` tokens), breaking existing user highlights, notes, and trimmed playlist ranges.
2. **Spacing bug (`isCurrentPunct`):** In `UsfmWidget._getParagraphChildren` (`usfm_widget.dart` lines 515–523), `SpaceWidget` is skipped when `isPunctuation(current.text)` is true. Splitting `\add enemies\add*, and` into `Word("enemies")` + `Word(",")` + `Word("and")` triggers `isCurrentPunct` on `Word(",")`, omitting the space after the comma and rendering `enemies,and` (2,566+ occurrences across `,`, `.`, `;`, `?`, `:`, `!`, `—`, `)`, `”`, `’`).
3. **Copy/paste & line wrapping:** Splitting `“\add Is\add* not` into `Word("“")` + `Word("Is")` causes `ScriptureSelectionController.getSelectedText()` and `DatabaseHelper.getTextForRange()` (which check `!isPunctuation(word)`) to insert a stray space (`“ Is not`, 202 occurrences), and allows line wraps to orphan punctuation.
4. **Mid-word hyphen (`1SA 13:1`):** Splitting `\add forty-\add*two` into `Word("forty-")` + `Word("two")` causes `UsfmWidget` to render `forty- two` because neither token is pure punctuation.

*(Note: `Word.isAdded` + `WordSegment` also works cleanly when `word.id == -1` on non-biblical headings or verse 0, whereas a `Set<int> addedWordIds` would collide on `-1`.)*

### 3.2 Parsing `\add` and `\add*` (`lib/src/flutter/usfm/usfm_parser.dart`)

Replace the regex-only 5-group tokenizer in `UsfmParser.getWords` with chunk-preserving parsing:

1. **Outer tokenization:** Scan `line.text` into three kinds of spans:
   - Inline footnotes: `r'\\f.+?\\f\*'` (passed to `_extractUsfmFootnoteText` as before).
   - Whitespace: `r'\s+'` (separates `Word` chunks).
   - Non-whitespace chunks: contiguous non-whitespace characters stopping before any `\f` footnote start (e.g., `r'(?:(?!\\f\b)[^\s])+'`).
2. **Within each non-whitespace chunk**, scan sequentially for `\wj\*`, `\wj(?![*a-zA-Z])`, `\add\*`, `\add(?![*a-zA-Z])`, and plain text runs while maintaining `bool inWj` and `bool inAdd` across chunks:
   - On `\wj` / `\wj*`: update `inWj = true` / `false`.
   - On `\add` / `\add*`: update `inAdd = true` / `false`.
   - On any non-empty plain text run:
     - Append to `segments` (coalescing adjacent runs that share the same `isAdded == inAdd`).
     - If `inWj`, set `bool hasWjText = true`.
3. **Emit `Word`:**
   - If the chunk contained only tags (e.g., standalone `\wj` or `\add`), emit nothing.
   - Otherwise assign `final currentId = isBiblicalVerse ? wordId++ : -1;`, add `currentId` to `wordsOfJesusIds` if `hasWjText && currentId != -1`, and emit:
     - If `segments.length == 1`: `Word(text: segments.first.text, id: currentId, isAdded: segments.first.isAdded)`
     - If `segments.length > 1`: `Word(text: segments.map((s) => s.text).join(), id: currentId, isAdded: false, segments: segments)`
4. **Benefits:**
   - Guarantees 100% deterministic, unchanged `BBCCCVVVWWW` word IDs regardless of `\add` tag placement.
   - Cleanly handles `\wj*` adjacent to punctuation (e.g., `MRK 7:34` `\wj*).` and `\wj*”`) even without pre-shifting.
5. **Footnotes (`_extractUsfmFootnoteText`):**
   - `_extractUsfmFootnoteText` already strips `\\(?!fqa\*?)[a-z0-9]+\*?`, so `\add` / `\add*` inside footnotes would already be stripped safely if ever encountered.

### 3.3 Rendering `\add` Words (`usfm_paragraph_style.dart`, `word.dart`, `usfm_widget.dart`)

1. **`UsfmParagraphStyle` (`lib/src/flutter/usfm/usfm_paragraph_style.dart`):**
   - Add optional `final TextStyle? addedWordStyle;` field.
   - Include `TextStyle? addedWordStyle` in the constructor, `UsfmParagraphStyle.usfmDefaults(...)` factory (for parity with `wordsOfJesusStyle`), and `copyWith(...)`.
   - By default (`addedWordStyle == null`), added words invert/apply italic style relative to the active base style (see below). If `addedWordStyle` is provided, merge it (`base.merge(addedStyle)`).
2. **`WordWidget` / `RenderWord` (`lib/src/flutter/word.dart`):**
   - Add optional `final List<TextSpan>? spans;` on `WordWidget` and `RenderWord` (update equality/setter in `RenderWord` to call `markNeedsLayout()` when `spans` changes).
   - When `spans != null`, build `_textPainter.text = TextSpan(style: _style, children: _spans);` instead of `TextSpan(text: _text, style: _style)`.
   - Keep `RenderWord.text` returning the full plain `_text` (`word.text`) so callers such as `chapter_text.dart` (`_getParagraphText`) continue working unchanged.
3. **`UsfmWidget._getParagraphChildren` (`lib/src/flutter/usfm/usfm_widget.dart`):**
   Compose `\wj`, `\add`, and already-italic paragraph styles (in BSB, 1,264 `\wj` spans contain at least one `\add`—2,174 `\add` spans total—and 7 `\d \v 1` descriptive-title lines contain `\add`):
   ```dart
   final addedStyle = pStyle.addedWordStyle;
   TextStyle baseWordStyle(Word word) =>
       (paragraph.wordsOfJesusIds.contains(word.id) && wjStyle != null)
           ? wjStyle
           : style;

   TextStyle resolveAddedStyle(TextStyle base) {
     if (addedStyle != null) return base.merge(addedStyle);
     // Reverse italics inside already-italic paragraphs (e.g., \d titles)
     final toggled = base.fontStyle == FontStyle.italic
         ? FontStyle.normal
         : FontStyle.italic;
     return base.copyWith(fontStyle: toggled);
   }

   Widget buildWordWidget(Word word, VoidCallback? onTap) {
     final base = baseWordStyle(word);
     final segments = word.segments;
     if (segments != null) {
       final added = resolveAddedStyle(base);
       return WordWidget(
         text: word.text,
         id: word.id,
         style: base,
         spans: [
           for (final seg in segments)
             TextSpan(text: seg.text, style: seg.isAdded ? added : base),
         ],
         onTap: onTap,
       );
     }
     return WordWidget(
       text: word.text,
       id: word.id,
       style: word.isAdded ? resolveAddedStyle(base) : base,
       onTap: onTap,
     );
   }
   ```
   - *Nested `\wj` + `\add` + color:* If `addedWordStyle` is `TextStyle(fontStyle: FontStyle.italic)` (no `color` set), `base.merge(addedStyle)` preserves `wjStyle.color` (e.g., red letters) while making only the added word italic. Document that `addedWordStyle` should leave `color` unset when it should inherit `wordsOfJesusStyle.color`.
   - *Already-italic `\d` lines (7 occurrences in BSB: `PSA` 9:1, 34:1, 57:1, 59:1, 75:1, 145:1; `ZEC` 12:1):* `UsfmParagraphStyle.usfmDefaults` sets `FontStyle.italic` on `ParagraphFormat.d`. Toggling to `FontStyle.normal` when `base.fontStyle == FontStyle.italic` keeps added words visually distinct from the surrounding italic title.
   - *Punctuation & footnotes (`TextAtomWidget`):* Because `word.segments` handles punctuation attached to an `\add` word within a single `WordWidget`, trailing punctuation after `\add*` stays upright without affecting `SpaceWidget` or `isPunctuation`. Separate trailing punctuation after a footnote (`\f*` followed by `,`) continues to use `buildWordWidget(punct, tapCallback)`.

---

## 4. Compatibility Check Across `scripture`

- **`BBCCCVVVWWW` Word IDs & Highlighting:** Keeping 1 whitespace-delimited token = 1 `Word` ensures word IDs match pre-`\add` databases across all 31,086 verses (zero shifts across the 2,563 verses with punctuation/hyphen-adjacent `\add` tags).
- **Spacing, Wrapping & Copy/Paste:** Trailing and leading punctuation stay attached to their `Word`, preventing `isCurrentPunct` from dropping spaces after `,`/`.`/`;`, preventing orphaned punctuation on line wraps, and preserving `ScriptureSelectionController.getSelectedText()` (no `“ Is` spacing artifacts).
- **`SelectableScripture` / `RenderWord` / `RenderParagraph`:** `RenderWord` lays out via `TextPainter` on the full `TextSpan` tree, so mixed-style `spans` measure exact italic/upright widths automatically with zero changes needed to selection, hit-testing, highlight painting, or `RenderWord.text`.

---

## 5. Testing & Release Plan

### Unit & Widget Tests (`scripture/test/`)
1. **`usfm_parser_test.dart`:**
   - Parse `\add ... \add*`: verify no `"add"` / `"add*"` tokens are emitted and uniform words set `isAdded` with `segments == null`.
   - Parse trailing punctuation after `\add*` (`\add Noah\add*.`, `\add their enemies\add*, and`): verify a single `Word` is emitted with `text == "Noah."` / `"enemies,"`, `segments` splits `[isAdded: true, isAdded: false]`, and `wordId` matches the untagged string.
   - Parse leading punctuation before `\add` (`“\add Is\add* not`, `(\add I,\add*`): verify a single `Word` (`"“Is"`, `"(I,"`), unchanged `wordId`, and `ScriptureSelectionController.getSelectedText()` produces `"“Is not"` (no stray space after `“`).
   - Parse mid-word split (`\add forty-\add*two`): verify a single `Word(text: 'forty-two')` with two segments `[('forty-', true), ('two', false)]`.
   - Parse `\add` nested inside `\wj ... \wj*`: verify `wordsOfJesusIds` contains the word ID AND `word.isAdded == true` (or segment `isAdded == true` when mixed).
2. **`words_of_jesus_test.dart` (or new `added_words_test.dart`):**
   - Widget test rendering `\wj Look \add at\add* me,\wj* \add enemies\add*, and \add forty-\add*two` and verifying `RenderWord` styles/spans and `SpaceWidget` presence between `"enemies,"` and `"and"` (and absence of space inside `"forty-two"`).
   - Widget test rendering `\add` inside `ParagraphFormat.d` (already-italic style) and verifying reverse italics (`FontStyle.normal` on the added word/segment).

### Versioning & Publishing
1. Run `flutter test` in `../scripture`.
2. Bump version in `pubspec.yaml` (`0.16.0` → `0.17.0`, since `Word`, `WordSegment`, `WordWidget`/`RenderWord`, and `UsfmParagraphStyle` gain new public API members) and update `CHANGELOG.md`.
3. Tag/publish `scripture: ^0.17.0` and update `bsb/database_builder/pubspec.yaml` and `bsb/flutter_app/pubspec.yaml`.
