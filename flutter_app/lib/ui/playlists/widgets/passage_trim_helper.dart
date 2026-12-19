import 'package:bsb/infrastructure/reference.dart';
import 'package:scripture/usfm_core.dart';

/// Information about a single biblical word in a passage, including its packed word ID.
class ScriptureWordInfo {
  final int wordId;
  final String word;
  final int bookId;
  final int chapter;
  final int verse;
  final int wordIndex;

  const ScriptureWordInfo({
    required this.wordId,
    required this.word,
    required this.bookId,
    required this.chapter,
    required this.verse,
    required this.wordIndex,
  });

  @override
  String toString() =>
      'Word($word, id: $wordId, $bookId $chapter:$verse#$wordIndex)';
}

final _footnoteStripRegex = RegExp(
  r'\\[fx]e?\s*[+-]?\s*.*?(?:\\[fx]e?\*|$)',
  dotAll: true,
);
final _wordStartAfterFootnoteRegex = RegExp(r'[a-zA-Z\\]');

/// Strips footnote markup and footnote lines (`ParagraphFormat.r`) from USFM
/// lines so footnote markers are omitted and punctuation adjacent to footnotes
/// attaches cleanly to the preceding word.
List<UsfmLine> stripFootnotesFromLines(List<UsfmLine> lines) {
  return lines
      .where((line) => line.format != ParagraphFormat.r)
      .map((line) {
        final strippedText = line.text.replaceAllMapped(_footnoteStripRegex, (
          match,
        ) {
          if (match.end < match.input.length &&
              _wordStartAfterFootnoteRegex.hasMatch(match.input[match.end])) {
            return ' ';
          }
          return '';
        });
        return UsfmLine(
          bookChapterVerse: line.bookChapterVerse,
          text: strippedText,
          format: line.format,
        );
      })
      .where(
        (line) =>
            line.format == ParagraphFormat.b || line.text.trim().isNotEmpty,
      )
      .toList();
}

/// Maps a [rawWordId] (BBCCCVVVWWW) produced from unstripped USFM [rawLines]
/// (such as `ChapterText` selection) to the canonical footnote-stripped word ID
/// used by [extractWordsFromLines] and [trimPassageLines].
int canonicalizeWordId(List<UsfmLine> rawLines, int rawWordId) {
  final targetBcv = rawWordId ~/ 1000;
  int rawOffset = 0;
  int strippedOffset = 0;
  bool foundVerse = false;

  for (final line in rawLines) {
    if (!line.format.isBiblicalText || line.verse <= 0) continue;
    if (line.bookChapterVerse != targetBcv) {
      if (foundVerse) break;
      continue;
    }
    foundVerse = true;
    final elements = UsfmParser.getWords(line, rawOffset);
    bool prevWasFootnote = false;
    for (final element in elements) {
      if (element is Footnote) {
        prevWasFootnote = true;
        continue;
      }
      if (element is UsfmWord) {
        final mergedIntoPrev =
            prevWasFootnote &&
            isPunctuation(element.text) &&
            strippedOffset > 0;
        prevWasFootnote = false;
        final mappedIndex = mergedIntoPrev
            ? strippedOffset - 1
            : strippedOffset;
        if (element.id == rawWordId) {
          return targetBcv * 1000 + mappedIndex;
        }
        rawOffset++;
        if (!mergedIntoPrev) {
          strippedOffset++;
        }
      } else {
        prevWasFootnote = false;
      }
    }
  }
  return rawWordId;
}

/// Extracts all biblical words from [lines] with their exact packed word IDs (BBCCCVVVWWW).
/// Operates on footnote-stripped lines so IDs match [UsfmWidget] and [trimPassageLines] 1:1.
List<ScriptureWordInfo> extractWordsFromLines(List<UsfmLine> lines) {
  final cleanLines = stripFootnotesFromLines(lines);
  final result = <ScriptureWordInfo>[];
  int currentVerseNum = -1;
  int currentWordOffset = 0;

  for (final line in cleanLines) {
    if (!line.format.isBiblicalText || line.verse <= 0) continue;

    if (line.verse != currentVerseNum) {
      currentVerseNum = line.verse;
      currentWordOffset = 0;
    }

    final elements = UsfmParser.getWords(line, currentWordOffset);
    final words = elements.whereType<Word>().toList();
    for (final word in words) {
      result.add(
        ScriptureWordInfo(
          wordId: word.id,
          word: word.text,
          bookId: line.bookId,
          chapter: line.chapter,
          verse: line.verse,
          wordIndex: word.id % 1000,
        ),
      );
    }
    currentWordOffset += words.length;
  }
  return result;
}

