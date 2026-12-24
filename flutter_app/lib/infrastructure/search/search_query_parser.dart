import 'package:bsb/infrastructure/bsb_text_localizer.dart';
import 'package:bsb/infrastructure/search/search_models.dart';

/// A single surface word token preserving internal apostrophes and hyphens
/// (e.g., `God's`, `self-control`, `Ben-oni`, `don’t`, `neighbour's`, `near`).
class SearchWordToken {
  const SearchWordToken({
    required this.raw,
    required this.segments,
    required this.separators,
  }) : assert(segments.length == separators.length + 1);

  /// Surface text of the token (e.g. `"God's"`, `"self-control"`, `"favour"`).
  final String raw;

  /// Unicode alphanumeric segments matching SQLite FTS5 `unicode61` boundaries
  /// (e.g. `['God', 's']`, `['self', 'control']`, `['favour']`).
  final List<String> segments;

  /// Internal separators between consecutive [segments] (`"'"`, `"’"`, or `"-"`).
  final List<String> separators;

  bool get isCompound => segments.length > 1;

  /// True for possessives/contractions ending in apostrophe + 1 letter
  /// (`'s`, `’s`, `'t`, `’t`, `'d`, `’d`, `'m`, `’m`), which must NOT receive a
  /// trailing FTS5 `*` wildcard (preventing `"god s*"` from matching
  /// `"God said"`).
  bool get isShortApostropheSuffix {
    if (separators.isEmpty) return false;
    final lastSep = separators.last;
    return (lastSep == "'" || lastSep == '’') && segments.last.length == 1;
  }

  /// Builds a case-insensitive regex source fragment for this token where
  /// straight `'` and curly `’` are equivalent (`['’]`) and hyphens match
  /// ASCII/Unicode hyphens (`[-‐‑]`).
  String toRegexPattern() {
    final buffer = StringBuffer();
    for (int i = 0; i < segments.length; i++) {
      buffer.write(RegExp.escape(segments[i]));
      if (i < separators.length) {
        final sep = separators[i];
        if (sep == "'" || sep == '’') {
          buffer.write(r"['’]");
        } else {
          buffer.write(r'[-‐‑]');
        }
      }
    }
    return buffer.toString();
  }
}

/// A parsed phrase (exact-mode query or `"quoted phrase"` inside non-exact mode).
class ParsedPhrase {
  const ParsedPhrase({
    required this.tokens,
    required this.allowLastWordPrefix,
  });

  final List<SearchWordToken> tokens;
  final bool allowLastWordPrefix;

  bool get isEmpty => tokens.isEmpty;
  bool get hasCompoundToken => tokens.any((t) => t.isCompound);
}

/// Unified parsed representation of any search query (exact or non-exact).
class ParsedSearchQuery {
  const ParsedSearchQuery({
    required this.phrases,
    required this.unquotedTokens,
  });

  final List<ParsedPhrase> phrases;
  final List<SearchWordToken> unquotedTokens;

  bool get isEmpty => phrases.isEmpty && unquotedTokens.isEmpty;

  bool get hasPunctuatedToken =>
      phrases.any((p) => p.hasCompoundToken) ||
      unquotedTokens.any((t) => t.isCompound);
}

/// Pre-compiled search query matcher and lazy highlight-span calculator.
///
/// Built ONCE per search and reused across all candidate verses (matching)
/// and visible `SearchPage` tiles (lazy span highlighting).
class CompiledSearchQuery {
  CompiledSearchQuery._({
    required this.rawQuery,
    required this.isExact,
    required this.parsed,
    required this.matchPatterns,
  });

  final String rawQuery;
  final bool isExact;
  final ParsedSearchQuery parsed;
  final List<RegExp> matchPatterns;

  bool get isEmpty => matchPatterns.isEmpty;
  bool get hasPunctuatedToken => parsed.hasPunctuatedToken;

