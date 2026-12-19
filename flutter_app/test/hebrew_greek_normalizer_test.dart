import 'package:bsb/infrastructure/search/hebrew_greek_normalizer.dart';
import 'package:bsb/infrastructure/search/search_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('normalizeHebrewGreekToken', () {
    test('strips Masoretic sof pasuk suffixes', () {
      expect(normalizeHebrewGreekToken('אֶחָֽד׃פ'), 'אחד');
      expect(normalizeHebrewGreekToken('הָאָֽרֶץ׃ס'), 'הארצ');
      expect(normalizeHebrewGreekToken('יִשְׂרָאֵֽל׃׆ס'), 'ישראל');
      expect(normalizeHebrewGreekToken('יִשְׂרָאֵֽל׃׆'), 'ישראל');
    });

    test('strips trailing space-separated paragraph markers', () {
      expect(normalizeHebrewGreekToken('יִשְׂרָאֵֽ֑ל פ'), 'ישראל');
      expect(normalizeHebrewGreekToken('אֶחָד ס'), 'אחד');
    });

    test('strips ZWJ inside vocalized Hebrew words', () {
      expect(normalizeHebrewGreekToken('אֱ\u200Dֽלֹהִ֗ים'), 'אלהימ');
    });

    test('strips trailing maqaf', () {
      expect(normalizeHebrewGreekToken('עַל־'), 'על');
    });

    test('folds Hebrew final forms', () {
      expect(normalizeHebrewGreekToken('ךםןףץ'), 'כמנפצ');
    });

    test('strips Greek editorial punctuation', () {
      expect(normalizeHebrewGreekToken('μή‿'), 'μη');
      expect(normalizeHebrewGreekToken('ἀπ᾽‿'), 'απ');
      expect(normalizeHebrewGreekToken('ἀλλ’'), 'αλλ');
      expect(normalizeHebrewGreekToken("ἀπ'"), 'απ');
      expect(normalizeHebrewGreekToken('λόγος·'), 'λογοσ');
      expect(normalizeHebrewGreekToken('τί;'), 'τι');
    });

    test('handles NFD-decomposed Greek input', () {
      expect(normalizeHebrewGreekToken('ε\u0301'), 'ε');
      expect(normalizeHebrewGreekToken('α\u0313\u0301'), 'α');
      expect(normalizeHebrewGreekToken('λo\u0301γος'), 'λγοσ'); // Latin o stripped
      expect(normalizeHebrewGreekToken('λο\u0301γος'), 'λογοσ');
    });

    test('lowercases Greek capitals and folds final sigma', () {
      expect(normalizeHebrewGreekToken('Λόγος'), 'λογοσ');
      expect(normalizeHebrewGreekToken('ΘΕΟΣ'), 'θεοσ');
      expect(normalizeHebrewGreekToken('Ὅτι'), 'οτι');
    });

    test('returns empty string for empty or punctuation-only input', () {
      expect(normalizeHebrewGreekToken(''), '');
      expect(normalizeHebrewGreekToken('   '), '');
      expect(normalizeHebrewGreekToken('׃פ'), '');
      expect(normalizeHebrewGreekToken('123!?'), '');
    });
  });

  group('extractOriginalIndexTerms', () {
    test('returns single normalized term for normal words', () {
      expect(extractOriginalIndexTerms('בְּרֵאשִׁית'), ['בראשית']);
      expect(extractOriginalIndexTerms('λόγος'), ['λογοσ']);
    });

    test('returns joined and split parts for Greek broken-bar tokens', () {
      expect(extractOriginalIndexTerms('ὅ¦τι'), ['οτι', 'ο', 'τι']);
      expect(extractOriginalIndexTerms('ἀγαθὸν¦ποιῆσαι'), [
        'αγαθονποιησαι',
        'αγαθον',
        'ποιησαι',
      ]);
      expect(extractOriginalIndexTerms('Ἁρ¦μαγεδών'), ['αρμαγεδων', 'αρ', 'μαγεδων']);
      expect(extractOriginalIndexTerms('μή¦γε'), ['μηγε', 'μη', 'γε']);
      expect(extractOriginalIndexTerms('Ἄρα¦Γε'), ['αραγε', 'αρα', 'γε']);
    });

    test('returns empty list when word normalizes to empty', () {
      expect(extractOriginalIndexTerms(''), isEmpty);
      expect(extractOriginalIndexTerms('׃'), isEmpty);
    });
  });

  group('normalizeHebrewGreekQuery', () {
    test('splits, normalizes, deduplicates, and preserves order', () {
      expect(normalizeHebrewGreekQuery('  אֱלֹהִים   את  אלהים  '), [
        'אלהימ',
        'את',
      ]);
      expect(normalizeHebrewGreekQuery('Λόγος   καὶ   λόγος'), ['λογοσ', 'και']);
    });
  });

  group('fixFinalForms', () {
    test('fixes Hebrew mid-word and end-of-word final forms', () {
      expect(fixFinalForms('שלמ'), 'שלם');
      expect(fixFinalForms('שלםה'), 'שלמה');
      expect(fixFinalForms('מ'), 'מ'); // single letter stays regular
      expect(fixFinalForms('ברכ את אלהימ'), 'ברך את אלהים');
    });

    test('fixes Greek mid-word and end-of-word final sigma', () {
      expect(fixFinalForms('λογοσ'), 'λογος');
      expect(fixFinalForms('λογοςα'), 'λογοσα');
      expect(fixFinalForms('σ'), 'σ'); // single letter stays regular
      expect(fixFinalForms('θεοσ και λογοσ'), 'θεος και λογος');
      expect(fixFinalForms('ΘΕΟΣ'), 'ΘΕΟς');
    });
  });

  group('detectSearchMode', () {
    test('detects Hebrew, Aramaic, Greek, and English', () {
      expect(detectSearchMode('אלהים'), SearchMode.hebrew);
      expect(detectSearchMode('שמיא'), SearchMode.hebrew);
      expect(detectSearchMode('λόγος'), SearchMode.greek);
      expect(detectSearchMode('αβγ'), SearchMode.greek);
      expect(detectSearchMode('faith'), SearchMode.english);
      expect(detectSearchMode(''), SearchMode.english);
    });
  });

  group('scriptIdForNormalized', () {
    test('returns 0 for Hebrew, 1 for Greek, null otherwise', () {
      expect(scriptIdForNormalized('אלהימ'), 0);
      expect(scriptIdForNormalized('λογοσ'), 1);
      expect(scriptIdForNormalized(''), isNull);
      expect(scriptIdForNormalized('faith'), isNull);
    });
  });
}
