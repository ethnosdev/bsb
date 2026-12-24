import 'package:database_builder/database_builder.dart';

import '../reference.dart';
import 'search_query_parser.dart';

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

enum SearchScope { all, ot, nt, book }

/// Parsed representation of an exact-mode search query.
///
/// Multi-word phrases without trailing whitespace, closing quotes, or trailing
/// punctuation match the last word as a prefix (except possessive `'s`/`’s`
/// endings). Single-word exact queries always match whole words only.
class ParsedExactQuery {
  const ParsedExactQuery({
    required this.phrase,
    required this.words,
    required this.allowLastWordPrefix,
  });

  final String phrase;
  final List<String> words;
  final bool allowLastWordPrefix;

  /// Parses [query] for exact-mode search, or returns `null` if it contains no
  /// searchable word characters.
  ///
  /// Strips FTS5 metacharacters (`*`, `:`, `^`, `(`, `)`) and non-word
  /// punctuation while preserving internal apostrophes (`'` / `’`) and hyphens
  /// (`-`). Disables last-word prefix matching if the input ended with
  /// whitespace, a closing quote, trailing punctuation/metacharacters (e.g.
  /// `god*`, `in the.`), or a possessive ending (`'s`/`’s`).
  static ParsedExactQuery? parse(String query) {
    final hasTrailingWhitespace =
        query.isNotEmpty && RegExp(r'\s$').hasMatch(query);
    final trimmed = query.trim();
    if (trimmed.isEmpty) return null;

    var hasClosingQuote = false;
    var clean = trimmed;
    if (clean.startsWith('"') && clean.endsWith('"') && clean.length >= 2) {
      hasClosingQuote = true;
      clean = clean.substring(1, clean.length - 1).trim();
    }
    clean = clean.replaceAll('"', '').trim();
    if (clean.isEmpty) return null;

    final endsOnWordChar = SearchQueryParser.endsWithWordChar(clean);
    final tokens = SearchQueryParser.extractTokens(clean);
    if (tokens.isEmpty) return null;

    final words = tokens.map((t) => t.raw).toList(growable: false);
    final phrase = words.join(' ');
    final allowLastWordPrefix =
        words.length > 1 &&
        !hasTrailingWhitespace &&
        !hasClosingQuote &&
        endsOnWordChar &&
        !tokens.last.isShortApostropheSuffix;

    return ParsedExactQuery(
      phrase: phrase,
      words: words,
      allowLastWordPrefix: allowLastWordPrefix,
    );
  }
}

class SearchResult {
  final Reference reference;
  final String text;
  final List<(int, int)> matchSpans;

  const SearchResult({
    required this.reference,
    required this.text,
    this.matchSpans = const [],
  });

  @override
  String toString() => '$reference: $text';
}

class BookMatch {
  final int bookId;
  final String bookName;
  final int count;

  const BookMatch({
    required this.bookId,
    required this.bookName,
    required this.count,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BookMatch &&
          runtimeType == other.runtimeType &&
          bookId == other.bookId &&
          count == other.count;

  @override
  int get hashCode => Object.hash(bookId, count);

  @override
  String toString() => '$bookName ($count)';
}
