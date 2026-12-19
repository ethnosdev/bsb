# Design Doc W4 — Search Engine Accuracy, British Localization & Performance

## Metadata

| Field | Value |
|---|---|
| **Workstream** | W4 — Search Engine Accuracy, British Localization & Performance |
| **Release Wave** | Wave 1 (`v2.10.0` Release Blocker) |
| **Master Plan** | [audit_master_plan.md](audit_master_plan.md) |
| **Source Audit** | [phase1_audit_report.md](../audit/phase1_audit_report.md) |
| **Audit IDs Covered** | `AUD-23` (P1), `AUD-24` (P1), `AUD-25` (P1), `AUD-26` (P1), `AUD-47` (P2), `AUD-55` (Search tests), `AUD-59` (Search half) |
| **Depends On** | W1 (non-overlapping edits in `database.dart`) |
| **Target Package** | `flutter_app` |
| **Status** | Ready for Implementation |

---

## 1. Overview & Goals

This workstream resolves all search correctness regressions (British English operator-keyword drops, hyphenated/possessive/apostrophe mismatches, FTS4 metacharacter leaks, mid-word US highlights), eliminates the `SearchManager` async race and missing `try/finally`, removes up to 55,242 per-keystroke `RegExp` recompilations via pre-compiled matchers and lazy visible-tile span highlighting (while preserving 100% exact result and book-filter counts with zero artificial result capping), polishes SearchPage UX, memoizes `ensureSearchTableExists()`, and adds a comprehensive adversarial & real-DB FTS4 test suite.

### Concrete Goals
1. **Fix British non-exact drop of `near`/`not`/`and`/`or` (`AUD-23`):** Remove the `_ftsOperatorKeywords` skip in FTS4 clause generation and always emit lowercase (or double-quoted) FTS4 terms so `"near"` (326 verses), `"not"` (5,244 verses), `"and"` (19,846 verses), and `"or"` (2,038 verses) return exact matches. Update the inverted test assertion at `test/bible_search_localization_test.dart:110`.
2. **Unify search query parsing, FTS4 tokenization, and apostrophe equivalence (`AUD-24`):**
   - Introduce a single shared parser/compiler in `flutter_app/lib/infrastructure/search/search_query_parser.dart` used by **both** `DatabaseHelper` (FTS4 query generation) and `BibleSearchService` / `SearchManager` / `SearchPage` (localized filtering & lazy highlight span computation).
   - Align unquoted and quoted tokenization with SQLite FTS4 `tokenize=unicode61` boundaries so hyphenated words (`self-control`, `Ben-oni`, `twenty-two`), contractions (`don't`), and possessives (`God's`, `God’s`, `neighbour's`) match accurately in both US and UK modes (fixing `self-control` → 0 results and `God's` → 216 `"gods"` verses).
   - Treat straight ASCII `'` (`U+0027`) and curly `’` (`U+2019`) as equivalent (`['’]`) in exact phrase regexes, localized matching, and span highlighting so `God's favour` / `God's favor` match and highlight cleanly in both US and UK modes.
3. **Fix `SearchManager` async races, `try/finally`, and in-flight deduplication (`AUD-25`):** Add a monotonic `int _searchId` token and `try/finally` in `SearchManager._executeSearch` (only applying results and clearing `isLoadingNotifier` when `_searchId == requestId`), and deduplicate concurrent identical `(query, isExact, useBritishSpelling)` requests in `submitSearch`.
4. **Eliminate up to 55,242 per-keystroke `RegExp` recompilations (`AUD-26`):**
   - Introduce `CompiledSearchQuery` built **once** per search and reused across all candidate rows.
   - Stop eagerly computing `matchSpans` for all 27,621 rows inside `BibleSearchService.searchVerses`; compute highlight spans lazily in `SearchPage` for visible tiles only (passing `CompiledSearchQuery` into `_buildSearchResultTile`), preserving 100% exact total result counts and book-filter counts with **no artificial result capping**.
5. **Fix exact-mode metacharacters, US `\b` boundaries, error propagation, and SearchPage UX (`AUD-47`):**
   - Strip/normalize FTS4 metacharacters (`*`, `:`, `^`, `(`, `)`) and word-separating punctuation cleanly in `ParsedExactQuery.parse` so `god*`, `foo:bar`, `God, the`, and unbalanced quotes behave consistently across US & UK exact and non-exact modes with accurate highlights.
   - Always apply word-initial `\b` boundary for unquoted prefix tokens in highlight span computation so default US search never highlights mid-word substrings (`love` in `be**love**d`).
   - Polish `SearchPage`: add `keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag` to both results and recent-search lists; render a helpful empty prompt when `recents.isEmpty`; distinguish `"Type at least 2 characters"` (1-char non-exact) and `"Search failed"` (propagating DB exceptions cleanly instead of swallowing into `[]`) from `"No verses found"`; deduplicate `recordSearch` when navigating to a verse; handle 1-char exact recents cleanly and execute tapped recent searches immediately without the 250 ms debounce.
