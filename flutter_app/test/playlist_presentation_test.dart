import 'package:bsb/app_state.dart';
import 'package:bsb/infrastructure/annotation_database.dart';
import 'package:bsb/infrastructure/annotation_models.dart';
import 'package:bsb/infrastructure/annotation_service.dart';
import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/infrastructure/playlist_models.dart';
import 'package:bsb/infrastructure/playlist_service.dart';
import 'package:bsb/infrastructure/reference.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/ui/playlists/playlist_editor_page.dart';
import 'package:bsb/ui/playlists/playlist_presentation_page.dart';
import 'package:bsb/ui/settings/user_settings.dart';
import 'package:bsb/ui/text/note_viewer_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scripture/scripture.dart';
import 'package:scripture/usfm.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakePlaylistDbHelper implements AnnotationDatabaseHelper {
  final List<Playlist> _playlists = [];
  final List<Highlight> highlights = [];
  final List<Note> notes = [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<List<Highlight>> getHighlightsForChapter(
    int bookId,
    int chapter,
  ) async => highlights
      .where((h) => h.bookId == bookId && h.chapter == chapter)
      .toList();

  @override
  Future<void> insertHighlight(Highlight highlight) async {
    highlights.removeWhere((h) => h.id == highlight.id);
    highlights.add(highlight);
  }

  @override
  Future<void> updateHighlight(Highlight highlight) async {
    final idx = highlights.indexWhere((h) => h.id == highlight.id);
    if (idx != -1) highlights[idx] = highlight;
  }

  @override
  Future<void> deleteHighlight(String id) async {
    highlights.removeWhere((h) => h.id == id);
  }

  @override
  Future<List<Note>> getNotesForChapter(int bookId, int chapter) async =>
      notes.where((n) => n.bookId == bookId && n.chapter == chapter).toList();

  @override
  Future<Note?> getNoteById(String id) async {
    try {
      return notes.firstWhere((n) => n.id == id);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> insertNote(Note note) async {
    notes.removeWhere((n) => n.id == note.id);
    notes.add(note);
  }

  @override
  Future<void> updateNote(Note note) async {
    final idx = notes.indexWhere((n) => n.id == note.id);
    if (idx != -1) notes[idx] = note;
  }

  @override
  Future<void> deleteNote(String id) async {
    notes.removeWhere((n) => n.id == id);
  }

  @override
  Future<List<Playlist>> getAllPlaylists() async {
    final list = List<Playlist>.from(_playlists);
    list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list;
  }

  @override
  Future<Playlist?> getPlaylistById(String id) async {
    try {
      return _playlists.firstWhere((p) => p.id == id);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> savePlaylist(Playlist playlist) async {
    _playlists.removeWhere((p) => p.id == playlist.id);
    _playlists.add(playlist);
  }

  @override
  Future<void> updatePlaylistMetadata(Playlist playlist) async {
    final index = _playlists.indexWhere((p) => p.id == playlist.id);
    if (index != -1) {
      _playlists[index] = _playlists[index].copyWith(
        title: playlist.title,
        updatedAt: playlist.updatedAt,
      );
    } else {
      _playlists.add(playlist);
    }
  }

  @override
  Future<void> deletePlaylist(String id) async {
    _playlists.removeWhere((p) => p.id == id);
  }

  @override
  Future<void> batchInsertPlaylists(List<Playlist> playlists) async {
    for (final p in playlists) {
      await savePlaylist(p);
    }
  }

  @override
  Future<void> clearAllPlaylists() async {
    _playlists.clear();
  }
}

class FakeDatabaseHelper implements DatabaseHelper {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  void setUseBritishSpelling(bool value) {}

  @override
  Future<List<UsfmLine>> getRange(Reference reference) async => [
    UsfmLine(
      bookChapterVerse: reference.packedVerse,
      text: 'For God so loved the world that He gave His one and only Son.',
      format: ParagraphFormat.p,
    ),
  ];
}

void main() {
  late FakePlaylistDbHelper fakePlaylistDb;
  late PlaylistService playlistService;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await getIt.reset();
    final userSettings = UserSettings();
    await userSettings.init();
    getIt.registerSingleton<UserSettings>(userSettings);
    getIt.registerSingleton<DatabaseHelper>(FakeDatabaseHelper());
    fakePlaylistDb = FakePlaylistDbHelper();
    playlistService = PlaylistService(dbHelper: fakePlaylistDb);
    getIt.registerSingleton<PlaylistService>(playlistService);
  });

  tearDown(() async {
    await getIt.reset();
  });

  testWidgets(
    'PlaylistPresentationPage renders passages and notes in continuous scroll',
    (tester) async {
      final playlist = Playlist(
        id: 'p-pres',
        title: 'Romans & John Study',
        items: [
          PlaylistItem.reference(
            id: 'item-1',
            reference: Reference(bookId: 43, chapter: 3, verse: 16),
            orderIndex: 0,
          ),
          PlaylistItem.note(
            id: 'item-2',
            text: 'What does everlasting life mean here?',
            orderIndex: 1,
          ),
          PlaylistItem.note(
            id: 'item-3',
            noteTitle: 'Study Question',
            text: 'How should we apply this verse?',
            orderIndex: 2,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(home: PlaylistPresentationPage(playlist: playlist)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Romans & John Study'), findsOneWidget);
      expect(find.text('John 3:16'), findsOneWidget);
      expect(
        find.text('What does everlasting life mean here?'),
        findsOneWidget,
      );
      expect(find.text('Study Question'), findsOneWidget);
      expect(find.byType(UsfmWidget), findsOneWidget);

      // Verify Passage title is bold and matches scripture section heading style
      final passageTitleText = tester.widget<Text>(find.text('John 3:16'));
      expect(passageTitleText.textAlign, equals(TextAlign.left));
      expect(passageTitleText.style?.fontSize, equals(20.0));
      expect(passageTitleText.style?.fontWeight, equals(FontWeight.bold));

      // Note without a title does not display any title
      expect(find.text('Note'), findsNothing);

      // Note with title is rendered with bold and matches scripture section heading size and uses primary color
      final noteTitleText = tester.widget<Text>(find.text('Study Question'));
      expect(noteTitleText.textAlign, equals(TextAlign.left));
      expect(noteTitleText.style?.fontSize, equals(20.0));
      expect(noteTitleText.style?.fontWeight, equals(FontWeight.bold));
      expect(
        noteTitleText.style?.color,
        equals(
          Theme.of(tester.element(find.byType(PlaylistPresentationPage)))
              .colorScheme
              .primary,
        ),
      );

      // Note body text uses primary color
      final markdown = tester.widget<MarkdownBody>(
        find.byType(MarkdownBody).first,
      );
      expect(
        markdown.styleSheet?.p?.color,
        equals(
          Theme.of(tester.element(find.byType(PlaylistPresentationPage)))
              .colorScheme
              .primary,
        ),
      );

      // Record initial top position of the passage title on screen
      final initialTop = tester.getTopLeft(find.text('John 3:16')).dy;

      // Test that fullscreen action button is replaced with edit button
      expect(find.byIcon(Icons.fullscreen), findsNothing);
      expect(find.byIcon(Icons.edit_outlined), findsOneWidget);

      // Test fullscreen toggle via tapping text
      await tester.tap(find.byType(UsfmWidget));
      await tester.pumpAndSettle();

      bool isDistractionFree() {
        final ignorePointer = tester.widget<IgnorePointer>(
          find
              .ancestor(
                of: find.byType(AppBar),
                matching: find.byType(IgnorePointer),
              )
              .first,
        );
        return ignorePointer.ignoring;
      }

      expect(isDistractionFree(), isTrue);
      // Verify text does not jump when going into fullscreen mode
      final fullscreenTop = tester.getTopLeft(find.text('John 3:16')).dy;
      expect(fullscreenTop, equals(initialTop));

      // Tap whitespace on screen to exit distraction free
      await tester.tap(find.byType(GestureDetector).first);
      await tester.pumpAndSettle();
      expect(isDistractionFree(), isFalse);
      // Verify text position remains identical after exiting fullscreen mode
      expect(tester.getTopLeft(find.text('John 3:16')).dy, equals(initialTop));

      // Tap on scripture passage to enter full screen mode
      await tester.tap(find.byType(UsfmWidget));
      await tester.pumpAndSettle();
      expect(isDistractionFree(), isTrue);
      expect(tester.getTopLeft(find.text('John 3:16')).dy, equals(initialTop));

      // Tap on note to exit full screen mode
      await tester.tap(find.text('What does everlasting life mean here?'));
      await tester.pumpAndSettle();
      expect(isDistractionFree(), isFalse);
      expect(tester.getTopLeft(find.text('John 3:16')).dy, equals(initialTop));

      // Tap on note to enter full screen mode
      await tester.tap(find.text('What does everlasting life mean here?'));
      await tester.pumpAndSettle();
      expect(isDistractionFree(), isTrue);
      expect(tester.getTopLeft(find.text('John 3:16')).dy, equals(initialTop));

      // Tap on passage header to exit full screen mode
      await tester.tap(find.text('John 3:16'));
      await tester.pumpAndSettle();
      expect(isDistractionFree(), isFalse);
      expect(tester.getTopLeft(find.text('John 3:16')).dy, equals(initialTop));
    },
  );

  testWidgets(
    'Tapping edit button navigates to PlaylistEditorPage and updates presentation on return',
    (tester) async {
      final playlist = Playlist(
        id: 'p-edit-test',
        title: 'Original Title',
        items: [
          PlaylistItem.reference(
            id: 'item-1',
            reference: Reference(bookId: 43, chapter: 3, verse: 16),
            orderIndex: 0,
          ),
        ],
      );
      await fakePlaylistDb.savePlaylist(playlist);

      await tester.pumpWidget(
        MaterialApp(home: PlaylistPresentationPage(playlist: playlist)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Original Title'), findsOneWidget);
      expect(find.byIcon(Icons.edit_outlined), findsOneWidget);

      // Tap the edit button
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await tester.pumpAndSettle();

      // Verify PlaylistEditorPage is open
      expect(find.byType(PlaylistEditorPage), findsOneWidget);
      expect(find.text('Edit Playlist'), findsOneWidget);

      // Edit the title
      await tester.enterText(find.byType(TextField), 'Updated Title');
      await tester.pumpAndSettle();

      // Tap back button to return to PlaylistPresentationPage
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      // Verify we are back on PlaylistPresentationPage and title has updated
      expect(find.byType(PlaylistEditorPage), findsNothing);
      expect(find.byType(PlaylistPresentationPage), findsOneWidget);
      expect(find.text('Updated Title'), findsOneWidget);
    },
  );

  test('stripFootnotesFromLines removes inline footnote markers and paragraph format r lines', () {
    final rawLines = [
      UsfmLine(
        bookChapterVerse: 43003016,
        text: 'For God so loved the world that He gave His one and only\\f + \\fr 3:16 \\ft Or unique\\f* Son,',
        format: ParagraphFormat.p,
      ),
      UsfmLine(
        bookChapterVerse: 43003016,
        text: 'Attached\\f + \\ft note\\f*withoutspace',
        format: ParagraphFormat.p,
      ),
      UsfmLine(
        bookChapterVerse: 43003016,
        text: 'Trailing\\f + \\ft note\\f*.',
        format: ParagraphFormat.p,
      ),
      UsfmLine(
        bookChapterVerse: 43003016,
        text: 'Parallel passage\\f + \\ft ref\\f*',
        format: ParagraphFormat.r,
      ),
    ];

    final stripped = stripFootnotesFromLines(rawLines);
    expect(stripped.length, 3);
    expect(
      stripped[0].text,
      'For God so loved the world that He gave His one and only Son,',
    );
    expect(stripped[1].text, 'Attached withoutspace');
    expect(stripped[2].text, 'Trailing.');
  });

  testWidgets(
    'PlaylistPresentationPage does not render footnote markers when presenting',
    (tester) async {
      final fakeDb = FakeDatabaseHelperWithFootnotes();
      await getIt.reset();
      final userSettings = UserSettings();
      await userSettings.init();
      getIt.registerSingleton<UserSettings>(userSettings);
      getIt.registerSingleton<DatabaseHelper>(fakeDb);

      final playlist = Playlist(
        id: 'p-fn',
        title: 'Passage with Footnotes',
        items: [
          PlaylistItem.reference(
            id: 'item-fn',
            reference: Reference(bookId: 43, chapter: 3, verse: 16),
            orderIndex: 0,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(home: PlaylistPresentationPage(playlist: playlist)),
      );
      await tester.pumpAndSettle();

      expect(find.byType(UsfmWidget), findsOneWidget);
      // Assert no FootnoteWidget is rendered
      expect(find.byType(FootnoteWidget), findsNothing);
      expect(find.text('*'), findsNothing);
    },
  );

  testWidgets(
    'PlaylistPresentationPage trims words and suppresses verse number when start is trimmed',
    (tester) async {
      final playlist = Playlist(
        id: 'p-trim',
        title: 'Trimmed Presentation',
        items: [
          PlaylistItem.reference(
            id: 'item-trim',
            reference: Reference(bookId: 43, chapter: 3, verse: 16),
            // Trim starting at word 1 ("God"), omitting word 0 ("For")
            startWordId: 43003016001,
            orderIndex: 0,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(home: PlaylistPresentationPage(playlist: playlist)),
      );
      await tester.pumpAndSettle();

      expect(find.byType(UsfmWidget), findsOneWidget);
      // "For" was trimmed away
      expect(
        find.byWidgetPredicate((w) => w is WordWidget && w.text == 'For'),
        findsNothing,
      );
      // "God" is present
      expect(
        find.byWidgetPredicate((w) => w is WordWidget && w.text == 'God'),
        findsOneWidget,
      );
      // Verse number is suppressed because the first word of the verse was trimmed
      expect(find.byType(VerseNumberWidget), findsNothing);
    },
  );

  testWidgets(
    'PlaylistPresentationPage shows Playlist not found for nonexistent playlistId',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: PlaylistPresentationPage(playlistId: 'nonexistent'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Playlist not found'), findsOneWidget);
    },
  );

  testWidgets(
    'PlaylistPresentationPage transitions to Playlist not found when active playlist is deleted',
    (tester) async {
      final playlist = Playlist(
        id: 'p-live-delete',
        title: 'Soon Deleted',
        items: [
          PlaylistItem.note(id: 'n1', text: 'Temporary note', orderIndex: 0),
        ],
      );
      await fakePlaylistDb.savePlaylist(playlist);

      await tester.pumpWidget(
        MaterialApp(home: PlaylistPresentationPage(playlist: playlist)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Soon Deleted'), findsOneWidget);

      await playlistService.deletePlaylist('p-live-delete');
      await tester.pumpAndSettle();

      expect(find.text('Playlist not found'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    },
  );

  testWidgets(
    'PlaylistPresentationPage blocks remote markdown images and shows alt label',
    (tester) async {
      final playlist = Playlist(
        id: 'p-md-img',
        title: 'Image Block Test',
        items: [
          PlaylistItem.note(
            id: 'n-img',
            text: 'Before ![Alt label](https://evil.example/track.png) After',
            orderIndex: 0,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(home: PlaylistPresentationPage(playlist: playlist)),
      );
      await tester.pumpAndSettle();

      expect(find.byType(Image), findsNothing);
      expect(find.text('Alt label'), findsOneWidget);
    },
  );

  testWidgets(
    'PlaylistPresentationPage renders main-text highlights and note markers and toggles visibility',
    (tester) async {
      final appState = AppState();
      await appState.init();
      getIt.registerSingleton<AppState>(appState);

      final annotationService = AnnotationService(dbHelper: fakePlaylistDb);
      getIt.registerSingleton<AnnotationService>(annotationService);

      await annotationService.addHighlight(
        bookId: 43,
        chapter: 3,
        startWordId: 43003016001, // "God"
        endWordId: 43003016004, // "world"
        color: HighlightColor.yellow,
      );
      await annotationService.saveNote(
        bookId: 43,
        chapter: 3,
        startWordId: 43003016001,
        endWordId: 43003016004,
        content: 'Key gospel verse',
        passageText: 'God so loved the world',
      );

      final playlist = Playlist(
        id: 'p-ann',
        title: 'Annotated Study',
        items: [
          PlaylistItem.reference(
            id: 'item-1',
            reference: Reference(bookId: 43, chapter: 3, verse: 16),
            orderIndex: 0,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(home: PlaylistPresentationPage(playlist: playlist)),
      );
      await tester.pumpAndSettle();

      var usfm = tester.widget<UsfmWidget>(find.byType(UsfmWidget));
      expect(usfm.highlights.length, 1);
      expect(usfm.highlights.single.startId, 43003016001);
      expect(usfm.highlights.single.endId, 43003016004);
      expect(usfm.noteMarkers.length, 1);
      expect(usfm.noteMarkers.single.wordId, 43003016004);
      expect(find.byType(NoteMarkerWidget), findsOneWidget);

      // Tap note marker to open NoteViewerSheet
      await tester.tap(find.byType(NoteMarkerWidget));
      await tester.pumpAndSettle();
      expect(find.byType(NoteViewerSheet), findsOneWidget);
      expect(find.text('Key gospel verse'), findsOneWidget);

      // Close NoteViewerSheet
      Navigator.of(tester.element(find.byType(NoteViewerSheet))).pop();
      await tester.pumpAndSettle();

      // Tap quick visibility toggle in AppBar to hide highlights & notes
      await tester.tap(find.byTooltip('Hide highlights & notes'));
      await tester.pumpAndSettle();

      expect(appState.showHighlightsInPlaylists, isFalse);
      usfm = tester.widget<UsfmWidget>(find.byType(UsfmWidget));
      expect(usfm.highlights, isEmpty);
      expect(usfm.noteMarkers, isEmpty);
      expect(find.byType(NoteMarkerWidget), findsNothing);

      // Tap again to show highlights & notes
      await tester.tap(find.byTooltip('Show highlights & notes'));
      await tester.pumpAndSettle();

      expect(appState.showHighlightsInPlaylists, isTrue);
      usfm = tester.widget<UsfmWidget>(find.byType(UsfmWidget));
      expect(usfm.highlights.length, 1);
      expect(usfm.noteMarkers.length, 1);
    },
  );

  testWidgets(
    'PlaylistPresentationPage renders highlights on single-verse mid-verse trimmed passage',
    (tester) async {
      final annotationService = AnnotationService(dbHelper: fakePlaylistDb);
      getIt.registerSingleton<AnnotationService>(annotationService);

      // Highlight "loved the world" (indices 3..5 in "For God so loved the world...")
      await annotationService.addHighlight(
        bookId: 43,
        chapter: 3,
        startWordId: 43003016003,
        endWordId: 43003016005,
        color: HighlightColor.green,
      );

      final playlist = Playlist(
        id: 'p-trim-hl',
        title: 'Trimmed Highlight',
        items: [
          PlaylistItem.reference(
            id: 'item-trim',
            reference: Reference(bookId: 43, chapter: 3, verse: 16),
            // Trim starting at word 1 ("God")
            startWordId: 43003016001,
            orderIndex: 0,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(home: PlaylistPresentationPage(playlist: playlist)),
      );
      await tester.pumpAndSettle();

      // Verse number is still suppressed
      expect(find.byType(VerseNumberWidget), findsNothing);
      // Highlight is shifted by -1 to match rendered word IDs (2..4)
      final usfm = tester.widget<UsfmWidget>(find.byType(UsfmWidget));
      expect(usfm.highlights.length, 1);
      expect(usfm.highlights.single.startId, 43003016002);
      expect(usfm.highlights.single.endId, 43003016004);
    },
  );

  testWidgets(
    'PlaylistPresentationPage reacts to AnnotationService changes and defers while inactive',
    (tester) async {
      final annotationService = AnnotationService(dbHelper: fakePlaylistDb);
      getIt.registerSingleton<AnnotationService>(annotationService);

      final playlist = Playlist(
        id: 'p-reactive',
        title: 'Reactive Test',
        items: [
          PlaylistItem.reference(
            id: 'item-1',
            reference: Reference(bookId: 43, chapter: 3, verse: 16),
            orderIndex: 0,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: PlaylistPresentationPage(playlist: playlist, isTabActive: true),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<UsfmWidget>(find.byType(UsfmWidget)).highlights,
        isEmpty,
      );

      // Live update while active
      await annotationService.addHighlight(
        bookId: 43,
        chapter: 3,
        startWordId: 43003016000,
        endWordId: 43003016002,
        color: HighlightColor.blue,
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<UsfmWidget>(find.byType(UsfmWidget)).highlights.length,
        1,
      );

      // Switch tab inactive, add another highlight, verify it loads upon reactivation
      await tester.pumpWidget(
        MaterialApp(
          home: PlaylistPresentationPage(
            playlist: playlist,
            isTabActive: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await annotationService.addHighlight(
        bookId: 43,
        chapter: 3,
        startWordId: 43003016005,
        endWordId: 43003016007,
        color: HighlightColor.pink,
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<UsfmWidget>(find.byType(UsfmWidget)).highlights.length,
        1,
      );

      // Reactivate tab -> deferred reload kicks in
      await tester.pumpWidget(
        MaterialApp(
          home: PlaylistPresentationPage(playlist: playlist, isTabActive: true),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<UsfmWidget>(find.byType(UsfmWidget)).highlights.length,
        2,
      );
    },
  );
}

class FakeDatabaseHelperWithFootnotes implements DatabaseHelper {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<List<UsfmLine>> getRange(Reference reference) async => [
    UsfmLine(
      bookChapterVerse: reference.packedVerse,
      text: 'For God so loved the world that He gave His one and only\\f + \\fr 3:16 \\ft Or unique\\f* Son.',
      format: ParagraphFormat.p,
    ),
  ];
}
