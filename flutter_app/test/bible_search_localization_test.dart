import 'dart:io';

import 'package:bsb/infrastructure/bsb_text_localizer.dart';
import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/infrastructure/reference.dart';
import 'package:bsb/infrastructure/search/bible_search_service.dart';
import 'package:bsb/infrastructure/search/search_models.dart';
import 'package:bsb/infrastructure/search/search_query_parser.dart';
import 'package:bsb/infrastructure/verse_element.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  group('DatabaseHelper.buildFtsCandidateClauses & strict boundary matching', () {
    test('never emits parentheses and formats exact vs expanded clauses', () {
      expect(
        DatabaseHelper.buildFtsCandidateClauses(
          'favour',
          isExact: true,
          useBritishSpelling: true,
        ),
        equals(['favor']),
      );
      expect(
        DatabaseHelper.buildFtsCandidateClauses(
          'burnt',
          isExact: true,
          useBritishSpelling: true,
        ),
        equals(['burnt OR burned']),
      );
      expect(
        DatabaseHelper.buildFtsCandidateClauses(
          'in the',
          isExact: true,
          useBritishSpelling: true,
        ),
        equals(['"in the"*']),
      );
      expect(
        DatabaseHelper.buildFtsCandidateClauses(
          'in the ',
          isExact: true,
          useBritishSpelling: true,
        ),
        equals(['"in the"']),
      );
      expect(
        DatabaseHelper.buildFtsCandidateClauses(
          'burnt offering',
          isExact: true,
          useBritishSpelling: true,
        ),
        equals(['burnt OR burned', 'offering*']),
      );
      expect(
        DatabaseHelper.buildFtsCandidateClauses(
          'burnt offering ',
          isExact: true,
          useBritishSpelling: true,
        ),
        equals(['burnt OR burned', 'offering']),
      );
      expect(
        DatabaseHelper.buildFtsCandidateClauses(
          "King's favour ",
          isExact: true,
          useBritishSpelling: true,
        ),
        equals(['"king s"', 'favor']),
      );
      expect(
        DatabaseHelper.buildFtsCandidateClauses(
          "King's favour",
          isExact: true,
          useBritishSpelling: true,
        ),
        equals([
          '"king s"',
          'favour* OR favor* OR favorable* OR favorably* OR favored* OR favorite* OR favoritism* OR favors*',
        ]),
      );
      expect(
        DatabaseHelper.buildFtsCandidateClauses(
          '???',
          isExact: true,
          useBritishSpelling: true,
        ),
        isEmpty,
      );
      expect(
        DatabaseHelper.buildFtsCandidateClauses(
          '???',
          isExact: false,
          useBritishSpelling: true,
        ),
        isEmpty,
      );
      expect(
        DatabaseHelper.buildFtsCandidateClauses(
          'AND OR NOT NEAR',
          isExact: false,
          useBritishSpelling: true,
        ),
        equals(['and*', 'or*', 'not*', 'near*']),
      );

      for (final query in [
        'burnt offering',
        '"his favour" kingdom',
        'honou',
        "King's favour",
      ]) {
        final clauses = DatabaseHelper.buildFtsCandidateClauses(
          query,
          useBritishSpelling: true,
        );
        for (final clause in clauses) {
          expect(clause.contains('('), isFalse);
          expect(clause.contains(')'), isFalse);
        }
      }
    });

    test('buildFtsSubquery formats FTS5 explicit AND with parenthesized OR groups', () {
      final usBrokenUnbelief = DatabaseHelper.buildFtsSubquery(
        DatabaseHelper.buildFtsCandidateClauses('broken unbelief'),
      );
      expect(usBrokenUnbelief.sql, contains('SELECT rowid FROM verses_search WHERE verses_search MATCH ?'));
      expect(usBrokenUnbelief.sql.contains('INTERSECT'), isFalse);
      expect(usBrokenUnbelief.sql.contains('docid'), isFalse);
      expect(usBrokenUnbelief.args, equals(['broken* AND unbelief*']));

      final ukBrokenOff = DatabaseHelper.buildFtsSubquery(
        DatabaseHelper.buildFtsCandidateClauses(
          'broken off',
          useBritishSpelling: true,
        ),
      );
      expect(ukBrokenOff.sql, contains('SELECT rowid FROM verses_search WHERE verses_search MATCH ?'));
      expect(ukBrokenOff.sql.contains('INTERSECT'), isFalse);
      expect(ukBrokenOff.sql.contains('docid'), isFalse);
      expect(ukBrokenOff.args, equals(['broken* AND off*']));

      final ukBurntOffering = DatabaseHelper.buildFtsSubquery(
        DatabaseHelper.buildFtsCandidateClauses(
          'burnt offering',
          isExact: true,
          useBritishSpelling: true,
        ),
      );
      expect(ukBurntOffering.sql, contains('SELECT rowid FROM verses_search WHERE verses_search MATCH ?'));
      expect(ukBurntOffering.sql.contains('INTERSECT'), isFalse);
      expect(ukBurntOffering.sql.contains('docid'), isFalse);
      expect(ukBurntOffering.args, equals(['(burnt OR burned) AND offering*']));

      final exactInThe = DatabaseHelper.buildFtsSubquery(
        DatabaseHelper.buildFtsCandidateClauses(
          'in the',
          isExact: true,
        ),
      );
      expect(exactInThe.sql, contains('SELECT rowid FROM verses_search WHERE verses_search MATCH ?'));
      expect(exactInThe.sql.contains('INTERSECT'), isFalse);
      expect(exactInThe.sql.contains('docid'), isFalse);
      expect(exactInThe.args, equals(['"in the"*']));
    });

    test('strict exact boundary rejects substring matches and empty tokens', () {
      expect(
        BibleSearchService.matchesLocalizedText(
          'All this favour was shown.',
          'his favour',
          isExact: true,
        ),
        isFalse,
      );
      expect(
        BibleSearchService.computeMatchSpans(
          'All this favour was shown.',
          'his favour',
          isExact: true,
          strictExactBoundary: true,
        ),
        isEmpty,
      );
      expect(
        BibleSearchService.matchesLocalizedText(
          'All this favour was shown.',
          '"his favour"',
          isExact: false,
        ),
        isFalse,
      );
      expect(
        BibleSearchService.matchesLocalizedText(
          'He brought dishonour upon them.',
          'honou',
          isExact: false,
        ),
        isFalse,
      );
      expect(
        BibleSearchService.matchesLocalizedText(
          'To Him be honour and glory.',
          'honou',
          isExact: false,
        ),
        isTrue,
      );
      expect(
        BibleSearchService.matchesLocalizedText(
          'Any text',
          '???',
          isExact: true,
        ),
        isFalse,
      );
    });
  });

  group('SQLite FTS5 British English search & database localization', () {
    late Database db;
    late DatabaseHelper dbHelper;
    late BibleSearchService searchService;

    setUpAll(() async {
      final dbPath = '${Directory.current.path}/assets/database/database.db';
      db = await databaseFactoryFfi.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(readOnly: true),
      );
      dbHelper = DatabaseHelper()..setDatabaseForTesting(db);
      searchService = BibleSearchService(dbHelper: dbHelper);
    });

    tearDownAll(() async {
      await db.close();
    });

    setUp(() {
      dbHelper.setUseBritishSpelling(true);
    });

    test('localizes read methods and clears chapter words cache on toggle', () async {
      dbHelper.setUseBritishSpelling(false);
      // Genesis 6:8 (Noah found favor in the eyes of the LORD)
      final usVerse = await dbHelper.getVerseText(1006008);
      expect(usVerse, contains('favor'));
      await dbHelper.getChapterWords(1, 6);
      expect(dbHelper.chapterWordsCacheLength, greaterThan(0));

      dbHelper.setUseBritishSpelling(true);
      expect(dbHelper.chapterWordsCacheLength, equals(0));
      final ukVerse = await dbHelper.getVerseText(1006008);
      expect(ukVerse, contains('favour'));
      expect(ukVerse, isNot(contains('favor')));

      final chapterLines = await dbHelper.getChapter(1, 6);
      expect(
        chapterLines.any(
          (l) => l.bookChapterVerse == 1006008 && l.text.contains('favour'),
        ),
        isTrue,
      );

      final rangeLines = await dbHelper.getRange(
        Reference.fromVerseId(packedInt: 1006008),
      );
      expect(rangeLines.any((l) => l.text.contains('favour')), isTrue);

      final headings = await dbHelper.getSectionHeadings(1);
      expect(headings, isNotEmpty);

      final interlinear = await dbHelper.getOriginalLanguageData(
        Reference.fromVerseId(packedInt: 1006008),
      );
      final words = interlinear.whereType<OriginalWord>();
      expect(words.any((w) => w.englishGloss.contains('favour')), isTrue);
    });

    test('single 1:1 British query returns converted rows and excludes American', () async {
      final ukResults = await searchService.searchVerses(query: 'favour');
      expect(ukResults, isNotEmpty);
      final favourCompiled = CompiledSearchQuery.compile('favour');
      for (final result in ukResults) {
        expect(result.matchSpans, isEmpty);
        final spans = favourCompiled.computeSpans(result.text);
        expect(spans, isNotEmpty);
        final matched = spans
            .map((s) => result.text.substring(s.$1, s.$2).toLowerCase())
            .toList();
        expect(matched.every((m) => m.startsWith('favour')), isTrue);
      }

      // Opt-in eager span computation remains available when requested
      final eagerResults = await searchService.searchVerses(
        query: 'favour',
        includeMatchSpans: true,
        limit: 5,
      );
      expect(eagerResults.length, equals(5));
      expect(eagerResults.every((r) => r.matchSpans.isNotEmpty), isTrue);

      final judgementResults = await searchService.searchVerses(
        query: 'judgements',
      );
      expect(judgementResults, isNotEmpty);
      final judgementCompiled = CompiledSearchQuery.compile('judgements');
      expect(
        judgementResults.every(
          (r) =>
              r.matchSpans.isEmpty &&
              judgementCompiled.computeSpans(r.text).isNotEmpty,
        ),
        isTrue,
      );

      // Replaced American form is excluded when British mode is active
      final replacedAmericanResults = await searchService.searchVerses(
        query: 'favor',
      );
      expect(replacedAmericanResults, isEmpty);
    });

    test('collision queries return both canonical and converted rows via OR/INTERSECT', () async {
      final burntResults = await searchService.searchVerses(
        query: 'burnt',
        isExact: true,
      );
      // 265 canonical burnt + 157 burned -> burnt verses (count DISTINCT verses >= 350)
      expect(burntResults.length, greaterThan(350));

      final burntOfferingResults = await searchService.searchVerses(
        query: 'burnt offering',
        isExact: true,
      );
      expect(burntOfferingResults, isNotEmpty);
      expect(
        burntOfferingResults.every(
          (r) => r.text.toLowerCase().contains('burnt offering'),
        ),
        isTrue,
      );

      final burntOtBook1 = await searchService.searchVerses(
        query: 'burnt offering',
        scope: SearchScope.book,
        specificBookId: 1,
        isExact: true,
      );
      expect(burntOtBook1, isNotEmpty);
      expect(
        burntOtBook1.every((r) => r.reference.bookId == 1),
        isTrue,
      );

      final dweltResults = await searchService.searchVerses(
        query: 'dwelt',
        isExact: true,
      );
      // Must include Numbers 13:22 (4013022: canonical "dwelled") and canonical "dwelt"
      expect(
        dweltResults.any((r) => r.reference.packedVerse == 4013022),
        isTrue,
      );
      expect(
        dweltResults.length,
        greaterThanOrEqualTo(15),
      );
    });

    test('partial prefix queries return British-localized results', () async {
      final honouResults = await searchService.searchVerses(query: 'honou');
      expect(honouResults, isNotEmpty);
      final honouCompiled = CompiledSearchQuery.compile('honou');
      expect(
        honouResults.every(
          (r) =>
              r.matchSpans.isEmpty &&
              honouCompiled.computeSpans(r.text).isNotEmpty &&
              RegExp(r'\bhonou', caseSensitive: false).hasMatch(r.text),
        ),
        isTrue,
      );

      final enquiResults = await searchService.searchVerses(query: 'enqui');
      expect(enquiResults, isNotEmpty);
      final enquiCompiled = CompiledSearchQuery.compile('enqui');
      expect(
        enquiResults.every(
          (r) =>
              r.matchSpans.isEmpty &&
              enquiCompiled.computeSpans(r.text).isNotEmpty,
        ),
        isTrue,
      );
    });

    test('contextual disambiguation excludes false positives in search', () async {
      final storeyResults = await searchService.searchVerses(query: 'storey');
      final storeyRefs = storeyResults
          .map((r) => r.reference.packedVerse)
          .toSet();
      expect(storeyRefs, equals(BsbTextLocalizer.storeyVerses));

      final practiseResults = await searchService.searchVerses(
        query: 'practise',
        isExact: true,
      );
      expect(practiseResults, isNotEmpty);
      final practiseRefs = practiseResults
          .map((r) => r.reference.packedVerse)
          .toSet();
      for (final nounRef in BsbTextLocalizer.nounPracticeVerses) {
        expect(practiseRefs.contains(nounRef), isFalse);
      }

      // Searching American "practice" in British mode returns only the 9 noun verses
      final nounPracticeResults = await searchService.searchVerses(
        query: 'practice',
        isExact: true,
      );
      expect(
        nounPracticeResults.map((r) => r.reference.packedVerse).toSet(),
        equals(BsbTextLocalizer.nounPracticeVerses),
      );
    });

    test('handles exact, mixed, apostrophe, and punctuation-only queries plus Dart limit', () async {
      final exactHisFavour = await searchService.searchVerses(
        query: 'his favour ',
        isExact: true,
      );
      expect(exactHisFavour, isNotEmpty);
      for (final result in exactHisFavour) {
        expect(
          RegExp(r'\bhis\s+favour\b', caseSensitive: false)
              .hasMatch(result.text),
          isTrue,
        );
      }

      final quotedInNonExact = await searchService.searchVerses(
        query: '"his favour"',
        isExact: false,
      );
      expect(quotedInNonExact.length, equals(exactHisFavour.length));

      // Multi-word exact without trailing space matches prefix on last word
      final prefixHisFavou = await searchService.searchVerses(
        query: 'his favou',
        isExact: true,
      );
      expect(
        prefixHisFavou.any((r) => r.reference.packedVerse == 18033020),
        isTrue,
      );
      expect(prefixHisFavou.length, greaterThan(exactHisFavour.length));

      // Single-word exact matches whole words only (not prefixes)
      final singleWordPartial = await searchService.searchVerses(
        query: 'hatr',
        isExact: true,
      );
      expect(singleWordPartial, isEmpty);

      final mixed = await searchService.searchVerses(
        query: '"his favour" kingdom',
        isExact: false,
      );
      for (final result in mixed) {
        expect(
          RegExp(r'\bhis\s+favour\b', caseSensitive: false)
              .hasMatch(result.text),
          isTrue,
        );
        expect(
          RegExp(r'\bkingdom', caseSensitive: false).hasMatch(result.text),
          isTrue,
        );
      }

      // Apostrophe phrase inside canonical BSB ("God’s favour" -> Mal 1:9 = 39001009)
      final godsFavour = await searchService.searchVerses(
        query: 'God’s favour',
        isExact: true,
      );
      expect(
        godsFavour.any((r) => r.reference.packedVerse == 39001009),
        isTrue,
      );

      // ASCII apostrophe query does not throw SQL syntax error
      final kingsFavour = await searchService.searchVerses(
        query: "King's favour",
        isExact: true,
      );
      expect(kingsFavour, isEmpty);

      // Punctuation-only query returns empty without error
      expect(
        await searchService.searchVerses(query: '???', isExact: true),
        isEmpty,
      );
      expect(
        await searchService.searchVerses(query: '???', isExact: false),
        isEmpty,
      );

      // Dart post-filter enforces limit accurately after filtering false positives
      final limited = await searchService.searchVerses(
        query: 'storey',
        limit: 2,
      );
      expect(limited.length, equals(2));

      // Words adjacent to Unicode curly quotes (e.g. Gen 2:18 “It is not good for the man) match
      for (final isBritish in [false, true]) {
        dbHelper.setUseBritishSpelling(isBritish);
        for (final isExact in [false, true]) {
          final gen218 = await searchService.searchVerses(
            query: 'It is not good for the man',
            isExact: isExact,
          );
          expect(
            gen218.map((r) => r.reference.packedVerse).toList(),
            equals([1002018]),
            reason: 'Failed for isBritish=$isBritish, isExact=$isExact',
          );
        }

        // "perfect hatr" matches Psalm 139:22 ("perfect hatred"), while "perfect hatr " does not
        final perfectHatr = await searchService.searchVerses(
          query: 'perfect hatr',
          isExact: true,
        );
        expect(
          perfectHatr.map((r) => r.reference.packedVerse).toList(),
          equals([19139022]),
          reason: 'Failed partial exact phrase for isBritish=$isBritish',
        );
        final perfectHatrWithSpace = await searchService.searchVerses(
          query: 'perfect hatr ',
          isExact: true,
        );
        expect(
          perfectHatrWithSpace,
          isEmpty,
          reason: 'Failed trailing space exact phrase for isBritish=$isBritish',
        );

        // "in the" matches "in them"/"in their", whereas "in the " matches only whole word "the"
        final inThePrefix = await searchService.searchVerses(
          query: 'in the',
          isExact: true,
        );
        final inTheExact = await searchService.searchVerses(
          query: 'in the ',
          isExact: true,
        );
        expect(inThePrefix.length, greaterThan(inTheExact.length));
        expect(
          inTheExact.every(
            (r) => RegExp(r'\bin\W+the\b', caseSensitive: false).hasMatch(r.text),
          ),
          isTrue,
        );

        // Punctuation-stripped exact phrases match across commas and em-dashes
        expect(
          BibleSearchService.matchesLocalizedText(
            'Now faith, hope, and love remain—these three.',
            'faith hope and love',
            isExact: true,
          ),
          isTrue,
        );
        expect(
          BibleSearchService.matchesLocalizedText(
            'Now faith, hope, and love remain—these three.',
            'remain these',
            isExact: true,
          ),
          isTrue,
        );

        // Real FTS5: exact "faith hope and love" (1 Cor 13:13) and exact 1-char "I"
        final faithHopeLove = await searchService.searchVerses(
          query: 'faith hope and love ',
          isExact: true,
        );
        expect(
          faithHopeLove.any((r) => r.reference.packedVerse == 46013013),
          isTrue,
          reason: 'Failed faith hope and love for isBritish=$isBritish',
        );
        final faithCompiled = CompiledSearchQuery.compile(
          'faith hope and love ',
          isExact: true,
        );
        final cor1313 = faithHopeLove.firstWhere(
          (r) => r.reference.packedVerse == 46013013,
        );
        expect(cor1313.matchSpans, isEmpty);
        expect(faithCompiled.computeSpans(cor1313.text), isNotEmpty);

        final exactSingleI = await searchService.searchVerses(
          query: 'I',
          isExact: true,
          limit: 5,
        );
        expect(exactSingleI, isNotEmpty);
        final iCompiled = CompiledSearchQuery.compile('I', isExact: true);
        expect(
          exactSingleI.every(
            (r) =>
                r.matchSpans.isEmpty &&
                iCompiled.computeSpans(r.text).isNotEmpty,
          ),
          isTrue,
        );
      }
    });

    test('AUD-23: British non-exact search matches near, not, and, or', () async {
      dbHelper.setUseBritishSpelling(true);

      final near = await searchService.searchVerses(query: 'near');
      expect(near.length, equals(326));

      final notRes = await searchService.searchVerses(query: 'not');
      expect(notRes.length, equals(5244));

      final andRes = await searchService.searchVerses(query: 'and');
      expect(andRes.length, greaterThan(19000));

      final orRes = await searchService.searchVerses(query: 'or');
      expect(orRes.length, greaterThan(2000));

      final drawNear = await searchService.searchVerses(query: 'draw near');
      expect(drawNear, isNotEmpty);

      final fearNot = await searchService.searchVerses(query: 'fear not');
      expect(fearNot, isNotEmpty);

      final allKeywords = await searchService.searchVerses(
        query: 'AND OR NOT NEAR',
      );
      expect(allKeywords, isA<List<SearchResult>>());
    });

    test('AUD-24: hyphenated words, contractions, and possessives match accurately in US and UK', () async {
      for (final isBritish in [false, true]) {
        dbHelper.setUseBritishSpelling(isBritish);
        final label = 'isBritish=$isBritish';

        // Hyphenated: self-control (13 non-exact, 8 exact)
        final selfControlNonExact = await searchService.searchVerses(
          query: 'self-control',
          isExact: false,
        );
        expect(selfControlNonExact.length, equals(13), reason: label);
        final scCompiled = CompiledSearchQuery.compile('self-control');
        expect(
          selfControlNonExact.every(
            (r) => scCompiled.computeSpans(r.text).isNotEmpty,
          ),
          isTrue,
          reason: label,
        );

        final selfControlExact = await searchService.searchVerses(
          query: 'self-control',
          isExact: true,
        );
        expect(selfControlExact.length, equals(8), reason: label);

        // Ben-oni -> Gen 35:18 (1035018)
        final benOni = await searchService.searchVerses(query: 'Ben-oni');
        expect(
          benOni.map((r) => r.reference.packedVerse).toList(),
          equals([1035018]),
          reason: label,
        );
        final benOniSpans = CompiledSearchQuery.compile(
          'Ben-oni',
        ).computeSpans(benOni.first.text);
        expect(benOniSpans, isNotEmpty, reason: label);
        expect(
          benOni.first.text
              .substring(benOniSpans.first.$1, benOniSpans.first.$2),
          equals('Ben-oni'),
          reason: label,
        );

        // twenty-two -> 12 verses
        final twentyTwo = await searchService.searchVerses(query: 'twenty-two');
        expect(twentyTwo.length, equals(12), reason: label);
        final ttCompiled = CompiledSearchQuery.compile('twenty-two');
        expect(
          twentyTwo.every((r) => ttCompiled.computeSpans(r.text).isNotEmpty),
          isTrue,
          reason: label,
        );

        // Contraction: don't -> 12 verses
        final dont = await searchService.searchVerses(query: "don't");
        expect(dont.length, equals(12), reason: label);
        final dontCompiled = CompiledSearchQuery.compile("don't");
        expect(
          dont.every((r) {
            final spans = dontCompiled.computeSpans(r.text);
            return spans.isNotEmpty &&
                r.text.substring(spans.first.$1, spans.first.$2).toLowerCase() ==
                    'don’t';
          }),
          isTrue,
          reason: label,
        );

        // Possessive: God's and God’s both return the exact same 134 verses
        final godsAscii = await searchService.searchVerses(query: "God's");
        final godsCurly = await searchService.searchVerses(query: 'God’s');
        expect(godsAscii.length, equals(134), reason: label);
        expect(
          godsAscii.map((r) => r.reference.packedVerse).toList(),
          equals(godsCurly.map((r) => r.reference.packedVerse).toList()),
          reason: label,
        );
        final godsCompiled = CompiledSearchQuery.compile("God's");
        expect(
          godsAscii.every((r) {
            final spans = godsCompiled.computeSpans(r.text);
            return spans.isNotEmpty &&
                r.text.substring(spans.first.$1, spans.first.$2).toLowerCase() ==
                    'god’s';
          }),
          isTrue,
          reason: label,
        );

        // God's favour / favor -> Mal 1:9 (39001009)
        final favorWord = isBritish ? 'favour' : 'favor';
        for (final isExact in [false, true]) {
          final phraseQuery = "God's $favorWord";
          final res = await searchService.searchVerses(
            query: phraseQuery,
            isExact: isExact,
          );
          expect(
            res.any((r) => r.reference.packedVerse == 39001009),
            isTrue,
            reason: '$label isExact=$isExact query=$phraseQuery',
          );
          final mal = res.firstWhere((r) => r.reference.packedVerse == 39001009);
          final spans = CompiledSearchQuery.compile(
            phraseQuery,
            isExact: isExact,
          ).computeSpans(mal.text);
          expect(spans, isNotEmpty, reason: '$label isExact=$isExact');
        }
      }

      // neighbour's (UK ASCII apostrophe) -> 22 verses including Exod 20:17
      dbHelper.setUseBritishSpelling(true);
      for (final isExact in [false, true]) {
        final neighbours = await searchService.searchVerses(
          query: "neighbour's",
          isExact: isExact,
        );
        expect(neighbours.length, equals(22), reason: 'isExact=$isExact');
        expect(
          neighbours.any((r) => r.reference.packedVerse == 2020017),
          isTrue,
          reason: 'isExact=$isExact',
        );
        final nCompiled = CompiledSearchQuery.compile(
          "neighbour's",
          isExact: isExact,
        );
        expect(
          neighbours.every((r) => nCompiled.computeSpans(r.text).isNotEmpty),
          isTrue,
          reason: 'isExact=$isExact',
        );
      }
    });

    test('AUD-47: FTS5 metacharacters, punctuation, and unbalanced quotes are safe', () async {
      for (final isBritish in [false, true]) {
        dbHelper.setUseBritishSpelling(isBritish);
        final label = 'isBritish=$isBritish';

        // Exact 'god*' -> 3916 whole-word God/god (not 4130 god*)
        final godStar = await searchService.searchVerses(
          query: 'god*',
          isExact: true,
        );
        expect(godStar.length, equals(3916), reason: label);
        final godStarCompiled = CompiledSearchQuery.compile(
          'god*',
          isExact: true,
        );
        expect(
          godStarCompiled.computeSpans(godStar.first.text),
          isNotEmpty,
          reason: label,
        );

        // 'foo:bar' must not throw SQLite FTS5 column-filter error.
        // Non-exact splits into foo* AND bar* (matching food+barren,
        // barefoot+fools, food+barley); exact searches adjacent "foo bar*".
        final fooBarNonExact = await searchService.searchVerses(
          query: 'foo:bar',
          isExact: false,
        );
        expect(fooBarNonExact.length, equals(3), reason: label);
        final fooBarCompiled = CompiledSearchQuery.compile(
          'foo:bar',
          isExact: false,
        );
        expect(
          fooBarNonExact.every(
            (r) => fooBarCompiled.computeSpans(r.text).length >= 2,
          ),
          isTrue,
          reason: label,
        );
        expect(
          await searchService.searchVerses(query: 'foo:bar', isExact: true),
          isEmpty,
          reason: label,
        );

        // 'God, the' exact matches verses with highlights
        final godThe = await searchService.searchVerses(
          query: 'God, the',
          isExact: true,
        );
        expect(godThe, isNotEmpty, reason: label);
        final gtCompiled = CompiledSearchQuery.compile('God, the', isExact: true);
        expect(
          gtCompiled.computeSpans(godThe.first.text),
          isNotEmpty,
          reason: label,
        );

        // Unbalanced quotes execute without error
        for (final q in ['"in the', 'faith"', '""']) {
          for (final isExact in [false, true]) {
            final res = await searchService.searchVerses(
              query: q,
              isExact: isExact,
            );
            expect(res, isA<List<SearchResult>>(), reason: '$label $q');
          }
        }
      }
    });

    test('AUD-59: ensureSearchTableExists memoizes and resets on setDatabaseForTesting', () async {
      final freshHelper = DatabaseHelper()..setDatabaseForTesting(db);
      await freshHelper.ensureSearchTableExists();
      await freshHelper.ensureSearchTableExists();
      final res = await freshHelper.searchVerses(query: 'beginning');
      expect(res, isNotEmpty);

      // Re-assigning database resets memoization flag cleanly
      freshHelper.setDatabaseForTesting(db);
      await freshHelper.ensureSearchTableExists();
      final res2 = await freshHelper.searchVerses(query: 'beginning');
      expect(res2.length, equals(res.length));
    });

    test('bundled SQLite binary enables FTS5', () async {
      final rows = await db.rawQuery('PRAGMA compile_options');
      final options = rows
          .map((r) => (r.values.first as String).toUpperCase())
          .toSet();
      expect(options, contains('ENABLE_FTS5'));
    });

    test('finds Romans 11:20 for multi-word queries without literal "and" (US and UK, Exact ON/OFF)', () async {
      const rom1120 = 45011020;

      for (final isBritish in [false, true]) {
        dbHelper.setUseBritishSpelling(isBritish);
        final label = 'isBritish=$isBritish';

        final brokenOfPrefix = await searchService.searchVerses(
          query: 'broken of',
          isExact: true,
        );
        expect(
          brokenOfPrefix.map((r) => r.reference.packedVerse).toList(),
          contains(rom1120),
          reason: '$label query="broken of" isExact=true',
        );

        final brokenUnbelief = await searchService.searchVerses(
          query: 'broken unbelief',
          isExact: false,
        );
        expect(
          brokenUnbelief.map((r) => r.reference.packedVerse).toList(),
          equals([rom1120]),
          reason: '$label query="broken unbelief" isExact=false',
        );

        final brokenOffNonExact = await searchService.searchVerses(
          query: 'broken off',
          isExact: false,
        );
        expect(
          brokenOffNonExact.length,
          equals(17),
          reason: '$label query="broken off" isExact=false',
        );
        expect(
          brokenOffNonExact.any((r) => r.reference.packedVerse == rom1120),
          isTrue,
          reason: '$label query="broken off" isExact=false',
        );
        // Verses without the word "and" must still match
        expect(
          brokenOffNonExact.any((r) => r.reference.packedVerse == 1017014),
          isTrue,
          reason: '$label query="broken off" Gen 17:14 missing',
        );

        final brokenOffExact = await searchService.searchVerses(
          query: 'broken off',
          isExact: true,
        );
        expect(
          brokenOffExact.any((r) => r.reference.packedVerse == rom1120),
          isTrue,
          reason: '$label query="broken off" isExact=true',
        );

        for (final isExact in [false, true]) {
          final fullPhrase = await searchService.searchVerses(
            query: 'broken off because of unbelief',
            isExact: isExact,
          );
          expect(
            fullPhrase.map((r) => r.reference.packedVerse).toList(),
            equals([rom1120]),
            reason:
                '$label query="broken off because of unbelief" isExact=$isExact',
          );
        }
      }
    });
  });
}
