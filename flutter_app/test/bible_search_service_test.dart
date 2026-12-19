import 'package:bsb/infrastructure/search/bible_search_service.dart';
import 'package:bsb/infrastructure/search/search_models.dart';
import 'package:bsb/infrastructure/search/search_query_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BibleSearchService.computeMatchSpans', () {
    test('finds single word match', () {
      const text = 'In the beginning God created the heavens and the earth.';
      final spans = BibleSearchService.computeMatchSpans(text, 'God');
      expect(spans, equals([(17, 20)]));
      expect(text.substring(spans.first.$1, spans.first.$2), equals('God'));
    });

    test('finds case-insensitive matches', () {
      const text =
          'Light shines in the darkness, and God called the light day.';
      final spans = BibleSearchService.computeMatchSpans(text, 'light');
      expect(spans.length, equals(2));
      expect(text.substring(spans[0].$1, spans[0].$2), equals('Light'));
      expect(text.substring(spans[1].$1, spans[1].$2), equals('light'));
    });

    test('finds multi-word matches', () {
      const text =
          'Now faith, hope, and love remain—these three; but the greatest of these is love.';
      final spans = BibleSearchService.computeMatchSpans(text, 'faith love');
      expect(spans.length, equals(3));
      expect(text.substring(spans[0].$1, spans[0].$2), equals('faith'));
      expect(text.substring(spans[1].$1, spans[1].$2), equals('love'));
      expect(text.substring(spans[2].$1, spans[2].$2), equals('love'));
    });

    test('finds exact quoted phrase matches', () {
      const text = 'In the beginning was the Word, and the Word was with God.';
      final spans = BibleSearchService.computeMatchSpans(
        text,
        '"In the beginning"',
      );
      expect(spans, equals([(0, 16)]));
      expect(
        text.substring(spans.first.$1, spans.first.$2),
        equals('In the beginning'),
      );
    });

    test('finds exact phrase match without quotes when isExact is true', () {
      const text = 'In the beginning was the Word, and the Word was with God.';
      final spans = BibleSearchService.computeMatchSpans(
        text,
        'In the beginning',
        isExact: true,
      );
      expect(spans, equals([(0, 16)]));
      expect(
        text.substring(spans.first.$1, spans.first.$2),
        equals('In the beginning'),
      );
    });

    test('exact match distinguishes whole word from words with suffix', () {
      const text = 'God is good and His godly people praise Him.';
      final spans = BibleSearchService.computeMatchSpans(
        text,
        'God',
        isExact: true,
      );
      expect(spans, equals([(0, 3)]));
      expect(text.substring(spans.first.$1, spans.first.$2), equals('God'));

      expect(
        BibleSearchService.computeMatchSpans(
          'His godly people praise Him.',
          'God',
          isExact: true,
        ),
        isEmpty,
      );
    });

    test('exact phrase allows prefix on last word unless trailing space is present', () {
      const text = 'I hate them with perfect hatred, not imperfect hatred.';
      final partialSpans = BibleSearchService.computeMatchSpans(
        text,
        'perfect hatr',
        isExact: true,
      );
      expect(partialSpans, equals([(17, 29)]));
      expect(
        text.substring(partialSpans.first.$1, partialSpans.first.$2),
        equals('perfect hatr'),
      );

      expect(
        BibleSearchService.computeMatchSpans(
          text,
          'perfect hatr ',
          isExact: true,
        ),
        isEmpty,
      );

      expect(
        BibleSearchService.computeMatchSpans(
          text,
          'perf hatr',
          isExact: true,
        ),
        isEmpty,
      );

      const inThemText = 'In them is light, and in the beginning was truth.';
      final inThePrefixSpans = BibleSearchService.computeMatchSpans(
        inThemText,
        'in the',
        isExact: true,
      );
      expect(inThePrefixSpans.length, equals(2));

      final inTheExactSpans = BibleSearchService.computeMatchSpans(
        inThemText,
        'in the ',
        isExact: true,
      );
      expect(inTheExactSpans.length, equals(1));
      expect(
        inThemText.substring(
          inTheExactSpans.first.$1,
          inTheExactSpans.first.$2,
        ),
        equals('in the'),
      );
    });

    test('handles empty or special character inputs without error', () {
      const text = 'Jesus wept.';
      expect(BibleSearchService.computeMatchSpans(text, ''), isEmpty);
      expect(BibleSearchService.computeMatchSpans(text, '???'), isEmpty);
      expect(
        BibleSearchService.computeMatchSpans(text, '???', isExact: true),
        isEmpty,
      );
      expect(BibleSearchService.computeMatchSpans('', 'Jesus'), isEmpty);
      expect(
        BibleSearchService.computeMatchSpans('', 'Jesus', isExact: true),
        isEmpty,
      );
    });

    test('exact phrase matches and highlights across inter-word punctuation', () {
      const text =
          'In the beginning God created the heavens and the earth, and faith, hope, and love remain—these three.';
      final heavenEarth = BibleSearchService.computeMatchSpans(
        'In the beginning God created the heaven, and earth.',
        'heaven and earth',
        isExact: true,
      );
      expect(heavenEarth, equals([(33, 50)]));

      final remainThese = BibleSearchService.computeMatchSpans(
        text,
        'remain these',
        isExact: true,
      );
      expect(remainThese, equals([(82, 94)]));
      expect(
        text.substring(remainThese.first.$1, remainThese.first.$2),
        equals('remain—these'),
      );
    });

    test('exact single-character word matches whole word only', () {
      const text = 'I am in the house and I have a book.';
      final iSpans = BibleSearchService.computeMatchSpans(
        text,
        'I',
        isExact: true,
      );
      expect(iSpans, equals([(0, 1), (22, 23)]));

      final aSpans = BibleSearchService.computeMatchSpans(
        text,
        'a',
        isExact: true,
      );
      expect(aSpans, equals([(29, 30)]));
    });

    test('AUD-47: enforces word-initial boundary in non-exact mode (no mid-word highlights)', () {
      const text = 'My beloved, love one another.';
      final spans = BibleSearchService.computeMatchSpans(text, 'love');
      expect(spans, equals([(12, 16)]));
      expect(text.substring(spans.first.$1, spans.first.$2), equals('love'));
    });

    test('AUD-24: treats straight and curly apostrophes as equivalent', () {
      expect(
        BibleSearchService.matchesLocalizedText(
          'In God’s favour there is life.',
          "God's favour",
          isExact: true,
        ),
        isTrue,
      );
      expect(
        BibleSearchService.matchesLocalizedText(
          'Do not say, I don’t know.',
          "don't",
          isExact: false,
        ),
        isTrue,
      );
      final spans = CompiledSearchQuery.compile(
        "God's favour",
        isExact: true,
      ).computeSpans('In God’s favour there is life.');
      expect(spans, equals([(3, 15)]));
    });

    test('AUD-24: hyphenated tokens match accurately in non-exact and exact modes', () {
      final nonExact = CompiledSearchQuery.compile('self-control');
      expect(nonExact.matches('He showed self-control.'), isTrue);
      expect(nonExact.matches('A self-controlled man.'), isTrue);

      final exact = CompiledSearchQuery.compile('self-control', isExact: true);
      expect(exact.matches('He showed self-control.'), isTrue);
      expect(exact.matches('A self-controlled man.'), isFalse);
    });

    test('AUD-47: ParsedExactQuery strips metacharacters and disables prefix on trailing non-word or possessive', () {
      final godStar = ParsedExactQuery.parse('god*');
      expect(godStar, isNotNull);
      expect(godStar!.words, equals(['god']));
      expect(godStar.allowLastWordPrefix, isFalse);

      final inTheStar = ParsedExactQuery.parse('in the*');
      expect(inTheStar, isNotNull);
      expect(inTheStar!.words, equals(['in', 'the']));
      expect(inTheStar.allowLastWordPrefix, isFalse);

      final theKings = ParsedExactQuery.parse("the King's");
      expect(theKings, isNotNull);
      expect(theKings!.words, equals(['the', "King's"]));
      expect(theKings.allowLastWordPrefix, isFalse);

      final godThe = ParsedExactQuery.parse('God, the');
      expect(godThe, isNotNull);
      expect(godThe!.words, equals(['God', 'the']));
      expect(godThe.phrase, equals('God the'));
      expect(godThe.allowLastWordPrefix, isTrue);

      final fooBar = ParsedExactQuery.parse('foo:bar');
      expect(fooBar, isNotNull);
      expect(fooBar!.words, equals(['foo', 'bar']));
      expect(fooBar.allowLastWordPrefix, isTrue);

      expect(ParsedExactQuery.parse('???'), isNull);
      expect(ParsedExactQuery.parse('***'), isNull);
      expect(ParsedExactQuery.parse('""'), isNull);
    });

    test('AUD-26: CompiledSearchQuery reuses compiled patterns across verses', () {
      final compiled = CompiledSearchQuery.compile('faith love');
      expect(compiled.matchPatterns.length, equals(2));
      expect(compiled.matches('Now faith, hope, and love remain.'), isTrue);
      expect(compiled.matches('Only faith is here.'), isFalse);
      expect(
        compiled.computeSpans('Now faith, hope, and love remain.'),
        equals([(4, 9), (21, 25)]),
      );
      expect(
        compiled.computeSpans('Love is patient; faith endures.'),
        equals([(0, 4), (17, 22)]),
      );
    });
  });

  group('BibleSearchService.cleanSelectionForSearch', () {
    test('strips punctuation while preserving internal apostrophes and hyphens', () {
      expect(
        BibleSearchService.cleanSelectionForSearch('beginning,'),
        equals('beginning'),
      );
      expect(
        BibleSearchService.cleanSelectionForSearch('“Come,”'),
        equals('Come'),
      );
      expect(
        BibleSearchService.cleanSelectionForSearch('God’s,'),
        equals('God’s'),
      );
      expect(
        BibleSearchService.cleanSelectionForSearch("don't"),
        equals("don't"),
      );
      expect(
        BibleSearchService.cleanSelectionForSearch('‘Jesus’'),
        equals('Jesus'),
      );
      expect(
        BibleSearchService.cleanSelectionForSearch('seed-bearing'),
        equals('seed-bearing'),
      );
      expect(
        BibleSearchService.cleanSelectionForSearch('remain—these'),
        equals('remain these'),
      );
      expect(
        BibleSearchService.cleanSelectionForSearch('heaven,  and   the earth.'),
        equals('heaven and the earth'),
      );
      expect(BibleSearchService.cleanSelectionForSearch('I'), equals('I'));
      expect(BibleSearchService.cleanSelectionForSearch('a'), equals('a'));
      expect(BibleSearchService.cleanSelectionForSearch('???'), equals(''));
      expect(BibleSearchService.cleanSelectionForSearch('—'), equals(''));
    });
  });
}
