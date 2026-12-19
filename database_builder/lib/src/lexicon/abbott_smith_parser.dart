import 'dart:io';
import 'package:database_builder/src/book_id.dart';
import 'package:database_builder/src/language/language.dart';
import 'package:xml/xml.dart';
import 'lexicon_record.dart';

class AbbottSmithParser {
  /// Verified curated Strong's supplements for Abbott-Smith entries that are
  /// untagged or filed under a parent/cognate Strong's number.
  static const Map<String, List<int>> _supplementStrongsByEntryN = {
    'πρῶτος|G4413': [4412],     // πρῶτον (58x) — adverbial neuter of πρῶτος
    'ἅπτω|G681': [680],         // ἅπτομαι (35x) — middle of ἅπτω
    'πρότερος|G4387': [4386],   // πρότερον (11x) — adverbial neuter
    'ὕστερος|G5306': [5305],    // ὕστερον (11x) — adverbial neuter
    'μοιχαλίς|G3426': [3428],   // μοιχαλίς (7x) — XML tagged G3426
    'ἐνκακέω': [1573],          // ἐνκακέω (6x) — untagged in XML
    'ὅστις|G3748': [3755],      // ὅτου (5x) — genitive of ὅστις
    'συμβουλεύω|G4821': [4823], // συμβουλεύω (4x) — XML tagged G4821
    'τετρακόσιοι': [5071],      // τετρακόσιοι (4x) — untagged in XML
    'συμπόσιον|G4844': [4849],  // συμπόσιον (2x) — XML tagged G4844
    'ἐκτενής|G1618': [1617],    // ἐκτενέστερον (1x) — comparative
    'ἐλάχιστος|G1646': [1647],  // ἐλαχιστότερος (1x) — comparative
    'σπουδαίως|G4709': [4708],  // σπουδαιοτέρως (1x) — comparative
  };

  static final RegExp _gluedBookChapterVerseRegex = RegExp(
    r'^([1-3]?[A-Za-z]+)(\d+)[.:](\d+)$',
  );
  static final RegExp _fullBookChapterVerseRegex = RegExp(
    r'^([1-3]?[A-Za-z]+)\.(\d+)[.:](\d+)$',
  );
  static final RegExp _chapterOnlyRegex = RegExp(
    r'^([1-3]?[A-Za-z]+)\.(\d+)$',
  );

  /// Parses a canonical 66-book OSIS reference into a packed `BBCCCVVV`
  /// starting-verse integer, or returns `null` for deuterocanonical/Apocrypha
  /// or malformed references.
  ///
  /// Supports:
  /// - Standard OSIS (`Luke.1.5`)
  /// - Ranges (`Matt.26.26-Matt.26.28`, `Gen.4.4-10`) → packed start verse
  /// - Colon verse separators (`1Cor.10:2`, `Acts.9:31`)
  /// - `LXX:` prefixes (`LXX:Ps.30.4`)
  /// - Missing-dot 2-part forms (`Mark14.39`, `1Cor15.29`)
  /// - Chapter-only refs (`Gen.16`, `Dan.7`) → verse 1 of that chapter
  static int? parseCanonicalOsisToPackedStart(String osisRef) {
    var s = osisRef.trim();
    if (s.isEmpty) return null;
    if (s.startsWith('LXX:')) {
      s = s.substring(4).trim();
    }
    // Take the starting bound of any OSIS range (e.g. "Matt.26.26-Matt.26.28").
    final dashIdx = s.indexOf('-');
    final startPart = (dashIdx >= 0 ? s.substring(0, dashIdx) : s).trim();
    if (startPart.isEmpty) return null;

    int? bookId;
    int? chapter;
    int? verse;

    final fullMatch = _fullBookChapterVerseRegex.firstMatch(startPart);
    if (fullMatch != null) {
      bookId = _osisBookToId[fullMatch.group(1)!];
      chapter = int.tryParse(fullMatch.group(2)!);
      verse = int.tryParse(fullMatch.group(3)!);
    } else {
      final gluedMatch = _gluedBookChapterVerseRegex.firstMatch(startPart);
      if (gluedMatch != null) {
        bookId = _osisBookToId[gluedMatch.group(1)!];
        chapter = int.tryParse(gluedMatch.group(2)!);
        verse = int.tryParse(gluedMatch.group(3)!);
      } else {
        final chMatch = _chapterOnlyRegex.firstMatch(startPart);
        if (chMatch != null) {
          bookId = _osisBookToId[chMatch.group(1)!];
          chapter = int.tryParse(chMatch.group(2)!);
          verse = 1;
        }
      }
    }

    if (bookId == null || chapter == null || verse == null) return null;
    final maxChapter = bookIdToChapterCountMap[bookId];
    if (maxChapter == null || chapter < 1 || chapter > maxChapter || verse < 1) {
      return null;
    }
    return bookId * 1000000 + chapter * 1000 + verse;
  }

