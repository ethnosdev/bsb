import 'dart:async';

import 'package:path/path.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'annotation_backup.dart';
import 'annotation_models.dart';
import 'database_paths.dart';
import 'playlist_models.dart';
import 'reading_plan_models.dart';
import 'reading_plan_service.dart';

class AnnotationDatabaseHelper {
  static const _databaseName = "user_annotations.db";
  static const _databaseVersion = 5;

  final String? _databasePathOverride;
  final Future<String> Function()? _databasesPathProvider;
  final DatabaseFactory _databaseFactory;

  AnnotationDatabaseHelper({
    String? databasePath,
    this._databasesPathProvider,
    DatabaseFactory? databaseFactory,
  }) : _databasePathOverride = databasePath,
       _databaseFactory = databaseFactory ?? databaseFactoryFfi;

  Database? _db;
  Future<Database>? _initFuture;

  Future<Database> get database {
    if (_db != null && _db!.isOpen) return Future.value(_db!);
    return _initFuture ??= _initDatabase().then(
      (db) {
        _db = db;
        return db;
      },
      onError: (Object error, StackTrace stackTrace) {
        _initFuture = null;
        Error.throwWithStackTrace(error, stackTrace);
      },
    );
  }

  Future<void> _onConfigure(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
    await db.execute('PRAGMA busy_timeout = 5000');
    await db.execute('PRAGMA journal_mode = WAL');
    await db.execute('PRAGMA synchronous = NORMAL');
  }

  Future<void> _onDowngrade(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    throw StateError(
      'Refusing to downgrade $_databaseName from v$oldVersion to v$newVersion',
    );
  }

