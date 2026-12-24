# Implementation Plan: Bundled `sqlite3` (via `sqflite_common_ffi`) + FTS5 Migration

**Date:** 2026-12-24

## Background & Goal

Stock Android builds of SQLite omit `SQLITE_ENABLE_FTS3_PARENTHESIS` (and often FTS5), which previously broke multi-word searches like `broken unbelief` for Romans 11:20 on Android even while macOS `flutter test` passed. Because native `sqflite` binds to each OS's system SQLite library, tests on macOS cannot catch Android SQLite divergence.

**Goal:** Run the exact same bundled `libsqlite3` (SQLite 3.54.0 with FTS5 enabled) across `database_builder`, `flutter test`, Android, iOS, and macOS by replacing native `sqflite` with `sqflite_common_ffi` + bundled `package:sqlite3` (`^3.9.3`), and upgrading `verses_search` from FTS4 to FTS5 (`Schema.databaseVersion` `40` → `41`).

> [!IMPORTANT]
> **Critical invariants to preserve:**
> 1. **Zero user-data loss:** Existing `user_annotations.db` files on Android (`/data/user/0/dev.ethnos.bsb/databases/user_annotations.db`) and iOS/macOS (`NSDocumentDirectory/user_annotations.db`) must be opened **in place** with existing schema version `5` and v1→v5 migration logic intact.
> 2. **Zero public API churn:** `DatabaseHelper` and `AnnotationDatabaseHelper` keep their exact existing public signatures (`Database`, `DatabaseFactory`, `Future<Database> get database`, `setDatabaseForTesting(Database db)`). No UI or service files change.
> 3. **Strict search behavior parity:** Keep `content=''`, `tokenize='unicode61'`, and literal handling of lowercase English words (`and`, `or`, `not`, `near`).
> 4. **Per-database journal isolation:** `database.db` stays in `DELETE` (rollback) journal mode so iOS iCloud backup exclusion covers the single file with no `-wal`/`-shm` sidecars; `user_annotations.db` enables `WAL` + `synchronous = NORMAL`; both set `PRAGMA busy_timeout = 5000`.

---

## Verified Technical Traps (Do NOT Violate)

Every trap below was verified directly against SQLite 3.51+/3.54, `sqflite_common_ffi` 2.4.7, `sqflite_darwin` 2.4.6, and this codebase:

1. **Do NOT build a custom isolate wrapper:** `sqflite_common_ffi` already runs bundled `package:sqlite3` in a background isolate, manages transactions/batches/parent-dir creation/sidecar deletion, and keeps all `Database`/`Transaction`/`Batch` APIs unchanged.
2. **Do NOT use `databaseFactoryFfi.getDatabasesPath()` in production:** It returns `.dart_tool/sqflite_common_ffi/databases` (relative to CWD). Always route production paths through `resolveDatabasesPath()` in `database_paths.dart`.
3. **Do NOT fall back to `path_provider` on Android:** `getApplicationDocumentsDirectory()` returns `app_flutter/` and `getApplicationSupportDirectory()` returns `files/`—neither is Android's `databases/` directory. On Android, `resolveDatabasesPath()` must call the native `MethodChannel` and **fail fast** (`StateError`) if it returns `null`/empty or errors, rather than silently creating a split `user_annotations.db` in the wrong folder.
4. **Do NOT use `getApplicationSupportDirectory()` on macOS:** `sqflite_darwin` uses `NSDocumentDirectory` (`getApplicationDocumentsDirectory()`) on **both** iOS and macOS.
5. **Do NOT omit `--sync-asset` when rebuilding `database.db`:** `dart run bin/main.dart` only writes `database_builder/database.db`. You **must** run `dart run bin/main.dart --sync-asset` so `flutter_app/assets/database/database.db` is updated and passes the SHA-256 sync test.
6. **Do NOT pin `sqlite3: ^3.5.2`:** Align both `database_builder` and `flutter_app` on `sqlite3: ^3.9.3`. Version `3.9.2` fixed a native `sqlite3_finalize` crash during isolate shutdown, and aligning both packages guarantees identical SQLite 3.54.0 everywhere.
7. **Do NOT put `PRAGMA journal_mode = WAL` on `database.db`:** Only `user_annotations.db` uses WAL. Keeping `database.db` in `DELETE` mode avoids creating `-wal`/`-shm` files on iOS that are not excluded by `_excludeFromBackup`.
8. **Do NOT omit `onDowngrade` on `AnnotationDatabaseHelper`:** When `onDowngrade` is `null`, `sqflite_common` silently rewrites `PRAGMA user_version` downward (e.g., `6 → 5`) without failing. Always pass an `onDowngrade` callback that throws `StateError`.
9. **FTS5 query syntax rules:**
   - Phrase-prefix `*` **must** go outside closing quotes: `"broken off"*` (NOT `"broken off*"`).
   - Parenthesized `OR` groups require explicit `AND`: `(burnt* OR burned*) AND offering*`.
   - Use `rowid`, NOT `docid` (`verses_search_docsize` still exists under default `columnsize=1`).
