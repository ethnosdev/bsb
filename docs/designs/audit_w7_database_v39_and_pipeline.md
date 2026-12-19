# W7: Coordinated `database.db` `v38 → v39` Rebuild, Size/Index Optimization & `database_builder` Pipeline Hardening

| Field | Value |
|---|---|
| **Workstream** | W7 — Wave 2 (`v2.10.1` / `v2.11.0`) |
| **Status** | Ready for Implementation |
| **Depends On** | W1 (`audit_w1_startup_db_backup.md` — `LEFT JOIN pos` in `database.dart`), W4 (`audit_w4_search_accuracy_and_perf.md` — `database.dart` search updates) |
| **Blocks** | W5 (`audit_w5_interlinear_and_lexicons.md` — **W7 must land BEFORE W5**) |
| **Audit IDs Covered** | `AUD-16` (builder half), `AUD-19`, `AUD-20`, `AUD-21` (builder half), `AUD-33`, `AUD-49`, `AUD-54`, `AUD-55` (DB builder), `AUD-60` |
| **Target Packages** | `database_builder/` + minimal `v39` adapter in `flutter_app/lib/infrastructure/database.dart` + synced `flutter_app/assets/database/database.db` |
| **Baseline Commit** | `5b6592e` (`database.db` v38, 67,346,432 B / 64.2 MiB) |

---

## 1. Overview & Goals

This workstream delivers the single coordinated **`database.db` `v38 → v39` schema and data rebuild** together with the minimal `flutter_app/lib/infrastructure/database.dart` `v39` read adapter so that **both `database_builder` and `flutter_app` are 100% green on this PR alone** before W5 lands.

### Concrete Goals
1. **Shared Schema Contract (`v39`)**: Promote `Schema.databaseVersion = 39` and `Schema.nonVerseFormats = ['s1', 's2', 'r', 'd', 'ms', 'mr', 'qa', 'b']` as the single source of truth in `database_builder/lib/src/schema.dart`, consumed by both `database_builder` and `flutter_app`.
2. **Storage & Query Optimization (`AUD-33`)**:
   - Remove `AUTOINCREMENT` from `bible`, `original`, `english`, `pos`, `lexicon_entry` (and new `lexicon_content`).
   - Convert `interlinear` to `WITHOUT ROWID` with `PRIMARY KEY (reference, _id)` (per-verse `_id` `1..N`), dropping `idx_il_ref` (~5.4 MB saved) and making `idx_il_strongs(language, strongs)` and `idx_il_original(original)` **non-partial covering indexes** (eliminating table probes and `USE TEMP B-TREE FOR DISTINCT`).
   - Deduplicate `lexicon_entry` Markdown via a normalized uncompressed `lexicon_content(_id INTEGER PRIMARY KEY, content TEXT NOT NULL)` table (~2.65 MB raw savings across 1,539 duplicate rows) plus an indexed `lemma_norm` column (`idx_lex_lemma_norm(language, lemma_norm)`) for fast unpointed/diacritic-insensitive `lex:` cross-link resolution.
   - Run FTS4 `'optimize'`, `PRAGMA user_version = 39`, `ANALYZE;`, and `VACUUM;` at build completion — reducing **both** installed DB size (`64.23 MB → ~57–58 MB`) and zipped APK/IPA store download size (`23.25 MB → ~21–22 MB`).
3. **Data Quality & Parser Fixes (`AUD-16`, `AUD-19`, `AUD-20`, `AUD-21`, `AUD-49`, `AUD-60`)**:
   - Recover Matt 3:11 `ὑμᾶς` (`PPro-A2P`) in `interlinear_table.dart` by falling back to `columns[8]` when `columns[9]` is empty (`AUD-16`).
   - Add a verified curated Strong's mapping supplement (22 BDB IDs + 13 Abbott-Smith entry keys) recovering 95% of previously missing lexicon tokens (`1,585 → 80` tokens, including H5375 `נָשָׂא` 655×, H4725 `מָקוֹם` 401×, G4412 `πρῶτον` 58×, H5668 49×, H553 41×, G680 35×) (`AUD-19`).
   - Fix `BdbParser.cleanHtmlToMarkdown` to eliminate all 835 `<div class="remarks">`/`<div class="section">` tags, nested `<b>`/`<sup>` tags, `******` artifacts, and non-canonical `ref:` book IDs (`67`/`70`); fix `AbbottSmithParser` to parse OSIS ranges, colons (`1Cor.10:2`), `LXX:` prefixes, 2-part glued forms (`Mark14.39`, `1Cor15.29`), typo `'Emph'`, and chapter-only refs (`Gen.16`), while emitting unresolvable deuterocanonical/Apocrypha refs as plain text (`AUD-21`).
   - Harden `bsb_table.dart` (`AUD-49`) to throw on missing `bsb_usfm/` or `format == null`, reset `oldMarker = ''` on `\id`/`\c`, deduplicate the `\v `-splitting loops, and preserve `verse` on Hab 3:19's `\d` postscript (`35003019`, strictly monotonic).
   - Repair the 2 remaining BSB spacing typos (`Num 6:23` `sons:This`, `Jer 29:19` `LORD,which`), validate non-contiguous chapters and duplicate `voiceId`s in audio builders, clean up `transliterate.dart` (`_hReplacements` dead entries + explicit Greek `‿`), and update `database_builder/pubspec.yaml` and docs (`AUD-60`).
4. **Pipeline Hardening & Minimal `flutter_app` v39 Adapter (`AUD-54`, `AUD-55`)**:
   - Build atomically into `database.db.tmp`, wrap all table builders in `DatabaseHelper.transaction(...)` with `ROLLBACK` on throw, `await createDatabase()` in `bin/main.dart`, run post-build integrity assertions before atomic rename, replace hardcoded `/Users/suragch/...` path in `bin/import_kokoro_audio.dart`, and sync `flutter_app/assets/database/database.db` verified by a SHA-256 parity test.
   - Update `flutter_app/lib/infrastructure/database.dart` (`_databaseVersion = Schema.databaseVersion`, `getLexiconContent` multi-homograph + symmetric Hebrew↔Aramaic fallback, `getLexiconContentByLemma` 3-tier exact → `lemma_norm` → escaped `LIKE`, `getSectionHeadings` using `Schema.nonVerseFormatsSql`).

---

## 2. Non-Goals / Explicitly Out of Scope

