import 'package:bsb/infrastructure/reference.dart';
import 'package:bsb/ui/playlists/widgets/passage_trim_helper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scripture/usfm_core.dart';

void main() {
  group('Passage Trim Helper Tests', () {
    final sampleLines = [
      UsfmLine(
        bookChapterVerse: 43003016, // John 3:16
        text: r'\wj For God so loved the world that He gave His one and only\f + \ft footnote\f* Son,\wj*',
        format: ParagraphFormat.p,
      ),
      UsfmLine(
        bookChapterVerse: 43003017, // John 3:17
        text: r'\wj For God did not send His Son into the world to condemn the world,\wj*',
        format: ParagraphFormat.p,
      ),
      UsfmLine(
        bookChapterVerse: 43003018, // John 3:18
        text: r'\wj Whoever believes in Him is not condemned,\wj*',
        format: ParagraphFormat.p,
      ),
    ];

    test('extractWordsFromLines extracts words with matching packed IDs', () {
      final words = extractWordsFromLines(sampleLines);
      expect(words.isNotEmpty, isTrue);
      // Verse 16
      expect(words.first.word, 'For');
      expect(words.first.wordId, 43003016000);
      expect(words[1].word, 'God');
      expect(words[1].wordId, 43003016001);
      // Verse 17
      final v17Words = words.where((w) => w.verse == 17).toList();
      expect(v17Words.first.word, 'For');
      expect(v17Words.first.wordId, 43003017000);
    });

    test('computeAdjustedReference keeps original reference when verses are partially trimmed', () {
      final allWords = extractWordsFromLines(sampleLines);
      final origRef = Reference(
        bookId: 43,
        chapter: 3,
        verse: 16,
        endVerse: 18,
      );

      // Trim words 2..end in verse 16 (verse 16 still partially included)
      final startWordId = 43003016002;
      final endWordId = 43003018005;

      final adjusted = computeAdjustedReference(
        originalReference: origRef,
        startWordId: startWordId,
        endWordId: endWordId,
        allWords: allWords,
      );

      expect(adjusted.toString(), 'John 3:16–18');
    });

    test('computeAdjustedReference adjusts start verse when entire verse 16 is trimmed away', () {
      final allWords = extractWordsFromLines(sampleLines);
      final origRef = Reference(
        bookId: 43,
        chapter: 3,
        verse: 16,
        endVerse: 18,
      );

      // Trim start into verse 17
      final startWordId = 43003017001; // "God" in verse 17
      final endWordId = 43003018005;

      final adjusted = computeAdjustedReference(
        originalReference: origRef,
        startWordId: startWordId,
        endWordId: endWordId,
        allWords: allWords,
      );

      expect(adjusted.toString(), 'John 3:17–18');
    });

    test('computeAdjustedReference adjusts end verse when entire verse 18 is trimmed away', () {
      final allWords = extractWordsFromLines(sampleLines);
      final origRef = Reference(
        bookId: 43,
        chapter: 3,
        verse: 16,
        endVerse: 18,
      );

      // End in verse 17
      final startWordId = 43003016000;
      final endWordId = 43003017005;

      final adjusted = computeAdjustedReference(
        originalReference: origRef,
        startWordId: startWordId,
        endWordId: endWordId,
        allWords: allWords,
      );

      expect(adjusted.toString(), 'John 3:16–17');
    });

    test('trimPassageLines suppresses verse number when first word of verse is trimmed', () {
      // Trim verse 16 from word index 1 ("God"), omitting word index 0 ("For")
      final trimmed = trimPassageLines(sampleLines, 43003016001, 43003017003);

      expect(trimmed.length, 2); // v16 and v17
      // Verse 16: verse is set to 0 so UsfmParser skips verse number
      expect(trimmed[0].verse, 0);
      expect(trimmed[0].text, startsWith(r'\wj God so loved'));
      expect(trimmed[0].text, endsWith(r'Son,\wj*'));

      // Verse 17: started at word 0, so verse is preserved as 17
      expect(trimmed[1].verse, 17);
      expect(trimmed[1].text, startsWith(r'\wj For God did'));
    });

    test('trimPassageLines preserves verse number when start is untrimmed (word index 0)', () {
      final trimmed = trimPassageLines(sampleLines, 43003016000, 43003016004);

      expect(trimmed.length, 1);
      expect(trimmed[0].verse, 16);
      expect(trimmed[0].text, r'\wj For God so loved the\wj*');
    });

    test(r'trimPassageLines preserves \add, nested \wj + \add, and multi-span verses', () {
      final lines = [
        UsfmLine(
          bookChapterVerse: 40005015,
          text:
              r'\wj Neither do \add people\add* light a lamp\wj* and \wj put \add it\add* under\wj* a \add basket,\add* no.',
          format: ParagraphFormat.p,
        ),
      ];

      final words = extractWordsFromLines(lines);
      expect(
        words.map((w) => w.word).toList(),
        equals([
          'Neither',
          'do',
          'people',
          'light',
          'a',
          'lamp',
          'and',
          'put',
          'it',
          'under',
          'a',
          'basket,',
          'no.',
        ]),
      );

      // Trim across both \wj spans and into \add basket,
      final trimmed = trimPassageLines(lines, 40005015002, 40005015011);
      expect(trimmed.length, equals(1));
      expect(
        trimmed.first.text,
        equals(r'\wj \add people\add* light a lamp\wj* and \wj put \add it\add* under\wj* a \add basket,\add*'),
      );
    });

    test(r'trimPassageLines closes \add* before \wj* and preserves punctuation attachment', () {
      final lines = [
        UsfmLine(
          bookChapterVerse: 9013001,
          text: r'\wj “\add Is\add* \add forty-\add*two \add years\add*,\wj* yes.',
          format: ParagraphFormat.p,
        ),
      ];

      final words = extractWordsFromLines(lines);
      expect(
        words.map((w) => w.word).toList(),
        equals(['“Is', 'forty-two', 'years,', 'yes.']),
      );

      // Slice inside "years" while both \wj and \add are open (or test closing \add* before \wj*)
      final linesOpen = [
        UsfmLine(
          bookChapterVerse: 9013001,
          text: r'\wj “\add Is\add* \add forty-\add*two \add many years\add*\wj*',
          format: ParagraphFormat.p,
        ),
      ];
      final trimmedOpen = trimPassageLines(linesOpen, 9013001001, 9013001002);
      expect(trimmedOpen.first.text, equals(r'\wj \add forty-\add*two \add many\add*\wj*'));
    });

    test(
      r'trimPassageLines attaches footnote-adjacent punctuation without stray space',
      () {
        final plainLines = [
          UsfmLine(
            bookChapterVerse: 41012011, // Mark 12:11
            text: r'in our eyes’\f + \fr 12:11 \ft Psalm 118:22–23\f*?”',
            format: ParagraphFormat.p,
          ),
        ];

        final plainWords = extractWordsFromLines(plainLines);
        expect(
          plainWords.map((w) => w.word).toList(),
          equals(['in', 'our', 'eyes’?”']),
        );

        final trimmedPlain = trimPassageLines(
          plainLines,
          41012011000,
          41012011002,
        );
        expect(trimmedPlain.single.text, equals('in our eyes’?”'));

        final wjLines = [
          UsfmLine(
            bookChapterVerse: 41012011,
            text: r'\wj in our eyes’\f + \fr 12:11 \ft Psalm 118:22–23\f*?”\wj*',
            format: ParagraphFormat.p,
          ),
        ];
        final trimmedWj = trimPassageLines(wjLines, 41012011000, 41012011002);
        expect(trimmedWj.single.text, equals(r'\wj in our eyes’?”\wj*'));

        final trimmedMidWj = trimPassageLines(
          wjLines,
          41012011002,
          41012011002,
        );
        expect(trimmedMidWj.single.text, equals(r'\wj eyes’?”\wj*'));
      },
    );

    test(
      r'trimPassageLines preserves nested \wj and \add flags across \wj boundaries',
      () {
        final lines = [
          UsfmLine(
            bookChapterVerse: 40005015,
            text: r'start \add before \wj inside\wj* after\add* end',
            format: ParagraphFormat.p,
          ),
        ];

        final originalWords = UsfmParser.parse(lines, showHeadings: false)
            .paragraphs
            .expand((p) => p.content)
            .whereType<UsfmWord>()
            .toList();

        // Trim from "before" (index 1) to "after" (index 3)
        final trimmed = trimPassageLines(lines, 40005015001, 40005015003);
        expect(trimmed.length, equals(1));

        final trimmedWords = UsfmParser.parse(trimmed, showHeadings: false)
            .paragraphs
            .expand((p) => p.content)
            .whereType<UsfmWord>()
            .toList();

        final expectedOriginals = originalWords.sublist(1, 4);
        expect(trimmedWords.length, equals(expectedOriginals.length));
        for (var i = 0; i < trimmedWords.length; i++) {
          final actual = trimmedWords[i];
          final expected = expectedOriginals[i];
          expect(actual.text, equals(expected.text));
          expect(actual.isWordsOfJesus, equals(expected.isWordsOfJesus));
          expect(actual.isAdded, equals(expected.isAdded));
        }
      },
    );

    test(
      'extractWordsFromLines word IDs match UsfmParser on stripped lines',
      () {
        final lines = [
          UsfmLine(
            bookChapterVerse: 41012011,
            text:
                r'in our eyes’\f + \fr 12:11 \ft Psalm 118:22–23\f*?” And they sought',
            format: ParagraphFormat.p,
          ),
        ];

        final stripped = stripFootnotesFromLines(lines);
        final parsedIds = UsfmParser.parse(stripped, showHeadings: false)
            .paragraphs
            .expand((p) => p.content)
            .whereType<UsfmWord>()
            .map((w) => w.id)
            .toList();
        final helperIds = extractWordsFromLines(lines)
            .map((w) => w.wordId)
            .toList();

        expect(helperIds, equals(parsedIds));
        expect(
          extractWordsFromLines(lines).map((w) => w.word).toList(),
          equals(['in', 'our', 'eyes’?”', 'And', 'they', 'sought']),
        );
      },
    );

    test('trimPassageLines strips trailing ParagraphFormat.b lines', () {
      final lines = [
        UsfmLine(
          bookChapterVerse: 19023001,
          text: 'The LORD is my shepherd',
          format: ParagraphFormat.q1,
        ),
        UsfmLine(
          bookChapterVerse: 19023001,
          text: '',
          format: ParagraphFormat.b,
        ),
      ];

      final trimmed = trimPassageLines(lines, 19023001000, 19023001004);
      expect(trimmed.length, equals(1));
      expect(trimmed.single.format, equals(ParagraphFormat.q1));
    });

    test('canonicalizeWordId maps unstripped word IDs to canonical IDs', () {
      final lines = [
        UsfmLine(
          bookChapterVerse: 41012011,
          text:
              r'in our eyes’\f + \fr 12:11 \ft Psalm 118:22–23\f*?” And they',
          format: ParagraphFormat.p,
        ),
      ];

      // Unstripped: 0='in', 1='our', 2='eyes’', 3='?”', 4='And', 5='they'
      // Stripped:   0='in', 1='our', 2='eyes’?”', 3='And', 4='they'
      expect(canonicalizeWordId(lines, 41012011000), equals(41012011000));
      expect(canonicalizeWordId(lines, 41012011002), equals(41012011002));
      expect(canonicalizeWordId(lines, 41012011003), equals(41012011002));
      expect(canonicalizeWordId(lines, 41012011004), equals(41012011003));
      expect(canonicalizeWordId(lines, 41012011005), equals(41012011004));
    });

    test(
      'buildRawToCanonicalWordIdMap maps multi-verse lines with footnotes in one pass',
      () {
        final lines = [
          UsfmLine(
            bookChapterVerse: 41012011,
            text:
                r'in our eyes’\f + \fr 12:11 \ft Psalm 118:22–23\f*?” And they',
            format: ParagraphFormat.p,
          ),
          UsfmLine(
            bookChapterVerse: 41012012,
            text: 'Then the leaders',
            format: ParagraphFormat.p,
          ),
        ];

        final map = buildRawToCanonicalWordIdMap(lines);
        // v11 raw: 0=in, 1=our, 2=eyes’, 3=?” (merged into 2), 4=And->3, 5=they->4
        expect(map[41012011000], equals(41012011000));
        expect(map[41012011002], equals(41012011002));
        expect(map[41012011003], equals(41012011002));
        expect(map[41012011004], equals(41012011003));
        expect(map[41012011005], equals(41012011004));
        // v12 raw: unchanged
        expect(map[41012012000], equals(41012012000));
        expect(map[41012012002], equals(41012012002));
      },
    );

    test(
      'preparePlaylistPassage preserves real shifted word IDs on single-verse mid-verse trim',
      () {
        final lines = [
          UsfmLine(
            bookChapterVerse: 40005015,
            text: r'\wj Neither do \add people\add* light a lamp\wj*',
            format: ParagraphFormat.p,
          ),
        ];

        // Trim from "do" (index 1) to "lamp" (index 5)
        final prepared = preparePlaylistPassage(lines, 40005015001, 40005015005);

        expect(prepared.showVerseNumbers, isFalse);
        expect(prepared.lines.single.verse, equals(15));

        // Verify UsfmParser assigns matching rendered word IDs
        final parsedIds = UsfmParser.parse(
          prepared.lines,
          showHeadings: false,
        )
            .paragraphs
            .expand((p) => p.content)
            .whereType<UsfmWord>()
            .map((w) => w.id)
            .toList();
        expect(
          parsedIds,
          equals([
            40005015000, // do
            40005015001, // people
            40005015002, // light
            40005015003, // a
            40005015004, // lamp
          ]),
        );

        // Raw highlight on "light a lamp" (indices 3..5) maps to rendered 2..4
        final mapped = mapRawRangeToRendered(prepared, 40005015003, 40005015005);
        expect(mapped, equals((startId: 40005015002, endId: 40005015004)));

        // Raw highlight on trimmed-out "Neither" (index 0) returns null
        expect(
          mapRawRangeToRendered(prepared, 40005015000, 40005015000),
          isNull,
        );

        // Highlight starting before trim ("Neither do people", 0..2) clamps to "do people" (rendered 0..1)
        expect(
          mapRawRangeToRendered(prepared, 40005015000, 40005015002),
          equals((startId: 40005015000, endId: 40005015001)),
        );
      },
    );

    test(
      'preparePlaylistPassage handles multi-verse mid-verse trim and clamps highlights to kept verses',
      () {
        // Trim verse 16 mid-verse ("God") through verse 17 word 3
        final prepared = preparePlaylistPassage(
          sampleLines,
          43003016001,
          43003017003,
        );

        expect(prepared.showVerseNumbers, isTrue);
        expect(prepared.lines.length, equals(2));
        expect(prepared.lines[0].verse, equals(0));
        expect(prepared.lines[1].verse, equals(17));

        // Highlight completely in verse 16 (verse==0) is skipped
        expect(
          mapRawRangeToRendered(prepared, 43003016001, 43003016004),
          isNull,
        );

        // Highlight spanning verse 16 into verse 17 clamps to verse 17
        expect(
          mapRawRangeToRendered(prepared, 43003016002, 43003017002),
          equals((startId: 43003017000, endId: 43003017002)),
        );

        // Highlight in verse 17 extending past endWordId clamps to endWordId
        expect(
          mapRawRangeToRendered(prepared, 43003017001, 43003017010),
          equals((startId: 43003017001, endId: 43003017003)),
        );
      },
    );

    test(
      'mapRawRangeToRendered and mapRawNoteToRenderedWordId handle footnote drift and note fallback',
      () {
        final lines = [
          UsfmLine(
            bookChapterVerse: 41012011,
            text:
                r'in our eyes’\f + \fr 12:11 \ft Psalm 118:22–23\f*?” And they sought',
            format: ParagraphFormat.p,
          ),
        ];

        final prepared = preparePlaylistPassage(lines, null, null);
        // Raw: 0=in, 1=our, 2=eyes’, 3=?” (->2), 4=And (->3), 5=they (->4), 6=sought (->5)
        expect(
          mapRawRangeToRendered(prepared, 41012011002, 41012011005),
          equals((startId: 41012011002, endId: 41012011004)),
        );
        expect(
          mapRawNoteToRenderedWordId(prepared, 41012011004, 41012011006),
          equals(41012011005),
        );

        // End-trimmed passage: note attached to whole verse (raw 0..6) anchors at last kept word
        final trimmed = preparePlaylistPassage(lines, 41012011000, 41012011003);
        expect(
          mapRawNoteToRenderedWordId(trimmed, 41012011000, 41012011006),
          equals(41012011003),
        );
      },
    );

    test(
      'stripFootnotesFromLines converts hidden headings between paragraphs to ParagraphFormat.b',
      () {
        final lines = [
          UsfmLine(
            bookChapterVerse: 3025000,
            text: 'Leading Heading',
            format: ParagraphFormat.s1,
          ),
          UsfmLine(
            bookChapterVerse: 3025034,
            text: 'Before heading.',
            format: ParagraphFormat.p,
          ),
          UsfmLine(
            bookChapterVerse: 3025034,
            text: 'Redemption of the Poor',
            format: ParagraphFormat.s1,
          ),
          UsfmLine(
            bookChapterVerse: 3025035,
            text: 'After heading.',
            format: ParagraphFormat.p,
          ),
          UsfmLine(
            bookChapterVerse: 3025035,
            text: '',
            format: ParagraphFormat.b,
          ),
          UsfmLine(
            bookChapterVerse: 3025035,
            text: 'Trailing Heading',
            format: ParagraphFormat.s1,
          ),
        ];

        final stripped = stripFootnotesFromLines(lines);
        expect(
          stripped.map((l) => l.format).toList(),
          equals([ParagraphFormat.p, ParagraphFormat.b, ParagraphFormat.p]),
        );
      },
    );
  });
}