6. **Memoize `ensureSearchTableExists()` & eliminate fallback `ValueNotifier` leak (`AUD-59` search half):** Cache `bool _searchTableEnsured` in `DatabaseHelper` (resetting on `init()` and `setDatabaseForTesting()`) and store the fallback `ValueNotifier<double>` in `_SearchPageState` rather than allocating one inside `build()`.
7. **Comprehensive adversarial & real-DB FTS4 test suite (`AUD-55` search tests):** Cover all of the above with unit, real-`database.db` FTS4, async-race `Completer`, and widget tests.

---

## 2. Non-Goals / Out of Scope

- **Do NOT cap or paginate total search results:** Exact total verse counts and per-book counts across all 66 books must remain 100% exact for every query (including broad queries like `"th"`).
- **Do NOT modify `database.db` schema or `verses_search` virtual table:** `verses_search` remains `USING fts4(text, content="", tokenize=unicode61)`. FTS4 `'optimize'` belongs to W7 (`database.db` v39).
- **Do NOT change `UserSettings.recentSearches` storage schema (`List<String>`):** Preserve 100% backward compatibility with existing `SharedPreferences` `'recentSearches'` entries; 1-char recents are handled cleanly at selection time by auto-enabling `Exact`.
- **Do NOT touch Hebrew/Greek (`AUD-59` Hebrew/Greek half):** Removing `HebrewGreekManager.showEnglishNotifier` belongs to W5.

---

## 3. Architectural Invariants

1. **Single source of truth for tokenization:** Both SQLite FTS4 clause generation (`DatabaseHelper.buildFtsCandidateClauses`) and Dart matching/highlighting (`CompiledSearchQuery`, `BibleSearchService.matchesLocalizedText`, `BibleSearchService.computeMatchSpans`) MUST parse queries through `SearchQueryParser` in `flutter_app/lib/infrastructure/search/search_query_parser.dart`.
2. **FTS4 `unicode61` alignment (verified against live `assets/database/database.db`):**
   - `verses_search` uses `tokenize=unicode61`, which splits on every non-letter/non-number character (`-`, `'`, `’`, `,`, `.`, `:`, `—`, `*`, `^`).
   - SQLite FTS4 treats ONLY uppercase `AND`, `OR`, `NOT`, `NEAR` as operators; lowercase `and`, `or`, `not`, `near` (and `and*`, `or*`, `not*`, `near*`, `"near"`, etc.) are valid search terms:
     - `near*` → 326 verses (`"near"` → 285)
     - `not*` → 5,244 verses (`"not"` → 4,988)
     - `and*` → 19,846 verses (`"and"` → 19,844)
     - `or*` → 2,038 verses (`"or"` → 1,606)
     - `"self control"` → 8 verses; `"self control*"` → 13 verses (`self-control` + `self-controlled`)
     - `"ben oni"` → 1 verse (Gen 35:18)
     - `"twenty two"` → 12 verses
     - `"don t"` → 12 verses
     - `"god s"` → 134 verses (exact `God’s`, NOT 216 `gods` and NOT 439 `"god s*"` which matches `God said`/`God saw`)
     - `"neighbor s"` → 22 verses (`neighbor’s` / UK `neighbour’s`)
     - `"god s favor"` → 1 verse (Mal 1:9 = `39001009`)
     - `"god"` → 3,916 verses (NOT 4,130 `"god*"`)
3. **Parenthesis-free FTS4 clauses:** Every clause returned by `buildFtsCandidateClauses` MUST remain parenthesis-free (SQLite FTS4 standard query syntax rejects `(...)` unless compiled with `ENABLE_FTS3_PARENTHESIS`). Multi-clause queries with `OR` continue to combine via `INTERSECT` in `DatabaseHelper.searchVerses`.
4. **Short apostrophe suffix rule:** Compound tokens ending in an apostrophe + single character (`'s`, `’s`, `'t`, `’t`, `'d`, `’d`, `'m`, `’m`, e.g., `God's`, `don't`, `King's`, `neighbour's`) MUST NOT emit a trailing `*` in FTS4 (`"god s"`, never `"god s*"`) and MUST close with `\b` in Dart regexes (`\bGod['’]s\b`).
5. **Fake-DB test compatibility for US non-exact search:** In `BibleSearchService.searchVerses`:
   - When `isBritish == true`: ALWAYS post-filter candidate rows with `compiledQuery.matches(result.text)`.
   - When `isBritish == false`: ONLY post-filter candidate rows when `compiledQuery.hasPunctuatedToken` (hyphen or apostrophe tokens where FTS4 `unicode61` cannot distinguish `God’s` from `God, s`). Plain-word US queries rely on SQLite FTS4 directly, avoiding both unnecessary work and breaking `FakeSearchDatabaseHelper` fixtures (such as `'manybooks'` in `test/search_page_test.dart:54`).
