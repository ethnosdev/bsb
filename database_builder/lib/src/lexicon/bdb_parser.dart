import 'dart:io';
import 'package:database_builder/src/language/language.dart';
import 'lexicon_record.dart';

class BdbParser {
  /// Verified curated Strong's supplements for high-frequency BDB entries whose
  /// upstream CSV Strong's column is empty or contains a typo.
  static const Map<String, List<int>> _supplementStrongsByBdbId = {
    'BDB5385': [5375], // נָשָׂא (655x) — verb: lift, carry, take
    'BDB7372': [4725], // מָקוֺם (401x) — noun: place (upstream sn_col empty)
    'BDB5777': [5668], // II. עָבוּר (49x) — on account of, sake (CSV typo H5666)
    'BDB548': [553],   // אָמֵץ (41x) — verb: be stout, strong, alert (CSV typo H533)
    'BDB3549': [4138], // מוֺלֶ֫דֶת (22x) — kindred, birth (CSV typo H4038)
    'BDB5555': [5503], // סָחַר (21x) — verb: go around, trade (CSV typo H5502)
    'BDB9973': [8133], // שְׁנָא (21x, Aramaic) — verb: change (CSV typo H8128)
    'BDB893': [887],   // בָּאַשׁ (18x) — verb: stink (CSV typo H807)
    'BDB4526': [4118], // I. מַהֵר (17x) — adj: hastening, speedy (CSV tagged H4116)
    'BDB9251': [8646], // תֶּ֫רַח (13x) — Terah (CSV typo H8648)
    'BDB2217': [8419], // תַּהְפֻּכָה (10x) — perversity (CSV typo H5419)
    'BDB5761': [5858], // II. עֵיבָל (8x) — Ebal (person, CSV typo H5658)
    'BDB5762': [5858], // III. עֵיבָל (8x) — Ebal (mountain, CSV typo H5658)
    'BDB3345': [2929], // טַלְמֹן (5x) — Talmon (CSV typo H2829)
    'BDB7299': [6919], // קָדַח (5x) — verb: kindle (CSV typo H6916)
    'BDB5782': [5687], // עָבוֺת (4x) — adj: interwoven foliage (CSV typo H5887)
    'BDB9677': [4756], // מָרֵא (4x, Aramaic) — lord (CSV typo H4576)
    'BDB1882': [1746], // II. דּוּמָה (3x) — Dumah (CSV tagged H1748)
    'BDB3864': [4195], // מוֺתָר (3x) — abundance (CSV typo H3195)
    'BDB6369': [6165], // עָרַג (3x) — verb: long for (CSV typo H6166)
    'BDB7623': [7083], // קֶ֫סֶת (3x) — inkhorn (CSV typo H7183)
    'BDB7614': [7119], // קַר (3x) — adj: cool (CSV typo H7179)
  };

