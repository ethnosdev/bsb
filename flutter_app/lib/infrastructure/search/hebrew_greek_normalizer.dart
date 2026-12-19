import 'package:bsb/infrastructure/search/search_models.dart';

/// Masoretic sof pasuk (`׃` U+05C3) and everything following it (e.g. `׃פ`,
/// `׃ס`, `׃׆ס`, `׃׆`).
final RegExp _sofPasukSuffixRegex = RegExp(r'׃.*$');

/// Trailing space + Masoretic paragraph marker (petuchah/setumah), e.g.
/// `יִשְׂרָאֵֽ֑ל פ`.
final RegExp _trailingParagraphMarkerRegex = RegExp(r'\s+[פס]$');

/// Combining diacritical marks (NFD OS keyboards), Hebrew marks/cantillation/
/// niqqud/maqaf/paseq/sin-shin dots/geresh/gershayim, ZWJ/ZWNJ, and Greek
/// editorial punctuation (`¦`, `‿`, `’`, `'`, `᾽`, `·`, `;`).
final RegExp _stripMarksRegex = RegExp(
  "[\u0300-\u036F\u0591-\u05C7\u05F3-\u05F4\u200C-\u200D¦‿\u2019'\u1FBD\u00B7\u037E]",
);

/// Whitespace splitter for multi-word queries.
final RegExp _whitespaceRegex = RegExp(r'\s+');

/// Script detection patterns.
final RegExp _hebrewDetectRegex = RegExp(r'[\u0590-\u05FF]');
final RegExp _greekDetectRegex = RegExp(r'[\u0370-\u03FF\u1F00-\u1FFF]');

/// Exhaustive precomposed Greek accented/breathing/iota-subscript characters
/// across Greek & Coptic (U+0370..U+03FF) and Greek Extended (U+1F00..U+1FFF),
/// grouped by lowercase base Greek letter. Pure Dart (no external NFD dependency).
///
/// Reused from `database_builder/lib/src/lexicon/lexicon_normalizer.dart`.
const Map<String, String> _greekDiacriticGroups = {
  'α': 'ΆάἀἁἂἃἄἅἆἇἈἉἊἋἌἍἎἏὰάᾀᾁᾂᾃᾄᾅᾆᾇᾈᾉᾊᾋᾌᾍᾎᾏᾰᾱᾲᾳᾴᾶᾷᾸᾹᾺΆᾼ',
  'ε': 'ΈέἐἑἒἓἔἕἘἙἚἛἜἝὲέῈΈ',
  'η': 'ΉήἠἡἢἣἤἥἦἧἨἩἪἫἬἭἮἯὴήᾐᾑᾒᾓᾔᾕᾖᾗᾘᾙᾚᾛᾜᾝᾞᾟῂῃῄῆῇῊΉῌ',
  'ι': 'ΊΐΪίϊἰἱἲἳἴἵἶἷἸἹἺἻἼἽἾἿὶίιῐῑῒΐῖῗῘῙῚΊ',
  'ο': 'ΌόὀὁὂὃὄὅὈὉὊὋὌὍὸόῸΌ',
  'ρ': 'ῤῥῬ',
  'υ': 'ΎΫΰϋύὐὑὒὓὔὕὖὗὙὛὝὟὺύῠῡῢΰῦῧῨῩῪΎ',
  'ω': 'ΏώὠὡὢὣὤὥὦὧὨὩὪὫὬὭὮὯὼώᾠᾡᾢᾣᾤᾥᾦᾧᾨᾩᾪᾫᾬᾭᾮᾯῲῳῴῶῷῺΏῼ',
};

final Map<int, int> _greekRuneToBase = _buildGreekRuneToBaseMap();

Map<int, int> _buildGreekRuneToBaseMap() {
  final map = <int, int>{};
  for (final entry in _greekDiacriticGroups.entries) {
    final baseRune = entry.key.runes.first;
    for (final rune in entry.value.runes) {
      map[rune] = baseRune;
    }
  }
  return map;
}