Do **not** implement any of the following in this PR:
- **NO per-row zlib compression on `lexicon_content` / `lexicon_entry` (`AUD-33` exclusion):** Live benchmarking proved per-row zlib *increases* zipped APK/IPA download size by ~1.9 MB (`23.25 MB → 25.15 MB`) because pre-compressed rows defeat outer ZIP/store compression across entries. `lexicon_content.content` MUST remain uncompressed `TEXT NOT NULL`.
- **NO partial `WHERE strongs > 0` index on `interlinear`:** SQLite's query planner **ignores** a partial index (`WHERE strongs > 0`) for parameterized queries (`WHERE language = ? AND strongs = ?`) because `?` is not statically known to satisfy `> 0` at prepare time, causing a catastrophic regression to a full 440k-row table scan. Both `idx_il_strongs` and `idx_il_original` MUST be **non-partial** indexes.
- **NO `bsb_tables_loader.dart` build-time RAM rewrite (`AUD-60` exclusion):** Deferred/excluded by Master Plan.
- **NO `bsb_core` package extraction or deletion of archived `audio_timings/hays` / `audio_timings/souer` files (`AUD-53`):** Deferred to post-Wave-2.
- **NO Hebrew/Greek UI changes (`AUD-18`, `AUD-21` UI, `AUD-22`, `AUD-27`, `AUD-46`, `AUD-48`, `AUD-53` `WordDetailsCard`):** Owned by W5. (Note: `transliterateHebrew` YHWH fix `AUD-17` and runtime `LEFT JOIN pos` `AUD-16` are already owned by W1.)

---

## 3. Architectural Invariants

1. **Single Version & Format Source of Truth:**
   - `Schema.databaseVersion == 39` is the sole version constant; both `PRAGMA user_version` inside `database.db` and `DatabaseHelper._databaseVersion` in `flutter_app` reference `Schema.databaseVersion`.
   - `Schema.nonVerseFormats = ['s1', 's2', 'r', 'd', 'ms', 'mr', 'qa', 'b']` and `Schema.nonVerseFormatsSql = "'s1', 's2', 'r', 'd', 'ms', 'mr', 'qa', 'b'"` are used by `verse_search_table.dart` and `flutter_app/lib/infrastructure/database.dart` (`getSectionHeadings`, `_populateSearchTable`, `searchVerses`, `getVerseText`).
2. **`interlinear` `WITHOUT ROWID` Per-Verse Key Invariant:**
   - Primary key is `PRIMARY KEY (reference, _id) WITHOUT ROWID` where `_id` is strictly `1..N` per `reference` (in original-language word order).
   - Every query filtering `WHERE reference = ? ORDER BY _id` hits `SEARCH interlinear USING PRIMARY KEY (reference=?)`.
   - Every query filtering `WHERE language = ? AND strongs = ?` hits `SEARCH interlinear USING COVERING INDEX idx_il_strongs (language=? AND strongs=?)` (because `WITHOUT ROWID` secondary indexes automatically append PK columns `(reference, _id)`!).
   - Every query filtering `WHERE original = ?` hits `SEARCH interlinear USING COVERING INDEX idx_il_original (original=?)`.
3. **Lexicon Deduplication & Normalization Invariant:**
   - `lexicon_content(_id INTEGER PRIMARY KEY, content TEXT NOT NULL)` stores each distinct Markdown string once (uncompressed `TEXT`).
   - `lexicon_entry` references `content_id` (foreign key to `lexicon_content._id`) and stores precomputed `lemma_norm TEXT NOT NULL` produced by `normalizeLexiconLemma(lemma, language)`.
   - `normalizeLexiconLemma(String lemma, int language)` is pure Dart (no platform NFD dependency) exported by `database_builder/lib/database_builder.dart`, ensuring build-time indexing and `flutter_app` runtime lookups compute byte-for-byte identical normalized keys.
4. **Atomic Build & Asset Parity Invariant:**
   - `createDatabase()` NEVER destroys an existing `database.db` before a complete, verified rebuild finishes. All work occurs in `<outputPath>.tmp`, wrapped in explicit `BEGIN`/`COMMIT`/`ROLLBACK` transactions, finalized (`optimize` → `user_version` → `ANALYZE` → `VACUUM`), verified via `verifyBuildIntegrity()`, and atomically renamed into place.
   - `database_builder/database.db` and `flutter_app/assets/database/database.db` MUST have identical SHA-256 digests, enforced by `database_builder/test/database_test.dart`.

---

## 4. Ordered File-by-File Implementation Plan

Execute steps in the exact numbered order below.

### Step 1: Create `database_builder/lib/src/lexicon/lexicon_normalizer.dart` & Export It

Create **`database_builder/lib/src/lexicon/lexicon_normalizer.dart`** with the exact pure-Dart normalizer verified against all 4,317 `lex:` links (resolving 4,308 / 4,317 = **99.79%** via indexed Tier 1 + Tier 2 lookups):

```dart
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
```

Then update **`database_builder/lib/database_builder.dart`** to export the new file:

```dart
export 'src/book_id.dart';
export 'src/bsb_tables_loader.dart';
export 'src/language/language.dart';
export 'src/language/transliterate.dart';
export 'src/lexicon/lexicon_normalizer.dart';
export 'src/schema.dart';
export 'src/verse_search_table.dart';
```

---

### Step 2: Update `database_builder/lib/src/schema.dart`

Modify **`database_builder/lib/src/schema.dart`** with the exact v39 DDL and shared constants:

1. Add at top of `class Schema`:
   ```dart
   /// Schema & content version stamped into `PRAGMA user_version` and checked
   /// by `flutter_app`'s `DatabaseHelper`.
   static const int databaseVersion = 39;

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
   ```
2. Remove `AUTOINCREMENT` from:
   - `createBsbTable`: `$colId INTEGER PRIMARY KEY,`
   - `createPartOfSpeechTable`: `$posColId INTEGER PRIMARY KEY,`
   - `createOriginalLanguageTable`: `$olColId INTEGER PRIMARY KEY,`
   - `createEnglishTable`: `$engColId INTEGER PRIMARY KEY,`
   - `createLexiconEntryTable`: `$lexColId INTEGER PRIMARY KEY,`
3. Update `interlinear` DDL, indexes, and insert statement:
   ```dart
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
   ```
