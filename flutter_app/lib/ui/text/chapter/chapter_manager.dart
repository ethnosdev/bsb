import 'package:bsb/app_state.dart';
import 'package:bsb/infrastructure/annotation_models.dart';
import 'package:bsb/infrastructure/annotation_service.dart';
import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/infrastructure/extrabiblical_texts.dart';
import 'package:bsb/infrastructure/reference.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/infrastructure/source_texts.dart';
import 'package:bsb/infrastructure/usfm_line_utils.dart';
import 'package:bsb/ui/settings/user_settings.dart';
import 'package:flutter/foundation.dart';
import 'package:scripture/scripture.dart';
import 'package:scripture/usfm_core.dart';

class ChapterContent {
  const ChapterContent({
    this.lines = const [],
    this.highlights = const [],
    this.noteMarkers = const [],
  });

  final List<UsfmLine> lines;
  final List<Highlight> highlights;
  final List<NoteMarker> noteMarkers;
}

class ChapterManager {
  final _dbHelper = getIt<DatabaseHelper>();
  final _annotationService = getIt<AnnotationService>();
  final textParagraphNotifier = ValueNotifier<List<UsfmLine>>([]);
  final highlightsNotifier = ValueNotifier<List<Highlight>>([]);
  final noteMarkersNotifier = ValueNotifier<List<NoteMarker>>([]);
  final contentNotifier = ValueNotifier<ChapterContent>(const ChapterContent());
  AppState? _appState;
  bool _disposed = false;
  bool _isTabActive = true;
  bool _annotationsDirty = false;
  bool _localizationDirty = false;
  int _currentBookId = 0;
  int _currentChapter = 0;
  int _requestId = 0;

  ChapterManager() {
    _annotationService.changeNotifier.addListener(_onAnnotationsChanged);
    _appState = getIt.isRegistered<AppState>() ? getIt<AppState>() : null;
    _appState?.useBritishSpellingNotifier.addListener(_onLocalizationChanged);
  }

  void dispose() {
    _disposed = true;
    _annotationService.changeNotifier.removeListener(_onAnnotationsChanged);
    _appState?.useBritishSpellingNotifier.removeListener(
      _onLocalizationChanged,
    );
    textParagraphNotifier.dispose();
    highlightsNotifier.dispose();
    noteMarkersNotifier.dispose();
    contentNotifier.dispose();
  }

  void setTabActive(bool isActive) {
    if (_isTabActive == isActive) return;
    _isTabActive = isActive;
    if (_isTabActive && !_disposed && _currentBookId != 0 && _currentChapter != 0) {
      if (_localizationDirty) {
        _localizationDirty = false;
        _annotationsDirty = false;
        requestText(bookId: _currentBookId, chapter: _currentChapter);
      } else if (_annotationsDirty) {
        _annotationsDirty = false;
        _loadAnnotations(_currentBookId, _currentChapter);
      }
    }
  }

  void _onLocalizationChanged() {
    if (_disposed || _currentBookId == 0 || _currentChapter == 0) return;
    if (!_isTabActive) {
      _localizationDirty = true;
      return;
    }
    requestText(bookId: _currentBookId, chapter: _currentChapter);
  }

  void _onAnnotationsChanged() {
    if (_disposed) return;
    if (_currentBookId != 0 && _currentChapter != 0) {
      if (!_isTabActive) {
        _annotationsDirty = true;
        return;
      }
      _loadAnnotations(_currentBookId, _currentChapter);
    }
  }