const Map<int, int> _finalToRegularRune = {
  // Hebrew
  0x05DA: 0x05DB, // ך -> כ
  0x05DD: 0x05DE, // ם -> מ
  0x05DF: 0x05E0, // ן -> נ
  0x05E3: 0x05E4, // ף -> פ
  0x05E5: 0x05E6, // ץ -> צ
  // Greek
  0x03C2: 0x03C3, // ς -> σ
};

/// Normalizes a single Hebrew/Aramaic or Greek word token for search and
/// indexing.
///
/// Steps:
/// 1. Strips Masoretic sof pasuk suffixes (`׃.*$`) and trailing space-separated
///    paragraph markers (`\s+[פס]$`).
/// 2. Strips combining diacritics (`U+0300–U+036F`), Hebrew marks/punctuation,
///    ZWJ/ZWNJ, and Greek editorial punctuation (`¦`, `‿`, `’`, `'`, `᾽`, `·`, `;`).
/// 3. Maps precomposed Greek accented/breathing/iota-subscript runes to
///    lowercase base `α–ω` and lowercases remaining Greek capitals `Α–Ω`.
/// 4. Keeps only Hebrew letters (`\u05D0-\u05EA`) and lowercase Greek letters
///    (`\u03B1-\u03C9`).
/// 5. Folds final forms (`ךםןףץς` → `כמנפצσ`).
String normalizeHebrewGreekToken(String input) {
  if (input.isEmpty) return '';

  var cleaned = input.trim();
  if (cleaned.isEmpty) return '';

  cleaned = cleaned.replaceAll(_sofPasukSuffixRegex, '');
  cleaned = cleaned.replaceAll(_trailingParagraphMarkerRegex, '');
  cleaned = cleaned.replaceAll(_stripMarksRegex, '');

  final buffer = StringBuffer();
  for (final rawRune in cleaned.runes) {
    int rune = _greekRuneToBase[rawRune] ?? rawRune;

    // Lowercase remaining Greek capitals Α–Ω (U+0391–U+03A9, excluding U+03A2).
    if (rune >= 0x0391 && rune <= 0x03A9 && rune != 0x03A2) {
      rune += 0x20;
    }

    // Fold Hebrew final forms and Greek final sigma.
    rune = _finalToRegularRune[rune] ?? rune;

    // Keep only Hebrew base consonants and lowercase Greek base letters.
    final isHebrewLetter = rune >= 0x05D0 && rune <= 0x05EA;
    final isGreekLetter = rune >= 0x03B1 && rune <= 0x03C9;
    if (isHebrewLetter || isGreekLetter) {
      buffer.writeCharCode(rune);
    }
  }
  return buffer.toString();
}

/// Extracts all normalized index terms for a raw word from BSB's `original`
/// table.
///
/// For normal words, returns `[normalized]` (or empty if nothing remains).
/// For Greek tokens containing broken bar `¦` (`U+00A6`), returns deduplicated
/// `[joined, ...splitParts]` so both compound queries (e.g. `οτι`, `αρμαγεδων`)
/// and split-part queries (e.g. `αγαθον`, `ποιησαι`) match.
List<String> extractOriginalIndexTerms(String rawWord) {
  if (rawWord.isEmpty) return const [];

  if (!rawWord.contains('¦')) {
    final norm = normalizeHebrewGreekToken(rawWord);
    return norm.isEmpty ? const [] : [norm];
  }

  final terms = <String>{};
  final joined = normalizeHebrewGreekToken(rawWord);
  if (joined.isNotEmpty) {
    terms.add(joined);
  }
  for (final part in rawWord.split('¦')) {
    final normPart = normalizeHebrewGreekToken(part);
    if (normPart.isNotEmpty) {
      terms.add(normPart);
    }
  }
  return terms.toList(growable: false);
}

