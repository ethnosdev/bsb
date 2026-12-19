# Design Doc W3A — Backup Atomicity, Playlist Safety & Real-SQLite Test Suite

## Metadata

| Field | Value |
|---|---|
| **Workstream** | W3A — Backup Atomicity, Playlist Safety & Real-SQLite Test Suite |
| **Release Wave** | Wave 1 (`v2.10.0` Release Blocker) |
| **Master Plan** | [audit_master_plan.md](audit_master_plan.md) |
| **Source Audit** | [phase1_audit_report.md](../audit/phase1_audit_report.md) |
| **Audit IDs Covered** | `AUD-01` (P0), `AUD-09` (P1), `AUD-11` (P1), `AUD-12` (P1), `AUD-14` (P1), `AUD-34` (P2), `AUD-55` (Annotations SQLite tests) |
| **Depends On** | W1 (recommended; minor non-overlapping edit in `TabManager`) |
| **Target Package** | `flutter_app` |
| **Status** | Ready for Implementation |

---

## 1. Overview & Goals

This workstream eliminates every P0/P1 data-loss, primary-key-collision, backup-corruption, and untrusted-input vulnerability in the user-data persistence layer (`user_annotations.db`, JSON backup/restore, and playlist sharing), and replaces the current fake-only test blind spot with a real `sqflite_common_ffi` SQLite regression suite.

### Concrete Goals
1. **Fix `PlaylistService.duplicatePlaylist` P0 PK collision (`AUD-01`):** Generate a fresh `Uuid().v4()` for every duplicated `PlaylistItem` (and `Playlist`) so duplicating a playlist in real SQLite never steals items from the original playlist.
2. **Isolate imported shared playlists (`AUD-09`):** Always regenerate fresh `Uuid().v4()` IDs for the imported `Playlist` and all its `PlaylistItem`s on save so importing a shared playlist never overwrites an existing local playlist or steals `playlist_items` rows from unrelated playlists.
3. **Make backup restore atomic & invariant-preserving (`AUD-11`):** Execute both Replace and Merge restore operations inside a single SQLite `db.transaction(...)` on `AnnotationDatabaseHelper`, and guarantee that at most one `reading_plan_progress` row has `is_active = 1` before commit.
4. **Harden decompression and JSON deserialization (`AUD-12`):**
   - Cap compressed (256 KB) and inflated (1 MB) payload sizes in `PlaylistShareHandler.decodePlaylistFromUrl` using streaming chunked `ZLibDecoder` with a bounded sink to prevent OOM zlib bombs.
   - Reject `{}` and arbitrary non-playlist JSON in `Playlist.fromMap` / `Playlist.fromJson` (requiring recognized playlist keys).
   - Tighten `AnnotationBackup.fromMap` / `fromJson` to enforce `1 <= version <= currentVersion`, valid `app == 'bsb'` when present, at least one recognized backup collection key (`highlights`, `notes`, `playlists`, `reading_plans`) with strict `List<Map<String, dynamic>>` validation, and strict field/range validation across `Highlight.fromMap`, `Note.fromMap`, `Playlist.fromMap`, `PlaylistItem.fromMap`, and `UserPlanProgress.fromMap` throwing `FormatException` (never raw `TypeError` or `AssertionError` / null-deref crashes).
5. **Sync playlist UI and open tabs after backup restore (`AUD-14`):** Add `PlaylistService.notifyChanged()` and `TabManager.reconcilePlaylistTabs(...)`, and invoke both from `AnnotationService.restoreBackup` so `PlaylistsPage`, `PlaylistPresentationPage`, and open playlist tabs immediately reflect restored/deleted/renamed playlists.
6. **Fix `AnnotationFileHandler` UI completeness and error handling (`AUD-34`):** Include `readingPlans` in empty-export checks, `hasExisting` checks, confirmation counts, and completion snackbars; explicitly warn in Replace mode that **highlights, notes, playlists, and reading plans** will all be deleted; wrap file I/O and `restoreBackup` in `try/catch` with user-facing error dialogs.
7. **Add a real-SQLite FFI test suite (`AUD-55`):** Create `flutter_app/test/annotation_database_ffi_test.dart` exercising real SQLite CRUD, v1→v5 migrations, `duplicatePlaylist`, shared-playlist import isolation, atomic Replace/Merge rollback on mid-transaction failure, single-active-plan invariant, zlib bomb & malformed JSON rejection, tab reconciliation, and `AnnotationFileHandler` warnings/errors.

---

## 2. Non-Goals / Out of Scope

Do **not** implement any of the following in this PR — they belong to **W3B (Wave 2)** or are explicitly excluded in [audit_master_plan.md](audit_master_plan.md):

- **`AUD-10` (W3B):** `PassageTrimDialog` footnote word-ID desynchronization.
- **`AUD-13` (W3B):** Stale trimmed/split highlight `text` (`Highlight.copyWith(clearText: true)`).
- **`AUD-15` (W3B):** Android `content://` `MainActivity.kt` `ContentResolver` MethodChannel reader.
- **`AUD-35`–`AUD-42` (W3B):** Playlist note title clearing, `PlaylistPresentationPage` missing-playlist view, `PassageRangePickerDialog` fixes, reading-plan `completedDays` reconciliation / legacy plan ID migration / `"Day X completed!"` toast / `resetPlan` / nested `Scaffold`, `HighlightsAndNotesPage._formatDate`, `NoteViewerSheet` consolidation & unsaved-draft guards, `PRAGMA foreign_keys = ON`, `_initFuture` memoization, N+1 `_fetchSnippets` caching, `MarkdownBody` remote image blocking.
- **`AUD-57` (W3B):** Silent DB error swallowing in annotation/playlist pages, `titleController` disposal, double-tap guards, `toMarkdown()` improvements, dead-code pruning.
- **`AUD-41` `highlights.color` column-type migration (Excluded globally):** Do **not** bump `user_annotations.db` past version `5` or rebuild the `highlights` table.
- **No new dependencies:** Use existing `sqflite`, `sqflite_common_ffi`, `uuid`, `database_builder` (`bookIdToChapterCountMap`), and `dart:io` (`ZLibDecoder`).

---

## 3. Architectural Invariants

1. **Backward compatibility with v1–v3 backups and v1–v5 SQLite databases:**
   - Valid v1 backups (only `highlights` and `notes`), v2 backups (adding `playlists`), and v3 backups (adding `reading_plans`) MUST continue to deserialize cleanly.
   - `AnnotationDatabaseHelper._databaseVersion` remains `5`. Existing `user_annotations.db` schemas v1–v5 migrate cleanly via `_onUpgrade`.
2. **Playlist decode vs. import separation:**
   - `PlaylistShareHandler.decodePlaylistFromUrl(...)` MUST remain a pure, deterministic decoder that preserves the decoded `Playlist.id` and `PlaylistItem.id`s (required by existing `test/playlist_sharing_test.dart`).
   - Fresh UUID regeneration (`playlist.copyWithFreshIds()`) happens at **import persistence time** (`PlaylistShareHandler.saveImportedPlaylist` / `_showImportConfirmationDialog`) and **duplication time** (`PlaylistService.duplicatePlaylist`).
3. **All-or-nothing backup restore:**
   - `AnnotationDatabaseHelper.restoreBackupTransaction` MUST execute all deletes and inserts across all 5 tables (`highlights`, `notes`, `playlists`, `playlist_items`, `reading_plan_progress`) inside a **single** `db.transaction((txn) async { ... })`. Never nest `db.transaction(...)` inside `txn` (always pass `txn` directly or inline statements on `txn`).
   - Post-commit invariant: `SELECT COUNT(*) FROM reading_plan_progress WHERE is_active = 1` MUST be `<= 1` after every Replace or Merge restore.
   - If the transaction throws, `AnnotationService.restoreBackup` MUST NOT call `ReadingPlanService.init()`, `PlaylistService.notifyChanged()`, `TabManager.reconcilePlaylistTabs(...)`, or `_notifyChange()`, and MUST rethrow so `AnnotationFileHandler` can display an error dialog.