10. **Build hook network access & `flutter clean`:** Removing `hooks.user_defines.sqlite3.source: system` causes `package:sqlite3`'s Dart build hook to download prebuilt `libsqlite3` binaries from GitHub Releases on first build/test (cached under `.dart_tool/hooks_runner/shared/sqlite3/`). Ensure network access is available for the first `dart test` / `flutter test` / `flutter build`, and run `flutter clean` in `flutter_app/` after removing `sqflite`.

---

## Phase 1: Dependencies & Bundled Native Asset Hooks

### 1.1 Update [database_builder/pubspec.yaml](../../database_builder/pubspec.yaml)
- Bump `sqlite3: ^3.5.2` → `sqlite3: ^3.9.3`.
- Delete the entire `hooks:` block at the bottom:
  ```yaml
  # DELETE THIS BLOCK:
  hooks:
    user_defines:
      sqlite3:
        source: system
  ```

### 1.2 Update [flutter_app/pubspec.yaml](../../flutter_app/pubspec.yaml)
- Remove `sqflite: ^2.4.3` from `dependencies`.
- Move `sqflite_common_ffi: ^2.4.7` from `dev_dependencies` to `dependencies`.
- Add `sqlite3: ^3.9.3` directly to `dependencies` (matching `database_builder`).
- Delete the entire `hooks:` block:
  ```yaml
  # DELETE THIS BLOCK:
  hooks:
    user_defines:
      sqlite3:
        source: system
  ```

### 1.3 Resolve Dependencies
Run:
```bash
cd database_builder && dart pub upgrade sqlite3 && dart pub get
cd ../flutter_app && flutter clean && flutter pub get
```
Verify both `database_builder/pubspec.lock` and `flutter_app/pubspec.lock` resolve the same `sqlite3` `3.9.x` version (≥ `3.9.3`), and `sqflite` / `sqflite_android` / `sqflite_darwin` no longer appear in `flutter_app/pubspec.lock`.

---

## Phase 2: FTS5 Schema Upgrade & Database Rebuild (`database_builder`)

### 2.1 Update [database_builder/lib/src/schema.dart](../../database_builder/lib/src/schema.dart)
- Change `static const int databaseVersion = 40;` → `static const int databaseVersion = 41;`.
- Update comment `// Verse search table (Contentless FTS4)` → `// Verse search table (Contentless FTS5)`.
- Replace `createVerseSearchTable` and `insertVerseSearch`:
  ```dart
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
  ```

### 2.2 Update Log & Doc Comments
- **[database_builder/lib/src/database_helper.dart](../../database_builder/lib/src/database_helper.dart):** Update doc/print strings around line 191–193 from `FTS4` → `FTS5`. Keep `INSERT INTO verses_search(verses_search) VALUES('optimize');` and `SELECT COUNT(*) FROM verses_search_docsize;` unchanged (both are valid in contentless FTS5).
- **[database_builder/lib/src/create_database.dart](../../database_builder/lib/src/create_database.dart):** Update line 61 print string from `FTS4 optimize` → `FTS5 optimize`.

