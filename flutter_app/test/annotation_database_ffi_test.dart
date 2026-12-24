import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bsb/infrastructure/annotation_backup.dart';
import 'package:bsb/infrastructure/annotation_database.dart';
import 'package:bsb/infrastructure/annotation_models.dart';
import 'package:bsb/infrastructure/annotation_service.dart';
import 'package:bsb/infrastructure/playlist_models.dart';
import 'package:bsb/infrastructure/playlist_service.dart';
import 'package:bsb/infrastructure/reading_plan_models.dart';
import 'package:bsb/infrastructure/reading_plan_service.dart';
import 'package:bsb/infrastructure/reference.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/ui/annotations/annotation_file_handler.dart';
import 'package:bsb/ui/playlists/playlist_share_handler.dart';
import 'package:bsb/ui/settings/user_settings.dart';
import 'package:bsb/ui/tabs/tab_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _ThrowingRestoreService extends AnnotationService {
  final AnnotationBackup existingBackup;

  _ThrowingRestoreService({required this.existingBackup});

  @override
  Future<AnnotationBackup> createBackup() async => existingBackup;

  @override
  Future<AnnotationImportResult> restoreBackup(
    AnnotationBackup backup, {
    AnnotationImportMode mode = AnnotationImportMode.merge,
  }) async {
    throw StateError('simulated restore failure');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  Future<({Directory dir, String path, AnnotationDatabaseHelper helper})>
  openTempDb() async {
    final dir = Directory.systemTemp.createTempSync('bsb_ann_ffi_');
    final dbPath = p.join(dir.path, 'user_annotations.db');
    final helper = AnnotationDatabaseHelper(
      databasePath: dbPath,
      databaseFactory: databaseFactoryFfi,
    );
    addTearDown(() async {
      await helper.close();
      if (dir.existsSync()) {
        dir.deleteSync(recursive: true);
      }
    });
    await helper.database;
    return (dir: dir, path: dbPath, helper: helper);
  }

  Highlight makeHighlight(
    String id, {
    int bookId = 1,
    int chapter = 1,
    int start = 1001001001,
    int end = 1001001005,
    HighlightColor color = HighlightColor.yellow,
    String text = 'In the beginning',
    DateTime? updatedAt,
  }) {
    final ts = updatedAt ?? DateTime(2026, 1, 1);
    return Highlight(
      id: id,
      bookId: bookId,
      chapter: chapter,
      startWordId: start,
      endWordId: end,
      color: color,
      text: text,
      createdAt: ts,
      updatedAt: ts,
    );
  }

  Note makeNote(
    String id, {
    int bookId = 43,
    int chapter = 3,
    int start = 43003016001,
    int end = 43003016005,
    String content = 'God so loved',
    String passageText = 'For God so loved',
    DateTime? updatedAt,
  }) {
    final ts = updatedAt ?? DateTime(2026, 1, 1);
    return Note(
      id: id,
      bookId: bookId,
      chapter: chapter,
      startWordId: start,
      endWordId: end,
      content: content,
      passageText: passageText,
      createdAt: ts,
      updatedAt: ts,
    );
  }

  UserPlanProgress makePlan(
    String planId, {
    bool isActive = false,
    Set<int> completedDays = const {1},
    Set<String> completedReadings = const {'1_r1'},
    DateTime? startedAt,
    DateTime? lastReadAt,
  }) {
    return UserPlanProgress(
      planId: planId,
      trackId: 'through_the_bible',
      paceId: 'finish_in_year',
      totalDays: 365,
      startedAt: startedAt ?? DateTime(2026, 1, 1),
      lastReadAt: lastReadAt,
      completedDays: completedDays,
      completedReadingIds: completedReadings,
      isActive: isActive,
    );
  }

  tearDown(() async {
    await getIt.reset();
  });

  group('Real SQLite CRUD & round-trip', () {
    test('highlights, notes, playlists, and reading plans round-trip accurately', () async {
      final ctx = await openTempDb();
      final db = ctx.helper;

      final h = makeHighlight('h1', color: HighlightColor.green);
      await db.insertHighlight(h);
      final hLoaded = await db.getHighlightById('h1');
      expect(hLoaded, isNotNull);
      expect(hLoaded!.color, HighlightColor.green);
      expect(hLoaded.text, 'In the beginning');

      final n = makeNote('n1');
      await db.insertNote(n);
      final nLoaded = await db.getNoteById('n1');
      expect(nLoaded?.content, 'God so loved');

      final pl = Playlist(
        id: 'p1',
        title: 'Cross Chapter Study',
        items: [
          PlaylistItem.reference(
            id: 'i1',
            reference: Reference(
              bookId: 42,
              chapter: 23,
              verse: 50,
              endChapter: 24,
              endVerse: 12,
            ),
            startWordId: 10,
            endWordId: 40,
            orderIndex: 0,
          ),
          PlaylistItem.note(
            id: 'i2',
            noteTitle: 'Intro',
            text: 'Reflect on this.',
            orderIndex: 1,
          ),
        ],
      );
      await db.savePlaylist(pl);
      final plLoaded = await db.getPlaylistById('p1');
      expect(plLoaded, isNotNull);
      expect(plLoaded!.items, hasLength(2));
      expect(plLoaded.items[0].startWordId, 10);
      expect(plLoaded.items[0].endWordId, 40);
      expect(plLoaded.items[0].reference?.endChapter, 24);
      expect(plLoaded.items[1].noteTitle, 'Intro');

      final rp = makePlan('plan_1', isActive: true, completedDays: {1, 2, 3});
      await db.savePlanProgress(rp);
      final rpLoaded = await db.getActivePlanProgress();
      expect(rpLoaded?.planId, 'plan_1');
      expect(rpLoaded?.completedDays, {1, 2, 3});
    });
  });

  group('Real SQLite migrations v1..v4 -> v5', () {
    Future<void> createHighlightsNotes(Database db) async {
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
    }

    test('v1 -> v5 preserves existing rows and creates new tables/columns', () async {
      final dir = Directory.systemTemp.createTempSync('bsb_ann_mig1_');
      final dbPath = p.join(dir.path, 'user_annotations.db');
      addTearDown(() async {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });

      final v1 = await databaseFactoryFfi.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) async {
            await createHighlightsNotes(db);
            await db.insert('highlights', makeHighlight('h-v1').toMap());
            await db.insert('notes', makeNote('n-v1').toMap());
          },
        ),
      );
      await v1.close();

      final helper = AnnotationDatabaseHelper(
        databasePath: dbPath,
        databaseFactory: databaseFactoryFfi,
      );
      addTearDown(helper.close);
      final db = await helper.database;
      expect(await db.getVersion(), 5);
      expect((await helper.getHighlightById('h-v1'))?.id, 'h-v1');
      expect((await helper.getNoteById('n-v1'))?.id, 'n-v1');

      final pl = Playlist(
        id: 'p-after-v1',
        title: 'New Playlist',
        items: [
          PlaylistItem.note(
            id: 'pi1',
            noteTitle: 'T',
            text: 'Body',
            orderIndex: 0,
          ),
        ],
      );
      await helper.savePlaylist(pl);
      expect((await helper.getPlaylistById('p-after-v1'))?.items.single.noteTitle, 'T');
      await helper.savePlanProgress(makePlan('rp-v1', isActive: true));
      expect((await helper.getActivePlanProgress())?.planId, 'rp-v1');
    });

    for (final startVersion in [2, 3, 4]) {
      test('v$startVersion -> v5 preserves playlists and adds missing columns/tables', () async {
        final dir = Directory.systemTemp.createTempSync('bsb_ann_mig${startVersion}_');
        final dbPath = p.join(dir.path, 'user_annotations.db');
        addTearDown(() async {
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        });

        final oldDb = await databaseFactoryFfi.openDatabase(
          dbPath,
          options: OpenDatabaseOptions(
            version: startVersion,
            onCreate: (db, _) async {
              await createHighlightsNotes(db);
              await db.execute('''
                CREATE TABLE playlists (
                  id TEXT PRIMARY KEY,
                  title TEXT NOT NULL,
                  created_at INTEGER NOT NULL,
                  updated_at INTEGER NOT NULL
                )
              ''');
              final extraCols = [
                if (startVersion >= 3) 'note_title TEXT,',
                if (startVersion >= 4) 'start_word_id INTEGER,',
                if (startVersion >= 4) 'end_word_id INTEGER,',
              ].join('\n');
              await db.execute('''
                CREATE TABLE playlist_items (
                  id TEXT PRIMARY KEY,
                  playlist_id TEXT NOT NULL,
                  type TEXT NOT NULL,
                  book_id INTEGER,
                  chapter INTEGER,
                  verse INTEGER,
                  end_chapter INTEGER,
                  end_verse INTEGER,
                  $extraCols
                  note_text TEXT,
                  order_index INTEGER NOT NULL
                )
              ''');
              await db.insert('playlists', {
                'id': 'legacy-p',
                'title': 'Legacy',
                'created_at': 1000,
                'updated_at': 1000,
              });
              await db.insert('playlist_items', {
                'id': 'legacy-i',
                'playlist_id': 'legacy-p',
                'type': 'note',
                'note_text': 'Legacy note',
                'order_index': 0,
              });
            },
          ),
        );
        await oldDb.close();

        final helper = AnnotationDatabaseHelper(
          databasePath: dbPath,
          databaseFactory: databaseFactoryFfi,
        );
        addTearDown(helper.close);
        final db = await helper.database;
        expect(await db.getVersion(), 5);

        final loaded = await helper.getPlaylistById('legacy-p');
        expect(loaded?.items.single.noteText, 'Legacy note');

        await helper.savePlaylist(
          loaded!.copyWith(
            items: [
              PlaylistItem.reference(
                id: 'new-ref',
                reference: Reference(bookId: 1, chapter: 1, verse: 1),
                startWordId: 1,
                endWordId: 5,
                orderIndex: 0,
              ),
              PlaylistItem.note(
                id: 'new-note',
                noteTitle: 'Title',
                text: 'Body',
                orderIndex: 1,
              ),
            ],
          ),
        );
        final reloaded = await helper.getPlaylistById('legacy-p');
        expect(reloaded?.items.first.startWordId, 1);
        expect(reloaded?.items.last.noteTitle, 'Title');
      });
    }
  });

  group('AUD-01 & AUD-09 real-SQLite playlist isolation', () {
    test('duplicatePlaylist assigns fresh item UUIDs so original keeps all items', () async {
      final ctx = await openTempDb();
      final service = PlaylistService(dbHelper: ctx.helper);

      final orig = Playlist(
        id: 'orig-p',
        title: 'Original',
        items: [
          PlaylistItem.reference(
            id: 'orig-i1',
            reference: Reference(bookId: 43, chapter: 3, verse: 16),
            startWordId: 5,
            endWordId: 20,
            orderIndex: 0,
          ),
          PlaylistItem.reference(
            id: 'orig-i2',
            reference: Reference(bookId: 45, chapter: 8, verse: 28),
            orderIndex: 1,
          ),
          PlaylistItem.note(
            id: 'orig-i3',
            noteTitle: 'Prompt',
            text: 'Thoughts?',
            orderIndex: 2,
          ),
        ],
      );
      await service.savePlaylist(orig);

      final copy = await service.duplicatePlaylist(orig);
      final origReloaded = await service.getPlaylist(orig.id);
      final copyReloaded = await service.getPlaylist(copy.id);

      expect(origReloaded!.items, hasLength(3));
      expect(copyReloaded!.items, hasLength(3));

      final origIds = origReloaded.items.map((i) => i.id).toSet();
      final copyIds = copyReloaded.items.map((i) => i.id).toSet();
      expect(copyIds.intersection(origIds), isEmpty);
      expect(copyReloaded.items[0].startWordId, 5);
      expect(copyReloaded.items[0].endWordId, 20);
      expect(copyReloaded.items[2].noteTitle, 'Prompt');

      final db = await ctx.helper.database;
      final count = (await db.rawQuery('SELECT COUNT(*) as c FROM playlist_items'))
          .single['c'] as int;
      expect(count, 6);
    });

    test('saveImportedPlaylist isolates IDs and never overwrites or steals items', () async {
      final ctx = await openTempDb();
      final service = PlaylistService(dbHelper: ctx.helper);
      final shareHandler = PlaylistShareHandler(playlistService: service);

      await service.savePlaylist(
        Playlist(
          id: 'pl-a',
          title: 'Local A',
          items: [
            PlaylistItem.note(id: 'item-a1', text: 'Keep A1', orderIndex: 0),
          ],
        ),
      );
      await service.savePlaylist(
        Playlist(
          id: 'pl-b',
          title: 'Local B',
          items: [
            PlaylistItem.note(id: 'item-b1', text: 'Keep B1', orderIndex: 0),
          ],
        ),
      );

      final incoming = Playlist(
        id: 'pl-a',
        title: 'Shared Collision',
        items: [
          PlaylistItem.note(id: 'item-a1', text: 'Shared 1', orderIndex: 0),
          PlaylistItem.note(id: 'item-b1', text: 'Shared 2', orderIndex: 1),
        ],
      );
      final imported = await shareHandler.saveImportedPlaylist(incoming);

      final localA = await service.getPlaylist('pl-a');
      final localB = await service.getPlaylist('pl-b');
      final savedImported = await service.getPlaylist(imported.id);

      expect(localA?.title, 'Local A');
      expect(localA?.items.single.noteText, 'Keep A1');
      expect(localB?.items.single.id, 'item-b1');
      expect(localB?.items.single.noteText, 'Keep B1');
      expect(imported.id, isNot('pl-a'));
      expect(savedImported?.items, hasLength(2));
      expect(
        savedImported!.items.map((i) => i.id).toSet().intersection({
          'item-a1',
          'item-b1',
        }),
        isEmpty,
      );
    });
  });

  group('AUD-11 atomicity, rollback, and single-active-plan invariant', () {
    test('Replace mode enforces single active plan (most recently read wins)', () async {
      final ctx = await openTempDb();
      final service = AnnotationService(dbHelper: ctx.helper);
      await ctx.helper.insertHighlight(makeHighlight('old-h'));

      final backup = AnnotationBackup(
        exportedAt: DateTime(2026, 2, 1),
        highlights: [makeHighlight('new-h')],
        notes: [makeNote('new-n')],
        playlists: [Playlist(id: 'new-p', title: 'New')],
        readingPlans: [
          makePlan(
            'plan_old',
            isActive: true,
            lastReadAt: DateTime(2026, 1, 5),
          ),
          makePlan(
            'plan_recent',
            isActive: true,
            lastReadAt: DateTime(2026, 1, 20),
          ),
        ],
      );
      await service.restoreBackup(backup, mode: AnnotationImportMode.replace);

      expect(await ctx.helper.getHighlightById('old-h'), isNull);
      expect(await ctx.helper.getHighlightById('new-h'), isNotNull);

      final db = await ctx.helper.database;
      final activeRows = await db.query(
        'reading_plan_progress',
        where: 'is_active = 1',
      );
      expect(activeRows, hasLength(1));
      expect(activeRows.single['plan_id'], 'plan_recent');
    });

    test('Merge mode preserves local active plan and merges data by updatedAt', () async {
      final ctx = await openTempDb();
      final service = AnnotationService(dbHelper: ctx.helper);
      await ctx.helper.insertHighlight(
        makeHighlight('h1', text: 'Newer local', updatedAt: DateTime(2026, 2, 1)),
      );
      await ctx.helper.savePlanProgress(makePlan('local_active', isActive: true));

      final backup = AnnotationBackup(
        exportedAt: DateTime(2026, 2, 2),
        highlights: [
          makeHighlight('h1', text: 'Older backup', updatedAt: DateTime(2026, 1, 1)),
          makeHighlight('h2', text: 'New from backup', updatedAt: DateTime(2026, 2, 2)),
        ],
        notes: [],
        readingPlans: [
          makePlan('backup_active', isActive: true, lastReadAt: DateTime(2026, 3, 1)),
          makePlan('local_active', isActive: true, completedDays: {1, 2}),
        ],
      );
      await service.restoreBackup(backup, mode: AnnotationImportMode.merge);

      expect((await ctx.helper.getHighlightById('h1'))?.text, 'Newer local');
      expect((await ctx.helper.getHighlightById('h2'))?.text, 'New from backup');

      final db = await ctx.helper.database;
      final activeRows = await db.query(
        'reading_plan_progress',
        where: 'is_active = 1',
      );
      expect(activeRows, hasLength(1));
      expect(activeRows.single['plan_id'], 'local_active');
      expect((await ctx.helper.getPlanProgress('local_active'))?.completedDays, {1, 2});
    });

    test('Replace mode rolls back all 5 tables on mid-transaction failure', () async {
      final ctx = await openTempDb();
      final service = AnnotationService(dbHelper: ctx.helper);
      await ctx.helper.insertHighlight(makeHighlight('orig-h'));
      await ctx.helper.insertNote(makeNote('orig-n'));
      await ctx.helper.savePlaylist(
        Playlist(
          id: 'orig-p',
          title: 'Original',
          items: [PlaylistItem.note(id: 'orig-i', text: 'Keep me', orderIndex: 0)],
        ),
      );
      await ctx.helper.savePlanProgress(makePlan('orig-rp', isActive: true));

      final db = await ctx.helper.database;
      await db.execute('''
        CREATE TRIGGER fail_plan_insert BEFORE INSERT ON reading_plan_progress
        BEGIN SELECT RAISE(ABORT, 'simulated mid-restore failure'); END;
      ''');

      final backup = AnnotationBackup(
        exportedAt: DateTime(2026, 2, 1),
        highlights: [makeHighlight('new-h')],
        notes: [makeNote('new-n')],
        playlists: [Playlist(id: 'new-p', title: 'New')],
        readingPlans: [makePlan('new-rp', isActive: true)],
      );

      await expectLater(
        service.restoreBackup(backup, mode: AnnotationImportMode.replace),
        throwsA(isA<DatabaseException>()),
      );

      await db.execute('DROP TRIGGER fail_plan_insert');
      expect((await ctx.helper.getAllHighlights()).map((h) => h.id), ['orig-h']);
      expect((await ctx.helper.getAllNotes()).map((n) => n.id), ['orig-n']);
      expect((await ctx.helper.getAllPlaylists()).map((p) => p.id), ['orig-p']);
      expect((await ctx.helper.getAllPlanProgress()).map((r) => r.planId), ['orig-rp']);
    });

    test('Merge mode rolls back highlights and playlists on mid-transaction failure', () async {
      final ctx = await openTempDb();
      final service = AnnotationService(dbHelper: ctx.helper);

      final db = await ctx.helper.database;
      await db.execute('''
        CREATE TRIGGER fail_note_insert BEFORE INSERT ON notes
        BEGIN SELECT RAISE(ABORT, 'simulated note failure'); END;
      ''');

      final backup = AnnotationBackup(
        exportedAt: DateTime(2026, 2, 1),
        highlights: [makeHighlight('m-h')],
        notes: [makeNote('m-n')],
        playlists: [Playlist(id: 'm-p', title: 'Merge')],
      );

      await expectLater(
        service.restoreBackup(backup, mode: AnnotationImportMode.merge),
        throwsA(isA<DatabaseException>()),
      );

      await db.execute('DROP TRIGGER fail_note_insert');
      expect(await ctx.helper.getAllHighlights(), isEmpty);
      expect(await ctx.helper.getAllNotes(), isEmpty);
      expect(await ctx.helper.getAllPlaylists(), isEmpty);
    });
  });

  group('AUD-14 PlaylistService & TabManager reconciliation', () {
    test('restoreBackup notifies PlaylistService and reconciles open playlist tabs', () async {
      SharedPreferences.setMockInitialValues({});
      final userSettings = UserSettings();
      await userSettings.init();
      getIt.registerSingleton<UserSettings>(userSettings);

      final ctx = await openTempDb();
      final playlistService = PlaylistService(dbHelper: ctx.helper);
      final planService = ReadingPlanService(dbHelper: ctx.helper);
      final tabManager = TabManager();
      await tabManager.init();

      getIt.registerSingleton<PlaylistService>(playlistService);
      getIt.registerSingleton<ReadingPlanService>(planService);
      getIt.registerSingleton<TabManager>(tabManager);

      final annotationService = AnnotationService(dbHelper: ctx.helper);

      tabManager.openTab(1, 1);
      tabManager.openPlaylistTab('p1', 'Old Title');
      final p1TabId = tabManager.activeTabId!;
      tabManager.openPlaylistTab('p2', 'To Be Removed');

      final initialNotifyCount = playlistService.changeNotifier.value;
      final backup = AnnotationBackup(
        exportedAt: DateTime(2026, 2, 1),
        highlights: const [],
        notes: const [],
        playlists: [Playlist(id: 'p1', title: 'Renamed Title')],
      );

      await annotationService.restoreBackup(
        backup,
        mode: AnnotationImportMode.replace,
      );

      expect(playlistService.changeNotifier.value, initialNotifyCount + 1);
      expect(tabManager.tabs.map((t) => t.label).toList(), [
        'GEN 1',
        'Renamed Title',
      ]);
      expect(tabManager.activeTabId, p1TabId);
    });
  });

  group('AUD-12 adversarial validation & zlib bomb protection', () {
    test('rejects zlib bomb and oversized compressed payload', () {
      final bomb = zlib.encode(Uint8List(2 * 1024 * 1024));
      expect(
        () => PlaylistShareHandler.inflateWithLimit(bomb),
        throwsFormatException,
      );
      final bombUrl = 'bsb://playlist?data=${base64Url.encode(bomb)}';
      expect(PlaylistShareHandler.decodePlaylistFromUrl(bombUrl), isNull);

      final oversized = Uint8List(PlaylistShareHandler.maxCompressedBytes + 1);
      expect(
        () => PlaylistShareHandler.inflateWithLimit(oversized),
        throwsFormatException,
      );
      expect(
        PlaylistShareHandler.decodePlaylistFromUrl(
          'bsb://playlist?data=${base64Url.encode(oversized)}',
        ),
        isNull,
      );
    });

    test('rejects {} and malformed backups/models with FormatException', () {
      expect(() => Playlist.fromJson('{}'), throwsFormatException);
      expect(PlaylistShareHandler.decodePlaylistFromUrl('{}'), isNull);
      expect(() => AnnotationBackup.fromJson('{}'), throwsFormatException);

      final invalidBackups = [
        '{"version": 99, "app": "bsb", "highlights": []}',
        '{"version": 0, "app": "bsb", "highlights": []}',
        '{"version": 3, "app": "other_app", "highlights": []}',
        '{"version": 3, "app": "bsb", "highlights": "not-a-list"}',
        jsonEncode({
          'version': 3,
          'app': 'bsb',
          'highlights': [
            {
              'id': 'h1',
              'book_id': 0,
              'chapter': 1,
              'start_word_id': 1,
              'end_word_id': 2,
            },
          ],
        }),
        jsonEncode({
          'version': 3,
          'app': 'bsb',
          'highlights': [
            {
              'id': 'h1',
              'book_id': 67,
              'chapter': 1,
              'start_word_id': 1,
              'end_word_id': 2,
            },
          ],
        }),
        jsonEncode({
          'version': 3,
          'app': 'bsb',
          'highlights': [
            {
              'id': 'h1',
              'book_id': 1,
              'chapter': 999,
              'start_word_id': 1,
              'end_word_id': 2,
            },
          ],
        }),
        jsonEncode({
          'version': 3,
          'app': 'bsb',
          'highlights': [
            {
              'id': 'h1',
              'book_id': 1,
              'chapter': 1,
              'start_word_id': 20,
              'end_word_id': 10,
            },
          ],
        }),
        jsonEncode({
          'version': 3,
          'app': 'bsb',
          'highlights': [
            {
              'id': 'h1',
              'book_id': 1,
              'chapter': 1,
              'start_word_id': 1,
              'end_word_id': 2,
              'color': 123,
            },
          ],
        }),
        jsonEncode({
          'version': 3,
          'app': 'bsb',
          'notes': [
            {
              'id': 'n1',
              'book_id': 1,
              'chapter': 1,
              'start_word_id': 1,
              'end_word_id': 2,
            },
          ],
        }),
        jsonEncode({
          'version': 3,
          'app': 'bsb',
          'notes': [
            {
              'id': 'n1',
              'book_id': 'gen',
              'chapter': 1,
              'start_word_id': 1,
              'end_word_id': 2,
              'content': 'x',
            },
          ],
        }),
        jsonEncode({
          'version': 3,
          'app': 'bsb',
          'playlists': [
            {
              'title': 'Bad',
              'items': [
                {'type': 'reference'},
              ],
            },
          ],
        }),
        jsonEncode({
          'version': 3,
          'app': 'bsb',
          'playlists': [
            {
              'title': 'Bad',
              'items': [
                {'type': 'unknown'},
              ],
            },
          ],
        }),
        jsonEncode({
          'version': 3,
          'app': 'bsb',
          'playlists': [
            {
              'title': 'Bad',
              'items': [
                {'type': 'note', 'note_text': null},
              ],
            },
          ],
        }),
        jsonEncode({
          'version': 3,
          'app': 'bsb',
          'playlists': [
            {
              'title': 'Bad',
              'items': [
                {
                  'type': 'reference',
                  'book_id': 1,
                  'chapter': 1,
                  'verse': 5,
                  'end_verse': 2,
                },
              ],
            },
          ],
        }),
        jsonEncode({
          'version': 3,
          'app': 'bsb',
          'reading_plans': [
            {
              'plan_id': 'p1',
              'started_at': 1000,
              'completed_days': '{bad',
            },
          ],
        }),
        jsonEncode({
          'version': 3,
          'app': 'bsb',
          'reading_plans': [
            {
              'plan_id': 'p1',
              'started_at': 1000,
              'completed_days': '[0]',
            },
          ],
        }),
        jsonEncode({
          'version': 3,
          'app': 'bsb',
          'reading_plans': [
            {
              'plan_id': 'p1',
              'started_at': 1000,
              'is_active': 'yes',
            },
          ],
        }),
      ];

      for (final json in invalidBackups) {
        expect(
          () => AnnotationBackup.fromJson(json),
          throwsFormatException,
          reason: 'Expected FormatException for: $json',
        );
      }
    });
  });

  group('AUD-34 AnnotationFileHandler UI & error handling', () {
    testWidgets(
      'confirmation dialog shows reading plans and full Replace warning',
      (tester) async {
        final handler = AnnotationFileHandler(
          annotationService: AnnotationService(),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () => handler.showImportConfirmationDialog(
                    context: context,
                    highlightsCount: 2,
                    notesCount: 1,
                    playlistsCount: 3,
                    readingPlansCount: 1,
                    hasExisting: true,
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        expect(
          find.text(
            'Found 2 highlights, 1 note, 3 playlists, and 1 reading plan in the backup file.',
          ),
          findsOneWidget,
        );
        expect(
          find.text(
            'Deletes all current highlights, notes, playlists, and reading plans and restores from backup.',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'restoreFromParsedBackup shows Merge/Replace when only reading plan exists and catches restore errors',
      (tester) async {
        final existing = AnnotationBackup(
          exportedAt: DateTime(2026, 1, 1),
          highlights: const [],
          notes: const [],
          readingPlans: [makePlan('existing_rp', isActive: true)],
        );
        final handler = AnnotationFileHandler(
          annotationService: _ThrowingRestoreService(existingBackup: existing),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () => handler.restoreFromParsedBackup(
                    context,
                    existing,
                  ),
                  child: const Text('Restore'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Restore'));
        await tester.pumpAndSettle();

        // Merge/Replace options appear because reading plan counts as existing data
        expect(find.text('Merge with existing'), findsOneWidget);
        expect(find.text('Replace all existing'), findsOneWidget);

        await tester.tap(find.text('Import'));
        await tester.pumpAndSettle();

        expect(find.text('Import Failed'), findsOneWidget);
        expect(
          find.textContaining('Your existing data was not changed.'),
          findsOneWidget,
        );
      },
    );
  });

  group('W3B SQLite integrity & merge reconciliation', () {
    test('PRAGMA foreign_keys is enabled and concurrent database init returns same instance', () async {
      final dir = Directory.systemTemp.createTempSync('bsb_ann_w3b_');
      final dbPath = p.join(dir.path, 'user_annotations.db');
      final helper = AnnotationDatabaseHelper(
        databasePath: dbPath,
        databaseFactory: databaseFactoryFfi,
      );
      addTearDown(() async {
        await helper.close();
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });

      final dbs = await Future.wait([
        helper.database,
        helper.database,
        helper.database,
      ]);
      expect(identical(dbs[0], dbs[1]), isTrue);
      expect(identical(dbs[1], dbs[2]), isTrue);

      final fkRows = await dbs[0].rawQuery('PRAGMA foreign_keys');
      expect(fkRows.single['foreign_keys'], 1);

      final busyRows = await dbs[0].rawQuery('PRAGMA busy_timeout');
      expect(busyRows.single['timeout'], 5000);

      final journalRows = await dbs[0].rawQuery('PRAGMA journal_mode');
      expect(
        (journalRows.single['journal_mode'] as String).toLowerCase(),
        'wal',
      );

      final syncRows = await dbs[0].rawQuery('PRAGMA synchronous');
      expect(syncRows.single['synchronous'], 1);
    });

    test('existing v5 DELETE-mode user_annotations.db opens cleanly in WAL mode with data intact', () async {
      final dir = Directory.systemTemp.createTempSync('bsb_ann_v5_wal_');
      final dbPath = p.join(dir.path, 'user_annotations.db');
      addTearDown(() async {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });

      // Seed a v5 database in DELETE journal mode using AnnotationDatabaseHelper schema
      final seedHelper = AnnotationDatabaseHelper(
        databasePath: dbPath,
        databaseFactory: databaseFactoryFfi,
      );
      await seedHelper.insertHighlight(makeHighlight('h_existing'));
      await seedHelper.insertNote(makeNote('n_existing'));
      await seedHelper.savePlaylist(
        Playlist(
          id: 'p_existing',
          title: 'Existing Playlist',
          items: [
            PlaylistItem.note(
              id: 'pi_1',
              noteTitle: 'Saved',
              text: 'Keep me',
              orderIndex: 0,
            ),
          ],
        ),
      );
      await seedHelper.savePlanProgress(
        makePlan('rp_existing', isActive: true, completedDays: {1, 2}),
      );
      await seedHelper.close();

      // Convert back to DELETE journal mode like historical sqflite databases
      final raw = await databaseFactoryFfi.openDatabase(dbPath);
      await raw.rawQuery('PRAGMA journal_mode = DELETE');
      final preJournal = await raw.rawQuery('PRAGMA journal_mode');
      expect(
        (preJournal.single['journal_mode'] as String).toLowerCase(),
        'delete',
      );
      await raw.close();

      // Re-open with AnnotationDatabaseHelper and verify WAL + data preserved
      final reopened = AnnotationDatabaseHelper(
        databasePath: dbPath,
        databaseFactory: databaseFactoryFfi,
      );
      addTearDown(reopened.close);
      final db = await reopened.database;
      final postJournal = await db.rawQuery('PRAGMA journal_mode');
      expect(
        (postJournal.single['journal_mode'] as String).toLowerCase(),
        'wal',
      );
      expect(await reopened.getHighlightById('h_existing'), isNotNull);
      expect(await reopened.getNoteById('n_existing'), isNotNull);
      final playlist = await reopened.getPlaylistById('p_existing');
      expect(playlist?.title, 'Existing Playlist');
      expect(playlist?.items, hasLength(1));
      final plan = await reopened.getActivePlanProgress();
      expect(plan?.planId, 'rp_existing');
      expect(plan?.completedDays, {1, 2});
    });

    test('opening v6 user_annotations.db refuses downgrade and preserves user_version = 6', () async {
      final dir = Directory.systemTemp.createTempSync('bsb_ann_downgrade_');
      final dbPath = p.join(dir.path, 'user_annotations.db');
      addTearDown(() async {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });

      final futureDb = await databaseFactoryFfi.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(version: 6),
      );
      await futureDb.close();

      final helper = AnnotationDatabaseHelper(
        databasePath: dbPath,
        databaseFactory: databaseFactoryFfi,
      );
      await expectLater(helper.database, throwsA(isA<StateError>()));
      await helper.close();

      final checkDb = await databaseFactoryFfi.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(readOnly: true),
      );
      addTearDown(checkDb.close);
      expect(await checkDb.getVersion(), 6);
    });

    test('restoreBackupTransaction merge reconciles completedDays and strips out-of-range days', () async {
      final ctx = await openTempDb();
      final db = ctx.helper;

      final plan = ReadingPlanService.resolvePlanDefinition(
        'through_the_bible_finish_in_year',
      )!;
      final day1 = plan.days.first;
      expect(day1.readings.length, greaterThanOrEqualTo(2));

      // Seed existing progress with all readings of Day 1 except the last
      final localReadings = {
        for (int i = 0; i < day1.readings.length - 1; i++)
          '${day1.dayNumber}_${day1.readings[i].id}',
      };
      await db.savePlanProgress(
        UserPlanProgress(
          planId: plan.id,
          trackId: plan.track.id,
          paceId: plan.pace.id,
          totalDays: plan.totalDays,
          startedAt: DateTime(2026, 1, 2),
          completedDays: const {},
          completedReadingIds: localReadings,
          isActive: true,
        ),
      );

      // Incoming backup uses legacy ID, contains final reading of Day 1, and out-of-range days (0, 999)
      final lastReading = day1.readings.last;
      final backup = AnnotationBackup(
        exportedAt: DateTime(2026, 1, 3),
        highlights: const [],
        notes: const [],
        readingPlans: [
          UserPlanProgress(
            planId: 'through_the_bible_finish_in_year_seq',
            trackId: 'through_the_bible',
            paceId: 'finish_in_year_seq',
            totalDays: plan.totalDays,
            startedAt: DateTime(2026, 1, 1),
            completedDays: {0, 999},
            completedReadingIds: {'${day1.dayNumber}_${lastReading.id}'},
            isActive: false,
          ),
        ],
      );

      await db.restoreBackupTransaction(
        backup,
        mode: AnnotationImportMode.merge,
      );

      final all = await db.getAllPlanProgress();
      expect(all.length, 1);
      final merged = all.single;
      expect(merged.planId, plan.id);
      expect(merged.completedDays, contains(1));
      expect(merged.completedDays, isNot(contains(0)));
      expect(merged.completedDays, isNot(contains(999)));
      expect(merged.isActive, isTrue);
    });
  });
}
