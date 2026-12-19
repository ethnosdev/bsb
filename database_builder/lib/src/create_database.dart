import 'dart:io';

import 'package:database_builder/src/audio_chapter_sizes_table.dart';
import 'package:database_builder/src/audio_timings_table.dart';
import 'package:database_builder/src/bsb_table.dart';
import 'package:database_builder/src/bsb_tables_loader.dart';
import 'package:database_builder/src/database_helper.dart';
import 'package:database_builder/src/interlinear_table.dart';
import 'package:database_builder/src/lexicon/lexicon_table.dart';
import 'package:database_builder/src/verse_search_table.dart';

Future<void> createDatabase({
  String outputPath = 'database.db',
  String? syncAssetPath,
}) async {
  final tmpPath = '$outputPath.tmp';
  final tmpFile = File(tmpPath);
  if (tmpFile.existsSync()) {
    tmpFile.deleteSync();
  }

  final dbHelper = DatabaseHelper(databaseName: tmpPath);
  var disposed = false;
  try {
    print('Creating new database at $tmpPath');
    dbHelper.init();

    print('Creating BSB Table');
    await createBsbTable(dbHelper);

    print('Creating Audio Timings Table');
    await createAudioTimingsTable(dbHelper);

    print('Creating Audio Chapter Sizes Table');
    await createAudioChapterSizesTable(dbHelper);

    print('Creating Verse Search Table');
    await createVerseSearchTable(dbHelper);

    print('Loading BSB Tables');
    final bsbTableRows = loadSortedBsbTableRows();

    print('Creating Foreign Tables');
    final (originalMap, posMap, englishMap) = createForeignTables(
      dbHelper,
      bsbTableRows,
    );

    print('Creating Interlinear Table');
    await createInterlinearTable(
      dbHelper,
      bsbTableRows,
      originalMap,
      posMap,
      englishMap,
    );

    print('Creating Lexicon Table');
    await createLexiconTable(dbHelper);

    print('Creating Indexes');
    dbHelper.createIndexes();

    print('Finalizing Build (FTS4 optimize, user_version, ANALYZE, VACUUM)');
    dbHelper.finalizeBuild();

    print('Verifying Build Integrity');
    dbHelper.verifyBuildIntegrity();

    print('Closing database');
    dbHelper.dispose();
    disposed = true;

    // Atomic rename into final outputPath (prevents partial/corrupt DB on crash).
    tmpFile.renameSync(outputPath);

    if (syncAssetPath != null) {
      final assetTmp = File('$syncAssetPath.tmp');
      await File(outputPath).copy(assetTmp.path);
      assetTmp.renameSync(syncAssetPath);
      print('Synced asset copy to $syncAssetPath');
    }

    print('Database creation complete! ($outputPath)');
  } catch (_) {
    if (!disposed) {
      try {
        dbHelper.dispose();
      } catch (_) {}
    }
    if (tmpFile.existsSync()) {
      tmpFile.deleteSync();
    }
    rethrow;
  }
}
