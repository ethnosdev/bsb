import 'dart:async';
import 'dart:collection';

import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/infrastructure/reference.dart';
import 'package:bsb/infrastructure/search/bible_search_service.dart';
import 'package:bsb/infrastructure/search/hebrew_greek_normalizer.dart';
import 'package:bsb/infrastructure/search/search_models.dart';
import 'package:bsb/infrastructure/search/search_query_parser.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/ui/hebrew_greek/verse_highlight_formatter.dart';
import 'package:bsb/ui/settings/user_settings.dart';
import 'package:database_builder/database_builder.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';

class SearchManager {
  SearchManager({BibleSearchService? searchService, UserSettings? userSettings})
    : _searchService = searchService ?? getIt<BibleSearchService>(),
      _userSettings = userSettings ?? getIt<UserSettings>();

  static const int originalPageSize = 50;
  static const int maxOriginalCacheEntries = 200;

  final BibleSearchService _searchService;
  final UserSettings _userSettings;

  DatabaseHelper get _dbHelper => _searchService.dbHelper;

  final isLoadingNotifier = ValueNotifier<bool>(false);
  final resultsNotifier = ValueNotifier<List<SearchResult>>([]);
  final recentSearchesNotifier = ValueNotifier<List<String>>([]);
  final isExactNotifier = ValueNotifier<bool>(false);
  final matchingBooksNotifier = ValueNotifier<List<BookMatch>>([]);
  final selectedBookIdNotifier = ValueNotifier<int?>(null);
  final searchErrorNotifier = ValueNotifier<String?>(null);
  final compiledQueryNotifier = ValueNotifier<CompiledSearchQuery?>(null);

  // Original-language (Hebrew/Aramaic & Greek) search state
  final searchModeNotifier = ValueNotifier<SearchMode>(SearchMode.english);

  /// The active query/results mode. Matches [searchModeNotifier] for Hebrew and
  /// Greek input modes, and reflects `detectSearchMode(query)` when the user
  /// types/pastes Hebrew or Greek text while staying in English input mode.
  final activeResultsModeNotifier = ValueNotifier<SearchMode>(
    SearchMode.english,
  );
  final isBuildingOriginalIndexNotifier = ValueNotifier<bool>(false);
  final candidatesNotifier = ValueNotifier<List<String>>([]);
  final originalResultsNotifier = ValueNotifier<List<Reference>>([]);
  final originalFilteredTotalNotifier = ValueNotifier<int>(0);
  final originalHasMoreNotifier = ValueNotifier<bool>(false);
  final hasSubmittedOriginalSearchNotifier = ValueNotifier<bool>(false);

  List<SearchResult> _allResults = [];
  List<Reference> _allOriginalResults = [];
  List<Reference> _filteredOriginalResults = [];
  Set<String> _submittedOriginalWords = {};
  Set<String> get submittedOriginalWords => _submittedOriginalWords;
  bool _submittedOriginalExact = false;
  bool get submittedOriginalExact => _submittedOriginalExact;
  int _originalVisibleCount = originalPageSize;
  int _candidateRequestId = 0;
  String? _lastCompletedOriginalQuery;
  String? _lastCompletedOriginalTokensKey;
  SearchMode? _lastCompletedOriginalMode;
  bool? _lastCompletedOriginalExact;
  bool? _lastOriginalUseBritishSpelling;
  Future<void>? _originalIndexPrepFuture;

  final LinkedHashMap<
    (int, String, bool, int, bool),
    Future<VerseDisplayContent>
  >
  _originalVerseCache = LinkedHashMap();

  String _currentQuery = '';
  String get currentQuery => _currentQuery;
  String? _lastCompletedQuery;
  bool? _lastCompletedExact;
  bool? _lastSearchUseBritishSpelling;

  int _searchId = 0;
  Future<void>? _inFlightFuture;
  ({String query, bool isExact, bool useBritish})? _inFlightKey;

  double scrollOffset = 0.0;
  double bookFilterScrollOffset = 0.0;
  Timer? _debounceTimer;

  /// True when the user has typed a non-empty query that is too short for
  /// non-exact search (fewer than 2 characters/letters with Exact OFF).
  bool get isQueryTooShort {
    if (isExactNotifier.value) return false;
    final trimmed = _currentQuery.trim();
    if (trimmed.isEmpty) return false;
    if (activeResultsModeNotifier.value.isOriginal) {
      final tokens = normalizeHebrewGreekQuery(trimmed);
      return !_meetsOriginalMinLength(tokens, isExact: false);
    }
    return trimmed.length < 2;
  }