  /// Compiles [query] once into reusable case-insensitive Unicode [RegExp]s.
  factory CompiledSearchQuery.compile(String query, {bool isExact = false}) {
    final parsed = SearchQueryParser.parse(query, isExact: isExact);
    if (parsed.isEmpty) {
      return CompiledSearchQuery._(
        rawQuery: query,
        isExact: isExact,
        parsed: parsed,
        matchPatterns: const [],
      );
    }

    final patterns = <RegExp>[];
    for (final phrase in parsed.phrases) {
      final regex = _compilePhraseRegex(phrase);
      if (regex != null) {
        patterns.add(regex);
      }
    }
    for (final token in parsed.unquotedTokens) {
      patterns.add(_compileTokenRegex(token));
    }

    return CompiledSearchQuery._(
      rawQuery: query,
      isExact: isExact,
      parsed: parsed,
      matchPatterns: List.unmodifiable(patterns),
    );
  }

  static RegExp? _compilePhraseRegex(ParsedPhrase phrase) {
    if (phrase.tokens.isEmpty) return null;
    final body = phrase.tokens
        .map((t) => t.toRegexPattern())
        .join(r'[^\p{L}\p{N}]+');
    final suffix =
        (phrase.allowLastWordPrefix &&
            !phrase.tokens.last.isShortApostropheSuffix)
        ? ''
        : r'\b';
    return RegExp(
      r'\b' + body + suffix,
      caseSensitive: false,
      unicode: true,
    );
  }

  static RegExp _compileTokenRegex(SearchWordToken token) {
    final suffix = token.isShortApostropheSuffix ? r'\b' : '';
    return RegExp(
      r'\b' + token.toRegexPattern() + suffix,
      caseSensitive: false,
      unicode: true,
    );
  }

  /// Returns `true` if [text] satisfies every phrase and unquoted token pattern.
  bool matches(String text) {
    if (text.isEmpty || matchPatterns.isEmpty) return false;
    for (final pattern in matchPatterns) {
      if (!pattern.hasMatch(text)) return false;
    }
    return true;
  }

  /// Computes sorted, merged `(start, end)` highlight spans on [text] with
  /// zero `RegExp` recompilation.
  List<(int, int)> computeSpans(String text) {
    if (text.isEmpty || matchPatterns.isEmpty) return const [];

    if (matchPatterns.length == 1) {
      final matches = matchPatterns.first.allMatches(text);
      if (matches.isEmpty) return const [];
      return matches.map((m) => (m.start, m.end)).toList();
    }

    final allMatches = <(int, int)>[];
    for (final pattern in matchPatterns) {
      for (final m in pattern.allMatches(text)) {
        allMatches.add((m.start, m.end));
      }
    }
    if (allMatches.isEmpty) return const [];

    allMatches.sort((a, b) => a.$1.compareTo(b.$1));
    final merged = <(int, int)>[];
    var current = allMatches.first;
    for (int i = 1; i < allMatches.length; i++) {
      final next = allMatches[i];
      if (next.$1 <= current.$2) {
        final maxEnd = next.$2 > current.$2 ? next.$2 : current.$2;
        current = (current.$1, maxEnd);
      } else {
        merged.add(current);
        current = next;
      }
    }
    merged.add(current);
    return merged;
  }
}

/// Shared query parser and parenthesis-free SQLite FTS5 clause builder.
class SearchQueryParser {
  SearchQueryParser._();

  /// Matches searchable surface word tokens preserving internal apostrophes
  /// (`'` / `’`) and hyphens (`-`), while splitting on whitespace, commas,
  /// colons, `*`, `^`, em-dashes, quotes, and all other punctuation.
  static final RegExp surfaceTokenRegex = RegExp(
    r"[\p{L}\p{N}]+(?:['’-][\p{L}\p{N}]+)*",
    unicode: true,
  );

  static final RegExp _segmentSplitRegex = RegExp(r"(['’-])");
  static final RegExp _quotedOrChunkRegex = RegExp(r'"([^"]*)"|(\S+)');
  static final RegExp _trailingWordCharRegex = RegExp(
    r'[\p{L}\p{N}]$',
    unicode: true,
  );

  /// Extracts all [SearchWordToken]s from [input].
  static List<SearchWordToken> extractTokens(String input) {
    final tokens = <SearchWordToken>[];
    for (final match in surfaceTokenRegex.allMatches(input)) {
      final raw = match.group(0)!;
      final segments = <String>[];
      final separators = <String>[];
      var lastEnd = 0;
      for (final sepMatch in _segmentSplitRegex.allMatches(raw)) {
        segments.add(raw.substring(lastEnd, sepMatch.start));
        separators.add(sepMatch.group(1)!);
        lastEnd = sepMatch.end;
      }
      segments.add(raw.substring(lastEnd));
      tokens.add(
        SearchWordToken(
          raw: raw,
          segments: List.unmodifiable(segments),
          separators: List.unmodifiable(separators),
        ),
      );
    }
    return tokens;
  }