4. **`FormatException` contract for untrusted input:**
   - Every `fromMap` / `fromJson` factory on `AnnotationBackup`, `Highlight`, `Note`, `Playlist`, `PlaylistItem`, and `UserPlanProgress` MUST throw `FormatException` (never `TypeError`, `AssertionError`, or `RangeError`) on malformed types, missing required fields, or out-of-range coordinates.
5. **Bounded memory on untrusted share payloads:**
   - `PlaylistShareHandler.decodePlaylistFromUrl` MUST abort before allocating > `maxCompressedBytes` (256 KB) compressed or > `maxInflatedBytes` (1 MB) decompressed bytes.

---

## 4. Ordered File-by-File Implementation Plan

Implement the files in the exact order below so each layer compiles cleanly against the previous one.

---

### Step 1 — `flutter_app/lib/infrastructure/annotation_models.dart` (`AUD-12`)

Add `import 'package:database_builder/database_builder.dart';` at the top of the file.

Replace `Highlight.fromMap` (lines 110–125), `Note.fromMap` (lines 198–211), and `_parseDateTime` (lines 220–226) with strict type- and range-validating parsers that throw `FormatException` instead of `TypeError` or `AssertionError`:

```dart
int _requireInt(Map<String, dynamic> map, String key, String context) {
  final val = map[key];
  if (val is int) return val;
  if (val is num && val.isFinite && val == val.truncateToDouble()) {
    return val.toInt();
  }
  throw FormatException('$context: "$key" must be an integer');
}

String _requireNonEmptyString(
  Map<String, dynamic> map,
  String key,
  String context,
) {
  final val = map[key];
  if (val is! String || val.trim().isEmpty) {
    throw FormatException('$context: "$key" must be a non-empty string');
  }
  return val;
}

String _requireString(Map<String, dynamic> map, String key, String context) {
  final val = map[key];
  if (val is! String) {
    throw FormatException('$context: "$key" must be a string');
  }
  return val;
}

String? _optionalString(Map<String, dynamic> map, String key, String context) {
  final val = map[key];
  if (val == null) return null;
  if (val is! String) {
    throw FormatException('$context: "$key" must be a string or null');
  }
  return val;
}

void _validateBookChapterAndWordRange({
  required int bookId,
  required int chapter,
  required int startWordId,
  required int endWordId,
  required String context,
}) {
  final maxChapters = bookIdToChapterCountMap[bookId];
  if (maxChapters == null) {
    throw FormatException('$context: invalid book_id $bookId (expected 1..66)');
  }
  if (chapter < 1 || chapter > maxChapters) {
    throw FormatException(
      '$context: invalid chapter $chapter for book $bookId (expected 1..$maxChapters)',
    );
  }
  if (startWordId < 0 || endWordId < 0) {
    throw FormatException(
      '$context: word IDs must be non-negative ($startWordId..$endWordId)',
    );
  }
  if (startWordId > endWordId) {
    throw FormatException(
      '$context: start_word_id ($startWordId) must be <= end_word_id ($endWordId)',
    );
  }
}

DateTime _parseDateTime(dynamic val, String key, String context) {
  if (val == null) return DateTime.now();
  if (val is int) return DateTime.fromMillisecondsSinceEpoch(val);
  if (val is String) {
    final parsed = DateTime.tryParse(val);
    if (parsed != null) return parsed;
    throw FormatException('$context: invalid ISO-8601 date for "$key": $val');
  }
  throw FormatException(
    '$context: "$key" must be epoch milliseconds (int) or ISO-8601 string',
  );
}
```

Update `Highlight.fromMap`:
```dart
  factory Highlight.fromMap(Map<String, dynamic> map) {
    const ctx = 'Highlight';
    final id = _requireNonEmptyString(map, 'id', ctx);
    final bookId = _requireInt(map, 'book_id', ctx);
    final chapter = _requireInt(map, 'chapter', ctx);
    final startWordId = _requireInt(map, 'start_word_id', ctx);
    final endWordId = _requireInt(map, 'end_word_id', ctx);
    _validateBookChapterAndWordRange(
      bookId: bookId,
      chapter: chapter,
      startWordId: startWordId,
      endWordId: endWordId,
      context: ctx,
    );

    final rawColor = map['color'];
    if (rawColor != null && rawColor is! String) {
      throw const FormatException('Highlight: "color" must be a string');
    }
    final color = HighlightColor.fromString(rawColor as String?);
    final text = _optionalString(map, 'text', ctx);

    return Highlight(
      id: id,
      bookId: bookId,
      chapter: chapter,
      startWordId: startWordId,
      endWordId: endWordId,
      color: color,
      text: text,
      createdAt: _parseDateTime(map['created_at'], 'created_at', ctx),
      updatedAt: _parseDateTime(map['updated_at'], 'updated_at', ctx),
    );
  }
```

Update `Note.fromMap`:
```dart
  factory Note.fromMap(Map<String, dynamic> map) {
    const ctx = 'Note';
    final id = _requireNonEmptyString(map, 'id', ctx);
    final bookId = _requireInt(map, 'book_id', ctx);
    final chapter = _requireInt(map, 'chapter', ctx);
    final startWordId = _requireInt(map, 'start_word_id', ctx);
    final endWordId = _requireInt(map, 'end_word_id', ctx);
    _validateBookChapterAndWordRange(
      bookId: bookId,
      chapter: chapter,
      startWordId: startWordId,
      endWordId: endWordId,
      context: ctx,
    );

    final content = _requireString(map, 'content', ctx);
    final passageText = _optionalString(map, 'passage_text', ctx);

    return Note(
      id: id,
      bookId: bookId,
      chapter: chapter,
      startWordId: startWordId,
      endWordId: endWordId,
      content: content,
      passageText: passageText,
      createdAt: _parseDateTime(map['created_at'], 'created_at', ctx),
      updatedAt: _parseDateTime(map['updated_at'], 'updated_at', ctx),
    );
  }
```

**Edge cases verified:**
- `Highlight.fromMap` continues to map unknown future color strings (e.g. `'orange'`) to `HighlightColor.yellow` via `HighlightColor.fromString` while rejecting non-string values (`123`, `[]`, `{}`).
- Both epoch-ms `int` and ISO-8601 `String` dates remain supported (verified against `test/annotation_backup_test.dart:146-190`).
- `start_word_id == end_word_id` (single-word highlight/note) and small test IDs like `10..20` (`startWordId >= 0 && startWordId <= endWordId`) remain valid (verified against `test/annotation_service_test.dart:288-505`).

---

### Step 2 — `flutter_app/lib/infrastructure/playlist_models.dart` (`AUD-01`, `AUD-09`, `AUD-12`)

Add `import 'package:database_builder/database_builder.dart';` at the top of the file.

