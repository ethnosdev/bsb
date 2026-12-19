# W3B — Annotations, Playlists & Reading Plans Polish, Android `content://` Reader & Note Sheet Consolidation

| Field | Value |
|---|---|
| **Workstream** | W3B (Wave 2 — `v2.10.1` / `v2.11.0`) |
| **Depends On** | [audit_w3a_backup_and_playlist_safety.md](audit_w3a_backup_and_playlist_safety.md) (W3A) |
| **Audit IDs Covered** | `AUD-10`, `AUD-13`, `AUD-15`, `AUD-35`, `AUD-36`, `AUD-37` (merge/legacy/toast/bounds), `AUD-38`, `AUD-39`, `AUD-40`, `AUD-41` (excluding `highlights.color` rebuild), `AUD-42`, `AUD-57` |
| **Baseline Commit** | `5b6592e` (`master`, `v2.10.0+40`) |
| **Target Packages** | `flutter_app` (Dart + Android Kotlin `MainActivity.kt`) |
| **Status** | Ready for Implementation |

---

## 1. Overview & Goals

Wave 1 (W3A) eliminated data-loss P0/P1 failures in playlist duplication, shared-playlist UUID collisions, transactional backup restore, and malformed JSON/zlib bombs. **W3B** completes the remaining correctness, privacy, UX, performance, and maintainability fixes across Annotations, Playlists, and Reading Plans:

1. **Canonical Passage Trimming (`AUD-10`, `AUD-57`):** Unify footnote-stripped tokenization across `PassageTrimDialog`, `extractWordsFromLines`, `trimPassageLines`, `PlaylistPresentationPage`, `PlaylistEditorPage`, and `AddToPlaylistSheet` so word IDs match 100% identically on verses with footnote-adjacent punctuation (e.g., Mark 12:11), and strip trailing `ParagraphFormat.b` blank lines.
2. **Accurate Highlight Snippets (`AUD-13`):** Clear stale cached `Highlight.text` whenever `addHighlight` or `clearHighlightsInRange` splits or trims an existing highlight's bounds.
3. **Android `content://` Playlist Imports & Deep-Link Feedback (`AUD-15`):** Implement a size-capped `MethodChannel('dev.ethnos.bsb/content_uri')` in `MainActivity.kt` so tapping `.bsbplaylist` attachments from Android mail/messaging/file apps works reliably, and surface user-visible error dialogs on invalid `content://`, `file://`, or `bsb://playlist` URIs.
4. **Playlist Editor, Presentation & Range Picker Reliability (`AUD-35`, `AUD-36`, `AUD-42`, `AUD-57`):** Allow clearing playlist note titles, render a clean "Playlist not found" view instead of an infinite spinner, fix whole-chapter range picker defaults, trim-to-selector synchronization, and preview races, block untrusted remote image fetches in Markdown notes, serialize editor saves, dispose resources cleanly, and guard against double-tap duplicates.
5. **Reading Plan Integrity & UX (`AUD-37`, `AUD-40`, `AUD-57`):** Reconcile `completedDays` from `completedReadingIds` & clamp day IDs to `1..totalDays`, auto-migrate legacy `plan_id` rows on `init()` and backup restore, guard `dayNumber >= 1`, fix premature `"Day X completed!"` toasts in `ChapterText`, fix `resetPlan` to reset progress in place while keeping the active plan selected, remove the nested `Scaffold` in `ActivePlanDashboard`, fix singular/plural remaining-day copy, and listen to `activeProgressNotifier` in `PlanCatalogView`.
6. **Note Sheet Consolidation & Unsaved-Draft Protection (`AUD-38`, `AUD-39`, `AUD-57`):** Fix `_formatDate` across month boundaries and future timestamps, consolidate `NoteEditorSheet` into `NoteViewerSheet(initialEditMode: true)`, add delete confirmations, empty-save delete confirmations, dirty-state `PopScope` / discard dialogs, awaited async DB saves with inline error retention, and scrollable `PlaylistNoteEditorDialog`.
7. **`user_annotations.db` Hardening, Perf & Export Polish (`AUD-41`, `AUD-57`):** Enable `PRAGMA foreign_keys = ON`, memoize database init future, eliminate N+1 queries in snippet fetching and backup merge, remove duplicate DB reload on editor exit, wire `TabManager.updatePlaylistTitle` on playlist save/rename, fix `AnnotationBackup.toMarkdown()` multi-line blockquotes/note titles/plan titles, surface DB load errors, and prune dead code.

---

## 2. Non-Goals / Out of Scope

- **DO NOT** run a `v5 → v6` `user_annotations.db` table rebuild migration for `highlights.color INTEGER` (`AUD-41` table rebuild is explicitly **skipped** per Master Plan; SQLite dynamic typing handles `String` values safely).
- **DO NOT** re-implement W3A items (`duplicatePlaylist` PK fix, shared-playlist UUID regeneration, transactional `restoreBackup` wrapper, single-active-plan enforcement, zlib/JSON validation, `AnnotationFileHandler` warnings). Extend W3A's transactional `restoreBackup` cleanly rather than replacing it.
- **DO NOT** modify VoiceOver/TalkBack semantics or touch targets in `HighlightPaletteSheet`, `HighlightsAndNotesPage`, `PassageRangePickerDialog`, `PlanDayTile`, or `PlaylistPresentationPage` AppBar (`AUD-45` is owned by W6).
- **DO NOT** touch `ThemeSelectionPage` (`AUD-31` is explicitly dropped).
- **DO NOT** introduce Riverpod, BLoC, or new native/FFI packages.

---

## 3. Architectural Invariants

1. **Cross-Workstream `content://` MethodChannel Contract:**
   - Channel name: `dev.ethnos.bsb/content_uri`
   - Method name: `readContentUri`
   - Arguments: `{'uri': String, 'maxBytes': int}` (default `maxBytes`: `2 * 1024 * 1024`, i.e., 2 MiB)
   - Return value: `Uint8List?` (throws `PlatformException` with structured error codes such as `FILE_TOO_LARGE`, `IO_ERROR`, `SECURITY_ERROR`, `INVALID_ARGS` on failure).
2. **Canonical Footnote-Stripped Word-ID Contract:**
   - Every stored `PlaylistItem.startWordId` and `PlaylistItem.endWordId` is computed against **footnote-stripped** USFM lines (`stripFootnotesFromLines(lines)`), matching `UsfmWidget` in both `PassageTrimDialog` and `PlaylistPresentationPage` 1:1.
   - Word IDs originating from unstripped `ChapterText` selection (`TextScreen._handleAddToPlaylist` → `AddToPlaylistSheet`) are mapped into canonical footnote-stripped word IDs via `canonicalizeWordId(rawLines, rawWordId)` before trim detection or persistence.
3. **Zero Outbound Network Requests on Playlist View:**
   - `PlaylistPresentationPage._buildNoteView` MUST NEVER render `Image.network` or initiate HTTP requests from imported Markdown content (`imageBuilder` renders alt/title text only).
4. **Backward Compatibility:**
   - Legacy `reading_plan_progress` IDs (`through_the_bible_finish_in_year_seq`, `through_the_bible_finish_in_year_ot_nt`, `chronological_finish_in_year_seq`) must migrate seamlessly on app startup and backup restore without data loss.
   - `user_annotations.db` remains at schema version `5`.
5. **Transaction Composition with W3A:**
   - All backup-restore merge preloading, legacy plan-ID migration, and `completedDays` reconciliation execute inside W3A's single `db.transaction(...)` block.

---

## 4. Ordered File-by-File Implementation Plan

### Step 1: Canonical Footnote-Stripped Trimming (`AUD-10`, `AUD-57`)

#### 1.1 `flutter_app/lib/ui/playlists/widgets/passage_trim_helper.dart`
Move `stripFootnotesFromLines` into `passage_trim_helper.dart` (so all trimming and preview code shares one canonical implementation with zero circular imports), make `extractWordsFromLines` and `trimPassageLines` operate on footnote-stripped lines, strip trailing `ParagraphFormat.b` lines, and add `canonicalizeWordId` for unstripped reader word IDs.

- **Add `stripFootnotesFromLines`:**
  ```dart
  final _footnoteStripRegex = RegExp(
    r'\\[fx]e?\s*[+-]?\s*.*?(?:\\[fx]e?\*|$)',
    dotAll: true,
  );
  final _wordStartAfterFootnoteRegex = RegExp(r'[a-zA-Z\\]');

  /// Strips footnote markup and footnote lines (`ParagraphFormat.r`) from USFM
  /// lines so footnote markers are omitted and punctuation adjacent to footnotes
  /// attaches cleanly to the preceding word.
  List<UsfmLine> stripFootnotesFromLines(List<UsfmLine> lines) {
    return lines
        .where((line) => line.format != ParagraphFormat.r)
        .map((line) {
          final strippedText = line.text.replaceAllMapped(_footnoteStripRegex, (
            match,
          ) {
            if (match.end < match.input.length &&
                _wordStartAfterFootnoteRegex.hasMatch(match.input[match.end])) {
              return ' ';
            }
            return '';
          });
          return UsfmLine(
            bookChapterVerse: line.bookChapterVerse,
            text: strippedText,
            format: line.format,
          );
        })
        .where(
          (line) =>
              line.format == ParagraphFormat.b || line.text.trim().isNotEmpty,
        )
        .toList();
  }
  ```