  Future<Database> _initDatabase() async {
    final String path;
    if (_databasePathOverride != null) {
      path = _databasePathOverride;
    } else {
      final dbPath = await (_databasesPathProvider?.call() ??
          resolveDatabasesPath());
      path = join(dbPath, _databaseName);
    }

    return await _databaseFactory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: _databaseVersion,
        onConfigure: _onConfigure,
        onCreate: _onCreate,
        onUpgrade: _onUpgrade,
        onDowngrade: _onDowngrade,
      ),
    );
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE highlights (
        id TEXT PRIMARY KEY,
        book_id INTEGER NOT NULL,
        chapter INTEGER NOT NULL,
        start_word_id INTEGER NOT NULL,
        end_word_id INTEGER NOT NULL,
        color INTEGER NOT NULL,
        text TEXT,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE INDEX idx_highlights_book_chapter 
      ON highlights(book_id, chapter)
    ''');

    await db.execute('''
      CREATE TABLE notes (
        id TEXT PRIMARY KEY,
        book_id INTEGER NOT NULL,
        chapter INTEGER NOT NULL,
        start_word_id INTEGER NOT NULL,
        end_word_id INTEGER NOT NULL,
        content TEXT NOT NULL,
        passage_text TEXT,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE INDEX idx_notes_book_chapter 
      ON notes(book_id, chapter)
    ''');

    await _createPlaylistTables(db);
    await _createReadingPlanTables(db);
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await _createPlaylistTables(db);
    }
    if (oldVersion < 3) {
      try {
        await db.execute(
          'ALTER TABLE playlist_items ADD COLUMN note_title TEXT',
        );
      } catch (_) {}
    }
    if (oldVersion < 4) {
      try {
        await db.execute(
          'ALTER TABLE playlist_items ADD COLUMN start_word_id INTEGER',
        );
      } catch (_) {}
      try {
        await db.execute(
          'ALTER TABLE playlist_items ADD COLUMN end_word_id INTEGER',
        );
      } catch (_) {}
    }
    if (oldVersion < 5) {
      await _createReadingPlanTables(db);
    }
  }

  Future<void> _createPlaylistTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS playlists (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS playlist_items (
        id TEXT PRIMARY KEY,
        playlist_id TEXT NOT NULL,
        type TEXT NOT NULL,
        book_id INTEGER,
        chapter INTEGER,
        verse INTEGER,
        end_chapter INTEGER,
        end_verse INTEGER,
        start_word_id INTEGER,
        end_word_id INTEGER,
        note_title TEXT,
        note_text TEXT,
        order_index INTEGER NOT NULL,
        FOREIGN KEY (playlist_id) REFERENCES playlists(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_playlist_items_order 
      ON playlist_items(playlist_id, order_index)
    ''');
  }

  // Highlights CRUD
  Future<List<Highlight>> getHighlightsForChapter(
    int bookId,
    int chapter,
  ) async {
    final db = await database;
    final maps = await db.query(
      'highlights',
      where: 'book_id = ? AND chapter = ?',
      whereArgs: [bookId, chapter],
      orderBy: 'start_word_id ASC',
    );
    return maps.map((m) => Highlight.fromMap(m)).toList();
  }

  Future<List<Highlight>> getAllHighlights({
    String orderBy = 'updated_at DESC',
  }) async {
    final db = await database;
    final maps = await db.query('highlights', orderBy: orderBy);
    return maps.map((m) => Highlight.fromMap(m)).toList();
  }

  Future<void> insertHighlight(Highlight highlight) async {
    final db = await database;
    await db.insert(
      'highlights',
      highlight.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> updateHighlight(Highlight highlight) async {
    final db = await database;
    await db.update(
      'highlights',
      highlight.toMap(),
      where: 'id = ?',
      whereArgs: [highlight.id],
    );
  }

  Future<void> updateHighlightText(String id, String text) async {
    final db = await database;
    await db.update(
      'highlights',
      {'text': text},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> deleteHighlight(String id) async {
    final db = await database;
    await db.delete('highlights', where: 'id = ?', whereArgs: [id]);
  }

  Future<Highlight?> getHighlightById(String id) async {
    final db = await database;
    final maps = await db.query(
      'highlights',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (maps.isEmpty) return null;
    return Highlight.fromMap(maps.first);
  }

  Future<void> clearAllHighlights() async {
    final db = await database;
    await db.delete('highlights');
  }

  Future<void> batchInsertHighlights(List<Highlight> highlights) async {
    if (highlights.isEmpty) return;
    final db = await database;
    final batch = db.batch();
    for (final h in highlights) {
      batch.insert(
        'highlights',
        h.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  // Notes CRUD
  Future<List<Note>> getNotesForChapter(int bookId, int chapter) async {
    final db = await database;
    final maps = await db.query(
      'notes',
      where: 'book_id = ? AND chapter = ?',
      whereArgs: [bookId, chapter],
      orderBy: 'start_word_id ASC',
    );
    return maps.map((m) => Note.fromMap(m)).toList();
  }

  Future<List<Note>> getAllNotes({String orderBy = 'updated_at DESC'}) async {
    final db = await database;
    final maps = await db.query('notes', orderBy: orderBy);
    return maps.map((m) => Note.fromMap(m)).toList();
  }

  Future<Note?> getNoteById(String id) async {
    final db = await database;
    final maps = await db.query(
      'notes',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (maps.isEmpty) return null;
    return Note.fromMap(maps.first);
  }

  Future<void> insertNote(Note note) async {
    final db = await database;
    await db.insert(
      'notes',
      note.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> updateNote(Note note) async {
    final db = await database;
    await db.update(
      'notes',
      note.toMap(),
      where: 'id = ?',
      whereArgs: [note.id],
    );
  }

  Future<void> updateNotePassageText(String id, String text) async {
    final db = await database;
    await db.update(
      'notes',
      {'passage_text': text},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> deleteNote(String id) async {
    final db = await database;
    await db.delete('notes', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> clearAllNotes() async {
    final db = await database;
    await db.delete('notes');
  }

  Future<void> batchInsertNotes(List<Note> notes) async {
    if (notes.isEmpty) return;
    final db = await database;
    final batch = db.batch();
    for (final n in notes) {
      batch.insert(
        'notes',
        n.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  // Playlists CRUD
  Future<List<Playlist>> getAllPlaylists() async {
    final db = await database;
    final playlistMaps = await db.query(
      'playlists',
      orderBy: 'updated_at DESC',
    );
    if (playlistMaps.isEmpty) return [];

    final itemMaps = await db.query(
      'playlist_items',
      orderBy: 'order_index ASC',
    );

    final itemsByPlaylist = <String, List<PlaylistItem>>{};
    for (final m in itemMaps) {
      final pid = m['playlist_id'] as String;
      itemsByPlaylist.putIfAbsent(pid, () => []).add(PlaylistItem.fromMap(m));
    }

    return playlistMaps.map((m) {
      final id = m['id'] as String;
      return Playlist.fromMap(m, itemsByPlaylist[id] ?? []);
    }).toList();
  }

  Future<Playlist?> getPlaylistById(String id) async {
    final db = await database;
    final maps = await db.query(
      'playlists',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (maps.isEmpty) return null;

    final itemMaps = await db.query(
      'playlist_items',
      where: 'playlist_id = ?',
      whereArgs: [id],
      orderBy: 'order_index ASC',
    );
    final items = itemMaps.map((m) => PlaylistItem.fromMap(m)).toList();
    return Playlist.fromMap(maps.first, items);
  }

  /// Enforces that at most one plan in [plans] has `isActive == true`.
  ///
  /// Selection priority when multiple plans are marked active:
  /// 1. [preferredActivePlanId] (used in Merge mode to preserve the user's
  ///    current local active plan when the backup also has a different active plan).
  /// 2. Most recent activity (`lastReadAt ?? startedAt` descending), breaking
  ///    ties by `startedAt` descending and then `planId` ascending.
  static List<UserPlanProgress> normalizeActivePlans(
    Iterable<UserPlanProgress> plans, {
    String? preferredActivePlanId,
  }) {
    final list = plans.toList();
    final activePlans = list.where((p) => p.isActive).toList();
    if (activePlans.length <= 1) return list;

    String winnerId;
    if (preferredActivePlanId != null &&
        activePlans.any((p) => p.planId == preferredActivePlanId)) {
      winnerId = preferredActivePlanId;
    } else {
      activePlans.sort((a, b) {
        final aTime = a.lastReadAt ?? a.startedAt;
        final bTime = b.lastReadAt ?? b.startedAt;
        final cmp = bTime.compareTo(aTime);
        if (cmp != 0) return cmp;
        final startCmp = b.startedAt.compareTo(a.startedAt);
        if (startCmp != 0) return startCmp;
        return a.planId.compareTo(b.planId);
      });
      winnerId = activePlans.first.planId;
    }

    return list
        .map(
          (p) => p.isActive && p.planId != winnerId
              ? p.copyWith(isActive: false)
              : p,
        )
        .toList();
  }

  /// Atomically restores [backup] inside a single SQLite transaction.
  ///
  /// If any statement fails, SQLite rolls back all changes across all 5 tables
  /// (`highlights`, `notes`, `playlists`, `playlist_items`,
  /// `reading_plan_progress`).
  Future<AnnotationImportResult> restoreBackupTransaction(
    AnnotationBackup backup, {
    required AnnotationImportMode mode,
  }) async {
    final db = await database;
    return db.transaction((txn) async {
      if (mode == AnnotationImportMode.replace) {
        await txn.delete('highlights');
        await txn.delete('notes');
        await txn.delete('playlist_items');
        await txn.delete('playlists');
        await txn.delete('reading_plan_progress');

        if (backup.highlights.isNotEmpty) {
          final batch = txn.batch();
          for (final h in backup.highlights) {
            batch.insert(
              'highlights',
              h.toMap(),
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
          await batch.commit(noResult: true);
        }

        if (backup.notes.isNotEmpty) {
          final batch = txn.batch();
          for (final n in backup.notes) {
            batch.insert(
              'notes',
              n.toMap(),
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
          await batch.commit(noResult: true);
        }

        for (final p in backup.playlists) {
          await _savePlaylistInTxn(txn, p);
        }

        final dedupedPlans = <String, UserPlanProgress>{};
        for (final rawRp in backup.readingPlans) {
          final incoming = ReadingPlanService.normalizeProgress(rawRp);
          final existing = dedupedPlans[incoming.planId];
          if (existing == null) {
            dedupedPlans[incoming.planId] = incoming;
          } else {
            dedupedPlans[incoming.planId] = ReadingPlanService.normalizeProgress(
              existing.copyWith(
                completedDays: {
                  ...existing.completedDays,
                  ...incoming.completedDays,
                },
                completedReadingIds: {
                  ...existing.completedReadingIds,
                  ...incoming.completedReadingIds,
                },
                startedAt: incoming.startedAt.isBefore(existing.startedAt)
                    ? incoming.startedAt
                    : existing.startedAt,
                lastReadAt: (existing.lastReadAt == null)
                    ? incoming.lastReadAt
                    : (incoming.lastReadAt == null
                          ? existing.lastReadAt
                          : (incoming.lastReadAt!.isAfter(existing.lastReadAt!)
                                ? incoming.lastReadAt
                                : existing.lastReadAt)),
                isActive: existing.isActive || incoming.isActive,
              ),
            );
          }
        }
        final normalizedPlans = normalizeActivePlans(dedupedPlans.values);
        if (normalizedPlans.isNotEmpty) {
          final batch = txn.batch();
          for (final rp in normalizedPlans) {
            batch.insert(
              'reading_plan_progress',
              rp.toMap(),
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
          await batch.commit(noResult: true);
        }

        return AnnotationImportResult(
          highlightsImported: backup.highlights.length,
          notesImported: backup.notes.length,
          playlistsImported: backup.playlists.length,
          readingPlansImported: normalizedPlans.length,
          mode: mode,
        );
      }

      // --- Merge Mode (single transaction) ---

      // 1. Highlights
      final existingHighlightMaps = await txn.query('highlights');
      final existingHighlights = <String, Highlight>{
        for (final m in existingHighlightMaps)
          m['id'] as String: Highlight.fromMap(m),
      };
      int highlightsCount = 0;
      final highlightsToInsert = <Highlight>[];
      for (final h in backup.highlights) {
        final existing = existingHighlights[h.id];
        if (existing == null || !h.updatedAt.isBefore(existing.updatedAt)) {
          highlightsToInsert.add(h);
          existingHighlights[h.id] = h;
          highlightsCount++;
        }
      }
      if (highlightsToInsert.isNotEmpty) {
        final batch = txn.batch();
        for (final h in highlightsToInsert) {
          batch.insert(
            'highlights',
            h.toMap(),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await batch.commit(noResult: true);
      }

      // 2. Notes
      final existingNoteMaps = await txn.query('notes');
      final existingNotes = <String, Note>{
        for (final m in existingNoteMaps) m['id'] as String: Note.fromMap(m),
      };
      int notesCount = 0;
      final notesToInsert = <Note>[];
      for (final n in backup.notes) {
        final existing = existingNotes[n.id];
        if (existing == null || !n.updatedAt.isBefore(existing.updatedAt)) {
          notesToInsert.add(n);
          existingNotes[n.id] = n;
          notesCount++;
        }
      }
      if (notesToInsert.isNotEmpty) {
        final batch = txn.batch();
        for (final n in notesToInsert) {
          batch.insert(
            'notes',
            n.toMap(),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await batch.commit(noResult: true);
      }

      // 3. Playlists
      final existingPlaylistMaps = await txn.query(
        'playlists',
        columns: ['id', 'updated_at'],
      );
      final existingPlaylistUpdatedAt = <String, DateTime>{
        for (final m in existingPlaylistMaps)
          m['id'] as String: DateTime.fromMillisecondsSinceEpoch(
            (m['updated_at'] as num).toInt(),
          ),
      };
      int playlistsCount = 0;
      for (final p in backup.playlists) {
        final existingUpdatedAt = existingPlaylistUpdatedAt[p.id];
        if (existingUpdatedAt == null ||
            !p.updatedAt.isBefore(existingUpdatedAt)) {
          await _savePlaylistInTxn(txn, p);
          existingPlaylistUpdatedAt[p.id] = p.updatedAt;
          playlistsCount++;
        }
      }

      // 4. Reading Plans + legacy ID migration + reconciliation + single-active-plan invariant
      final existingPlanMaps = await txn.query('reading_plan_progress');
      final mergedPlans = <String, UserPlanProgress>{};
      final legacyIdsToDelete = <String>[];
      final touchedPlanIds = <String>{};
      String? existingActivePlanId;
      for (final m in existingPlanMaps) {
        final rawPlan = UserPlanProgress.fromMap(m);
        final canonicalId = ReadingPlanService.canonicalizePlanId(
          rawPlan.planId,
        );
        final normalized = ReadingPlanService.normalizeProgress(rawPlan);
        if (canonicalId != rawPlan.planId) {
          legacyIdsToDelete.add(rawPlan.planId);
          touchedPlanIds.add(canonicalId);
        }
        final prior = mergedPlans[canonicalId];
        if (prior == null) {
          mergedPlans[canonicalId] = normalized;
        } else {
          mergedPlans[canonicalId] = ReadingPlanService.normalizeProgress(
            prior.copyWith(
              completedDays: {
                ...prior.completedDays,
                ...normalized.completedDays,
              },
              completedReadingIds: {
                ...prior.completedReadingIds,
                ...normalized.completedReadingIds,
              },
              startedAt: normalized.startedAt.isBefore(prior.startedAt)
                  ? normalized.startedAt
                  : prior.startedAt,
              lastReadAt: (prior.lastReadAt == null)
                  ? normalized.lastReadAt
                  : (normalized.lastReadAt == null
                        ? prior.lastReadAt
                        : (normalized.lastReadAt!.isAfter(prior.lastReadAt!)
                              ? normalized.lastReadAt
                              : prior.lastReadAt)),
              isActive: prior.isActive || normalized.isActive,
            ),
          );
          touchedPlanIds.add(canonicalId);
        }
        if (mergedPlans[canonicalId]!.isActive &&
            existingActivePlanId == null) {
          existingActivePlanId = canonicalId;
        }
      }

      int readingPlansCount = 0;
      for (final rawRp in backup.readingPlans) {
        final rp = ReadingPlanService.normalizeProgress(rawRp);
        final existing = mergedPlans[rp.planId];
        if (existing == null) {
          mergedPlans[rp.planId] = rp;
          touchedPlanIds.add(rp.planId);
          readingPlansCount++;
        } else {
          final mergedDays = {...existing.completedDays, ...rp.completedDays};
          final mergedReadings = {
            ...existing.completedReadingIds,
            ...rp.completedReadingIds,
          };
          final latestReadAt = (existing.lastReadAt == null)
              ? rp.lastReadAt
              : (rp.lastReadAt == null
                    ? existing.lastReadAt
                    : (rp.lastReadAt!.isAfter(existing.lastReadAt!)
                          ? rp.lastReadAt
                          : existing.lastReadAt));
          mergedPlans[rp.planId] = ReadingPlanService.normalizeProgress(
            existing.copyWith(
              completedDays: mergedDays,
              completedReadingIds: mergedReadings,
              startedAt: rp.startedAt.isBefore(existing.startedAt)
                  ? rp.startedAt
                  : existing.startedAt,
              lastReadAt: latestReadAt,
              isActive: existing.isActive || rp.isActive,
            ),
          );
          touchedPlanIds.add(rp.planId);
          readingPlansCount++;
        }
      }

      final normalizedPlans = normalizeActivePlans(
        mergedPlans.values,
        preferredActivePlanId: existingActivePlanId,
      );
      final planBatch = txn.batch();
      bool hasPlanWrites = false;
      for (final legacyId in legacyIdsToDelete) {
        planBatch.delete(
          'reading_plan_progress',
          where: 'plan_id = ?',
          whereArgs: [legacyId],
        );
        hasPlanWrites = true;
      }
      for (final plan in normalizedPlans) {
        final before = mergedPlans[plan.planId];
        if (touchedPlanIds.contains(plan.planId) ||
            (before != null && before.isActive != plan.isActive)) {
          planBatch.insert(
            'reading_plan_progress',
            plan.toMap(),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          hasPlanWrites = true;
        }
      }
      if (hasPlanWrites) {
        await planBatch.commit(noResult: true);
      }

      return AnnotationImportResult(
        highlightsImported: highlightsCount,
        notesImported: notesCount,
        playlistsImported: playlistsCount,
        readingPlansImported: readingPlansCount,
        mode: mode,
      );
    });
  }

  Future<void> _savePlaylistInTxn(Transaction txn, Playlist playlist) async {
    await txn.insert(
      'playlists',
      playlist.toMap(includeItems: false),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await txn.delete(
      'playlist_items',
      where: 'playlist_id = ?',
      whereArgs: [playlist.id],
    );
    if (playlist.items.isEmpty) return;
    final batch = txn.batch();
    for (int i = 0; i < playlist.items.length; i++) {
      final itemMap = playlist.items[i].toMap();
      itemMap['playlist_id'] = playlist.id;
      itemMap['order_index'] = i;
      batch.insert(
        'playlist_items',
        itemMap,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  Future<void> savePlaylist(Playlist playlist) async {
    final db = await database;
    await db.transaction((txn) async {
      await _savePlaylistInTxn(txn, playlist);
    });
  }

  Future<void> updatePlaylistMetadata(Playlist playlist) async {
    final db = await database;
    final count = await db.update(
      'playlists',
      playlist.toMap(includeItems: false),
      where: 'id = ?',
      whereArgs: [playlist.id],
    );
    if (count == 0) {
      await db.insert(
        'playlists',
        playlist.toMap(includeItems: false),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
  }

  Future<void> deletePlaylist(String id) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete(
        'playlist_items',
        where: 'playlist_id = ?',
        whereArgs: [id],
      );
      await txn.delete('playlists', where: 'id = ?', whereArgs: [id]);
    });
  }

  Future<void> batchInsertPlaylists(List<Playlist> playlists) async {
    for (final p in playlists) {
      await savePlaylist(p);
    }
  }

  Future<void> clearAllPlaylists() async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('playlist_items');
      await txn.delete('playlists');
    });
  }

  Future<void> _createReadingPlanTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS reading_plan_progress (
        plan_id TEXT PRIMARY KEY,
        track_id TEXT NOT NULL,
        pace_id TEXT NOT NULL,
        total_days INTEGER NOT NULL,
        started_at INTEGER NOT NULL,
        last_read_at INTEGER,
        completed_days TEXT NOT NULL,
        completed_readings TEXT NOT NULL,
        is_active INTEGER NOT NULL
      )
    ''');
  }

  Future<List<UserPlanProgress>> getAllPlanProgress() async {
    final db = await database;
    final maps = await db.query('reading_plan_progress');
    return maps.map((m) => UserPlanProgress.fromMap(m)).toList();
  }

  Future<UserPlanProgress?> getPlanProgress(String planId) async {
    final db = await database;
    final maps = await db.query(
      'reading_plan_progress',
      where: 'plan_id = ?',
      whereArgs: [planId],
    );
    if (maps.isEmpty) return null;
    return UserPlanProgress.fromMap(maps.first);
  }

  Future<UserPlanProgress?> getActivePlanProgress() async {
    final db = await database;
    final maps = await db.query(
      'reading_plan_progress',
      where: 'is_active = 1',
      limit: 1,
    );
    if (maps.isEmpty) return null;
    return UserPlanProgress.fromMap(maps.first);
  }

  Future<void> savePlanProgress(UserPlanProgress progress) async {
    final db = await database;
    await db.insert(
      'reading_plan_progress',
      progress.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> setActivePlan(String planId) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.update('reading_plan_progress', {'is_active': 0});
      await txn.update(
        'reading_plan_progress',
        {'is_active': 1},
        where: 'plan_id = ?',
        whereArgs: [planId],
      );
    });
  }

  Future<void> deletePlanProgress(String planId) async {
    final db = await database;
    await db.delete(
      'reading_plan_progress',
      where: 'plan_id = ?',
      whereArgs: [planId],
    );
  }

  Future<void> batchInsertPlanProgress(List<UserPlanProgress> list) async {
    for (final p in list) {
      await savePlanProgress(p);
    }
  }

  Future<void> clearAllPlanProgress() async {
    final db = await database;
    await db.delete('reading_plan_progress');
  }

  Future<void> close() async {
    _initFuture = null;
    if (_db != null && _db!.isOpen) {
      await _db!.close();
      _db = null;
    }
  }
}