1. **Tighten `PlaylistItem.fromMap` (lines 131–162):**
   - Validate `type`: require `map['type']` is a `String` matching `'reference'` or `'note'` (case-insensitive). Unknown type strings or non-strings throw `FormatException`.
   - Validate `id`: if present and non-null, must be a non-empty `String`; if null/omitted, generate `const Uuid().v4()`.
   - Validate `order_index`: if present and non-null, must be an `int` (integer `num`), defaulting to `0` if omitted/null.
   - Validate `start_word_id` / `end_word_id`: if non-null, must be `int >= 0`; if both non-null, require `startWordId <= endWordId`.
   - When `type == PlaylistItemType.reference`:
     - Require `book_id` is `int` with `bookIdToChapterCountMap.containsKey(bookId)` (`1..66`).
     - Require `chapter` is `int` with `1 <= chapter <= maxChapters`.
     - Validate optional `verse` (`int >= 0`), `end_chapter` (`int` in `chapter..maxChapters`), and `end_verse` (`int >= 0`, requires `verse != null`, and if `endChapter == null || endChapter == chapter` then `verse <= endVerse`).
     - This enforces every `Reference` constructor invariant and eliminates the `item.reference!` null-deref crash at `playlist_presentation_page.dart:382`.
   - When `type == PlaylistItemType.note`:
     - Require `note_text` is a non-null `String`.
     - Validate optional `note_title` is `String?`.

   Exact implementation for `PlaylistItem.fromMap`:
   ```dart
   static int? _parseOptionalInt(
     Map<String, dynamic> map,
     String key,
     String context,
   ) {
     final val = map[key];
     if (val == null) return null;
     if (val is int) return val;
     if (val is num && val.isFinite && val == val.truncateToDouble()) {
       return val.toInt();
     }
     throw FormatException('$context: "$key" must be an integer');
   }

   factory PlaylistItem.fromMap(Map<String, dynamic> map) {
     const ctx = 'PlaylistItem';
     final rawType = map['type'];
     if (rawType is! String) {
       throw const FormatException('PlaylistItem: "type" must be a string');
     }
     final normalizedType = rawType.toLowerCase();
     final PlaylistItemType type;
     if (normalizedType == PlaylistItemType.reference.name) {
       type = PlaylistItemType.reference;
     } else if (normalizedType == PlaylistItemType.note.name) {
       type = PlaylistItemType.note;
     } else {
       throw FormatException('PlaylistItem: unknown type "$rawType"');
     }

     final rawId = map['id'];
     if (rawId != null && (rawId is! String || rawId.trim().isEmpty)) {
       throw const FormatException(
         'PlaylistItem: "id" must be a non-empty string',
       );
     }

     final orderIndex = _parseOptionalInt(map, 'order_index', ctx) ?? 0;
     final startWordId = _parseOptionalInt(map, 'start_word_id', ctx);
     final endWordId = _parseOptionalInt(map, 'end_word_id', ctx);
     if ((startWordId != null && startWordId < 0) ||
         (endWordId != null && endWordId < 0)) {
       throw const FormatException(
         'PlaylistItem: trim word IDs must be non-negative',
       );
     }
     if (startWordId != null && endWordId != null && startWordId > endWordId) {
       throw FormatException(
         'PlaylistItem: start_word_id ($startWordId) must be <= end_word_id ($endWordId)',
       );
     }

     Reference? reference;
     String? noteTitle;
     String? noteText;

     if (type == PlaylistItemType.reference) {
       final bookId = _parseOptionalInt(map, 'book_id', ctx);
       final chapter = _parseOptionalInt(map, 'chapter', ctx);
       if (bookId == null || chapter == null) {
         throw const FormatException(
           'PlaylistItem: reference item requires "book_id" and "chapter"',
         );
       }
       final maxChapters = bookIdToChapterCountMap[bookId];
       if (maxChapters == null) {
         throw FormatException(
           'PlaylistItem: invalid book_id $bookId (expected 1..66)',
         );
       }
       if (chapter < 1 || chapter > maxChapters) {
         throw FormatException(
           'PlaylistItem: invalid chapter $chapter for book $bookId (expected 1..$maxChapters)',
         );
       }
       final verse = _parseOptionalInt(map, 'verse', ctx);
       final endChapter = _parseOptionalInt(map, 'end_chapter', ctx);
       final endVerse = _parseOptionalInt(map, 'end_verse', ctx);

       if (verse != null && verse < 0) {
         throw FormatException('PlaylistItem: invalid verse $verse');
       }
       if (endChapter != null &&
           (endChapter < chapter || endChapter > maxChapters)) {
         throw FormatException(
           'PlaylistItem: invalid end_chapter $endChapter (expected $chapter..$maxChapters)',
         );
       }
       if (endVerse != null) {
         if (verse == null || endVerse < 0) {
           throw FormatException('PlaylistItem: invalid end_verse $endVerse');
         }
         if ((endChapter == null || endChapter == chapter) &&
             endVerse < verse) {
           throw FormatException(
             'PlaylistItem: end_verse ($endVerse) must be >= verse ($verse)',
           );
         }
       }

       reference = Reference(
         bookId: bookId,
         chapter: chapter,
         verse: verse,
         endChapter: endChapter,
         endVerse: endVerse,
       );
     } else {
       final rawNoteText = map['note_text'];
       if (rawNoteText is! String) {
         throw const FormatException(
           'PlaylistItem: note item requires string "note_text"',
         );
       }
       final rawNoteTitle = map['note_title'];
       if (rawNoteTitle != null && rawNoteTitle is! String) {
         throw const FormatException(
           'PlaylistItem: "note_title" must be a string or null',
         );
       }
       noteTitle = rawNoteTitle as String?;
       noteText = rawNoteText;
     }

     return PlaylistItem(
       id: (rawId as String?) ?? const Uuid().v4(),
       type: type,
       reference: reference,
       startWordId: startWordId,
       endWordId: endWordId,
       noteTitle: noteTitle,
       noteText: noteText,
       orderIndex: orderIndex,
     );
   }
   ```

2. **Add `Playlist.copyWithFreshIds` (used by both `AUD-01` and `AUD-09`):**
   ```dart
   /// Returns a deep copy of this playlist with brand-new UUID v4 identifiers
   /// for the playlist and every [PlaylistItem], preventing SQLite PK
   /// collisions when duplicating or importing shared playlists.
   Playlist copyWithFreshIds({
     String? title,
     DateTime? createdAt,
     DateTime? updatedAt,
   }) {
     const uuid = Uuid();
     final now = DateTime.now();
     return Playlist(
       id: uuid.v4(),
       title: title ?? this.title,
       createdAt: createdAt ?? now,
       updatedAt: updatedAt ?? now,
       items: items.map((i) => i.copyWith(id: uuid.v4())).toList(),
     );
   }
   ```

3. **Tighten `Playlist.fromMap` (lines 252–287) to reject `{}` and wrong field types:**
   ```dart
   factory Playlist.fromMap(
     Map<String, dynamic> map, [
     List<PlaylistItem>? externalItems,
   ]) {
     if (externalItems == null &&
         !map.containsKey('title') &&
         !map.containsKey('items')) {
       throw const FormatException(
         'Invalid playlist: must contain at least "title" or "items"',
       );
     }

     final rawId = map['id'];
     if (rawId != null && (rawId is! String || rawId.trim().isEmpty)) {
       throw const FormatException('Playlist: "id" must be a non-empty string');
     }

     final rawTitle = map['title'];
     if (rawTitle != null && rawTitle is! String) {
       throw const FormatException('Playlist: "title" must be a string');
     }

     DateTime parseDate(dynamic val, String key) {
       if (val == null) return DateTime.now();
       if (val is int) {
         return DateTime.fromMillisecondsSinceEpoch(val);
       }
       if (val is String) {
         final parsed = DateTime.tryParse(val);
         if (parsed != null) return parsed;
         throw FormatException('Playlist: invalid date for "$key": $val');
       }
       throw FormatException(
         'Playlist: "$key" must be epoch milliseconds or ISO-8601 string',
       );
     }

     final List<PlaylistItem> resolvedItems;
     if (externalItems != null) {
       resolvedItems = externalItems;
     } else if (map.containsKey('items') && map['items'] != null) {
       final rawItems = map['items'];
       if (rawItems is! List<dynamic>) {
         throw const FormatException('Playlist: "items" must be a list');
       }
       resolvedItems = <PlaylistItem>[];
       for (final entry in rawItems) {
         if (entry is! Map<String, dynamic>) {
           throw const FormatException(
             'Playlist: each entry in "items" must be a JSON object',
           );
         }
         resolvedItems.add(PlaylistItem.fromMap(entry));
       }
     } else {
       resolvedItems = const [];
     }

     return Playlist(
       id: (rawId as String?) ?? const Uuid().v4(),
       title: (rawTitle as String?) ?? 'Untitled Playlist',
       createdAt: parseDate(map['created_at'], 'created_at'),
       updatedAt: parseDate(map['updated_at'], 'updated_at'),
       items: resolvedItems,
     );
   }
   ```

