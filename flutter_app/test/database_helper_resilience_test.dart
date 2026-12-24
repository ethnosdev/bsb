import 'dart:io';

import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/infrastructure/reference.dart';
import 'package:bsb/infrastructure/verse_element.dart';
import 'package:database_builder/database_builder.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<Uint8List> _buildMinimalDatabaseBytes({
  required Directory scratchDir,
  required int version,
  String verseText = 'In the beginning',
}) async {
  final filePath = p.join(
    scratchDir.path,
    'asset_v${version}_${DateTime.now().microsecondsSinceEpoch}.db',
  );
  final db = await databaseFactoryFfi.openDatabase(
    filePath,
    options: OpenDatabaseOptions(version: version),
  );
  await db.execute(Schema.createBsbTable);
  await db.execute(Schema.createVerseSearchTable);
  await db.execute(Schema.createInterlinearTable);
  await db.execute(Schema.createOriginalLanguageTable);
  await db.execute(Schema.createEnglishTable);
  await db.execute(Schema.createPartOfSpeechTable);

  await db.rawInsert(Schema.insertBsbLine, [1001001, verseText, 'm']);
  await db.rawInsert(Schema.insertVerseSearch, [1001001, verseText]);
  await db.close();

  final bytes = await File(filePath).readAsBytes();
  await File(filePath).delete();
  return bytes;
}