6. **Lazy highlighting by default:** `BibleSearchService.searchVerses` defaults to `includeMatchSpans: false` (zero eager span list allocations across 27,621 rows). `SearchPage` computes spans lazily inside `_buildSearchResultTile` using the pre-compiled `CompiledSearchQuery`.
7. **Error propagation:** `DatabaseHelper.searchVerses` MUST NOT swallow database exceptions into `[]`. Genuine DB errors propagate to `SearchManager`, which sets `searchErrorNotifier` and clears `isLoadingNotifier` in `finally`.

---

## 4. Ordered File-by-File Implementation Plan

Implement the files in the exact order below.

---

### Step 1 — Create `flutter_app/lib/infrastructure/search/search_query_parser.dart` (`AUD-23`, `AUD-24`, `AUD-26`, `AUD-47`)

Create a new file `flutter_app/lib/infrastructure/search/search_query_parser.dart` containing the unified token model, parser, FTS4 clause generator, and pre-compiled matcher.

```dart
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

  /// Unicode alphanumeric segments matching SQLite FTS4 `unicode61` boundaries
  /// (e.g. `['God', 's']`, `['self', 'control']`, `['favour']`).
  final List<String> segments;

  /// Internal separators between consecutive [segments] (`"'"`, `"’"`, or `"-"`).
  final List<String> separators;

  bool get isCompound => segments.length > 1;

  /// True for possessives/contractions ending in apostrophe + 1 letter
  /// (`'s`, `’s`, `'t`, `’t`, `'d`, `'m`), which must NOT receive a trailing
  /// FTS4 `*` wildcard (preventing `"god s*"` from matching `"God said"`).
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
        (phrase.allowLastWordPrefix && !phrase.tokens.last.isShortApostropheSuffix)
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

/// Shared query parser and parenthesis-free SQLite FTS4 clause builder.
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

  /// Builds parenthesis-free SQLite FTS4 `MATCH` candidate clauses for [query].
  ///
  /// All emitted terms are lowercase (or double-quoted phrases), so English
  /// words `and`, `or`, `not`, and `near` are never misinterpreted as
  /// uppercase FTS4 boolean/proximity operators.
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
        phrase.allowLastWordPrefix && !phrase.tokens.last.isShortApostropheSuffix;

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

    // Fast path: no UK spelling expansion -> emit a single exact/prefix FTS4 phrase.
    if (!didAnyExpand) {
      final allSegments = <String>[
        for (final t in phrase.tokens)
          for (final s in t.segments) s.toLowerCase(),
      ];
      final joined = allSegments.join(' ');
      return [effectiveLastPrefix ? '"$joined*"' : '"$joined"'];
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
      return [effectivePrefix ? '"$joined*"' : '"$joined"'];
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
    // emit exact adjacent FTS4 phrase alternatives joined by OR.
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
        return effectivePrefix ? '"$joined*"' : '"$joined"';
      });
      return [phraseClauses.join(' OR ')];
    }

    // Fallback for high-branching prefixes in a compound: separate clauses
    // (combined via INTERSECT in DatabaseHelper.searchVerses).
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
```

---

### Step 2 — `flutter_app/lib/infrastructure/search/search_models.dart` (`AUD-24`, `AUD-47`)

Update `ParsedExactQuery.parse` (lines 25–54) so it strips/normalizes FTS4 metacharacters (`*`, `:`, `^`, `(`, `)`) and word-separating punctuation via `SearchQueryParser.extractTokens`:

Add `import 'search_query_parser.dart';` at the top of `search_models.dart`, and replace `ParsedExactQuery.parse`:

```dart
  /// Parses [query] for exact-mode search, or returns `null` if it contains no
  /// searchable word characters.
  ///
  /// Strips FTS4 metacharacters (`*`, `:`, `^`, `(`, `)`) and non-word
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
```