- **Update `extractWordsFromLines(List<UsfmLine> lines)`:**
  - Begin with `final cleanLines = stripFootnotesFromLines(lines);` and iterate `cleanLines` instead of `lines`.
  - Note: `stripFootnotesFromLines` is idempotent, so passing already-stripped lines produces identical results.
- **Add `canonicalizeWordId(List<UsfmLine> rawLines, int rawWordId)`:**
  - Maps a packed word ID (`BBCCCVVVWWW`) obtained from unstripped `ChapterText` `UsfmWidget` into the canonical footnote-stripped word ID for the same verse:
  ```dart
  /// Maps a [rawWordId] (BBCCCVVVWWW) produced from unstripped USFM [rawLines]
  /// (such as [ChapterText] selection) to the canonical footnote-stripped word ID
  /// used by [extractWordsFromLines] and [trimPassageLines].
  ///
  /// When a footnote immediately precedes standalone punctuation (e.g., Mark 12:11
  /// `eyes’\f...\f*?”`), unstripped parsing assigns a separate word ID to the
  /// punctuation token, whereas footnote-stripped parsing merges it into the
  /// preceding word. Each such merged punctuation token shifts subsequent word
  /// indices in that verse down by 1.
  int canonicalizeWordId(List<UsfmLine> rawLines, int rawWordId) {
    final targetBcv = rawWordId ~/ 1000;
    int rawOffset = 0;
    int strippedOffset = 0;
    bool foundVerse = false;

    for (final line in rawLines) {
      if (!line.format.isBiblicalText || line.verse <= 0) continue;
      if (line.bookChapterVerse != targetBcv) {
        if (foundVerse) break;
        continue;
      }
      foundVerse = true;
      final elements = UsfmParser.getWords(line, rawOffset);
      bool prevWasFootnote = false;
      for (final element in elements) {
        if (element is Footnote) {
          prevWasFootnote = true;
          continue;
        }
        if (element is UsfmWord) {
          final mergedIntoPrev =
              prevWasFootnote && isPunctuation(element.text) && strippedOffset > 0;
          prevWasFootnote = false;
          final mappedIndex = mergedIntoPrev ? strippedOffset - 1 : strippedOffset;
          if (element.id == rawWordId) {
            return targetBcv * 1000 + mappedIndex;
          }
          rawOffset++;
          if (!mergedIntoPrev) {
            strippedOffset++;
          }
        } else {
          prevWasFootnote = false;
        }
      }
    }
    return rawWordId;
  }
  ```
- **Update `trimPassageLines(List<UsfmLine> lines, int? startWordId, int? endWordId)`:**
  - Always normalize first: `final cleanLines = stripFootnotesFromLines(lines);`.
  - If `startWordId == null && endWordId == null`, trim any trailing `ParagraphFormat.b` from `cleanLines` and return `cleanLines`.
  - Otherwise iterate `cleanLines` (not `lines`). Because footnotes are already stripped, word indices in `UsfmParser.getWords(line, currentWordOffset)` match `UsfmWidget(verseLines: _cleanLines)` and `extractWordsFromLines` 100% identically!
  - At the end of `trimPassageLines` (before `return trimmedLines;`), strip any trailing blank paragraph breaks (`AUD-57`):
    ```dart
    while (trimmedLines.isNotEmpty &&
        trimmedLines.last.format == ParagraphFormat.b) {
      trimmedLines.removeLast();
    }
    return trimmedLines;
    ```

#### 1.2 `flutter_app/lib/ui/playlists/widgets/passage_trim_dialog.dart`
- Replace import of `playlist_presentation_page.dart` (only used for `stripFootnotesFromLines`) — import `stripFootnotesFromLines` from `passage_trim_helper.dart`.
- In `_PassageTrimDialogState.initState()` (lines 75–87):
  ```dart
  _cleanLines = stripFootnotesFromLines(widget.lines);
  _allWords = extractWordsFromLines(_cleanLines);

  if (_allWords.isNotEmpty) {
    _minWordId = _allWords.first.wordId;
    _maxWordId = _allWords.last.wordId;
    final initialStart = (widget.initialStartWordId ?? _minWordId)
        .clamp(_minWordId, _maxWordId);
    final initialEnd = (widget.initialEndWordId ?? _maxWordId)
        .clamp(initialStart, _maxWordId);
    _currentStart = initialStart;
    _currentEnd = initialEnd;
  } else {
    _minWordId = 0;
    _maxWordId = 0;
    _currentStart = 0;
    _currentEnd = 0;
  }
  ```
  - Clamping protects against any legacy saved playlist item whose `endWordId` was +1 higher than the canonical stripped `maxWordId`.

#### 1.3 `flutter_app/lib/ui/playlists/playlist_presentation_page.dart`
- Remove the duplicate `stripFootnotesFromLines` body from lines 24–48 and re-export it so any existing caller/test importing `playlist_presentation_page.dart` continues to compile cleanly:
  ```dart
  export 'package:bsb/ui/playlists/widgets/passage_trim_helper.dart'
      show stripFootnotesFromLines;
  ```
- In `_loadPassages()` (lines 194–201): `trimPassageLines` now already strips footnotes, so simplify to:
  ```dart
  final lines = await _dbHelper.getRange(item.reference!);
  _passageCache[item.id] = trimPassageLines(
    lines,
    item.startWordId,
    item.endWordId,
  );
  ```

#### 1.4 `flutter_app/lib/ui/playlists/widgets/add_to_playlist_sheet.dart` (`AUD-10` + `AUD-57`)
- Add state fields:
  ```dart
  int? _canonicalStartWordId;
  int? _canonicalEndWordId;
  bool _isSubmitting = false;
  ```
- Initialize `_canonicalStartWordId = widget.startWordId;` and `_canonicalEndWordId = widget.endWordId;` in `initState()`.
- In `_checkTrimStatus()` (lines 104–140):
  - When `db != null` and `lines` are fetched, canonicalize `widget.startWordId` and `widget.endWordId` using `canonicalizeWordId(lines, ...)` BEFORE comparing against `minWordId`/`maxWordId` from `extractWordsFromLines(lines)`:
    ```dart
    final lines = await db.getRange(widget.reference);
    final words = extractWordsFromLines(lines);
    if (words.isNotEmpty) {
      final canonicalStart = widget.startWordId != null
          ? canonicalizeWordId(lines, widget.startWordId!)
          : null;
      final canonicalEnd = widget.endWordId != null
          ? canonicalizeWordId(lines, widget.endWordId!)
          : null;
      final minWordId = words.first.wordId;
      final maxWordId = words.last.wordId;
      final trimmed =
          (canonicalStart != null && canonicalStart != minWordId) ||
          (canonicalEnd != null && canonicalEnd != maxWordId);
      if (mounted) {
        setState(() {
          _canonicalStartWordId = canonicalStart;
          _canonicalEndWordId = canonicalEnd;
          _isTrimmed = trimmed;
        });
      }
      return;
    }
    ```
  - Also run canonicalization even when `widget.isTrimmed == true` if `widget.startWordId != null || widget.endWordId != null` (only skip overriding `_isTrimmed` when `widget.isTrimmed != null`).
- Add in-flight & null-service guards (`AUD-57`) to `_addToPlaylist` and `_createAndAddToPlaylist`:
  - At top of both methods:
    ```dart
    if (_isSubmitting) return;
    if (_playlistService == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Unable to save playlist right now.')),
        );
      }
      return;
    }
    setState(() => _isSubmitting = true);
    ```
  - Wrap `await _playlistService!.savePlaylist(...)` in `try/catch`: on error, reset `if (mounted) setState(() => _isSubmitting = false)` and show error SnackBar; on success, pop `true` and show the existing confirmation SnackBar.
  - Use `_canonicalStartWordId` / `_canonicalEndWordId` when constructing `PlaylistItem.reference(...)`.
  - Disable list tile `onTap` and `Create` button while `_isSubmitting` is `true` (`onTap: _isSubmitting ? null : () => _addToPlaylist(playlist)`).

---

### Step 2: Clear Stale Trimmed/Split Highlight Text (`AUD-13`)

#### 2.1 `flutter_app/lib/infrastructure/annotation_models.dart`
- Update `Highlight.copyWith` (lines 68–90) to add `bool clearText = false`:
  ```dart
  Highlight copyWith({
    String? id,
    int? bookId,
    int? chapter,
    int? startWordId,
    int? endWordId,
    HighlightColor? color,
    String? text,
    bool clearText = false,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return Highlight(
      id: id ?? this.id,
      bookId: bookId ?? this.bookId,
      chapter: chapter ?? this.chapter,
      startWordId: startWordId ?? this.startWordId,
      endWordId: endWordId ?? this.endWordId,
      color: color ?? this.color,
      text: clearText ? null : (text ?? this.text),
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
  ```