### 2.3 Update `database_builder` Tests
- **[database_builder/test/verse_search_table_test.dart](../../database_builder/test/verse_search_table_test.dart):**
  - Rename group `'verses_search FTS4 table'` → `'verses_search FTS5 table'`.
  - Rename test `'verses_search table uses FTS4'` → `'verses_search table uses FTS5'`, changing:
    ```dart
    expect(sql, contains('fts5'));
    expect(sql, contains('unicode61'));
    expect(sql, isNot(contains('fts4')));
    ```
  - Replace all `docid` references (SQL columns and `r['docid']`) with `rowid`.
  - Add FTS5 smoke tests verifying:
    - Phrase-prefix syntax: `'"broken of"*'` returns Romans 11:20 (`45011020`).
    - Parenthesized `OR` + explicit `AND`: `'(burnt* OR burned*) AND offering*'` returns non-empty results.
    - Lowercase keywords: `'and'`, `'or'`, `'not'`, `'near'` each return non-empty results without error.
- **[database_builder/test/database_test.dart](../../database_builder/test/database_test.dart):**
  - Update test `'contentless FTS4 search with bible subquery produces clean verse text'` (lines 1205–1225): rename `FTS4` → `FTS5` and replace **both** `docid` occurrences in:
    ```sql
    SELECT rowid FROM verses_search WHERE verses_search MATCH 'light' AND rowid < 40000000
    ```

### 2.4 Rebuild & Sync `database.db` (v41)
Run:
```bash
cd database_builder && dart run bin/main.dart --sync-asset
cd database_builder && dart analyze && dart test
```
All tests in `database_builder` must pass, including `PRAGMA user_version == 41`, 31,086 verses in `verses_search_docsize`, and the SHA-256 match between `database_builder/database.db` and `flutter_app/assets/database/database.db`.

---

## Phase 3: Platform Database Path Resolver (`database_paths.dart` + Android Channel)

### 3.1 Register Android `MethodChannel` in [flutter_app/android/app/src/main/kotlin/dev/ethnos/bsb/MainActivity.kt](../../flutter_app/android/app/src/main/kotlin/dev/ethnos/bsb/MainActivity.kt)
Add a companion constant:
```kotlin
private const val DATABASE_STORAGE_CHANNEL = "dev.ethnos.bsb/database_storage"
```
Inside `configureFlutterEngine(flutterEngine: FlutterEngine)`, right after the existing `CONTENT_URI_CHANNEL` handler, register:
```kotlin
MethodChannel(
    flutterEngine.dartExecutor.binaryMessenger,
    DATABASE_STORAGE_CHANNEL,
).setMethodCallHandler { call, result ->
    if (call.method != "getDatabasesPath") {
        result.notImplemented()
        return@setMethodCallHandler
    }
    val dbDir = applicationContext.getDatabasePath("user_annotations.db").parentFile
    if (dbDir == null) {
        result.error(
            "STORAGE_ERROR",
            "Unable to resolve Android databases directory.",
            null,
        )
        return@setMethodCallHandler
    }
    if (!dbDir.exists() && !dbDir.mkdirs() && !dbDir.exists()) {
        result.error(
            "STORAGE_ERROR",
            "Unable to create Android databases directory: ${dbDir.absolutePath}",
            null,
        )
        return@setMethodCallHandler
    }
    result.success(dbDir.absolutePath)
}
```

