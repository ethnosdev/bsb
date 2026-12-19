import 'dart:convert';
import 'dart:developer';
import 'dart:io';

import 'package:bsb/infrastructure/audio/verse_timings.dart';
import 'package:bsb/infrastructure/bsb_text_localizer.dart';
import 'package:bsb/infrastructure/reference.dart';
import 'package:bsb/infrastructure/search/search_models.dart';
import 'package:bsb/infrastructure/section_heading.dart';
import 'package:bsb/infrastructure/verse_element.dart';
import 'package:bsb/infrastructure/word_cluster.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart';
import 'package:scripture/usfm_core.dart';
import 'package:sqflite/sqflite.dart';
import 'package:database_builder/database_builder.dart';

typedef DatabaseAssetLoader = Future<ByteData> Function(String assetPath);
typedef DatabaseBackupExcluder = Future<void> Function(String path);

class DatabaseHelper {
  static const _databaseName = "database.db";
  static const _databaseVersion = 38;
  static const _copyChunkSize = 256 * 1024; // 256 KiB chunks
  static const MethodChannel _backupChannel = MethodChannel(
    'dev.ethnos.bsb/audio_storage',
  );

  final Future<String> Function()? _databasesPathProvider;
  final DatabaseFactory? _databaseFactoryOverride;
  final DatabaseAssetLoader _assetLoader;
  final DatabaseBackupExcluder? _backupExcluder;
  final bool _isApplePlatform;

  late Database _database;
  bool _isDatabaseOpen = false;
  bool _useBritishSpelling = false;
  final Map<int, Map<int, int>> _audioChapterSizesCache = {};

  DatabaseHelper({
    this._databasesPathProvider,
    DatabaseFactory? databaseFactory,
    DatabaseAssetLoader? assetLoader,
    this._backupExcluder,
    bool? isApplePlatform,
  }) : _databaseFactoryOverride = databaseFactory,
       _assetLoader = assetLoader ?? rootBundle.load,
       _isApplePlatform =
           isApplePlatform ?? (!kIsWeb && (Platform.isIOS || Platform.isMacOS));

  Future<String> _resolveDatabasesPath() =>
      _databasesPathProvider?.call() ??
      (_databaseFactoryOverride?.getDatabasesPath() ?? getDatabasesPath());

  Future<bool> _dbExists(String path) =>
      _databaseFactoryOverride?.databaseExists(path) ?? databaseExists(path);

  Future<void> _deleteDb(String path) =>
      _databaseFactoryOverride?.deleteDatabase(path) ?? deleteDatabase(path);

  Future<Database> _openDb(String path, {int? version}) {
    final factory = _databaseFactoryOverride;
    if (factory != null) {
      return factory.openDatabase(
        path,
        options: OpenDatabaseOptions(version: version),
      );
    }
    return openDatabase(path, version: version);
  }

  Future<void> close() async {
    if (_isDatabaseOpen) {
      await _database.close();
      _isDatabaseOpen = false;
    }
  }

  bool get useBritishSpelling => _useBritishSpelling;

  void setUseBritishSpelling(bool enabled) {
    if (_useBritishSpelling == enabled) return;
    _useBritishSpelling = enabled;
    _chapterWordsCache.clear();
  }

  @visibleForTesting
  void setDatabaseForTesting(Database db) {
    _database = db;
    _isDatabaseOpen = true;
    _chapterWordsCache.clear();
    _audioChapterSizesCache.clear();
  }

  @visibleForTesting
  int get chapterWordsCacheLength => _chapterWordsCache.length;

  String _tmpPath(String path) => '$path.tmp';

  Future<void> _deleteStaleTempFile(String path) async {
    final tmp = File(_tmpPath(path));
    try {
      if (await tmp.exists()) {
        await tmp.delete();
      }
    } catch (_) {}
  }