---

### Step 3 — `flutter_app/lib/infrastructure/reading_plan_models.dart` (`AUD-12`)

Replace `UserPlanProgress.fromMap` (lines 254–286) with strict type/JSON validation throwing `FormatException`:

```dart
  static int _parseRequiredInt(
    Map<String, dynamic> map,
    String key,
    String context,
  ) {
    final val = map[key];
    if (val is int) return val;
    if (val is num && val.isFinite && val == val.truncateToDouble()) {
      return val.toInt();
    }
    throw FormatException('$context: "$key" must be an integer');
  }

  static DateTime _parseRequiredDateTime(
    Map<String, dynamic> map,
    String key,
    String context,
  ) {
    final val = map[key];
    if (val is int) return DateTime.fromMillisecondsSinceEpoch(val);
    if (val is num && val.isFinite && val == val.truncateToDouble()) {
      return DateTime.fromMillisecondsSinceEpoch(val.toInt());
    }
    if (val is String) {
      final parsed = DateTime.tryParse(val);
      if (parsed != null) return parsed;
    }
    throw FormatException(
      '$context: "$key" must be epoch milliseconds or an ISO-8601 string',
    );
  }

  static Set<int> _parseCompletedDays(dynamic raw) {
    if (raw == null) return <int>{};
    final dynamic decoded;
    if (raw is String) {
      try {
        decoded = jsonDecode(raw);
      } catch (e) {
        throw FormatException(
          'UserPlanProgress: malformed JSON in "completed_days": $e',
        );
      }
    } else if (raw is List<dynamic>) {
      decoded = raw;
    } else {
      throw const FormatException(
        'UserPlanProgress: "completed_days" must be a JSON string or list',
      );
    }

    if (decoded is! List<dynamic>) {
      throw const FormatException(
        'UserPlanProgress: "completed_days" must decode to a list',
      );
    }
    final result = <int>{};
    for (final entry in decoded) {
      if (entry is int) {
        if (entry < 1) {
          throw FormatException(
            'UserPlanProgress: completed day must be >= 1 (got $entry)',
          );
        }
        result.add(entry);
      } else if (entry is num &&
          entry.isFinite &&
          entry == entry.truncateToDouble() &&
          entry.toInt() >= 1) {
        result.add(entry.toInt());
      } else {
        throw FormatException(
          'UserPlanProgress: invalid entry in "completed_days": $entry',
        );
      }
    }
    return result;
  }

  static Set<String> _parseCompletedReadings(dynamic raw) {
    if (raw == null) return <String>{};
    final dynamic decoded;
    if (raw is String) {
      try {
        decoded = jsonDecode(raw);
      } catch (e) {
        throw FormatException(
          'UserPlanProgress: malformed JSON in "completed_readings": $e',
        );
      }
    } else if (raw is List<dynamic>) {
      decoded = raw;
    } else {
      throw const FormatException(
        'UserPlanProgress: "completed_readings" must be a JSON string or list',
      );
    }

    if (decoded is! List<dynamic>) {
      throw const FormatException(
        'UserPlanProgress: "completed_readings" must decode to a list',
      );
    }
    final result = <String>{};
    for (final entry in decoded) {
      if (entry is! String) {
        throw FormatException(
          'UserPlanProgress: invalid entry in "completed_readings": $entry',
        );
      }
      result.add(entry);
    }
    return result;
  }

  factory UserPlanProgress.fromMap(Map<String, dynamic> map) {
    const ctx = 'UserPlanProgress';
    final rawPlanId = map['plan_id'];
    if (rawPlanId is! String || rawPlanId.trim().isEmpty) {
      throw const FormatException(
        'UserPlanProgress: "plan_id" must be a non-empty string',
      );
    }

    final rawTrackId = map['track_id'];
    if (rawTrackId != null && rawTrackId is! String) {
      throw const FormatException('UserPlanProgress: "track_id" must be a string');
    }

    final rawPaceId = map['pace_id'];
    if (rawPaceId != null && rawPaceId is! String) {
      throw const FormatException('UserPlanProgress: "pace_id" must be a string');
    }

    final int totalDays;
    if (map['total_days'] == null) {
      totalDays = 0;
    } else {
      totalDays = _parseRequiredInt(map, 'total_days', ctx);
      if (totalDays < 0) {
        throw FormatException(
          'UserPlanProgress: "total_days" must be >= 0 (got $totalDays)',
        );
      }
    }

    final startedAt = _parseRequiredDateTime(map, 'started_at', ctx);
    final DateTime? lastReadAt = map['last_read_at'] == null
        ? null
        : _parseRequiredDateTime(map, 'last_read_at', ctx);

    final rawIsActive = map['is_active'];
    final bool isActive;
    if (rawIsActive == null) {
      isActive = false;
    } else if (rawIsActive is bool) {
      isActive = rawIsActive;
    } else if (rawIsActive is int) {
      isActive = rawIsActive == 1;
    } else if (rawIsActive is num &&
        rawIsActive.isFinite &&
        rawIsActive == rawIsActive.truncateToDouble()) {
      isActive = rawIsActive.toInt() == 1;
    } else {
      throw const FormatException(
        'UserPlanProgress: "is_active" must be 0, 1, or bool',
      );
    }

    return UserPlanProgress(
      planId: rawPlanId,
      trackId: (rawTrackId as String?) ?? '',
      paceId: (rawPaceId as String?) ?? '',
      totalDays: totalDays,
      startedAt: startedAt,
      lastReadAt: lastReadAt,
      completedDays: _parseCompletedDays(map['completed_days']),
      completedReadingIds: _parseCompletedReadings(map['completed_readings']),
      isActive: isActive,
    );
  }
```

---

### Step 4 — `flutter_app/lib/infrastructure/annotation_backup.dart` (`AUD-12`)

Replace `AnnotationBackup.fromMap` (lines 58–107) and `AnnotationBackup.fromJson` (lines 117–125) with strict structural and version validation:

