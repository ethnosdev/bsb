import 'dart:collection';

import 'package:bsb/core/font_family.dart';
import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/infrastructure/english_display_words.dart';
import 'package:bsb/infrastructure/reference.dart';
import 'package:bsb/infrastructure/search/search_models.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/infrastructure/verse_element.dart';
import 'package:database_builder/database_builder.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

enum WordSearchMode { exactForm, strongs }

class VerseDisplayContent {
  final TextSpan english;
  final TextSpan original;

  const VerseDisplayContent({required this.english, required this.original});
}

class SimilarVerseManager {
  SimilarVerseManager({DatabaseHelper? dbHelper})
    : _dbHelper = dbHelper ?? getIt<DatabaseHelper>();

  static const int maxCacheEntries = 200;
  static const int pageSize = 50;

  final DatabaseHelper _dbHelper;
  final similarVersesNotifier = ValueNotifier<List<Reference>>([]);
  final searchModeNotifier = ValueNotifier<WordSearchMode>(
    WordSearchMode.strongs,
  );
  final isLoadingNotifier = ValueNotifier<bool>(true);
  final countsNotifier = ValueNotifier<({int exact, int strongs})>((
    exact: 0,
    strongs: 0,
  ));
  final matchingBooksNotifier = ValueNotifier<List<BookMatch>>([]);
  final selectedBookIdNotifier = ValueNotifier<int?>(null);
  final filteredTotalCountNotifier = ValueNotifier<int>(0);
  final hasMoreNotifier = ValueNotifier<bool>(false);

  /// Bounded LRU cache of in-flight and completed [Future]s.
  /// Prevents duplicate concurrent SQLite JOINs during rebuilds and bounds RAM.
  final LinkedHashMap<
    (int, WordSearchMode, int, bool),
    Future<VerseDisplayContent>
  >
  _inFlightCache = LinkedHashMap();

  late OriginalWord word;
  int exactCount = 0;
  int strongsCount = 0;
  List<Reference> _allVerses = const [];
  List<Reference> _filteredVerses = const [];
  int _visibleCount = pageSize;
  bool _isDisposed = false;
  int _initRequestId = 0;
  int _modeRequestId = 0;

  bool get hasStrongs => word.strongsNumber > 0;
  int get totalFilteredCount => _filteredVerses.length;
  bool get hasMore => _visibleCount < _filteredVerses.length;

  @visibleForTesting
  int get cacheLength => _inFlightCache.length;

  Future<void> init(
    OriginalWord word, {
    WordSearchMode initialMode = WordSearchMode.strongs,
    int? initialExactCount,
    int? initialStrongsCount,
  }) async {
    final initId = ++_initRequestId;
    this.word = word;
    final effectiveMode = hasStrongs ? initialMode : WordSearchMode.exactForm;
    searchModeNotifier.value = effectiveMode;
    exactCount = initialExactCount ?? 0;
    strongsCount = hasStrongs ? (initialStrongsCount ?? 0) : 0;
    countsNotifier.value = (exact: exactCount, strongs: strongsCount);
    isLoadingNotifier.value = true;

    final exactFuture = _dbHelper.getExactWordCount(word.originalId);
    final strongsFuture = hasStrongs
        ? _dbHelper.getStrongNumberCount(word.language, word.strongsNumber)
        : Future<int>.value(0);

    final counts = await Future.wait([exactFuture, strongsFuture]);
    if (_isDisposed || initId != _initRequestId) return;

    exactCount = counts[0];
    strongsCount = counts[1];
    countsNotifier.value = (exact: exactCount, strongs: strongsCount);

    await _loadVersesForMode(effectiveMode);
  }

  void dispose() {
    _isDisposed = true;
    _inFlightCache.clear();
    similarVersesNotifier.dispose();
    searchModeNotifier.dispose();
    isLoadingNotifier.dispose();
    countsNotifier.dispose();
    matchingBooksNotifier.dispose();
    selectedBookIdNotifier.dispose();
    filteredTotalCountNotifier.dispose();
    hasMoreNotifier.dispose();
  }

  Future<void> switchMode(WordSearchMode mode) async {
    if (mode == WordSearchMode.strongs && !hasStrongs) return;
    if (searchModeNotifier.value == mode && !isLoadingNotifier.value) return;
    searchModeNotifier.value = mode;
    await _loadVersesForMode(mode);
  }

  Future<void> _loadVersesForMode(WordSearchMode mode) async {
    final modeId = ++_modeRequestId;
    isLoadingNotifier.value = true;

    final List<Reference> verses;
    if (mode == WordSearchMode.exactForm) {
      verses = await _dbHelper.getVersesWithExactWord(word.originalId);
    } else if (hasStrongs) {
      verses = await _dbHelper.getVersesWithStrongNumber(
        word.language,
        word.strongsNumber,
      );
    } else {
      verses = const [];
    }

    if (_isDisposed || modeId != _modeRequestId) return;

    _allVerses = verses;
    _rebuildBookMatches();
    if (selectedBookIdNotifier.value != null &&
        !matchingBooksNotifier.value.any(
          (b) => b.bookId == selectedBookIdNotifier.value,
        )) {
      selectedBookIdNotifier.value = null;
    }
    _applyFilterAndResetPagination();
    isLoadingNotifier.value = false;
  }

