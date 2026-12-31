import 'package:bsb/ui/playlists/widgets/playlist_note_editor_page.dart';
import 'package:bsb/ui/playlists/widgets/playlist_note_markdown_view.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<void> pumpEditor(
    WidgetTester tester, {
    String? initialTitle,
    String? initialText,
    bool isEditing = false,
    void Function(PlaylistNoteEditorResult?)? onResult,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                final result = await PlaylistNoteEditorPage.show(
                  context,
                  initialTitle: initialTitle,
                  initialText: initialText,
                  isEditing: isEditing,
                );
                onResult?.call(result);
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  TextField bodyTextField(WidgetTester tester) => tester
      .widgetList<TextField>(
        find.descendant(
          of: find.byType(PlaylistNoteEditorPage),
          matching: find.byType(TextField),
        ),
      )
      .last;

  TextEditingController bodyController(WidgetTester tester) =>
      bodyTextField(tester).controller!;

  testWidgets('toolbar formatting buttons mutate text and preserve selection', (
    tester,
  ) async {
    await pumpEditor(tester, initialText: 'hello world');
    final controller = bodyController(tester);

    Future<void> tapToolbarButton(String tooltip) async {
      final finder = find.byTooltip(tooltip);
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pump();
    }

    // Select 'hello'
    controller.selection = const TextSelection(baseOffset: 0, extentOffset: 5);
    await tapToolbarButton('Bold');
    expect(controller.text, '**hello** world');
    expect(
      controller.selection,
      const TextSelection(baseOffset: 2, extentOffset: 7),
    );

    // Italic wraps existing bold selection cleanly
    await tapToolbarButton('Italic');
    expect(controller.text, '***hello*** world');
    expect(
      controller.selection,
      const TextSelection(baseOffset: 3, extentOffset: 8),
    );

    // Toggle italic & bold off
    await tapToolbarButton('Italic');
    expect(controller.text, '**hello** world');
    await tapToolbarButton('Bold');
    expect(controller.text, 'hello world');
    expect(
      controller.selection,
      const TextSelection(baseOffset: 0, extentOffset: 5),
    );

    // Strikethrough
    await tapToolbarButton('Strikethrough');
    expect(controller.text, '~~hello~~ world');
    expect(
      controller.selection,
      const TextSelection(baseOffset: 2, extentOffset: 7),
    );
    await tapToolbarButton('Strikethrough');
    expect(controller.text, 'hello world');

    // Heading cycles # -> ## -> ### -> none
    controller.selection = const TextSelection.collapsed(offset: 5);
    await tapToolbarButton('Heading');
    expect(controller.text, '# hello world');
    expect(controller.selection, const TextSelection.collapsed(offset: 7));
    await tapToolbarButton('Heading');
    expect(controller.text, '## hello world');
    await tapToolbarButton('Heading');
    expect(controller.text, '### hello world');
    await tapToolbarButton('Heading');
    expect(controller.text, 'hello world');

    // Bulleted list
    await tapToolbarButton('Bulleted list');
    expect(controller.text, '- hello world');
    expect(controller.selection, const TextSelection.collapsed(offset: 7));

    // Numbered list replaces bullet
    await tapToolbarButton('Numbered list');
    expect(controller.text, '1. hello world');
    expect(controller.selection, const TextSelection.collapsed(offset: 8));
    await tapToolbarButton('Numbered list');
    expect(controller.text, 'hello world');

    // Quote
    await tapToolbarButton('Quote');
    expect(controller.text, '> hello world');
    expect(controller.selection, const TextSelection.collapsed(offset: 7));
    await tapToolbarButton('Quote');
    expect(controller.text, 'hello world');

    // Horizontal rule
    controller.selection = TextSelection.collapsed(
      offset: controller.text.length,
    );
    await tapToolbarButton('Horizontal rule');
    expect(controller.text, 'hello world\n\n---\n');
    expect(
      controller.selection,
      TextSelection.collapsed(offset: controller.text.length),
    );
  });

  testWidgets(
    'write and preview toggle renders PlaylistNoteMarkdownView without errors',
    (tester) async {
      await pumpEditor(tester);

      // Blank note preview shows empty state
      await tester.tap(find.byTooltip('Preview'));
      await tester.pumpAndSettle();
      expect(find.text('Nothing to preview yet'), findsOneWidget);
      expect(find.byTooltip('Edit'), findsOneWidget);

      // Toggle back to write mode and enter formatted markdown
      await tester.tap(find.byTooltip('Edit'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextField).first,
        'Study Title',
      );
      await tester.enterText(
        find.byType(TextField).last,
        '# Heading\n\n**Bold** and *italic* and ~~strike~~\n\n> Quote',
      );
      await tester.pump();

      await tester.tap(find.byTooltip('Preview'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(PlaylistNoteMarkdownView), findsOneWidget);
      expect(find.byType(MarkdownBody), findsOneWidget);
      expect(find.text('Study Title'), findsOneWidget);
      expect(find.text('Heading'), findsOneWidget);

      // Toggling back preserves text
      await tester.tap(find.byTooltip('Edit'));
      await tester.pumpAndSettle();
      expect(bodyController(tester).text, contains('# Heading'));
    },
  );

  testWidgets(
    'save is disabled when blank, close confirms discard when dirty, and delete confirms',
    (tester) async {
      PlaylistNoteEditorResult? captured;
      await pumpEditor(
        tester,
        initialTitle: 'Title',
        initialText: 'Initial body',
        isEditing: true,
        onResult: (r) => captured = r,
      );

      final saveFinder = find.widgetWithText(FilledButton, 'Save');
      expect(tester.widget<FilledButton>(saveFinder).onPressed, isNotNull);

      // Blank / whitespace disables save
      await tester.enterText(find.byType(TextField).last, '   \n\t ');
      await tester.pump();
      expect(tester.widget<FilledButton>(saveFinder).onPressed, isNull);

      // Dirty close prompts discard dialog -> Keep editing keeps page open
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);

      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(find.byType(PlaylistNoteEditorPage), findsOneWidget);

      // Discard closes page with null result
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(find.byType(PlaylistNoteEditorPage), findsNothing);
      expect(captured, isNull);

      // Delete confirmation returns isDeleted: true
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Delete note'));
      await tester.pumpAndSettle();
      expect(find.text('Delete Note'), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(find.byType(PlaylistNoteEditorPage), findsNothing);
      expect(captured, isNotNull);
      expect(captured!.isDeleted, isTrue);
    },
  );

  testWidgets('Ctrl+B and Cmd+B shortcuts toggle bold on selected body text', (
    tester,
  ) async {
    await pumpEditor(tester, initialText: 'grace');
    final controller = bodyController(tester);

    // Ensure body field has focus and select text
    await tester.tap(find.byType(TextField).last);
    await tester.pump();
    controller.selection = const TextSelection(baseOffset: 0, extentOffset: 5);

    // Ctrl+B wraps in bold
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(controller.text, '**grace**');

    // Cmd+B unwraps bold
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
    expect(controller.text, 'grace');
  });
}