```dart
  static const Set<String> _recognizedDataKeys = {
    'highlights',
    'notes',
    'playlists',
    'reading_plans',
  };

  static List<T> _parseCollection<T>(
    Map<String, dynamic> map,
    String key,
    T Function(Map<String, dynamic>) parser,
  ) {
    if (!map.containsKey(key) || map[key] == null) return const [];
    final raw = map[key];
    if (raw is! List<dynamic>) {
      throw FormatException('Invalid backup: "$key" must be a JSON array');
    }
    final result = <T>[];
    for (int i = 0; i < raw.length; i++) {
      final entry = raw[i];
      if (entry is! Map<String, dynamic>) {
        throw FormatException(
          'Invalid backup: "$key[$i]" must be a JSON object',
        );
      }
      result.add(parser(entry));
    }
    return result;
  }

  factory AnnotationBackup.fromMap(Map<String, dynamic> map) {
    // Require at least one recognized BSB backup data key (rejects `{}` and unrelated JSON)
    final hasRecognizedDataKey = _recognizedDataKeys.any(map.containsKey);
    if (!hasRecognizedDataKey) {
      throw const FormatException(
        'Invalid backup format: missing BSB backup data sections',
      );
    }

    // Validate `app` when present
    final rawApp = map['app'];
    if (rawApp != null) {
      if (rawApp is! String || rawApp != 'bsb') {
        throw FormatException(
          'Invalid backup format: unrecognized app "$rawApp" (expected "bsb")',
        );
      }
    }
    final app = (rawApp as String?) ?? 'bsb';

    // Validate `version` (1..currentVersion)
    final rawVersion = map['version'];
    final int version;
    if (rawVersion == null) {
      version = 1;
    } else if (rawVersion is int) {
      version = rawVersion;
    } else if (rawVersion is num &&
        rawVersion.isFinite &&
        rawVersion == rawVersion.truncateToDouble()) {
      version = rawVersion.toInt();
    } else {
      throw FormatException('Invalid backup version: $rawVersion');
    }
    if (version < 1) {
      throw FormatException('Invalid backup version: $version (must be >= 1)');
    }
    if (version > currentVersion) {
      throw FormatException(
        'Unsupported backup version $version (maximum supported is $currentVersion). Please update the app.',
      );
    }

    // Validate `exported_at` when present
    DateTime exportedAt = DateTime.now();
    final rawExportedAt = map['exported_at'];
    if (rawExportedAt != null) {
      if (rawExportedAt is String) {
        final parsed = DateTime.tryParse(rawExportedAt);
        if (parsed == null) {
          throw FormatException(
            'Invalid backup "exported_at" date: $rawExportedAt',
          );
        }
        exportedAt = parsed;
      } else if (rawExportedAt is int) {
        exportedAt = DateTime.fromMillisecondsSinceEpoch(rawExportedAt);
      } else {
        throw const FormatException(
          'Invalid backup "exported_at": must be ISO-8601 string or epoch ms',
        );
      }
    }

    final highlights = _parseCollection(map, 'highlights', Highlight.fromMap);
    final notes = _parseCollection(map, 'notes', Note.fromMap);
    final playlists = _parseCollection(map, 'playlists', Playlist.fromMap);
    final readingPlans = _parseCollection(
      map,
      'reading_plans',
      UserPlanProgress.fromMap,
    );

    return AnnotationBackup(
      version: version,
      app: app,
      exportedAt: exportedAt,
      highlights: highlights,
      notes: notes,
      playlists: playlists,
      readingPlans: readingPlans,
    );
  }
```

`AnnotationBackup.fromJson` remains:
```dart
  factory AnnotationBackup.fromJson(String jsonString) {
    final dynamic decoded = json.decode(jsonString);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException(
        'Invalid backup format: root must be a JSON object',
      );
    }
    return AnnotationBackup.fromMap(decoded);
  }
```
(`json.decode` already throws `FormatException` on invalid JSON syntax.)

---

### Step 5 — `flutter_app/lib/infrastructure/annotation_database.dart` (`AUD-11`, `AUD-55`)

1. Add `import 'annotation_backup.dart';` (verified zero circular imports: `annotation_backup.dart` does not import `annotation_database.dart`).
2. Add optional testability constructor parameters so real-SQLite FFI tests (`AUD-55`) can open isolated temp databases through the real `_initDatabase` / `_onCreate` / `_onUpgrade` path without touching production `getDatabasesPath()`:
   ```dart
   class AnnotationDatabaseHelper {
     static const _databaseName = "user_annotations.db";
     static const _databaseVersion = 5;

     final String? _databasePathOverride;
     final DatabaseFactory? _databaseFactoryOverride;

     AnnotationDatabaseHelper({
       String? databasePath,
       DatabaseFactory? databaseFactory,
     }) : _databasePathOverride = databasePath,
          _databaseFactoryOverride = databaseFactory;

     Database? _db;

     Future<Database> get database async {
       if (_db != null) return _db!;
       _db = await _initDatabase();
       return _db!;
     }

     Future<Database> _initDatabase() async {
       final String path;
       if (_databasePathOverride != null) {
         path = _databasePathOverride;
       } else {
         final dbPath = await getDatabasesPath();
         path = join(dbPath, _databaseName);
       }

       if (_databaseFactoryOverride != null) {
         return await _databaseFactoryOverride.openDatabase(
           path,
           options: OpenDatabaseOptions(
             version: _databaseVersion,
             onCreate: _onCreate,
             onUpgrade: _onUpgrade,
           ),
         );
       }

       return await openDatabase(
         path,
         version: _databaseVersion,
         onCreate: _onCreate,
         onUpgrade: _onUpgrade,
       );
     }
   ```
3. Add a deterministic helper `_enforceSingleActivePlan` and the atomic transactional `restoreBackupTransaction(...)` method on `AnnotationDatabaseHelper`:

   ```dart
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

         // Deduplicate backup reading plans by planId (last wins) and enforce
         // single-active-plan invariant before writing.
         final dedupedPlans = <String, UserPlanProgress>{
           for (final rp in backup.readingPlans) rp.planId: rp,
         };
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

       // 4. Reading Plans + single-active-plan invariant
       final existingPlanMaps = await txn.query('reading_plan_progress');
       final mergedPlans = <String, UserPlanProgress>{};
       String? existingActivePlanId;
       for (final m in existingPlanMaps) {
         final plan = UserPlanProgress.fromMap(m);
         mergedPlans[plan.planId] = plan;
         if (plan.isActive && existingActivePlanId == null) {
           existingActivePlanId = plan.planId;
         }
       }

       final touchedPlanIds = <String>{};
       int readingPlansCount = 0;
       for (final rp in backup.readingPlans) {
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
           mergedPlans[rp.planId] = existing.copyWith(
             completedDays: mergedDays,
             completedReadingIds: mergedReadings,
             lastReadAt: latestReadAt,
             isActive: existing.isActive || rp.isActive,
           );
           touchedPlanIds.add(rp.planId);
           readingPlansCount++;
         }
       }

       // Enforce at most one `is_active = 1` across ALL rows (existing + merged)
       final normalizedPlans = normalizeActivePlans(
         mergedPlans.values,
         preferredActivePlanId: existingActivePlanId,
       );
       final planBatch = txn.batch();
       bool hasPlanWrites = false;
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
   ```

Also refactor `savePlaylist(Playlist playlist)` (lines 368–399) to call `_savePlaylistInTxn(txn, playlist)` inside `db.transaction((txn) async { ... })` to avoid duplicating the SQL.

---

### Step 6 — `flutter_app/lib/infrastructure/playlist_service.dart` (`AUD-01`, `AUD-14`)

1. **Fix `duplicatePlaylist` (lines 36–43):**
   Replace `items: playlist.items.map((i) => i.copyWith(id: null)).toList()` with `playlist.copyWithFreshIds(title: '${playlist.title} (Copy)')`:
   ```dart
   Future<Playlist> duplicatePlaylist(Playlist playlist) async {
     final newPlaylist = playlist.copyWithFreshIds(
       title: '${playlist.title} (Copy)',
     );
     await savePlaylist(newPlaylist);
     return newPlaylist;
   }
   ```
   (Because `copyWithFreshIds` assigns a fresh `Uuid().v4()` to both the `Playlist` and every `PlaylistItem`, `savePlaylist` inserts brand-new primary keys into `playlist_items` without touching any row belonging to `playlist.id`.)

2. **Add `notifyChanged()` (`AUD-14`):**
   ```dart
   /// Notifies listeners (`PlaylistsPage`, `PlaylistPresentationPage`) that
   /// playlists changed outside `PlaylistService` (e.g., backup restore).
   void notifyChanged() {
     changeNotifier.value++;
   }
   ```

---

### Step 7 — `flutter_app/lib/ui/tabs/tab_manager.dart` (`AUD-14`)

Add `reconcilePlaylistTabs` right below `closePlaylistTab` (after line 277):