#### 2.2 `flutter_app/lib/infrastructure/annotation_service.dart`
- Pass `clearText: true` in **all 6** `h.copyWith(...)` calls where `startWordId` or `endWordId` is modified:
  1. `addHighlight` split branch (line 95): `h.copyWith(endWordId: currentStart - 1, clearText: true, updatedAt: now)`
  2. `addHighlight` right-tail trim branch (line 112): `h.copyWith(endWordId: currentStart - 1, clearText: true, updatedAt: now)`
  3. `addHighlight` left-head trim branch (line 117): `h.copyWith(startWordId: currentEnd + 1, clearText: true, updatedAt: now)`
  4. `clearHighlightsInRange` split branch (line 158): `h.copyWith(endWordId: startWordId - 1, clearText: true, updatedAt: now)`
  5. `clearHighlightsInRange` right-tail trim branch (line 175): `h.copyWith(endWordId: startWordId - 1, clearText: true, updatedAt: now)`
  6. `clearHighlightsInRange` left-head trim branch (line 179): `h.copyWith(startWordId: endWordId + 1, clearText: true, updatedAt: now)`
- Note: The newly inserted right-half splits (lines 98 and 161) already omit `text` (so `text == null`), and `HighlightsAndNotesPage._fetchSnippets` automatically fetches and caches the accurate trimmed snippet on next view.

---

### Step 3: Android `content://` Playlist Reader & Deep-Link Error Handling (`AUD-15`, `AUD-57`)