  static bool _meetsOriginalMinLength(
    List<String> tokens, {
    required bool isExact,
  }) {
    if (tokens.isEmpty) return false;
    if (isExact) return true;
    return tokens.any((t) => t.length >= 2);
  }

  static bool _meetsMinQueryLength(String query, {required bool isExact}) {
    if (isExact) {
      return ParsedExactQuery.parse(query) != null;
    }
    return query.trim().length >= 2;
  }

  void init() {
    recentSearchesNotifier.value = _userSettings.recentSearches;

    final currentBritish = _searchService.useBritishSpelling;
    if (_lastOriginalUseBritishSpelling != null &&
        _lastOriginalUseBritishSpelling != currentBritish) {
      _originalVerseCache.clear();
    }
    _lastOriginalUseBritishSpelling = currentBritish;

    if (!activeResultsModeNotifier.value.isOriginal &&
        !isLoadingNotifier.value &&
        _lastSearchUseBritishSpelling != null &&
        _meetsMinQueryLength(_currentQuery, isExact: isExactNotifier.value) &&
        _lastSearchUseBritishSpelling != currentBritish) {
      _executeSearch(_currentQuery);
    }
  }

  /// Lazily ensures the on-device `original_search` and `original_vocab` tables
  /// are built and populated. Coalesces concurrent calls.
  Future<void> prepareOriginalSearchIndex() async {
    final existing = _originalIndexPrepFuture;
    if (existing != null) return existing;

    isBuildingOriginalIndexNotifier.value = true;
    final future = _dbHelper.ensureOriginalSearchTablesExist();
    _originalIndexPrepFuture = future;
    try {
      await future;
    } catch (e, st) {
      debugPrint('Failed to prepare original search index: $e\n$st');
      rethrow;
    } finally {
      if (identical(_originalIndexPrepFuture, future)) {
        _originalIndexPrepFuture = null;
      }
      isBuildingOriginalIndexNotifier.value = false;
    }
  }

  /// Switches between English, Hebrew, and Greek search modes.
  ///
  /// Records the previous search if it had results, clears query/candidates/
  /// results, and starts building the original-language index immediately when
  /// entering Hebrew or Greek mode.
  void setSearchMode(SearchMode mode) {
    if (searchModeNotifier.value == mode) return;
    unawaited(recordCurrentSearchIfHasResults());

    _cancelPendingAndResetResults();
    _clearOriginalState();
    _currentQuery = '';
    scrollOffset = 0.0;
    bookFilterScrollOffset = 0.0;
    searchModeNotifier.value = mode;
    activeResultsModeNotifier.value = mode;

    if (mode.isOriginal) {
      unawaited(prepareOriginalSearchIndex().catchError((_) {}));
    }
  }

  /// Cycles the input mode: English → Hebrew → Greek → English.
  SearchMode nextSearchMode() => switch (searchModeNotifier.value) {
    SearchMode.english => SearchMode.hebrew,
    SearchMode.hebrew => SearchMode.greek,
    SearchMode.greek => SearchMode.english,
  };

  void selectBook(int? bookId) {
    if (selectedBookIdNotifier.value == bookId) return;
    selectedBookIdNotifier.value = bookId;
    scrollOffset = 0.0;
    if (activeResultsModeNotifier.value.isOriginal) {
      _applyOriginalFilterAndResetPagination();
    } else {
      _updateFilteredResults();
    }
  }

  void _updateFilteredResults() {
    final selectedId = selectedBookIdNotifier.value;
    if (selectedId == null) {
      resultsNotifier.value = _allResults;
    } else {
      resultsNotifier.value = _allResults
          .where((r) => r.reference.bookId == selectedId)
          .toList();
    }
  }

  void _applyOriginalFilterAndResetPagination() {
    final selectedId = selectedBookIdNotifier.value;
    _filteredOriginalResults = selectedId == null
        ? _allOriginalResults
        : _allOriginalResults.where((r) => r.bookId == selectedId).toList();
    _originalVisibleCount = originalPageSize;
    originalFilteredTotalNotifier.value = _filteredOriginalResults.length;
    _publishOriginalSlice();
  }

