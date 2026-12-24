class Schema {
  /// Schema & content version stamped into `PRAGMA user_version` and checked
  /// by `flutter_app`'s `DatabaseHelper`.
  static const int databaseVersion = 41;

  /// Non-verse paragraph formats excluded from verse search, section heading
  /// target resolution, and plain verse text extraction.
  static const List<String> nonVerseFormats = [
    's1',
    's2',
    'r',
    'd',
    'ms',
    'mr',
    'qa',
    'b',
  ];

  /// SQL `IN (...)` literal list matching [nonVerseFormats].
  static const String nonVerseFormatsSql =
      "'s1', 's2', 'r', 'd', 'ms', 'mr', 'qa', 'b'";

  // Bible table
  static const String bibleTextTable = "bible";

  // BSB column names
  static const String colId = '_id';
  // BBCCCVVV packed integer
  static const String colReference = 'reference';
  static const String colText = 'text';
  // paragraph format
  static const String colFormat = 'format';

  static const String createBsbTable = '''
  CREATE TABLE IF NOT EXISTS $bibleTextTable (
    $colId INTEGER PRIMARY KEY,
    $colReference INTEGER NOT NULL,
    $colText TEXT NOT NULL,
    $colFormat TEXT NOT NULL
  )
  ''';

  static const String createBibleIndexes = '''
  CREATE INDEX IF NOT EXISTS idx_bible_ref ON $bibleTextTable($colReference);
  ''';

  static const String insertBsbLine = '''
    INSERT INTO $bibleTextTable (
      $colReference, $colText, $colFormat
    ) VALUES (?, ?, ?)
  ''';

  // Verse search table (Contentless FTS5)
  static const String verseSearchTable = "verses_search";
  static const String colBookId = "book_id";
  static const String colChapter = "chapter";
  static const String colVerse = "verse";

  static const String createVerseSearchTable = '''
  CREATE VIRTUAL TABLE IF NOT EXISTS $verseSearchTable USING fts5(
    $colText,
    content='',
    tokenize='unicode61'
  )
  ''';

  static const String insertVerseSearch = '''
    INSERT INTO $verseSearchTable (
      rowid, $colText
    ) VALUES (?, ?)
  ''';

  // Interlinear table
  static const String interlinearTable = "interlinear";

  // Interlinear column names
  static const String ilColId = '_id';
  // BBCCCVVV packed integer
  static const String ilColReference = 'reference';
  // 0 Hebrew, 1 Aramaic, 2 Greek
  static const String ilColLanguage = 'language';
  // foreign key to original language table
  static const String ilColOriginal = 'original';
  // foreign key to part of speech table
  static const String ilColPartOfSpeech = 'pos';
  static const String ilColStrongsNumber = 'strongs';
  // foreign key to english table
  static const String ilColEnglish = 'english';
  static const String ilColPunctuation = 'punct';
  static const String ilColBsbSort = 'bsb_sort';

  // SQL statements
  static const String createInterlinearTable = '''
  CREATE TABLE IF NOT EXISTS $interlinearTable (
    $ilColId INTEGER NOT NULL,
    $ilColReference INTEGER NOT NULL,
    $ilColLanguage INTEGER NOT NULL,
    $ilColOriginal INTEGER NOT NULL,
    $ilColPartOfSpeech INTEGER NOT NULL,
    $ilColStrongsNumber INTEGER NOT NULL,
    $ilColEnglish INTEGER NOT NULL,
    $ilColPunctuation TEXT,
    $ilColBsbSort INTEGER NOT NULL,
    PRIMARY KEY ($ilColReference, $ilColId)
  ) WITHOUT ROWID
  ''';

  // NOTE: Do NOT add a partial `WHERE strongs > 0` clause to idx_il_strongs.
  // SQLite ignores partial indexes for parameterized `strongs = ?` queries and
  // falls back to a full table scan. Because `interlinear` is WITHOUT ROWID
  // with PRIMARY KEY (reference, _id), both non-partial secondary indexes
  // automatically cover `reference` and `_id`. `idx_il_ref` is dropped because
  // the clustered PRIMARY KEY already serves `WHERE reference = ? ORDER BY _id`.
  static const String createInterlinearIndexes = '''
  CREATE INDEX IF NOT EXISTS idx_il_strongs ON $interlinearTable($ilColLanguage, $ilColStrongsNumber);
  CREATE INDEX IF NOT EXISTS idx_il_original ON $interlinearTable($ilColOriginal);
  ''';

  static const String insertInterlinear = '''
    INSERT INTO $interlinearTable (
      $ilColId, $ilColReference, $ilColLanguage,
      $ilColOriginal, $ilColPartOfSpeech, $ilColStrongsNumber,
      $ilColEnglish, $ilColPunctuation, $ilColBsbSort
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
  ''';

  // Lexicon content table (deduplicated uncompressed Markdown text)
  static const String lexiconContentTable = "lexicon_content";

  static const String lexContentColId = '_id';
  static const String lexContentColContent = 'content';

  static const String createLexiconContentTable = '''
  CREATE TABLE IF NOT EXISTS $lexiconContentTable (
    $lexContentColId INTEGER PRIMARY KEY,
    $lexContentColContent TEXT NOT NULL
  )
  ''';

  static const String insertLexiconContent = '''
    INSERT INTO $lexiconContentTable ($lexContentColContent) VALUES (?)
  ''';

  // Lexicon entry table
  static const String lexiconEntryTable = "lexicon_entry";

  static const String lexColId = '_id';
  static const String lexColLanguage = 'language';
  static const String lexColStrongs = 'strongs';
  static const String lexColLemma = 'lemma';
  static const String lexColLemmaNorm = 'lemma_norm';
  static const String lexColContentId = 'content_id';

  static const String createLexiconEntryTable = '''
  CREATE TABLE IF NOT EXISTS $lexiconEntryTable (
    $lexColId INTEGER PRIMARY KEY,
    $lexColLanguage INTEGER NOT NULL,
    $lexColStrongs INTEGER NOT NULL,
    $lexColLemma TEXT NOT NULL,
    $lexColLemmaNorm TEXT NOT NULL,
    $lexColContentId INTEGER NOT NULL
  )
  ''';

  static const String createLexiconIndexes = '''
  CREATE INDEX IF NOT EXISTS idx_lex_strongs ON $lexiconEntryTable($lexColLanguage, $lexColStrongs);
  CREATE INDEX IF NOT EXISTS idx_lex_lemma ON $lexiconEntryTable($lexColLemma);
  CREATE INDEX IF NOT EXISTS idx_lex_lemma_norm ON $lexiconEntryTable($lexColLanguage, $lexColLemmaNorm);
  ''';

  static const String insertLexiconEntry = '''
    INSERT INTO $lexiconEntryTable (
      $lexColLanguage, $lexColStrongs, $lexColLemma, $lexColLemmaNorm, $lexColContentId
    ) VALUES (?, ?, ?, ?, ?)
  ''';

  // Part of speech table
  static const String partOfSpeechTable = "pos";

  static const String posColId = '_id';
  static const String posColName = 'name';

  static const String createPartOfSpeechTable = '''
  CREATE TABLE IF NOT EXISTS $partOfSpeechTable (
    $posColId INTEGER PRIMARY KEY,
    $posColName TEXT NOT NULL
  )
  ''';

  static const String insertPartOfSpeech = '''
    INSERT INTO $partOfSpeechTable ($posColName) VALUES (?)
  ''';

  // Original language table
  static const String originalLanguageTable = "original";

  static const String olColId = '_id';
  static const String olColWord = 'word';

  static const String createOriginalLanguageTable = '''
  CREATE TABLE IF NOT EXISTS $originalLanguageTable (
    $olColId INTEGER PRIMARY KEY,
    $olColWord TEXT NOT NULL
  )
  ''';

  static const String insertOriginalLanguage = '''
    INSERT INTO $originalLanguageTable ($olColWord) VALUES (?)
  ''';

  // English language table
  static const String englishTable = "english";

  static const String engColId = '_id';
  static const String engColWord = 'word';

  static const String createEnglishTable = '''
  CREATE TABLE IF NOT EXISTS $englishTable (
    $engColId INTEGER PRIMARY KEY,
    $engColWord TEXT NOT NULL
  )
  ''';

  static const String insertEnglish = '''
    INSERT INTO $englishTable ($engColWord) VALUES (?)
  ''';

  // Audio timings table
  static const String audioTimingsTable = "audio_timings";

  static const String atColVoiceId = 'voice_id';
  static const String atColReference = 'reference';
  static const String atColStartMs = 'start_ms';
  static const String atColEndMs = 'end_ms';

  static const String createAudioTimingsTable = '''
  CREATE TABLE IF NOT EXISTS $audioTimingsTable (
    $atColVoiceId INTEGER NOT NULL,
    $atColReference INTEGER NOT NULL,
    $atColStartMs INTEGER NOT NULL,
    $atColEndMs INTEGER NOT NULL,
    PRIMARY KEY ($atColVoiceId, $atColReference)
  ) WITHOUT ROWID
  ''';

  static const String insertAudioTiming = '''
    INSERT INTO $audioTimingsTable (
      $atColVoiceId, $atColReference, $atColStartMs, $atColEndMs
    ) VALUES (?, ?, ?, ?)
  ''';

  // Audio chapter sizes table
  static const String audioChapterSizesTable = "audio_chapter_sizes";

  static const String acsColVoiceId = 'voice_id';
  static const String acsColBookChapter = 'book_chapter';
  static const String acsColSizeBytes = 'size_bytes';

  static const String createAudioChapterSizesTable = '''
  CREATE TABLE IF NOT EXISTS $audioChapterSizesTable (
    $acsColVoiceId INTEGER NOT NULL,
    $acsColBookChapter INTEGER NOT NULL,
    $acsColSizeBytes INTEGER NOT NULL,
    PRIMARY KEY ($acsColVoiceId, $acsColBookChapter)
  ) WITHOUT ROWID
  ''';

  static const String insertAudioChapterSize = '''
    INSERT INTO $audioChapterSizesTable (
      $acsColVoiceId, $acsColBookChapter, $acsColSizeBytes
    ) VALUES (?, ?, ?)
  ''';
}
