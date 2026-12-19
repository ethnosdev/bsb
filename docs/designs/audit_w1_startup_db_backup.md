# Workstream W1 — Startup, DB Resilience, Platform Backup & Runtime Interlinear Hotfixes

| Field | Value |
|---|---|
| **Workstream ID** | `W1` |
| **Release Wave** | Wave 1 (`v2.10.0` Release Blocker) |
| **Audit IDs Covered** | `AUD-02`, `AUD-03`, `AUD-04`, `AUD-16` (runtime half), `AUD-17`, `AUD-32` (startup half), `AUD-37` (startup crash guard), `AUD-50` (shell half), `AUD-55` (W1 tests), `AUD-58` (platform half) |
| **Depends On** | None |
| **Status** | Ready for Implementation |
| **Target Packages** | `flutter_app`, `database_builder` |
| **Master Plan** | [audit_master_plan.md](audit_master_plan.md) |

---

## 1. Overview & Goals

Workstream W1 eliminates every startup P0 crash and data-backup quota blocker prior to shipping `v2.10.0`, while delivering two zero-DB-rebuild runtime interlinear hotfixes (`LEFT JOIN pos` recovering 292 dropped words, and strict YHWH consonant matching fixing 268 mis-transliterated Hebrew words):

1. **Atomic, Corruption-Recovering `database.db` Initialization (`AUD-02`, `AUD-32`):**
   - Stream-copy `assets/database/database.db` in 256 KiB chunks into `$path.tmp`, flush, close, and atomically `rename()` to `$path`, always cleaning stale `.tmp` files.
   - Open `database.db` **once** on normal cold start (read `db.getVersion()` on the opened handle without closing and reopening).
   - On version mismatch (upgrade) or corruption recovery, call `deleteDatabase(path)` **before** writing `$path.tmp` so peak disk usage stays 1× (64 MB) instead of 2× (128 MB) on low-storage devices and no stale `-wal`/`-shm`/`-journal` sidecars corrupt the renamed file.
   - Catch open/validation errors and perform **at most 1** clean delete + re-copy before propagating the failure to `main()`, which displays a recoverable `StartupErrorApp` instead of hanging or crashing uncaught before `runApp()`.
2. **Platform Backup Exclusion for 64 MB Read-Only `database.db` (`AUD-03`):**
   - Exclude `database.db` and its SQLite sidecars (`-journal`, `-wal`, `-shm`) under `domain="database"` in Android `backup_rules.xml` and `data_extraction_rules.xml`, keeping `user_annotations.db` and `SharedPreferences` backed up within Android's 25 MB Auto Backup quota.
   - Invoke the existing `dev.ethnos.bsb/audio_storage` MethodChannel (`excludeFromBackup`) for `database.db` in `DatabaseHelper.init()` on iOS and macOS (swallowing `MissingPluginException` on Android/tests) to satisfy Apple App Store Guideline 2.23.
3. **Parallel Cold-Start Initialization (`AUD-32`):**
   - Collapse 7 serial `await`s in `main.dart` into a 2-stage `Future.wait` DAG while strictly preserving every dependency ordering (`UserSettings.init()` + `migrateAudioNarratorIfNeeded()` before `TabManager`/`AppState`/`initAudioService`).
4. **Persisted State & Shell Lifecycle Hardening (`AUD-04`, `AUD-37`, `AUD-50`):**
   - Validate deserialized `BibleTab` entries via `BibleTab.isValid` in `TabManager.init()`, dropping invalid entries before `HomePage` can dereference `activeTab.bookId!`.
   - Harden `UserPlanProgress.fromMap` against corrupt JSON / bad types (accepting both JSON `String` and `List`) and guard `ReadingPlanService.init()` so a corrupt progress row never crashes `main()`.
   - Guard `DeepLinkHandler.init()` against early disposal after `await getInitialLink()` and attach `onError` to `uriLinkStream.listen`.
   - Fix `TabManager.openTabOrReuse()` to clear `_isAddingTab = false` in all paths; fix `TabManager._saveToPrefs()` to preserve `_activeTabId` during deduplication and serialize async writes sequentially.
5. **Android & iOS Release Manifest Hygiene (`AUD-58`):**
   - Add `ITSAppUsesNonExemptEncryption = false` to `ios/Runner/Info.plist`.
   - Consolidate duplicate `<queries>` blocks and add multi-dot `pathPattern` + `pathSuffix=".bsbplaylist"` in `AndroidManifest.xml`.
6. **Runtime Interlinear Hotfixes (`AUD-16`, `AUD-17`):**
   - Switch `JOIN pos` to `LEFT JOIN pos` in `DatabaseHelper.getOriginalLanguageData` with `?? ''`, immediately recovering all 292 dropped words across 248 verses in `v2.10.0`.
   - Replace `word.contains('יהו')` in `transliterateHebrew` with strict consonant-stripped tetragrammaton matching (`^ו?[בכלמושה]?יהוה$`), fixing all 162 non-YHWH forms (268 occurrences) while matching 100% of YHWH occurrences across the Hebrew Bible.
7. **Automated Regression Suite (`AUD-55`):**
   - Replace the no-op `flutter_app/test/widget_test.dart` and add comprehensive unit/widget/FFI-SQLite tests covering every fix above.

---

## 2. Non-Goals / Out of Scope

Do **NOT** implement any of the following in this PR:

- **No `database.db` rebuild or schema bump:** Keep `DatabaseHelper._databaseVersion = 38`. Do not modify `database_builder/database.db`, `flutter_app/assets/database/database.db`, `interlinear_table.dart`, or `schema.dart` (owned by **W7**).
- **No `AUD-37` merge/legacy-ID/toast changes:** Leave `AnnotationService.restoreBackup` reading-plan `completedDays` reconciliation, `PlanCatalogView` legacy plan IDs, `dayNumber >= 1` UI guards, and false `"Day X completed!"` toasts to **W3B**.
- **No `AUD-32` `_RenderNumberGrid` changes:** Leave `_RenderNumberGrid` dry-layout / `TextPainter` fixes to **W6**.
- **No `AUD-50` UI widget changes:** Leave `ChapterText`, `ChapterChooser`, `NumericKeypadChooser`, `SnappyScrollPhysics`, and `ZoomWrapper` fixes to **W6**.
- **No `AUD-58` Android R8 minification or UI changes:** Do **NOT** touch `flutter_app/android/app/build.gradle.kts` (`isMinifyEnabled` is explicitly excluded by the Master Plan) and do not touch `chapter_chip.dart` or `drawer.dart` (owned by **W6**).
- **No `AUD-53` architecture refactors:** Do not extract `bsb_core` or remove unused methods from `TabManager` (owned by **W6/W8**).

---

## 3. Architectural Invariants

1. **Single-Open Version Check Invariant:** Never pass `version: _databaseVersion` when opening an *existing* `database.db` to inspect its version—`sqflite` mutates `PRAGMA user_version` during `openDatabase(..., version: V)` when `onUpgrade` is omitted, which would mask an outdated database! Open existing DBs **without** `version:`, inspect `await db.getVersion()` and verify the `bible` table exists, and only pass `version: _databaseVersion` when opening a freshly copied DB (whose bundled asset currently has `PRAGMA user_version = 0`).
2. **1× Peak Disk Space on Upgrade/Recovery:** Whenever replacing an existing `database.db` (version mismatch or corruption recovery), call `deleteDatabase(path)` **before** copying into `$path.tmp`. This caps peak storage at ~64 MB (critical on low-disk mobile devices) and removes stale `-wal`/`-shm`/`-journal` sidecars before atomic `rename(path)`. Because the copy writes to `$path.tmp` and only creates `database.db` via atomic `rename()`, a mid-copy crash or `ENOSPC` never leaves a half-written `database.db`.
3. **Re-Apply iOS/macOS Backup Exclusion Every `init()`:** Atomic `rename()` creates a new inode whose `NSURLIsExcludedFromBackupKey` extended attribute is unset. Invoking `excludeFromBackup` after opening `database.db` on every `init()` guarantees both fresh installs and upgrades stay excluded from iCloud Backup.
4. **Startup Dependency DAG:**
   ```
   Stage 1 (parallel):
     ├── DatabaseHelper.init()
     ├── UserSettings.init() ──► UserSettings.migrateAudioNarratorIfNeeded()
     └── ReadingPlanService.init()   (self-guarded; never throws fatal)
   Stage 2 (parallel, after Stage 1):
     ├── TabManager.init()           (depends on UserSettings)
     ├── AppState.init()             (depends on UserSettings & DatabaseHelper)
     └── initAudioService()          (depends on UserSettings & migrateAudioNarratorIfNeeded)
   ```
5. **Cross-Workstream Channel Contract:** Reuse the exact existing channel `dev.ethnos.bsb/audio_storage` and method `excludeFromBackup` with args `{'path': path}` registered in both `flutter_app/ios/Runner/AppDelegate.swift` and `flutter_app/macos/Runner/MainFlutterWindow.swift`. Do not rename the channel or create a duplicate native channel.
6. **Backward Compatibility:** Existing `SharedPreferences` tab lists (`openTabs`, `activeTabId`), existing `user_annotations.db` rows, and existing `database.db` v38 installations must upgrade/load seamlessly without wiping valid user data.

---

## 4. Ordered File-by-File Implementation Plan

### Step 1: Android Backup Exclusions (`AUD-03`)

#### 1A. `flutter_app/android/app/src/main/res/xml/backup_rules.xml`
Replace entire file contents so `database.db` and its SQLite sidecars are excluded while `user_annotations.db` and `SharedPreferences` remain included:

```xml
<?xml version="1.0" encoding="utf-8"?>
<full-backup-content>
    <exclude domain="file" path="audio/" />
    <exclude domain="database" path="database.db" />
    <exclude domain="database" path="database.db-journal" />
    <exclude domain="database" path="database.db-wal" />
    <exclude domain="database" path="database.db-shm" />
</full-backup-content>
```

#### 1B. `flutter_app/android/app/src/main/res/xml/data_extraction_rules.xml`
Replace entire file contents to mirror the exclusion in both `<cloud-backup>` and `<device-transfer>`:

```xml
<?xml version="1.0" encoding="utf-8"?>
<data-extraction-rules>
    <cloud-backup>
        <exclude domain="file" path="audio/" />
        <exclude domain="database" path="database.db" />
        <exclude domain="database" path="database.db-journal" />
        <exclude domain="database" path="database.db-wal" />
        <exclude domain="database" path="database.db-shm" />
    </cloud-backup>
    <device-transfer>
        <exclude domain="file" path="audio/" />
        <exclude domain="database" path="database.db" />
        <exclude domain="database" path="database.db-journal" />
        <exclude domain="database" path="database.db-wal" />
        <exclude domain="database" path="database.db-shm" />
    </device-transfer>
</data-extraction-rules>
```

