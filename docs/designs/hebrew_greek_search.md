# Implementation Plan: Hebrew & Greek Search in BSB

Add Hebrew/Aramaic and Greek original-language search to BSB's existing unified [search_page.dart](file:///Users/suragch/Dev/ethnosdev/bsb/flutter_app/lib/ui/search/search_page.dart), porting GBT's [keyboard.dart](file:///Users/suragch/Dev/ethnosdev/gbt/studyapp/lib/ui/search/keyboard.dart) while adapting normalization and indexing to BSB's actual database schema and text.

- **No changes to `database_builder` or bundled `assets/database/database.db`** (58 MB stays unchanged).
- **No new pub dependencies** (pure-Dart normalization handles all BSB Hebrew/Aramaic/Greek codepoints plus NFD-typed OS keyboard input).

---

## 1. BSB vs. GBT Original-Text Audit

Direct inspection of all **133,054** rows in BSB's `original` table and **443,625** rows in `interlinear` (`300,668` Hebrew, `4,826` Aramaic, `138,131` Greek) revealed several BSB-specific differences that would break if GBT's [normalization.dart](file:///Users/suragch/Dev/ethnosdev/gbt/studyapp/database_builder/lib/src/hebrew_greek/normalization.dart) were copied verbatim:

| Script               | BSB Data Finding                                                                                                                                       | Count | Normalization Rule                                                                                                                                                                                                                                                     |
| -------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------ | ----- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Hebrew / Aramaic** | Masoretic paragraph markers glued after sof pasuk (`׃ס`: 1,145, `׃פ`: 737, `׃׆ס`: 2, `׃׆`: 7), e.g. `אֶחָֽד׃פ`, `הָאָֽרֶץ׃ס`, `יִשְׂרָאֵֽל׃׆ס`                      | 1,891 | Strip `׃` (`U+05C3`) **and everything after it** (`׃.*$`) *before* letter filtering. (GBT's normalizer only strips `׃`, which would leave trailing `פ`/`ס` attached as consonants and hide 1,884 distinct forms!)                                                      |
| **Hebrew**           | Space + petuchah marker, e.g. `יִשְׂרָאֵֽ֑ל פ`                                                                                                                | 15    | Strip trailing `\s+[פס]$` before letter filtering.                                                                                                                                                                                                                     |
| **Hebrew / Aramaic** | Zero Width Joiner (`U+200D`) inside vocalized words, e.g. `אֱ‍ֽלֹהִ֗ים`                                                                                      | 37    | Stripped when filtering to base consonants `[\u05D0-\u05EA]`.                                                                                                                                                                                                          |
| **Hebrew / Aramaic** | Trailing maqaf (`־` `U+05BE`), e.g. `עַל־`                                                                                                              | 3,289 | Already split into separate `original` rows in BSB; stripping `־` merges cleanly with standalone forms (`על`).                                                                                                                                                         |
| **Hebrew / Aramaic** | Final forms (`ךםןףץ`)                                                                                                                                  | All   | Fold `ך→כ`, `ם→מ`, `ן→נ`, `ף→פ`, `ץ→צ`.                                                                                                                                                                                                                                |
| **Greek**            | Broken bar (`¦` `U+00A6`) compound/split markers: `μή¦γε`, `ἄρα¦γε`, `Ἄρα¦Γε`, `Μή¦Ποτε`, `ἀγαθὸν¦ποιῆσαι`, `Ὅ¦τι`, `κάτω¦κύψας`, `ὅ¦τι`, `Ἁρ¦μαγεδών` | 9     | Index **both** the joined form (`οτι`, `μηποτε`, `αρμαγεδων`, `μηγε`, `αραγε`, `αγαθονποιησαι`, `κατωκυψας`) **and** the split parts (`αγαθον`, `ποιησαι`, `κατω`, `κυψας`, etc.) in `original_search`.                                                                |
| **Greek**            | Trailing undertie (`‿` `U+203F`), e.g. `μή‿`, `ἵνα‿`, `δέκα‿`, `ἀπ᾽‿`                                                                                  | 13    | Strip `U+203F`.                                                                                                                                                                                                                                                        |
| **Greek**            | Right single quotation mark (`’` `U+2019`, e.g. `ἀλλ’`, `ἀπ’`) & koronis (`᾽` `U+1FBD`, `ἀπ᾽‿`)                                                        | 27    | Strip `’`, `'`, `᾽`.                                                                                                                                                                                                                                                   |
| **Greek**            | Precomposed polytonic/monotonic Greek (`U+0370–U+03FF`, `U+1F00–U+1FFF`) + possible NFD combining marks from OS keyboards (`U+0300–U+036F`)            | All   | Strip `U+0300–U+036F`, map precomposed accented letters to lowercase base `α–ω` (reusing the exhaustive table in [lexicon_normalizer.dart](file:///Users/suragch/Dev/ethnosdev/bsb/database_builder/lib/src/lexicon/lexicon_normalizer.dart)), fold final sigma `ς→σ`. |

---

## 2. Proposed Changes

### Step 1: Normalization, Final-Form Fixing, & Script Detection

#### [NEW] [hebrew_greek_normalizer.dart](file:///Users/suragch/Dev/ethnosdev/bsb/flutter_app/lib/infrastructure/search/hebrew_greek_normalizer.dart)

Pure-Dart utility (no external NFD dependency) providing:
- `String normalizeHebrewGreekToken(String input)`:
  1. Strips Masoretic sof-pasuk suffixes (`RegExp(r'׃.*$')`) and trailing space-separated paragraph markers (`RegExp(r'\s+[פס]$')`).
  2. Strips combining diacritics (`\u0300-\u036F`), Hebrew marks/punctuation (`\u0591-\u05C7`, `\u05F3-\u05F4`), ZWJ/ZWNJ (`\u200C-\u200D`), and Greek editorial punctuation (`¦`, `‿`, `’`, `'`, `᾽`, `·`, `;`).
  3. Maps all precomposed Greek accented/breathing/iota-subscript runes (`U+0370–U+03FF`, `U+1F00–U+1FFF`) to lowercase base `α–ω` and lowercases remaining Greek capitals `Α–Ω`.
  4. Keeps only Hebrew letters (`\u05D0-\u05EA`) and lowercase Greek letters (`\u03B1-\u03C9`).
  5. Folds final forms (`ךםןףץς` → `כמנפצσ`).
- `List<String> extractOriginalIndexTerms(String rawWord)`:
  - For normal words: returns `[normalizeHebrewGreekToken(rawWord)]` (if non-empty).
  - For tokens containing `¦` (9 Greek rows): returns deduplicated `[joined, ...splitParts]` so queries for either `οτι`/`αρμαγεδων` or `αγαθον`/`ποιησαι` match.
- `List<String> normalizeHebrewGreekQuery(String query)`:
  - Splits on whitespace, normalizes each token via `normalizeHebrewGreekToken`, filters empty tokens, preserves order while deduplicating for SQL `IN (...)`.
- `String fixFinalForms(String text)`:
  - Ported directly from GBT's [normalization.dart](file:///Users/suragch/Dev/ethnosdev/gbt/studyapp/database_builder/lib/src/hebrew_greek/normalization.dart) (fixes mid-word finals back to regular and end-of-multi-letter-word regulars to final for both Hebrew and Greek).
- `SearchMode detectSearchMode(String text)`:
  - Returns `SearchMode.hebrew` if `[\u0590-\u05FF]` matches, `SearchMode.greek` if `[\u0370-\u03FF\u1F00-\u1FFF]` matches, else `SearchMode.english`.
- `int? scriptIdForNormalized(String normalized)`:
  - Returns `0` for Hebrew/Aramaic, `1` for Greek (used to partition `original_vocab`).

---

### Step 2: Lazy On-Device Index & Queries in `DatabaseHelper`

#### [MODIFY] [database.dart](file:///Users/suragch/Dev/ethnosdev/bsb/flutter_app/lib/infrastructure/database.dart)

Add lazy index management mirroring `ensureSearchTableExists()`, **not** called during app startup — triggered only when the user first switches to Hebrew/Greek search (or selects a Hebrew/Greek recent search):

- **State & concurrency guard**:
  - `bool _originalSearchTablesEnsured = false;`
  - `Future<void>? _originalSearchBuildFuture;` (coalesces concurrent calls; cleared in `close()`, `init()`, and `setDatabaseForTesting()`).
- **Local tables created inside `database.db`** (automatically recreated on next Hebrew/Greek use if a future `Schema.databaseVersion` replaces the asset DB):
  ```sql
  CREATE TABLE IF NOT EXISTS original_search (
    original_id INTEGER NOT NULL,
    normalized TEXT NOT NULL,
    PRIMARY KEY (original_id, normalized)
  ) WITHOUT ROWID;

  CREATE TABLE IF NOT EXISTS original_vocab (
    script INTEGER NOT NULL,
    normalized TEXT NOT NULL,
    freq INTEGER NOT NULL,
    PRIMARY KEY (script, normalized)
  ) WITHOUT ROWID;
  ```
  - Indexes created *after* bulk insert for speed and compactness:
    - `CREATE INDEX IF NOT EXISTS idx_original_search_norm ON original_search(normalized);`
    - `CREATE INDEX IF NOT EXISTS idx_original_vocab_script_norm ON original_vocab(script, normalized);`
- **Crash-safe, jank-free population**:
  1. Check both tables exist **and** `original_vocab` has `> 0` rows (guards against interrupted builds).
  2. Query `SELECT o._id, o.word, COUNT(i.original) AS freq FROM original o JOIN interlinear i ON i.original = o._id GROUP BY o._id` (uses existing `idx_il_original`).
  3. Pass `(id, word, freq)` tuples into `Isolate.run(...)` to compute all `original_search` rows and aggregated `original_vocab` frequencies off the UI thread.
  4. Write all rows + create indexes inside a single `_database.transaction(...)` with `batch.rawInsert(..., noResult: true)`.
- **New query methods**:
  - `Future<void> ensureOriginalSearchTablesExist()`
  - `Future<List<String>> getOriginalWordsStartingWith(String prefix, {required bool isHebrew, int limit = 3})`:
    - Normalizes `prefix`; uses UTF-8 B-tree range bounds (`normalized >= ? AND normalized < ?`, where upper bound increments the final code unit) instead of `LIKE` so SQLite is guaranteed to use `idx_original_vocab_script_norm` without depending on `PRAGMA case_sensitive_like`:
      ```sql
      SELECT normalized
      FROM original_vocab
      WHERE script = ? AND normalized >= ? AND normalized < ?
      ORDER BY freq DESC, normalized ASC
      LIMIT ?
      ```
  - `Future<List<Reference>> searchVersesByOriginalWords(List<String> normalizedWords)`:
    - Deduplicates `normalizedWords`, queries:
      ```sql
      SELECT i.reference
      FROM original_search os
      JOIN interlinear i ON i.original = os.original_id
      WHERE os.normalized IN (?, ...)
      GROUP BY i.reference
      HAVING COUNT(DISTINCT os.normalized) = ?
      ORDER BY i.reference ASC
      ```
    - Maps `i.reference` to `Reference.fromVerseId(packedInt: ...)`.

---

### Step 3: Shared Dual-Language Highlighting Helper

#### [NEW] [verse_highlight_formatter.dart](file:///Users/suragch/Dev/ethnosdev/bsb/flutter_app/lib/ui/hebrew_greek/verse_highlight_formatter.dart)
#### [MODIFY] [similar_verse_manager.dart](file:///Users/suragch/Dev/ethnosdev/bsb/flutter_app/lib/ui/hebrew_greek/similar_verses/similar_verse_manager.dart)

Extract `VerseDisplayContent` and the English-cluster + Original-word `TextSpan` formatting logic from [similar_verse_manager.dart](file:///Users/suragch/Dev/ethnosdev/bsb/flutter_app/lib/ui/hebrew_greek/similar_verses/similar_verse_manager.dart) into a shared pure formatter accepting a `bool Function(OriginalWord word) isMatch` predicate:
- `SimilarVerseManager` passes `(w) => isExact ? w.originalId == word.originalId : (hasStrongs && w.strongsNumber == word.strongsNumber)`.
- Hebrew/Greek search passes `(w) => extractOriginalIndexTerms(w.word).any(searchWords.contains)`.
- Both get identical English-gloss cluster highlighting (`buildEnglishDisplayWords` + `clusterWordIds`) and original-language highlighting with `Ezra`/`Galatia` fonts.

---

### Step 4: Port & Adapt `HebrewGreekKeyboard`

#### [NEW] [hebrew_greek_keyboard.dart](file:///Users/suragch/Dev/ethnosdev/bsb/flutter_app/lib/ui/search/hebrew_greek_keyboard.dart)

Ported from GBT's [keyboard.dart](file:///Users/suragch/Dev/ethnosdev/gbt/studyapp/lib/ui/search/keyboard.dart) with BSB adaptations:
- Uses BSB's bundled fonts via [font_family.dart](file:///Users/suragch/Dev/ethnosdev/bsb/flutter_app/lib/core/font_family.dart): `Ezra` when `isHebrew == true`, `Galatia` when `isHebrew == false` (replaces hardcoded `'sbl'`).
- Preserves the 3-slot autocomplete candidate bar (`ValueListenable<List<String>>`), 3-row Hebrew (RTL) and Greek (LTR) layouts, haptic feedback (`HapticFeedback.lightImpact`), and bottom action row (language toggle Hebrew ↔ Greek, Space, Backspace, plus optional `VoidCallback? onSearch` button).
- Guards against uninitialized selection (`selection.start < 0` → append at `text.length`) so tapping a key right after mode switch never throws a `RangeError`.

---

### Step 5: Settings, Models, & `SearchManager` Extensions

#### [MODIFY] [user_settings.dart](file:///Users/suragch/Dev/ethnosdev/bsb/flutter_app/lib/ui/settings/user_settings.dart)
- Add `useSystemKeyboardForOriginalSearch` (`bool`, default `false`) persisted under key `'useSystemKeyboardForOriginalSearch'`.

#### [MODIFY] [search_models.dart](file:///Users/suragch/Dev/ethnosdev/bsb/flutter_app/lib/infrastructure/search/search_models.dart)
- Add:
  ```dart
  enum SearchMode {
    english,
    hebrew,
    greek;

    bool get isOriginal => this != SearchMode.english;
    bool get isRtl => this == SearchMode.hebrew;
    Language? get language => switch (this) {
      SearchMode.english => null,
      SearchMode.hebrew => Language.hebrew,
      SearchMode.greek => Language.greek,
    };
  }
  ```

#### [MODIFY] [search_manager.dart](file:///Users/suragch/Dev/ethnosdev/bsb/flutter_app/lib/ui/search/search_manager.dart)
Extend singleton `SearchManager` while preserving **100% of existing English search behavior and APIs**:
- New notifiers:
  - `searchModeNotifier = ValueNotifier<SearchMode>(SearchMode.english)`
  - `useSystemKeyboardNotifier = ValueNotifier<bool>(false)`
  - `isBuildingOriginalIndexNotifier = ValueNotifier<bool>(false)`
  - `candidatesNotifier = ValueNotifier<List<String>>([])`
  - `originalResultsNotifier = ValueNotifier<List<Reference>>([])` (paginated slice, 50/page)
  - `originalFilteredTotalNotifier = ValueNotifier<int>(0)`
  - `originalHasMoreNotifier = ValueNotifier<bool>(false)`
  - `hasSubmittedOriginalSearchNotifier = ValueNotifier<bool>(false)`
- Private state:
  - `List<Reference> _allOriginalResults`, `List<Reference> _filteredOriginalResults`, `Set<String> _submittedOriginalWords`, `int _originalVisibleCount = 50`, `int _candidateRequestId = 0`, bounded LRU `LinkedHashMap` (max 200 entries) for `Future<VerseDisplayContent>` keyed by `(packedVerse, wordsKey, highlightColorArgb, useBritishSpelling)`.
- Key methods & interactions:
  - `init()`: syncs `useSystemKeyboardNotifier.value = _userSettings.useSystemKeyboardForOriginalSearch`, refreshes `recentSearches`, and keeps existing British-spelling refresh logic (evicting LRU cache if British spelling toggled).
  - `setSearchMode(SearchMode mode)`:
    - Records current search if it had results, cancels pending English debounce/requests, clears query, candidates, and results, updates `searchModeNotifier`.
    - When entering Hebrew/Greek mode, fires `unawaited(prepareOriginalSearchIndex())` immediately so index creation starts while the user begins typing.
  - `launchSearch(String query, {bool isExact = true})`:
    - Resets `searchModeNotifier.value = SearchMode.english` before executing, ensuring text-selection search from [text_screen.dart](file:///Users/suragch/Dev/ethnosdev/bsb/flutter_app/lib/ui/text/text_screen.dart) always runs in English mode.
  - `onOriginalTextValueChanged(TextEditingValue value)`:
    - Updates `_currentQuery = value.text`.
    - Extracts word at cursor (ported from GBT's `_getWordRangeAtCursor`) and fetches top-3 prefix matches via `DatabaseHelper.getOriginalWordsStartingWith` with `_candidateRequestId` stale-response guard.
    - Does **not** auto-run verse search (only autocomplete updates live).
  - `replaceWordAtCursor(TextEditingValue value, String candidate)`:
    - Replaces the word at cursor, runs `fixFinalForms`, clears candidate list, returns updated `TextEditingValue`.
  - `submitOriginalSearch(String query)`:
    - Awaits `prepareOriginalSearchIndex()` (showing loading state if still building), normalizes tokens via `normalizeHebrewGreekQuery`, runs `DatabaseHelper.searchVersesByOriginalWords`, populates `matchingBooksNotifier` (`BookMatch` sorted by `bookId`), resets pagination to 50, records `query.trim()` into shared `recentSearches` if results are non-empty.
  - `selectBook(int? bookId)`:
    - Filters either English `_allResults` or original `_allOriginalResults` (resetting pagination to 50 in original mode).
  - `loadMoreOriginal()`: increments visible count by 50 and publishes next slice.
  - `getOriginalVerseContent(Reference ref, Color highlightColor, {bool forceRefresh = false})`:
    - Uses bounded LRU cache + shared `formatHighlightedVerse` from Step 3.
  - `selectRecentSearch(String query)`:
    - Calls `detectSearchMode(query)`.
    - If Hebrew/Greek: switches `searchModeNotifier` to that mode and immediately runs `submitOriginalSearch(query)`.
    - If English: switches to `SearchMode.english` and runs existing English `selectRecentSearch` flow.
  - `recordCurrentSearchIfHasResults()`: handles both English and submitted Hebrew/Greek searches.

---

### Step 6: UI Updates in `SearchPage` & `VerseReferenceModal`

#### [MODIFY] [search_page.dart](file:///Users/suragch/Dev/ethnosdev/bsb/flutter_app/lib/ui/search/search_page.dart)
- Add `FocusNode _focusNode` and `bool _isSwitchingKeyboard = false`.
- Preserve GBT's two platform-proven keyboard behaviors from [search.dart](file:///Users/suragch/Dev/ethnosdev/gbt/studyapp/lib/ui/search/search.dart):
  1. 200 ms delay when switching from system keyboard to in-app keyboard so they never overlap during dismissal.
  2. `onTapOutside: (_) {}` on `TextField` in original mode so tapping virtual keys on macOS/desktop doesn't drop focus.
- **AppBar**:
  - `TextField`:
    - English mode: unchanged (`autofocus: _manager.currentQuery.isEmpty`, `readOnly: false`, hint `'Search verses'`, default font, LTR).
    - Hebrew/Greek mode: wrapped in `Directionality(textDirection: mode.isRtl ? TextDirection.rtl : TextDirection.ltr)`, `readOnly: !useSystemKeyboard`, `showCursor: true`, `fontFamily: fontFamilyForLanguage(mode.language!)`, hint `'Search Hebrew'` / `'Search Greek'`, `onSubmitted` calls `_submitOriginalSearch()`.
  - Actions:
    - English mode: `_buildExactPill(colorScheme)` + Clear button (unchanged).
    - Hebrew/Greek mode:
      - Search `IconButton` (runs `_submitOriginalSearch()` and calls `_focusNode.unfocus()` to dismiss the virtual keyboard).
      - Keyboard-type toggle `IconButton` (`Icons.keyboard_hide_outlined` / `Icons.keyboard_alt_outlined`, tooltip `'Use system keyboard'` / `'Use Hebrew/Greek keyboard'`).
      - Clear button (when text is non-empty).
  - Bottom area (`PreferredSize`):
    - Compact mode selector row: `English` | `Hebrew` (`CustomIcons.aleph`) | `Greek` (`CustomIcons.alpha`).
    - Existing horizontal book filter bar (`All`, `Genesis (n)`, ...) — kept identical in English mode (preserving all existing widget tests) and shown in Hebrew/Greek mode whenever results exist.
    - 2 px `LinearProgressIndicator` when `isLoadingNotifier` or `isBuildingOriginalIndexNotifier` is true.
- **Body**:
  - `Column` with `Expanded` main area + bottom `HebrewGreekKeyboard` (shown only when `mode.isOriginal && _focusNode.hasFocus && !useSystemKeyboard && !_isSwitchingKeyboard`).
  - When `_hasTextNotifier` is false (or in original mode before first submission with empty text): `_buildEmptyQueryView()` with shared Recent Searches (rendering Hebrew/Greek entries with their matching `Ezra`/`Galatia` font and text direction).
  - In original mode while typing before submit (non-empty text, `!hasSubmittedOriginalSearch`): show a subtle prompt ("Tap Search to find matching verses") while the keyboard + live autocomplete bar stay active.
  - In original mode while index is building after submit: centered spinner + `'Preparing Hebrew & Greek index...'`.
  - In original mode with submitted results: paginated `ListView.builder` (infinite scroll when `extentAfter < 300` + `"Load more (X of Y)"` button) showing:
    - Count header: `'${total} ${total == 1 ? 'verse' : 'verses'} found'`.
    - Dual-language tiles matching [similar_verses_page.dart](file:///Users/suragch/Dev/ethnosdev/bsb/flutter_app/lib/ui/hebrew_greek/similar_verses/similar_verses_page.dart) (`FontScale.similarEnglish` + `FontScale.similarOriginal` with `Ezra`/`Galatia` and RTL/LTR).
    - Tapping a tile opens `showVerseReferenceModal(...)` with `initialNormalizedWords: _manager.submittedOriginalWords` and `onOpenInReader: () => _navigateToVerse(ref.bookId, ref.chapter, ref.verse)`.

#### [MODIFY] [reference_modal_sheet.dart](file:///Users/suragch/Dev/ethnosdev/bsb/flutter_app/lib/ui/hebrew_greek/reference_modal_sheet.dart)
- Add two optional parameters to `showVerseReferenceModal` and `VerseReferenceModal`:
  - `Set<String>? initialNormalizedWords`: used as a selection fallback in `_loadVerse()` so opening a verse from Hebrew/Greek search automatically pre-selects the first matching original word and loads its lexicon entry.
  - `VoidCallback? onOpenInReader`: when non-null, shows an `IconButton(icon: Icon(Icons.menu_book_outlined), tooltip: 'Open in Bible')` in the modal header next to Close that pops the modal and invokes `onOpenInReader` (which opens the verse tab in `TabManager` and pops `SearchPage`).

---

## 3. Verification Plan

### Automated Tests
Run `flutter test` and `flutter analyze` from `/Users/suragch/Dev/ethnosdev/bsb/flutter_app`:

1. **[NEW] `test/hebrew_greek_normalizer_test.dart`**
   - Verifies BSB-specific edge cases directly from the audit:
     - `אֶחָֽד׃פ` → `אחד`, `הָאָֽרֶץ׃ס` → `הארצ`, `יִשְׂרָאֵֽל׃׆ס` → `ישראל`
     - `יִשְׂרָאֵֽ֑ל פ` → `ישראל`
     - `אֱ‍ֽלֹהִ֗ים` (with `U+200D`) → `אלהימ`
     - `עַל־` (maqaf) → `על`
     - `ὅ¦τι` → `['οτι', 'ο', 'τι']`, `ἀγαθὸν¦ποιῆσαι` → `['αγαθονποιησαι', 'αγαθον', 'ποιησαι']`, `Ἁρ¦μαγεδών` → `['αρμαγεδων', 'αρ', 'μαγεδων']`
     - `μή‿` → `μη`, `ἀπ᾽‿` → `απ`, `ἀλλ’` → `αλλ`
     - NFD-decomposed Greek input (`ε\u0301`) → `ε`
     - `fixFinalForms` for Hebrew & Greek mid-word and end-of-word transitions
     - `detectSearchMode` for English, Hebrew, Aramaic, and Greek strings.

2. **[NEW] `test/original_search_database_test.dart`** (using `sqflite_common_ffi`)
   - Tests `ensureOriginalSearchTablesExist()` idempotency and recovery if tables exist but are empty.
   - Tests `getOriginalWordsStartingWith` prefix matching, script separation (Hebrew vs Greek), and frequency-descending order.
   - Tests `searchVersesByOriginalWords` for single word, multi-word AND, Aramaic words in Hebrew mode, sof-pasuk `׃פ`/`׃ס` words, and Greek `¦` compound/split words.

3. **[MODIFY] [search_page_test.dart](file:///Users/suragch/Dev/ethnosdev/bsb/flutter_app/test/search_page_test.dart)**
   - Keep **all** existing English search widget & unit tests passing untouched.
   - Add tests for:
     - Switching between English / Hebrew / Greek modes (verifying `Exact` chip hides, virtual keyboard appears, font & directionality switch).
     - Typing on `HebrewGreekKeyboard` (character insertion, final-form correction, backspace, tapping autocomplete candidate replaces word at cursor).
     - Submitting Hebrew/Greek search hides keyboard, renders dual-language highlighted results, populates book filter chips, and paginates (`Load more`).
     - Tapping a result opens `VerseReferenceModal` with the matching word pre-selected, and tapping `'Open in Bible'` navigates via `TabManager`.
     - Shared recent searches: tapping a Hebrew or Greek history item switches mode and executes the search.
     - `SearchManager.launchSearch` resets back to English mode.

### Manual Verification (Device / Simulator)
- Measure first-time lazy index build duration on a real mobile device and verify zero UI jank during the `Isolate.run` + transaction build.
- Test toggling between in-app keyboard and system keyboard on iOS, Android, and macOS (checking focus retention on macOS and smooth 200 ms transition on mobile).
- Verify RTL cursor placement and visual rendering with `Ezra` (Hebrew/Aramaic) and `Galatia` (Greek) in light, dark, and custom themes.
