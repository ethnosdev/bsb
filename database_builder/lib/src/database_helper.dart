import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import 'schema.dart';

class DatabaseHelper {
  DatabaseHelper({this.databaseName = 'database.db'});

  final String databaseName;
  late Database _database;

  // Prepared statements
  late PreparedStatement _insertBsbStmt;
  late PreparedStatement _insertOriginalStmt;
  late PreparedStatement _insertEnglishStmt;
  late PreparedStatement _insertPosStmt;
  late PreparedStatement _insertInterlinearStmt;
  late PreparedStatement _insertVerseSearchStmt;
  late PreparedStatement _insertLexiconContentStmt;
  late PreparedStatement _insertLexiconStmt;
  late PreparedStatement _insertAudioTimingStmt;
  late PreparedStatement _insertAudioChapterSizeStmt;

  final Map<String, int> _lexiconContentIds = {};

  Database get database => _database;

  void init() {
    _database = sqlite3.open(databaseName);
    _createTables();
    _prepareStatements();
  }

  void _createTables() {
    _database.execute(Schema.createBsbTable);
    _database.execute(Schema.createOriginalLanguageTable);
    _database.execute(Schema.createEnglishTable);
    _database.execute(Schema.createPartOfSpeechTable);
    _database.execute(Schema.createInterlinearTable);
    _database.execute(Schema.createVerseSearchTable);
    _database.execute(Schema.createLexiconContentTable);
    _database.execute(Schema.createLexiconEntryTable);
    _database.execute(Schema.createAudioTimingsTable);
    _database.execute(Schema.createAudioChapterSizesTable);
  }

  void _prepareStatements() {
    _insertBsbStmt = _database.prepare(Schema.insertBsbLine);
    _insertOriginalStmt = _database.prepare(Schema.insertOriginalLanguage);
    _insertEnglishStmt = _database.prepare(Schema.insertEnglish);
    _insertPosStmt = _database.prepare(Schema.insertPartOfSpeech);
    _insertInterlinearStmt = _database.prepare(Schema.insertInterlinear);
    _insertVerseSearchStmt = _database.prepare(Schema.insertVerseSearch);
    _insertLexiconContentStmt = _database.prepare(Schema.insertLexiconContent);
    _insertLexiconStmt = _database.prepare(Schema.insertLexiconEntry);
    _insertAudioTimingStmt = _database.prepare(Schema.insertAudioTiming);
    _insertAudioChapterSizeStmt = _database.prepare(
      Schema.insertAudioChapterSize,
    );
  }

  void beginTransaction() {
    _database.execute('BEGIN TRANSACTION;');
  }

  void commitTransaction() {
    _database.execute('COMMIT;');
  }

  T transaction<T>(T Function() action) {
    _database.execute('BEGIN TRANSACTION;');
    try {
      final result = action();
      _database.execute('COMMIT;');
      return result;
    } catch (_) {
      try {
        _database.execute('ROLLBACK;');
      } catch (_) {
        // Ignore rollback failure if transaction was already aborted by SQLite.
      }
      rethrow;
    }
  }

  void deleteDatabase() {
    final file = File(databaseName);
    if (file.existsSync()) {
      print('Deleting database file: $databaseName');
      file.deleteSync();
    }
  }

  void insertBsbLine({
    required int bookId,
    required int chapter,
    required int verse,
    required String text,
    required String format,
  }) {
    if (text.isEmpty && format != 'b') {
      throw Exception('Empty text for $bookId, $chapter, $verse');
    }
    final reference = _packReference(bookId, chapter, verse);
    _insertBsbStmt.execute([reference, text, format]);
  }

  // BBCCCVVV packed int
  int _packReference(int bookId, int chapter, int verse) {
    return bookId * 1000000 + chapter * 1000 + verse;
  }

  int insertOriginalLanguage({required String word}) {
    _insertOriginalStmt.execute([word]);
    return _database.lastInsertRowId;
  }

  int insertEnglish({required String word}) {
    _insertEnglishStmt.execute([word]);
    return _database.lastInsertRowId;
  }

  int insertPartOfSpeech({required String name}) {
    _insertPosStmt.execute([name]);
    return _database.lastInsertRowId;
  }

  void insertInterlinearVerse(
    List<InterlinearWord> words,
    int bookId,
    int chapter,
    int verse,
  ) {
    if (bookId <= 0 || chapter <= 0 || verse <= 0) {
      throw ArgumentError(
        'Invalid interlinear reference: bookId=$bookId, chapter=$chapter, verse=$verse',
      );
    }
    final reference = _packReference(bookId, chapter, verse);
    for (var i = 0; i < words.length; i++) {
      final word = words[i];
      _insertInterlinearStmt.execute([
        i + 1, // Per-verse sequential _id: 1..N
        reference,
        word.language,
        word.original,
        word.partOfSpeech,
        word.strongsNumber,
        word.english,
        word.punctuation,
        word.bsbSort,
      ]);
    }
  }

  int insertLexiconContent(String content) {
    final existingId = _lexiconContentIds[content];
    if (existingId != null) return existingId;
    _insertLexiconContentStmt.execute([content]);
    final rowId = _database.lastInsertRowId;
    _lexiconContentIds[content] = rowId;
    return rowId;
  }

  void insertLexiconEntry({
    required int language,
    required int strongs,
    required String lemma,
    required String lemmaNorm,
    required int contentId,
  }) {
    _insertLexiconStmt.execute([
      language,
      strongs,
      lemma,
      lemmaNorm,
      contentId,
    ]);
  }