  static List<LexiconRecord> parseFile(String filePath) {
    final file = File(filePath);
    final document = XmlDocument.parse(file.readAsStringSync());

    final records = <LexiconRecord>[];
    final entries = document.findAllElements('entry');

    for (final entry in entries) {
      final nAttr = entry.getAttribute('n') ?? '';

      // Extract Strong's numbers (e.g. "ἀγαπάω|G25" or "ἅγιος|G40|G39")
      final strongsMatches = RegExp(r'G(\d+)').allMatches(nAttr);
      final strongsNumbers = <int>[];
      for (final match in strongsMatches) {
        final num = int.tryParse(match.group(1)!);
        if (num != null && !strongsNumbers.contains(num)) {
          strongsNumbers.add(num);
        }
      }

      final extras = _supplementStrongsByEntryN[nAttr];
      if (extras != null) {
        for (final sn in extras) {
          if (!strongsNumbers.contains(sn)) {
            strongsNumbers.add(sn);
          }
        }
      }

      // Extract lemma
      String lemma = '';
      if (nAttr.contains('|')) {
        lemma = nAttr.split('|')[0].trim();
      } else if (nAttr.isNotEmpty) {
        lemma = nAttr.trim();
      }

      if (lemma.isEmpty) {
        final orth = entry.findAllElements('orth').firstOrNull;
        if (orth != null && orth.innerText.trim().isNotEmpty) {
          lemma = orth.innerText.trim();
        } else {
          final formLemma = entry
              .findAllElements('form')
              .where((e) => e.getAttribute('type') == 'lemma')
              .firstOrNull;
          if (formLemma != null) {
            lemma = formLemma.innerText.trim();
          }
        }
      }

      final markdown = _renderEntryToMarkdown(entry).trim();
      if (markdown.isEmpty) continue;

      if (strongsNumbers.isEmpty) {
        // Untagged lemma (e.g. root/variant not directly in NT text)
        records.add(
          LexiconRecord(
            language: Language.greek.id,
            strongs: -1,
            lemma: lemma,
            content: markdown,
          ),
        );
      } else {
        for (final sn in strongsNumbers) {
          records.add(
            LexiconRecord(
              language: Language.greek.id,
              strongs: sn,
              lemma: lemma,
              content: markdown,
            ),
          );
        }
      }
    }

    return records;
  }

  static String _renderEntryToMarkdown(XmlElement entry) {
    final buffer = StringBuffer();

    for (final node in entry.children) {
      if (node is XmlElement) {
        _renderElement(node, buffer);
      } else if (node is XmlText) {
        buffer.write(node.value);
      }
    }

    // Clean up excessive blank lines and spacing
    var text = buffer.toString();
    text = text.replaceAll(RegExp(r'[ \t]+'), ' ');
    text = text.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return text.trim();
  }