```dart
  /// Reconciles open playlist tabs against the currently persisted playlists
  /// (keyed as `playlistId -> title`).
  ///
  /// - Closes any playlist tab whose `playlistId` is absent from
  ///   [playlistTitlesById] and updates `_activeTabId` via LRU history fallback.
  /// - Updates `playlistTitle` on remaining playlist tabs whose title changed.
  /// - Persists and notifies listeners once if any tab was removed or updated.
  void reconcilePlaylistTabs(Map<String, String> playlistTitlesById) {
    bool changed = false;
    final removedTabIds = <String>{};

    for (final tab in List<BibleTab>.from(_tabs)) {
      if (!tab.isPlaylist) continue;
      final pid = tab.playlistId;
      if (pid == null || !playlistTitlesById.containsKey(pid)) {
        _tabs.remove(tab);
        _history.removeWhere((id) => id == tab.id);
        removedTabIds.add(tab.id);
        changed = true;
      } else {
        final newTitle = playlistTitlesById[pid]!;
        if (tab.playlistTitle != newTitle) {
          tab.playlistTitle = newTitle;
          changed = true;
        }
      }
    }

    if (removedTabIds.isNotEmpty &&
        _activeTabId != null &&
        removedTabIds.contains(_activeTabId)) {
      String? nextActiveId;
      for (int i = _history.length - 1; i >= 0; i--) {
        final id = _history[i];
        if (_tabs.any((t) => t.id == id)) {
          nextActiveId = id;
          break;
        }
      }
      _activeTabId = nextActiveId ?? (_tabs.isNotEmpty ? _tabs.last.id : null);
      if (_tabs.isEmpty) {
        _isAddingTab = false;
      }
    }

    if (changed) {
      _saveToPrefs();
      notifyListeners();
    }
  }
```

**Note on W1 merge compatibility:** W1 touches `TabManager.init()`, `openTabOrReuse()`, and `_saveToPrefs()`. `reconcilePlaylistTabs` is a self-contained new method added after `closePlaylistTab` and calls the existing `_saveToPrefs()` and `notifyListeners()`, so it composes cleanly with W1.

---

### Step 8 — `flutter_app/lib/infrastructure/annotation_service.dart` (`AUD-11`, `AUD-14`)

Add imports:
```dart
import 'package:bsb/infrastructure/playlist_service.dart';
import 'package:bsb/ui/tabs/tab_manager.dart';
```

Replace `restoreBackup` (lines 294–407) with:
```dart
  Future<AnnotationImportResult> restoreBackup(
    AnnotationBackup backup, {
    AnnotationImportMode mode = AnnotationImportMode.merge,
  }) async {
    final result = await _dbHelper.restoreBackupTransaction(
      backup,
      mode: mode,
    );

    if (getIt.isRegistered<ReadingPlanService>()) {
      await getIt<ReadingPlanService>().init();
    }
    if (getIt.isRegistered<PlaylistService>()) {
      getIt<PlaylistService>().notifyChanged();
    }
    if (getIt.isRegistered<TabManager>()) {
      final currentPlaylists = await _dbHelper.getAllPlaylists();
      final titlesById = <String, String>{
        for (final p in currentPlaylists) p.id: p.title,
      };
      getIt<TabManager>().reconcilePlaylistTabs(titlesById);
    }

    _notifyChange();
    return result;
  }
```

**Verify:** If `_dbHelper.restoreBackupTransaction` throws, none of the post-commit notifications or `TabManager` reconciliations execute, and the exception propagates to `AnnotationFileHandler.importJson`.

---

### Step 9 — `flutter_app/lib/ui/playlists/playlist_share_handler.dart` (`AUD-09`, `AUD-12`)

1. Add `import 'dart:typed_data';` (if not already provided via `flutter/services.dart` — import `dart:typed_data` explicitly for `BytesBuilder` / `Uint8List`).
2. Add explicit size-limit constants and a bounded streaming zlib inflater:
   ```dart
   static const int maxCompressedBytes = 256 * 1024; // 256 KB
   static const int maxInflatedBytes = 1024 * 1024; // 1 MB
   static const int _inflateChunkSize = 4096;

   /// Decompresses a zlib stream while aborting as soon as output exceeds
   /// [maxBytes], preventing OOM zlib-bomb attacks.
   @visibleForTesting
   static Uint8List inflateWithLimit(
     List<int> compressed, {
     int maxBytes = maxInflatedBytes,
   }) {
     if (compressed.length > maxCompressedBytes) {
       throw FormatException(
         'Compressed payload (${compressed.length} bytes) exceeds $maxCompressedBytes byte limit',
       );
     }
     final outSink = _BoundedByteSink(maxBytes);
     final inSink = ZLibDecoder().startChunkedConversion(outSink);
     for (var offset = 0; offset < compressed.length; offset += _inflateChunkSize) {
       final end = (offset + _inflateChunkSize < compressed.length)
           ? offset + _inflateChunkSize
           : compressed.length;
       inSink.addSlice(compressed, offset, end, false);
     }
     inSink.close();
     return outSink.takeBytes();
   }
   ```
   With private sink class in the same file:
   ```dart
   class _BoundedByteSink implements Sink<List<int>> {
     _BoundedByteSink(this.maxBytes);

     final int maxBytes;
     final BytesBuilder _builder = BytesBuilder(copy: false);
     int _totalBytes = 0;

     @override
     void add(List<int> chunk) {
       _totalBytes += chunk.length;
       if (_totalBytes > maxBytes) {
         throw FormatException(
           'Inflated playlist payload exceeds $maxBytes byte limit',
         );
       }
       _builder.add(chunk);
     }

     @override
     void close() {}

     Uint8List takeBytes() => _builder.takeBytes();
   }
   ```
3. Update `decodePlaylistFromUrl(String urlOrData)` (lines 49–88):
   - Pre-check base64 string length BEFORE calling `base64.decode`:
     `final maxBase64Chars = ((maxCompressedBytes + 2) ~/ 3) * 4;`
     If `normalized.length > maxBase64Chars`, do NOT decode base64 (return `null`).
   - Decode `final compressed = base64.decode(normalized);`
   - Call `final decompressed = inflateWithLimit(compressed);`
   - Decode UTF-8 and call `Playlist.fromJson(jsonStr)`.
   - In the direct-JSON fallback: ONLY attempt fallback if `trimmed.startsWith('{')` AND `utf8.encode(trimmed).length <= maxInflatedBytes`! (Because `Playlist.fromMap` now requires `'title'` or `'items'`, `{}` throws `FormatException` and returns `null`!)
4. Update `importPlaylistFromFile` (lines 158–190) and `handleFileUri` (lines 261–273):
   - Reject files exceeding `maxInflatedBytes` (1 MB) with `_showErrorDialog(context, 'The selected playlist file is too large.')`.
5. **Fix `AUD-09` (UUID isolation on import):**
   Add a `@visibleForTesting` helper method on `PlaylistShareHandler`:
   ```dart
   /// Persists an imported [playlist] under brand-new playlist and item UUIDs
   /// so imports never overwrite existing local playlists or steal items.
   @visibleForTesting
   Future<Playlist> saveImportedPlaylist(Playlist playlist) async {
     final service = _playlistService;
     if (service == null) {
       throw StateError('PlaylistService is not available');
     }
     final isolated = playlist.copyWithFreshIds();
     await service.savePlaylist(isolated);
     return isolated;
   }
   ```
   Update `_showImportConfirmationDialog` (lines 319–326):
   ```dart
   if (confirmed == true && _playlistService != null) {
     try {
       final imported = await saveImportedPlaylist(playlist);
       if (context.mounted) {
         ScaffoldMessenger.of(context).showSnackBar(
           SnackBar(
             content: Text('Imported "${imported.title}" successfully!'),
           ),
         );
       }
     } catch (e) {
       if (context.mounted) {
         _showErrorDialog(context, 'Unable to save imported playlist: $e');
       }
     }
   }
   ```

---

### Step 10 — `flutter_app/lib/ui/annotations/annotation_file_handler.dart` (`AUD-34`)

Update `AnnotationFileHandler` with all 4 data types (`highlights`, `notes`, `playlists`, `readingPlans`) and full error handling:

1. Add a static count formatter:
   ```dart
   @visibleForTesting
   static String formatBackupCounts({
     required int highlights,
     required int notes,
     required int playlists,
     required int readingPlans,
   }) {
     String plural(int count, String singular) =>
         '$count $singular${count == 1 ? '' : 's'}';
     return '${plural(highlights, 'highlight')}, '
         '${plural(notes, 'note')}, '
         '${plural(playlists, 'playlist')}, '
         'and ${plural(readingPlans, 'reading plan')}';
   }

   static bool _isBackupEmpty(AnnotationBackup backup) =>
       backup.highlights.isEmpty &&
       backup.notes.isEmpty &&
       backup.playlists.isEmpty &&
       backup.readingPlans.isEmpty;
   ```
2. Update `exportJson(BuildContext context)` (lines 35–75):
   - Wrap `await _annotationService.createBackup()` in `try/catch`; on failure call `_showErrorDialog(context, 'Unable to prepare backup: $e', title: 'Export Failed')` and return.
   - Replace empty check with `if (_isBackupEmpty(backup))` and update dialog text to:
     `'You currently have no highlights, notes, playlists, or reading plans saved. Do you still want to export an empty backup?'`
3. Update `exportMarkdown(BuildContext context)` (lines 77–104):
   - Wrap `await _annotationService.createBackup()` in `try/catch` (showing `'Export Failed'` dialog).
   - Replace empty check with `if (_isBackupEmpty(backup))` and update SnackBar text to:
     `'No highlights, notes, playlists, or reading plans to export as Markdown.'`
4. Wrap `_saveOrShareFile(...)` (lines 106–140) body in `try/catch`:
   ```dart
   try {
     ...
   } catch (e) {
     if (context.mounted) {
       _showErrorDialog(
         context,
         'Unable to save or share file: $e',
         title: 'Export Failed',
       );
     }
   }
   ```
5. Update `importJson(BuildContext context)` (lines 142–213):
   - Wrap `FilePicker.pickFile(...)` in `try/catch` (show `_showErrorDialog` on error).
   - Compute `hasExisting = !_isBackupEmpty(existingBackup)` (wrapped in `try/catch` around `createBackup()`).
   - Pass `readingPlansCount: backup.readingPlans.length` to `showImportConfirmationDialog(...)`.
   - Wrap `await _annotationService.restoreBackup(backup, mode: mode)` in `try/catch`:
     ```dart
     final AnnotationImportResult importResult;
     try {
       importResult = await _annotationService.restoreBackup(
         backup,
         mode: mode,
       );
     } catch (e) {
       if (context.mounted) {
         _showErrorDialog(
           context,
           'Failed to restore backup. Your existing data was not changed.\n\nError: $e',
         );
       }
       return;
     }
     ```
   - Update completion SnackBar text:
     ```dart
     final counts = formatBackupCounts(
       highlights: importResult.highlightsImported,
       notes: importResult.notesImported,
       playlists: importResult.playlistsImported,
       readingPlans: importResult.readingPlansImported,
     );
     ScaffoldMessenger.of(context).showSnackBar(
       SnackBar(
         content: Text(
           'Imported $counts (${mode == AnnotationImportMode.merge ? 'merged' : 'replaced'}).',
         ),
       ),
     );
     ```
6. Update `_showImportConfirmationDialog` (expose as `@visibleForTesting Future<AnnotationImportMode?> showImportConfirmationDialog(...)` and call it from `importJson`):
   - Parameters include `required int readingPlansCount`.
   - Summary text:
     ```dart
     final summary = formatBackupCounts(
       highlights: highlightsCount,
       notes: notesCount,
       playlists: playlistsCount,
       readingPlans: readingPlansCount,
     );
     Text('Found $summary in the backup file.', ...)
     ```
   - **Replace option subtitle (critical `AUD-34` requirement):**
     ```dart
     const RadioListTile<AnnotationImportMode>(
       title: Text('Replace all existing'),
       subtitle: Text(
         'Deletes all current highlights, notes, playlists, and reading plans and restores from backup.',
       ),
       value: AnnotationImportMode.replace,
       contentPadding: EdgeInsets.zero,
     ),
     ```
   - Add a `@visibleForTesting Future<void> restoreFromParsedBackup(BuildContext context, AnnotationBackup backup)` helper (called by `importJson` after parsing the JSON file!) so widget tests can exercise the full `hasExisting` → confirmation dialog → `restoreBackup` `try/catch` → snackbar / error dialog pipeline directly without platform `FilePicker` mocking.
7. Update `_showErrorDialog(BuildContext context, String message, {String title = 'Import Failed'})` to use `title`.

---

### Step 11 — Update Existing In-Memory Fake in `flutter_app/test/annotation_service_test.dart`

Because `FakeAnnotationDbHelper` in `flutter_app/test/annotation_service_test.dart` (lines 8–278, imported by `test/annotation_backup_test.dart`) implements `AnnotationDatabaseHelper`, add `restoreBackupTransaction` to `FakeAnnotationDbHelper` matching the exact Replace/Merge + `AnnotationDatabaseHelper.normalizeActivePlans(...)` semantics so `test/annotation_backup_test.dart` continues to pass without `NoSuchMethodError`.

---

## 5. Automated Test Plan

### 5.1 New File: `flutter_app/test/annotation_database_ffi_test.dart` (`AUD-55`)

Initialize `sqfliteFfiInit();` once in `main()`. For every test, create a unique temporary directory (`Directory.systemTemp.createTempSync('bsb_ann_ffi_')`) and open `AnnotationDatabaseHelper(databasePath: p.join(dir.path, 'user_annotations.db'), databaseFactory: databaseFactoryFfi)` with `addTearDown` closing the DB and deleting the temp directory.

Include all of the following test groups:

1. **Real-SQLite CRUD (`highlights`, `notes`, `playlists`, `reading_plan_progress`):**
   - Insert/query/update/delete highlights, notes, playlists (with references, cross-chapter references, trim bounds `start_word_id`/`end_word_id`, and notes with `note_title`), and reading plans; assert full round-trip fidelity from SQLite rows.
2. **Real-SQLite Schema Migrations (`v1 → v5`, `v2 → v5`, `v3 → v5`, `v4 → v5`):**
   - Manually create a real v1 DB file (`highlights` + `notes` only, `version: 1`) with existing rows, close it, reopen through `AnnotationDatabaseHelper`, verify `PRAGMA user_version == 5`, verify `playlists`, `playlist_items` (with `note_title`, `start_word_id`, `end_word_id`), and `reading_plan_progress` exist, and verify v1 rows are intact and new playlists/plans can be saved.
   - Manually create a real v2 DB file (playlists without `note_title`/`start_word_id`/`end_word_id`), insert a playlist + item, close, reopen at v5, verify item is preserved and `note_title` / trim bounds work.
   - Repeat for v3 → v5 and v4 → v5.
3. **`AUD-01` Real-SQLite Regression — `PlaylistService.duplicatePlaylist`:**
   - Save original playlist `p1` containing 2 scripture passages (one trimmed with `startWordId`/`endWordId`) and 1 note (with `noteTitle`) in real SQLite.
   - Call `final copy = await playlistService.duplicatePlaylist(p1);`.
   - Re-query BOTH `await playlistService.getPlaylist(p1.id)` and `await playlistService.getPlaylist(copy.id)` from SQLite.
   - Assert original playlist STILL has all 3 items with original IDs; copy has all 3 items with brand-new distinct UUIDs (`copyIds.intersection(origIds).isEmpty`); total rows in `playlist_items` == 6; content/order/trim bounds match.
4. **`AUD-09` Real-SQLite Regression — Shared Playlist Import Isolation:**
   - Save local playlist `A` (`id: 'pl-a'`, item `'item-a1'`) and unrelated local playlist `B` (`id: 'pl-b'`, item `'item-b1'`).
   - Craft an incoming shared playlist with `id: 'pl-a'` and items containing `id: 'item-a1'` and `id: 'item-b1'`.
   - Import via `PlaylistShareHandler(playlistService: playlistService).saveImportedPlaylist(incoming)`.
   - Re-query `pl-a`, `pl-b`, and the newly returned imported playlist from SQLite.
   - Assert `pl-a` is completely unchanged, `pl-b` still owns `'item-b1'` (not stolen!), and the imported playlist exists as a 3rd playlist with brand-new playlist & item UUIDs.