  void createIndexes() {
    print('Creating SQLite indexes for bible, interlinear, and lexicon...');
    _database.execute(Schema.createBibleIndexes);
    _database.execute(Schema.createInterlinearIndexes);
    _database.execute(Schema.createLexiconIndexes);
    print('Indexes created successfully.');
  }

  /// Optimizes FTS5 segments, stamps `PRAGMA user_version`, gathers planner
  /// statistics (`ANALYZE`), and compacts the database file (`VACUUM`).
  void finalizeBuild() {
    print('Optimizing FTS5 verses_search index...');
    _database.execute(
      "INSERT INTO ${Schema.verseSearchTable}(${Schema.verseSearchTable}) VALUES('optimize');",
    );

    print('Setting PRAGMA user_version = ${Schema.databaseVersion}...');
    _database.execute('PRAGMA user_version = ${Schema.databaseVersion};');

    print('Running ANALYZE...');
    _database.execute('ANALYZE;');

    print('Running VACUUM...');
    _database.execute('VACUUM;');
  }

  /// Post-build integrity assertions executed before atomic rename of `.tmp`.
  void verifyBuildIntegrity() {
    int count(String sql) => _database.select(sql).first.values.first as int;

    final userVersion = count('PRAGMA user_version;');
    if (userVersion != Schema.databaseVersion) {
      throw StateError(
        'Expected PRAGMA user_version=${Schema.databaseVersion}, got $userVersion',
      );
    }

    final canonicalVerses = count(
      'SELECT COUNT(DISTINCT ${Schema.colReference}) FROM ${Schema.bibleTextTable} '
      'WHERE ${Schema.colReference} % 1000 > 0;',
    );
    if (canonicalVerses != 31086) {
      throw StateError(
        'Expected 31086 canonical verses in bible, got $canonicalVerses',
      );
    }

    final ftsVerses = count(
      'SELECT COUNT(*) FROM ${Schema.verseSearchTable}_docsize;',
    );
    if (ftsVerses != 31086) {
      throw StateError(
        'Expected 31086 verses in verses_search, got $ftsVerses',
      );
    }

    final ilCount = count('SELECT COUNT(*) FROM ${Schema.interlinearTable};');
    final ilLeftJoinCount = count(
      'SELECT COUNT(*) FROM ${Schema.interlinearTable} i '
      'JOIN ${Schema.originalLanguageTable} o ON i.${Schema.ilColOriginal} = o.${Schema.olColId} '
      'JOIN ${Schema.englishTable} e ON i.${Schema.ilColEnglish} = e.${Schema.engColId} '
      'LEFT JOIN ${Schema.partOfSpeechTable} p ON i.${Schema.ilColPartOfSpeech} = p.${Schema.posColId};',
    );
    if (ilCount == 0 || ilCount != ilLeftJoinCount) {
      throw StateError(
        'Interlinear join parity mismatch: raw=$ilCount, leftJoin=$ilLeftJoinCount',
      );
    }

    for (final table in [
      Schema.bibleTextTable,
      Schema.originalLanguageTable,
      Schema.englishTable,
      Schema.partOfSpeechTable,
      Schema.interlinearTable,
      Schema.lexiconContentTable,
      Schema.lexiconEntryTable,
      Schema.audioTimingsTable,
      Schema.audioChapterSizesTable,
    ]) {
      if (count('SELECT COUNT(*) FROM $table;') <= 0) {
        throw StateError('Required table "$table" is empty after build.');
      }
    }

    final orphanLexContent = count(
      'SELECT COUNT(*) FROM ${Schema.lexiconEntryTable} e '
      'LEFT JOIN ${Schema.lexiconContentTable} c ON e.${Schema.lexColContentId} = c.${Schema.lexContentColId} '
      'WHERE c.${Schema.lexContentColId} IS NULL;',
    );
    if (orphanLexContent != 0) {
      throw StateError(
        'Found $orphanLexContent lexicon_entry rows with missing lexicon_content.',
      );
    }
  }

  void dispose() {
    _insertBsbStmt.close();
    _insertOriginalStmt.close();
    _insertEnglishStmt.close();
    _insertPosStmt.close();
    _insertInterlinearStmt.close();
    _insertVerseSearchStmt.close();
    _insertLexiconContentStmt.close();
    _insertLexiconStmt.close();
    _insertAudioTimingStmt.close();
    _insertAudioChapterSizeStmt.close();
    _lexiconContentIds.clear();
    _database.close();
  }

  void insertAudioTiming({
    required int voiceId,
    required int reference,
    required int startMs,
    required int endMs,
  }) {
    _insertAudioTimingStmt.execute([voiceId, reference, startMs, endMs]);
  }

  void insertAudioChapterSize({
    required int voiceId,
    required int bookChapter,
    required int sizeBytes,
  }) {
    _insertAudioChapterSizeStmt.execute([voiceId, bookChapter, sizeBytes]);
  }

  void insertVerseSearch({
    required int reference,
    required String text,
  }) {
    _insertVerseSearchStmt.execute([
      reference,
      text,
    ]);
  }
}

class InterlinearWord {
  InterlinearWord({
    required this.language,
    required this.original,
    required this.partOfSpeech,
    required this.strongsNumber,
    required this.english,
    required this.punctuation,
    required this.bsbSort,
  });
  final int language;
  final int original;
  final int partOfSpeech;
  final int strongsNumber;
  final int english;
  final String? punctuation;
  final int bsbSort;
}