/// Normalizes a multi-word Hebrew/Aramaic or Greek query string into unique
/// search tokens, preserving order.
List<String> normalizeHebrewGreekQuery(String query) {
  if (query.trim().isEmpty) return const [];
  final seen = <String>{};
  for (final part in query.trim().split(_whitespaceRegex)) {
    final norm = normalizeHebrewGreekToken(part);
    if (norm.isNotEmpty) {
      seen.add(norm);
    }
  }
  return seen.toList(growable: false);
}

/// Automatically corrects the use of final-form letters for both Hebrew and
/// Greek within a string.
///
/// Ported from GBT's `database_builder/lib/src/hebrew_greek/normalization.dart`:
/// 1. A final-form letter (`ך`, `ם`, `ן`, `ף`, `ץ`, `ς`) found in the middle
///    of a word is converted back to its regular form.
/// 2. A regular-form letter with a final version (`כ`, `מ`, `נ`, `פ`, `צ`, `σ`,
///    `Σ`) found at the end of a multi-letter word is converted to its final
///    form.
///
/// Single-letter words remain in their regular form.
String fixFinalForms(String text) {
  const Map<String, String> regularToFinal = {
    // Hebrew
    'כ': 'ך',
    'מ': 'ם',
    'נ': 'ן',
    'פ': 'ף',
    'צ': 'ץ',
    // Greek
    'σ': 'ς',
    'Σ': 'ς',
  };

  const Map<String, String> finalToRegular = {
    // Hebrew
    'ך': 'כ',
    'ם': 'מ',
    'ן': 'נ',
    'ף': 'פ',
    'ץ': 'צ',
    // Greek
    'ς': 'σ',
  };

  const hebrewFinalCapable = '[כמנפצ]';
  const hebrewFinal = '[ךםןףץ]';
  const greekFinalCapable = '[σΣ]';
  const greekFinal = 'ς';

  const hebrewLetter = r'[\u05D0-\u05EA]';
  const greekLetter = r'[\u0391-\u03C9]';

  // Step 1: Fix final letters in the middle of a word.
  final fixIncorrectFinalsRegex = RegExp(
    '($hebrewFinal)(?=$hebrewLetter)|($greekFinal)(?=$greekLetter)',
    unicode: true,
  );
  var correctedText = text.replaceAllMapped(fixIncorrectFinalsRegex, (match) {
    final char = match.group(1) ?? match.group(2)!;
    return finalToRegular[char]!;
  });

  // Step 2: Convert regular letters at the end of multi-letter words to final.
  final createCorrectFinalsRegex = RegExp(
    '(?<=$hebrewLetter)($hebrewFinalCapable)(?!$hebrewLetter)|'
    '(?<=$greekLetter)($greekFinalCapable)(?!$greekLetter)',
    unicode: true,
  );
  correctedText = correctedText.replaceAllMapped(createCorrectFinalsRegex, (
    match,
  ) {
    final char = match.group(1) ?? match.group(2)!;
    return regularToFinal[char]!;
  });

  return correctedText;
}

/// Detects the search mode for a query string based on its script codepoints.
SearchMode detectSearchMode(String text) {
  if (_hebrewDetectRegex.hasMatch(text)) {
    return SearchMode.hebrew;
  }
  if (_greekDetectRegex.hasMatch(text)) {
    return SearchMode.greek;
  }
  return SearchMode.english;
}

/// Returns the script partition id used in `original_vocab` for a normalized
/// token (`0` for Hebrew/Aramaic, `1` for Greek), or `null` if empty/unknown.
int? scriptIdForNormalized(String normalized) {
  if (normalized.isEmpty) return null;
  final rune = normalized.runes.first;
  if (rune >= 0x05D0 && rune <= 0x05EA) return 0;
  if (rune >= 0x03B1 && rune <= 0x03C9) return 1;
  return null;
}