**Verify edge cases on `ParsedExactQuery.parse`:**
- `'god*'` → `words: ['god']`, `phrase: 'god'`, `allowLastWordPrefix: false` (because `endsOnWordChar == false` AND `words.length == 1`).
- `'in the*'` → `words: ['in', 'the']`, `phrase: 'in the'`, `allowLastWordPrefix: false` (`endsOnWordChar == false`).
- `'God, the'` → `words: ['God', 'the']`, `phrase: 'God the'`, `allowLastWordPrefix: true`.
- `'foo:bar'` → `words: ['foo', 'bar']`, `phrase: 'foo bar'`, `allowLastWordPrefix: true`.
- `'God\'s favour'` → `words: ["God's", 'favour']`, `phrase: "God's favour"`, `allowLastWordPrefix: true`.
- `'King\'s favour '` → `words: ["King's", 'favour']`, `phrase: "King's favour"`, `allowLastWordPrefix: false`.
- `'the King\'s'` → `words: ['the', "King's"]`, `allowLastWordPrefix: false` (`tokens.last.isShortApostropheSuffix == true`).
- `'I'` → `words: ['I']`, `allowLastWordPrefix: false`.
- `'???'` / `'***'` / `'""'` → `null`.

---

### Step 3 — `flutter_app/lib/infrastructure/database.dart` (`AUD-23`, `AUD-24`, `AUD-47`, `AUD-59`)

Add `import 'package:bsb/infrastructure/search/search_query_parser.dart';`.

1. **Memoize `ensureSearchTableExists()` (`AUD-59`):**
   - Add field `bool _searchTableEnsured = false;` alongside `_useBritishSpelling` (around line 23).
   - Reset `_searchTableEnsured = false;` inside `setDatabaseForTesting(Database db)` (line 35) AND at the start of `init()` (line 44).
   - Update `ensureSearchTableExists()` (lines 483–492):
     ```dart
     Future<void> ensureSearchTableExists() async {
       if (_searchTableEnsured) return;
       final tables = await _database.rawQuery(
         "SELECT name FROM sqlite_master WHERE type='table' AND name=?",
         [Schema.verseSearchTable],
       );
       if (tables.isEmpty) {
         log("Creating and populating verse search table");
         await _populateSearchTable();
       }
       _searchTableEnsured = true;
     }
     ```
2. **Delegate `buildFtsCandidateClauses` to `SearchQueryParser` (`AUD-23`, `AUD-24`):**
   - Delete `_ftsOperatorKeywords` (line 525), `_sanitizeFtsQuery` (lines 527–556), and `_expandPhraseToGroups` (lines 558–636).
   - Replace `buildFtsCandidateClauses` (lines 639–696) with a clean delegation:
     ```dart
     /// Builds parenthesis-free FTS4 `MATCH` clauses for [query].
     @visibleForTesting
     static List<String> buildFtsCandidateClauses(
       String query, {
       bool isExact = false,
       bool useBritishSpelling = false,
     }) {
       return SearchQueryParser.buildFtsCandidateClauses(
         query,
         isExact: isExact,
         useBritishSpelling: useBritishSpelling,
       );
     }
     ```
3. **Propagate DB errors in `DatabaseHelper.searchVerses` (`AUD-47`):**
   - In `searchVerses` (lines 780–786), log and `rethrow` instead of swallowing into `[]`:
     ```dart
     } catch (e) {
       log(
         'Error during search (useBritishSpelling=$_useBritishSpelling, clauses=$clauses): $e',
       );
       rethrow;
     }
     ```
   - Also check `useIntersect` in `searchVerses` (lines 713–731):
     ```dart
     final useIntersect =
         clauses.length > 1 && clauses.any((c) => c.contains(' OR '));
     ```
     This works cleanly with all clauses generated by `SearchQueryParser` (e.g., `['"god s"', 'favour* OR favor* ...']` runs `SELECT docid ... MATCH '"god s"' INTERSECT SELECT docid ... MATCH 'favour* OR ...'`; `['and*', 'or*', 'not*', 'near*']` has no `' OR '` so it runs `MATCH 'and* AND or* AND not* AND near*'`).

---

### Step 4 — `flutter_app/lib/infrastructure/search/bible_search_service.dart` (`AUD-24`, `AUD-26`, `AUD-47`)

Refactor `BibleSearchService` to use `SearchQueryParser` and `CompiledSearchQuery`:

1. Remove the private duplicate `_ParsedQueryTokens`, `_parseQueryTokens`, and `_buildExactPhraseRegex` (lines 5–17, 73–115, 132–154).
2. Update `cleanSelectionForSearch` to reuse `SearchQueryParser.surfaceTokenRegex`:
   ```dart
   static String cleanSelectionForSearch(String rawText) {
     return SearchQueryParser.surfaceTokenRegex
         .allMatches(rawText)
         .map((m) => m.group(0)!)
         .join(' ');
   }
   ```
