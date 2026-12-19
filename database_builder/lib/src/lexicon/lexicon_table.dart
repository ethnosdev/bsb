import 'package:database_builder/src/database_helper.dart';
import 'abbott_smith_parser.dart';
import 'bdb_parser.dart';
import 'lexicon_normalizer.dart';

Future<void> createLexiconTable(DatabaseHelper dbHelper) async {
  print('Parsing Abbott-Smith Greek lexicon...');
  final greekRecords = AbbottSmithParser.parseFile('lexicon/abbott-smith.tei.xml');
  print('Loaded ${greekRecords.length} Abbott-Smith entries.');

  print('Parsing Brown-Driver-Briggs Hebrew/Aramaic lexicon...');
  final otRecords = BdbParser.parseFile('lexicon/unabridged-BDB-Hebrew-lexicon.csv');
  print('Loaded ${otRecords.length} BDB entries.');

  print('Inserting deduplicated lexicon records into database...');
  int count = 0;
  dbHelper.transaction(() {
    for (final record in [...greekRecords, ...otRecords]) {
      final contentId = dbHelper.insertLexiconContent(record.content);
      final lemmaNorm = normalizeLexiconLemma(record.lemma, record.language);
      dbHelper.insertLexiconEntry(
        language: record.language,
        strongs: record.strongs,
        lemma: record.lemma,
        lemmaNorm: lemmaNorm,
        contentId: contentId,
      );
      count++;
      if (count % 5000 == 0) {
        print('Inserted $count lexicon records...');
      }
    }
  });
  print('Finished inserting $count lexicon records.');
}
