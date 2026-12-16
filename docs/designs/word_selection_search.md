# Implementation Plan: Continued Long-Press Word/Phrase Search & Interlinear Pre-Selection

Status: **Ready to Implement**  
Date: 2026-12-15  
Scope: `flutter_app` (`bsb` repository only — no changes to the published `scripture` package)

---

## 1. Overview & User Experience

Currently, long-pressing a word in `ChapterText` (Flutter's default `500ms` `kLongPressTimeout`) highlights the entire verse and slides up the bottom selection bar with:

`[Highlight] [Note] [Copy] [Hebrew/Greek] [More]`

This feature adds a **two-stage long press** that lets users quickly select a single word (or drag handles to select a phrase) to search the Bible or jump directly to that word in the Hebrew/Greek interlinear view:

1. **Stage 1 — Initial long press (`~500ms`):** Highlights the whole verse and shows the bottom bar with **More** (unchanged).
2. **Stage 2 — Continued hold (`+500ms`, ~`1000ms` total):** If the user keeps holding without lifting, adding a second finger, or moving past `kTouchSlop`:
   - Fires subtle haptic feedback (`HapticFeedback.selectionClick()`).
   - Narrows the selection to just the pressed word (`selectWord(wordId)`).
   - Enters **word-selection mode**, replacing the 5th bottom bar button **More** (`Icons.more_horiz`) with **Search** (`Icons.search`).
3. **Adjusting selection (sticky mode):**
   - **Verse mode (normal long press):** Stays on **More** even if the user drags the selection handles (preserving trimmed partial-verse workflows such as *More → Add to Playlist*).
   - **Word-selection mode (continued long press):** Stays on **Search** after lifting and dragging the selection handles to expand into a phrase, until the selection is cleared or a new long press begins.
4. **Tapping Search:**
   - Cleans punctuation from the selected word/phrase (preserving internal apostrophes and hyphens).
   - Clears the reader selection, records any previous search with results, configures `SearchManager` with **Exact ON** and book filter reset to **All**, starts the search immediately (no 250ms debounce), and navigates to `SearchPage` (keyboard stays closed because a query is pre-filled).
   - Allows 1-character exact searches (e.g., `"I"`, `"a"`) while keeping the 2-character minimum for non-exact prefix typing.
5. **Tapping Hebrew/Greek in word-selection mode:**
   - Opens `HebrewGreekScreen` on the verse and pre-selects the matching English/original word chip (and loads its lexicon details) for the selected word — or the first word of a selected phrase — falling back to the first word of the verse if unmatched.
   - Normal verse mode continues opening on the first word of the verse.

### Non-Goals
- No changes to the `scripture` package (`^0.18.0` on pub.dev).
- No changes to `More` popup menu items, `Highlight`, `Note`, or `Copy`.
- No database schema changes or `database.db` rebuild.
- No selection changes in `PlaylistPresentationPage`, `PassageTrimDialog`, or `_FootnoteDialog` (none of those use `onSelectionRequested` or the reader bottom bar).

---

## 2. Architectural Summary

| Layer | Files | Responsibility |
|---|---|---|
| Gesture & Mode | `flutter_app/lib/ui/text/chapter/chapter_text.dart` | Wrap `UsfmWidget` in a `Listener`; track single-pointer hold + touch slop; run `500ms` escalation timer after `onSelectionRequested`; manage `_isWordSelectionMode` and notify parent via `onWordSelectionModeChanged`. |
| Bottom Bar & Actions | `flutter_app/lib/ui/text/text_screen.dart` | Track `_isWordSelectionModeNotifier`; swap 5th bottom bar item between **More** and **Search**; implement `_handleSearch()`; pass initial word target to `HebrewGreekScreen` when in word-selection mode. |
| Search Cleaning & Matching | `flutter_app/lib/infrastructure/search/bible_search_service.dart` | Add `cleanSelectionForSearch(String)`; update `_buildExactPhraseRegex` so stripped phrases match and highlight across inter-word punctuation (e.g. `"heaven and earth"` matches `"heaven, and earth"`). |
| Search Launch & 1-Char Exact | `flutter_app/lib/ui/search/search_manager.dart` | Add `launchSearch(String query, {bool isExact = true})`; allow 1-character queries when `isExact == true` while keeping `>= 2` chars for non-exact typing; prevent duplicate query in `init()` when a search is already in flight. |
| Interlinear Pre-Selection | `flutter_app/lib/ui/hebrew_greek/hebrew_greek_screen.dart`, `flutter_app/lib/ui/hebrew_greek/verse_page_manager.dart` | Accept optional `initialWordText` and `initialWordIndex` on `HebrewGreekScreen` / `VersePageManager.requestVerseContent`; add `findMatchingEnglishWord(...)` matcher using normalized token + verse position disambiguation. |

---

## 3. Step-by-Step Implementation Details

### Step 1 — Search Cleaning & Punctuation-Tolerant Exact Phrase Matching

**File:** `flutter_app/lib/infrastructure/search/bible_search_service.dart`

1. **Add `cleanSelectionForSearch` static helper:**
   ```dart
   static final RegExp _searchableWordToken = RegExp(
     r"[\p{L}\p{N}]+(?:['’-][\p{L}\p{N}]+)*",
     unicode: true,
   );

   /// Extracts searchable words from raw selected scripture text.
   ///
   /// Strips surrounding and internal punctuation (quotes, commas, periods,
   /// em-dashes, etc.) while preserving word-internal apostrophes and hyphens,
   /// and normalizes whitespace to single spaces.
   static String cleanSelectionForSearch(String rawText) {
     return _searchableWordToken
         .allMatches(rawText)
         .map((m) => m.group(0)!)
         .join(' ');
   }
   ```
   **Examples verified:**
   - `"beginning,"` → `"beginning"`
   - `"“Come,”"` → `"Come"`
   - `"God’s,"` → `"God’s"`
   - `"‘Jesus’"` → `"Jesus"`
   - `"seed-bearing"` → `"seed-bearing"`
   - `"remain—these"` → `"remain these"`
   - `"heaven, and the earth."` → `"heaven and the earth"`
   - `"I"` / `"a"` → `"I"` / `"a"`
   - `"???"` / `"—"` → `""`

2. **Update `_buildExactPhraseRegex` for inter-word punctuation tolerance:**
   Currently line 128 joins escaped words with `r'\s+'`. SQLite FTS4 tokenizes punctuation as separators, so `"heaven and earth"` already returns verses containing `"heaven, and earth"` or `"remain—these"`, but `_buildExactPhraseRegex` failed to highlight them (and `matchesLocalizedText` in British mode filtered them out).

   Update `_buildExactPhraseRegex` to allow non-word punctuation/whitespace between adjacent words in a phrase:
   ```dart
   static RegExp? _buildExactPhraseRegex(
     String phrase, {
     bool allowLastWordPrefix = false,
   }) {
     final words = phrase
         .split(RegExp(r'\s+'))
         .where((w) => w.isNotEmpty)
         .map(RegExp.escape)
         .join(r'[^\p{L}\p{N}]+');
     if (words.isEmpty) return null;
     final prefix = RegExp(r'^[\p{L}\p{N}]', unicode: true).hasMatch(phrase)
         ? r'\b'
         : '';
     final suffix =
         (!allowLastWordPrefix &&
             RegExp(r'[\p{L}\p{N}]$', unicode: true).hasMatch(phrase))
         ? r'\b'
         : '';
     return RegExp(
       prefix + words + suffix,
       caseSensitive: false,
       unicode: true,
     );
   }
   ```
   **Invariants preserved:**
   - Single-word exact queries still enforce `\bword\b` (never matching prefixes/suffixes like `God` in `godly`).
   - Multi-word exact queries without trailing space still allow prefix on the last word (`perfect hatr` → `perfect hatred`), while trailing space enforces whole-word boundary (`in the ` excludes `in them`).
   - Word boundaries at the start of phrases still reject substrings (`his favour` does not match `All this favour`).
   - Exact phrases with stripped punctuation (`faith hope and love` or `remain these`) both match and highlight (`faith, hope, and love`, `remain—these`) in both American and British spelling modes.

---

### Step 2 — External Exact Search Launch & 1-Character Exact Query Support

**File:** `flutter_app/lib/ui/search/search_manager.dart`

1. **Centralize minimum query length check:**
   Replace hardcoded `trimmed.length >= 2` / `< 2` checks with a helper:
   ```dart
   static bool _meetsMinQueryLength(String query, {required bool isExact}) {
     if (isExact) {
       return ParsedExactQuery.parse(query) != null;
     }
     return query.trim().length >= 2;
   }
   ```
   Apply `_meetsMinQueryLength` consistently in:
   - `init()`
   - `setExactMatch(bool isExact)` — note: when toggling `isExact` from `true` to `false` on a 1-char query like `"I"`, clear `_allResults`, `resultsNotifier`, `matchingBooksNotifier`, `selectedBookIdNotifier`, and `isLoadingNotifier` so stale exact results do not remain displayed.
   - `onQueryChanged(String query)`
   - `submitSearch(String query)`
   - `recordCurrentSearchIfHasResults()`
   - `recordSearch(String query, {bool? isExact})`: check `_meetsMinQueryLength(query, isExact: isExact ?? isExactNotifier.value)` before persisting `query.trim()` to `_userSettings.addRecentSearch(...)`.

2. **Prevent duplicate in-flight query in `init()`:**
   Update `init()` so it only re-executes when a previous search actually completed under a different spelling setting:
   ```dart
   void init() {
     recentSearchesNotifier.value = _userSettings.recentSearches;
     if (!isLoadingNotifier.value &&
         _lastSearchUseBritishSpelling != null &&
         _meetsMinQueryLength(_currentQuery, isExact: isExactNotifier.value) &&
         _lastSearchUseBritishSpelling != _searchService.useBritishSpelling) {
       _executeSearch(_currentQuery);
     }
   }
   ```

3. **Add `launchSearch` for immediate programmatic search:**
   ```dart
   /// Replaces the current search session with [query], resets the book filter
   /// and scroll offsets, sets exact-match mode, and executes immediately
   /// without debounce.
   Future<void> launchSearch(String query, {bool isExact = true}) async {
     final prevQuery = _currentQuery;
     final prevExact = isExactNotifier.value;
     final shouldRecordPrev =
         _meetsMinQueryLength(prevQuery, isExact: prevExact) &&
         _lastCompletedQuery == prevQuery &&
         _allResults.isNotEmpty;

     _debounceTimer?.cancel();
     isExactNotifier.value = isExact;
     selectedBookIdNotifier.value = null;
     scrollOffset = 0.0;
     bookFilterScrollOffset = 0.0;
     _allResults = [];
     resultsNotifier.value = [];
     matchingBooksNotifier.value = [];
     _lastCompletedQuery = null;
     _lastSearchUseBritishSpelling = _searchService.useBritishSpelling;
     _currentQuery = query;

     if (shouldRecordPrev) {
       unawaited(recordSearch(prevQuery, isExact: prevExact));
     }

     if (_meetsMinQueryLength(query, isExact: isExact)) {
       await _executeSearch(query);
     } else {
       isLoadingNotifier.value = false;
     }
   }
   ```
   **Why synchronous state mutation matters:** `TextScreen._handleSearch()` calls `unawaited(searchManager.launchSearch(...))` immediately before `Navigator.push(..., SearchPage())`. Because `_currentQuery`, `isExactNotifier`, `selectedBookIdNotifier`, `scrollOffset`, `_lastSearchUseBritishSpelling`, and `isLoadingNotifier` are all updated synchronously before the first `await`, `SearchPage.initState()` immediately sees:
   - `_textController.text == query`
   - `autofocus: false` (keyboard does not pop up over results)
   - `Exact` chip selected and `All` book chip selected
   - Loading indicator active, with no duplicate query fired by `_manager.init()`.

   *(Note: Check `SearchPage._navigateToVerse` — it calls `_manager.recordSearch(_textController.text)`, which will now automatically respect `_manager.isExactNotifier.value` for 1-character exact queries.)*

---

### Step 3 — Two-Stage Continued Long-Press Detection in `ChapterText`

**File:** `flutter_app/lib/ui/text/chapter/chapter_text.dart`

1. **Add backwards-compatible callback to `ChapterText`:**
   Keep `onSelectionChanged` untouched so all existing callers and tests remain source-compatible, and add:
   ```dart
   final ValueChanged<bool>? onWordSelectionModeChanged;
   ```
   Also define a `@visibleForTesting` constant:
   ```dart
   @visibleForTesting
   static const Duration continuedLongPressDuration = Duration(milliseconds: 500);
   ```

2. **Add pointer & timer state to `_ChapterTextState`:**
   ```dart
   final Set<int> _activePointers = {};
   int? _primaryPointerId;
   Offset? _pointerDownPosition;
   bool _pointerMovedBeyondSlop = false;
   Timer? _continuedLongPressTimer;
   bool _isWordSelectionMode = false;
   ```
   Add import `'package:flutter/services.dart';` for `HapticFeedback`.

3. **Pointer tracking helpers:**
   ```dart
   void _cancelContinuedLongPressTimer() {
     _continuedLongPressTimer?.cancel();
     _continuedLongPressTimer = null;
   }

   void _setWordSelectionMode(bool value) {
     if (_isWordSelectionMode == value) return;
     _isWordSelectionMode = value;
     if (mounted) {
       widget.onWordSelectionModeChanged?.call(value);
     }
   }

   void _handlePointerDown(PointerDownEvent event) {
     _activePointers.add(event.pointer);
     if (_activePointers.length == 1) {
       _primaryPointerId = event.pointer;
       _pointerDownPosition = event.position;
       _pointerMovedBeyondSlop = false;
     } else {
       // Multi-touch (e.g. pinch-to-zoom) cancels escalation
       _pointerMovedBeyondSlop = true;
       _cancelContinuedLongPressTimer();
     }
   }

   void _handlePointerMove(PointerMoveEvent event) {
     if (event.pointer != _primaryPointerId || _pointerDownPosition == null) {
       return;
     }
     if ((event.position - _pointerDownPosition!).distance > kTouchSlop) {
       _pointerMovedBeyondSlop = true;
       _cancelContinuedLongPressTimer();
     }
   }

   void _handlePointerUpOrCancel(PointerEvent event) {
     _activePointers.remove(event.pointer);
     if (event.pointer == _primaryPointerId) {
       _cancelContinuedLongPressTimer();
       _primaryPointerId = null;
       _pointerDownPosition = null;
     }
   }
   ```

4. **Two-stage selection request handler:**
   Replace the inline `onSelectionRequested` closure on `UsfmWidget` with:
   ```dart
   void _handleSelectionRequested(int wordId, List<UsfmLine> verseLines) {
     _cancelContinuedLongPressTimer();
     _setWordSelectionMode(false);
     ScriptureLogic.highlightVerse(_selectionController, verseLines, wordId);

     if (_primaryPointerId != null && !_pointerMovedBeyondSlop) {
       _continuedLongPressTimer = Timer(
         ChapterText.continuedLongPressDuration,
         () => _promoteToWordSelection(wordId),
       );
     }
   }

   void _promoteToWordSelection(int wordId) {
     _continuedLongPressTimer = null;
     if (!mounted ||
         _primaryPointerId == null ||
         _pointerMovedBeyondSlop ||
         !_selectionController.hasSelection) {
       return;
     }
     HapticFeedback.selectionClick();
     _setWordSelectionMode(true);
     _selectionController.selectWord(wordId);
   }
   ```
   **Wrap `UsfmWidget` in `Listener`:**
   ```dart
   Listener(
     behavior: HitTestBehavior.translucent,
     onPointerDown: _handlePointerDown,
     onPointerMove: _handlePointerMove,
     onPointerUp: _handlePointerUpOrCancel,
     onPointerCancel: _handlePointerUpOrCancel,
     child: UsfmWidget(
       ...
       onSelectionRequested: (wordId) =>
           _handleSelectionRequested(wordId, verseLines),
       ...
     ),
   )
   ```

5. **Lifecycle & reset invariants in `_ChapterTextState`:**
   - `_handleSelectionChange()`: if `!_selectionController.hasSelection`, call `_cancelContinuedLongPressTimer()` and `_setWordSelectionMode(false)`.
   - `didUpdateWidget`: when `bookId` or `chapter` changes, call `_cancelContinuedLongPressTimer()`, `_setWordSelectionMode(false)`, and clear `_activePointers` / `_primaryPointerId` / `_pointerDownPosition`.
   - `dispose()`: call `_cancelContinuedLongPressTimer()`.
   - **Single-word verse edge case:** If a verse contains only one word, `_selectionController.selectWord(wordId)` does not re-notify because `startId` and `endId` are unchanged, so calling `_setWordSelectionMode(true)` independently guarantees the bottom bar still switches from **More** to **Search**.

---

### Step 4 — Bottom Bar **Search** Action & Mode Wiring in `TextScreen`

**File:** `flutter_app/lib/ui/text/text_screen.dart`

1. **Add word-selection mode notifier:**
   ```dart
   final _isWordSelectionModeNotifier = ValueNotifier<bool>(false);
   ```
   Dispose it in `dispose()`.

2. **Wire `ChapterText.onWordSelectionModeChanged` and reset on page change:**
   - In `PageView.builder`:
     ```dart
     onWordSelectionModeChanged: (isWordMode) {
       if (_isWordSelectionModeNotifier.value != isWordMode) {
         _isWordSelectionModeNotifier.value = isWordMode;
       }
     },
     ```
   - In `onSelectionChanged`:
     ```dart
     if (!hasSelection && _isWordSelectionModeNotifier.value) {
       _isWordSelectionModeNotifier.value = false;
     }
     ```
   - In `_pageController` listener (when `currentIndex != _pageIndex`) and `_navigateToChapterAndSection` (when `currentPage != index`):
     - Clear `_activeController?.clear()`.
     - Reset `_showBottomBarNotifier.value = false` and `_isWordSelectionModeNotifier.value = false`.

3. **Swap 5th bottom bar item in `_buildBottomMenuBar()`:**
   Wrap the `BottomNavigationBar` in `ValueListenableBuilder<bool>(valueListenable: _isWordSelectionModeNotifier, builder: (context, isWordMode, _) { ... })`:
   ```dart
   items: [
     const BottomNavigationBarItem(
       icon: Icon(Icons.border_color),
       label: 'Highlight',
     ),
     const BottomNavigationBarItem(
       icon: Icon(Icons.edit_note),
       label: 'Note',
     ),
     const BottomNavigationBarItem(
       icon: Icon(Icons.content_copy),
       label: 'Copy',
     ),
     BottomNavigationBarItem(
       icon: _getLanguageIcon(language),
       label: _getLanguageLabel(language),
     ),
     isWordMode
         ? const BottomNavigationBarItem(
             icon: Icon(Icons.search),
             label: 'Search',
           )
         : BottomNavigationBarItem(
             icon: Icon(Icons.more_horiz, key: _moreKey),
             label: 'More',
           ),
   ],
   ```

4. **Dispatch actions in `_handleBottomBarTap`:**
   Capture `final isWordMode = _isWordSelectionModeNotifier.value;` at the top of `_handleBottomBarTap`:
   - `case 3`: `_handleHebrewGreek(reference, language, isWordMode: isWordMode);`
   - `case 4`: `shouldClear = isWordMode ? _handleSearch() : await _handleMore(reference);`

5. **Implement `_handleSearch()`:**
   ```dart
   bool _handleSearch() {
     if (_activeController == null || !_activeController!.hasSelection) {
       return false;
     }
     final rawText = _activeController!.getSelectedText();
     final cleaned = BibleSearchService.cleanSelectionForSearch(rawText);
     if (cleaned.isEmpty) {
       if (mounted) {
         ScaffoldMessenger.of(context).showSnackBar(
           const SnackBar(
             content: Text('No searchable word selected'),
             duration: Duration(milliseconds: 1200),
           ),
         );
       }
       return false;
     }

     // Append trailing space for multi-word exact phrases so ParsedExactQuery
     // matches the final word as a whole word (e.g., "in the " excludes "in them").
     final query = cleaned.contains(' ') ? '$cleaned ' : cleaned;

     if (getIt.isRegistered<SearchManager>()) {
       unawaited(getIt<SearchManager>().launchSearch(query, isExact: true));
     }

     Navigator.of(context).push(
       MaterialPageRoute(builder: (context) => const SearchPage()),
     );
     return true;
   }
   ```
   Returning `true` causes `_handleBottomBarTap` to immediately clear `_activeController?.clear()`, matching `Copy`, `Hebrew/Greek`, `Compare`, and `Cross Reference`. Returning `false` on punctuation-only selection leaves the handles visible so the user can adjust the selection.

6. **Update `_handleHebrewGreek` for word-mode pre-selection:**
   ```dart
   void _handleHebrewGreek(
     Reference reference,
     Language language, {
     bool isWordMode = false,
   }) {
     String? initialWordText;
     int? initialWordIndex;
     if (isWordMode &&
         _activeController != null &&
         _activeController!.hasSelection &&
         _activeController!.startId != null) {
       final cleaned = BibleSearchService.cleanSelectionForSearch(
         _activeController!.getSelectedText(),
       );
       if (cleaned.isNotEmpty) {
         initialWordText = cleaned.split(' ').first;
         initialWordIndex = _activeController!.startId! % 1000;
       }
     }

     Navigator.of(context).push(
       MaterialPageRoute(
         builder: (context) => HebrewGreekScreen(
           bookId: reference.bookId,
           chapter: reference.chapter,
           verse: reference.verse ?? 1,
           language: language,
           initialWordText: initialWordText,
           initialWordIndex: initialWordIndex,
         ),
       ),
     );
   }
   ```

---

### Step 5 — Hebrew/Greek Interlinear Word Pre-Selection

**Files:**
- `flutter_app/lib/ui/hebrew_greek/hebrew_greek_screen.dart`
- `flutter_app/lib/ui/hebrew_greek/verse_page_manager.dart`

1. **Extend `HebrewGreekScreen` and `_VersePageView` with optional initial word fields:**
   ```dart
   class HebrewGreekScreen extends StatefulWidget {
     const HebrewGreekScreen({
       super.key,
       required this.bookId,
       required this.chapter,
       required this.verse,
       required this.language,
       this.initialWordText,
       this.initialWordIndex,
     });

     final int bookId;
     final int chapter;
     final int verse;
     final Language language;
     final String? initialWordText;
     final int? initialWordIndex;
     ...
   ```
   In `_HebrewGreekScreenState.build`'s `PageView.builder`, pass `initialWordText` and `initialWordIndex` **only** to the initial verse page (`final isInitialVerse = (index + 1) == safeVerse;`), so swiping to neighboring verses still opens on their first word as before.

2. **Add word-matching helper in `VersePageManager` (`verse_page_manager.dart`):**
   `englishWords` are already sorted by `bsbSort` (BSB English reading order) and localized via `BsbTextLocalizer` when British spelling is enabled. Each `OriginalWord` chip may contain one or more English words in `englishGloss` (e.g., `"In the beginning"`, `"God"`, `"created"`, `"the heavens"`).

   Add a `@visibleForTesting` static matcher:
   ```dart
   static final RegExp _tokenRegex = RegExp(
     r"[\p{L}\p{N}]+(?:['’-][\p{L}\p{N}]+)*",
     unicode: true,
   );

   static List<String> _tokenize(String text) => _tokenRegex
       .allMatches(text.toLowerCase())
       .map((m) => m.group(0)!)
       .toList();

   static String _stripPossessiveAndSplit(String token) {
     return token
         .replaceAll(RegExp(r"['’]s$"), '')
         .replaceAll(RegExp(r"['’]$"), '');
   }

   @visibleForTesting
   static OriginalWord? findMatchingEnglishWord(
     List<OriginalWord> englishWords, {
     required String targetWord,
     int? targetWordIndex,
   }) {
     final targetTokens = _tokenize(targetWord);
     if (targetTokens.isEmpty || englishWords.isEmpty) return null;
     final target = targetTokens.first;
     final normalizedTarget = _stripPossessiveAndSplit(target);

     final flattened = <(OriginalWord word, String token, int flatIndex)>[];
     int flatIndex = 0;
     for (final word in englishWords) {
       for (final token in _tokenize(word.englishGloss)) {
         flattened.add((word, token, flatIndex));
         flatIndex++;
       }
     }
     if (flattened.isEmpty) return null;

     OriginalWord? pickClosest(
       Iterable<(OriginalWord, String, int)> candidates,
     ) {
       final list = candidates.toList();
       if (list.isEmpty) return null;
       if (targetWordIndex == null || list.length == 1) {
         return list.first.$1;
       }
       list.sort(
         (a, b) =>
             (a.$3 - targetWordIndex).abs().compareTo((b.$3 - targetWordIndex).abs()),
       );
       return list.first.$1;
     }

     // Pass 1: exact lowercase token match (closest to targetWordIndex)
     final exactMatch = pickClosest(flattened.where((e) => e.$2 == target));
     if (exactMatch != null) return exactMatch;

     // Pass 2: possessive / hyphen-part match (e.g. "God's" <-> "God", "seed-bearing" <-> "seed")
     final relaxedMatch = pickClosest(
       flattened.where((e) {
         final norm = _stripPossessiveAndSplit(e.$2);
         if (norm == normalizedTarget) return true;
         final parts = e.$2.split('-');
         final targetParts = target.split('-');
         return parts.any((p) => _stripPossessiveAndSplit(p) == normalizedTarget) ||
             targetParts.any((p) => _stripPossessiveAndSplit(p) == norm);
       }),
     );
     return relaxedMatch;
   }
   ```

3. **Use `findMatchingEnglishWord` in `VersePageManager.requestVerseContent`:**
   ```dart
   Future<void> requestVerseContent({
     required int bookId,
     required int chapter,
     required int verse,
     String? initialWordText,
     int? initialWordIndex,
   }) async {
     ...
     if (selectedWord == null &&
         (englishWords.isNotEmpty || originalWords.isNotEmpty)) {
       OriginalWord? initialWord;
       if (initialWordText != null && englishWords.isNotEmpty) {
         initialWord = findMatchingEnglishWord(
           englishWords,
           targetWord: initialWordText,
           targetWordIndex: initialWordIndex,
         );
       }
       initialWord ??= englishWords.isNotEmpty
           ? englishWords.first
           : originalWords.first;
       await selectWord(initialWord);
     } else {
       notifyListeners();
     }
   }
   ```
   Because `EnglishPassageCard` and `OriginalPassageCard` both read `verseManager.selectedWord` (including `clusterWordIds`), calling `selectWord(initialWord)` highlights both the English chip and its corresponding Hebrew/Greek/Aramaic word(s) and loads the lexicon entry automatically.

---

## 4. Edge Cases & Pitfalls to Guard Against

1. **Duplicate search on `SearchPage` open:** Calling `launchSearch` right before pushing `SearchPage` must mutate `_currentQuery` and `_lastSearchUseBritishSpelling` synchronously before awaiting, and `SearchManager.init()` must skip re-running while `isLoadingNotifier.value` is `true`.
2. **Trailing prefix matching on selected phrases:** `ParsedExactQuery.parse("in the")` defaults to `allowLastWordPrefix = true` (matching `"in them"` / `"in their"`). Appending a trailing space (`"in the "`) for multi-word selections disables last-word prefix matching without changing typed-search behavior, and `recordSearch` trims it cleanly for Recent Searches.
3. **1-character exact toggle back to non-exact:** If a user launches Search on `"I"` (Exact ON) and then taps the **Exact** chip OFF, `setExactMatch(false)` must clear the results list rather than leaving stale exact results visible or running an `"i*"` prefix query.
4. **Pointer movement & multi-touch cancellation:** Track active pointers in a `Set<int>` so pinch-to-zoom or dragging past `kTouchSlop` immediately cancels the escalation timer and prevents unexpected shrinkage to a single word.
5. **Single-word verses:** Calling `_setWordSelectionMode(true)` independently of `_selectionController.selectWord(wordId)` ensures the bottom bar still switches to **Search** even if `startId == endId` before escalation.
6. **Punctuation-only selection:** If a user selects a standalone punctuation token (e.g., punctuation split after an inline footnote) and taps **Search**, `cleanSelectionForSearch` returns `""`; `_handleSearch` shows a SnackBar and preserves selection so the user can drag a handle onto an adjacent word.
7. **Repeated words in a verse for Hebrew/Greek:** Using `startId % 1000` (`targetWordIndex`) disambiguates repeated words (e.g., the 2nd `"the"` in Genesis 1:1 highlights `"the heavens"` instead of `"In the beginning"`).
8. **Existing test compatibility:** Keeping `ChapterText.onSelectionChanged` unchanged and adding `onWordSelectionModeChanged` as an optional parameter preserves full compatibility with `text_menu_more_test.dart`, `safe_area_bottom_nav_test.dart`, and `verse_scrubber_test.dart`.

---

## 5. Test Plan

### 1. Unit Tests — Search Cleaning, Punctuation-Tolerant Exact Phrases & 1-Char Exact (`flutter_app/test/bible_search_service_test.dart` & `flutter_app/test/bible_search_localization_test.dart`)
- `BibleSearchService.cleanSelectionForSearch`:
  - Strips leading/trailing quotes, commas, periods, semicolons, parentheses.
  - Preserves internal apostrophes (`God’s`, `don't`) and hyphens (`seed-bearing`).
  - Splits em-dashes (`remain—these` → `remain these`) and collapses multiple spaces.
  - Strips internal commas in phrases (`heaven, and earth` → `heaven and earth`).
  - Returns `""` for punctuation-only input (`???`, `—`).
- `BibleSearchService.computeMatchSpans` & `matchesLocalizedText`:
  - Exact phrase `"heaven and earth"` matches and highlights `"heaven, and earth"`.
  - Exact phrase `"remain these"` matches and highlights `"remain—these"`.
  - Exact single-character word `"I"` / `"a"` matches whole word only (does not match inside `"in"` or `"and"`).
  - Real SQLite FTS4 integration check (American & British): exact `"I"` and exact `"faith hope and love"` return expected verses with non-empty `matchSpans`.

### 2. Unit Tests — `SearchManager` (`flutter_app/test/search_page_test.dart`)
- `launchSearch('shepherd', isExact: true)`:
  - Sets `isExactNotifier.value == true`, resets `selectedBookIdNotifier.value == null` and scroll offsets to `0.0`, records previous completed search with results into Recent Searches, and executes immediately without waiting 250ms.
  - Opening `SearchPage` right after `launchSearch` does not fire a duplicate DB query and renders with `Exact` chip selected and `autofocus == false`.
- 1-character exact queries:
  - `launchSearch('I', isExact: true)` executes and populates results.
  - Toggling `setExactMatch(false)` while query is `'I'` clears results and does not query.
  - Typing a 1-character query with `isExact == false` still does not query.

### 3. Unit & Widget Tests — Hebrew/Greek Pre-Selection (`flutter_app/test/hebrew_greek_test.dart`)
- `VersePageManager.findMatchingEnglishWord`:
  - Matches single-word gloss (`"created"` → `בָּרָא`).
  - Matches a word inside a multi-word gloss (`"beginning"` → `"In the beginning"`).
  - Disambiguates repeated words using `targetWordIndex` (e.g. 2nd `"the"` at index 5 picks `"the heavens"`, not `"In the beginning"`).
  - Handles possessive/hyphenated variations (`"God’s"` ↔ `"God"`).
  - Returns `null` when unmatched, and `requestVerseContent` falls back to `englishWords.first`.
- `HebrewGreekScreen` widget test:
  - Passing `initialWordText` / `initialWordIndex` highlights the matching English & original chips and loads that word's lexicon details on the initial verse, while swiping to another verse selects that verse's first word.

### 4. Widget Tests — Two-Stage Long Press & Bottom Bar Search (`flutter_app/test/word_selection_search_test.dart`)
- **Normal long press (`500ms`, then release):** Highlights whole verse, shows **More** (not **Search**).
- **Continued long press (`500ms` + `500ms` without lifting):** Narrows selection to the single pressed word, triggers haptic feedback, swaps **More** to **Search**.
- **Pointer movement past `kTouchSlop` during extra hold:** Cancels escalation; whole verse stays selected with **More**.
- **Multi-touch during extra hold:** Cancels escalation; whole verse stays selected with **More**.
- **Sticky mode on handle drag:**
  - Starting in word-selection mode and expanding selection range to a phrase keeps **Search** visible.
  - Starting in normal verse mode and shrinking selection range keeps **More** visible.
- **Tapping Search:**
  - Single word → clears selection, launches `SearchPage` with cleaned single word, Exact ON, book filter reset to All.
  - Multi-word phrase → clears selection, launches `SearchPage` with cleaned phrase + trailing space, Exact ON.
  - Punctuation-only selection → shows SnackBar, does not navigate, preserves selection.
- **Tapping Hebrew/Greek in word-selection mode vs verse mode:**
  - Word-selection mode passes `initialWordText` (first word of selection) and `initialWordIndex` (`startId % 1000`) to `HebrewGreekScreen`.
  - Normal verse mode passes `null` so `HebrewGreekScreen` opens on the first word.
- **Swiping chapter page clears word-selection mode.**

---

## 6. Verification Checklist

Run from repository root after implementation:

```sh
cd flutter_app && flutter analyze && flutter test
```

Expected:
- 0 analyzer warnings/errors.
- All existing tests (including `text_menu_more_test.dart`, `search_page_test.dart`, `bible_search_service_test.dart`, `bible_search_localization_test.dart`, `hebrew_greek_test.dart`, `settings_page_test.dart`) pass.
- All new unit and widget tests pass.