  void loadMoreOriginal() {
    if (_originalVisibleCount >= _filteredOriginalResults.length) return;
    _originalVisibleCount += originalPageSize;
    _publishOriginalSlice();
  }

  void _publishOriginalSlice() {
    final end = _originalVisibleCount < _filteredOriginalResults.length
        ? _originalVisibleCount
        : _filteredOriginalResults.length;
    originalResultsNotifier.value = _filteredOriginalResults.sublist(0, end);
    originalHasMoreNotifier.value = end < _filteredOriginalResults.length;
  }

  void _cancelPendingAndResetResults() {
    _debounceTimer?.cancel();
    _searchId++;
    _inFlightKey = null;
    _inFlightFuture = null;
    _allResults = [];
    _lastCompletedQuery = null;
    _lastCompletedExact = null;
    _lastSearchUseBritishSpelling = null;
    compiledQueryNotifier.value = null;
    searchErrorNotifier.value = null;
    resultsNotifier.value = [];
    matchingBooksNotifier.value = [];
    selectedBookIdNotifier.value = null;
    isLoadingNotifier.value = false;
  }

  void _clearOriginalState() {
    _candidateRequestId++;
    candidatesNotifier.value = [];
    _allOriginalResults = [];
    _filteredOriginalResults = [];
    _submittedOriginalWords = {};
    _submittedOriginalExact = false;
    _lastCompletedOriginalQuery = null;
    _lastCompletedOriginalTokensKey = null;
    _lastCompletedOriginalMode = null;
    _lastCompletedOriginalExact = null;
    _originalVisibleCount = originalPageSize;
    originalResultsNotifier.value = [];
    originalFilteredTotalNotifier.value = 0;
    originalHasMoreNotifier.value = false;
    hasSubmittedOriginalSearchNotifier.value = false;
  }

  void setExactMatch(bool isExact) {
    if (isExactNotifier.value == isExact) return;
    isExactNotifier.value = isExact;
    scrollOffset = 0.0;
    if (activeResultsModeNotifier.value.isOriginal) {
      final tokens = normalizeHebrewGreekQuery(_currentQuery);
      _debounceTimer?.cancel();
      if (_meetsOriginalMinLength(tokens, isExact: isExact)) {
        unawaited(
          _executeOriginalSearch(
            _currentQuery,
            tokens: tokens,
            mode: activeResultsModeNotifier.value,
            isExact: isExact,
          ),
        );
      } else {
        _searchId++;
        _clearOriginalState();
        matchingBooksNotifier.value = [];
        selectedBookIdNotifier.value = null;
        searchErrorNotifier.value = null;
        isLoadingNotifier.value = false;
      }
      return;
    }
    if (_meetsMinQueryLength(_currentQuery, isExact: isExact)) {
      _executeSearch(_currentQuery);
    } else {
      _cancelPendingAndResetResults();
    }
  }

  /// Replaces the current search session with [query], resets to English mode,
  /// resets the book filter and scroll offsets, sets exact-match mode, and
  /// executes immediately without debounce.
  Future<void> launchSearch(String query, {bool isExact = true}) async {
    final prevShouldRecord = _shouldRecordCurrentSearch();
    final prevQuery = _currentQuery;
    final prevExact = isExactNotifier.value;
    final prevIsOriginal = activeResultsModeNotifier.value.isOriginal;

    _cancelPendingAndResetResults();
    _clearOriginalState();
    searchModeNotifier.value = SearchMode.english;
    activeResultsModeNotifier.value = SearchMode.english;
    isExactNotifier.value = isExact;
    scrollOffset = 0.0;
    bookFilterScrollOffset = 0.0;
    _currentQuery = query;

    if (prevShouldRecord) {
      unawaited(
        prevIsOriginal
            ? _recordOriginalSearch(prevQuery)
            : recordSearch(prevQuery, isExact: prevExact),
      );
    }

    if (_meetsMinQueryLength(query, isExact: isExact)) {
      await _executeSearch(query);
    }
  }

  /// Executes a tapped recent search immediately, switching to Hebrew/Greek or
  /// English mode based on [detectSearchMode].
  Future<void> selectRecentSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;

    final detectedMode = detectSearchMode(trimmed);
    _cancelPendingAndResetResults();
    _clearOriginalState();
    scrollOffset = 0.0;
    bookFilterScrollOffset = 0.0;
    searchModeNotifier.value = detectedMode;
    activeResultsModeNotifier.value = detectedMode;
    _currentQuery = query;