### 3.2 [NEW] `flutter_app/lib/infrastructure/database_paths.dart`
Create this exact helper:
```dart
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

@visibleForTesting
const MethodChannel databaseStorageChannel = MethodChannel(
  'dev.ethnos.bsb/database_storage',
);

/// Resolves the platform-native databases directory matching historical
/// `sqflite` paths so existing `user_annotations.db` files open in place:
/// - Android: `applicationContext.getDatabasePath(...).parentFile` (`databases/`)
/// - iOS / macOS: `NSDocumentDirectory` (`getApplicationDocumentsDirectory()`)
/// - Other desktop (Linux / Windows): `getApplicationSupportDirectory()`
///
/// On Android, fails fast with [StateError] if the native channel fails or
/// returns an empty path—never silently falls back to `app_flutter/` or
/// `files/`, which would hide/split existing user data.
Future<String> resolveDatabasesPath({bool? isAndroid, bool? isApple}) async {
  final android = isAndroid ?? (!kIsWeb && Platform.isAndroid);
  if (android) {
    try {
      final path = await databaseStorageChannel.invokeMethod<String>(
        'getDatabasesPath',
      );
      if (path == null || path.trim().isEmpty) {
        throw StateError('Android getDatabasesPath returned an empty path.');
      }
      return path;
    } on PlatformException catch (e) {
      throw StateError(
        'Failed to resolve Android databases path (${e.code}): ${e.message}',
      );
    } on MissingPluginException catch (e) {
      throw StateError(
        'Android database storage channel is not registered: $e',
      );
    }
  }

  final apple = isApple ?? (!kIsWeb && (Platform.isIOS || Platform.isMacOS));
  if (apple) {
    return (await getApplicationDocumentsDirectory()).path;
  }

  return (await getApplicationSupportDirectory()).path;
}
```

---

## Phase 4: Migrate `DatabaseHelper`, `AnnotationDatabaseHelper`, `main.dart`, & FTS5 Queries

### 4.1 Update [flutter_app/lib/main.dart](../../flutter_app/lib/main.dart)
- Add `import 'package:sqflite_common_ffi/sqflite_ffi.dart';`.
- At the very top of `initializeAppServices()` (before `Future.wait([...])`), add:
  ```dart
  sqfliteFfiInit();
  ```
  *(No-op on Android/iOS/macOS/Linux; initializes FFI on Windows; safe to call multiple times.)*

### 4.2 Update [flutter_app/lib/infrastructure/search/search_query_parser.dart](../../flutter_app/lib/infrastructure/search/search_query_parser.dart)
Update **all 3** phrase-prefix emissions from FTS4 `"$joined*"` to FTS5 `"$joined"*`:
1. In `_buildPhraseFtsClauses` (~line 377):
   ```dart
   return [effectiveLastPrefix ? '"$joined"*' : '"$joined"'];
   ```
2. In `_buildTokenFtsClauses` non-British compound branch (~line 429):
   ```dart
   return [effectivePrefix ? '"$joined"*' : '"$joined"'];
   ```
3. In `_buildTokenFtsClauses` British compound combinations branch (~line 461):
   ```dart
   return effectivePrefix ? '"$joined"*' : '"$joined"';
   ```
Also update doc comments in `search_query_parser.dart` (and line 40 of `search_models.dart`) from `FTS4` → `FTS5`.

### 4.3 Update [flutter_app/lib/infrastructure/database.dart](../../flutter_app/lib/infrastructure/database.dart)
1. **Imports:**
   - Replace `import 'package:sqflite/sqflite.dart';` with `import 'package:sqflite_common_ffi/sqflite_ffi.dart';`.
   - Add `import 'package:bsb/infrastructure/database_paths.dart';`.
2. **Factory & path resolution:**
   - Change `final DatabaseFactory? _databaseFactoryOverride;` → `final DatabaseFactory _databaseFactory;` initialized as `_databaseFactory = databaseFactory ?? databaseFactoryFfi`.
   - Update helpers:
     ```dart
     Future<String> _resolveDatabasesPath() =>
         _databasesPathProvider?.call() ?? resolveDatabasesPath();

     Future<bool> _dbExists(String path) =>
         _databaseFactory.databaseExists(path);

     Future<void> _deleteDb(String path) =>
         _databaseFactory.deleteDatabase(path);

     Future<void> _onConfigure(Database db) async {
       await db.execute('PRAGMA busy_timeout = 5000');
     }

     Future<Database> _openDb(String path) {
       return _databaseFactory.openDatabase(
         path,
         options: OpenDatabaseOptions(onConfigure: _onConfigure),
       );
     }
     ```
   - **Important:** Do **NOT** execute `PRAGMA journal_mode = WAL` in `_onConfigure`; `database.db` must remain in `DELETE` journal mode so `_excludeFromBackup(path)` covers the single file on iOS.