---

### Step 2: Platform Manifest Hygiene (`AUD-58` platform half)

#### 2A. `flutter_app/ios/Runner/Info.plist`
Insert `ITSAppUsesNonExemptEncryption` inside the top-level `<dict>` (e.g., right after `CFBundleVersion`):

```xml
	<key>ITSAppUsesNonExemptEncryption</key>
	<false/>
```

#### 2B. `flutter_app/android/app/src/main/AndroidManifest.xml`
1. **Consolidate `<queries>`:** Move the `ACTION_PROCESS_TEXT` `<intent>` from the bottom `<queries>` block (currently lines 108–114) into the top `<queries>` block (lines 8–26), and delete the duplicate bottom `<queries>` element (keep the comment above the moved `<intent>`).
2. **Multi-dot `.bsbplaylist` matching:** In the `.bsbplaylist` `<intent-filter>` (currently lines 71–80), add multi-dot `pathPattern` entries for API < 31 and `android:pathSuffix=".bsbplaylist"` for API 31+:

```xml
            <!-- Intent filter for opening .bsbplaylist files -->
            <intent-filter>
                <action android:name="android.intent.action.VIEW" />
                <category android:name="android.intent.category.DEFAULT" />
                <category android:name="android.intent.category.BROWSABLE" />
                <data android:scheme="content" />
                <data android:scheme="file" />
                <data android:mimeType="*/*" />
                <data android:host="*" />
                <data android:pathSuffix=".bsbplaylist" />
                <data android:pathPattern=".*\\.bsbplaylist" />
                <data android:pathPattern=".*\\..*\\.bsbplaylist" />
                <data android:pathPattern=".*\\..*\\..*\\.bsbplaylist" />
                <data android:pathPattern=".*\\..*\\..*\\..*\\.bsbplaylist" />
            </intent-filter>
```

> **Out of Scope Reminder:** Do **NOT** edit `flutter_app/android/app/build.gradle.kts`.

---

### Step 3: Atomic Streaming DB Copy, Single-Open, Corruption Recovery, Apple Backup Exclusion & `LEFT JOIN pos` (`AUD-02`, `AUD-03`, `AUD-16`, `AUD-32`)

**File:** `flutter_app/lib/infrastructure/database.dart`

1. **Add testability hooks & Apple backup channel constant** on `DatabaseHelper`:
   - Add typedefs at top of file (or inside `database.dart`):
     ```dart
     typedef DatabaseAssetLoader = Future<ByteData> Function(String assetPath);
     typedef DatabaseBackupExcluder = Future<void> Function(String path);
     ```
   - Add fields and optional named constructor parameters (defaulting to production implementations so `DatabaseHelper()` continues to work with zero arguments):
     ```dart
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

     DatabaseHelper({
       Future<String> Function()? databasesPathProvider,
       DatabaseFactory? databaseFactory,
       DatabaseAssetLoader? assetLoader,
       DatabaseBackupExcluder? backupExcluder,
       bool? isApplePlatform,
     }) : _databasesPathProvider = databasesPathProvider,
          _databaseFactoryOverride = databaseFactory,
          _assetLoader = assetLoader ?? rootBundle.load,
          _backupExcluder = backupExcluder,
          _isApplePlatform =
              isApplePlatform ?? (!kIsWeb && (Platform.isIOS || Platform.isMacOS));
     ```
   - Add small private wrappers so production uses standard `sqflite` top-level functions while unit tests can inject `databaseFactoryFfi`:
     ```dart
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
     ```
   - Add a `close()` helper (helpful in tests and recovery):
     ```dart
     Future<void> close() async {
       if (_isDatabaseOpen) {
         await _database.close();
         _isDatabaseOpen = false;
       }
     }
     ```
     Track `bool _isDatabaseOpen = false;` (also set `_isDatabaseOpen = true;` in `setDatabaseForTesting`).

2. **Rewrite `init()` (lines 42–66) with single-open, stale `.tmp` cleanup, 1× disk-space upgrade, 1-retry corruption recovery, and Apple backup exclusion:**

   ```dart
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
       throw StateError('Copied database is missing ${Schema.bibleTextTable} table');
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
   ```

   > **Note on `getDatabaseVersion(String path)` (lines 68–73):** Keep this method if anything calls it, or remove it if unused. Check with grep: it is only called inside `database.dart:54`; removing or deprecating it is fine—prefer removing dead helper unless kept `@visibleForTesting`.

3. **Rewrite `_copyDatabaseFromAssets(String path)` (lines 75–83) to stream-write chunks to `$path.tmp` and atomically `rename()`:**

   ```dart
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
   ```