#### 3.1 `flutter_app/android/app/src/main/kotlin/dev/ethnos/bsb/MainActivity.kt`
Replace the 5-line stub with a `configureFlutterEngine` implementation that handles `dev.ethnos.bsb/content_uri` on a background thread (avoiding blocking Android's UI thread on remote `DocumentsProvider` streams) and enforces `maxBytes`:

```kotlin
package dev.ethnos.bsb

import android.net.Uri
import android.os.Handler
import android.os.Looper
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.util.concurrent.Executors

class MainActivity : AudioServiceActivity() {
    companion object {
        private const val CONTENT_URI_CHANNEL = "dev.ethnos.bsb/content_uri"
        private const val DEFAULT_MAX_BYTES = 2 * 1024 * 1024 // 2 MiB
    }

    private val ioExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CONTENT_URI_CHANNEL,
        ).setMethodCallHandler { call, result ->
            if (call.method != "readContentUri") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val uriString = call.argument<String>("uri")
            val maxBytes = call.argument<Int>("maxBytes") ?: DEFAULT_MAX_BYTES
            if (uriString.isNullOrBlank() || maxBytes <= 0) {
                result.error("INVALID_ARGS", "Invalid uri or maxBytes", null)
                return@setMethodCallHandler
            }

            ioExecutor.execute {
                try {
                    val uri = Uri.parse(uriString)
                    val bytes = readUriWithCap(uri, maxBytes)
                    mainHandler.post { result.success(bytes) }
                } catch (e: FileTooLargeException) {
                    mainHandler.post {
                        result.error("FILE_TOO_LARGE", e.message, null)
                    }
                } catch (e: SecurityException) {
                    mainHandler.post {
                        result.error(
                            "SECURITY_ERROR",
                            "Permission denied reading playlist file.",
                            null,
                        )
                    }
                } catch (e: Exception) {
                    mainHandler.post {
                        result.error(
                            "IO_ERROR",
                            e.message ?: "Unable to read playlist file.",
                            null,
                        )
                    }
                }
            }
        }
    }

    override fun onDestroy() {
        ioExecutor.shutdown()
        super.onDestroy()
    }

    private fun readUriWithCap(uri: Uri, maxBytes: Int): ByteArray? {
        val stream = contentResolver.openInputStream(uri) ?: return null
        stream.use { input ->
            val output = ByteArrayOutputStream()
            val buffer = ByteArray(8192)
            var total = 0
            while (true) {
                val read = input.read(buffer)
                if (read == -1) break
                total += read
                if (total > maxBytes) {
                    throw FileTooLargeException(
                        "Playlist file exceeds the ${maxBytes / (1024 * 1024)} MB limit.",
                    )
                }
                output.write(buffer, 0, read)
            }
            return output.toByteArray()
        }
    }

    private class FileTooLargeException(message: String) : IOException(message)
}
```

#### 3.2 `flutter_app/lib/ui/playlists/playlist_share_handler.dart`
- **Prune dead code (`AUD-57`):**
  - Remove unused `import 'package:app_links/app_links.dart';`, fields `_appLinks` and `_sub`, deprecated `copyShareLink`, unused `initDeepLinks`, and unused `_handleIncomingUri`.
  - Keep `void dispose() {}` (or remove `_sub?.cancel()` while keeping an empty `dispose()` if callers call it, or keep `dispose()` as a no-op / remove it only after checking all callers — note `HomePage` and `PlaylistsPage` call `_shareHandler.dispose()`, so keeping `void dispose() {}` OR removing `_shareHandler.dispose()` everywhere: keeping `void dispose() {}` is clean and safe; per `AUD-57`, ALSO call `_shareHandler.dispose()` in `PlaylistEditorPage.dispose()` for lifecycle symmetry!).
- **Add `content://` channel reader (`AUD-15`):**
  - Define static constants:
    ```dart
    static const MethodChannel _contentUriChannel = MethodChannel(
      'dev.ethnos.bsb/content_uri',
    );
    static const int maxPlaylistFileBytes = 2 * 1024 * 1024;
    ```
  - Optional injectable callback on constructor for unit tests:
    ```dart
    final Future<Uint8List?> Function(Uri uri, int maxBytes)? _readContentUri;
    ```
    Defaulting to:
    ```dart
    Future<Uint8List?> _defaultReadContentUri(Uri uri, int maxBytes) {
      return _contentUriChannel.invokeMethod<Uint8List>('readContentUri', {
        'uri': uri.toString(),
        'maxBytes': maxBytes,
      });
    }
    ```
- **Update `handlePlaylistUri(BuildContext context, Uri uri)` (`AUD-15`):**
  - When `decodePlaylistFromUrl(uri.toString())` returns `null`, show a user-visible error dialog instead of failing silently:
    ```dart
    Future<void> handlePlaylistUri(BuildContext context, Uri uri) async {
      final playlist = decodePlaylistFromUrl(uri.toString());
      if (!context.mounted) return;
      if (playlist == null) {
        _showErrorDialog(
          context,
          'This link does not contain a valid BSB playlist.',
        );
        return;
      }
      await _showImportConfirmationDialog(context, playlist);
    }
    ```
- **Update `handleFileUri(BuildContext context, Uri uri)` (`AUD-15`):**
  - Handle both `content://` and `file://` URIs with the 2 MiB cap and explicit user-visible error dialogs:
    ```dart
    Future<void> handleFileUri(BuildContext context, Uri uri) async {
      Uint8List? bytes;
      try {
        if (uri.isScheme('content')) {
          final reader = _readContentUri ?? _defaultReadContentUri;
          bytes = await reader(uri, maxPlaylistFileBytes);
          if (bytes == null) {
            if (context.mounted) {
              _showErrorDialog(
                context,
                'Unable to open the playlist file.',
              );
            }
            return;
          }
        } else if (uri.isScheme('file')) {
          final file = File(uri.toFilePath());
          if (!await file.exists()) {
            if (context.mounted) {
              _showErrorDialog(
                context,
                'The playlist file could not be found.',
              );
            }
            return;
          }
          final length = await file.length();
          if (length > maxPlaylistFileBytes) {
            if (context.mounted) {
              _showErrorDialog(
                context,
                'This playlist file is too large to import (max 2 MB).',
              );
            }
            return;
          }
          bytes = await file.readAsBytes();
        } else {
          if (context.mounted) {
            _showErrorDialog(context, 'Unsupported playlist file link.');
          }
          return;
        }
      } on PlatformException catch (e) {
        if (context.mounted) {
          final msg = e.code == 'FILE_TOO_LARGE'
              ? 'This playlist file is too large to import (max 2 MB).'
              : (e.message ?? 'Unable to read the playlist file.');
          _showErrorDialog(context, msg);
        }
        return;
      } catch (_) {
        if (context.mounted) {
          _showErrorDialog(context, 'Unable to read the playlist file.');
        }
        return;
      }

      Playlist playlist;
      try {
        final content = utf8.decode(bytes);
        playlist = Playlist.fromJson(content);
      } catch (_) {
        if (context.mounted) {
          _showErrorDialog(context, 'The file is not a valid BSB playlist.');
        }
        return;
      }

      if (!context.mounted) return;
      await _showImportConfirmationDialog(context, playlist);
    }
    ```
  - Also preserve W3A's imported-UUID regeneration inside `_showImportConfirmationDialog` (do NOT regress W3A).

---

### Step 4: `AnnotationDatabaseHelper` Hardening & `TabManager.updatePlaylistTitle` Wiring (`AUD-41`)

#### 4.1 `flutter_app/lib/infrastructure/annotation_database.dart`
- **Memoize `_initFuture` (fix concurrent initialization race):**
  ```dart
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
  ```
- **Enable `PRAGMA foreign_keys = ON` in `onConfigure` (on BOTH `_databaseFactoryOverride` and default `openDatabase` paths introduced in W3A):**
  ```dart
  Future<void> _onConfigure(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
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
          onConfigure: _onConfigure,
          onCreate: _onCreate,
          onUpgrade: _onUpgrade,
        ),
      );
    }

    return await openDatabase(
      path,
      version: _databaseVersion,
      onConfigure: _onConfigure,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
  }
  ```
  - Note: Keep `highlights.color` schema unchanged (do NOT bump `_databaseVersion` or rebuild `highlights`).
- **Clear `_initFuture` in `close()`:**
  ```dart
  Future<void> close() async {
    _initFuture = null;
    if (_db != null && _db!.isOpen) {
      await _db!.close();
      _db = null;
    }
  }
  ```

#### 4.2 `flutter_app/lib/infrastructure/playlist_service.dart`
- Import `package:bsb/ui/tabs/tab_manager.dart`.
- Wire `TabManager.updatePlaylistTitle(playlist.id, playlist.title)` whenever a playlist is saved or renamed:
  ```dart
  Future<void> savePlaylist(Playlist playlist) async {
    await _dbHelper.savePlaylist(playlist);
    if (getIt.isRegistered<TabManager>()) {
      getIt<TabManager>().updatePlaylistTitle(playlist.id, playlist.title);
    }
    changeNotifier.value++;
  }

  Future<void> updatePlaylistMetadata(Playlist playlist) async {
    await _dbHelper.updatePlaylistMetadata(playlist);
    if (getIt.isRegistered<TabManager>()) {
      getIt<TabManager>().updatePlaylistTitle(playlist.id, playlist.title);
    }
    changeNotifier.value++;
  }
  ```

---

### Step 5: Reading Plans Integrity, Legacy ID Migration & UX Polish (`AUD-37`, `AUD-40`, `AUD-41`, `AUD-57`)

#### 5.1 `flutter_app/lib/infrastructure/reading_plan_models.dart` (`AUD-57`)
- Remove unused `description` field from `PlanTrack` enum (lines 5–26):
  ```dart
  enum PlanTrack {
    throughTheBible('through_the_bible', 'Through the Bible'),
    chronological('chronological', 'Chronological Bible'),
    newTestament('new_testament', 'New Testament');

    final String id;
    final String title;
    const PlanTrack(this.id, this.title);
    ...
  ```

#### 5.2 `flutter_app/lib/infrastructure/reading_plan_generator.dart` (`AUD-57`)
- Delete dead method `groupContiguousChapters` (lines 483–520). (Verified zero references in `lib/` and `test/`.)

#### 5.3 `flutter_app/lib/infrastructure/reading_plan_service.dart` (`AUD-37`, `AUD-40`)
- **Add static canonicalization & reconciliation helpers:**
  ```dart
  static const Map<String, ({PlanTrack track, PlanPace pace})> _legacyPlanMap = {
    'through_the_bible_finish_in_year_seq': (
      track: PlanTrack.throughTheBible,
      pace: PlanPace.finishInYear,
    ),
    'through_the_bible_finish_in_year_ot_nt': (
      track: PlanTrack.throughTheBible,
      pace: PlanPace.finishInYear,
    ),
    'chronological_finish_in_year_seq': (
      track: PlanTrack.chronological,
      pace: PlanPace.finishInYear,
    ),
  };

  /// Maps legacy [planId] values to their current canonical plan ID, or returns
  /// [planId] unchanged if already canonical or unrecognized.
  static String canonicalizePlanId(String planId) {
    final legacy = _legacyPlanMap[planId];
    if (legacy != null) {
      return ReadingPlan.makePlanId(legacy.track, legacy.pace);
    }
    return planId;
  }

  /// Resolves a [ReadingPlan] for [planId] (handling legacy IDs).
  static ReadingPlan? resolvePlanDefinition(String planId) {
    final canonicalId = canonicalizePlanId(planId);
    for (final plan in ReadingPlanGenerator.allPlans()) {
      if (plan.id == canonicalId) return plan;
    }
    return null;
  }

  /// Reconciles [progress] against its canonical [ReadingPlan]:
  /// - Migrates legacy `planId`/`trackId`/`paceId`/`totalDays`.
  /// - Clamps `completedDays` to `1..totalDays`.
  /// - Marks any day whose readings are all in `completedReadingIds` as complete.
  static UserPlanProgress normalizeProgress(UserPlanProgress progress) {
    final plan = resolvePlanDefinition(progress.planId);
    if (plan == null) {
      final clamped = progress.totalDays > 0
          ? progress.completedDays
                .where((d) => d >= 1 && d <= progress.totalDays)
                .toSet()
          : <int>{};
      return progress.copyWith(completedDays: clamped);
    }

    final reconciledDays = progress.completedDays
        .where((d) => d >= 1 && d <= plan.totalDays)
        .toSet();
    for (final day in plan.days) {
      if (day.readings.isNotEmpty &&
          day.readings.every(
            (r) => progress.completedReadingIds.contains(
              '${day.dayNumber}_${r.id}',
            ),
          )) {
        reconciledDays.add(day.dayNumber);
      }
    }

    return progress.copyWith(
      planId: plan.id,
      trackId: plan.track.id,
      paceId: plan.pace.id,
      totalDays: plan.totalDays,
      completedDays: reconciledDays,
    );
  }
  ```
- **Auto-migrate legacy rows in `init()` (`AUD-37`):**
  ```dart
  Future<void> init() async {
    await _migrateLegacyPlansIfNeeded();
    final active = await _dbHelper.getActivePlanProgress();
    activeProgressNotifier.value =
        active != null ? normalizeProgress(active) : null;
  }

  Future<void> _migrateLegacyPlansIfNeeded() async {
    final all = await _dbHelper.getAllPlanProgress();
    final legacyRows = all
        .where((p) => canonicalizePlanId(p.planId) != p.planId)
        .toList();
    if (legacyRows.isEmpty) return;

    final byId = <String, UserPlanProgress>{
      for (final p in all) p.planId: p,
    };

    for (final legacy in legacyRows) {
      final normalized = normalizeProgress(legacy);
      final existingCanonical = byId[normalized.planId];
      final UserPlanProgress merged;
      if (existingCanonical != null) {
        final combined = existingCanonical.copyWith(
          completedDays: {
            ...existingCanonical.completedDays,
            ...normalized.completedDays,
          },
          completedReadingIds: {
            ...existingCanonical.completedReadingIds,
            ...normalized.completedReadingIds,
          },
          startedAt: legacy.startedAt.isBefore(existingCanonical.startedAt)
              ? legacy.startedAt
              : existingCanonical.startedAt,
          lastReadAt: _latestDate(
            existingCanonical.lastReadAt,
            normalized.lastReadAt,
          ),
          isActive: existingCanonical.isActive || normalized.isActive,
        );
        merged = normalizeProgress(combined);
      } else {
        merged = normalized;
      }
      await _dbHelper.savePlanProgress(merged);
      await _dbHelper.deletePlanProgress(legacy.planId);
      byId[merged.planId] = merged;
      if (merged.isActive) {
        await _dbHelper.setActivePlan(merged.planId);
      }
    }
  }

  static DateTime? _latestDate(DateTime? a, DateTime? b) {
    if (a == null) return b;
    if (b == null) return a;
    return b.isAfter(a) ? b : a;
  }
  ```
- **Guard `dayNumber >= 1` in `toggleReadingComplete` and `toggleDayComplete` (`AUD-37`):**
  - In `toggleReadingComplete`: add `if (dayNumber < 1) return;` right after `if (current == null) return;`, and check `dayNumber >= 1 && dayNumber <= activePlan.days.length` before indexing `activePlan.days[dayNumber - 1]`.
  - In `toggleDayComplete`: change `if (activePlan == null || dayNumber > activePlan.days.length) return;` to `if (activePlan == null || dayNumber < 1 || dayNumber > activePlan.days.length) return;`.
- **Fix `resetPlan` to reset in place keeping the same plan active (`AUD-40`):**
  - Replace lines 166–179:
    ```dart
    Future<void> resetPlan(String planId) async {
      final canonicalId = canonicalizePlanId(planId);
      final existing =
          await _dbHelper.getPlanProgress(canonicalId) ??
          await _dbHelper.getPlanProgress(planId);
      final plan = getPlanById(canonicalId);
      if (existing == null && plan == null) return;

      final wasActive =
          existing?.isActive == true ||
          activeProgressNotifier.value?.planId == planId ||
          activeProgressNotifier.value?.planId == canonicalId;

      final resetProgress = UserPlanProgress(
        planId: plan?.id ?? canonicalId,
        trackId: plan?.track.id ?? existing!.trackId,
        paceId: plan?.pace.id ?? existing!.paceId,
        totalDays: plan?.totalDays ?? existing!.totalDays,
        startedAt: DateTime.now(),
        lastReadAt: null,
        completedDays: const {},
        completedReadingIds: const {},
        isActive: wasActive,
      );

      if (planId != resetProgress.planId) {
        await _dbHelper.deletePlanProgress(planId);
      }
      await _dbHelper.savePlanProgress(resetProgress);
      if (wasActive) {
        await _dbHelper.setActivePlan(resetProgress.planId);
        activeProgressNotifier.value = resetProgress;
      }
    }
    ```

#### 5.4 `flutter_app/lib/infrastructure/annotation_database.dart` (`restoreBackupTransaction` — `AUD-37`, `AUD-41`)
Inside W3A's `AnnotationDatabaseHelper.restoreBackupTransaction(AnnotationBackup backup, {required AnnotationImportMode mode})`:
- **Eliminate N+1 queries during merge (`AUD-41`):**
  - Preload existing records in bulk inside `db.transaction((txn) async { ... })` (4 queries total instead of `O(N)` per-row lookups):
    ```dart
    final existingHighlights = <String, Highlight>{
      for (final row in await txn.query('highlights'))
        row['id'] as String: Highlight.fromMap(row),
    };
    final existingNotes = <String, Note>{
      for (final row in await txn.query('notes'))
        row['id'] as String: Note.fromMap(row),
    };
    final existingPlaylistUpdatedAt = <String, int>{
      for (final row in await txn.query(
        'playlists',
        columns: ['id', 'updated_at'],
      ))
        row['id'] as String: (row['updated_at'] as num).toInt(),
    };
    final existingPlans = <String, UserPlanProgress>{
      for (final row in await txn.query('reading_plan_progress'))
        ReadingPlanService.canonicalizePlanId(row['plan_id'] as String):
            ReadingPlanService.normalizeProgress(UserPlanProgress.fromMap(row)),
    };
    ```
    *(Note: Also delete any legacy-ID rows in `reading_plan_progress` whose `row['plan_id'] != canonicalId` inside the same transaction when merging/migrating.)*
- **Normalize legacy plan IDs & reconcile `completedDays` during BOTH Replace and Merge (`AUD-37`):**
  - Before inserting/merging each imported `rp` in `backup.readingPlans`, run `final incoming = ReadingPlanService.normalizeProgress(rp);`.
  - In **Replace** mode: deduplicate by canonical `incoming.planId` (merging if a backup contains both a legacy and canonical entry for the same plan) and normalize each record before passing into `normalizeActivePlans(...)` and inserting.
  - In **Merge** mode: look up `existingPlans[incoming.planId]`. When merging with an existing record, union `completedDays` and `completedReadingIds`, keep earliest `startedAt` and latest `lastReadAt`, then pass the merged record through `ReadingPlanService.normalizeProgress(...)` so any day whose readings are now collectively complete is added to `completedDays` and all day IDs are clamped to `1..totalDays`!
  - Preserve W3A's `normalizeActivePlans(...)` single-active-plan enforcement before committing the transaction.

#### 5.5 `flutter_app/lib/ui/text/chapter/chapter_text.dart` (`AUD-37`)
Update `_buildReadingPlanButton` (lines 1220–1294):
- Compute remaining unread readings for `currentDay` excluding the current `reading`:
  ```dart
  final reading = currentDay.readings[readingIndex];
  final isCompleted = progress.isReadingCompleted(nextDayNum, reading);
  final isLastChapterOfReading = widget.chapter == reading.endChapter;

  // Remaining unread readings in this day: prefer ones after current, then wrap
  // around to earlier unread readings so jumping to the last reading doesn't
  // falsely declare the entire day completed.
  final remainingUnreadReadings = <PlanReading>[
    for (int i = readingIndex + 1; i < currentDay.readings.length; i++)
      if (!progress.isReadingCompleted(nextDayNum, currentDay.readings[i]))
        currentDay.readings[i],
    for (int i = 0; i < readingIndex; i++)
      if (!progress.isReadingCompleted(nextDayNum, currentDay.readings[i]))
        currentDay.readings[i],
  ];

  final completesDay =
      isLastChapterOfReading && remainingUnreadReadings.isEmpty;
  ```
- Button label: `Text(completesDay ? 'Finished' : 'Next Chapter')`.
- In `onPressed`:
  ```dart
  onPressed: () async {
    if (isLastChapterOfReading && !isCompleted) {
      await service.toggleReadingComplete(nextDayNum, reading);
    }

    if (!completesDay) {
      int nextBookId = widget.bookId;
      int nextChapter = widget.chapter + 1;

      if (isLastChapterOfReading) {
        final nextReading = remainingUnreadReadings.first;
        nextBookId = nextReading.bookId;
        nextChapter = nextReading.startChapter;
      }

      if (getIt.isRegistered<TabManager>()) {
        getIt<TabManager>().openTabOrReuse(
          nextBookId,
          nextChapter,
          previousChapters: [
            (bookId: widget.bookId, chapter: widget.chapter),
          ],
        );
      }
    } else {
      final updatedProgress = service.activeProgressNotifier.value;
      final isActuallyComplete =
          updatedProgress?.isDayCompleted(currentDay) ?? false;
      if (isActuallyComplete && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Day $nextDayNum completed!'),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    }
  },
  ```

#### 5.6 `flutter_app/lib/ui/reading_plans/widgets/active_plan_dashboard.dart` (`AUD-40`)
- **Remove nested `Scaffold` (line 54):** Return `SafeArea(top: false, child: ScrollablePositionedList.builder(...))` directly instead of `Scaffold(body: ...)`.
- **Fix singular/plural remaining days (lines 136–139):**
  ```dart
  Text(
    isFinished
        ? 'Plan Completed!'
        : remainingCount == 1
        ? '1 day remaining'
        : '$remainingCount days remaining',
    ...
  ```
- **Keep `"All Days"` header when finished (lines 150–194):**
  - Inside `if (isFinished)` for `index == 1`, return a `Column(crossAxisAlignment: CrossAxisAlignment.start, children: [ ...congratulations Card..., const SizedBox(height: 12), Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: Text('All Days', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold))) ])` so the day list below the completion banner still has its section header!

#### 5.7 `flutter_app/lib/ui/reading_plans/widgets/plan_catalog_view.dart` (`AUD-57`)
- Add `String? _loadError;` state field.
- Subscribe to `_service.activeProgressNotifier` in `initState()` and remove the listener in `dispose()`:
  ```dart
  @override
  void initState() {
    super.initState();
    _service.activeProgressNotifier.addListener(_loadProgress);
    _loadProgress();
  }

  @override
  void dispose() {
    _service.activeProgressNotifier.removeListener(_loadProgress);
    super.dispose();
  }
  ```
- Wrap `_loadProgress()` in `try/catch`:
  ```dart
  Future<void> _loadProgress() async {
    try {
      final all = await _service.getAllProgress();
      if (mounted) {
        setState(() {
          _progressByPlanId = {
            for (final p in all)
              ReadingPlanService.canonicalizePlanId(p.planId): p,
          };
          _loadError = null;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loadError = 'Unable to load reading plan progress.';
          _isLoading = false;
        });
      }
    }
  }
  ```
- In `build()`, if `_loadError != null`, render a centered error message with a `FilledButton.tonal(onPressed: () { setState(() { _isLoading = true; _loadError = null; }); _loadProgress(); }, child: const Text('Retry'))`.

---

### Step 6: Playlist Editor, Presentation, Range Picker & Playlists Page Polish (`AUD-35`, `AUD-36`, `AUD-41`, `AUD-42`, `AUD-57`)

#### 6.1 `flutter_app/lib/ui/playlists/playlist_editor_page.dart` (`AUD-35`, `AUD-57`)
- **Pass `clearTitle` in `_editNote` (lines 195–201) (`AUD-35`):**
  ```dart
  _items[index] = item.copyWith(
    noteTitle: result.title,
    clearTitle: result.title == null,
    noteText: result.text,
  );
  ```
- **Serialize saves (`AUD-57`):**
  - Add `Future<void> _saveQueue = Future.value();` and wrap persistence calls in a helper:
    ```dart
    Future<void> _enqueueSave(Future<void> Function() task) {
      final next = _saveQueue.then((_) => task());
      _saveQueue = next.catchError((_) {});
      return next;
    }
    ```
  - Use `_enqueueSave(() => _playlistService.updatePlaylistMetadata(updated))` in `_saveTitle()` and `_enqueueSave(() => _playlistService.savePlaylist(updated))` in `_savePlaylist()`.
- **Call `_shareHandler.dispose()` in `dispose()` (`AUD-57`):**
  - Add `_shareHandler.dispose();` before `super.dispose();` in `_PlaylistEditorPageState.dispose()`.

#### 6.2 `flutter_app/lib/ui/playlists/playlist_presentation_page.dart` (`AUD-35`, `AUD-41`, `AUD-42`, `AUD-57`)
- **Remove unused `isDistractionFree` parameter (`AUD-57`):**
  - Remove `final bool isDistractionFree;` and `this.isDistractionFree = false,` from `PlaylistPresentationPage` constructor.
  - Also remove `isDistractionFree: _isDistractionFree,` from `flutter_app/lib/ui/home/home.dart` line 531 (where `PlaylistPresentationPage` is instantiated with `embedded: true`).
- **Handle deleted/missing playlist cleanly (`AUD-35`):**
  - In `_onPlaylistServiceChanged()` (lines 130–143):
    ```dart
    Future<void> _onPlaylistServiceChanged() async {
      final id = _playlist?.id ?? widget.playlistId ?? widget.playlist?.id;
      if (id != null && getIt.isRegistered<PlaylistService>()) {
        final updated = await getIt<PlaylistService>().getPlaylist(id);
        if (!mounted) return;
        if (updated == null) {
          setState(() {
            _playlist = null;
            _passageCache.clear();
            _isLoading = false;
          });
          return;
        }
        setState(() {
          _playlist = updated;
          _passageCache.clear();
          _isLoading = true;
        });
        await _loadPassages();
      }
    }
    ```
  - In `buildContent` (lines 274–285), separate `_isLoading` from `_playlist == null`:
    ```dart
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_playlist == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.playlist_remove_rounded,
                size: 56,
                color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
              ),
              const SizedBox(height: 12),
              Text(
                'Playlist not found',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'This playlist may have been deleted.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }
    ```
  - Disable the AppBar edit button when `_playlist == null`: `onPressed: _playlist == null ? null : _openEditor`.
- **Remove duplicate DB reload in `_openEditor` (`AUD-41`):**
  - `_PlaylistPresentationPageState` already listens to `PlaylistService.changeNotifier`, which reloads whenever `PlaylistEditorPage` saves any title or item change. Replace lines 211–231 with:
    ```dart
    Future<void> _openEditor() async {
      if (_playlist == null) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => PlaylistEditorPage(playlist: _playlist!),
        ),
      );
    }
    ```
  - *Verification note:* Check `playlist_presentation_test.dart` (`'Tapping edit button navigates to PlaylistEditorPage and updates presentation on return'`): when the user types `'Updated Title'` and taps `BackButton`, `PlaylistEditorPage`'s `PopScope` / `dispose()` flushes `_saveTitle()`, which invokes `PlaylistService.updatePlaylistMetadata`, firing `changeNotifier` and triggering `_onPlaylistServiceChanged()`. Make sure `_saveTitle()` finishes or fires `changeNotifier` cleanly (keep the test green!).
- **Block remote image fetches & handle links safely in `_buildNoteView` (`AUD-42`):**
  - *Important API note:* `flutter_markdown_plus` `1.1.0` (verified in `.dart_tool/package_config.json`) provides `imageBuilder: Widget Function(Uri uri, String? title, String? alt)` on `MarkdownBody` (NOT `sizedImageBuilder`).
  - Add `imageBuilder` and `onTapLink` to `MarkdownBody` in `_buildNoteView`:
    ```dart
    MarkdownBody(
      data: item.noteText ?? '',
      imageBuilder: (Uri uri, String? title, String? alt) {
        final fallback = (alt != null && alt.trim().isNotEmpty)
            ? alt.trim()
            : (title != null && title.trim().isNotEmpty ? title.trim() : null);
        if (fallback == null) return const SizedBox.shrink();
        return Text(
          fallback,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontSize: textSize * 0.95,
            fontStyle: FontStyle.italic,
            color: noteColor,
          ),
        );
      },
      onTapLink: (String text, String? href, String title) =>
          _handleNoteLinkTap(context, href),
      styleSheet: ...
    ```
  - Add `_handleNoteLinkTap(BuildContext context, String? href)` (importing `package:url_launcher/url_launcher.dart`):
    ```dart
    Future<void> _handleNoteLinkTap(BuildContext context, String? href) async {
      if (href == null || href.trim().isEmpty) return;
      final uri = Uri.tryParse(href.trim());
      if (uri == null) return;
      final scheme = uri.scheme.toLowerCase();
      if (scheme != 'http' && scheme != 'https') {
        // Reject untrusted/non-web schemes (javascript:, file:, data:, etc.)
        return;
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Open external link?'),
          content: Text(uri.toString()),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Open'),
            ),
          ],
        ),
      );
      if (confirmed == true && await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    }
    ```

#### 6.3 `flutter_app/lib/ui/playlists/widgets/passage_range_picker_dialog.dart` (`AUD-36`)
- **Fix whole-chapter reference initialization (lines 93–101):**
  ```dart
  if (init != null) {
    _bookId = init.bookId;
    _startChapter = init.chapter;
    _startVerse = init.verse ?? 1;
    _endChapter = init.endChapter ?? init.chapter;
    _endVerse =
        init.endVerse ??
        init.verse ??
        getVerseCountForBookAndChapter(init.bookId, _endChapter!);
    _loadPreview();
  }
  ```
- **Guard `_loadPreview` with a monotonic sequence counter:**
  - Add `int _previewRequestId = 0;` field.
  - At start of `_loadPreview()`:
    ```dart
    final requestId = ++_previewRequestId;
    final ref = _buildCurrentReference();
    if (ref == null) {
      if (mounted) {
        setState(() {
          _rawLines = [];
          _previewText = null;
          _isLoadingPreview = false;
        });
      }
      return;
    }

    setState(() => _isLoadingPreview = true);
    try {
      final lines = await _dbHelper.getRange(ref);
      if (!mounted || requestId != _previewRequestId) return;
      _rawLines = lines;
      final trimmed = trimPassageLines(lines, _startWordId, _endWordId);
      final text = cleanPassagePreview(trimmed);
      setState(() {
        _previewText = text.isEmpty ? null : text;
        _isLoadingPreview = false;
      });
    } catch (_) {
      if (mounted && requestId == _previewRequestId) {
        setState(() => _isLoadingPreview = false);
      }
    }
    ```
- **Sync selector buttons when returning from `_openTrimDialog` (lines 184–191):**
  - When `result != null && mounted`:
    ```dart
    if (result != null && mounted) {
      setState(() {
        _startWordId = result.startWordId;
        _endWordId = result.endWordId;
        final adjusted = result.adjustedReference;
        if (adjusted != null) {
          _bookId = adjusted.bookId;
          _startChapter = adjusted.chapter;
          _startVerse = adjusted.verse ?? 1;
          _endChapter = adjusted.endChapter ?? adjusted.chapter;
          _endVerse =
              adjusted.endVerse ??
              adjusted.verse ??
              getVerseCountForBookAndChapter(adjusted.bookId, _endChapter!);
        }
      });
      _loadPreview();
    }
    ```
  - *Note:* Re-running `_loadPreview()` fetches the exact adjusted verse range cleanly; if the user later clicks `Trim` again, `_rawLines` matches the adjusted reference and `_startWordId`/`_endWordId` remain valid within it.

#### 6.4 `flutter_app/lib/ui/playlists/playlists_page.dart` (`AUD-57`)
- **Surface DB load errors:**
  - Add `String? _loadError;` field.
  - Wrap `_loadPlaylists()` in `try/catch`:
    ```dart
    Future<void> _loadPlaylists() async {
      if (_isEditorOrPresentationOpen) return;
      try {
        final list = await _playlistService.getPlaylists();
        if (mounted) {
          setState(() {
            _playlists = list;
            _loadError = null;
            _isLoading = false;
          });
        }
      } catch (_) {
        if (mounted) {
          setState(() {
            _loadError = 'Unable to load playlists.';
            _isLoading = false;
          });
        }
      }
    }
    ```
  - In `build()`, if `_loadError != null`, show a centered error state with `Retry` button before checking `_playlists.isEmpty`.
- **Dispose `titleController` cleanly in `_createPlaylist()`:**
  - Extract a small private `_CreatePlaylistDialog` `StatefulWidget` that owns and disposes its `TextEditingController` in `State.dispose()` and pops the trimmed `String` title (avoiding both controller leak AND disposing during route exit animation!):
    ```dart
    final title = await showDialog<String>(
      context: context,
      builder: (_) => const _CreatePlaylistDialog(),
    );
    if (title != null && title.isNotEmpty && mounted) {
      final newPlaylist = Playlist(title: title);
      await _playlistService.savePlaylist(newPlaylist);
      ...
    }
    ```

---

### Step 7: Date Formatting, Note Sheet Consolidation & Unsaved-Draft Guards (`AUD-38`, `AUD-39`, `AUD-41`, `AUD-57`)

#### 7.1 `flutter_app/lib/ui/text/note_viewer_sheet.dart` (Consolidate `NoteEditorSheet` — `AUD-39`, `AUD-57`)
Upgrade `NoteViewerSheet` to serve all note viewing, creating, and editing flows, replacing `NoteEditorSheet`:

- **Updated constructor & `show()` signature:**
  ```dart
  class NoteViewerSheet extends StatefulWidget {
    final String title;
    final String? passageText;
    final String content;
    final Future<void> Function(String content) onSave;
    final Future<void> Function()? onDelete;
    final bool initialEditMode;

    const NoteViewerSheet({
      super.key,
      required this.title,
      this.passageText,
      this.content = '',
      required this.onSave,
      this.onDelete,
      this.initialEditMode = false,
    });

    static Future<void> show({
      required BuildContext context,
      required String title,
      String? passageText,
      String content = '',
      required Future<void> Function(String content) onSave,
      Future<void> Function()? onDelete,
      bool initialEditMode = false,
    }) { ... }
  ```
- **State fields:**
  ```dart
  late bool _isEditing;
  late String _currentContent;
  late final TextEditingController _textController;
  bool _isSaving = false;
  String? _errorMessage;

  bool get _isDirty =>
      _isEditing && _textController.text.trim() != _currentContent.trim();
  ```
- **Listen to `_textController`** (`_textController.addListener(_onTextChanged)` in `initState`, removed in `dispose`) so `PopScope.canPop` and the Save button state update reactively as the user types.
- **Wrap root `SafeArea` in `PopScope`:**
  ```dart
  return PopScope(
    canPop: !_isDirty && !_isSaving,
    onPopInvokedWithResult: (didPop, result) async {
      if (didPop || _isSaving) return;
      final discard = await _confirmDiscard();
      if (discard && mounted) {
        Navigator.of(context).pop();
      }
    },
    child: SafeArea(...),
  );
  ```
- **Discard confirmation helper `_confirmDiscard()`:**
  ```dart
  Future<bool> _confirmDiscard() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard changes?'),
        content: const Text(
          'You have unsaved changes to this note. Discard them?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep editing'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    return result == true;
  }
  ```
- **Header delete icon:**
  - Show the Edit button when `!_isEditing`.
  - Show the Delete `IconButton` whenever `widget.onDelete != null` (both in view mode AND in edit mode, disabled while `_isSaving`!). Always calls `_confirmDelete()`.
- **Async `_confirmDelete()`:**
  ```dart
  Future<void> _confirmDelete() async {
    if (_isSaving || widget.onDelete == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Note'),
        content: Text('Delete note for ${widget.title}?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });
    try {
      await widget.onDelete!();
      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _errorMessage = 'Failed to delete note. Please try again.';
        });
      }
    }
  }
  ```
- **Async `_handleSave()`:**
  ```dart
  Future<void> _handleSave() async {
    if (_isSaving) return;
    final newContent = _textController.text.trim();
    if (newContent.isEmpty) {
      if (widget.onDelete != null) {
        await _confirmDelete();
      }
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });
    try {
      await widget.onSave(newContent);
      if (!mounted) return;
      if (widget.initialEditMode) {
        Navigator.of(context).pop();
      } else {
        setState(() {
          _currentContent = newContent;
          _isEditing = false;
          _isSaving = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _errorMessage = 'Failed to save note. Please try again.';
        });
      }
    }
  }
  ```
- **Cancel button `_handleCancel()`:**
  ```dart
  Future<void> _handleCancel() async {
    if (_isSaving) return;
    if (_isDirty) {
      final discard = await _confirmDiscard();
      if (!discard || !mounted) return;
    }
    if (widget.initialEditMode) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _textController.text = _currentContent;
        _isEditing = false;
        _errorMessage = null;
      });
    }
  }
  ```
- **Inline error banner & Save button enablement:**
  - If `_errorMessage != null`, render a `Padding` with `Text(_errorMessage!, style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.error))` above the action row.
  - Disable `Save` when `_isSaving || (widget.onDelete == null && _textController.text.trim().isEmpty)` (keeping `Save` enabled for existing notes when cleared so tapping Save prompts empty-save delete confirmation!).
  - Wrap the sheet's inner `Column` in `SingleChildScrollView` so small screens with open keyboards never overflow.

#### 7.2 Delete `flutter_app/lib/ui/text/note_editor_sheet.dart` & Update Call Sites
- Delete `flutter_app/lib/ui/text/note_editor_sheet.dart`.
- **`flutter_app/lib/ui/text/text_screen.dart`** (lines 29 & 743):
  - Replace import `note_editor_sheet.dart` with `note_viewer_sheet.dart`.
  - In `_handleNote`:
    ```dart
    await NoteViewerSheet.show(
      context: context,
      title: fullRef.toString(),
      passageText: bodyText,
      content: '',
      initialEditMode: true,
      onSave: (content) async {
        await annotationService.saveNote(
          bookId: reference.bookId,
          chapter: reference.chapter,
          startWordId: startId,
          endWordId: endId,
          content: content,
          passageText: bodyText,
        );
        acted = true;
      },
    );
    ```
- **`flutter_app/lib/ui/text/chapter/chapter_text.dart`** (lines 1698–1718):
  - Make `onSave` and `onDelete` async returning `Future<void>`:
    ```dart
    onSave: (newContent) => manager.saveNote(
      bookId: note.bookId,
      chapter: note.chapter,
      startWordId: note.startWordId,
      endWordId: note.endWordId,
      content: newContent,
      passageText: passageText,
      existingNoteId: note.id,
    ),
    onDelete: () => manager.deleteNote(note.id),
    ```
- **`flutter_app/lib/ui/annotations/highlights_and_notes_page.dart`** (lines 9 & 281):
  - Replace import `note_editor_sheet.dart` with `note_viewer_sheet.dart`.
  - In `_editNote`:
    ```dart
    await NoteViewerSheet.show(
      context: context,
      title: ref.toString(),
      passageText: passageText,
      content: note.content,
      initialEditMode: true,
      onSave: (content) => _annotationService.saveNote(
        bookId: note.bookId,
        chapter: note.chapter,
        startWordId: note.startWordId,
        endWordId: note.endWordId,
        content: content,
        passageText: passageText,
        existingNoteId: note.id,
      ),
      onDelete: () => _annotationService.deleteNote(note.id),
    );
    ```

#### 7.3 `flutter_app/lib/ui/playlists/widgets/playlist_note_editor_dialog.dart` (`AUD-39`)
- Add dirty-state tracking:
  ```dart
  bool get _isDirty =>
      _titleController.text.trim() != (widget.initialTitle ?? '').trim() ||
      _textController.text.trim() != (widget.initialText ?? '').trim();
  ```
- Listen to both `_titleController` and `_textController` (`addListener(_onChanged)` in `initState`, removed in `dispose`) so `PopScope.canPop` updates live.
- Add `_confirmDiscard()` dialog (same wording as `NoteViewerSheet`).
- Wrap `AlertDialog` in `PopScope(canPop: !_isDirty, onPopInvokedWithResult: ...)` and guard the Cancel button with `_handleCancel()` (calling `_confirmDiscard()` if `_isDirty`).
- Wrap the dialog `content` `Column` inside `SingleChildScrollView` so it never overflows when the software keyboard is open:
  ```dart
  content: SizedBox(
    width: 400,
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [ ... ],
      ),
    ),
  ),
  ```

#### 7.4 `flutter_app/lib/ui/annotations/highlights_and_notes_page.dart` (`AUD-38`, `AUD-41`, `AUD-57`)
- **Fix `_formatDate(DateTime dt)` (`AUD-38`):**
  - Extract a `@visibleForTesting static String formatAnnotationDate(DateTime dt, {DateTime? now})` helper and call it from `_formatDate`:
    ```dart
    @visibleForTesting
    static String formatAnnotationDate(DateTime dt, {DateTime? now}) {
      final localDt = dt.toLocal();
      final localNow = (now ?? DateTime.now()).toLocal();
      final today = DateTime(localNow.year, localNow.month, localNow.day);
      final targetDay = DateTime(localDt.year, localDt.month, localDt.day);
      final dayDiff = today.difference(targetDay).inDays;

      const months = [
        'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
        'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
      ];

      if (dayDiff == 0) {
        final hour = localDt.hour % 12 == 0 ? 12 : localDt.hour % 12;
        final period = localDt.hour >= 12 ? 'PM' : 'AM';
        final minute = localDt.minute.toString().padLeft(2, '0');
        return 'Today at $hour:$minute $period';
      } else if (dayDiff == 1) {
        return 'Yesterday';
      } else if (localNow.year == localDt.year) {
        return '${months[localDt.month - 1]} ${localDt.day}';
      } else {
        return '${months[localDt.month - 1]} ${localDt.day}, ${localDt.year}';
      }
    }
    ```
  - Notice: On March 1 vs Feb 28 (`dayDiff == 1`), returns `'Yesterday'`. For future dates (`dayDiff < 0`), falls cleanly into `'Mon D'` or `'Mon D, YYYY'` (never `'Yesterday'`).
- **Surface DB load errors (`AUD-57`):**
  - Add `String? _loadError;` state field; set `_loadError = null` on success and `_loadError = 'Unable to load highlights and notes.'` on catch; render centered error view with `Retry` button when `_loadError != null`.
- **Cache chapter words per `(bookId, chapter)` & await snippet writes in `_fetchSnippets` (`AUD-41`):**
  - During `_fetchSnippets(highlights, notes)`, avoid redundant chapter reads by maintaining a local `final chapterWordsCache = <(int, int), Map<int, String>>{};` (calling `_dbHelper.getChapterWords(bookId, chapter)` once per unique chapter when available, or falling back cleanly to `_dbHelper.getTextForRange` if a test fake overrides only `getTextForRange`!).
  - *Crucial test-compatibility note:* Check `highlights_and_notes_page_test.dart`: its `FakeDatabaseHelper` overrides `getTextForRange` and `getVerseText` (NOT `getChapterWords`!). Therefore, in `_fetchSnippets`:
    - Deduplicate by `_snippetKey(startWordId, endWordId)` so identical ranges across highlights/notes are only fetched once.
    - Keep calling `_dbHelper.getTextForRange(...)` (which internally caches via `DatabaseHelper._chapterWordsCache`, bounded to LRU 20 in W6!), AND deduplicate concurrent fetches per `(bookId, chapter)` + `await` all `_annotationService.updateSnippetText(...)` futures cleanly (guarding with `try/catch` and `if (!mounted) return;`) instead of firing unawaited DB writes!
    - Also track a monotonic `int _loadGeneration = 0;` so stale `_fetchSnippets` completions from a previous sort/reload are ignored.

#### 7.5 `flutter_app/lib/infrastructure/annotation_backup.dart` (`AUD-57`)
Fix `toMarkdown()` (lines 130–204):
- Import `package:bsb/infrastructure/reading_plan_service.dart`.
- **Multi-line blockquote helper:**
  ```dart
  static String _formatBlockquote(String text) {
    final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    return '> ${normalized.replaceAll('\n', '\n> ')}';
  }
  ```
- Use `_formatBlockquote(h.text!)` for highlight text and `_formatBlockquote(n.passageText!)` for note passage text.
- **Include `item.noteTitle` in Playlists export (lines 174–180):**
  ```dart
  for (int i = 0; i < p.items.length; i++) {
    final item = p.items[i];
    if (item.isReference) {
      buffer.writeln('${i + 1}. **${item.reference}**');
    } else {
      final hasTitle =
          item.noteTitle != null && item.noteTitle!.trim().isNotEmpty;
      final noteBody = item.noteText ?? '';
      if (hasTitle) {
        buffer.writeln(_formatBlockquote('**${item.noteTitle!.trim()}**\n$noteBody'));
      } else {
        buffer.writeln(_formatBlockquote('Note: $noteBody'));
      }
    }
  }
  ```
- **Resolve human-readable Reading Plan titles (lines 185–199):**
  ```dart
  for (final rp in readingPlans) {
    final planDef = ReadingPlanService.resolvePlanDefinition(rp.planId);
    final heading = planDef?.title ?? rp.planId;
    buffer.writeln('### $heading');
    ...
  ```

---

## 5. Automated Test Plan

### 5.1 Updates Required to Existing Tests
1. **`flutter_app/test/passage_trim_helper_test.dart`:**
   - Update the Mark 12:11 test (`lines 199–239`) to reflect canonical footnote-stripped tokenization: `extractWordsFromLines(plainLines)` now yields `['in', 'our', 'eyes’?”']` (`41012011000..41012011002`), matching `UsfmWidget(verseLines: stripFootnotesFromLines(plainLines))` 100%.
2. **`flutter_app/test/reading_plan_service_test.dart` & `flutter_app/test/reading_plans_page_test.dart`:**
   - Update `resetPlan` tests (`reading_plan_service_test.dart:138`, `reading_plans_page_test.dart:306`) to assert that resetting clears `completedDays`/`completedReadingIds` in place while keeping the same plan active (`0 of 365 days completed`, staying on `ActivePlanDashboard`).
3. **`flutter_app/test/highlight_and_note_ui_test.dart` & `flutter_app/test/highlights_and_notes_page_test.dart`:**
   - Replace `NoteEditorSheet` references with `NoteViewerSheet(initialEditMode: true, ...)`.
   - Update `onSave`/`onDelete` callbacks to `async` `Future<void>` functions.
   - Update the existing-note delete test to confirm the `"Delete Note"` dialog before expecting `deleted == true`.

### 5.2 New Regression Tests to Add
1. **Trim & Footnote Parity (`test/passage_trim_helper_test.dart` & `test/passage_trim_dialog_test.dart`):**
   - Assert `extractWordsFromLines(lines).map((w) => w.wordId)` equals `UsfmParser.parse(stripFootnotesFromLines(lines), showHeadings: false)` word IDs on Mark 12:11 (`eyes’\f...\f*?”`) AND on a verse with words following footnote-adjacent punctuation.
   - Assert `trimPassageLines` strips trailing `ParagraphFormat.b` lines.
   - Assert `canonicalizeWordId` maps unstripped `ChapterText` word IDs (`41012011003` for `?”` and subsequent words) to canonical stripped word IDs (`41012011002`).
2. **Stale Highlight Text (`test/annotation_service_test.dart`):**
   - Create a highlight with `text: 'In the beginning God created'`, override/clear the middle or tail, and assert the surviving trimmed highlight(s) have `text == null`.
3. **Android `content://` & Deep Link Errors (`test/playlist_sharing_test.dart`):**
   - Mock `dev.ethnos.bsb/content_uri` via `TestDefaultBinaryMessengerBinding` returning valid playlist JSON bytes → verify `handleFileUri(context, Uri.parse('content://com.example/test.bsbplaylist'))` opens the Import confirmation dialog.
   - Mock `PlatformException(code: 'FILE_TOO_LARGE')` and `PlatformException(code: 'IO_ERROR')` → verify `"Import Failed"` dialog is displayed.
   - Call `handlePlaylistUri(context, Uri.parse('bsb://playlist?data=corrupt'))` → verify `"Import Failed"` dialog is displayed.
4. **Playlist Editor, Presentation & Range Picker (`test/playlist_editor_test.dart`, `test/playlist_presentation_test.dart`, `test/passage_range_picker_test.dart`, `test/add_to_playlist_sheet_test.dart`):**
   - Edit a titled playlist note, clear its title, save → assert `noteTitle == null` in persisted playlist.
   - Render `PlaylistPresentationPage(playlistId: 'nonexistent')` → assert `"Playlist not found"` is shown (no `CircularProgressIndicator`).
   - Delete an active playlist while `PlaylistPresentationPage` is open → assert it transitions to `"Playlist not found"`.
   - Render a playlist note containing `![Alt label](https://evil.example/track.png)` → assert `find.byType(Image)` is `findsNothing` and `find.text('Alt label')` is `findsOneWidget`.
   - Open `PassageRangePickerDialog` with `initialReference: Reference(bookId: 19, chapter: 23)` (whole chapter, `verse == null`) → assert `_endVerse` displays `'6'` (not `'1'`).
   - Simulate slow/out-of-order `_dbHelper.getRange` responses in `PassageRangePickerDialog` → assert stale preview does not overwrite newer selection.
   - Verify `AddToPlaylistSheet` ignores double-taps while save is in flight.
   - Verify `PlaylistService.updatePlaylistMetadata` calls `TabManager.updatePlaylistTitle`.
5. **Reading Plans (`test/reading_plan_service_test.dart`, `test/reading_plans_page_test.dart`, `test/annotation_backup_test.dart`):**
   - Seed legacy `through_the_bible_finish_in_year_seq` row in DB → call `ReadingPlanService.init()` → verify row migrated to `through_the_bible_finish_in_year` and legacy row deleted.
   - Guard `toggleReadingComplete(0, ...)` and `toggleDayComplete(0)` (no-op, no `RangeError`).
   - Merge backup completing the final reading of Day 1 → verify `completedDays` contains `1` and out-of-range days (`0`, `999`) are stripped.
   - Verify `resetPlan` keeps the same plan active at `0` completed days even when another plan has saved progress.
   - Verify `ActivePlanDashboard` renders `'1 day remaining'` (singular) when 1 day remains and shows `'All Days'` header when finished.
6. **Date Formatting, Note Sheet & Markdown Export (`test/highlights_and_notes_page_test.dart`, `test/highlight_and_note_ui_test.dart`, `test/annotation_backup_test.dart`):**
   - `HighlightsAndNotesPage.formatAnnotationDate`: test March 1 vs Feb 28 (`'Yesterday'`), Jan 1 vs Dec 31 (`'Yesterday'`), and a future date (`now + 1 day`, NOT `'Yesterday'`).
   - `NoteViewerSheet`: test dirty discard dialog on Cancel and system back, empty-save delete confirmation, and failed async `onSave` retaining edited text and showing error message without popping.
   - `PlaylistNoteEditorDialog`: test dirty discard dialog and small-viewport (`320x300`) scrollability without overflow errors.
   - `AnnotationBackup.toMarkdown()`: test multi-line highlight/note quotes (every line prefixed with `> `), playlist `noteTitle` output, and human-readable reading plan title (`'Through the Bible in a Year'`).
7. **Real-SQLite FK & Concurrency (`test/annotation_database_ffi_test.dart` — created in W3A):**
   - Assert `PRAGMA foreign_keys` returns `1`.
   - Call `Future.wait([helper.database, helper.database, helper.database])` concurrently and assert all return the same open instance.

---

## 6. Verification & Acceptance Checklist

Run all commands below and verify 0 errors and 0 warnings:

```bash
cd flutter_app && flutter analyze
cd flutter_app && flutter test
cd database_builder && dart analyze
cd database_builder && dart test
```

Targeted regression verification:
```bash
cd flutter_app && flutter test \
  test/passage_trim_helper_test.dart \
  test/passage_trim_dialog_test.dart \
  test/passage_range_picker_test.dart \
  test/playlist_editor_test.dart \
  test/playlist_presentation_test.dart \
  test/playlist_sharing_test.dart \
  test/playlists_page_test.dart \
  test/add_to_playlist_sheet_test.dart \
  test/annotation_service_test.dart \
  test/annotation_backup_test.dart \
  test/highlight_and_note_ui_test.dart \
  test/highlights_and_notes_page_test.dart \
  test/reading_plan_service_test.dart \
  test/reading_plans_page_test.dart \
  test/reading_plan_generator_test.dart
```

Android Kotlin compile check (when Android SDK is available):
```bash
cd flutter_app/android && ./gradlew :app:compileDebugKotlin
```

Acceptance criteria:
- [ ] `PassageTrimDialog`, `extractWordsFromLines`, `trimPassageLines`, and `PlaylistPresentationPage` produce identical word IDs on Mark 12:11 and all footnote-adjacent punctuation verses.
- [ ] Trimming/splitting highlights clears stale `text`.
- [ ] Android `MainActivity.kt` implements `dev.ethnos.bsb/content_uri` (`readContentUri`) with a 2 MB cap and `PlaylistShareHandler` surfaces error dialogs on invalid files/URIs.
- [ ] `note_editor_sheet.dart` is removed; all note creation/editing flows use `NoteViewerSheet` with async save, delete confirmation, and dirty-state discard guards.
- [ ] `PlaylistPresentationPage` blocks remote Markdown images (zero `Image.network` calls) and displays `"Playlist not found"` for missing/deleted playlists.
- [ ] Legacy reading plan IDs auto-migrate, `completedDays` reconciles on merge, `resetPlan` resets in place, and `"Day X completed!"` never fires with unread readings remaining.
- [ ] `PRAGMA foreign_keys = ON` is enabled, DB init future is memoized, N+1 backup merge lookups are eliminated, and `TabManager.updatePlaylistTitle` updates open tabs on rename.
- [ ] `flutter analyze`, `flutter test`, `dart analyze`, and `dart test` all pass with 0 failures.