3. **Strict validation in `_copyAndOpenFresh(String path)`:**
   ```dart
   Future<Database> _copyAndOpenFresh(String path) async {
     await _deleteDb(path);
     await _deleteStaleTempFile(path);
     await _copyDatabaseFromAssets(path);
     final db = await _openDb(path);
     final version = await db.getVersion();
     final hasBible = await _hasCoreBibleTable(db);
     if (version != _databaseVersion || !hasBible) {
       await db.close();
       throw StateError(
         'Copied database failed validation '
         '(version=$version, expected=$_databaseVersion, hasBible=$hasBible)',
       );
     }
     return db;
   }
   ```
   *(Opening without `version:` ensures a corrupt or wrong-version asset DB is never silently stamped with `user_version = 41`.)*
4. **Simplify `buildFtsSubquery(List<String> clauses)` (~line 1036):**
   ```dart
   /// Builds the FTS5 `rowid` subquery and bound `MATCH` argument for [clauses].
   ///
   /// Joins clauses with explicit `AND`, wrapping any clause containing ` OR `
   /// in parentheses as required by FTS5 grammar.
   @visibleForTesting
   static ({String sql, List<String> args}) buildFtsSubquery(
     List<String> clauses,
   ) {
     final formatted = clauses
         .map((c) => c.contains(' OR ') ? '($c)' : c)
         .join(' AND ');
     return (
       sql:
           'SELECT rowid FROM ${Schema.verseSearchTable} '
           'WHERE ${Schema.verseSearchTable} MATCH ?',
       args: [formatted],
     );
   }
   ```
   Update the doc comment on `buildFtsCandidateClauses` from `FTS4` → `FTS5`.

### 4.4 Update [flutter_app/lib/infrastructure/annotation_database.dart](../../flutter_app/lib/infrastructure/annotation_database.dart)
1. **Imports:**
   - Replace `import 'package:sqflite/sqflite.dart';` with `import 'package:sqflite_common_ffi/sqflite_ffi.dart';`.
   - Add `import 'package:bsb/infrastructure/database_paths.dart';`.
2. **Constructor & factory:**
   - Change `final DatabaseFactory? _databaseFactoryOverride;` → `final DatabaseFactory _databaseFactory;` initialized as `_databaseFactory = databaseFactory ?? databaseFactoryFfi`.
   - Optionally accept `Future<String> Function()? databasesPathProvider` (default `null`) alongside `String? databasePath`.
3. **Configure pragmas & downgrade guard:**
   ```dart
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
   ```
4. **Unified `_initDatabase()`:**
   ```dart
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
   ```
   All 87 CRUD, playlist, reading-plan, and `restoreBackupTransaction` methods remain **completely unchanged**.

---

## Phase 5: Test Updates & New Coverage

Because all 8 existing SQLite test files in `flutter_app/test/` already use `sqflite_common_ffi`, `bsb_text_localizer_test.dart`, `original_search_database_test.dart`, `real_db_interlinear_integration_test.dart`, `real_db_usfm_integration_test.dart`, and `settings_page_test.dart` require **no migration edits** (just re-running against the rebuilt v41 FTS5 `database.db`).

### 5.1 Update [flutter_app/test/bible_search_localization_test.dart](../../flutter_app/test/bible_search_localization_test.dart)
- Line 39: update expected clause for `'in the'` (Exact ON) from `['"in the*"']` → `['"in the"*']`.
- Lines 129–181 (`buildFtsSubquery` unit test): replace the FTS4 no-`AND` / `INTERSECT` assertions with FTS5 assertions:
  - SQL contains `SELECT rowid FROM verses_search WHERE verses_search MATCH ?` and never `INTERSECT` or `docid`.
  - `'broken unbelief'` → `['broken* AND unbelief*']`.
  - UK `'broken off'` → `['broken* AND off*']`.
  - UK Exact `'burnt offering'` → `['(burnt OR burned) AND offering*']`.
  - Exact `'in the'` → `['"in the"*']`.
