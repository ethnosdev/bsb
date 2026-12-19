import 'dart:io';

import 'package:database_builder/database_builder.dart';
import 'package:database_builder/src/lexicon/abbott_smith_parser.dart';
import 'package:database_builder/src/lexicon/bdb_parser.dart';
import 'package:test/test.dart';

void main() {
  group('BDB parser hygiene & Strong\'s supplements', () {
    test('cleanHtmlToMarkdown leaves zero raw HTML tags, entities, or bad ref book IDs across full corpus', () {
      final lines = File(
        'lexicon/unabridged-BDB-Hebrew-lexicon.csv',
      ).readAsLinesSync();
      expect(lines.length, greaterThan(10000));

      final badArtifactRegex = RegExp(
        r'onclick|reflink|<ref\b|<lookup\b|placeholder\d|<checkingNeeded|<wrongReferenceRemoved|&emsp|&ensp|&nbsp|&thinsp|\\&',
      );
      final badTagRegex = RegExp(r'<div\b|</div|<b>|</b>|<sup>|</sup>|<sub>|</sub>|\*{4,}');
      final refLinkRegex = RegExp(r'\]\(ref:(\d+)\)');

      for (int i = 1; i < lines.length; i++) {
        final cols = lines[i].split('\t');
        if (cols.length < 3) continue;
        final bdbId = cols[0];
        final md = BdbParser.cleanHtmlToMarkdown(cols[2]);

        expect(
          badArtifactRegex.hasMatch(md),
          isFalse,
          reason: '$bdbId has unstripped BDB artifact: ${badArtifactRegex.stringMatch(md)}',
        );
        expect(
          badTagRegex.hasMatch(md),
          isFalse,
          reason: '$bdbId has raw HTML tag or **** artifact: ${badTagRegex.stringMatch(md)}',
        );
        expect(
          md == '---' || md.endsWith('\n---'),
          isFalse,
          reason: '$bdbId ends with a trailing horizontal rule (---)',
        );

        for (final m in refLinkRegex.allMatches(md)) {
          final packed = int.parse(m.group(1)!);
          final bookId = packed ~/ 1000000;
          expect(
            bookId,
            inInclusiveRange(1, 66),
            reason: '$bdbId emitted non-canonical bookId=$bookId in ref:$packed',
          );
        }
      }
    });

    test('curated Strong\'s supplements recover missing high-frequency BDB entries', () {
      final records = BdbParser.parseFile(
        'lexicon/unabridged-BDB-Hebrew-lexicon.csv',
      );
      final byKey = <(int, int), int>{};
      for (final r in records) {
        final key = (r.language, r.strongs);
        byKey[key] = (byKey[key] ?? 0) + 1;
      }

      for (final sn in [
        5375, // נָשָׂא
        4725, // מָקוֺם
        5668,
        553,
        4138,
        5503,
        887,
        4118,
        8646,
        8419,
        5858,
      ]) {
        expect(
          byKey[(Language.hebrew.id, sn)],
          isNotNull,
          reason: 'Missing supplemented Hebrew Strong\'s H$sn',
        );
      }

      for (final sn in [8133, 4756]) {
        expect(
          byKey[(Language.aramaic.id, sn)],
          isNotNull,
          reason: 'Missing supplemented Aramaic Strong\'s H$sn',
        );
      }
    });
  });

  group('Abbott-Smith OSIS parser & Strong\'s supplements', () {
    test('parseCanonicalOsisToPackedStart handles canonical, ranges, colons, LXX, glued, chapter-only, and Apocrypha', () {
      expect(
        AbbottSmithParser.parseCanonicalOsisToPackedStart('Matt.26.26-Matt.26.28'),
        equals(40026026),
      );
      expect(
        AbbottSmithParser.parseCanonicalOsisToPackedStart('1Cor.10:2'),
        equals(46010002),
      );
      expect(
        AbbottSmithParser.parseCanonicalOsisToPackedStart('LXX:Ps.30.4'),
        equals(19030004),
      );
      expect(
        AbbottSmithParser.parseCanonicalOsisToPackedStart('Mark14.39'),
        equals(41014039),
      );
      expect(
        AbbottSmithParser.parseCanonicalOsisToPackedStart('1Cor15.29'),
        equals(46015029),
      );
      expect(
        AbbottSmithParser.parseCanonicalOsisToPackedStart('Emph.3.16'),
        equals(49003016),
      );
      expect(
        AbbottSmithParser.parseCanonicalOsisToPackedStart('Gen.16'),
        equals(1016001),
      );

      for (final bad in [
        'Sir.42.14',
        '2Macc.7.20',
        'Wis.5.22',
        'Tob.12.13',
        '2.1',
        '9.18',
      ]) {
        expect(
          AbbottSmithParser.parseCanonicalOsisToPackedStart(bad),
          isNull,
          reason: 'Expected null for non-canonical/malformed ref: $bad',
        );
      }
    });

    test('full Abbott-Smith parse has zero non-numeric ref: links and includes curated Strong\'s', () {
      final records = AbbottSmithParser.parseFile(
        'lexicon/abbott-smith.tei.xml',
      );
      final brokenRefRegex = RegExp(r'\]\(ref:(?!\d+\))');
      final greekStrongs = <int>{};

      for (final r in records) {
        greekStrongs.add(r.strongs);
        expect(
          brokenRefRegex.hasMatch(r.content),
          isFalse,
          reason: 'Entry ${r.lemma} (G${r.strongs}) has non-numeric ref: link',
        );
      }

      for (final sn in [4412, 680, 4386, 5305, 3428, 1573, 3755, 4823, 5071]) {
        expect(
          greekStrongs.contains(sn),
          isTrue,
          reason: 'Missing supplemented Greek Strong\'s G$sn',
        );
      }
    });
  });

  group('normalizeLexiconLemma', () {
    test('normalizes Hebrew pointed, unpointed, and control chars', () {
      expect(
        normalizeLexiconLemma('אֵל', Language.hebrew.id),
        equals(normalizeLexiconLemma('אל', Language.hebrew.id)),
      );
      expect(
        normalizeLexiconLemma('בַּעֲבוּר', Language.hebrew.id),
        equals(normalizeLexiconLemma('בעבור', Language.hebrew.id)),
      );
      expect(
        normalizeLexiconLemma('יֶ\x98שֶׁבְאָב', Language.hebrew.id),
        equals('ישבאב'),
      );
    });

    test('normalizes Greek polytonic accents, hyphens, and apostrophes', () {
      expect(
        normalizeLexiconLemma('ἀγαπάω', Language.greek.id),
        equals('αγαπαω'),
      );
      expect(
        normalizeLexiconLemma('συμ-βουλεύω', Language.greek.id),
        equals('συμβουλευω'),
      );
      expect(
        normalizeLexiconLemma('Ἅγαρ', Language.greek.id),
        equals('αγαρ'),
      );
    });
  });
}
