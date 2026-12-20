import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/infrastructure/reference.dart';
import 'package:bsb/infrastructure/verse_element.dart';
import 'package:bsb/ui/hebrew_greek/widgets/lexicon_markdown_view.dart';
import 'package:bsb/ui/hebrew_greek/widgets/word_details_card.dart';
import 'package:database_builder/database_builder.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeDbHelper implements DatabaseHelper {
  @override
  Future<String?> getVerseText(int reference) async => 'In the beginning';

  @override
  Future<List<VerseElement>> getOriginalLanguageData(
    Reference reference,
  ) async => const [];

  @override
  Future<String?> getLexiconContent(Language language, int strongsNumber) async =>
      null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  String? copiedText;

  setUp(() {
    copiedText = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        final args = call.arguments as Map<dynamic, dynamic>;
        copiedText = args['text'] as String?;
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      testWidgets(
        'Long press in LexiconMarkdownView shows Copy menu without errors ($platform, $brightness)',
        (tester) async {
          final word = OriginalWord(
            id: 1,
            originalId: 1,
            language: Language.greek,
            word: 'λόγος',
            transliteration: 'logos',
            englishGloss: 'word',
            strongsNumber: 3056,
            partOfSpeech: 'N-NMS',
          );
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(platform: platform, brightness: brightness),
              home: Scaffold(
                body: SingleChildScrollView(
                  child: WordDetailsCard(
                    word: word,
                    baseTextSize: 16.0,
                    isLoadingLexicon: false,
                    lexiconContent: 'Hello world lexicon entry for testing.',
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final textFinder = find.text(
            'Hello world lexicon entry for testing.',
          );
          expect(textFinder, findsOneWidget);

          final rect = tester.getRect(textFinder);
          await tester.longPressAt(Offset(rect.left + 20, rect.center.dy));
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(find.byType(AdaptiveTextSelectionToolbar), findsOneWidget);
          final copyFinder = find.text('Copy');
          expect(copyFinder, findsOneWidget);

          await tester.tap(copyFinder);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(copiedText, isNotNull);
          expect(copiedText, isNotEmpty);
        },
      );
    }
  }

  testWidgets('Markdown links remain tappable inside SelectionArea', (
    tester,
  ) async {
    final fakeDb = _FakeDbHelper();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: LexiconMarkdownView(
              content: 'See [Gen 1:1](ref:Gen.1.1) for details.',
              baseTextSize: 16.0,
              defaultLanguage: Language.hebrew,
              dbHelper: fakeDb,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final linkTextFinder = find.textContaining('Gen 1:1');
    expect(linkTextFinder, findsOneWidget);

    // Tap near the center where the link "Gen 1:1" is rendered.
    final rect = tester.getRect(linkTextFinder);
    await tester.tapAt(Offset(rect.left + 55, rect.center.dy));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Genesis 1:1'), findsOneWidget);
  });
}
