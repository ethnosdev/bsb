import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/infrastructure/reference.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/infrastructure/verse_element.dart';
import 'package:database_builder/database_builder.dart';
import 'package:material_ui/material_ui.dart';

/// Manages the state of a single verse page: dual passage tokens,
/// selected word, lexicon entry, and occurrence counts.
class VersePageManager extends ChangeNotifier {
  final _dbHelper = getIt<DatabaseHelper>();
  final Language language;

  VersePageManager(this.language);

  List<OriginalWord> originalWords = [];
  List<OriginalWord> englishWords = [];
  OriginalWord? selectedWord;
  String? lexiconContent;
  int exactCount = 0;
  int strongsCount = 0;
  bool isLoading = true;
  bool isLoadingLexicon = false;

  TextDirection get originalTextDirection =>
      language.isLTR ? TextDirection.ltr : TextDirection.rtl;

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

  /// Finds the [OriginalWord] in [englishWords] matching [targetWord],
  /// disambiguating repeated words by closeness to [targetWordIndex].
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
        (a, b) => (a.$3 - targetWordIndex).abs().compareTo(
          (b.$3 - targetWordIndex).abs(),
        ),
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

  Future<void> requestVerseContent({
    required int bookId,
    required int chapter,
    required int verse,
    String? initialWordText,
    int? initialWordIndex,
  }) async {
    isLoading = true;
    notifyListeners();

    final reference = Reference(bookId: bookId, chapter: chapter, verse: verse);
    final data = await _dbHelper.getOriginalLanguageData(reference);

    originalWords = data.whereType<OriginalWord>().toList();
    englishWords = originalWords.where((w) => w.hasEnglishChip).toList()
      ..sort((a, b) => a.bsbSort.compareTo(b.bsbSort));

    isLoading = false;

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
      // Highlight the matched word (or first word) in English and its Hebrew/Greek word
      initialWord ??= englishWords.isNotEmpty
          ? englishWords.first
          : originalWords.first;
      await selectWord(initialWord);
    } else {
      notifyListeners();
    }
  }

  Future<void> selectWord(OriginalWord word) async {
    selectedWord = word;
    isLoadingLexicon = true;
    notifyListeners();

    final contentFuture = _dbHelper.getLexiconContent(
      language,
      word.strongsNumber,
    );
    final exactFuture = _dbHelper.getExactWordCount(word.originalId);
    final strongsFuture = _dbHelper.getStrongNumberCount(
      language,
      word.strongsNumber,
    );

    final results = await Future.wait([
      contentFuture,
      exactFuture,
      strongsFuture,
    ]);

    lexiconContent = results[0] as String?;
    exactCount = results[1] as int;
    strongsCount = results[2] as int;
    isLoadingLexicon = false;

    notifyListeners();
  }
}