    if (detectedMode.isOriginal) {
      final tokens = normalizeHebrewGreekQuery(query);
      if (tokens.isNotEmpty &&
          !isExactNotifier.value &&
          !_meetsOriginalMinLength(tokens, isExact: false)) {
        isExactNotifier.value = true;
      }
      await submitOriginalSearch(query);
      return;
    }

    if (trimmed.length < 2 &&
        !isExactNotifier.value &&
        ParsedExactQuery.parse(query) != null) {
      isExactNotifier.value = true;
    }

    if (_meetsMinQueryLength(query, isExact: isExactNotifier.value)) {
      await _executeSearch(query);
    }
  }

  /// Retries the current search after an error.
  Future<void> retrySearch() async {
    if (activeResultsModeNotifier.value.isOriginal) {
      await submitOriginalSearch(_currentQuery);
      return;
    }
    if (_meetsMinQueryLength(_currentQuery, isExact: isExactNotifier.value)) {
      await _executeSearch(_currentQuery);
    }
  }

  void onQueryChanged(String query) {
    if (_currentQuery == query) return;
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      clearSearch();
      return;
    }

    final detectedMode = detectSearchMode(query);
    if (detectedMode.isOriginal) {
      // Stay in English input mode (keep system keyboard open), but route the
      // query and results to Hebrew/Greek original-language search.
      if (!activeResultsModeNotifier.value.isOriginal) {
        _cancelPendingAndResetResults();
      }
      activeResultsModeNotifier.value = detectedMode;
      _currentQuery = query;
      _scheduleOriginalSearch(query, mode: detectedMode);
      return;
    }

    if (activeResultsModeNotifier.value.isOriginal) {
      _clearOriginalState();
      matchingBooksNotifier.value = [];
      selectedBookIdNotifier.value = null;
      activeResultsModeNotifier.value = SearchMode.english;
    }

    _currentQuery = query;
    _debounceTimer?.cancel();

    scrollOffset = 0.0;
    bookFilterScrollOffset = 0.0;

    if (isQueryTooShort) {
      _cancelPendingAndResetResults();
      return;
    }

    // Debounce text search by 250ms
    _debounceTimer = Timer(const Duration(milliseconds: 250), () {
      if (_meetsMinQueryLength(query, isExact: isExactNotifier.value)) {
        _executeSearch(query);
      } else {
        _cancelPendingAndResetResults();
      }
    });
  }

  /// Updates autocomplete candidates for the word at the cursor in Hebrew or
  /// Greek mode and automatically debounces verse search (250ms) when the text
  /// changes.
  Future<void> onOriginalTextValueChanged(TextEditingValue value) async {
    final text = value.text;
    final textChanged = _currentQuery != text;
    _currentQuery = text;
    final mode = searchModeNotifier.value;
    if (!mode.isOriginal) return;

    if (textChanged) {
      _scheduleOriginalSearch(text);
    }

    final prefix = _getWordAtCursor(value);
    if (prefix == null || prefix.isEmpty) {
      _candidateRequestId++;
      candidatesNotifier.value = [];
      return;
    }

    final requestId = ++_candidateRequestId;
    try {
      final results = await _dbHelper.getOriginalWordsStartingWith(
        prefix,
        isHebrew: mode == SearchMode.hebrew,
        limit: 3,
      );
      if (requestId != _candidateRequestId) return;
      candidatesNotifier.value = results;
    } catch (e, st) {
      debugPrint('Candidate lookup failed for "$prefix": $e\n$st');
      if (requestId == _candidateRequestId) {
        candidatesNotifier.value = [];
      }
    }
  }

  void _scheduleOriginalSearch(String query, {SearchMode? mode}) {
    final targetMode = mode ?? activeResultsModeNotifier.value;
    final isExact = isExactNotifier.value;
    _debounceTimer?.cancel();
    final tokens = normalizeHebrewGreekQuery(query);
    if (!_meetsOriginalMinLength(tokens, isExact: isExact)) {
      _searchId++;
      _clearOriginalState();
      matchingBooksNotifier.value = [];
      selectedBookIdNotifier.value = null;
      searchErrorNotifier.value = null;
      isLoadingNotifier.value = false;
      return;
    }

    scrollOffset = 0.0;
    bookFilterScrollOffset = 0.0;

    final tokensKey = tokens.join('\x00');
    if (tokensKey == _lastCompletedOriginalTokensKey &&
        targetMode == _lastCompletedOriginalMode &&
        isExact == _lastCompletedOriginalExact &&
        searchErrorNotifier.value == null) {
      _lastCompletedOriginalQuery = query;
      return;
    }

    _debounceTimer = Timer(const Duration(milliseconds: 250), () {
      if (activeResultsModeNotifier.value != targetMode ||
          _currentQuery != query ||
          isExactNotifier.value != isExact) {
        return;
      }
      unawaited(
        _executeOriginalSearch(
          query,
          tokens: tokens,
          mode: targetMode,
          isExact: isExact,
        ),
      );
    });
  }

  /// Replaces the word at the cursor with [candidate], corrects final forms,
  /// clears the candidate list, triggers an immediate verse search for the
  /// updated query, and returns the updated [TextEditingValue].
  TextEditingValue replaceWordAtCursor(
    TextEditingValue value,
    String candidate,
  ) {
    final (start, end) = _getWordRangeAtCursor(value);
    final safeStart = start.clamp(0, value.text.length);
    final safeEnd = end.clamp(safeStart, value.text.length);
    final newText = value.text.replaceRange(safeStart, safeEnd, candidate);
    final finalText = fixFinalForms(newText);
    final newCursorOffset = (safeStart + candidate.length).clamp(
      0,
      finalText.length,
    );
    _candidateRequestId++;
    candidatesNotifier.value = [];
    _currentQuery = finalText;
    _debounceTimer?.cancel();
    if (activeResultsModeNotifier.value.isOriginal) {
      final tokens = normalizeHebrewGreekQuery(finalText);
      final isExact = isExactNotifier.value;
      if (_meetsOriginalMinLength(tokens, isExact: isExact)) {
        unawaited(
          _executeOriginalSearch(
            finalText,
            tokens: tokens,
            mode: activeResultsModeNotifier.value,
            isExact: isExact,
          ),
        );
      }
    }
    return TextEditingValue(
      text: finalText,
      selection: TextSelection.collapsed(offset: newCursorOffset),
    );
  }

  String? _getWordAtCursor(TextEditingValue value) {
    final (wordStart, wordEnd) = _getWordRangeAtCursor(value);
    final text = value.text;
    if (wordStart >= 0 && wordEnd <= text.length && wordStart < wordEnd) {
      return text.substring(wordStart, wordEnd);
    }
    return null;
  }

  (int start, int end) _getWordRangeAtCursor(TextEditingValue value) {
    final text = value.text;
    final cursorPos = value.selection.baseOffset;

    if (!value.selection.isCollapsed) {
      return (cursorPos, cursorPos);
    }
    if (cursorPos < 0 || cursorPos > text.length || text.isEmpty) {
      return (cursorPos, cursorPos);
    }

    const space = ' ';
    var wordStart = cursorPos;
    var wordEnd = cursorPos;

    for (var i = wordEnd; i < text.length; i++) {
      if (text[i] == space) break;
      wordEnd = i + 1;
    }

    for (var i = wordStart - 1; i >= 0; i--) {
      if (text[i] == space) break;
      wordStart = i;
    }

    return (wordStart, wordEnd);
  }

  /// Submits a Hebrew/Aramaic or Greek verse search query immediately,
  /// skipping a redundant DB query if the current normalized tokens already
  /// completed without error, and recording to recent searches when results
  /// are non-empty.
  Future<void> submitOriginalSearch(String query) async {
    _debounceTimer?.cancel();
    _candidateRequestId++;
    candidatesNotifier.value = [];
    _currentQuery = query;

    final mode = searchModeNotifier.value.isOriginal
        ? searchModeNotifier.value
        : detectSearchMode(query);
    if (!mode.isOriginal) return;

    activeResultsModeNotifier.value = mode;

    final isExact = isExactNotifier.value;
    final tokens = normalizeHebrewGreekQuery(query);
    if (!_meetsOriginalMinLength(tokens, isExact: isExact)) {
      _searchId++;
      _clearOriginalState();
      matchingBooksNotifier.value = [];
      selectedBookIdNotifier.value = null;
      searchErrorNotifier.value = null;
      isLoadingNotifier.value = false;
      return;
    }

    final tokensKey = tokens.join('\x00');
    final alreadyCompleted =
        !isLoadingNotifier.value &&
        _lastCompletedOriginalMode == mode &&
        _lastCompletedOriginalTokensKey == tokensKey &&
        _lastCompletedOriginalExact == isExact &&
        searchErrorNotifier.value == null;

    if (!alreadyCompleted) {
      await _executeOriginalSearch(
        query,
        tokens: tokens,
        mode: mode,
        isExact: isExact,
      );
    } else {
      _lastCompletedOriginalQuery = query;
    }

    if (activeResultsModeNotifier.value == mode &&
        _currentQuery == query &&
        isExactNotifier.value == isExact &&
        _allOriginalResults.isNotEmpty) {
      await _recordOriginalSearch(query);
    }
  }

  Future<void> _executeOriginalSearch(
    String query, {
    required List<String> tokens,
    required SearchMode mode,
    required bool isExact,
  }) async {
    if (!mode.isOriginal || tokens.isEmpty) return;

    final tokensKey = tokens.join('\x00');
    final requestId = ++_searchId;
    searchErrorNotifier.value = null;
    isLoadingNotifier.value = true;
    scrollOffset = 0.0;
    bookFilterScrollOffset = 0.0;

    try {
      await prepareOriginalSearchIndex();
      if (_searchId != requestId) return;

      final results = await _dbHelper.searchVersesByOriginalWords(
        tokens,
        isExact: isExact,
      );
      if (_searchId != requestId) return;

      _submittedOriginalWords = tokens.toSet();
      _submittedOriginalExact = isExact;
      _lastCompletedOriginalQuery = query;
      _lastCompletedOriginalTokensKey = tokensKey;
      _lastCompletedOriginalMode = mode;
      _lastCompletedOriginalExact = isExact;
      _allOriginalResults = results;
      hasSubmittedOriginalSearchNotifier.value = true;

      final counts = <int, int>{};
      for (final ref in results) {
        counts[ref.bookId] = (counts[ref.bookId] ?? 0) + 1;
      }

      final books =
          counts.entries
              .map(
                (e) => BookMatch(
                  bookId: e.key,
                  bookName: bookIdToBookNameMap[e.key] ?? 'Book ${e.key}',
                  count: e.value,
                ),
              )
              .toList()
            ..sort((a, b) => a.bookId.compareTo(b.bookId));

      matchingBooksNotifier.value = books;
      if (selectedBookIdNotifier.value != null &&
          !counts.containsKey(selectedBookIdNotifier.value)) {
        selectedBookIdNotifier.value = null;
      }

      _applyOriginalFilterAndResetPagination();
    } catch (e, st) {
      debugPrint('Original search failed for "$query": $e\n$st');
      if (_searchId != requestId) return;
      _allOriginalResults = [];
      _filteredOriginalResults = [];
      _submittedOriginalWords = {};
      _submittedOriginalExact = false;
      _lastCompletedOriginalQuery = null;
      _lastCompletedOriginalTokensKey = null;
      _lastCompletedOriginalMode = null;
      _lastCompletedOriginalExact = null;
      originalResultsNotifier.value = [];
      originalFilteredTotalNotifier.value = 0;
      originalHasMoreNotifier.value = false;
      matchingBooksNotifier.value = [];
      selectedBookIdNotifier.value = null;
      hasSubmittedOriginalSearchNotifier.value = true;
      searchErrorNotifier.value = 'Unable to search verses right now.';
    } finally {
      if (_searchId == requestId) {
        isLoadingNotifier.value = false;
      }
    }
  }

  /// Returns formatted dual-language highlighted verse content for an
  /// original-language search result, cached in a bounded LRU map.
  Future<VerseDisplayContent> getOriginalVerseContent(
    Reference ref,
    Color highlightColor, {
    bool forceRefresh = false,
  }) {
    final useBritish = _searchService.useBritishSpelling;
    if (_lastOriginalUseBritishSpelling != null &&
        _lastOriginalUseBritishSpelling != useBritish) {
      _originalVerseCache.clear();
    }
    _lastOriginalUseBritishSpelling = useBritish;

    final sortedWords = _submittedOriginalWords.toList()..sort();
    final wordsKey = sortedWords.join('\x00');
    final isExact = _submittedOriginalExact;
    final key = (
      ref.packedVerse,
      wordsKey,
      isExact,
      highlightColor.toARGB32(),
      useBritish,
    );

    if (!forceRefresh) {
      final existing = _originalVerseCache.remove(key);
      if (existing != null) {
        _originalVerseCache[key] = existing;
        return existing;
      }
    } else {
      _originalVerseCache.remove(key);
    }

    final wordsSnapshot = Set<String>.from(_submittedOriginalWords);
    final future = _fetchOriginalVerseContent(
      ref,
      wordsSnapshot,
      highlightColor,
      isExact: isExact,
    );
    _originalVerseCache[key] = future;
    while (_originalVerseCache.length > maxOriginalCacheEntries) {
      _originalVerseCache.remove(_originalVerseCache.keys.first);
    }

    future.catchError((Object _) {
      if (identical(_originalVerseCache[key], future)) {
        _originalVerseCache.remove(key);
      }
      return const VerseDisplayContent(
        english: TextSpan(),
        original: TextSpan(),
      );
    });

    return future;
  }

  Future<VerseDisplayContent> _fetchOriginalVerseContent(
    Reference ref,
    Set<String> searchWords,
    Color highlightColor, {
    required bool isExact,
  }) async {
    final data = await _dbHelper.getOriginalLanguageData(ref);
    return formatHighlightedVerse(
      data: data,
      isMatch: (w) {
        final terms = extractOriginalIndexTerms(w.word);
        return isExact
            ? terms.any(searchWords.contains)
            : terms.any((term) => searchWords.any(term.startsWith));
      },
      highlightColor: highlightColor,
    );
  }

  Future<void> _executeSearch(String query) async {
    final isExact = isExactNotifier.value;
    final usedBritish = _searchService.useBritishSpelling;
    final key = (query: query, isExact: isExact, useBritish: usedBritish);

    if (_inFlightKey == key && _inFlightFuture != null) {
      return _inFlightFuture!;
    }

    final requestId = ++_searchId;
    searchErrorNotifier.value = null;
    isLoadingNotifier.value = true;

    final future = _runSearchRequest(
      requestId: requestId,
      query: query,
      isExact: isExact,
      usedBritish: usedBritish,
    );
    _inFlightKey = key;
    _inFlightFuture = future;
    try {
      await future;
    } finally {
      if (_searchId == requestId) {
        _inFlightKey = null;
        _inFlightFuture = null;
      }
    }
  }

  Future<void> _runSearchRequest({
    required int requestId,
    required String query,
    required bool isExact,
    required bool usedBritish,
  }) async {
    try {
      final compiled = CompiledSearchQuery.compile(query, isExact: isExact);
      final results = await _searchService.searchVerses(
        query: query,
        isExact: isExact,
        compiledQuery: compiled,
      );

      if (_searchId != requestId) return;

      _lastCompletedQuery = query;
      _lastCompletedExact = isExact;
      _lastSearchUseBritishSpelling = usedBritish;
      _allResults = results;
      compiledQueryNotifier.value = compiled;

      final counts = <int, int>{};
      for (final res in results) {
        counts[res.reference.bookId] = (counts[res.reference.bookId] ?? 0) + 1;
      }

      final books =
          counts.entries
              .map(
                (e) => BookMatch(
                  bookId: e.key,
                  bookName: bookIdToBookNameMap[e.key] ?? 'Book ${e.key}',
                  count: e.value,
                ),
              )
              .toList()
            ..sort((a, b) => a.bookId.compareTo(b.bookId));

      matchingBooksNotifier.value = books;

      if (selectedBookIdNotifier.value != null &&
          !counts.containsKey(selectedBookIdNotifier.value)) {
        selectedBookIdNotifier.value = null;
      }

      _updateFilteredResults();
    } catch (e, st) {
      debugPrint('Search failed for "$query": $e\n$st');
      if (_searchId != requestId) return;
      _lastCompletedQuery = null;
      _lastCompletedExact = null;
      _allResults = [];
      compiledQueryNotifier.value = null;
      resultsNotifier.value = [];
      matchingBooksNotifier.value = [];
      selectedBookIdNotifier.value = null;
      searchErrorNotifier.value = 'Unable to search verses right now.';
    } finally {
      if (_searchId == requestId) {
        isLoadingNotifier.value = false;
      }
    }
  }

  void clearSearch() {
    _cancelPendingAndResetResults();
    _clearOriginalState();
    activeResultsModeNotifier.value = searchModeNotifier.value;
    _currentQuery = '';
    scrollOffset = 0.0;
    bookFilterScrollOffset = 0.0;
  }

  /// Submits [query], executing immediately if pending, and records it if it
  /// produces at least one matching verse.
  Future<void> submitSearch(String query) async {
    if (searchModeNotifier.value.isOriginal ||
        detectSearchMode(query).isOriginal) {
      await submitOriginalSearch(query);
      return;
    }

    final isExact = isExactNotifier.value;
    if (!_meetsMinQueryLength(query, isExact: isExact)) return;

    final usedBritish = _searchService.useBritishSpelling;
    final alreadyCompleted =
        !(_debounceTimer?.isActive ?? false) &&
        _inFlightFuture == null &&
        _lastCompletedQuery == query &&
        _lastCompletedExact == isExact &&
        _lastSearchUseBritishSpelling == usedBritish &&
        searchErrorNotifier.value == null;

    if (!alreadyCompleted) {
      _debounceTimer?.cancel();
      await _executeSearch(query);
    }

    if (_currentQuery == query &&
        isExactNotifier.value == isExact &&
        _allResults.isNotEmpty) {
      await recordSearch(query, isExact: isExact);
    }
  }

  bool _shouldRecordCurrentSearch() {
    if (activeResultsModeNotifier.value.isOriginal) {
      final isExact = isExactNotifier.value;
      return hasSubmittedOriginalSearchNotifier.value &&
          _lastCompletedOriginalQuery == _currentQuery &&
          _lastCompletedOriginalMode == activeResultsModeNotifier.value &&
          _lastCompletedOriginalExact == isExact &&
          _allOriginalResults.isNotEmpty &&
          _meetsOriginalMinLength(
            normalizeHebrewGreekQuery(_currentQuery),
            isExact: isExact,
          );
    }
    final isExact = isExactNotifier.value;
    return _meetsMinQueryLength(_currentQuery, isExact: isExact) &&
        _lastCompletedQuery == _currentQuery &&
        _lastCompletedExact == isExact &&
        _allResults.isNotEmpty;
  }

  /// Records the active search when it has already produced at least one match.
  Future<void> recordCurrentSearchIfHasResults() async {
    if (!_shouldRecordCurrentSearch()) return;
    if (activeResultsModeNotifier.value.isOriginal) {
      await _recordOriginalSearch(_currentQuery);
    } else {
      await recordSearch(_currentQuery, isExact: isExactNotifier.value);
    }
  }

  Future<void> _recordOriginalSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty || normalizeHebrewGreekQuery(trimmed).isEmpty) return;
    final existing = _userSettings.recentSearches;
    if (existing.isNotEmpty && existing.first == trimmed) {
      recentSearchesNotifier.value = existing;
      return;
    }
    await _userSettings.addRecentSearch(trimmed);
    recentSearchesNotifier.value = _userSettings.recentSearches;
  }

  Future<void> recordSearch(String query, {bool? isExact}) async {
    final trimmed = query.trim();
    if (!_meetsMinQueryLength(
      query,
      isExact: isExact ?? isExactNotifier.value,
    )) {
      return;
    }
    final existing = _userSettings.recentSearches;
    if (existing.isNotEmpty && existing.first == trimmed) {
      recentSearchesNotifier.value = existing;
      return;
    }
    await _userSettings.addRecentSearch(trimmed);
    recentSearchesNotifier.value = _userSettings.recentSearches;
  }

  Future<void> removeRecentSearch(String query) async {
    recentSearchesNotifier.value = recentSearchesNotifier.value
        .where((q) => q != query)
        .toList();
    await _userSettings.removeRecentSearch(query);
  }

  Future<void> clearRecentSearches() async {
    recentSearchesNotifier.value = [];
    await _userSettings.clearRecentSearches();
  }

  void dispose() {
    _debounceTimer?.cancel();
    _originalVerseCache.clear();
    isLoadingNotifier.dispose();
    resultsNotifier.dispose();
    recentSearchesNotifier.dispose();
    isExactNotifier.dispose();
    matchingBooksNotifier.dispose();
    selectedBookIdNotifier.dispose();
    searchErrorNotifier.dispose();
    compiledQueryNotifier.dispose();
    searchModeNotifier.dispose();
    activeResultsModeNotifier.dispose();
    isBuildingOriginalIndexNotifier.dispose();
    candidatesNotifier.dispose();
    originalResultsNotifier.dispose();
    originalFilteredTotalNotifier.dispose();
    originalHasMoreNotifier.dispose();
    hasSubmittedOriginalSearchNotifier.dispose();
  }
}
