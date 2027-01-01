import 'package:scripture/usfm_core.dart';

/// Prepares [lines] for rendering with `UsfmWidget(showHeadings: false)`.
///
/// Drops cross-reference (`r`) and heading (`s1`, `s2`, `ms`, `ms1`, `ms2`,
/// `mr`, `qa`, `sp`) lines while inserting a `ParagraphFormat.b` break where a
/// hidden heading separated two biblical text blocks. Leading, trailing, and
/// consecutive `b` breaks are collapsed.
List<UsfmLine> normalizeLinesWithoutHeadings(List<UsfmLine> lines) {
  final result = <UsfmLine>[];
  for (final line in lines) {
    if (line.format == ParagraphFormat.r) {
      continue;
    }
    if (!line.format.isBiblicalText) {
      if (result.isNotEmpty && result.last.format != ParagraphFormat.b) {
        result.add(
          UsfmLine(
            bookChapterVerse: line.bookChapterVerse,
            text: '',
            format: ParagraphFormat.b,
          ),
        );
      }
      continue;
    }
    if (line.format == ParagraphFormat.b) {
      if (result.isEmpty || result.last.format == ParagraphFormat.b) {
        continue;
      }
    }
    result.add(line);
  }
  while (result.isNotEmpty && result.last.format == ParagraphFormat.b) {
    result.removeLast();
  }
  return result;
}