  static List<LexiconRecord> parseFile(String filePath) {
    final file = File(filePath);
    final lines = file.readAsLinesSync();
    final records = <LexiconRecord>[];

    final lemmaRegex = RegExp(r'<(?:bdbheb|bdbarc)>([^<]+)</(?:bdbheb|bdbarc)>');
    final strongsRegex = RegExp(r'H(\d+)');

    for (int i = 1; i < lines.length; i++) {
      final line = lines[i];
      final cols = line.split('\t');
      if (cols.length < 3) continue;

      final snCol = cols[1];
      final html = cols[2];

      final isAramaic = html.contains('BIBLICAL ARAMAIC');
      final language = isAramaic ? Language.aramaic.id : Language.hebrew.id;

      // Extract Strong's numbers
      final strongsNumbers = <int>[];
      for (final match in strongsRegex.allMatches(snCol)) {
        final num = int.tryParse(match.group(1)!);
        if (num != null && !strongsNumbers.contains(num)) {
          strongsNumbers.add(num);
        }
      }

      final bdbId = cols[0].trim();
      final extras = _supplementStrongsByBdbId[bdbId];
      if (extras != null) {
        for (final sn in extras) {
          if (!strongsNumbers.contains(sn)) {
            strongsNumbers.add(sn);
          }
        }
      }

      // Extract lemma
      final lemmaMatch = lemmaRegex.firstMatch(html);
      final lemma = lemmaMatch != null ? lemmaMatch.group(1)!.trim() : '';

      final markdown = cleanHtmlToMarkdown(html);
      if (markdown.isEmpty) continue;

      if (strongsNumbers.isEmpty) {
        records.add(
          LexiconRecord(
            language: language,
            strongs: -1,
            lemma: lemma,
            content: markdown,
          ),
        );
      } else {
        for (final sn in strongsNumbers) {
          records.add(
            LexiconRecord(
              language: language,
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

  static String cleanHtmlToMarkdown(String html) {
    var text = html;

    // 1. Remove top headers and navigation boilerplate
    text = text.replaceAll(RegExp(r'<h1>.*?</h1>', dotAll: true), '');
    text = text.replaceAll(
      RegExp(r'<div class="navigation">.*?</div>', dotAll: true),
      '',
    );

    // 2. Remove placeholder tags and editorial flags
    text = text.replaceAll(RegExp(r'<placeholder\d+/>'), '');
    text = text.replaceAll(RegExp(r'<checkingNeeded\s*/?>'), '');
    text = text.replaceAll(RegExp(r'<wrongReferenceRemoved\s*/?>'), '');

    // 3. Convert <ref> to markdown links: [Text](ref:BBCCCVVV)
    final refRegex = RegExp(
      r'<ref\b[^>]*\bb="(\d+)"[^>]*\bcBegin="(\d+)"[^>]*\bvBegin="(\d+)"[^>]*>(.*?)</ref>',
      dotAll: true,
    );
    text = text.replaceAllMapped(refRegex, (m) {
      final b = int.parse(m.group(1)!);
      final c = int.parse(m.group(2)!);
      final v = int.parse(m.group(3)!);
      final inner = m.group(4)?.trim() ?? '';
      if (b < 1 || b > 66 || c < 1 || v < 0) {
        return inner;
      }
      final packed = b * 1000000 + c * 1000 + v;
      return '[$inner](ref:$packed)';
    });
    // Fallback for any remaining <ref> tags
    text = text.replaceAllMapped(
      RegExp(r'<ref\b[^>]*>(.*?)</ref>', dotAll: true),
      (m) => m.group(1) ?? '',
    );

    // 4. Handle <reflink>:
    // Hebrew words -> [word](lex:word)
    // Non-Hebrew (J, E, P, ᵐ5, etc.) -> plain text
    final hebRegex = RegExp(r'[\u0590-\u05FF]');
    text = text.replaceAllMapped(
      RegExp(r'<reflink\b[^>]*>(.*?)</reflink>', dotAll: true),
      (m) {
        final inner = m.group(1)?.trim() ?? '';
        if (hebRegex.hasMatch(inner)) {
          return '[$inner](lex:$inner)';
        }
        return inner;
      },
    );

    // 5. Unwrap <lookup> and <entry> tags
    text = text.replaceAllMapped(
      RegExp(r'<lookup\b[^>]*>(.*?)</lookup>', dotAll: true),
      (m) => m.group(1) ?? '',
    );
    text = text.replaceAllMapped(
      RegExp(r'<entry\b[^>]*>(.*?)</entry>', dotAll: true),
      (m) => m.group(1) ?? '',
    );

    // Replace space entities before sense matching (e.g. <br>\&emsp;\&emsp;<b>a.</b>)
    text = text.replaceAll(RegExp(r'\\?&(?:emsp|ensp|nbsp|thinsp);?'), ' ');

    // 6. Section headers for stems (Qal, Niphal, Piel, etc.)
    const stems = [
      r'Qal', r'Niph`al', r'Niph\.', r'Niphal',
      r'Pi`el', r'Pi\.', r'Piel', r'Pu`al', r'Pual',
      r'Hiph`il', r'Hiph\.', r'Hiphil', r'Hoph`al', r'Hophal',
      r'Hithpa`el', r'Hithp\.', r'Hithpael',
      r'Po`el', r'Po`al', r'Pilpel', r'Polpal', r'Hithpolel', r'Hithpalpel',
      r'Pe`al', r'Pa`el', r'Aph`el', r'Haph`el', r'Ithpe`el', r'Ithpa`al', r'Shaph`el',
    ];
    final stemRegex = RegExp(
      '(?:<div class="point">|\\.\\s*|—\\s*|\\n\\s*)<b>(${stems.join('|')})</b>\\s*(?:—\\s*)?',
    );
    text = text.replaceAllMapped(stemRegex, (m) {
      final stem = m.group(1)!.replaceAll('`', "'");
      return '\n\n### $stem\n\n';
    });

    // 7. Senses and sub-senses:
    // Numbered senses: 1., 2., 3. -> bullet points
    text = text.replaceAllMapped(
      RegExp(r'(?:<div class="point">|\n\s*|;\s*|<br\s*/?>\s*)<b>(\d+\.)</b>\s*'),
      (m) => '\n\n• **${m.group(1)}** ',
    );
    // Lettered sub-senses: a., b., c. -> indented bullets
    text = text.replaceAllMapped(
      RegExp(r'(?:<div class="point">|\n\s*|;\s*|<br\s*/?>\s*)<b>([a-z]\.)</b>\s*'),
      (m) => '\n   • **${m.group(1)}** ',
    );

    // Convert editorial remark blocks and section dividers cleanly to Markdown.
    // Strips the BDB double-asterisk marker `<b>**</b>` that previously became `******`.
    text = text.replaceAll(
      RegExp(r'<div class="remarks">\s*(?:<b>\*\*</b>\s*)?'),
      '\n\n> ',
    );
    text = text.replaceAll(
      RegExp(r'<div class="section">\s*'),
      '\n\n',
    );
    // Strip any standalone `<b>**</b>` markers outside remarks blocks.
    text = text.replaceAll(RegExp(r'<b>\*\*</b>'), '');
    // Remaining <div ...> and </div>
    text = text.replaceAll('<div class="point">', '\n\n• ');
    text = text.replaceAll(RegExp(r'<div\b[^>]*>'), '\n\n');
    text = text.replaceAll('</div>', '\n');

    // 8. Grammatical categories (Conjugations) onto new lines
    const conjugations = [
      'Perfect', 'Imperfect', 'Infinitive absolute', 'Infinitive construct',
      'Infinitive', 'Participle', 'Imperative', 'Cohortative', 'Jussive',
    ];
    final conjRegex = RegExp(
      '(?:;\\s*|—\\s*|\\.\\s*)<highlight>(${conjugations.join('|')})</highlight>',
    );
    text = text.replaceAllMapped(conjRegex, (m) => '\n\n- *${m.group(1)}*');

    // 9. Formatting tags
    // Unwrap nested <b>...</b> innermost-first so `<b><b>N.B.</b></b>` -> `**N.B.**`.
    final innerBoldRegex = RegExp(r'<b>((?:(?!<b>).)*?)</b>', dotAll: true);
    while (innerBoldRegex.hasMatch(text)) {
      text = text.replaceAllMapped(innerBoldRegex, (m) {
        final inner = m.group(1)!.trim();
        if (inner.isEmpty) return '';
        if (inner.startsWith('**') && inner.endsWith('**')) return inner;
        return '**$inner**';
      });
    }
    // Collapse any accidental `****` or `******` runs left by adjacent bolds.
    text = text.replaceAll(RegExp(r'\*{4,}'), '');
    text = text.replaceAllMapped(
      RegExp(r'<highlightword>(.*?)</highlightword>', dotAll: true),
      (m) => '**${m.group(1)}**',
    );
    text = text.replaceAllMapped(
      RegExp(r'<highlight>(.*?)</highlight>', dotAll: true),
      (m) => '*${m.group(1)}*',
    );
    text = text.replaceAllMapped(
      RegExp(r'<transliteration>(.*?)</transliteration>', dotAll: true),
      (m) => '*${m.group(1)}*',
    );

    // 10. Superscripts and subscripts (iterative for nested tags)
    final innerSupRegex = RegExp(r'<sup>((?:(?!<sup>).)*?)</sup>', dotAll: true);
    while (innerSupRegex.hasMatch(text)) {
      text = text.replaceAllMapped(innerSupRegex, (m) => '^${m.group(1)}');
    }
    final innerSubRegex = RegExp(r'<sub>((?:(?!<sub>).)*?)</sub>', dotAll: true);
    while (innerSubRegex.hasMatch(text)) {
      text = text.replaceAllMapped(innerSubRegex, (m) => '_${m.group(1)}');
    }

    // 11. Foreign tags and unneeded/orphaned tags
    text = text.replaceAll(
      RegExp(r'</?(?:bdbheb|bdbarc|grk|entry|big|u|b|sup|sub)>'),
      '',
    );

    // 12. Paragraphs and breaks
    text = text.replaceAll(RegExp(r'</?p>'), '\n\n');
    text = text.replaceAll(RegExp(r'<hr\s*/?>'), '\n\n---\n\n');
    text = text.replaceAll(RegExp(r'<br\s*/?>'), '\n');

    // 13. Semicolons followed by sub-definitions (e.g. ; *perish, be ruined...*) -> new indented bullet
    text = text.replaceAllMapped(
      RegExp(r';\s*(?:—\s*)?\*([a-z][^*]{3,40}\*)'),
      (m) => ';\n   - *${m.group(1)}',
    );

    // 14. HTML entities and space entities
    text = text
        .replaceAll(RegExp(r'\\?&(?:emsp|ensp|nbsp|thinsp);?'), ' ')
        .replaceAll(RegExp(r'\\&'), '&')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'");

    // 15. Whitespace cleanup and strip trailing horizontal rules (`---`)
    // left by BDB's end-of-entry `<hr>` tags.
    text = text.replaceAll(RegExp(r'[ \t]+'), ' ');
    text = text.replaceAll(RegExp(r' *\n *'), '\n');
    text = text.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    text = text.trim();
    while (text == '---' || text.endsWith('\n---')) {
      text = text.substring(0, text.length - 3).trimRight();
    }
    return text;
  }
}
