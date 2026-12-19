import 'package:database_builder/src/language/language.dart';

/// Hebrew/Aramaic marks to strip during lemma normalization:
/// - Cantillation & niqqud & meteg/rafe/paseq/maqaf/sin-shin dots: U+0591..U+05C7
/// - Geresh/gershayim: U+05F3, U+05F4
/// - ASCII hyphen, ZWJ/ZWNJ, C0/C1 control chars (e.g. U+0098 in BDB CSV), punctuation/brackets
final RegExp _hebrewStripRegex = RegExp(
  r'[\u0591-\u05C7\u05F3\u05F4\-\u200C\u200D\x00-\x1F\x7F-\x9F\[\]().,;:!?]',
);

/// Combining diacritical marks + Greek editorial symbols/hyphens/apostrophes.
final RegExp _greekStripRegex = RegExp(
  r"[\u0300-\u036F\-\u2010\u2019'\u1FBD\u2020*]",
);

final RegExp _multiWhitespaceRegex = RegExp(r'\s+');

/// Exhaustive precomposed Greek accented/breathing/iota-subscript characters
/// across Greek & Coptic (U+0370..U+03FF) and Greek Extended (U+1F00..U+1FFF),
/// grouped by lowercase base Greek letter. Pure Dart (no external NFD dependency).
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

final Map<String, String> _greekCharToBase = _buildGreekCharToBaseMap();

Map<String, String> _buildGreekCharToBaseMap() {
  final map = <String, String>{};
  for (final entry in _greekDiacriticGroups.entries) {
    final base = entry.key;
    for (final rune in entry.value.runes) {
      map[String.fromCharCode(rune)] = base;
    }
  }
  return map;
}

/// Normalizes a Hebrew, Aramaic, or Greek lexicon lemma into a canonical
/// diacritic-free lookup key stored in `lexicon_entry.lemma_norm`.
///
/// - For Hebrew (`0`) and Aramaic (`1`): strips niqqud, cantillation, meteg,
///   rafe, paseq, maqaf, hyphens, brackets/punctuation, and control characters,
///   collapsing internal whitespace.
/// - For Greek (`2`): strips combining diacritics, hyphens, apostrophes,
///   koronis, obelus (`†`), and asterisks; maps all precomposed polytonic and
///   monotonic accented Greek characters to lowercase unaccented base letters.
String normalizeLexiconLemma(String lemma, int language) {
  final trimmed = lemma.trim();
  if (trimmed.isEmpty) return '';

  if (language == Language.hebrew.id || language == Language.aramaic.id) {
    return trimmed
        .replaceAll(_hebrewStripRegex, '')
        .replaceAll(_multiWhitespaceRegex, ' ')
        .trim();
  }

  final stripped = trimmed.replaceAll(_greekStripRegex, '');
  final buffer = StringBuffer();
  for (final rune in stripped.runes) {
    final ch = String.fromCharCode(rune);
    final mapped = _greekCharToBase[ch];
    buffer.write(mapped ?? ch.toLowerCase());
  }
  return buffer.toString().replaceAll(_multiWhitespaceRegex, ' ').trim();
}