4. **Fix `AUD-16` (runtime half) in `getOriginalLanguageData` (lines 224–281):**
   - Line 237: change:
     ```dart
     'JOIN ${Schema.partOfSpeechTable} p ON i.${Schema.ilColPartOfSpeech} = p.${Schema.posColId} '
     ```
     to:
     ```dart
     'LEFT JOIN ${Schema.partOfSpeechTable} p ON i.${Schema.ilColPartOfSpeech} = p.${Schema.posColId} '
     ```
   - Line 274: change:
     ```dart
     partOfSpeech: row[Schema.ilColPartOfSpeech] as String,
     ```
     to:
     ```dart
     partOfSpeech: (row[Schema.ilColPartOfSpeech] as String?) ?? '',
     ```
   - Verified in live `hebrew_greek_screen.dart:314`: `Text(word.partOfSpeech)` renders `''` safely with no null-dereference or layout crash, and all 292 dropped tokens across 248 verses (e.g., Matt 3:11 `ὑμᾶς`, 1 Sam 21:11 6 words, Gen 14:18 `וּמַלְכִּי־`) are immediately recovered.

---

### Step 4: Parallel Cold-Start & Recoverable Startup Error Screen (`AUD-02`, `AUD-32`)

**File:** `flutter_app/lib/main.dart`

1. Extract startup initialization into a top-level `@visibleForTesting` helper `initializeAppServices()` that runs the exact 2-stage parallel DAG:
   ```dart
   Future<void> initializeAppServices() async {
     // Stage 1: Independent I/O initializers
     await Future.wait([
       getIt<DatabaseHelper>().init(),
       () async {
         final settings = getIt<UserSettings>();
         await settings.init();
         await settings.migrateAudioNarratorIfNeeded();
       }(),
       getIt<ReadingPlanService>().init(),
     ]);

     // Stage 2: Initializers depending on UserSettings and/or DatabaseHelper
     await Future.wait([
       getIt<TabManager>().init(),
       getIt<AppState>().init(),
       initAudioService(),
     ]);
   }
   ```
2. Update `main()` to catch fatal startup exceptions (such as unrecoverable `ENOSPC` during `DatabaseHelper.init()`) and render `StartupErrorApp` instead of hanging before `runApp()`:
   ```dart
   Future<void> main() async {
     WidgetsFlutterBinding.ensureInitialized();
     setupServiceLocator();
     try {
       await initializeAppServices();
       runApp(const MyApp());
     } catch (e, stack) {
       debugPrint('Fatal startup initialization error: $e\n$stack');
       runApp(
         StartupErrorApp(
           error: e,
           onRetry: () async {
             await initializeAppServices();
             runApp(const MyApp());
           },
         ),
       );
     }
   }
   ```
3. Add `StartupErrorApp` widget in `flutter_app/lib/main.dart` (or a small sibling `flutter_app/lib/ui/startup_error_app.dart` exported/imported by `main.dart` and `widget_test.dart`):
   - `StatefulWidget` with `final Object error;` and `final Future<void> Function() onRetry;`.
   - Detects low-storage errors (`error is FileSystemException && (error.osError?.errorCode == 28 || error.message.toLowerCase().contains('no space'))`) to show a tailored message:
     - Low storage: `'Not enough storage space to set up the Bible database. Please free up at least 70 MB of storage and try again.'`
     - Generic: `'Unable to load the Bible database. Please try again.'`
   - Renders a clean `MaterialApp(debugShowCheckedModeBanner: false, title: Strings.appName, theme: ThemeData.light(), darkTheme: ThemeData.dark(), themeMode: ThemeMode.system, home: Scaffold(...))` with:
     - `Icon(Icons.error_outline, size: 48)`
     - Heading `'Unable to Start BSB'`
     - Explanatory message (updated if retry fails again)
     - `FilledButton(key: const ValueKey('startup_retry_button'), onPressed: _isRetrying ? null : _handleRetry, child: _isRetrying ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Retry'))`
   - `_handleRetry()` sets `_isRetrying = true`, calls `await widget.onRetry()`, and in `catch (e)` updates `_currentError = e` and resets `_isRetrying = false` (guarded by `mounted`).

---

### Step 5: `BibleTab.isValid` & `TabManager` Lifecycle/Persistence Fixes (`AUD-04`, `AUD-50` shell half)

#### 5A. `flutter_app/lib/ui/tabs/bible_tab.dart`
1. Add `isValid` getter:
   ```dart
   bool get isValid {
     if (id.trim().isEmpty) return false;
     if (isPlaylist) {
       return playlistId != null && playlistId!.trim().isNotEmpty;
     }
     final b = bookId;
     final c = chapter;
     if (b == null || c == null) return false;
     if (b < 1 || b > 66) return false;
     final maxChapters = bookIdToChapterCountMap[b];
     if (maxChapters == null) return false;
     return c >= 1 && c <= maxChapters;
   }
   ```
2. In `BibleTab.fromJson(Map<String, dynamic> json)` (lines 77–88), normalize blank `id` to `null` so a valid tab with an empty string `id` receives a fresh UUID instead of failing validation:
   ```dart
   factory BibleTab.fromJson(Map<String, dynamic> json) {
     final rawId = json['id'] as String?;
     return BibleTab(
       id: (rawId != null && rawId.trim().isNotEmpty) ? rawId : null,
       bookId: json['bookId'] as int?,
       chapter: json['chapter'] as int?,
       sectionHeading: json['sectionHeading'] as String?,
       targetVerse: json['targetVerse'] as int?,
       playlistId: json['playlistId'] as String?,
       playlistTitle: json['playlistTitle'] as String?,
       scrollOffset: (json['scrollOffset'] as num?)?.toDouble() ?? 0.0,
     );
   }
   ```