/// Computes the adjusted [Reference] given [startWordId] and [endWordId].
/// If entire verses at the beginning or end were trimmed away, the reference adjusts
/// to start or end at the first/last remaining verse. If words are trimmed within
/// the same verses, the reference display remains unchanged.
Reference computeAdjustedReference({
  required Reference originalReference,
  int? startWordId,
  int? endWordId,
  List<ScriptureWordInfo>? allWords,
}) {
  if (startWordId == null && endWordId == null) {
    return originalReference;
  }

  int newStartChapter;
  int newStartVerse;
  int newEndChapter;
  int newEndVerse;
  int bookId = originalReference.bookId;

  if (allWords != null && allWords.isNotEmpty) {
    final effectiveStart = startWordId ?? allWords.first.wordId;
    final effectiveEnd = endWordId ?? allWords.last.wordId;
    final selected = allWords
        .where((w) => w.wordId >= effectiveStart && w.wordId <= effectiveEnd)
        .toList();
    if (selected.isEmpty) return originalReference;
    final first = selected.first;
    final last = selected.last;
    bookId = first.bookId;
    newStartChapter = first.chapter;
    newStartVerse = first.verse;
    newEndChapter = last.chapter;
    newEndVerse = last.verse;
  } else {
    newStartChapter = startWordId != null
        ? (startWordId ~/ 1000000) % 1000
        : originalReference.chapter;
    newStartVerse = startWordId != null
        ? (startWordId ~/ 1000) % 1000
        : (originalReference.verse ?? 1);
    newEndChapter = endWordId != null
        ? (endWordId ~/ 1000000) % 1000
        : (originalReference.endChapter ?? originalReference.chapter);
    newEndVerse = endWordId != null
        ? (endWordId ~/ 1000) % 1000
        : (originalReference.endVerse ?? originalReference.verse ?? 1);
    if (startWordId != null) {
      bookId = startWordId ~/ 1000000000;
    }
  }

  if (newStartChapter == newEndChapter && newStartVerse == newEndVerse) {
    return Reference(
      bookId: bookId,
      chapter: newStartChapter,
      verse: newStartVerse,
    );
  } else if (newStartChapter == newEndChapter) {
    return Reference(
      bookId: bookId,
      chapter: newStartChapter,
      verse: newStartVerse,
      endVerse: newEndVerse,
    );
  } else {
    return Reference(
      bookId: bookId,
      chapter: newStartChapter,
      verse: newStartVerse,
      endChapter: newEndChapter,
      endVerse: newEndVerse,
    );
  }
}

