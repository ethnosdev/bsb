import '../database.dart';
import '../reference.dart';
import 'search_models.dart';
import 'search_query_parser.dart';

class BibleSearchService {
  final DatabaseHelper dbHelper;

  BibleSearchService({required this.dbHelper});

  bool get useBritishSpelling => dbHelper.useBritishSpelling;

  Future<String?> getVerseText(Reference reference) async {
    return dbHelper.getVerseText(reference.packedVerse);
  }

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

  /// Extracts searchable words from raw selected scripture text.
  ///
  /// Strips surrounding and internal punctuation (quotes, commas, periods,
  /// em-dashes, etc.) while preserving word-internal apostrophes and hyphens,
  /// and normalizes whitespace to single spaces.
  static String cleanSelectionForSearch(String rawText) {
    return SearchQueryParser.surfaceTokenRegex
        .allMatches(rawText)
        .map((m) => m.group(0)!)
        .join(' ');
  }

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
}