  Future<bool> _hasCoreBibleTable(Database db) async {
    final rows = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' AND name=? LIMIT 1",
      [Schema.bibleTextTable],
    );
    return rows.isNotEmpty;
  }

  Future<void> _excludeFromBackup(String path) async {
    if (!_isApplePlatform) return;
    try {
      if (_backupExcluder != null) {
        await _backupExcluder(path);
        return;
      }
      await _backupChannel.invokeMethod<void>('excludeFromBackup', {
        'path': path,
      });
    } on MissingPluginException {
      // Expected on Android and headless unit tests.
    } catch (e) {
      log('Failed to exclude database from backup: $e');
    }
  }

  Future<Database> _copyAndOpenFresh(String path) async {
    await _deleteDb(path);
    await _deleteStaleTempFile(path);
    await _copyDatabaseFromAssets(path);
    final db = await _openDb(path, version: _databaseVersion);
    if (!await _hasCoreBibleTable(db)) {
      await db.close();
      throw StateError(
        'Copied database is missing ${Schema.bibleTextTable} table',
      );
    }
    return db;
  }

  Future<void> init() async {
    final databasesPath = await _resolveDatabasesPath();
    final path = join(databasesPath, _databaseName);
    await _deleteStaleTempFile(path);

    final exists = await _dbExists(path);
    Database db;
    if (!exists) {
      log('Creating new copy from asset');
      db = await _copyAndOpenFresh(path);
    } else {
      db = await _openOrRecoverExisting(path);
    }

    _database = db;
    _isDatabaseOpen = true;
    await _excludeFromBackup(path);
    await ensureSearchTableExists();
  }

  Future<Database> _openOrRecoverExisting(String path) async {
    Database? opened;
    try {
      // Open ONCE without version so sqflite does not prematurely overwrite user_version.
      opened = await _openDb(path);
      final currentVersion = await opened.getVersion();
      final validSchema = await _hasCoreBibleTable(opened);
      if (currentVersion == _databaseVersion && validSchema) {
        log('Opening existing database (v$currentVersion)');
        return opened;
      }
      log(
        'Updating database from version $currentVersion to $_databaseVersion '
        '(validSchema=$validSchema)',
      );
      await opened.close();
      opened = null;
      return await _copyAndOpenFresh(path);
    } catch (e, st) {
      log(
        'Database open/validation failed ($e); attempting single clean recovery',
        stackTrace: st,
      );
      if (opened != null) {
        try {
          await opened.close();
        } catch (_) {}
      }
      // Exactly 1 clean recovery attempt; if this also fails (e.g. ENOSPC),
      // propagate so main() displays StartupErrorApp.
      return await _copyAndOpenFresh(path);
    }
  }

  Future<void> _copyDatabaseFromAssets(String path) async {
    await Directory(dirname(path)).create(recursive: true);
    final tmpFile = File(_tmpPath(path));
    await _deleteStaleTempFile(path);

    IOSink? sink;
    Future<void>? sinkDone;
    Object? sinkError;
    try {
      final data = await _assetLoader('assets/database/$_databaseName');
      final totalBytes = data.lengthInBytes;
      if (totalBytes <= 0) {
        throw StateError('Bundled database asset is empty');
      }

      sink = tmpFile.openWrite();
      sinkDone = sink.done.catchError((Object error) {
        sinkError = error;
      });

      var offset = 0;
      while (offset < totalBytes) {
        if (sinkError != null) throw sinkError!;
        final end = (offset + _copyChunkSize < totalBytes)
            ? offset + _copyChunkSize
            : totalBytes;
        final chunk = data.buffer.asUint8List(
          data.offsetInBytes + offset,
          end - offset,
        );
        sink.add(chunk);
        offset = end;
        if (offset % (4 * 1024 * 1024) == 0) {
          await sink.flush();
          if (sinkError != null) throw sinkError!;
        }
      }

      await sink.flush();
      await sink.close();
      await sinkDone;
      sink = null;
      if (sinkError != null) throw sinkError!;

      await tmpFile.rename(path);
    } catch (_) {
      if (sink != null) {
        try {
          await sink.close();
        } catch (_) {}
        if (sinkDone != null) {
          try {
            await sinkDone;
          } catch (_) {}
        }
      }
      await _deleteStaleTempFile(path);
      rethrow;
    }
  }

  Future<List<UsfmLine>> getChapter(int bookId, int chapter) async {
    final (lowerBound, upperBound) = _chapterBounds(bookId, chapter);

    final verses = await _database.query(
      Schema.bibleTextTable,
      columns: [Schema.colReference, Schema.colText, Schema.colFormat],
      where: '${Schema.colReference} >= ? AND ${Schema.colReference} < ?',
      whereArgs: [lowerBound, upperBound],
      orderBy: '${Schema.colId} ASC',
    );

    return verses.map((verse) {
      final format = verse[Schema.colFormat] as String;
      final packedVerse = verse[Schema.colReference] as int;
      final rawText = verse[Schema.colText] as String;
      final text = _useBritishSpelling
          ? BsbTextLocalizer.localize(packedVerse, rawText)
          : rawText;
      return UsfmLine(
        bookChapterVerse: packedVerse,
        text: text,
        format: ParagraphFormat.fromJson(format),
      );
    }).toList();
  }

  final Map<int, Map<int, String>> _chapterWordsCache = {};

  Future<Map<int, String>> getChapterWords(int bookId, int chapter) async {
    final key = bookId * 1000 + chapter;
    final cached = _chapterWordsCache[key];
    if (cached != null) {
      return cached;
    }
    final lines = await getChapter(bookId, chapter);
    final passage = UsfmParser.parse(lines, showHeadings: false);
    final map = <int, String>{};
    for (final p in passage.paragraphs) {
      if (!p.format.isBiblicalText) continue;
      for (final el in p.content) {
        if (el is Word && el.id >= 0) {
          map[el.id] = el.text;
        }
      }
    }
    _chapterWordsCache[key] = map;
    return map;
  }

  Future<String?> getTextForRange({
    required int bookId,
    required int chapter,
    required int startWordId,
    required int endWordId,
  }) async {
    final wordsMap = await getChapterWords(bookId, chapter);
    final words = <String>[];
    for (final entry in wordsMap.entries) {
      if (entry.key >= startWordId && entry.key <= endWordId) {
        words.add(entry.value);
      }
    }
    if (words.isEmpty) return null;
    final buffer = StringBuffer();
    for (final word in words) {
      if (buffer.isNotEmpty && !isPunctuation(word)) {
        buffer.write(' ');
      }
      buffer.write(word);
    }
    return buffer.toString();
  }

  (int, int) _chapterBounds(int bookId, int chapter) {
    const int bookMultiplier = 1000000;
    const int chapterMultiplier = 1000;
    final int lowerBound =
        bookId * bookMultiplier + chapter * chapterMultiplier;
    final int upperBound =
        bookId * bookMultiplier + (chapter + 1) * chapterMultiplier;
    return (lowerBound, upperBound);
  }

  /// Queries per-verse audio timings for [voiceId], [bookId], and [chapter].
  Future<ChapterTimings> getChapterTimings(
    int voiceId,
    int bookId,
    int chapter,
  ) async {
    final (lowerBound, upperBound) = _chapterBounds(bookId, chapter);
    final rows = await _database.query(
      Schema.audioTimingsTable,
      columns: [
        Schema.atColReference,
        Schema.atColStartMs,
        Schema.atColEndMs,
      ],
      where:
          '${Schema.atColVoiceId} = ? AND '
          '${Schema.atColReference} >= ? AND '
          '${Schema.atColReference} < ?',
      whereArgs: [voiceId, lowerBound, upperBound],
      orderBy: '${Schema.atColReference} ASC',
    );
    if (rows.isEmpty) {
      return ChapterTimings.empty(bookId, chapter);
    }
    final verses = rows.map((row) {
      final ref = row[Schema.atColReference] as int;
      final startMs = row[Schema.atColStartMs] as int;
      final endMs = row[Schema.atColEndMs] as int;
      return VerseTiming(
        verse: ref % 1000,
        start: Duration(milliseconds: startMs),
        end: Duration(milliseconds: endMs),
      );
    }).toList();
    return ChapterTimings(bookId: bookId, chapter: chapter, verses: verses);
  }

  Future<int> getVerseCount(int bookId, int chapter) async {
    final (lowerBound, upperBound) = _chapterBounds(bookId, chapter);
    final result = await _database.rawQuery(
      'SELECT MAX(${Schema.colReference}) as max_ref '
      'FROM ${Schema.bibleTextTable} '
      'WHERE ${Schema.colReference} >= ? AND ${Schema.colReference} < ?',
      [lowerBound, upperBound],
    );

    final maxRef = result.first['max_ref'];
    if (maxRef == null) {
      return 0;
    }
    return (maxRef as int) % 1000;
  }

  Future<List<VerseElement>> getOriginalLanguageData(
    Reference reference,
  ) async {
    final result = await _database.rawQuery(
      'SELECT i.${Schema.ilColId} as token_id, '
      'o.${Schema.olColId} as original_id, '
      'o.${Schema.olColWord} as ${Schema.ilColOriginal}, '
      'e.${Schema.engColWord} as ${Schema.ilColEnglish}, '
      'i.${Schema.ilColStrongsNumber}, '
      'p.${Schema.posColName} as ${Schema.ilColPartOfSpeech}, '
      'i.${Schema.ilColLanguage}, '
      'i.${Schema.ilColPunctuation}, '
      'i.${Schema.ilColBsbSort} '
      'FROM ${Schema.interlinearTable} i '
      'JOIN ${Schema.englishTable} e ON i.${Schema.ilColEnglish} = e.${Schema.engColId} '
      'LEFT JOIN ${Schema.partOfSpeechTable} p ON i.${Schema.ilColPartOfSpeech} = p.${Schema.posColId} '
      'JOIN ${Schema.originalLanguageTable} o ON i.${Schema.ilColOriginal} = o.${Schema.olColId} '
      'WHERE i.${Schema.ilColReference} = ? '
      'ORDER BY i.${Schema.ilColId}',
      [reference.packedVerse],
    );
    final htmlTagRegex = RegExp(r'<[^>]+>');
    final words = result.map((row) {
      final text = row[Schema.ilColOriginal] as String;
      final language = Language.fromInt(row[Schema.ilColLanguage] as int);
      final transliteration = (language == Language.greek)
          ? transliterateGreek(text)
          : (language == Language.hebrew || language == Language.aramaic)
          ? transliterateHebrew(text)
          : '';
      final rawPunctuation = row[Schema.ilColPunctuation] as String?;
      final punctuation = rawPunctuation?.replaceAll(htmlTagRegex, '');
      final bsbSort = (row[Schema.ilColBsbSort] as int?) ?? 0;
      final tokenId = (row['token_id'] as int?) ?? 0;
      final originalId = (row['original_id'] as int?) ?? 0;
      final rawEnglish = row[Schema.ilColEnglish] as String;
      final cleanedGloss = rawEnglish
          .replaceAll(htmlTagRegex, ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      final englishGloss = _useBritishSpelling
          ? BsbTextLocalizer.localize(reference.packedVerse, cleanedGloss)
          : cleanedGloss;

      return OriginalWord(
        id: tokenId,
        originalId: originalId,
        language: language,
        word: text,
        transliteration: transliteration,
        englishGloss: englishGloss,
        strongsNumber: row[Schema.ilColStrongsNumber] as int,
        partOfSpeech: (row[Schema.ilColPartOfSpeech] as String?) ?? '',
        punctuation: (punctuation != null && punctuation.trim().isEmpty)
            ? null
            : punctuation,
        bsbSort: bsbSort,
      );
    }).toList();
    return resolveWordClusters(words);
  }

  Future<String?> getLexiconContent(
    Language language,
    int strongsNumber,
  ) async {
    final results = await _database.query(
      Schema.lexiconEntryTable,
      columns: [Schema.lexColContent],
      where: '${Schema.lexColLanguage} = ? AND ${Schema.lexColStrongs} = ?',
      whereArgs: [language.id, strongsNumber],
      limit: 1,
    );
    if (results.isNotEmpty) {
      final raw = results.first[Schema.lexColContent];
      if (raw is Uint8List) {
        return utf8.decode(zlib.decode(raw));
      }
      return raw as String?;
    }
    return null;
  }

  Future<String?> getLexiconContentByLemma(
    Language? language,
    String lemma,
  ) async {
    final cleanLemma = lemma.trim();
    if (cleanLemma.isEmpty) return null;

    final whereClause = language != null
        ? '(${Schema.lexColLanguage} = ? OR ${Schema.lexColLanguage} = ?) AND (${Schema.lexColLemma} = ? OR ${Schema.lexColLemma} LIKE ?)'
        : '(${Schema.lexColLemma} = ? OR ${Schema.lexColLemma} LIKE ?)';
    final whereArgs = language != null
        ? [
            language.id,
            language == Language.hebrew ? Language.aramaic.id : language.id,
            cleanLemma,
            '%$cleanLemma%',
          ]
        : [cleanLemma, '%$cleanLemma%'];

    final results = await _database.query(
      Schema.lexiconEntryTable,
      columns: [Schema.lexColContent],
      where: whereClause,
      whereArgs: whereArgs,
      limit: 1,
    );
    if (results.isNotEmpty) {
      final raw = results.first[Schema.lexColContent];
      if (raw is Uint8List) {
        return utf8.decode(zlib.decode(raw));
      }
      return raw as String?;
    }
    return null;
  }

  Future<List<Reference>> getVersesWithStrongNumber(
    Language language,
    int strongsNumber,
  ) async {
    final result = await _database.rawQuery(
      'SELECT DISTINCT ${Schema.ilColReference} '
      'FROM ${Schema.interlinearTable} '
      'WHERE ${Schema.ilColStrongsNumber} = ? AND ${Schema.ilColLanguage} = ? '
      'ORDER BY ${Schema.ilColReference}',
      [strongsNumber, language.id],
    );

    return result
        .map(
          (row) => Reference.fromVerseId(
            packedInt: row[Schema.ilColReference] as int,
          ),
        )
        .toList();
  }

  Future<List<Reference>> getVersesWithExactWord(int originalId) async {
    final result = await _database.rawQuery(
      'SELECT DISTINCT ${Schema.ilColReference} '
      'FROM ${Schema.interlinearTable} '
      'WHERE ${Schema.ilColOriginal} = ? '
      'ORDER BY ${Schema.ilColReference}',
      [originalId],
    );

    return result
        .map(
          (row) => Reference.fromVerseId(
            packedInt: row[Schema.ilColReference] as int,
          ),
        )
        .toList();
  }

  Future<int> getExactWordCount(int originalId) async {
    final result = await _database.rawQuery(
      'SELECT count(DISTINCT ${Schema.ilColReference}) as c '
      'FROM ${Schema.interlinearTable} '
      'WHERE ${Schema.ilColOriginal} = ?',
      [originalId],
    );
    return (result.first['c'] as int?) ?? 0;
  }

  Future<int> getStrongNumberCount(Language language, int strongsNumber) async {
    final result = await _database.rawQuery(
      'SELECT count(DISTINCT ${Schema.ilColReference}) as c '
      'FROM ${Schema.interlinearTable} '
      'WHERE ${Schema.ilColStrongsNumber} = ? AND ${Schema.ilColLanguage} = ?',
      [strongsNumber, language.id],
    );
    return (result.first['c'] as int?) ?? 0;
  }

  Future<List<UsfmLine>> getRange(Reference reference) async {
    final verses = await _database.query(
      Schema.bibleTextTable,
      columns: [Schema.colReference, Schema.colText, Schema.colFormat],
      where:
          '${Schema.colReference} >= ? '
          'AND ${Schema.colReference} <= ?',
      whereArgs: [
        reference.packedVerse,
        reference.packedEndVerse ?? reference.packedVerse,
      ],
      orderBy: '${Schema.colId} ASC',
    );

    return verses.map((verse) {
      final format = verse[Schema.colFormat] as String;
      final packedVerse = verse[Schema.colReference] as int;
      final rawText = verse[Schema.colText] as String;
      final text = _useBritishSpelling
          ? BsbTextLocalizer.localize(packedVerse, rawText)
          : rawText;
      return UsfmLine(
        bookChapterVerse: packedVerse,
        text: text,
        format: ParagraphFormat.fromJson(format),
      );
    }).toList();
  }

  Future<List<SectionHeading>> getSectionHeadings(int bookId) async {
    const int bookMultiplier = 1000000;
    final int lowerBound = bookId * bookMultiplier;
    final int upperBound = (bookId + 1) * bookMultiplier;

    final results = await _database.rawQuery(
      '''
      SELECT s.${Schema.colReference} as ref,
             s.${Schema.colText} as heading_text,
             s.${Schema.colFormat} as heading_format,
             (SELECT v.${Schema.colReference} FROM ${Schema.bibleTextTable} v
              WHERE v.${Schema.colId} > s.${Schema.colId}
                AND v.${Schema.colFormat} NOT IN ('s1', 's2', 'r', 'd', 'ms', 'b')
              LIMIT 1) as next_ref
      FROM ${Schema.bibleTextTable} s
      WHERE s.${Schema.colReference} >= ? AND s.${Schema.colReference} < ?
        AND s.${Schema.colFormat} IN ('s1', 's2')
      ORDER BY s.${Schema.colId} ASC
      ''',
      [lowerBound, upperBound],
    );

    return results.map((row) {
      final rawHeadingText = row['heading_text'] as String;
      final headingText = _useBritishSpelling
          ? BsbTextLocalizer.localizeHeading(rawHeadingText)
          : rawHeadingText;
      final format = row['heading_format'] as String;
      final nextRef = row['next_ref'] as int?;
      final ref = row['ref'] as int;

      final int chapter;
      final int verse;

      if (nextRef != null) {
        chapter = (nextRef % 1000000) ~/ 1000;
        verse = nextRef % 1000;
      } else {
        chapter = (ref % 1000000) ~/ 1000;
        final rawVerse = ref % 1000;
        verse = rawVerse == 0 ? 1 : rawVerse;
      }

      return SectionHeading(
        bookId: bookId,
        chapter: chapter,
        verse: verse,
        text: headingText,
        format: format,
      );
    }).toList();
  }

  Future<void> ensureSearchTableExists() async {
    final tables = await _database.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' AND name=?",
      [Schema.verseSearchTable],
    );
    if (tables.isEmpty) {
      log("Creating and populating verse search table");
      await _populateSearchTable();
    }
  }

  Future<void> _populateSearchTable() async {
    await _database.execute(Schema.createVerseSearchTable);
    final rows = await _database.rawQuery('''
      SELECT ${Schema.colReference}, ${Schema.colText}
      FROM ${Schema.bibleTextTable}
      WHERE ${Schema.colFormat} NOT IN ('s1', 's2', 'r', 'd', 'ms', 'mr', 'b', 'qa')
        AND ${Schema.colReference} % 1000 != 0
      ORDER BY ${Schema.colId} ASC
    ''');

    final verses = <int, List<String>>{};
    for (final row in rows) {
      final ref = row[Schema.colReference] as int;
      final text = row[Schema.colText] as String;
      final clean = cleanVerseText(text);
      if (clean.isEmpty) continue;
      verses.putIfAbsent(ref, () => []).add(clean);
    }

    final batch = _database.batch();
    for (final entry in verses.entries) {
      final ref = entry.key;
      final fullText = entry.value.join(' ');

      batch.rawInsert(Schema.insertVerseSearch, [ref, fullText]);
    }
    await batch.commit(noResult: true);
    log("Verse search table populated with ${verses.length} verses");
  }

  static const Set<String> _ftsOperatorKeywords = {'AND', 'OR', 'NOT', 'NEAR'};

  static String _sanitizeFtsQuery(String query, {bool isExact = false}) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return '';

    if (isExact) {
      final parsed = ParsedExactQuery.parse(query);
      if (parsed == null) return '';
      return parsed.allowLastWordPrefix
          ? '"${parsed.phrase}*"'
          : '"${parsed.phrase}"';
    }

    final tokens = <String>[];
    final tokenRegex = RegExp(r'"([^"]+)"|(\S+)');
    for (final match in tokenRegex.allMatches(trimmed)) {
      final quoted = match.group(1);
      final unquoted = match.group(2);

      if (quoted != null && quoted.trim().isNotEmpty) {
        final clean = quoted.replaceAll('"', '""').trim();
        tokens.add('"$clean"');
      } else if (unquoted != null) {
        final clean = unquoted.replaceAll(RegExp(r'[^\w]'), '');
        if (clean.isNotEmpty) {
          tokens.add('$clean*');
        }
      }
    }

    if (tokens.isEmpty) return '';
    return tokens.join(' AND ');
  }

  static List<String> _expandPhraseToGroups(
    String rawPhrase, {
    bool allowLastWordPrefix = false,
  }) {
    final clean = rawPhrase
        .replaceAll('"', '')
        .trim()
        .replaceAll(RegExp(r'\s+'), ' ');
    if (!RegExp(r'\w').hasMatch(clean)) return const [];

    final rawWords = clean.split(RegExp(r'\s+'));
    var didAnyExpand = false;
    for (var i = 0; i < rawWords.length; i++) {
      final rawWord = rawWords[i];
      final isLastPrefixWord = allowLastWordPrefix && i == rawWords.length - 1;
      for (final m in RegExp(r'\w+').allMatches(rawWord)) {
        final w = m.group(0)!.toLowerCase();
        final expanded = BsbTextLocalizer.expandFtsToken(
          w,
          isPrefix: isLastPrefixWord,
        );
        if (expanded.length != 1 || expanded.first != w) {
          didAnyExpand = true;
          break;
        }
      }
      if (didAnyExpand) break;
    }

    if (!didAnyExpand) {
      return [allowLastWordPrefix ? '"$clean*"' : '"$clean"'];
    }

    final groups = <String>[];
    for (var i = 0; i < rawWords.length; i++) {
      final rawWord = rawWords[i];
      final isLastPrefixWord = allowLastWordPrefix && i == rawWords.length - 1;
      final parts = RegExp(r'\w+')
          .allMatches(rawWord)
          .map((m) => m.group(0)!)
          .toList();
      if (parts.isEmpty) continue;

      if (parts.length == 1) {
        final word = parts.first;
        if (_ftsOperatorKeywords.contains(word.toUpperCase())) continue;
        final terms = BsbTextLocalizer.expandFtsToken(
          word.toLowerCase(),
          isPrefix: isLastPrefixWord,
        );
        if (terms.isNotEmpty) {
          groups.add(
            isLastPrefixWord
                ? terms.map((t) => '$t*').join(' OR ')
                : terms.join(' OR '),
          );
        }
      } else if (parts.length == 2 && parts[1].length == 1) {
        // Possessive such as "King's" or "God’s": prefix-match stem in FTS4
        // so curly apostrophes indexed inside a single token still match.
        final stem = parts.first;
        if (_ftsOperatorKeywords.contains(stem.toUpperCase())) continue;
        final terms = BsbTextLocalizer.expandFtsToken(
          stem.toLowerCase(),
          isPrefix: true,
        );
        if (terms.isNotEmpty) {
          groups.add(terms.map((t) => '$t*').join(' OR '));
        }
      } else {
        for (final part in parts) {
          if (_ftsOperatorKeywords.contains(part.toUpperCase())) continue;
          final terms = BsbTextLocalizer.expandFtsToken(
            part.toLowerCase(),
            isPrefix: true,
          );
          if (terms.isNotEmpty) {
            groups.add(terms.map((t) => '$t*').join(' OR '));
          }
        }
      }
    }
    return groups;
  }

  /// Builds parenthesis-free FTS4 `MATCH` clauses for [query].
  @visibleForTesting
  static List<String> buildFtsCandidateClauses(
    String query, {
    bool isExact = false,
    bool useBritishSpelling = false,
  }) {
    if (!useBritishSpelling) {
      final legacy = _sanitizeFtsQuery(query, isExact: isExact);
      return legacy.isEmpty ? const [] : [legacy];
    }

    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    if (isExact) {
      final parsed = ParsedExactQuery.parse(query);
      if (parsed == null) return const [];
      return _expandPhraseToGroups(
        parsed.phrase,
        allowLastWordPrefix: parsed.allowLastWordPrefix,
      );
    }

    final groups = <String>[];
    final tokenRegex = RegExp(r'"([^"]+)"|(\S+)');
    for (final match in tokenRegex.allMatches(trimmed)) {
      final quoted = match.group(1);
      final unquoted = match.group(2);
      if (quoted != null && quoted.trim().isNotEmpty) {
        groups.addAll(_expandPhraseToGroups(quoted));
      } else if (unquoted != null) {
        final parts = RegExp(r'\w+')
            .allMatches(unquoted)
            .map((m) => m.group(0)!)
            .toList();
        if (parts.isEmpty) continue;
        final targetParts = (parts.length == 2 && parts[1].length == 1)
            ? [parts.first]
            : parts;
        for (final part in targetParts) {
          if (_ftsOperatorKeywords.contains(part.toUpperCase())) continue;
          final terms = BsbTextLocalizer.expandFtsToken(
            part.toLowerCase(),
            isPrefix: true,
          );
          if (terms.isNotEmpty) {
            groups.add(terms.map((t) => '$t*').join(' OR '));
          }
        }
      }
    }
    return groups;
  }

  Future<List<SearchResult>> searchVerses({
    required String query,
    SearchScope scope = SearchScope.all,
    int? specificBookId,
    int? limit,
    bool isExact = false,
  }) async {
    await ensureSearchTableExists();
    final clauses = buildFtsCandidateClauses(
      query,
      isExact: isExact,
      useBritishSpelling: _useBritishSpelling,
    );
    if (clauses.isEmpty) return [];

    final useIntersect =
        clauses.length > 1 && clauses.any((c) => c.contains(' OR '));
    final List<Object?> args = [];
    final String docIdSubquery;

    if (!useIntersect) {
      args.add(clauses.join(' AND '));
      docIdSubquery =
          'SELECT docid FROM ${Schema.verseSearchTable} '
          'WHERE ${Schema.verseSearchTable} MATCH ?';
    } else {
      docIdSubquery = clauses
          .map(
            (_) =>
                'SELECT docid FROM ${Schema.verseSearchTable} '
                'WHERE ${Schema.verseSearchTable} MATCH ?',
          )
          .join(' INTERSECT ');
      args.addAll(clauses);
    }

    String scopeClause = '';
    switch (scope) {
      case SearchScope.all:
        break;
      case SearchScope.ot:
        scopeClause = 'AND b.${Schema.colReference} < 40000000';
      case SearchScope.nt:
        scopeClause = 'AND b.${Schema.colReference} >= 40000000';
      case SearchScope.book:
        if (specificBookId != null) {
          scopeClause =
              'AND b.${Schema.colReference} >= ? AND b.${Schema.colReference} < ?';
          args.add(specificBookId * 1000000);
          args.add((specificBookId + 1) * 1000000);
        }
    }

    String limitClause = '';
    if (limit != null && limit > 0) {
      limitClause = 'LIMIT ?';
      args.add(limit);
    }

    try {
      final results = await _database.rawQuery('''
        SELECT b.${Schema.colReference}, group_concat(b.${Schema.colText}, ' ') as text
        FROM ${Schema.bibleTextTable} b
        WHERE b.${Schema.colReference} IN (
          $docIdSubquery
        )
          $scopeClause
          AND b.${Schema.colFormat} NOT IN ('s1', 's2', 'r', 'd', 'ms', 'mr', 'b', 'qa')
        GROUP BY b.${Schema.colReference}
        ORDER BY b.${Schema.colReference} ASC
        $limitClause
        ''', args);

      return results.map((row) {
        final refInt = row[Schema.colReference] as int;
        final rawText = row['text'] as String;
        final clean = cleanVerseText(rawText);
        final localized = _useBritishSpelling
            ? BsbTextLocalizer.localize(refInt, clean)
            : clean;
        final ref = Reference.fromVerseId(packedInt: refInt);
        return SearchResult(reference: ref, text: localized);
      }).toList();
    } catch (e) {
      log(
        'Error during search (useBritishSpelling=$_useBritishSpelling, clauses=$clauses): $e',
      );
      return [];
    }
  }

  Future<String?> getVerseText(int reference) async {
    final results = await _database.query(
      Schema.bibleTextTable,
      columns: [Schema.colText],
      where:
          '${Schema.colReference} = ? AND ${Schema.colFormat} NOT IN (\'s1\', \'s2\', \'r\', \'d\', \'ms\', \'mr\', \'b\', \'qa\')',
      whereArgs: [reference],
      orderBy: '${Schema.colId} ASC',
    );
    if (results.isEmpty) return null;
    final rawText = results.map((r) => r[Schema.colText] as String).join(' ');
    final clean = cleanVerseText(rawText);
    if (clean.isEmpty) return null;
    return _useBritishSpelling
        ? BsbTextLocalizer.localize(reference, clean)
        : clean;
  }

  /// Returns a memoized map of `book_chapter` (`bookId * 1000 + chapter`) to
  /// Opus byte sizes from `audio_chapter_sizes` for [voiceId].
  Future<Map<int, int>> getAudioChapterSizes(int voiceId) async {
    final cached = _audioChapterSizesCache[voiceId];
    if (cached != null) return cached;

    final rows = await _database.query(
      Schema.audioChapterSizesTable,
      columns: [Schema.acsColBookChapter, Schema.acsColSizeBytes],
      where: '${Schema.acsColVoiceId} = ?',
      whereArgs: [voiceId],
    );
    final map = <int, int>{
      for (final row in rows)
        row[Schema.acsColBookChapter] as int: row[Schema.acsColSizeBytes] as int,
    };
    _audioChapterSizesCache[voiceId] = map;
    return map;
  }
}