- Rename group `'SQLite FTS4 British English search & database localization'` → `'SQLite FTS5 British English search & database localization'`.
- Add integration test confirming `PRAGMA compile_options` reports `ENABLE_FTS5` on the bundled SQLite binary.
- Add Romans 11:20 prefix-phrase test: `query: 'broken of', isExact: true` returns Romans 11:20 (`45011020`) in both US and UK spelling modes.

### 5.2 Expand [flutter_app/test/database_helper_resilience_test.dart](../../flutter_app/test/database_helper_resilience_test.dart)
- Add test confirming `database.db` stays in rollback journal mode (`PRAGMA journal_mode` == `'delete'`, never `'wal'`) and sets `PRAGMA busy_timeout` == `5000`.
- Add test confirming `_copyAndOpenFresh` rejects an asset DB whose `user_version != Schema.databaseVersion` by throwing `StateError` (and does not silently stamp `user_version = 41`).

### 5.3 Expand [flutter_app/test/annotation_database_ffi_test.dart](../../flutter_app/test/annotation_database_ffi_test.dart)
- Extend the `W3B SQLite integrity` test to assert:
  - `PRAGMA foreign_keys` == `1`
  - `PRAGMA busy_timeout` == `5000`
  - `PRAGMA journal_mode` == `'wal'` (case-insensitive)
  - `PRAGMA synchronous` == `1` (`NORMAL`)
- Add test confirming an existing v5 `user_annotations.db` created in `DELETE` journal mode opens cleanly in WAL mode with all existing highlights/notes/playlists/reading plans intact.
- Add test confirming opening a `user_annotations.db` with `PRAGMA user_version = 6` throws `StateError` and leaves `PRAGMA user_version == 6` untouched on disk.

### 5.4 [NEW] `flutter_app/test/database_paths_test.dart`
- Mock `databaseStorageChannel` (`dev.ethnos.bsb/database_storage`):
  - Returns mocked Android path when `isAndroid: true`.
  - Throws `StateError` when channel returns `null`.
  - Throws `StateError` when channel returns `''` or whitespace.
  - Throws `StateError` when channel throws `PlatformException` or `MissingPluginException` (confirming fail-fast with no silent fallback).

---

## Phase 6: Verification Checklist

### Automated Verification
1. `cd database_builder && dart analyze && dart test`
2. `cd flutter_app && flutter analyze && flutter test`
3. Confirm zero remaining `package:sqflite/` references (only `sqflite_common_ffi`):
   ```bash
   rg "package:sqflite/" flutter_app/lib flutter_app/test
   rg "^\s*sqflite:" flutter_app/pubspec.yaml
   ```
   Both commands must produce zero matches.
4. Verify native asset bundling builds cleanly for both shipping platforms:
   ```bash
   cd flutter_app && flutter build appbundle --release
   cd flutter_app && flutter build ios --no-codesign
   ```

### Manual Device / Emulator Verification (Pre-Release Gate)
1. **Android in-place upgrade (v40 → v41):**
   - Install current production v2.11.0 (v40 DB) on an Android device/emulator.
   - Create sample highlights, notes, a playlist, and reading plan progress.
   - Upgrade in place to the new `sqflite_common_ffi` + FTS5 build.
   - Confirm: all user data survives intact in `/data/user/0/dev.ethnos.bsb/databases/user_annotations.db`; `database.db` upgrades automatically to v41; Romans 11:20 searches (`broken unbelief`, `broken off`, `broken of` Exact ON, `broken off because of unbelief`, US & UK) and UK `burnt offering` return expected results; backup export/import works.
2. **iOS in-place upgrade (v40 → v41):**
   - Repeat the same in-place upgrade test on an iOS device/simulator.
   - Confirm `database.db` has no `-wal`/`-shm` sidecars, iCloud backup exclusion still succeeds, and `user_annotations.db` opens in place with all user data intact.
3. **UI smoothness spot-check:**
   - Run broad searches (`and`, `not`, `lord`) and first-time Hebrew/Greek search on device to confirm zero UI jank while queries execute on the FFI background isolate.