  static void _renderElement(XmlElement element, StringBuffer buffer) {
    final name = element.name.local;

    switch (name) {
      case 'note':
        // Skip occurrence counts notes
        if (element.getAttribute('type') == 'occurrencesNT') {
          return;
        }
        _renderChildren(element, buffer);

      case 'form':
        _renderChildren(element, buffer);
        buffer.write(' ');

      case 'orth':
        final text = element.innerText.trim();
        if (text.isNotEmpty) {
          buffer.write('**$text** ');
        }

      case 'gloss':
      case 'emph':
        final text = element.innerText.trim();
        if (text.isNotEmpty) {
          buffer.write('*$text*');
        }

      case 'sense':
        final n = element.getAttribute('n');
        buffer.writeln();
        if (n != null && n.isNotEmpty) {
          buffer.write('\n• **$n** ');
        } else {
          buffer.write('\n');
        }
        _renderChildren(element, buffer);

      case 'seg':
        if (element.getAttribute('type') == 'septuagint') {
          buffer.write('\n\n*LXX:* ');
          _renderChildren(element, buffer);
        } else {
          _renderChildren(element, buffer);
        }

      case 're':
        buffer.write('\n\n');
        _renderChildren(element, buffer);

      case 'etym':
        buffer.write('\n\n*Etymology:* ');
        _renderChildren(element, buffer);

      case 'ref':
        final osisRef = element.getAttribute('osisRef') ??
            element.getAttribute('osirisRef') ??
            element.getAttribute('OsirisRef') ??
            element.getAttribute('osirsRef') ??
            element.getAttribute('osisref');
        final target = element.getAttribute('target');
        final innerBuffer = StringBuffer();
        _renderChildren(element, innerBuffer);
        final innerText = innerBuffer.toString().trim();
        if (innerText.isEmpty) return;

        if (osisRef != null) {
          final packed = parseCanonicalOsisToPackedStart(osisRef);
          if (packed != null) {
            buffer.write('[$innerText](ref:$packed)');
          } else {
            // Deuterocanonical/Apocrypha (Sir, Wis, 1-4Macc, Tob, Jdt, 1Esd, ...)
            // or malformed OSIS refs render as plain text instead of dead links.
            buffer.write(innerText);
          }
          return;
        }

        if (target != null) {
          final cleanTarget = target.replaceAll('#', '').trim();
          buffer.write('[$innerText](lex:$cleanTarget)');
          return;
        }

        buffer.write(innerText);

      default:
        _renderChildren(element, buffer);
    }
  }

  static const Map<String, int> _osisBookToId = {
    'Gen': 1,
    'Exod': 2,
    'Lev': 3,
    'Num': 4,
    'Deut': 5,
    'Josh': 6,
    'Judg': 7,
    'Ruth': 8,
    '1Sam': 9,
    '2Sam': 10,
    '1Kgs': 11,
    '1Ki': 11,
    '2Kgs': 12,
    '2King': 12,
    '1Chr': 13,
    '2Chr': 14,
    'Ezra': 15,
    'Neh': 16,
    'Esth': 17,
    'Job': 18,
    'Ps': 19,
    'Psa': 19,
    'Prov': 20,
    'Eccl': 21,
    'Song': 22,
    'Isa': 23,
    'Jer': 24,
    'Lam': 25,
    'Ezek': 26,
    'Exek': 26,
    'Dan': 27,
    'DAn': 27,
    'Hos': 28,
    'Joel': 29,
    'Amos': 30,
    'Am': 30,
    'Obad': 31,
    'Jonah': 32,
    'Jon': 32,
    'Mic': 33,
    'Nah': 34,
    'Hab': 35,
    'Zeph': 36,
    'Hag': 37,
    'Zech': 38,
    'Mal': 39,
    'Matt': 40,
    'Mat': 40,
    'Mark': 41,
    'Mar': 41,
    'Luke': 42,
    'John': 43,
    'Acts': 44,
    'Act': 44,
    'Rom': 45,
    '1Cor': 46,
    '2Cor': 47,
    'Gal': 48,
    'Eph': 49,
    'Emph': 49,
    'Phil': 50,
    'Phi': 50,
    'Col': 51,
    '1Thess': 52,
    '2Thess': 53,
    '1Tim': 54,
    '2Tim': 55,
    '2Ti': 55,
    'Titus': 56,
    'Phlm': 57,
    'Heb': 58,
    'Jas': 59,
    'Jam': 59,
    '1Pet': 60,
    '2Pet': 61,
    '1John': 62,
    '2John': 63,
    '3John': 64,
    'Jude': 65,
    'Rev': 66,
    'REv': 66,
  };

  static void _renderChildren(XmlElement element, StringBuffer buffer) {
    for (final node in element.children) {
      if (node is XmlElement) {
        _renderElement(node, buffer);
      } else if (node is XmlText) {
        buffer.write(node.value);
      }
    }
  }
}