3. Update `searchVerses` (lines 30–71) to accept an optional pre-compiled `CompiledSearchQuery? compiledQuery` and `bool includeMatchSpans = false` (lazy by default!):
   ```dart
   Future<List<SearchResult>> searchVerses({
     required String query,
     SearchScope scope = SearchScope.all,
     int? specificBookId,
     int? limit,
     bool isExact = false,
     CompiledSearchQuery? compiledQuery,
     bool includeMatchSpans = false,
   }) async {
     final compiled =
         compiledQuery ?? CompiledSearchQuery.compile(query, isExact: isExact);
     if (compiled.isEmpty) return const [];

     final isBritish = dbHelper.useBritishSpelling;
     final needsPostFilter = isBritish || compiled.hasPunctuatedToken;

     final rawResults = await dbHelper.searchVerses(
       query: query,
       scope: scope,
       specificBookId: specificBookId,
       limit: needsPostFilter ? null : limit,
       isExact: isExact,
     );

     if (!needsPostFilter && !includeMatchSpans) {
       return rawResults;
     }

     final results = <SearchResult>[];
     for (final result in rawResults) {
       if (needsPostFilter && !compiled.matches(result.text)) {
         continue;
       }
       if (includeMatchSpans) {
         final spans = compiled.computeSpans(result.text);
         if (needsPostFilter && spans.isEmpty) {
           continue;
         }
         results.add(
           SearchResult(
             reference: result.reference,
             text: result.text,
             matchSpans: spans,
           ),
         );
       } else {
         results.add(result);
       }
       if (needsPostFilter &&
           limit != null &&
           limit > 0 &&
           results.length >= limit) {
         break;
       }
     }
     return results;
   }
   ```
   **Performance impact verified:**
   - For `"th"` (27,621 verses) in US mode: `CompiledSearchQuery.compile` compiles **1** `RegExp`; `needsPostFilter == false` and `includeMatchSpans == false`, so `searchVerses` returns `rawResults` with **0** per-row regex scans and **0** eager span allocations!
   - For `"th"` in UK mode: `CompiledSearchQuery.compile` compiles **1** `RegExp` (down from **55,242**!), runs `compiled.matches(text)` only (`hasMatch` stops at the first match in each verse), and performs **0** eager span allocations!
   - Visible tiles in `SearchPage` lazily call `compiled.computeSpans(item.text)` (~10 rows at a time).
4. Keep `matchesLocalizedText` and `computeMatchSpans` static methods for backward compatibility, delegating directly to `CompiledSearchQuery`:
   ```dart
   static bool matchesLocalizedText(
     String localizedText,
     String query, {
     bool isExact = false,
   }) {
     return CompiledSearchQuery.compile(
       query,
       isExact: isExact,
     ).matches(localizedText);
   }

   static List<(int, int)> computeMatchSpans(
     String text,
     String query, {
     bool isExact = false,
     bool strictExactBoundary = true,
   }) {
     return CompiledSearchQuery.compile(
       query,
       isExact: isExact,
     ).computeSpans(text);
   }
   ```
   (Note: `\b` word-initial boundary is now ALWAYS applied for unquoted prefix tokens in both US and UK modes — fixing `AUD-47` so `love` never highlights `be**love**d`.)

---

### Step 5 — `flutter_app/lib/ui/search/search_manager.dart` (`AUD-25`, `AUD-26`, `AUD-47`)

Add `import 'package:bsb/infrastructure/search/search_query_parser.dart';`.

1. **Add new state fields and notifiers:**
   ```dart
   final searchErrorNotifier = ValueNotifier<String?>(null);
   final compiledQueryNotifier = ValueNotifier<CompiledSearchQuery?>(null);

   int _searchId = 0;
   Future<void>? _inFlightFuture;
   ({String query, bool isExact, bool useBritish})? _inFlightKey;
   bool? _lastCompletedExact;
   ```
   Add helper getter for `SearchPage`:
   ```dart
   /// True when the user has typed a non-empty query that is too short for
   /// non-exact search (1 character with Exact OFF).
   bool get isQueryTooShort {
     if (isExactNotifier.value) return false;
     final trimmed = _currentQuery.trim();
     return trimmed.isNotEmpty && trimmed.length < 2;
   }
   ```
2. **Update `_executeSearch` with monotonic `_searchId`, `try/finally`, error capture, and in-flight deduplication (`AUD-25`):**
   ```dart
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
         counts[res.reference.bookId] =
             (counts[res.reference.bookId] ?? 0) + 1;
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
   ```