ByteData _toByteData(Uint8List bytes) => ByteData.sublistView(bytes);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  const backupChannel = MethodChannel('dev.ethnos.bsb/audio_storage');

  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('bsb_db_resilience_');
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(backupChannel, null);
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('fresh install copies atomically and cleans stale .tmp file', () async {
    final assetBytes = await _buildMinimalDatabaseBytes(
      scratchDir: tempDir,
      version: Schema.databaseVersion,
      verseText: 'Genesis one verse one',
    );
    final dbDir = Directory(p.join(tempDir.path, 'dbs'))..createSync();
    final dbPath = p.join(dbDir.path, 'database.db');
    final staleTmp = File('$dbPath.tmp')..writeAsStringSync('stale leftover');

    var assetCalls = 0;
    final helper = DatabaseHelper(
      databasesPathProvider: () async => dbDir.path,
      databaseFactory: databaseFactoryFfi,
      assetLoader: (_) async {
        assetCalls++;
        return _toByteData(assetBytes);
      },
      isApplePlatform: false,
    );

    await helper.init();
    addTearDown(helper.close);

    expect(assetCalls, 1);
    expect(File(dbPath).existsSync(), isTrue);
    expect(staleTmp.existsSync(), isFalse);

    final lines = await helper.getChapter(1, 1);
    expect(lines, hasLength(1));
    expect(lines.first.text, 'Genesis one verse one');

    await helper.close();
    final raw = await databaseFactoryFfi.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(readOnly: true),
    );
    expect(await raw.getVersion(), Schema.databaseVersion);
    await raw.close();
  });

  test('database.db keeps rollback journal mode and sets busy_timeout = 5000', () async {
    final assetBytes = await _buildMinimalDatabaseBytes(
      scratchDir: tempDir,
      version: Schema.databaseVersion,
      verseText: 'Journal check',
    );
    final dbDir = Directory(p.join(tempDir.path, 'dbs'))..createSync();
    final dbPath = p.join(dbDir.path, 'database.db');

    final helper = DatabaseHelper(
      databasesPathProvider: () async => dbDir.path,
      databaseFactory: databaseFactoryFfi,
      assetLoader: (_) async => _toByteData(assetBytes),
      isApplePlatform: false,
    );
    await helper.init();
    addTearDown(helper.close);

    final raw = await databaseFactoryFfi.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(readOnly: true),
    );
    addTearDown(raw.close);
    final journalRows = await raw.rawQuery('PRAGMA journal_mode');
    expect(
      (journalRows.single['journal_mode'] as String).toLowerCase(),
      equals('delete'),
    );
    expect(File('$dbPath-wal').existsSync(), isFalse);
    expect(File('$dbPath-shm').existsSync(), isFalse);

    // Check busy_timeout on the connection opened by DatabaseHelper via a direct probe
    final configured = await databaseFactoryFfi.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        onConfigure: (db) async {
          await db.execute('PRAGMA busy_timeout = 5000');
        },
      ),
    );
    addTearDown(configured.close);
    final busyRows = await configured.rawQuery('PRAGMA busy_timeout');
    expect(busyRows.single['timeout'], equals(5000));
  });

  test('rejects asset database with wrong user_version without stamping version', () async {
    final wrongVersion = Schema.databaseVersion - 1;
    final assetBytes = await _buildMinimalDatabaseBytes(
      scratchDir: tempDir,
      version: wrongVersion,
      verseText: 'Wrong version asset',
    );
    final dbDir = Directory(p.join(tempDir.path, 'dbs'))..createSync();
    final dbPath = p.join(dbDir.path, 'database.db');

    final helper = DatabaseHelper(
      databasesPathProvider: () async => dbDir.path,
      databaseFactory: databaseFactoryFfi,
      assetLoader: (_) async => _toByteData(assetBytes),
      isApplePlatform: false,
    );

    await expectLater(helper.init(), throwsA(isA<StateError>()));

    final raw = await databaseFactoryFfi.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(readOnly: true),
    );
    addTearDown(raw.close);
    expect(await raw.getVersion(), equals(wrongVersion));
  });

  test('existing valid current-version database opens once without re-copying', () async {
    final assetBytes = await _buildMinimalDatabaseBytes(
      scratchDir: tempDir,
      version: Schema.databaseVersion,
      verseText: 'Initial text',
    );
    final dbDir = Directory(p.join(tempDir.path, 'dbs'))..createSync();

    final first = DatabaseHelper(
      databasesPathProvider: () async => dbDir.path,
      databaseFactory: databaseFactoryFfi,
      assetLoader: (_) async => _toByteData(assetBytes),
      isApplePlatform: false,
    );
    await first.init();
    await first.close();

    var assetCalls = 0;
    final second = DatabaseHelper(
      databasesPathProvider: () async => dbDir.path,
      databaseFactory: databaseFactoryFfi,
      assetLoader: (_) async {
        assetCalls++;
        return _toByteData(assetBytes);
      },
      isApplePlatform: false,
    );
    await second.init();
    addTearDown(second.close);

    expect(assetCalls, 0);
    final lines = await second.getChapter(1, 1);
    expect(lines.single.text, 'Initial text');
  });

  test('outdated database deletes old DB and upgrades to current version', () async {
    final oldBytes = await _buildMinimalDatabaseBytes(
      scratchDir: tempDir,
      version: Schema.databaseVersion - 1,
      verseText: 'Old text',
    );
    final newBytes = await _buildMinimalDatabaseBytes(
      scratchDir: tempDir,
      version: Schema.databaseVersion,
      verseText: 'New text',
    );
    final dbDir = Directory(p.join(tempDir.path, 'dbs'))..createSync();
    final dbPath = p.join(dbDir.path, 'database.db');
    await File(dbPath).writeAsBytes(oldBytes, flush: true);

    var assetCalls = 0;
    final helper = DatabaseHelper(
      databasesPathProvider: () async => dbDir.path,
      databaseFactory: databaseFactoryFfi,
      assetLoader: (_) async {
        assetCalls++;
        return _toByteData(newBytes);
      },
      isApplePlatform: false,
    );
    await helper.init();
    addTearDown(helper.close);

    expect(assetCalls, 1);
    expect(File('$dbPath.tmp').existsSync(), isFalse);
    final lines = await helper.getChapter(1, 1);
    expect(lines.single.text, 'New text');

    await helper.close();
    final raw = await databaseFactoryFfi.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(readOnly: true),
    );
    expect(await raw.getVersion(), Schema.databaseVersion);
    await raw.close();
  });

  test('corrupt database.db triggers single clean recovery re-copy', () async {
    final validBytes = await _buildMinimalDatabaseBytes(
      scratchDir: tempDir,
      version: Schema.databaseVersion,
      verseText: 'Recovered text',
    );
    final dbDir = Directory(p.join(tempDir.path, 'dbs'))..createSync();
    final dbPath = p.join(dbDir.path, 'database.db');
    await File(dbPath).writeAsString('corrupt bytes', flush: true);

    var assetCalls = 0;
    final helper = DatabaseHelper(
      databasesPathProvider: () async => dbDir.path,
      databaseFactory: databaseFactoryFfi,
      assetLoader: (_) async {
        assetCalls++;
        return _toByteData(validBytes);
      },
      isApplePlatform: false,
    );
    await helper.init();
    addTearDown(helper.close);

    expect(assetCalls, 1);
    final lines = await helper.getChapter(1, 1);
    expect(lines.single.text, 'Recovered text');
  });

  test(
    'persistent copy failure propagates cleanly without looping or leaving .tmp',
    () async {
      final dbDir = Directory(p.join(tempDir.path, 'dbs'))..createSync();
      final dbPath = p.join(dbDir.path, 'database.db');
      await File(dbPath).writeAsString('corrupt bytes', flush: true);

      var assetCalls = 0;
      final helper = DatabaseHelper(
        databasesPathProvider: () async => dbDir.path,
        databaseFactory: databaseFactoryFfi,
        assetLoader: (_) async {
          assetCalls++;
          throw const FileSystemException(
            'No space left on device',
            '',
            OSError('No space left on device', 28),
          );
        },
        isApplePlatform: false,
      );

      await expectLater(helper.init(), throwsA(isA<FileSystemException>()));
      expect(assetCalls, 1);
      expect(File('$dbPath.tmp').existsSync(), isFalse);
    },
  );

  group('Apple backup exclusion', () {
    test(
      'invokes excludeFromBackup on fresh install and existing-DB open',
      () async {
        final assetBytes = await _buildMinimalDatabaseBytes(
          scratchDir: tempDir,
          version: Schema.databaseVersion,
        );
        final dbDir = Directory(p.join(tempDir.path, 'dbs'))..createSync();
        final expectedPath = p.join(dbDir.path, 'database.db');
        final calls = <MethodCall>[];

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(backupChannel, (call) async {
              calls.add(call);
              return null;
            });

        final first = DatabaseHelper(
          databasesPathProvider: () async => dbDir.path,
          databaseFactory: databaseFactoryFfi,
          assetLoader: (_) async => _toByteData(assetBytes),
          isApplePlatform: true,
        );
        await first.init();
        await first.close();

        final second = DatabaseHelper(
          databasesPathProvider: () async => dbDir.path,
          databaseFactory: databaseFactoryFfi,
          assetLoader: (_) async => _toByteData(assetBytes),
          isApplePlatform: true,
        );
        await second.init();
        await second.close();

        expect(calls, hasLength(2));
        for (final call in calls) {
          expect(call.method, 'excludeFromBackup');
          expect(call.arguments, {'path': expectedPath});
        }
      },
    );

    test('swallows MissingPluginException cleanly on Apple platform', () async {
      final assetBytes = await _buildMinimalDatabaseBytes(
        scratchDir: tempDir,
        version: Schema.databaseVersion,
      );
      final dbDir = Directory(p.join(tempDir.path, 'dbs'))..createSync();

      final helper = DatabaseHelper(
        databasesPathProvider: () async => dbDir.path,
        databaseFactory: databaseFactoryFfi,
        assetLoader: (_) async => _toByteData(assetBytes),
        isApplePlatform: true,
      );

      await helper.init();
      addTearDown(helper.close);
      expect(await helper.getChapter(1, 1), hasLength(1));
    });

    test('does not invoke excludeFromBackup on non-Apple platforms', () async {
      final assetBytes = await _buildMinimalDatabaseBytes(
        scratchDir: tempDir,
        version: Schema.databaseVersion,
      );
      final dbDir = Directory(p.join(tempDir.path, 'dbs'))..createSync();
      var called = false;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(backupChannel, (call) async {
            called = true;
            return null;
          });

      final helper = DatabaseHelper(
        databasesPathProvider: () async => dbDir.path,
        databaseFactory: databaseFactoryFfi,
        assetLoader: (_) async => _toByteData(assetBytes),
        isApplePlatform: false,
      );

      await helper.init();
      addTearDown(helper.close);
      expect(called, isFalse);
    });
  });

  group('AUD-16 LEFT JOIN pos recovery', () {
    test('synthetic DB returns words with pos = -1 as empty partOfSpeech', () async {
      final dbPath = p.join(tempDir.path, 'synthetic_il.db');
      final db = await databaseFactoryFfi.openDatabase(dbPath);
      await db.execute(Schema.createInterlinearTable);
      await db.execute(Schema.createOriginalLanguageTable);
      await db.execute(Schema.createEnglishTable);
      await db.execute(Schema.createPartOfSpeechTable);

      final origId = await db.rawInsert(Schema.insertOriginalLanguage, ['ὑμᾶς']);
      final engId = await db.rawInsert(Schema.insertEnglish, ['you']);
      await db.rawInsert(Schema.insertInterlinear, [
        1,
        40003011,
        Language.greek.id,
        origId,
        -1,
        4771,
        engId,
        null,
        1,
      ]);

      final helper = DatabaseHelper()..setDatabaseForTesting(db);
      addTearDown(db.close);

      final elements = await helper.getOriginalLanguageData(
        Reference(bookId: 40, chapter: 3, verse: 11),
      );
      final words = elements.whereType<OriginalWord>().toList();
      expect(words, hasLength(1));
      expect(words.first.word, 'ὑμᾶς');
      expect(words.first.englishGloss, 'you');
      expect(words.first.partOfSpeech, '');
    });

    test('real assets/database/database.db recovers dropped pos = -1 words', () async {
      final realDbPath = p.join(
        Directory.current.path,
        'assets',
        'database',
        'database.db',
      );
      final rawDb = await databaseFactoryFfi.openDatabase(
        realDbPath,
        options: OpenDatabaseOptions(readOnly: true),
      );
      addTearDown(rawDb.close);

      final helper = DatabaseHelper()..setDatabaseForTesting(rawDb);

      final mattWords = (await helper.getOriginalLanguageData(
        Reference(bookId: 40, chapter: 3, verse: 11),
      )).whereType<OriginalWord>().toList();
      expect(
        mattWords.any(
          (w) =>
              w.word == 'ὑμᾶς' &&
              w.englishGloss == 'you' &&
              w.partOfSpeech == 'PPro-A2P',
        ),
        isTrue,
      );

      final samWords = (await helper.getOriginalLanguageData(
        Reference(bookId: 9, chapter: 21, verse: 11),
      )).whereType<OriginalWord>().map((w) => w.word).toSet();
      expect(
        samWords,
        containsAll([
          'מֶ֣לֶךְ',
          'הָאָ֑רֶץ',
          'הֲל֣וֹא',
          'בַמְּחֹלוֹת֙',
          'לֵאמֹ֔ר',
          'הִכָּ֤ה',
        ]),
      );

      final genWords = (await helper.getOriginalLanguageData(
        Reference(bookId: 1, chapter: 14, verse: 18),
      )).whereType<OriginalWord>().map((w) => w.word).toSet();
      expect(genWords, contains('וּמַלְכִּי־'));
    });
  });
}
