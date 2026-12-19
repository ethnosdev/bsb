import 'package:bsb/infrastructure/verse_element.dart';
import 'package:database_builder/database_builder.dart';

/// Matches trailing/closing punctuation (including quotes, parens, brackets,
/// and em-dashes) carried by skipped `!hasEnglishChip` interlinear tokens.
/// Verified against all 6,408 skipped tokens with punctuation in `database.db`.
final RegExp _carryOverPunctRegex = RegExp(
  r'^[\s.,;:?!\u201D\u2019\)\]\u2014-]+$',
);

/// Builds the ordered list of English display words from raw [words].
///
/// 1. Sorts deterministically by `(bsbSort, id)`.
/// 2. Keeps only words where [OriginalWord.hasEnglishChip] is true.
/// 3. Carries trailing punctuation from skipped `!hasEnglishChip` tokens
///    (such as `-`, `. . .`, `vvv` in Gen 1:7 and Gen 1:11) onto the
///    immediately preceding displayed English word without losing `id` or
///    `clusterWordIds`.
List<OriginalWord> buildEnglishDisplayWords(List<OriginalWord> words) {
  if (words.isEmpty) return const [];

  final sorted = List<OriginalWord>.of(words)
    ..sort((a, b) {
      final cmp = a.bsbSort.compareTo(b.bsbSort);
      return cmp != 0 ? cmp : a.id.compareTo(b.id);
    });

  final result = <OriginalWord>[];
  for (final word in sorted) {
    if (word.hasEnglishChip) {
      result.add(word);
      continue;
    }

    final rawPunct = word.punctuation;
    if (rawPunct == null || rawPunct.trim().isEmpty) continue;
    if (result.isEmpty) continue;
    if (!_carryOverPunctRegex.hasMatch(rawPunct)) continue;

    final prev = result.last;
    final prevPunct = prev.punctuation;
    if (prevPunct == null || prevPunct.trim().isEmpty) {
      result[result.length - 1] = prev.copyWith(punctuation: rawPunct);
    } else if (!prevPunct.endsWith(rawPunct)) {
      result[result.length - 1] = prev.copyWith(
        punctuation: '$prevPunct$rawPunct',
      );
    }
  }
  return result;
}

/// Derives the primary display [Language] and human-readable card label for a
/// verse from its [words], cleanly handling mixed Hebrew/Aramaic verses such as
/// Daniel 2:4 (4 Hebrew + 8 Aramaic tokens).
({Language language, String label}) deriveVerseDisplayLanguage(
  List<OriginalWord> words,
  Language fallback,
) {
  if (words.isEmpty) {
    return (language: fallback, label: fallback.displayName);
  }
  final langs = <Language>{for (final w in words) w.language};
  if (langs.length == 1) {
    final only = langs.first;
    return (language: only, label: only.displayName);
  }
  if (langs.contains(Language.hebrew) && langs.contains(Language.aramaic)) {
    // Both Hebrew and Aramaic are RTL and share the Ezra font family.
    return (language: words.first.language, label: 'Hebrew & Aramaic');
  }
  return (
    language: words.first.language,
    label: words.first.language.displayName,
  );
}