#### 5B. `flutter_app/lib/ui/tabs/tab_manager.dart`
1. **Validate tabs in `init()` (lines 38–69):**
   - Clear `_tabs` and `_history` at the start of `init()` (defensive against double-init).
   - Track `bool droppedInvalid = false;`.
   - Inside the `for (final jsonStr in savedJsonList)` loop:
     ```dart
     try {
       final decoded = jsonDecode(jsonStr);
       if (decoded is! Map<String, dynamic>) {
         droppedInvalid = true;
         continue;
       }
       final tab = BibleTab.fromJson(decoded);
       if (!tab.isValid) {
         debugPrint('Dropping invalid saved tab: $jsonStr');
         droppedInvalid = true;
         continue;
       }
       final key = tab.isPlaylist
           ? 'playlist_${tab.playlistId}'
           : '${tab.bookId}_${tab.chapter}';
       if (seen.add(key)) {
         _tabs.add(tab);
       }
     } catch (e) {
       debugPrint('Error parsing saved tab: $e');
       droppedInvalid = true;
     }
     ```
   - After resolving `_activeTabId`, if `droppedInvalid` is `true`, persist the cleaned list via `await _saveToPrefs();` so corrupt entries are permanently pruned.
2. **Clear `_isAddingTab` in `openTabOrReuse()` (line 125):**
   - Set `_isAddingTab = false;` as the **first statement** of `openTabOrReuse(...)`, so all three code paths (exact chapter match, `previousChapters` reuse, and fallthrough to `openTab`) clear `_isAddingTab`.
3. **Preserve `_activeTabId` during deduplication & serialize writes in `_saveToPrefs()` (lines 358–376):**
   - Add field `Future<void> _saveQueue = Future<void>.value();` and `@visibleForTesting Future<void> flushPendingSaves() => _saveQueue;`.
   - Replace `_saveToPrefs()` with:
     ```dart
     Future<void> _saveToPrefs() {
       final keyToIndex = <String, int>{};
       final uniqueTabs = <BibleTab>[];

       for (final tab in _tabs) {
         final key = tab.isPlaylist
             ? 'playlist_${tab.playlistId}'
             : '${tab.bookId}_${tab.chapter}';
         final existingIdx = keyToIndex[key];
         if (existingIdx == null) {
           keyToIndex[key] = uniqueTabs.length;
           uniqueTabs.add(tab);
         } else if (tab.id == _activeTabId) {
           // Keep the active tab (preserving its ID and target metadata) over an
           // inactive duplicate pointing to the same chapter/playlist.
           uniqueTabs[existingIdx] = tab;
         }
       }

       final snapshotJson = uniqueTabs
           .map((tab) => jsonEncode(tab.toJson()))
           .toList();
       final snapshotActiveId =
           (_activeTabId != null && uniqueTabs.any((t) => t.id == _activeTabId))
           ? _activeTabId
           : (uniqueTabs.isNotEmpty ? uniqueTabs.first.id : null);

       _saveQueue = _saveQueue
           .catchError((_) {})
           .then((_) async {
             await _userSettings.setSavedTabsJson(snapshotJson);
             await _userSettings.setSavedActiveTabId(snapshotActiveId);
           });
       return _saveQueue;
     }
     ```

---

### Step 6: `DeepLinkHandler` Dispose Race & Stream Error Guard (`AUD-50` shell half)

**Files:**
- `flutter_app/lib/infrastructure/deep_link_handler.dart`
- `flutter_app/lib/ui/home/home.dart` (line 64: `unawaited(_deepLinkHandler!.init(context));`)

In `deep_link_handler.dart`:
1. Add `bool _disposed = false;`.
2. Update `init(BuildContext context)` (lines 27–45) to return `Future<void>`, guard `_disposed` after `await getInitialLink()`, and attach `onError` to `uriLinkStream.listen`:
   ```dart
   /// Initializes listening to incoming deep links.
   Future<void> init(BuildContext context) async {
     if (_disposed) return;

     // Check initial link on app start
     try {
       final initialUri = await _appLinks.getInitialLink();
       if (_disposed || !context.mounted) return;
       if (initialUri != null) {
         unawaited(handleIncomingUri(context, initialUri));
       }
     } catch (e) {
       debugPrint('DeepLinkHandler: Error retrieving initial link: $e');
     }

     if (_disposed || !context.mounted) return;

     // Listen to incoming links while running
     await _sub?.cancel();
     if (_disposed || !context.mounted) return;
     _sub = _appLinks.uriLinkStream.listen(
       (uri) {
         if (!_disposed && context.mounted) {
           unawaited(handleIncomingUri(context, uri));
         }
       },
       onError: (Object error, StackTrace stackTrace) {
         debugPrint('DeepLinkHandler: Error on uriLinkStream: $error');
       },
     );
   }

   void dispose() {
     _disposed = true;
     unawaited(_sub?.cancel());
     _sub = null;
   }
   ```
3. In `flutter_app/lib/ui/home/home.dart:64`, update `_deepLinkHandler!.init(context);` to `unawaited(_deepLinkHandler!.init(context));` (note `dart:async` is already imported on line 1).

---

### Step 7: Reading Plan Startup Crash Guard (`AUD-37` startup guard ONLY)

#### 7A. `flutter_app/lib/infrastructure/reading_plan_models.dart`
Harden `UserPlanProgress.fromMap` (lines 253–286) using safe parsers that accept both JSON-encoded `String` and `List` without crashing on corrupt JSON or wrong element types:

