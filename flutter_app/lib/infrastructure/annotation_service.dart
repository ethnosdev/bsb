import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'package:bsb/infrastructure/playlist_service.dart';
import 'package:bsb/ui/tabs/tab_manager.dart';
import 'annotation_backup.dart';
import 'annotation_database.dart';
import 'annotation_models.dart';
import 'reading_plan_service.dart';
import 'service_locator.dart';

class AnnotationService {
  final AnnotationDatabaseHelper _dbHelper;
  final ValueNotifier<int> changeNotifier = ValueNotifier<int>(0);
  static const _uuid = Uuid();

  AnnotationService({AnnotationDatabaseHelper? dbHelper})
    : _dbHelper = dbHelper ?? AnnotationDatabaseHelper();

  void _notifyChange() {
    changeNotifier.value++;
  }

  Future<List<Highlight>> getHighlights(int bookId, int chapter) {
    return _dbHelper.getHighlightsForChapter(bookId, chapter);
  }

  Future<List<Highlight>> getAllHighlights({
    String orderBy = 'updated_at DESC',
  }) {
    return _dbHelper.getAllHighlights(orderBy: orderBy);
  }

  Future<List<Note>> getNotes(int bookId, int chapter) {
    return _dbHelper.getNotesForChapter(bookId, chapter);
  }

  Future<List<Note>> getAllNotes({String orderBy = 'updated_at DESC'}) {
    return _dbHelper.getAllNotes(orderBy: orderBy);
  }

  Future<Note?> getNoteById(String id) {
    return _dbHelper.getNoteById(id);
  }

  /// Updates cached passage/snippet text in database without firing changeNotifier
  /// or mutating update timestamps.
  Future<void> updateSnippetText({
    required String id,
    required String text,
    required bool isNote,
  }) async {
    if (isNote) {
      await _dbHelper.updateNotePassageText(id, text);
    } else {
      await _dbHelper.updateHighlightText(id, text);
    }
  }

  /// Adds a highlight to the given word range, merging/overriding any
  /// existing highlights that overlap with the new range (including
  /// splitting/trimming overridden colors).
  Future<void> addHighlight({
    required int bookId,
    required int chapter,
    required int startWordId,
    required int endWordId,
    required HighlightColor color,
    String? text,
  }) async {
    final now = DateTime.now();
    int currentStart = startWordId;
    int currentEnd = endWordId;

    final existing = await _dbHelper.getHighlightsForChapter(bookId, chapter);
    final overlapping = existing
        .where(
          (h) => h.startWordId <= currentEnd && h.endWordId >= currentStart,
        )
        .toList();

    for (final h in overlapping) {
      if (h.color == color) {
        // Same color: merge
        currentStart = min(currentStart, h.startWordId);
        currentEnd = max(currentEnd, h.endWordId);
        await _dbHelper.deleteHighlight(h.id);
      } else {
        // Different color: override
        if (currentStart <= h.startWordId && currentEnd >= h.endWordId) {
          // New highlight completely covers old highlight
          await _dbHelper.deleteHighlight(h.id);
        } else if (h.startWordId < currentStart && h.endWordId > currentEnd) {
          // New highlight is inside old highlight: split into two
          await _dbHelper.updateHighlight(
            h.copyWith(
              endWordId: currentStart - 1,
              clearText: true,
              updatedAt: now,
            ),
          );
          await _dbHelper.insertHighlight(
            Highlight(
              id: _uuid.v4(),
              bookId: bookId,
              chapter: chapter,
              startWordId: currentEnd + 1,
              endWordId: h.endWordId,
              color: h.color,
              createdAt: now,
              updatedAt: now,
            ),
          );
        } else if (h.startWordId < currentStart && h.endWordId <= currentEnd) {
          // Overlaps the right tail of old highlight
          await _dbHelper.updateHighlight(
            h.copyWith(
              endWordId: currentStart - 1,
              clearText: true,
              updatedAt: now,
            ),
          );
        } else if (h.startWordId >= currentStart && h.endWordId > currentEnd) {
          // Overlaps the left head of old highlight
          await _dbHelper.updateHighlight(
            h.copyWith(
              startWordId: currentEnd + 1,
              clearText: true,
              updatedAt: now,
            ),
          );
        }
      }
    }

    // Insert the final merged/overriding highlight
    await _dbHelper.insertHighlight(
      Highlight(
        id: _uuid.v4(),
        bookId: bookId,
        chapter: chapter,
        startWordId: currentStart,
        endWordId: currentEnd,
        color: color,
        text: (currentStart == startWordId && currentEnd == endWordId)
            ? text
            : null,
        createdAt: now,
        updatedAt: now,
      ),
    );

    _notifyChange();
  }