  bool _highlightsEqual(List<Highlight> a, List<Highlight> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final left = a[i];
      final right = b[i];
      if (left.id != right.id ||
          left.startWordId != right.startWordId ||
          left.endWordId != right.endWordId ||
          left.color != right.color) {
        return false;
      }
    }
    return true;
  }

  bool _noteMarkersEqual(List<NoteMarker> a, List<NoteMarker> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final left = a[i];
      final right = b[i];
      if (left.id != right.id ||
          left.wordId != right.wordId ||
          left.marker != right.marker ||
          left.icon != right.icon) {
        return false;
      }
    }
    return true;
  }

  bool _updateHighlightsIfChanged(List<Highlight> highlights) {
    if (_highlightsEqual(highlightsNotifier.value, highlights)) {
      return false;
    }
    highlightsNotifier.value = highlights;
    return true;
  }

  bool _updateNoteMarkersIfChanged(List<NoteMarker> noteMarkers) {
    if (_noteMarkersEqual(noteMarkersNotifier.value, noteMarkers)) {
      return false;
    }
    noteMarkersNotifier.value = noteMarkers;
    return true;
  }

  Future<void> _loadAnnotations(int bookId, int chapter) async {
    final requestId = _requestId;
    final results = await Future.wait<Object>([
      _annotationService.getHighlights(bookId, chapter),
      _annotationService.getNotes(bookId, chapter),
    ]);
    if (_disposed || requestId != _requestId) return;

    final highlights = results[0] as List<Highlight>;
    final noteMarkers = (results[1] as List<Note>)
        .map((n) => n.toNoteMarker())
        .toList();

    final highlightsChanged = _updateHighlightsIfChanged(highlights);
    final notesChanged = _updateNoteMarkersIfChanged(noteMarkers);
    if (highlightsChanged || notesChanged) {
      final current = contentNotifier.value;
      contentNotifier.value = ChapterContent(
        lines: current.lines,
        highlights: highlightsChanged ? highlights : current.highlights,
        noteMarkers: notesChanged ? noteMarkers : current.noteMarkers,
      );
    }
  }

  double get textSize => getIt.isRegistered<AppState>()
      ? getIt<AppState>().textSizeNotifier.value
      : getIt<UserSettings>().textSize;

  Future<void> requestText({required int bookId, required int chapter}) async {
    _currentBookId = bookId;
    _currentChapter = chapter;
    _localizationDirty = false;
    _annotationsDirty = false;
    final requestId = ++_requestId;

    final results = await Future.wait<Object>([
      _dbHelper.getChapter(bookId, chapter),
      _annotationService.getHighlights(bookId, chapter),
      _annotationService.getNotes(bookId, chapter),
    ]);
    if (_disposed || requestId != _requestId) return;

    final lines = results[0] as List<UsfmLine>;
    final highlights = results[1] as List<Highlight>;
    final noteMarkers = (results[2] as List<Note>)
        .map((n) => n.toNoteMarker())
        .toList();

    textParagraphNotifier.value = lines;
    _updateHighlightsIfChanged(highlights);
    _updateNoteMarkersIfChanged(noteMarkers);
    contentNotifier.value = ChapterContent(
      lines: lines,
      highlights: highlightsNotifier.value,
      noteMarkers: noteMarkersNotifier.value,
    );
  }

  Future<Note?> getNoteById(String id) {
    return _annotationService.getNoteById(id);
  }

  Future<void> saveNote({
    required int bookId,
    required int chapter,
    required int startWordId,
    required int endWordId,
    required String content,
    String? passageText,
    String? existingNoteId,
  }) {
    return _annotationService.saveNote(
      bookId: bookId,
      chapter: chapter,
      startWordId: startWordId,
      endWordId: endWordId,
      content: content,
      passageText: passageText,
      existingNoteId: existingNoteId,
    );
  }

  Future<void> deleteNote(String id) {
    return _annotationService.deleteNote(id);
  }

  Future<String> verseTextForClipboard(
    int bookId,
    int chapter,
    int verseNumber,
  ) async {
    final reference = Reference(
      bookId: bookId,
      chapter: chapter,
      verse: verseNumber,
    );
    final verse = await _dbHelper.getRange(reference);
    final verseString = StringBuffer();
    for (final line in verse) {
      if (line.text == '\n') continue;
      verseString.write(line.text);
      verseString.write(' ');
    }
    verseString.write('($reference)');
    return verseString.toString();
  }

  static final RegExp _footnoteKeywordsRegex = _buildFootnoteKeywordsRegex();

  static RegExp _buildFootnoteKeywordsRegex() {
    const scriptureRef = r'(?:\d+:\d+(?:[–\-—]\d+)?|\d+(?:[–\-—]\d+)?\b(?!:))';
    final sortedBookNames = List<String>.from(validBookNames)
      ..sort((a, b) => b.length.compareTo(a.length));
    final patterns = [
      ...sortedBookNames.map((kw) => '\\b$kw $scriptureRef'),
      ...sourceTexts.keys.map((kw) => '\\b$kw\\b'),
      ...validExtraBiblicalTexts.keys,
    ].join('|');
    return RegExp('($patterns)');
  }

  RegExp footnoteKeywords() => _footnoteKeywordsRegex;

  // Returns the title and text body for a given tapped keyword.
  // If a cross reference, then show the source text.
  // If a source text abbreviation, then show the full name.
  // If extrabiblical text, then show the source text.
  Future<List<UsfmLine>?> lookupFootnoteDetails(String keyword) async {
    final reference = Reference.tryParse(keyword);
    if (reference != null) {
      final lines = await _dbHelper.getRange(reference);
      return normalizeLinesWithoutHeadings(lines);
    }

    if (sourceTexts.containsKey(keyword)) {
      final source = sourceTexts[keyword]!;
      final withNewLine = source.replaceAll('; ', '\n');
      return [
        UsfmLine(
          bookChapterVerse: 0,
          text: withNewLine,
          format: ParagraphFormat.m,
        ),
      ];
    }

    return _extrabiblicalContent(keyword);
  }

  List<UsfmLine>? _extrabiblicalContent(String keyword) {
    String? content;
    switch (keyword) {
      case 'Jasher 79:27':
        content = jasher7927;
      case 'Jasher 88:63':
        content = jasher8863;
      case 'Jasher 88:64':
        content = jasher8864;
      case '1 Esdras 8:32':
        content = esdras832;
      case '1 Esdras 8:36':
        content = esdras836;
      case '1 Enoch 1:9':
        content = enoch1;
      case '1 Enoch 13:1–11':
        content = enoch13;
      case '1 Enoch 20:1–4':
        content = enoch20;
      default:
        content = null;
    }
    if (content == null) return null;
    return [
      UsfmLine(bookChapterVerse: 0, text: content, format: ParagraphFormat.m),
    ];
  }
}