```dart
  static Set<int> _parseCompletedDays(dynamic raw) {
    try {
      final dynamic decoded = raw is String ? jsonDecode(raw) : raw;
      if (decoded is! List) return <int>{};
      final result = <int>{};
      for (final item in decoded) {
        if (item is num) {
          final day = item.toInt();
          if (day >= 1) result.add(day);
        } else if (item is String) {
          final day = int.tryParse(item);
          if (day != null && day >= 1) result.add(day);
        }
      }
      return result;
    } catch (_) {
      return <int>{};
    }
  }

  static Set<String> _parseCompletedReadings(dynamic raw) {
    try {
      final dynamic decoded = raw is String ? jsonDecode(raw) : raw;
      if (decoded is! List) return <String>{};
      return decoded
          .where((e) => e != null)
          .map((e) => e.toString())
          .where((s) => s.isNotEmpty)
          .toSet();
    } catch (_) {
      return <String>{};
    }
  }

  factory UserPlanProgress.fromMap(Map<String, dynamic> map) {
    final rawPlanId = map['plan_id'];
    if (rawPlanId is! String || rawPlanId.trim().isEmpty) {
      throw const FormatException('Missing or invalid reading plan plan_id');
    }

    final rawStartedAt = map['started_at'];
    final startedAt = rawStartedAt is num
        ? DateTime.fromMillisecondsSinceEpoch(rawStartedAt.toInt())
        : DateTime.fromMillisecondsSinceEpoch(0);

    final rawLastReadAt = map['last_read_at'];
    final lastReadAt = rawLastReadAt is num
        ? DateTime.fromMillisecondsSinceEpoch(rawLastReadAt.toInt())
        : null;

    final rawIsActive = map['is_active'];
    final isActive =
        rawIsActive == true || (rawIsActive is num && rawIsActive.toInt() == 1);

    return UserPlanProgress(
      planId: rawPlanId,
      trackId: map['track_id'] is String ? map['track_id'] as String : '',
      paceId: map['pace_id'] is String ? map['pace_id'] as String : '',
      totalDays: (map['total_days'] is num)
          ? (map['total_days'] as num).toInt()
          : 0,
      startedAt: startedAt,
      lastReadAt: lastReadAt,
      completedDays: _parseCompletedDays(map['completed_days']),
      completedReadingIds: _parseCompletedReadings(map['completed_readings']),
      isActive: isActive,
    );
  }
```

#### 7B. `flutter_app/lib/infrastructure/reading_plan_service.dart`
Guard `init()` (lines 17–20) so a corrupt SQLite row or DB exception never aborts `main()`:

```dart
  Future<void> init() async {
    try {
      final active = await _dbHelper.getActivePlanProgress();
      activeProgressNotifier.value = active;
    } catch (e, stack) {
      debugPrint('ReadingPlanService.init failed: $e\n$stack');
      activeProgressNotifier.value = null;
    }
  }
```

---

### Step 8: Strict YHWH Tetragrammaton Matching in `transliterateHebrew` (`AUD-17`)

**File:** `database_builder/lib/src/language/transliterate.dart`

1. Add precompiled top-level regexes right above `transliterateHebrew`:
   ```dart
   final _hebrewEndMarkerRegex = RegExp(r'[\u05C3][פס]?$|[פס]$|[־-]$');
   final _hebrewNonConsonantRegex = RegExp(r'[^\u05D0-\u05EA]');
   // Matches YHWH with optional conjunction ו and/or single-letter prefix
   // (ב, כ, ל, מ, ו, ש, ה). Verified against all 300k+ Hebrew/Aramaic tokens
   // in database.db: 0 missed YHWH forms (including double-prefixed וליהוה,
   // וביהוה, ומיהוה) and 0 false positives across all 162 non-YHWH forms.
   final _yhwhConsonantsRegex = RegExp(r'^ו?[בכלמושה]?יהוה$');
   ```
2. Replace lines 309–331 of `transliterateHebrew`:
   ```dart
   String transliterateHebrew(String word) {
     if (word.isEmpty) return '';

     // Strip end markers (sof pasuq, parashah markers) and capture maqaf
     final hasMaqaf = word.endsWith('־') || word.endsWith('-');
     var clean = word.replaceAll(_hebrewEndMarkerRegex, '');

     // Special casing for the Divine Name (YHWH) and its prefixed variants
     final consonantsOnly = clean.replaceAll(_hebrewNonConsonantRegex, '');
     if (_yhwhConsonantsRegex.hasMatch(consonantsOnly)) {
       return hasMaqaf ? 'Yah·weh-' : 'Yah·weh';
     }

     // Archaic Qere/Ketiv "hi" (pronounced hî)
     if (word.startsWith('הִוא') ||
         word.startsWith('הִ֛וא') ||
         word.startsWith('הִ֥וא') ||
         word.startsWith('הִ֗וא')) {
       return 'hî';
     }
   ```
   (Remove the now-duplicate `var clean = word; final hasMaqaf = ...; clean = clean.replaceAll(...);` lines immediately below the `הִוא` check so `clean` flows directly into `accentRegex` stripping.)

---

## 5. Automated Test Plan (`AUD-55`)

### 5.1 New File: `flutter_app/test/database_helper_resilience_test.dart`
Use `sqflite_common_ffi` (`sqfliteFfiInit()`) with a per-test temp directory (`Directory.systemTemp.createTempSync`) and a helper that creates a minimal valid SQLite database (`bible`, `verses_search`, `interlinear`, `original`, `english`, `pos` tables) into bytes for `assetLoader`:

1. **Fresh install atomic copy & `.tmp` cleanup:**
   - Pre-seed a stale `database.db.tmp` in temp DB dir.
   - Run `DatabaseHelper(databasesPathProvider: ..., databaseFactory: databaseFactoryFfi, assetLoader: ..., isApplePlatform: false).init()`.
   - Assert `database.db` exists, `database.db.tmp` does **not** exist, `user_version == 38`, and `getChapter(1, 1)` returns seeded verse.
2. **Existing valid v38 DB does NOT re-copy:**
   - Call `init()` a second time with a counting `assetLoader`.
   - Assert `assetLoaderCalls == 0` (single-open, no re-copy).
3. **Outdated DB version (v37) deletes old DB before copy and upgrades to v38:**
   - Seed a v37 SQLite DB on disk, run `init()` with v38 asset bytes.
   - Assert `assetLoaderCalls == 1`, `database.db.tmp` is absent, DB version is now `38`, and new content is readable.
4. **Corrupt `database.db` triggers 1 clean recovery re-copy:**
   - Write non-SQLite garbage bytes (`'corrupt bytes'`) to `database.db`.
   - Run `init()`.
   - Assert `assetLoaderCalls == 1`, recovery succeeds, and DB queries work cleanly.
5. **Persistent failure propagates cleanly (no infinite loop):**
   - Write corrupt bytes to `database.db` and provide an `assetLoader` that throws `FileSystemException('No space left on device', '', OSError('No space left on device', 28))`.
   - Assert `init()` throws `FileSystemException`, `assetLoaderCalls == 1`, and no `.tmp` file remains.
6. **Apple backup exclusion & Android/test `MissingPluginException` handling:**
   - With `isApplePlatform: true` and mock `MethodChannel('dev.ethnos.bsb/audio_storage')`, assert `excludeFromBackup` is called with `{'path': expectedDbPath}` on both fresh install and existing-DB open.
   - With `isApplePlatform: true` and NO mock handler (`MissingPluginException`), assert `init()` succeeds cleanly.
   - With `isApplePlatform: false`, assert `excludeFromBackup` is NOT called.
7. **`AUD-16` `LEFT JOIN pos` recovery (synthetic + real `assets/database/database.db`):**
   - Synthetic FFI DB: insert an `interlinear` row with `pos = -1`; assert `getOriginalLanguageData` returns the word with `partOfSpeech == ''`.
   - Real `assets/database/database.db` (opened read-only via `databaseFactoryFfi`):
     - Matt 3:11 (`Reference(bookId: 40, chapter: 3, verse: 11)`): assert `OriginalWord` list contains `word == 'ὑμᾶς'` with `englishGloss == 'you'` and `partOfSpeech == ''`.
     - 1 Sam 21:11 (`Reference(bookId: 9, chapter: 21, verse: 11)`): assert all 6 `pos = -1` tokens (`מֶ֣לֶךְ`, `הָאָ֑רֶץ`, `הֲל֣וֹא`, `בַמְּחֹלוֹת֙`, `לֵאמֹ֔ר`, `הִכָּ֤ה`) are present.
     - Gen 14:18 (`Reference(bookId: 1, chapter: 14, verse: 18)`): assert `וּמַלְכִּי־` is present.

### 5.2 Replace `flutter_app/test/widget_test.dart`
Replace the placeholder `expect(true, isTrue)` test with meaningful smoke tests:
- `StartupErrorApp` renders generic message for unknown error and storage-specific message for POSIX `ENOSPC` (`errorCode: 28`).
- Tapping `startup_retry_button` invokes `onRetry` and re-enables with updated error text if `onRetry` throws again.

### 5.3 Expand `flutter_app/test/tab_manager_test.dart`
Add tests for:
- `BibleTab.isValid`: valid chapter (Gen 1, Jude 1, Ps 150), valid playlist (`playlistId: 'p1'`), invalid chapter (`bookId: null`, `chapter: null`, `bookId: 0`, `bookId: 67`, `chapter: 0`, `bookId: 65, chapter: 2`), invalid playlist (`playlistId: ''`, `playlistId: '   '`).
- `TabManager.init()` drops malformed JSON, non-object JSON, out-of-range book/chapter tabs, and empty-playlistId tabs while preserving valid tabs and picking a valid `activeTabId`.
- `openTabOrReuse()` clears `isAddingTab == false` across all 3 paths: (a) target chapter already open, (b) reusing a tab from `previousChapters`, (c) opening a new tab.
- `_saveToPrefs()` deduplication preserves `_activeTabId` when two tabs share `(bookId, chapter)` (active tab is the second duplicate) and persists valid `savedActiveTabId` matching the saved tab list.
- Sequential serialization: rapid back-to-back mutations (`openTab`, `closeTab`, `openTab`) followed by `await tabManager.flushPendingSaves()` persist the final state deterministically.