  /// Removes any highlights in the given range.
  Future<void> clearHighlightsInRange({
    required int bookId,
    required int chapter,
    required int startWordId,
    required int endWordId,
  }) async {
    final now = DateTime.now();
    final existing = await _dbHelper.getHighlightsForChapter(bookId, chapter);
    final overlapping = existing
        .where((h) => h.startWordId <= endWordId && h.endWordId >= startWordId)
        .toList();

    for (final h in overlapping) {
      if (startWordId <= h.startWordId && endWordId >= h.endWordId) {
        // Completely covered: delete
        await _dbHelper.deleteHighlight(h.id);
      } else if (h.startWordId < startWordId && h.endWordId > endWordId) {
        // Split into two
        await _dbHelper.updateHighlight(
          h.copyWith(
            endWordId: startWordId - 1,
            clearText: true,
            updatedAt: now,
          ),
        );
        await _dbHelper.insertHighlight(
          Highlight(
            id: _uuid.v4(),
            bookId: bookId,
            chapter: chapter,
            startWordId: endWordId + 1,
            endWordId: h.endWordId,
            color: h.color,
            createdAt: now,
            updatedAt: now,
          ),
        );
      } else if (h.startWordId < startWordId && h.endWordId <= endWordId) {
        await _dbHelper.updateHighlight(
          h.copyWith(
            endWordId: startWordId - 1,
            clearText: true,
            updatedAt: now,
          ),
        );
      } else if (h.startWordId >= startWordId && h.endWordId > endWordId) {
        await _dbHelper.updateHighlight(
          h.copyWith(
            startWordId: endWordId + 1,
            clearText: true,
            updatedAt: now,
          ),
        );
      }
    }

    _notifyChange();
  }

  /// Saves a note (creates or updates). If content is empty and note existed, deletes it.
  Future<void> saveNote({
    required int bookId,
    required int chapter,
    required int startWordId,
    required int endWordId,
    required String content,
    String? passageText,
    String? existingNoteId,
  }) async {
    final trimmed = content.trim();
    final now = DateTime.now();

    if (trimmed.isEmpty) {
      if (existingNoteId != null) {
        await _dbHelper.deleteNote(existingNoteId);
        _notifyChange();
      }
      return;
    }

    if (existingNoteId != null) {
      final existing = await _dbHelper.getNoteById(existingNoteId);
      if (existing != null) {
        await _dbHelper.updateNote(
          existing.copyWith(
            content: trimmed,
            passageText: passageText ?? existing.passageText,
            updatedAt: now,
          ),
        );
        _notifyChange();
        return;
      }
    }

    // New note
    await _dbHelper.insertNote(
      Note(
        id: _uuid.v4(),
        bookId: bookId,
        chapter: chapter,
        startWordId: startWordId,
        endWordId: endWordId,
        content: trimmed,
        passageText: passageText,
        createdAt: now,
        updatedAt: now,
      ),
    );
    _notifyChange();
  }

  Future<void> updateHighlight(Highlight highlight) async {
    await _dbHelper.updateHighlight(highlight);
    _notifyChange();
  }

  Future<void> deleteHighlight(String id) async {
    await _dbHelper.deleteHighlight(id);
    _notifyChange();
  }

  Future<void> deleteNote(String id) async {
    await _dbHelper.deleteNote(id);
    _notifyChange();
  }

  Future<void> clearAllAnnotations() async {
    await _dbHelper.clearAllHighlights();
    await _dbHelper.clearAllNotes();
    _notifyChange();
  }

  Future<AnnotationBackup> createBackup() async {
    final highlights = await _dbHelper.getAllHighlights(
      orderBy: 'book_id ASC, chapter ASC, start_word_id ASC',
    );
    final notes = await _dbHelper.getAllNotes(
      orderBy: 'book_id ASC, chapter ASC, start_word_id ASC',
    );
    final playlists = await _dbHelper.getAllPlaylists();
    final readingPlans = await _dbHelper.getAllPlanProgress();
    return AnnotationBackup(
      exportedAt: DateTime.now(),
      highlights: highlights,
      notes: notes,
      playlists: playlists,
      readingPlans: readingPlans,
    );
  }

  Future<String> exportBackupJson({bool pretty = true}) async {
    final backup = await createBackup();
    return backup.toJson(pretty: pretty);
  }

  Future<String> exportBackupMarkdown() async {
    final backup = await createBackup();
    return backup.toMarkdown();
  }

  Future<AnnotationImportResult> restoreBackup(
    AnnotationBackup backup, {
    AnnotationImportMode mode = AnnotationImportMode.merge,
  }) async {
    final result = await _dbHelper.restoreBackupTransaction(backup, mode: mode);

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
}