  void _rebuildBookMatches() {
    final counts = <int, int>{};
    for (final ref in _allVerses) {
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
  }

  void selectBook(int? bookId) {
    if (_isDisposed || selectedBookIdNotifier.value == bookId) return;
    selectedBookIdNotifier.value = bookId;
    _applyFilterAndResetPagination();
  }

  void _applyFilterAndResetPagination() {
    final bookId = selectedBookIdNotifier.value;
    _filteredVerses = bookId == null
        ? _allVerses
        : _allVerses.where((r) => r.bookId == bookId).toList();
    _visibleCount = pageSize;
    filteredTotalCountNotifier.value = _filteredVerses.length;
    _publishVisibleSlice();
  }

  void loadMore() {
    if (_isDisposed || !hasMore) return;
    _visibleCount += pageSize;
    _publishVisibleSlice();
  }

  void _publishVisibleSlice() {
    final end = _visibleCount < _filteredVerses.length
        ? _visibleCount
        : _filteredVerses.length;
    similarVersesNotifier.value = _filteredVerses.sublist(0, end);
    hasMoreNotifier.value = end < _filteredVerses.length;
  }

  String formatReference(Reference reference) {
    final book = bookIdToFullNameMap[reference.bookId]!;
    return '$book ${reference.chapter}:${reference.verse}';
  }

  /// Returns the verse text in English and original language with the matched
  /// words highlighted, coalescing concurrent in-flight requests in a bounded
  /// LRU cache.
  Future<VerseDisplayContent> getVerseContent(
    Reference reference,
    Color highlightColor, {
    bool forceRefresh = false,
  }) {
    final mode = searchModeNotifier.value;
    final key = (
      reference.packedVerse,
      mode,
      highlightColor.toARGB32(),
      _dbHelper.useBritishSpelling,
    );
    if (!forceRefresh) {
      final existing = _inFlightCache.remove(key);
      if (existing != null) {
        // LRU touch: move to most-recently-used tail.
        _inFlightCache[key] = existing;
        return existing;
      }
    } else {
      _inFlightCache.remove(key);
    }

    final future = _fetchVerseContent(reference, mode, highlightColor);
    _inFlightCache[key] = future;
    while (_inFlightCache.length > maxCacheEntries) {
      _inFlightCache.remove(_inFlightCache.keys.first);
    }

    // Evict failed futures so retries do not stick on a cached error.
    future.catchError((Object _) {
      if (identical(_inFlightCache[key], future)) {
        _inFlightCache.remove(key);
      }
      return const VerseDisplayContent(
        english: TextSpan(),
        original: TextSpan(),
      );
    });

    return future;
  }

  Future<VerseDisplayContent> _fetchVerseContent(
    Reference reference,
    WordSearchMode mode,
    Color highlightColor,
  ) async {
    final data = await _dbHelper.getOriginalLanguageData(reference);
    return VerseDisplayContent(
      english: _formatEnglish(data, mode, highlightColor),
      original: _formatOriginal(data, mode, highlightColor),
    );
  }

  TextSpan _formatEnglish(
    List<VerseElement> data,
    WordSearchMode mode,
    Color highlightColor,
  ) {
    final spans = <TextSpan>[];
    final isExact = mode == WordSearchMode.exactForm;
    final allOriginalWords = data.whereType<OriginalWord>().toList();
    final wordById = <int, OriginalWord>{
      for (final w in allOriginalWords) w.id: w,
    };
    final englishWords = buildEnglishDisplayWords(allOriginalWords);

    for (int i = 0; i < englishWords.length; i++) {
      final element = englishWords[i];
      final bool isMatch;
      if (isExact) {
        isMatch =
            element.originalId == word.originalId ||
            element.clusterWordIds.any(
              (cid) => wordById[cid]?.originalId == word.originalId,
            );
      } else {
        isMatch =
            hasStrongs &&
            (element.strongsNumber == word.strongsNumber ||
                element.clusterWordIds.any(
                  (cid) => wordById[cid]?.strongsNumber == word.strongsNumber,
                ));
      }

      final color = isMatch ? highlightColor : null;
      final bold = isMatch ? FontWeight.bold : null;
      final punct = element.punctuation ?? '';
      final hasTrailingSpace =
          punct.endsWith(' ') || (i == englishWords.length - 1);
      final trailingSpace = hasTrailingSpace ? '' : ' ';

      spans.add(
        TextSpan(
          text: '${element.englishGloss}$punct$trailingSpace',
          style: TextStyle(color: color, fontWeight: bold),
        ),
      );
    }
    return TextSpan(children: spans);
  }

  TextSpan _formatOriginal(
    List<VerseElement> data,
    WordSearchMode mode,
    Color highlightColor,
  ) {
    final spans = <TextSpan>[];
    final isExact = mode == WordSearchMode.exactForm;

    for (int i = 0; i < data.length; i++) {
      final element = data[i];
      if (element is OriginalWord) {
        final fontFamily = fontFamilyForLanguage(element.language);
        final bool isMatch = isExact
            ? (element.originalId == word.originalId)
            : (hasStrongs && element.strongsNumber == word.strongsNumber);

        final color = isMatch ? highlightColor : null;
        final bold = isMatch ? FontWeight.bold : null;
        final trailingSpace = (i < data.length - 1) ? ' ' : '';

        spans.add(
          TextSpan(
            text: '${element.word}$trailingSpace',
            style: TextStyle(
              fontFamily: fontFamily,
              color: color,
              fontWeight: bold,
            ),
          ),
        );
      } else if (element is Punctuation) {
        spans.add(TextSpan(text: element.punctuation));
      }
    }
    return TextSpan(children: spans);
  }
}