### 5.4 Expand `flutter_app/test/deep_link_handler_test.dart`
Add a `_FakeAppLinks` stub implementing `AppLinks` (`getInitialLink()` backed by a `Completer<Uri?>`, `uriLinkStream` backed by a `StreamController<Uri>.broadcast()`):
- **Early dispose before `getInitialLink()` completes:** Call `handler.init(context)`, call `handler.dispose()`, then complete `initialLinkCompleter` with `bsb://bible/43/3/16` and emit `bsb://bible/1/1` on `uriLinkStream`. Assert `mockTabManager.openTabCallCount == 0` and `uriLinkStream.hasListener == false`.
- **Stream error resilience:** Call `await handler.init(context)`, add an error to `uriLinkStream`, then emit a valid URI `bsb://bible/19/23`. Assert no unhandled exception and valid URI still opens tab `(19, 23)`.

### 5.5 Expand `flutter_app/test/reading_plan_service_test.dart`
Add tests for:
- `UserPlanProgress.fromMap` with corrupt JSON in `completed_days` (`'{bad json'`) and `completed_readings` (`'not-a-list'`) returns empty sets instead of throwing.
- `UserPlanProgress.fromMap` accepts both JSON-encoded `String` (`'[1, 2]'`) and native `List` (`[1, 2]`, `['1_r1']`) values.
- `UserPlanProgress.fromMap` throws `FormatException` when `plan_id` is missing or blank.
- `ReadingPlanService.init()` catches an exception thrown by `_dbHelper.getActivePlanProgress()`, sets `activeProgressNotifier.value = null`, and completes without throwing.

### 5.6 Expand `database_builder/test/language_test.dart`
In `group('transliterateHebrew', ...)`:
- Expand positive YHWH test to cover single prefixes (`בַֽיהוָ֔ה`, `הַֽיהוָה֙`, `וַ֖יהוָ֣ה`, `כַּיהוָ֖ה`, `לַיהוָ֖ה`, `מֵיְהוָ֖ה`, `שֶׁיֲהוָ֥ה`), double prefixes (`וְלַֽיהוָ֖ה`, `וּבַֽיהוָ֣ה`, `וּמֵיְהוָ֗ה`), end markers (`יְהֹוִֽה׃ס`, `לַֽיהוָֽה׃פ`), and maqaf (`יְהוָֽה־` → `'Yah·weh-'`).
- Add negative test `'does not transliterate non-YHWH words containing יהו as Yah·weh'` verifying:
  - `בִּֽיהוּדָ֔ה` (Judah) != `'Yah·weh'`
  - `וִיהוֹשֻׁ֣עַ` (Joshua) != `'Yah·weh'`
  - `יְהוֹנָתָן` (Jonathan) != `'Yah·weh'`
  - `יְהוֹשָׁפָט` (Jehoshaphat) != `'Yah·weh'`
  - `פִּ֔יהוּ` ("his mouth") != `'Yah·weh'`
  - `אָחִ֖יהוּ` ("his brother") != `'Yah·weh'`

---

## 6. Verification & Acceptance Checklist

Run all commands below and verify zero errors/warnings and 100% passing tests:

```bash
# 1. Static analysis (both packages)
cd flutter_app && flutter analyze
cd database_builder && dart analyze

# 2. Targeted W1 tests
cd flutter_app && flutter test \
  test/database_helper_resilience_test.dart \
  test/widget_test.dart \
  test/tab_manager_test.dart \
  test/deep_link_handler_test.dart \
  test/reading_plan_service_test.dart

cd database_builder && dart test \
  test/language_test.dart \
  test/hebrew_transliterate_benchmark_test.dart

# 3. Full test suites (both packages)
cd flutter_app && flutter test
cd database_builder && dart test
```

### Final Acceptance Criteria
- [ ] `backup_rules.xml` and `data_extraction_rules.xml` exclude `database.db`, `database.db-journal`, `database.db-wal`, `database.db-shm` under `domain="database"` while keeping `user_annotations.db` and `SharedPreferences` backed up.
- [ ] `DatabaseHelper.init()` opens an up-to-date `database.db` only once, cleans stale `.tmp` files, copies atomically via `$path.tmp` + `rename()` (deleting old DB first on upgrade for 1× disk usage), recovers once from corruption, and calls `excludeFromBackup` on Apple platforms.
- [ ] `main.dart` runs the 2-stage `Future.wait` startup DAG and renders `StartupErrorApp` with a working Retry button if fatal initialization fails.
- [ ] `TabManager.init()` drops invalid persisted tabs via `BibleTab.isValid`; `openTabOrReuse()` clears `_isAddingTab`; `_saveToPrefs()` preserves `_activeTabId` and serializes writes.
- [ ] `DeepLinkHandler` guards `_disposed` across `getInitialLink()` and handles `uriLinkStream` errors.
- [ ] `UserPlanProgress.fromMap` and `ReadingPlanService.init()` survive corrupt JSON without crashing startup.
- [ ] `Info.plist` includes `ITSAppUsesNonExemptEncryption = false`; `AndroidManifest.xml` has a single consolidated `<queries>` block and multi-dot `pathPattern` + `pathSuffix=".bsbplaylist"`; `build.gradle.kts` is untouched.
- [ ] `DatabaseHelper.getOriginalLanguageData` uses `LEFT JOIN pos` and recovers Matt 3:11 `ὑμᾶς`, 1 Sam 21:11, and Gen 14:18 `וּמַלְכִּי־`.
- [ ] `transliterateHebrew` uses `^ו?[בכלמושה]?יהוה$` on end-marker-stripped consonants, passes all positive/negative YHWH unit tests, and passes `hebrew_transliterate_benchmark_test.dart` (>96% match rate).