  /// Parses [query] into structured phrases and unquoted tokens.
  static ParsedSearchQuery parse(String query, {bool isExact = false}) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return const ParsedSearchQuery(phrases: [], unquotedTokens: []);
    }

    if (isExact) {
      final parsedExact = ParsedExactQuery.parse(query);
      if (parsedExact == null) {
        return const ParsedSearchQuery(phrases: [], unquotedTokens: []);
      }
      final tokens = extractTokens(parsedExact.phrase);
      if (tokens.isEmpty) {
        return const ParsedSearchQuery(phrases: [], unquotedTokens: []);
      }
      return ParsedSearchQuery(
        phrases: [
          ParsedPhrase(
            tokens: tokens,
            allowLastWordPrefix: parsedExact.allowLastWordPrefix,
          ),
        ],
        unquotedTokens: const [],
      );
    }

    final phrases = <ParsedPhrase>[];
    final unquotedTokens = <SearchWordToken>[];

    for (final match in _quotedOrChunkRegex.allMatches(trimmed)) {
      final quoted = match.group(1);
      final unquoted = match.group(2);
      if (quoted != null) {
        final tokens = extractTokens(quoted);
        if (tokens.isNotEmpty) {
          phrases.add(
            ParsedPhrase(tokens: tokens, allowLastWordPrefix: false),
          );
        }
      } else if (unquoted != null) {
        // Handles unbalanced quotes (e.g. `"in`, `god"`), colons (`foo:bar`),
        // FTS metacharacters (`god*`), hyphens (`self-control`), and
        // apostrophes (`God's`, `don't`) uniformly.
        unquotedTokens.addAll(extractTokens(unquoted));
      }
    }

    return ParsedSearchQuery(
      phrases: phrases,
      unquotedTokens: unquotedTokens,
    );
  }

  /// Builds parenthesis-free SQLite FTS5 `MATCH` candidate clauses for [query].
  ///
  /// All emitted terms are lowercase (or double-quoted phrases), so English
  /// words `and`, `or`, `not`, and `near` are never misinterpreted as
  /// uppercase FTS5 boolean/proximity operators.
  static List<String> buildFtsCandidateClauses(
    String query, {
    bool isExact = false,
    bool useBritishSpelling = false,
  }) {
    final parsed = parse(query, isExact: isExact);
    if (parsed.isEmpty) return const [];

    final clauses = <String>[];
    for (final phrase in parsed.phrases) {
      clauses.addAll(
        _buildPhraseFtsClauses(
          phrase,
          useBritishSpelling: useBritishSpelling,
        ),
      );
    }
    for (final token in parsed.unquotedTokens) {
      clauses.addAll(
        _buildTokenFtsClauses(
          token,
          allowPrefix: true,
          useBritishSpelling: useBritishSpelling,
        ),
      );
    }
    return clauses;
  }

  static List<String> _buildPhraseFtsClauses(
    ParsedPhrase phrase, {
    required bool useBritishSpelling,
  }) {
    if (phrase.tokens.isEmpty) return const [];

    final effectiveLastPrefix =
        phrase.allowLastWordPrefix &&
        !phrase.tokens.last.isShortApostropheSuffix;

    // Check if British localization expands any segment in this phrase.
    bool didAnyExpand = false;
    if (useBritishSpelling) {
      for (int tIdx = 0; tIdx < phrase.tokens.length; tIdx++) {
        final token = phrase.tokens[tIdx];
        final isLastToken = tIdx == phrase.tokens.length - 1;
        for (int sIdx = 0; sIdx < token.segments.length; sIdx++) {
          final isLastSeg = sIdx == token.segments.length - 1;
          final isPrefixSeg = isLastToken && isLastSeg && effectiveLastPrefix;
          final seg = token.segments[sIdx].toLowerCase();
          final expanded = BsbTextLocalizer.expandFtsToken(
            seg,
            isPrefix: isPrefixSeg,
          );
          if (expanded.length != 1 || expanded.first != seg) {
            didAnyExpand = true;
            break;
          }
        }
        if (didAnyExpand) break;
      }
    }

    // Fast path: no UK spelling expansion -> emit a single exact/prefix FTS5 phrase.
    if (!didAnyExpand) {
      final allSegments = <String>[
        for (final t in phrase.tokens)
          for (final s in t.segments) s.toLowerCase(),
      ];
      final joined = allSegments.join(' ');
      return [effectiveLastPrefix ? '"$joined"*' : '"$joined"'];
    }

    // British-expanded path: emit one parenthesis-free clause per token.
    final clauses = <String>[];
    for (int tIdx = 0; tIdx < phrase.tokens.length; tIdx++) {
      final token = phrase.tokens[tIdx];
      final isLastToken = tIdx == phrase.tokens.length - 1;
      clauses.addAll(
        _buildTokenFtsClauses(
          token,
          allowPrefix: isLastToken && effectiveLastPrefix,
          useBritishSpelling: true,
        ),
      );
    }
    return clauses;
  }

  static List<String> _buildTokenFtsClauses(
    SearchWordToken token, {
    required bool allowPrefix,
    required bool useBritishSpelling,
  }) {
    final effectivePrefix = allowPrefix && !token.isShortApostropheSuffix;

    // Single-segment word (e.g., `near`, `not`, `love`, `favour`, `burnt`).
    if (!token.isCompound) {
      final word = token.segments.first.toLowerCase();
      if (!useBritishSpelling) {
        return [effectivePrefix ? '$word*' : word];
      }
      final terms = BsbTextLocalizer.expandFtsToken(
        word,
        isPrefix: effectivePrefix,
      );
      if (terms.isEmpty) return const [];
      return [
        effectivePrefix
            ? terms.map((t) => '$t*').join(' OR ')
            : terms.join(' OR '),
      ];
    }

    // Compound token (`self-control`, `Ben-oni`, `twenty-two`, `don't`,
    // `God's`, `neighbour's`).
    final lowerSegments = token.segments.map((s) => s.toLowerCase()).toList();
    if (!useBritishSpelling) {
      final joined = lowerSegments.join(' ');
      return [effectivePrefix ? '"$joined"*' : '"$joined"'];
    }

    // Expand each segment under British localization.
    final expandedPerSegment = <List<String>>[];
    int totalCombinations = 1;
    for (int i = 0; i < lowerSegments.length; i++) {
      final isLastSeg = i == lowerSegments.length - 1;
      final segPrefix = isLastSeg && effectivePrefix;
      final expanded = BsbTextLocalizer.expandFtsToken(
        lowerSegments[i],
        isPrefix: segPrefix,
      );
      if (expanded.isEmpty) return const [];
      expandedPerSegment.add(expanded);
      totalCombinations *= expanded.length;
    }

    // For normal compounds (e.g., `neighbour's` -> `["neighbor s"]`,
    // `self-control` -> `["self control*"]`, `burnt's` -> `["burnt s" OR "burned s"]`),
    // emit exact adjacent FTS5 phrase alternatives joined by OR.
    if (totalCombinations <= 8) {
      List<List<String>> combos = [const []];
      for (final alternatives in expandedPerSegment) {
        combos = [
          for (final prefix in combos)
            for (final alt in alternatives) [...prefix, alt],
        ];
      }
      final phraseClauses = combos.map((segList) {
        final joined = segList.join(' ');
        return effectivePrefix ? '"$joined"*' : '"$joined"';
      });
      return [phraseClauses.join(' OR ')];
    }

    // Fallback for high-branching prefixes in a compound: separate clauses
    // (combined with explicit AND in DatabaseHelper.buildFtsSubquery).
    final clauses = <String>[];
    for (int i = 0; i < expandedPerSegment.length; i++) {
      final isLastSeg = i == expandedPerSegment.length - 1;
      final segPrefix = isLastSeg && effectivePrefix;
      final terms = expandedPerSegment[i];
      clauses.add(
        segPrefix
            ? terms.map((t) => '$t*').join(' OR ')
            : terms.join(' OR '),
      );
    }
    return clauses;
  }

  /// Helper used by [ParsedExactQuery.parse] to check whether the raw trimmed
  /// exact query ended on a word character (vs trailing `*`, `,`, `.`, `?`, etc.).
  static bool endsWithWordChar(String text) =>
      _trailingWordCharRegex.hasMatch(text);
}
