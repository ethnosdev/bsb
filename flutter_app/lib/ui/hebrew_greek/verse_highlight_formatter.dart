import 'package:bsb/core/font_family.dart';
import 'package:bsb/infrastructure/english_display_words.dart';
import 'package:bsb/infrastructure/verse_element.dart';
import 'package:flutter/painting.dart';

class VerseDisplayContent {
  final TextSpan english;
  final TextSpan original;

  const VerseDisplayContent({required this.english, required this.original});
}

/// Formats a verse's interlinear [data] into highlighted English-gloss and
/// original-language [TextSpan]s using [isMatch] to identify matched words.
///
/// English gloss clusters (`clusterWordIds`) are highlighted if any word in the
/// cluster satisfies [isMatch].
VerseDisplayContent formatHighlightedVerse({
  required List<VerseElement> data,
  required bool Function(OriginalWord word) isMatch,
  required Color highlightColor,
}) {
  return VerseDisplayContent(
    english: _formatEnglish(data, isMatch, highlightColor),
    original: _formatOriginal(data, isMatch, highlightColor),
  );
}

TextSpan _formatEnglish(
  List<VerseElement> data,
  bool Function(OriginalWord word) isMatch,
  Color highlightColor,
) {
  final spans = <TextSpan>[];
  final allOriginalWords = data.whereType<OriginalWord>().toList();
  final wordById = <int, OriginalWord>{
    for (final w in allOriginalWords) w.id: w,
  };
  final englishWords = buildEnglishDisplayWords(allOriginalWords);

  for (int i = 0; i < englishWords.length; i++) {
    final element = englishWords[i];
    final matched =
        isMatch(element) ||
        element.clusterWordIds.any((cid) {
          final clusterWord = wordById[cid];
          return clusterWord != null && isMatch(clusterWord);
        });

    final color = matched ? highlightColor : null;
    final bold = matched ? FontWeight.bold : null;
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
  bool Function(OriginalWord word) isMatch,
  Color highlightColor,
) {
  final spans = <TextSpan>[];

  for (int i = 0; i < data.length; i++) {
    final element = data[i];
    if (element is OriginalWord) {
      final fontFamily = fontFamilyForLanguage(element.language);
      final matched = isMatch(element);

      final color = matched ? highlightColor : null;
      final bold = matched ? FontWeight.bold : null;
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