4. Add normalized `lexicon_content` table and update `lexicon_entry`:
   ```dart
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
   ```
   *(Remove obsolete `lexColContent` constant once `flutter_app/lib/infrastructure/database.dart` and `database_builder/test/database_test.dart` are updated in Steps 14–15.)*

---

### Step 3: Update `database_builder/lib/src/database_helper.dart`

Modify **`database_builder/lib/src/database_helper.dart`**:

1. Add prepared statement `late PreparedStatement _insertLexiconContentStmt;` and in-memory deduplication map `final Map<String, int> _lexiconContentIds = {};`.
2. Update `_createTables()` to execute `Schema.createLexiconContentTable` before `Schema.createLexiconEntryTable`.
3. Update `_prepareStatements()` to prepare `_insertLexiconContentStmt = _database.prepare(Schema.insertLexiconContent);` and close it in `dispose()` (also clearing `_lexiconContentIds`).
4. Add a transactional wrapper with guaranteed `ROLLBACK` on exception (keep `beginTransaction()` / `commitTransaction()` for any tests that call them directly, or update callers to use `transaction()`):
   ```dart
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
   ```
5. Update `insertInterlinearVerse(...)` to assign **per-verse `_id` `1..words.length`** and reject invalid references (`throw ArgumentError` instead of `log`!):
   ```dart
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
   ```
6. Add deduplicated `insertLexiconContent` and update `insertLexiconEntry`:
   ```dart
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
   ```
7. Add `finalizeBuild()` and `verifyBuildIntegrity()`:
   ```dart
   /// Optimizes FTS4 segments, stamps `PRAGMA user_version`, gathers planner
   /// statistics (`ANALYZE`), and compacts the database file (`VACUUM`).
   void finalizeBuild() {
     print('Optimizing FTS4 verses_search index...');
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
   ```

---

### Step 4: Update `database_builder/lib/src/interlinear_table.dart` (`AUD-16` Builder Half)

Modify **`database_builder/lib/src/interlinear_table.dart`**:

1. Add helper `_extractPos(List<String> columns)`:
   ```dart
   String _extractPos(List<String> columns) {
     final primary = columns[9].trim();
     if (primary.isNotEmpty) return primary;
     return columns[8].trim();
   }
   ```
   *(Verified against `bsb_tables.tsv`: recovers Matt 3:11 `ὑμᾶς` → `PPro-A2P`; the remaining 291 untagged compound/empty rows cleanly store `-1`, which W1's `LEFT JOIN pos` maps to `''` without dropping any rows.)*
2. In `createForeignTables`:
   - Replace `final pos = columns[posColumn].trim();` with `final pos = _extractPos(columns);`.
   - Wrap the three insert loops in `dbHelper.transaction(() { ... })` instead of bare `beginTransaction()`/`commitTransaction()`.
3. In `createInterlinearTable`:
   - Replace `final partOfSpeech = posMap[columns[9].trim()] ?? -1;` with:
     ```dart
     final posText = _extractPos(columns);
     final partOfSpeech = posText.isEmpty ? -1 : (posMap[posText] ?? -1);
     ```
   - Wrap the entire insert loop in `dbHelper.transaction(() { ... })`.

---

### Step 5: Update `database_builder/lib/src/lexicon/bdb_parser.dart` (`AUD-19`, `AUD-21` Builder Half)

Modify **`database_builder/lib/src/lexicon/bdb_parser.dart`**:

1. **Curated Strong's Mapping Supplement (`AUD-19`):**
   Add the verified 22-entry supplement map keyed by `cols[0]` (BDB ID) to recover upstream BDB CSV missing/typo Strong's numbers (reduces OT missing tokens from 1,433 to 62 when paired with symmetric Hebrew↔Aramaic fallback):

   ```dart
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
   ```

   In `parseFile`, right after extracting `strongsNumbers` from `snCol`:
   ```dart
   final bdbId = cols[0].trim();
   final extras = _supplementStrongsByBdbId[bdbId];
   if (extras != null) {
     for (final sn in extras) {
       if (!strongsNumbers.contains(sn)) {
         strongsNumbers.add(sn);
       }
     }
   }
   ```

2. **HTML-to-Markdown & Reference Cleanup (`AUD-21`):**
   Update `cleanHtmlToMarkdown(String html)` as follows:
   - **Step 3 (`<ref>` book-ID bounds check):** Only emit `[inner](ref:$packed)` when `b >= 1 && b <= 66 && c >= 1 && v >= 0`; otherwise emit plain `inner` (eliminates the 4 deuterocanonical book IDs `67` Tobit and `70` Wisdom in `BDB4936`, `BDB6309`, `BDB6677`, `BDB8430`):
     ```dart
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
     ```
   - **Step 7 (`<div class="remarks">` and `<div class="section">` + `<b>**</b>` elimination):**
     Before replacing `<div class="point">` and `<b>`, handle `<div class="remarks">` and `<div class="section">`:
     ```dart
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
     // Strip any remaining opening <div ...> tags.
     text = text.replaceAll(RegExp(r'<div\b[^>]*>'), '\n\n');
     text = text.replaceAll('</div>', '\n');
     ```
   - **Step 9 & 10 (Iterative nested `<b>` and `<sup>` unwrapping):**
     Upstream BDB contains nested `<b><b>N.B.</b></b>` (4 rows: H1157, H1571, H9009, H5704) and nested `<sup>i.<sup>3,4.5.8</sup></sup>` (3 rows: H408, H7272, H7585). A single non-greedy pass leaves raw tags behind! Replace with innermost-first loops:
     ```dart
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
     ```
     And for `<sup>` / `<sub>`:
     ```dart
     final innerSupRegex = RegExp(r'<sup>((?:(?!<sup>).)*?)</sup>', dotAll: true);
     while (innerSupRegex.hasMatch(text)) {
       text = text.replaceAllMapped(innerSupRegex, (m) => '^${m.group(1)}');
     }
     final innerSubRegex = RegExp(r'<sub>((?:(?!<sub>).)*?)</sub>', dotAll: true);
     while (innerSubRegex.hasMatch(text)) {
       text = text.replaceAllMapped(innerSubRegex, (m) => '_${m.group(1)}');
     }
     ```
   - **Step 11 (Strip any orphaned `<b>`, `</b>`, `<sup>`, `</sup>`, `<sub>`, `</sub>` tags):**
     ```dart
     text = text.replaceAll(
       RegExp(r'</?(?:bdbheb|bdbarc|grk|entry|big|u|b|sup|sub)>'),
       '',
     );
     ```

---

### Step 6: Update `database_builder/lib/src/lexicon/abbott_smith_parser.dart` (`AUD-19`, `AUD-21` Builder Half)

Modify **`database_builder/lib/src/lexicon/abbott_smith_parser.dart`**:

1. **Curated Strong's Mapping Supplement (`AUD-19`):**
   Add the verified 13-entry map keyed by `nAttr` (`entry.getAttribute('n') ?? ''`) recovering 146 of 152 previously missing Greek tokens (leaving only 6 rare tokens from 2 words absent from Abbott-Smith):

   ```dart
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
   ```

   In `parseFile`, right after extracting `strongsNumbers` from `nAttr`:
   ```dart
   final extras = _supplementStrongsByEntryN[nAttr];
   if (extras != null) {
     for (final sn in extras) {
       if (!strongsNumbers.contains(sn)) {
         strongsNumbers.add(sn);
       }
     }
   }
   ```

2. **Canonical OSIS Reference Parser (`AUD-21`):**
   - Import `package:database_builder/src/book_id.dart` for `bookIdToChapterCountMap`.
   - In `_osisBookToId`, add `'Emph': 49` (fixes upstream typo `Emph.3.16` in `δόξα|G1391`) and remove dead glued keys `'Mark14'`/`'1Cor15'` (handled generically by the glued-number regex below).
   - Add a `@visibleForTesting` / public static helper `static int? parseCanonicalOsisToPackedStart(String osisRef)`:
     ```dart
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
     ```
   - Update `case 'ref':` in `_renderElement`:
     ```dart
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
     ```
   *(Verified against `abbott-smith.tei.xml`: resolves **42,458** canonical refs including all ranges, `LXX:` canonical refs, colons, `Mark14.39`, `1Cor15.29`, `Emph.3.16`, and chapter-only refs; converts all 2,862 deuterocanonical/malformed refs to plain text.)*

---

### Step 7: Update `database_builder/lib/src/lexicon/lexicon_table.dart`

Modify **`database_builder/lib/src/lexicon/lexicon_table.dart`** to deduplicate `content` into `lexicon_content`, compute `lemma_norm`, and wrap inserts in `dbHelper.transaction(...)`:

```dart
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
```

---

### Step 8: Harden `database_builder/lib/src/bsb_table.dart` & Repair BSB Spacing Typos (`AUD-49`, `AUD-60`)

1. **Fix the 2 spacing typos in source USFM files (`AUD-60`):**
   - `database_builder/bsb_usfm/NUM.usfm` (line 175): `sons:This` → `sons: This`
   - `database_builder/bsb_usfm/JER.usfm` (line 1958): `LORD,which` → `LORD, which`
2. **Harden `database_builder/lib/src/bsb_table.dart` (`AUD-49`, `AUD-60`):**
   - Replace silent `if (!await directory.exists()) { print(...); return; }` with:
     ```dart
     if (!await directory.exists()) {
       throw StateError('BSB USFM directory does not exist: ${directory.path}');
     }
     ```
   - Read all USFM files into memory (or read synchronously inside `dbHelper.transaction(() { ... })` using `file.readAsLinesSync()` so the entire `bible` table insert runs inside a single `dbHelper.transaction(...)` with automatic `ROLLBACK` on throw!).
   - On `case 'id':`: reset `chapter = 0; verse = 0; format = null; oldMarker = ''; continue;`.
   - On `case 'c':`: reset `verse = 0; oldMarker = ''; continue;`.
   - On `case 'v':`: replace silent `if (format == null) { print(...); return; }` with:
     ```dart
     if (format == null) {
       throw StateError(
         'Format null at: $marker (book: $bookId, chapter: $chapter, verse: $verse)',
       );
     }
     ```
   - Merge `case 'pc':` directly into the `case 'p': ... case 'qr':` fallthrough group (identical logic; `ParagraphFormat.fromJson('pc') == ParagraphFormat.pc`).
   - Extract a single shared helper `_insertVerseChunks` to deduplicate all `\v `-splitting loops (`case 'p'/...'pc'`, `case 'v'`, and `case 'd'`):
     ```dart
     int _insertVerseChunks({
       required DatabaseHelper dbHelper,
       required int bookId,
       required int chapter,
       required int currentVerse,
       required String remainder,
       required ParagraphFormat format,
       bool forceLeadingVerse = false,
     }) {
       var verse = currentVerse;
       final chunks = remainder.split(r'\v ');
       final startsWithVerse = forceLeadingVerse || remainder.startsWith(r'\v ');
       for (var i = 0; i < chunks.length; i++) {
         final chunk = chunks[i].trim();
         if (chunk.isEmpty) continue;
         final String text;
         if (i > 0 || startsWithVerse) {
           final verseData = _getVerse(chunk);
           verse = verseData.$1;
           text = verseData.$2;
         } else {
           text = chunk;
         }
         dbHelper.insertBsbLine(
           bookId: bookId,
           chapter: chapter,
           verse: verse,
           text: text,
           format: format.id,
         );
       }
       return verse;
     }
     ```
   - **Habakkuk 3:19 `\d` postscript invariant:** In `case 'd':`, do NOT force `verse = 0` when no `\v` is present—simply pass `currentVerse: verse` to `_insertVerseChunks(...)`! Because `\c` already sets `verse = 0`, all chapter-opening Psalm `\d` lines without `\v` remain `verse = 0`, while Habakkuk 3:19's postscript (`\d For the choirmaster. With stringed instruments.`) retains `verse = 19` (`reference = 35003019`), making `bible.reference` **100% strictly monotonic** across the entire database with zero impact on `verses_search` (`format = 'd'` excluded), `audio_timings` (`35003019` already exists), or `ChapterText` rendering (`ParagraphFormat.d` never renders a verse number).
   - **Defensive spacing guard in `_cleanMainTextWhitespace` (`AUD-60`):** Add `.replaceAllMapped(RegExp(r'([A-Za-z][,:;])([A-Za-z])'), (m) => '${m[1]} ${m[2]}')` so glued `word:Word` or `word,word` typos can never recur on future USFM drops.

---

### Step 9: Update `database_builder/lib/src/verse_search_table.dart`

Modify **`database_builder/lib/src/verse_search_table.dart`**:
- Replace hardcoded `('s1', 's2', 'r', 'd', 'ms', 'mr', 'b', 'qa')` with `(${Schema.nonVerseFormatsSql})`.
- Wrap the insert loop in `dbHelper.transaction(() { ... })`.

---

### Step 10: Harden `audio_timings_table.dart` & `audio_chapter_sizes_table.dart` (`AUD-60`)

1. **`database_builder/lib/src/audio_timings_table.dart`**:
   - In `createAudioTimingsTable`: validate no duplicate `voiceId` across `voices`:
     ```dart
     final seenVoiceIds = <int>{};
     for (final voice in voices) {
       if (!seenVoiceIds.add(voice.voiceId)) {
         throw AudioTimingsValidationException([
           'Duplicate audio voiceId configured: ${voice.voiceId}',
         ]);
       }
     }
     ```
   - Replace manual `beginTransaction`/`commitTransaction`/`ROLLBACK` with `dbHelper.transaction(() { ... })`.
   - In `parseAndValidateAudioTimings`: track `final seenBookChapters = <int>{};` so non-contiguous / interleaved chapters are caught immediately:
     ```dart
     if (bookChapter != currentBookChapter) {
       if (currentBookChapter != null && seenBookChapters.contains(bookChapter)) {
         violations.add(
           '$timingsFilePath:$lineNum: chapter $bookChapter appears non-contiguously (interleaved)',
         );
       }
       seenBookChapters.add(bookChapter);
       currentBookChapter = bookChapter;
       prevVerse = 0;
       prevEndMs = null;
     }
     ```
2. **`database_builder/lib/src/audio_chapter_sizes_table.dart`**:
   - In `createAudioChapterSizesTable`: validate no duplicate `voiceId` across `voices` (throwing `AudioChapterSizesValidationException(['Duplicate audio voiceId configured: ${voice.voiceId}'])`).
   - Replace manual `beginTransaction`/`commitTransaction`/`ROLLBACK` with `dbHelper.transaction(() { ... })`.

---

### Step 11: Clean Up `database_builder/lib/src/language/transliterate.dart` (`AUD-60`)

Modify **`database_builder/lib/src/language/transliterate.dart`**:
1. In `_hReplacements`, remove the two dead entries `'Ἱ': 'I'` and `'Ἵ': 'I'` (unreachable because `_directReplacements` already maps `'Ἱ': 'Hi'` and `'Ἵ': 'Hi'` earlier in `transliterateGreek`).
2. In `_directReplacements`, add explicit handling for the Greek undertie/liaison character `'‿': ''` (`\u203F`, appearing on 13 Greek tokens in `original` such as `μή‿` → `mē`, `Ἵνα‿` → `Hina`), so every character in the Greek NT corpus is explicitly handled.

---

### Step 12: Atomic Rebuild Pipeline in `create_database.dart`, `bin/main.dart`, & `bin/import_kokoro_audio.dart` (`AUD-54`)

1. **`database_builder/lib/src/create_database.dart`**:
   - Accept optional `{String outputPath = 'database.db', String? syncAssetPath}`:
     ```dart
     import 'dart:io';
     ...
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
     ```
2. **`database_builder/bin/main.dart`**:
   ```dart
   import 'package:database_builder/src/create_database.dart';

   Future<void> main(List<String> arguments) async {
     final syncAsset = arguments.contains('--sync-asset');
     await createDatabase(
       syncAssetPath: syncAsset ? '../flutter_app/assets/database/database.db' : null,
     );
   }
   ```
3. **`database_builder/bin/import_kokoro_audio.dart`**:
   - Delete `const String _defaultCorpusRoot = '/Users/suragch/Dev/ethnosdev/public_domain/bsb-audio/output';`.
   - Resolve `corpusRoot` from CLI arg (`args.first` or `--corpus-root=<path>`) falling back to `Platform.environment['BSB_AUDIO_CORPUS_ROOT']`:
     ```dart
     String? corpusRoot;
     for (final arg in args) {
       if (arg.startsWith('--corpus-root=')) {
         corpusRoot = arg.substring('--corpus-root='.length).trim();
       } else if (!arg.startsWith('-')) {
         corpusRoot = arg.trim();
       }
     }
     corpusRoot ??= Platform.environment['BSB_AUDIO_CORPUS_ROOT']?.trim();
     if (corpusRoot == null || corpusRoot.isEmpty) {
       stderr.writeln(
         'Usage: dart run bin/import_kokoro_audio.dart <corpus_root>\n'
         '   or: BSB_AUDIO_CORPUS_ROOT=/path/to/output dart run bin/import_kokoro_audio.dart',
       );
       exitCode = 64;
       return;
     }
     ```

---

### Step 13: Update `database_builder/pubspec.yaml` & Documentation (`AUD-60`)

1. **`database_builder/pubspec.yaml`**:
   - Update `description: Build tool and shared schema for the Berean Standard Bible SQLite database.`
   - Update `sdk: ^3.14.0` (matching `flutter_app/pubspec.yaml`).
   - Add `crypto: ^3.0.7` under `dev_dependencies` (already resolved in `pubspec.lock`, used by the SHA-256 parity test).
2. **`database_builder/lib/src/utils/paratext_markers.md`**:
   - Add a brief note under `\d` noting that Habakkuk 3:19's postscript retains `verse = 19` (`35003019`), and under `\qa` / `\mr` noting they are included in `Schema.nonVerseFormats`.
3. **`docs/howto_update_bsb_text.md`**:
   - Document `dart run bin/main.dart --sync-asset` (atomic `.tmp` build + asset copy), updating `Schema.databaseVersion` in `database_builder/lib/src/schema.dart` (instead of manually editing `_databaseVersion` in `flutter_app`), and note the Num 6:23 (`sons: This`) and Jer 29:19 (`LORD, which`) repairs.

---

### Step 14: Minimal `flutter_app/lib/infrastructure/database.dart` v39 Adapter

Modify **`flutter_app/lib/infrastructure/database.dart`** so `flutter_app` works seamlessly with `v39` on W7 before W5 lands:

1. **Bump `_databaseVersion`:**
   ```dart
   static const _databaseVersion = Schema.databaseVersion; // 39
   ```
2. **Update `getLexiconContent` (`AUD-19`):**
   - Guard `if (strongsNumber <= 0) return null;`.
   - Join `lexicon_content`, remove `LIMIT 1`, deduplicate by `content_id` while ordering deterministically by `MIN(e._id) ASC`, and concatenate multiple homograph entries with `\n\n---\n\n`.
   - Add symmetric Hebrew ↔ Aramaic fallback when the primary OT language returns empty:
     ```dart
     Future<String?> getLexiconContent(
       Language language,
       int strongsNumber,
     ) async {
       if (strongsNumber <= 0) return null;

       Future<List<Map<String, Object?>>> queryLang(int langId) {
         return _database.rawQuery(
           'SELECT c.${Schema.lexContentColContent} AS content, '
           'MIN(e.${Schema.lexColId}) AS first_id '
           'FROM ${Schema.lexiconEntryTable} e '
           'JOIN ${Schema.lexiconContentTable} c '
           'ON e.${Schema.lexColContentId} = c.${Schema.lexContentColId} '
           'WHERE e.${Schema.lexColLanguage} = ? AND e.${Schema.lexColStrongs} = ? '
           'GROUP BY c.${Schema.lexContentColId} '
           'ORDER BY first_id ASC',
           [langId, strongsNumber],
         );
       }

       var results = await queryLang(language.id);
       if (results.isEmpty &&
           (language == Language.hebrew || language == Language.aramaic)) {
         final fallbackLang = language == Language.hebrew
             ? Language.aramaic
             : Language.hebrew;
         results = await queryLang(fallbackLang.id);
       }

       if (results.isEmpty) return null;
       return results
           .map((r) => r['content'] as String)
           .where((s) => s.isNotEmpty)
           .join('\n\n---\n\n');
     }
     ```
3. **Update `getLexiconContentByLemma` (`AUD-20`):**
   3-tier indexed lookup with symmetric Hebrew ↔ Aramaic fallback preferring primary language:
   ```dart
   static final RegExp _hebrewCharsRegex = RegExp(r'[\u0590-\u05FF]');

   static String _escapeLike(String input) => input
       .replaceAll(r'\', r'\\')
       .replaceAll('%', r'\%')
       .replaceAll('_', r'\_');

   Future<String?> getLexiconContentByLemma(
     Language? language,
     String lemma,
   ) async {
     final cleanLemma = lemma.trim();
     if (cleanLemma.isEmpty) return null;

     final List<int> candidateLangs;
     if (language == Language.hebrew) {
       candidateLangs = [Language.hebrew.id, Language.aramaic.id];
     } else if (language == Language.aramaic) {
       candidateLangs = [Language.aramaic.id, Language.hebrew.id];
     } else if (language == Language.greek) {
       candidateLangs = [Language.greek.id];
     } else {
       candidateLangs = _hebrewCharsRegex.hasMatch(cleanLemma)
           ? [Language.hebrew.id, Language.aramaic.id]
           : [Language.greek.id];
     }

     String? joinRows(List<Map<String, Object?>> rows) {
       if (rows.isEmpty) return null;
       final contents = rows
           .map((r) => r['content'] as String)
           .where((s) => s.isNotEmpty)
           .toList();
       return contents.isEmpty ? null : contents.join('\n\n---\n\n');
     }

     // Tier 1: Exact `lemma = ?` using `idx_lex_lemma`, preferring primary language.
     for (final langId in candidateLangs) {
       final rows = await _database.rawQuery(
         'SELECT c.${Schema.lexContentColContent} AS content, '
         'MIN(e.${Schema.lexColId}) AS first_id '
         'FROM ${Schema.lexiconEntryTable} e '
         'JOIN ${Schema.lexiconContentTable} c '
         'ON e.${Schema.lexColContentId} = c.${Schema.lexContentColId} '
         'WHERE e.${Schema.lexColLemma} = ? AND e.${Schema.lexColLanguage} = ? '
         'GROUP BY c.${Schema.lexContentColId} '
         'ORDER BY first_id ASC',
         [cleanLemma, langId],
       );
       final joined = joinRows(rows);
       if (joined != null) return joined;
     }

     // Tier 2: Normalized `lemma_norm = ?` using `idx_lex_lemma_norm`.
     for (final langId in candidateLangs) {
       final norm = normalizeLexiconLemma(cleanLemma, langId);
       if (norm.isEmpty) continue;
       final rows = await _database.rawQuery(
         'SELECT c.${Schema.lexContentColContent} AS content, '
         'MIN(e.${Schema.lexColId}) AS first_id '
         'FROM ${Schema.lexiconEntryTable} e '
         'JOIN ${Schema.lexiconContentTable} c '
         'ON e.${Schema.lexColContentId} = c.${Schema.lexContentColId} '
         'WHERE e.${Schema.lexColLanguage} = ? AND e.${Schema.lexColLemmaNorm} = ? '
         'GROUP BY c.${Schema.lexContentColId} '
         'ORDER BY first_id ASC',
         [langId, norm],
       );
       final joined = joinRows(rows);
       if (joined != null) return joined;
     }

     // Tier 3: Escaped LIKE fallback only if Tiers 1-2 miss.
     final escaped = '%${_escapeLike(cleanLemma)}%';
     for (final langId in candidateLangs) {
       final rows = await _database.rawQuery(
         'SELECT c.${Schema.lexContentColContent} AS content '
         'FROM ${Schema.lexiconEntryTable} e '
         'JOIN ${Schema.lexiconContentTable} c '
         'ON e.${Schema.lexColContentId} = c.${Schema.lexContentColId} '
         'WHERE e.${Schema.lexColLanguage} = ? '
         "AND e.${Schema.lexColLemma} LIKE ? ESCAPE '\\' "
         'ORDER BY LENGTH(e.${Schema.lexColLemma}) ASC, e.${Schema.lexColId} ASC '
         'LIMIT 1',
         [langId, escaped],
       );
       final joined = joinRows(rows);
       if (joined != null) return joined;
     }

     return null;
   }
   ```
   *(Edge case note: If `language == null`, `candidateLangs` infers `[0, 1]` for Hebrew characters and `[2]` for Greek, preventing cross-script collisions while keeping every query indexed!)*
4. **Update `getSectionHeadings` (`AUD-49`) & SQL format filters:**
   - Replace `AND v.${Schema.colFormat} NOT IN ('s1', 's2', 'r', 'd', 'ms', 'b')` in `getSectionHeadings` with `AND v.${Schema.colFormat} NOT IN (${Schema.nonVerseFormatsSql})` (adding `'qa'` and `'mr'` so Psalm 119's `"Your Word Is a Lamp to My Feet"` resolves `verse: 1` instead of `0`).
   - Also replace the hardcoded format lists in `_populateSearchTable`, `searchVerses`, and `getVerseText` with `(${Schema.nonVerseFormatsSql})`.

---

### Step 15: Rebuild `database.db` (`v39`) and Sync Asset

Run from `database_builder/`:
```bash
dart run bin/main.dart --sync-asset
```
Verify:
- `database_builder/database.db` and `flutter_app/assets/database/database.db` have identical SHA-256 digests.
- `sqlite3 database_builder/database.db "PRAGMA user_version;"` prints `39`.
- Installed size drops from 64.23 MiB to ~57–58 MiB.

---

## 5. Automated Test Plan (`AUD-55` DB Builder)

### 5.1 Rename & Expand `database_builder/test/lexicon_parser_test.dart`
- **Delete** `database_builder/test/test_bdb_clean.dart` (currently silently skipped by `dart test`) and **create** `database_builder/test/lexicon_parser_test.dart`.
- Tests to include:
  1. **BDB full-corpus hygiene:** Iterate all 10,022 lines of `lexicon/unabridged-BDB-Hebrew-lexicon.csv` through `BdbParser.cleanHtmlToMarkdown`:
     - Zero matches for `onclick|reflink|<ref\b|<lookup\b|placeholder\d|<checkingNeeded|<wrongReferenceRemoved|&emsp|&ensp|&nbsp|&thinsp|\\&`.
     - Zero matches for `<div\b|</div|<b>|</b>|<sup>|</sup>|<sub>|</sub>|\*{4,}`.
     - Every `ref:(\d+)` link satisfies `1 <= (packed ~/ 1000000) <= 66` (zero book IDs 67/70).
  2. **BDB curated Strong's supplement:** Parse `BdbParser.parseFile(...)` and assert H5375 (`נָשָׂא`), H4725 (`מָקוֺם`), H5668, H553, H4138, H5503, H8133 (Aramaic), H887, H4118, H8646, H8419, H5858, H4756 (Aramaic) are all present.
  3. **Abbott-Smith OSIS parser & supplement:**
     - Unit-test `AbbottSmithParser.parseCanonicalOsisToPackedStart`:
       - `'Matt.26.26-Matt.26.28'` → `40026026`
       - `'1Cor.10:2'` → `46010002`
       - `'LXX:Ps.30.4'` → `19030004`
       - `'Mark14.39'` → `41014039`
       - `'1Cor15.29'` → `46015029`
       - `'Emph.3.16'` → `49003016`
       - `'Gen.16'` → `1016001`
       - `'Sir.42.14'`, `'2Macc.7.20'`, `'Wis.5.22'`, `'Tob.12.13'`, `'2.1'`, `'9.18'` → `null`
     - Parse full `lexicon/abbott-smith.tei.xml` and assert:
       - Zero `ref:` links have non-numeric targets (`RegExp(r'\]\(ref:(?!\d+\))')` has 0 matches across all records — proving zero broken canonical OSIS or dead Apocrypha `ref:` links!).
       - Curated Strong's G4412, G680, G4386, G5305, G3428, G1573, G3755, G4823, G5071 are all present.
  4. **`normalizeLexiconLemma` unit tests:** Hebrew pointed vs unpointed (`'אֵל'` == `'אל'`, `'בַּעֲבוּר'` == `'בעבור'`), control chars (`'יֶ\x98שֶׁבְאָב'` → `'ישבאב'`), Greek polytonic/hyphens/apostrophes (`'ἀγαπάω'` == `'αγαπαω'`, `'συμ-βουλεύω'` == `'συμβουλευω'`, `'Ἅγαρ'` == `'αγαρ'`).

### 5.2 Expand `database_builder/test/database_test.dart`
Update existing tests affected by v39 schema and add new invariant tests:
1. **All tables exist:** Add `Schema.audioChapterSizesTable`, `Schema.lexiconContentTable`, `Schema.lexiconEntryTable`, `Schema.verseSearchTable`.
2. **`PRAGMA user_version`:** Assert `db.select('PRAGMA user_version;').first.values.first == Schema.databaseVersion`.
3. **No `AUTOINCREMENT` / `sqlite_sequence`:** Assert `sqlite_master` has zero tables with `AUTOINCREMENT` and `sqlite_sequence` does not exist.
4. **Strict monotonic `bible.reference`:** Remove the `AND ref != 35003000` exception on line 225 — assert `outOfOrder == 0` across the entire `bible` table; verify Hab 3:19 `\d` row has `reference == 35003019`.
5. **Num 6:23 & Jer 29:19 hygiene:** Assert Num 6:23 (`4006023`) contains `'sons: This'` and not `'sons:This'`; Jer 29:19 (`24029019`) contains `'LORD, which'` and not `'LORD,which'`; zero main-text matches for `RegExp(r'[A-Za-z][,:;][A-Za-z]')`.
6. **Psalm 119 section heading:** Run the `getSectionHeadings` query with `Schema.nonVerseFormatsSql` for book 19 (`19119000`) and assert `next_ref % 1000 == 1`.
7. **`WITHOUT ROWID` `interlinear` & per-verse `_id`:**
   - Replace the old `LAG(reference) OVER (ORDER BY _id)` test with:
     - `sqlite_master` SQL for `interlinear` contains `WITHOUT ROWID` and `PRIMARY KEY (reference, _id)`.
     - Every `reference` in `interlinear` has sequential `_id` starting at 1 with no gaps (`MIN(_id) = 1 AND MAX(_id) = COUNT(*)`).
   - Update index test: assert `idx_il_strongs` and `idx_il_original` exist and `idx_il_ref` does NOT exist.
   - **`EXPLAIN QUERY PLAN` assertions:**
     - `SELECT * FROM interlinear WHERE reference = 1001001 ORDER BY _id` → plan contains `USING PRIMARY KEY`.
     - `SELECT DISTINCT reference FROM interlinear WHERE language = 0 AND strongs = 430 ORDER BY reference` → plan contains `USING COVERING INDEX idx_il_strongs`.
     - `SELECT DISTINCT reference FROM interlinear WHERE original = 1 ORDER BY reference` → plan contains `USING COVERING INDEX idx_il_original`.
     - `SELECT c.content FROM lexicon_entry e JOIN lexicon_content c ON e.content_id = c._id WHERE e.language = 0 AND e.lemma_norm = 'אל'` → plan contains `USING INDEX idx_lex_lemma_norm`.
8. **`interlinear LEFT JOIN pos` parity & Matt 3:11 recovery:**
   - Assert `COUNT(*)` of `interlinear` equals `COUNT(*)` of `interlinear JOIN original JOIN english LEFT JOIN pos`.
   - Assert Matt 3:11 (`40003011`) `ὑμᾶς` has `pos.name == 'PPro-A2P'`.
9. **Lexicon deduplication, Strong's coverage threshold, and `lex:` resolution rate:**
   - Update `lexicon content is readable markdown text` test to `JOIN lexicon_content`.
   - Assert `COUNT(*) FROM lexicon_content < COUNT(*) FROM lexicon_entry` (deduplication active).
   - Assert missing used `(language, strongs)` tokens (with symmetric Hebrew↔Aramaic fallback) `<= 100` tokens and `<= 45` distinct keys.
   - Assert `lex:` cross-link resolution via Tier 1 (`lemma`) + Tier 2 (`lemma_norm`) with symmetric Hebrew↔Aramaic fallback resolves `>= 99.0%` of all `lex:` links in `lexicon_content`.
10. **SHA-256 Asset Parity Test:**
    - Compute SHA-256 of `database.db` and `../flutter_app/assets/database/database.db` using `package:crypto/crypto.dart` (`sha256.bind(file.openRead()).first`) and assert equality (fail with actionable message telling developer to run `dart run bin/main.dart --sync-asset`).

### 5.3 Expand Audio & Transliterate Tests
- **`database_builder/test/audio_timings_table_test.dart`**: Add tests rejecting non-contiguous/interleaved chapters and duplicate `voiceId`s.
- **`database_builder/test/audio_chapter_sizes_table_test.dart`**: Add test rejecting duplicate `voiceId`s.
- **`database_builder/test/language_test.dart`**: Add `transliterateGreek` assertions for `'μή‿' == 'mē'` and `'Ἵνα‿' == 'Hina'`.

### 5.4 Expand `flutter_app/test/real_db_usfm_integration_test.dart`
Add real-DB tests verifying the minimal `v39` adapter in `DatabaseHelper`:
- `getLexiconContent(Language.hebrew, 5375)` returns non-null content containing `נָשָׂא`.
- `getLexiconContent(Language.hebrew, 4725)` returns non-null content containing `מָקוֺם`.
- `getLexiconContent(Language.greek, 4412)` returns non-null content containing `πρῶτος`.
- `getLexiconContent(Language.hebrew, 2416)` concatenates multiple homographs separated by `\n\n---\n\n`.
- `getLexiconContent(Language.hebrew, -1)` returns `null`.
- `getLexiconContentByLemma(Language.hebrew, 'אֵל')` returns the entry for `אֵל` (NOT `אֲבִיאֵל`).
- `getLexiconContentByLemma(Language.hebrew, 'אל')` (unpointed) resolves via `lemma_norm`.
- `getLexiconContentByLemma(Language.aramaic, 'אלה')` resolves via symmetric fallback / `lemma_norm`.
- `getSectionHeadings(19)` returns `verse == 1` (not `0`) for Psalm 119's `"Your Word Is a Lamp to My Feet"`.

---

## 6. Verification & Acceptance Checklist

Run every command below and confirm all pass with zero warnings/errors:

```bash
# 1. Rebuild database.db (v39) atomically and sync to flutter_app assets
cd database_builder && dart run bin/main.dart --sync-asset

# 2. Verify SQLite version, size, indexes, and EXPLAIN QUERY PLAN
sqlite3 database_builder/database.db "PRAGMA user_version;"
# Expected: 39

sqlite3 database_builder/database.db "EXPLAIN QUERY PLAN SELECT DISTINCT reference FROM interlinear WHERE language = 0 AND strongs = 430 ORDER BY reference;"
# Expected: contains "USING COVERING INDEX idx_il_strongs"

sqlite3 database_builder/database.db "EXPLAIN QUERY PLAN SELECT DISTINCT reference FROM interlinear WHERE original = 1 ORDER BY reference;"
# Expected: contains "USING COVERING INDEX idx_il_original"

sqlite3 database_builder/database.db "EXPLAIN QUERY PLAN SELECT c.content FROM lexicon_entry e JOIN lexicon_content c ON e.content_id = c._id WHERE e.language = 0 AND e.lemma_norm = 'אל';"
# Expected: contains "USING INDEX idx_lex_lemma_norm"

# 3. Verify SHA-256 parity between builder output and bundled Flutter asset
shasum -a 256 database_builder/database.db flutter_app/assets/database/database.db
# Expected: identical digests; file size ~57-58 MiB (down from 64.2 MiB)

# 4. Run static analysis and full test suites in both packages
cd database_builder && dart analyze
cd database_builder && dart test
cd flutter_app && flutter analyze
cd flutter_app && flutter test
```

### Final Acceptance Criteria
- [ ] `Schema.databaseVersion == 39` and `PRAGMA user_version == 39`
- [ ] `database.db` installed size reduced by ~6–7 MB and zipped size reduced by ~1–2 MB (zero per-row zlib)
- [ ] `interlinear` is `WITHOUT ROWID` with `PRIMARY KEY (reference, _id)` and non-partial covering indexes `idx_il_strongs` and `idx_il_original` (`idx_il_ref` dropped)
- [ ] `lexicon_content` deduplicates Markdown content and `lexicon_entry.lemma_norm` resolves `>= 99%` of all `lex:` cross-links via index
- [ ] Zero raw `<div`, `<b>`, `<sup>`, `******`, non-canonical `ref:` book IDs, or broken canonical OSIS links in `lexicon_content`
- [ ] Matt 3:11 `ὑμᾶς` has `pos = PPro-A2P`; Num 6:23 (`sons: This`) and Jer 29:19 (`LORD, which`) fixed; Psalm 119 heading resolves to `verse: 1`
- [ ] `database_builder/test/lexicon_parser_test.dart` runs under `dart test` (`test_bdb_clean.dart` removed)
- [ ] `dart analyze`, `dart test`, `flutter analyze`, and `flutter test` all pass 100%