/// Trims [lines] to only include words between [startWordId] and [endWordId] (inclusive).
///
/// Rules:
/// - Words before [startWordId] or after [endWordId] are omitted.
/// - If the first word of a verse was trimmed (e.g., [startWordId] is mid-verse), the
///   verse number for that starting verse is not rendered (its `verse` is set to 0).
/// - Subsequent verses retain their verse numbers.
/// - USFM formatting tags (such as `\wj` Words of Jesus) and paragraph formatting are preserved.
List<UsfmLine> trimPassageLines(
  List<UsfmLine> lines,
  int? startWordId,
  int? endWordId,
) {
  final cleanLines = stripFootnotesFromLines(lines);
  if (startWordId == null && endWordId == null) {
    final result = List<UsfmLine>.from(cleanLines);
    while (result.isNotEmpty && result.last.format == ParagraphFormat.b) {
      result.removeLast();
    }
    return result;
  }

  final effectiveStart = startWordId ?? 0;
  final effectiveEnd = endWordId ?? 99999999999;

  final trimmedLines = <UsfmLine>[];
  int currentVerseNum = -1;
  int currentWordOffset = 0;

  for (final line in cleanLines) {
    // Drop footnote lines
    if (line.format == ParagraphFormat.r) continue;

    // Handle non-biblical lines (e.g. paragraph spacing)
    if (!line.format.isBiblicalText || line.verse <= 0) {
      if (trimmedLines.isNotEmpty && line.format == ParagraphFormat.b) {
        trimmedLines.add(line);
      }
      continue;
    }

    if (line.verse != currentVerseNum) {
      currentVerseNum = line.verse;
      currentWordOffset = 0;
    }

    final elements = UsfmParser.getWords(line, currentWordOffset);
    int lineWordCount = 0;
    final keptWords = <(UsfmWord word, bool attachToPrevious)>[];
    bool prevWasFootnote = false;

    for (final element in elements) {
      if (element is Footnote) {
        prevWasFootnote = true;
        continue;
      }
      if (element is UsfmWord) {
        lineWordCount++;
        final attach = prevWasFootnote && isPunctuation(element.text);
        prevWasFootnote = false;
        if (element.id >= effectiveStart && element.id <= effectiveEnd) {
          keptWords.add((element, attach));
        }
      } else {
        prevWasFootnote = false;
      }
    }
    currentWordOffset += lineWordCount;

    if (keptWords.isEmpty) continue;

    final trimmedText = _serializeUsfmWords(keptWords);

    // Check if the first word of this verse was trimmed away
    final wasFirstWordOfVerseTrimmed =
        startWordId != null &&
        (startWordId % 1000 > 0) &&
        (startWordId ~/ 1000 == line.bookChapterVerse);

    final resolvedBookChapterVerse = wasFirstWordOfVerseTrimmed
        ? (line.bookChapterVerse ~/ 1000) * 1000 +
              0 // verse 0 suppresses verse number
        : line.bookChapterVerse;

    trimmedLines.add(
      UsfmLine(
        bookChapterVerse: resolvedBookChapterVerse,
        text: trimmedText,
        format: line.format,
      ),
    );
  }

  while (trimmedLines.isNotEmpty &&
      trimmedLines.last.format == ParagraphFormat.b) {
    trimmedLines.removeLast();
  }
  return trimmedLines;
}

/// Serializes kept [UsfmWord] tokens back into USFM text while preserving
/// strict `\wj` (outer) and `\add` (inner) tag nesting.
String _serializeUsfmWords(
  List<(UsfmWord word, bool attachToPrevious)> words,
) {
  final buffer = StringBuffer();
  bool wjOpen = false;
  bool addOpen = false;

  void closeTagsFor(bool wantWj, bool wantAdd) {
    if (addOpen && (!wantAdd || wantWj != wjOpen)) {
      buffer.write(r'\add*');
      addOpen = false;
    }
    if (wjOpen && !wantWj) {
      buffer.write(r'\wj*');
      wjOpen = false;
    }
  }

  void openTagsFor(bool wantWj, bool wantAdd) {
    if (wantWj && !wjOpen) {
      buffer.write(r'\wj ');
      wjOpen = true;
    }
    if (wantAdd && !addOpen) {
      buffer.write(r'\add ');
      addOpen = true;
    }
  }

  for (final (word, attachToPrevious) in words) {
    final segments =
        word.segments ??
        [
          UsfmWordSegment(
            text: word.text,
            isAdded: word.isAdded,
            isWordsOfJesus: word.isWordsOfJesus,
          ),
        ];

    if (buffer.isNotEmpty) {
      final first = segments.first;
      closeTagsFor(first.isWordsOfJesus, first.isAdded);
      if (!attachToPrevious) {
        buffer.write(' ');
      }
    }

    for (final seg in segments) {
      closeTagsFor(seg.isWordsOfJesus, seg.isAdded);
      openTagsFor(seg.isWordsOfJesus, seg.isAdded);
      buffer.write(seg.text);
    }
  }

  closeTagsFor(false, false);
  return buffer.toString();
}