5. **`AUD-11` Real-SQLite Atomicity, Rollback & Single-Active-Plan Invariant:**
   - **Replace mode success:** Seed all 5 tables; restore a backup with new highlights, notes, playlists, and 2 reading plans BOTH marked `isActive: true`; verify old rows are gone, new rows exist, and `SELECT COUNT(*) FROM reading_plan_progress WHERE is_active = 1` equals `1` (the more recently read plan wins).
   - **Merge mode success:** Seed local data including active Plan A (`isActive: true`); merge a backup with newer/older highlights/notes/playlists and active Plan B (`isActive: true`); verify `updatedAt` precedence, reading-plan union, and `SELECT COUNT(*) FROM reading_plan_progress WHERE is_active = 1` equals `1` (local Plan A stays active).
   - **Replace mode rollback on mid-transaction failure:** Seed all 5 tables; attach a real SQLite trigger:
     ```sql
     CREATE TRIGGER fail_plan_insert BEFORE INSERT ON reading_plan_progress
     BEGIN SELECT RAISE(ABORT, 'simulated mid-restore failure'); END;
     ```
     Call `annotationService.restoreBackup(backup, mode: AnnotationImportMode.replace)` and assert `throwsA(isA<DatabaseException>())`. Drop the trigger, re-query all 5 tables, and assert EVERY original highlight, note, playlist, playlist item, and reading plan is 100% intact (zero data loss!).
   - **Merge mode rollback on mid-transaction failure:** Attach a `BEFORE INSERT ON notes` abort trigger, run Merge restore with new highlights + new notes + new playlists, assert it throws, drop trigger, and assert NONE of the highlights or playlists from the failed merge were committed.
6. **`AUD-14` Regression — `PlaylistService` & `TabManager` Reconciliation:**
   - Register real `PlaylistService`, `ReadingPlanService`, and `TabManager` in `getIt`.
   - Open chapter tab `Gen 1` and playlist tabs `p1 ("Old Title")` and `p2 ("To Be Removed")` (with `p2` active and `p1` in LRU history).
   - Run `restoreBackup` in Replace mode with only `p1 ("Renamed Title")`.
   - Assert `playlistService.changeNotifier.value` incremented, `p2` tab was closed, `p1` tab title updated to `"Renamed Title"`, active tab fell back to `p1` via LRU history, and `Gen 1` tab remained open.
7. **`AUD-12` Adversarial Validation & Zlib Bomb Tests:**
   - Zlib bomb: compress 2 MB of zero bytes (`zlib.encode(Uint8List(2 * 1024 * 1024))` — only ~2 KB compressed!), wrap in `bsb://playlist?data=...`; assert `PlaylistShareHandler.inflateWithLimit(...)` throws `FormatException` and `PlaylistShareHandler.decodePlaylistFromUrl(...)` returns `null` quickly without OOM.
   - Oversized compressed payload (> 256 KB): assert `inflateWithLimit` throws `FormatException` and `decodePlaylistFromUrl` returns `null`.
   - Empty object `{}` rejected by `Playlist.fromJson('{}')` (`throwsFormatException`), `PlaylistShareHandler.decodePlaylistFromUrl('{}')` (`isNull`), and `AnnotationBackup.fromJson('{}')` (`throwsFormatException`).
   - Malformed backups throwing `FormatException` (never `TypeError`/`AssertionError`):
     - `{"version": 99, "app": "bsb", "highlights": []}` (future version)
     - `{"version": 0, "app": "bsb", "highlights": []}` (version < 1)
     - `{"version": 3, "app": "other_app", "highlights": []}` (wrong app)
     - `{"version": 3, "app": "bsb", "highlights": "not-a-list"}`
     - Highlight with `book_id: 0`, `book_id: 67`, `chapter: 999`, `start_word_id: 20, end_word_id: 10`, `color: 123`
     - Note with missing `content` or `book_id: "gen"`
     - PlaylistItem with `type: "reference"` and missing `book_id` / `chapter`, `type: "unknown"`, `type: "note"` with null `note_text`, `end_verse < verse`
     - `UserPlanProgress` with corrupt JSON in `completed_days: "{bad"`, `completed_days: "[0]"`, or `is_active: "yes"`.
8. **`AUD-34` Widget Tests (`AnnotationFileHandler`):**
   - `showImportConfirmationDialog` displays reading plan count (`1 reading plan`) and Replace subtitle explicitly mentions `highlights, notes, playlists, and reading plans`.
   - `restoreFromParsedBackup` when `hasExisting` is true solely because of an existing `UserPlanProgress` shows the Merge/Replace radio options.
   - `restoreFromParsedBackup` when `restoreBackup` throws displays an `Import Failed` `AlertDialog` and does not crash.
   - `exportMarkdown` does NOT show the empty SnackBar when only `readingPlans` is non-empty (or verifies `_isBackupEmpty` logic via a test with reading-plan-only state).

### 5.2 Updates to Existing Unit Tests
- `flutter_app/test/playlist_service_test.dart`: Assert `copy.items.first.id` is NOT equal to `p.items.first.id` in `'duplicates a playlist'`.
- `flutter_app/test/playlist_sharing_test.dart`: Add test cases confirming `{}` returns `null` and zlib bombs return `null`.
- `flutter_app/test/annotation_backup_test.dart`: Add test cases for `{}` rejection, `version > currentVersion` rejection, and wrong-type `FormatException`.
- `flutter_app/test/tab_manager_test.dart`: Add unit tests for `reconcilePlaylistTabs` (closing deleted playlist tabs with LRU fallback and updating renamed titles).

---

## 6. Verification & Acceptance Checklist

Run all commands below and verify **0 analyzer issues** and **100% passing tests**:

```bash
# 1. Targeted W3A unit & real-SQLite FFI tests
cd flutter_app && flutter test \
  test/annotation_database_ffi_test.dart \
  test/annotation_backup_test.dart \
  test/annotation_service_test.dart \
  test/playlist_models_test.dart \
  test/playlist_service_test.dart \
  test/playlist_sharing_test.dart \
  test/tab_manager_test.dart

# 2. Global verification protocol (all packages)
cd flutter_app && flutter analyze
cd flutter_app && flutter test
cd database_builder && dart analyze
cd database_builder && dart test
```

### Final Acceptance Sign-Off
- [ ] `AUD-01`: `duplicatePlaylist` generates fresh UUIDs for all items; real SQLite test proves both original and copy retain all items.
- [ ] `AUD-09`: Shared-playlist import regenerates playlist + item UUIDs; real SQLite test proves zero overwrite/item-stealing.
- [ ] `AUD-11`: Replace and Merge restores run inside a single `db.transaction`; mid-transaction failure trigger test proves full rollback; `is_active = 1` count is always `<= 1`.
- [ ] `AUD-12`: Zlib bomb (> 1 MB inflated) and oversized compressed (> 256 KB) payloads abort cleanly; `{}` rejected for both playlists and backups; all malformed models throw `FormatException`.
- [ ] `AUD-14`: `restoreBackup` notifies `PlaylistService` and reconciles open `TabManager` playlist tabs.
- [ ] `AUD-34`: `AnnotationFileHandler` accounts for `readingPlans` everywhere, warns all 4 data types in Replace mode, and catches/displays I/O and restore errors.
- [ ] `AUD-55`: `flutter_app/test/annotation_database_ffi_test.dart` passes with real `sqflite_common_ffi` across CRUD, v1→v5 migrations, atomicity, and adversarial inputs.
