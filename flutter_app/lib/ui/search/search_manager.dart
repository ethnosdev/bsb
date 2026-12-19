import 'dart:async';

import 'package:bsb/infrastructure/search/bible_search_service.dart';
import 'package:bsb/infrastructure/search/search_models.dart';
import 'package:bsb/infrastructure/search/search_query_parser.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/ui/settings/user_settings.dart';
import 'package:database_builder/database_builder.dart';
import 'package:flutter/foundation.dart';

class SearchManager {
  SearchManager({BibleSearchService? searchService, UserSettings? userSettings})
    : _searchService = searchService ?? getIt<BibleSearchService>(),
      _userSettings = userSettings ?? getIt<UserSettings>();

  final BibleSearchService _searchService;
  final UserSettings _userSettings;

  final isLoadingNotifier = ValueNotifier<bool>(false);
  final resultsNotifier = ValueNotifier<List<SearchResult>>([]);
  final recentSearchesNotifier = ValueNotifier<List<String>>([]);
  final isExactNotifier = ValueNotifier<bool>(false);
  final matchingBooksNotifier = ValueNotifier<List<BookMatch>>([]);
  final selectedBookIdNotifier = ValueNotifier<int?>(null);
  final searchErrorNotifier = ValueNotifier<String?>(null);
  final compiledQueryNotifier = ValueNotifier<CompiledSearchQuery?>(null);

  List<SearchResult> _allResults = [];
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
  /// non-exact search (1 character with Exact OFF).
  bool get isQueryTooShort {
    if (isExactNotifier.value) return false;
    final trimmed = _currentQuery.trim();
    return trimmed.isNotEmpty && trimmed.length < 2;
  }

  static bool _meetsMinQueryLength(String query, {required bool isExact}) {
    if (isExact) {
      return ParsedExactQuery.parse(query) != null;
    }
    return query.trim().length >= 2;
  }

  void init() {
    recentSearchesNotifier.value = _userSettings.recentSearches;
    if (!isLoadingNotifier.value &&
        _lastSearchUseBritishSpelling != null &&
        _meetsMinQueryLength(_currentQuery, isExact: isExactNotifier.value) &&
        _lastSearchUseBritishSpelling != _searchService.useBritishSpelling) {
      _executeSearch(_currentQuery);
    }
  }

  void selectBook(int? bookId) {
    if (selectedBookIdNotifier.value == bookId) return;
    selectedBookIdNotifier.value = bookId;
    scrollOffset = 0.0;
    _updateFilteredResults();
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

  void setExactMatch(bool isExact) {
    if (isExactNotifier.value == isExact) return;
    isExactNotifier.value = isExact;
    scrollOffset = 0.0;
    if (_meetsMinQueryLength(_currentQuery, isExact: isExact)) {
      _executeSearch(_currentQuery);
    } else {
      _cancelPendingAndResetResults();
    }
  }

  /// Replaces the current search session with [query], resets the book filter
  /// and scroll offsets, sets exact-match mode, and executes immediately
  /// without debounce.
  Future<void> launchSearch(String query, {bool isExact = true}) async {
    final prevQuery = _currentQuery;
    final prevExact = isExactNotifier.value;
    final shouldRecordPrev =
        _meetsMinQueryLength(prevQuery, isExact: prevExact) &&
        _lastCompletedQuery == prevQuery &&
        _lastCompletedExact == prevExact &&
        _allResults.isNotEmpty;

    _cancelPendingAndResetResults();
    isExactNotifier.value = isExact;
    scrollOffset = 0.0;
    bookFilterScrollOffset = 0.0;
    _currentQuery = query;

    if (shouldRecordPrev) {
      unawaited(recordSearch(prevQuery, isExact: prevExact));
    }

    if (_meetsMinQueryLength(query, isExact: isExact)) {
      await _executeSearch(query);
    }
  }

  /// Executes a tapped recent search immediately without the 250ms debounce.
  /// Automatically enables Exact mode for 1-character recent queries (which can
  /// only be searched in Exact mode).
  Future<void> selectRecentSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;

    _cancelPendingAndResetResults();
    scrollOffset = 0.0;
    bookFilterScrollOffset = 0.0;
    _currentQuery = query;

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
    if (_meetsMinQueryLength(_currentQuery, isExact: isExactNotifier.value)) {
      await _executeSearch(_currentQuery);
    }
  }

  void onQueryChanged(String query) {
    if (_currentQuery == query) return;
    _currentQuery = query;
    _debounceTimer?.cancel();

    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      clearSearch();
      return;
    }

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
    _currentQuery = '';
    scrollOffset = 0.0;
    bookFilterScrollOffset = 0.0;
  }

  /// Submits [query], executing immediately if pending, and records it if it
  /// produces at least one matching verse.
  Future<void> submitSearch(String query) async {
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

  /// Records the active search when it has already produced at least one match.
  Future<void> recordCurrentSearchIfHasResults() async {
    final isExact = isExactNotifier.value;
    if (!_meetsMinQueryLength(_currentQuery, isExact: isExact)) {
      return;
    }
    if (_lastCompletedQuery == _currentQuery &&
        _lastCompletedExact == isExact &&
        _allResults.isNotEmpty) {
      await recordSearch(_currentQuery, isExact: isExact);
    }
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
    isLoadingNotifier.dispose();
    resultsNotifier.dispose();
    recentSearchesNotifier.dispose();
    isExactNotifier.dispose();
    matchingBooksNotifier.dispose();
    selectedBookIdNotifier.dispose();
    searchErrorNotifier.dispose();
    compiledQueryNotifier.dispose();
  }
}