3. **Invalidate `_searchId` whenever the search is cleared, invalidated, or shortened:**
   Add a private helper `_cancelPendingAndResetResults()`:
   ```dart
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
   ```
   Call `_cancelPendingAndResetResults()` in:
   - `clearSearch()` (also setting `_currentQuery = ''`, `scrollOffset = 0.0`, `bookFilterScrollOffset = 0.0`).
   - `setExactMatch(bool isExact)` when `!_meetsMinQueryLength(_currentQuery, isExact: isExact)`.
   - `onQueryChanged(String query)` inside the `else` branch (and immediately clear stale results/error when `isQueryTooShort` so typing 1 char doesn't briefly display previous results or `"No verses found"`!).
   - `launchSearch(String query, {bool isExact = true})` before setting `_currentQuery = query` and executing `_executeSearch(query)`.
4. **Update `submitSearch(String query)` (`AUD-25`):**
   ```dart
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
   ```
5. **Add `selectRecentSearch(String query)` & `retrySearch()` (`AUD-47`):**
   ```dart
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
   ```
6. **Deduplicate `recordSearch` & check `_lastCompletedExact` in `recordCurrentSearchIfHasResults` (`AUD-47`):**
   ```dart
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
   ```
7. **Dispose new notifiers in `dispose()` (lines 258–266):**
   Add `searchErrorNotifier.dispose();` and `compiledQueryNotifier.dispose();`.

---

### Step 6 — `flutter_app/lib/ui/search/search_page.dart` (`AUD-26`, `AUD-47`, `AUD-59`)

Add `import 'package:bsb/infrastructure/search/search_query_parser.dart';`.

1. **Fix fallback `ValueNotifier` leak in `build()` (`AUD-59`):**
   - Add fields on `_SearchPageState`:
     ```dart
     ValueNotifier<double>? _fallbackTextSizeNotifier;
     late final ValueListenable<double> _textSizeListenable;
     bool _skipDisposeRecord = false;
     ```
   - In `initState()`:
     ```dart
     if (getIt.isRegistered<AppState>()) {
       _textSizeListenable = getIt<AppState>().textSizeNotifier;
     } else {
       _fallbackTextSizeNotifier = ValueNotifier<double>(
         getIt<UserSettings>().textSize,
       );
       _textSizeListenable = _fallbackTextSizeNotifier!;
     }
     ```
   - In `dispose()`:
     ```dart
     if (!_skipDisposeRecord) {
       _manager.recordCurrentSearchIfHasResults();
     }
     ...
     _fallbackTextSizeNotifier?.dispose();
     ```
   - In `build()` (lines 160–163): use `valueListenable: _textSizeListenable`.
2. **Deduplicate `recordSearch` on verse tap (`AUD-47`):**
   Update `_navigateToVerse` (lines 92–103):
   ```dart
   void _navigateToVerse(int bookId, int chapter, int? verse) {
     if (_scrollController.hasClients) {
       _manager.scrollOffset = _scrollController.offset;
     }
     if (_bookScrollController.hasClients) {
       _manager.bookFilterScrollOffset = _bookScrollController.offset;
     }
     _skipDisposeRecord = true;
     _manager.recordCurrentSearchIfHasResults();
     _tabManager.openTab(bookId, chapter, null, verse);
     Navigator.of(context).pop();
   }
   ```
3. **Update `_buildEmptyQueryView()` (`AUD-47`):**
   - When `recents.isEmpty`, render a centered empty prompt instead of `SizedBox.shrink()`:
     - Icon: `Icons.search` (size 48, muted color)
     - Title: `'Search the Bible'`
     - Subtitle: `'Type words or a phrase to search across all 66 books.'`
   - Add `keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag` to the recent searches `ListView`.
   - Update recent search tile `onTap` (lines 329–334) to execute immediately without 250 ms debounce and handle 1-char recents cleanly:
     ```dart
     onTap: () {
       _manager.selectRecentSearch(query);
       _hasTextNotifier.value = query.isNotEmpty;
       _textController.text = query;
       _textController.selection = TextSelection.fromPosition(
         TextPosition(offset: query.length),
       );
       if (_scrollController.hasClients && _scrollController.offset > 0) {
         _scrollController.jumpTo(0.0);
       }
       if (_bookScrollController.hasClients &&
           _bookScrollController.offset > 0) {
         _bookScrollController.jumpTo(0.0);
       }
     },
     ```
     (Because `_manager.selectRecentSearch(query)` sets `_manager.currentQuery = query` first, `_textController.text = query`'s `_onTextChanged` listener hits `if (_manager.currentQuery == text) return;` and does NOT double-fire a debounced search.)
4. **Update `_buildResultsView()` & `_buildSearchResultTile()` (`AUD-26`, `AUD-47`):**
   - Listen to `resultsNotifier`, `isLoadingNotifier`, `searchErrorNotifier`, `isExactNotifier`, and `compiledQueryNotifier` (e.g., via `ListenableBuilder` merging those notifiers, or nested `ValueListenableBuilder`s).
   - Distinguish the 4 non-results states cleanly:
     1. If `searchError != null`: render `_buildErrorView(searchError)` with `Icons.error_outline`, `'Search failed'`, message `searchError`, and a `FilledButton.tonal` `'Retry'` button calling `_manager.retrySearch`.
     2. Else if `!isLoading && _manager.isQueryTooShort`: render `_buildTooShortView()` with `Icons.short_text`, `'Type at least 2 characters'`, and subtitle `'Or enable Exact to search for a single character.'`.
     3. Else if `!isLoading && results.isEmpty`: render `_buildNoResultsView()` (`'No exact matches found'` or `'No verses found'`).
     4. Else render `ListView.builder`:
        - Set `keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag`!
        - Capture `final compiledQuery = _manager.compiledQueryNotifier.value;` once per build.
        - Pass `compiledQuery` into `_buildSearchResultTile(item, compiledQuery, currentTextSize)`.
   - Inside `_buildSearchResultTile(SearchResult item, CompiledSearchQuery? compiledQuery, double textSize)`:
     ```dart
     final spans = item.matchSpans.isNotEmpty
         ? item.matchSpans
         : (compiledQuery?.computeSpans(item.text) ?? const []);
     ```
     Compute highlight spans **lazily** only for tiles actually built in the viewport!

---

## 5. Automated Test Plan

### 5.1 Update `flutter_app/test/bible_search_localization_test.dart`
1. **Fix inverted assertion at line 110 (`AUD-23`):**
   Change:
   ```dart
   expect(
     DatabaseHelper.buildFtsCandidateClauses(
       'AND OR NOT NEAR',
       isExact: false,
       useBritishSpelling: true,
     ),
     equals(['and*', 'or*', 'not*', 'near*']),
   );
   ```
2. **Update `King's favour` clause assertions (lines 64–80) (`AUD-24`):**
   Update expected first clause from `'king*'` to `'"king s"'` (exact adjacent FTS4 possessive match instead of over-broad `'king*'`).
3. **Update the 6 eager `result.matchSpans` assertions (lines 243, 255, 319, 328, 534, 544) (`AUD-26`):**
   Assert `result.matchSpans` is empty by default (confirming lazy highlighting) AND compute spans via `CompiledSearchQuery.compile(query, isExact: ...).computeSpans(result.text)` to verify non-empty accurate spans on every result! (Also add one test passing `includeMatchSpans: true` to confirm opt-in eager spans work.)
4. **Add real-DB FTS4 adversarial tests (`AUD-23`, `AUD-24`, `AUD-47`, `AUD-55`):**
   - UK non-exact `"near"` returns 326 verses; `"not"` returns 5,244 verses; `"and"` returns > 19,000 verses; `"or"` returns > 2,000 verses; `"draw near"` and `"fear not"` return accurate non-empty sets; `"AND OR NOT NEAR"` does not throw.
   - Hyphenated words in BOTH US and UK modes (non-exact & exact):
     - `'self-control'` non-exact returns 13 verses (`self-control` + `self-controlled`) with non-empty highlight spans; exact `'self-control'` returns 8 verses (excluding `self-controlled`).
     - `'Ben-oni'` returns 1 verse (Gen 35:18 = `1035018`) with highlight span covering `Ben-oni`.
     - `'twenty-two'` returns 12 verses with highlight spans.
   - Contractions & possessives in BOTH US and UK modes (non-exact & exact):
     - `"don't"` returns 12 verses (all containing `don’t`) with highlight spans covering `don’t`.
     - `"God's"` and `"God’s"` BOTH return the exact same 134 verses (NOT 216 `"gods"` verses and NOT `"God said"`), with highlight spans covering `God’s`.
     - `"God's favour"` (ASCII `'`) in UK mode (exact & non-exact) returns Mal 1:9 (`39001009`) and highlights `God’s favour`.
     - `"God's favor"` (ASCII `'`) in US mode (exact & non-exact) returns Mal 1:9 (`39001009`) and highlights `God’s favor`.
     - `"neighbour's"` (ASCII `'`) in UK mode (exact & non-exact) returns 22 verses (including Exod 20:17 = `2020017`) and highlights `neighbour’s`.
   - FTS4 metacharacters & unbalanced quotes in BOTH US and UK modes (exact & non-exact):
     - `'god*'` exact returns 3,916 verses (exact `God`/`god`, NOT 4,130 `god*` including `godly`) with highlights on `God`/`god`.
     - `'foo:bar'` returns `[]` without SQLite error.
     - `'God, the'` exact matches verses containing `God, the` with highlights.
     - Unbalanced quotes (`'"in the'`, `'faith"'`, `'""'`) execute without error and return expected results.
   - Memoized `ensureSearchTableExists()` test: verify repeated calls to `searchVerses` work cleanly and `setDatabaseForTesting` resets the memoized flag.

### 5.2 Update `flutter_app/test/bible_search_service_test.dart`
Add unit tests for:
- US non-exact word-initial `\b` boundary (`AUD-47`): `computeMatchSpans('My beloved, love one another.', 'love')` returns ONLY `[(12, 16)]` (`'love'`), NOT `be**love**d`!
- Straight `'` vs curly `’` equivalence in `CompiledSearchQuery` (`God's` matches `God’s`, `don't` matches `don’t`, `God's favour` matches `God’s favour`).
- Hyphenated token matching (`self-control` non-exact matches `self-control` and `self-controlled`; exact matches `self-control` only).
- `ParsedExactQuery.parse` stripping `*`, `:`, `,`, `^` and setting `allowLastWordPrefix == false` for `'god*'`, `'in the*'`, `'the King\'s'`.
- `CompiledSearchQuery` reuse across multiple verses.

### 5.3 Update `flutter_app/test/search_page_test.dart`
Add unit & widget tests for:
- **`AUD-25` Async race with `Completer`s:**
  - Start non-exact search (slow `Completer A`), toggle `Exact` ON (fast `Completer B`), complete B first, assert exact results display; then complete slow A, assert stale non-exact results are IGNORED and do NOT overwrite exact results.
  - Complete a search that throws an exception: verify `isLoadingNotifier.value == false` (proving `try/finally`), `searchErrorNotifier.value != null`, and `SearchPage` displays `'Search failed'` with a `'Retry'` button that recovers on tap.
  - `submitSearch` while an identical search is already in flight: verify DB `searchVerses` is invoked only **once** (in-flight deduplication).
- **`AUD-26` Lazy visible-tile highlighting:**
  - Verify `SearchPage` renders bold/primary-colored `TextSpan` highlights on visible tiles even when `SearchResult.matchSpans` is empty (`const []`).
- **`AUD-47` SearchPage UX:**
  - `keyboardDismissBehavior == ScrollViewKeyboardDismissBehavior.onDrag` on BOTH the results `ListView` and the recent searches `ListView`.
  - When `recentSearches` is empty, `SearchPage` shows `'Search the Bible'` prompt.
  - Typing a 1-character non-exact query (`'a'`) shows `'Type at least 2 characters'` (NOT `'No verses found'`).
  - Tapping a recent search executes immediately WITHOUT waiting 250 ms debounce (verify results appear after `tester.pump()`, before 250 ms elapses).
  - Tapping a 1-character recent search (`'I'`) while `Exact` is OFF automatically turns `Exact` ON and executes immediately.
  - Navigating to a verse from search results writes to `UserSettings` at most once (no duplicate `recordSearch` from both `_navigateToVerse` and `dispose`).

---

## 6. Verification & Acceptance Checklist

Run all commands below and verify **0 analyzer issues** and **100% passing tests**:

```bash
# 1. Targeted W4 unit, widget & real-DB FTS4 tests
cd flutter_app && flutter test \
  test/bible_search_localization_test.dart \
  test/bible_search_service_test.dart \
  test/search_page_test.dart \
  test/word_selection_search_test.dart \
  test/real_db_usfm_integration_test.dart

# 2. Global verification protocol (all packages)
cd flutter_app && flutter analyze
cd flutter_app && flutter test
cd database_builder && dart analyze
cd database_builder && dart test
```

### Final Acceptance Sign-Off
- [ ] `AUD-23`: UK non-exact search returns 326 verses for `"near"`, 5,244 for `"not"`, >19k for `"and"`, >2k for `"or"`; inverted test at `bible_search_localization_test.dart:110` fixed.
- [ ] `AUD-24`: Shared `SearchQueryParser` used by both `DatabaseHelper` and `BibleSearchService`; `self-control`, `Ben-oni`, `twenty-two`, `don't`, `God's`/`God’s`, `God's favour`, `neighbour's` all match and highlight accurately in US and UK modes.
- [ ] `AUD-25`: Monotonic `_searchId` + `try/finally` + in-flight `(query, isExact, useBritish)` deduplication verified via `Completer` race tests.
- [ ] `AUD-26`: `CompiledSearchQuery` compiled once per search; `searchVerses` skips eager span computation by default; `SearchPage` highlights visible tiles lazily while preserving 100% exact total and per-book counts.
- [ ] `AUD-47`: `god*`/`foo:bar`/unbalanced quotes safe and accurate; US `\b` boundary prevents `be**love**d`; SearchPage UX polish (drag-to-dismiss keyboard, empty prompt, 1-char prompt, error+retry view, deduplicated history write, immediate recent tap + 1-char exact auto-enable) verified.
- [ ] `AUD-59`: `_searchTableEnsured` memoized in `DatabaseHelper`; fallback `ValueNotifier` in `SearchPage` properly owned and disposed.
- [ ] `AUD-55`: Adversarial unit, widget, `Completer` race, and real-DB FTS4 tests all pass.
