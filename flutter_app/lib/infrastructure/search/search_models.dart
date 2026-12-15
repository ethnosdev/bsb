import '../reference.dart';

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

  static final RegExp _possessiveEnding = RegExp(r"['’]\w$");

  /// Parses [query] for exact-mode search, or returns `null` if it contains no
  /// searchable word characters.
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
    clean = clean.replaceAll(RegExp(r'\s+'), ' ');
    if (clean.isEmpty || !RegExp(r'\w').hasMatch(clean)) return null;

    final words = clean.split(' ').where((w) => w.isNotEmpty).toList();
    final allowLastWordPrefix =
        words.length > 1 &&
        !hasTrailingWhitespace &&
        !hasClosingQuote &&
        RegExp(r'\w$').hasMatch(clean) &&
        !_possessiveEnding.hasMatch(words.last);

    return ParsedExactQuery(
      phrase: clean,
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
