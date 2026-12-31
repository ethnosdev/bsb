import 'package:bsb/ui/playlists/widgets/markdown_format_helper.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

TextEditingValue _val(String text, int start, [int? end]) => TextEditingValue(
  text: text,
  selection: TextSelection(baseOffset: start, extentOffset: end ?? start),
);

void main() {
  group('MarkdownFormatHelper.toggleBold', () {
    test('inserts markers around collapsed caret', () {
      final result = MarkdownFormatHelper.toggleBold(_val('hello ', 6));
      expect(result.text, 'hello ****');
      expect(result.selection, const TextSelection.collapsed(offset: 8));
    });

    test('unwraps empty markers around collapsed caret', () {
      final result = MarkdownFormatHelper.toggleBold(_val('hello ****', 8));
      expect(result.text, 'hello ');
      expect(result.selection, const TextSelection.collapsed(offset: 6));
    });

    test('wraps non-empty selection and keeps inner text selected', () {
      final result = MarkdownFormatHelper.toggleBold(_val('hello world', 6, 11));
      expect(result.text, 'hello **world**');
      expect(result.selection, const TextSelection(baseOffset: 8, extentOffset: 13));
    });

    test('unwraps when selection includes markers', () {
      final result = MarkdownFormatHelper.toggleBold(
        _val('hello **world**', 6, 15),
      );
      expect(result.text, 'hello world');
      expect(result.selection, const TextSelection(baseOffset: 6, extentOffset: 11));
    });

    test('unwraps when markers sit immediately outside selection', () {
      final result = MarkdownFormatHelper.toggleBold(
        _val('hello **world**', 8, 13),
      );
      expect(result.text, 'hello world');
      expect(result.selection, const TextSelection(baseOffset: 6, extentOffset: 11));
    });

    test('handles invalid selection by appending at end of text', () {
      const value = TextEditingValue(text: 'hello');
      final result = MarkdownFormatHelper.toggleBold(value);
      expect(result.text, 'hello****');
      expect(result.selection, const TextSelection.collapsed(offset: 7));
    });

    test('handles reversed selection cleanly', () {
      const value = TextEditingValue(
        text: 'hello world',
        selection: TextSelection(baseOffset: 11, extentOffset: 6),
      );
      final result = MarkdownFormatHelper.toggleBold(value);
      expect(result.text, 'hello **world**');
      expect(result.selection, const TextSelection(baseOffset: 8, extentOffset: 13));
    });
  });

  group('MarkdownFormatHelper.toggleItalic', () {
    test('inserts and unwraps empty markers at collapsed caret', () {
      final wrapped = MarkdownFormatHelper.toggleItalic(_val('', 0));
      expect(wrapped.text, '**');
      expect(wrapped.selection, const TextSelection.collapsed(offset: 1));

      final unwrapped = MarkdownFormatHelper.toggleItalic(wrapped);
      expect(unwrapped.text, '');
      expect(unwrapped.selection, const TextSelection.collapsed(offset: 0));
    });

    test('wraps and unwraps selected text', () {
      final wrapped = MarkdownFormatHelper.toggleItalic(_val('word', 0, 4));
      expect(wrapped.text, '*word*');
      expect(wrapped.selection, const TextSelection(baseOffset: 1, extentOffset: 5));

      final unwrappedOuter = MarkdownFormatHelper.toggleItalic(wrapped);
      expect(unwrappedOuter.text, 'word');
      expect(unwrappedOuter.selection, const TextSelection(baseOffset: 0, extentOffset: 4));

      final unwrappedIncluded = MarkdownFormatHelper.toggleItalic(
        _val('*word*', 0, 6),
      );
      expect(unwrappedIncluded.text, 'word');
      expect(
        unwrappedIncluded.selection,
        const TextSelection(baseOffset: 0, extentOffset: 4),
      );
    });

    test('preserves bold when toggling italic on **bold**', () {
      final added = MarkdownFormatHelper.toggleItalic(_val('**bold**', 2, 6));
      expect(added.text, '***bold***');
      expect(added.selection, const TextSelection(baseOffset: 3, extentOffset: 7));

      final removed = MarkdownFormatHelper.toggleItalic(added);
      expect(removed.text, '**bold**');
      expect(removed.selection, const TextSelection(baseOffset: 2, extentOffset: 6));
    });

    test('round-trips italic when full **bold** markers are selected', () {
      final added = MarkdownFormatHelper.toggleItalic(_val('**bold**', 0, 8));
      expect(added.text, '***bold***');
      expect(added.selection, const TextSelection(baseOffset: 1, extentOffset: 9));

      final removed = MarkdownFormatHelper.toggleItalic(added);
      expect(removed.text, '**bold**');
      expect(removed.selection, const TextSelection(baseOffset: 0, extentOffset: 8));
    });

    test('unwraps italic from ***bold italic*** keeping bold', () {
      final result = MarkdownFormatHelper.toggleItalic(
        _val('***bold italic***', 0, 17),
      );
      expect(result.text, '**bold italic**');
      expect(result.selection, const TextSelection(baseOffset: 0, extentOffset: 15));
    });

    test('toggles italic inside empty bold markers **|**', () {
      final added = MarkdownFormatHelper.toggleItalic(_val('****', 2));
      expect(added.text, '******');
      expect(added.selection, const TextSelection.collapsed(offset: 3));

      final removed = MarkdownFormatHelper.toggleItalic(added);
      expect(removed.text, '****');
      expect(removed.selection, const TextSelection.collapsed(offset: 2));
    });

    test('bold then italic then bold preserves italic', () {
      final bold = MarkdownFormatHelper.toggleBold(_val('grace', 0, 5));
      expect(bold.text, '**grace**');
      final both = MarkdownFormatHelper.toggleItalic(bold);
      expect(both.text, '***grace***');
      final italicOnly = MarkdownFormatHelper.toggleBold(both);
      expect(italicOnly.text, '*grace*');
      expect(italicOnly.selection, const TextSelection(baseOffset: 1, extentOffset: 6));
    });
  });

  group('MarkdownFormatHelper.toggleStrikethrough', () {
    test('wraps and unwraps selection with ~~', () {
      final wrapped = MarkdownFormatHelper.toggleStrikethrough(
        _val('draft', 0, 5),
      );
      expect(wrapped.text, '~~draft~~');
      expect(wrapped.selection, const TextSelection(baseOffset: 2, extentOffset: 7));

      final unwrapped = MarkdownFormatHelper.toggleStrikethrough(wrapped);
      expect(unwrapped.text, 'draft');
      expect(unwrapped.selection, const TextSelection(baseOffset: 0, extentOffset: 5));
    });

    test('collapsed caret inserts and removes ~~~~', () {
      final inserted = MarkdownFormatHelper.toggleStrikethrough(_val('a', 1));
      expect(inserted.text, 'a~~~~');
      expect(inserted.selection, const TextSelection.collapsed(offset: 3));

      final removed = MarkdownFormatHelper.toggleStrikethrough(inserted);
      expect(removed.text, 'a');
      expect(removed.selection, const TextSelection.collapsed(offset: 1));
    });
  });

  group('MarkdownFormatHelper.cycleHeading', () {
    test('cycles single line # -> ## -> ### -> none', () {
      final h1 = MarkdownFormatHelper.cycleHeading(_val('Title', 3));
      expect(h1.text, '# Title');
      expect(h1.selection, const TextSelection.collapsed(offset: 5));

      final h2 = MarkdownFormatHelper.cycleHeading(h1);
      expect(h2.text, '## Title');
      expect(h2.selection, const TextSelection.collapsed(offset: 6));

      final h3 = MarkdownFormatHelper.cycleHeading(h2);
      expect(h3.text, '### Title');
      expect(h3.selection, const TextSelection.collapsed(offset: 7));

      final none = MarkdownFormatHelper.cycleHeading(h3);
      expect(none.text, 'Title');
      expect(none.selection, const TextSelection.collapsed(offset: 3));
    });

    test('cycles empty line cleanly', () {
      final h1 = MarkdownFormatHelper.cycleHeading(_val('', 0));
      expect(h1.text, '# ');
      expect(h1.selection, const TextSelection.collapsed(offset: 2));

      final none = MarkdownFormatHelper.cycleHeading(_val('### ', 4));
      expect(none.text, '');
      expect(none.selection, const TextSelection.collapsed(offset: 0));
    });

    test('cycles multi-line selection skipping blank lines', () {
      final result = MarkdownFormatHelper.cycleHeading(
        _val('One\n\nTwo', 0, 8),
      );
      expect(result.text, '# One\n\n# Two');
    });

    test('replaces conflicting list or quote prefix when adding heading', () {
      expect(
        MarkdownFormatHelper.cycleHeading(_val('- item', 6)).text,
        '# item',
      );
      expect(
        MarkdownFormatHelper.cycleHeading(_val('1. item', 7)).text,
        '# item',
      );
      expect(
        MarkdownFormatHelper.cycleHeading(_val('> quote', 7)).text,
        '# quote',
      );
    });
  });

  group('MarkdownFormatHelper lists and blockquotes', () {
    test('toggleBulletedList toggles on and off across multiple lines', () {
      final added = MarkdownFormatHelper.toggleBulletedList(
        _val('One\nTwo\n\nThree', 0, 14),
      );
      expect(added.text, '- One\n- Two\n\n- Three');

      final removed = MarkdownFormatHelper.toggleBulletedList(
        _val(added.text, 0, added.text.length),
      );
      expect(removed.text, 'One\nTwo\n\nThree');
    });

    test('toggleBulletedList switches from numbered list', () {
      final result = MarkdownFormatHelper.toggleBulletedList(
        _val('1. First\n2. Second', 0, 18),
      );
      expect(result.text, '- First\n- Second');
    });

    test('toggleBulletedList adds prefix on single blank line', () {
      final result = MarkdownFormatHelper.toggleBulletedList(_val('', 0));
      expect(result.text, '- ');
      expect(result.selection, const TextSelection.collapsed(offset: 2));
    });

    test('toggleBulletedList excludes trailing line when ending after newline', () {
      final result = MarkdownFormatHelper.toggleBulletedList(
        _val('One\nTwo', 0, 4),
      );
      expect(result.text, '- One\nTwo');
    });

    test('toggleNumberedList toggles sequential numbers on and off', () {
      final added = MarkdownFormatHelper.toggleNumberedList(
        _val('First\n\nSecond\nThird', 0, 19),
      );
      expect(added.text, '1. First\n\n2. Second\n3. Third');

      final removed = MarkdownFormatHelper.toggleNumberedList(
        _val(added.text, 0, added.text.length),
      );
      expect(removed.text, 'First\n\nSecond\nThird');
    });

    test('toggleNumberedList switches from bulleted list', () {
      final result = MarkdownFormatHelper.toggleNumberedList(
        _val('- Alpha\n- Beta', 0, 14),
      );
      expect(result.text, '1. Alpha\n2. Beta');
    });

    test('toggleBlockquote toggles > prefix on and off', () {
      final added = MarkdownFormatHelper.toggleBlockquote(
        _val('Line 1\nLine 2', 0, 13),
      );
      expect(added.text, '> Line 1\n> Line 2');

      final removed = MarkdownFormatHelper.toggleBlockquote(
        _val(added.text, 0, added.text.length),
      );
      expect(removed.text, 'Line 1\nLine 2');
    });

    test('toggleBlockquote adds prefix to lines missing it in mixed selection', () {
      final result = MarkdownFormatHelper.toggleBlockquote(
        _val('> Quoted\nPlain', 0, 14),
      );
      expect(result.text, '> Quoted\n> Plain');
    });
  });

  group('MarkdownFormatHelper.insertHorizontalRule', () {
    test('inserts --- in empty document', () {
      final result = MarkdownFormatHelper.insertHorizontalRule(_val('', 0));
      expect(result.text, '---\n');
      expect(result.selection, const TextSelection.collapsed(offset: 4));
    });

    test('adds blank line before --- after non-empty line to avoid Setext h2', () {
      final endOfLine = MarkdownFormatHelper.insertHorizontalRule(
        _val('Paragraph', 9),
      );
      expect(endOfLine.text, 'Paragraph\n\n---\n');
      expect(endOfLine.selection, const TextSelection.collapsed(offset: 15));

      final startOfNextLine = MarkdownFormatHelper.insertHorizontalRule(
        _val('Paragraph\n', 10),
      );
      expect(startOfNextLine.text, 'Paragraph\n\n---\n');
      expect(
        startOfNextLine.selection,
        const TextSelection.collapsed(offset: 15),
      );
    });

    test('does not double blank lines when previous line is already empty', () {
      final result = MarkdownFormatHelper.insertHorizontalRule(
        _val('Paragraph\n\n', 11),
      );
      expect(result.text, 'Paragraph\n\n---\n');
      expect(result.selection, const TextSelection.collapsed(offset: 15));
    });

    test('preserves trailing text on new line after rule', () {
      final result = MarkdownFormatHelper.insertHorizontalRule(
        _val('Above\n\nBelow', 7),
      );
      expect(result.text, 'Above\n\n---\nBelow');
      expect(result.selection, const TextSelection.collapsed(offset: 11));
    });
  });

  group('MarkdownFormatHelper.handleNewlineContinuation', () {
    test('continues non-empty bullet item', () {
      final oldValue = _val('- First', 7);
      final newValue = _val('- First\n', 8);
      final result = MarkdownFormatHelper.handleNewlineContinuation(
        oldValue,
        newValue,
      );
      expect(result?.text, '- First\n- ');
      expect(result?.selection, const TextSelection.collapsed(offset: 10));
    });

    test('continues non-empty numbered item with incremented number', () {
      final oldValue = _val('3. Third', 8);
      final newValue = _val('3. Third\n', 9);
      final result = MarkdownFormatHelper.handleNewlineContinuation(
        oldValue,
        newValue,
      );
      expect(result?.text, '3. Third\n4. ');
      expect(result?.selection, const TextSelection.collapsed(offset: 12));
    });

    test('continues non-empty blockquote line', () {
      final oldValue = _val('> Quote', 7);
      final newValue = _val('> Quote\n', 8);
      final result = MarkdownFormatHelper.handleNewlineContinuation(
        oldValue,
        newValue,
      );
      expect(result?.text, '> Quote\n> ');
      expect(result?.selection, const TextSelection.collapsed(offset: 10));
    });

    test('removes empty bullet, numbered, and quote prefixes on Enter', () {
      final bullet = MarkdownFormatHelper.handleNewlineContinuation(
        _val('- Item\n- ', 9),
        _val('- Item\n- \n', 10),
      );
      expect(bullet?.text, '- Item\n');
      expect(bullet?.selection, const TextSelection.collapsed(offset: 7));

      final numbered = MarkdownFormatHelper.handleNewlineContinuation(
        _val('1.   ', 5),
        _val('1.   \n', 6),
      );
      expect(numbered?.text, '');
      expect(numbered?.selection, const TextSelection.collapsed(offset: 0));

      final quote = MarkdownFormatHelper.handleNewlineContinuation(
        _val('> \nNext', 2),
        _val('> \n\nNext', 3),
      );
      expect(quote?.text, '\nNext');
      expect(quote?.selection, const TextSelection.collapsed(offset: 0));
    });

    test('returns null for normal lines or mid-line Enter', () {
      expect(
        MarkdownFormatHelper.handleNewlineContinuation(
          _val('Plain text', 10),
          _val('Plain text\n', 11),
        ),
        isNull,
      );
      expect(
        MarkdownFormatHelper.handleNewlineContinuation(
          _val('- Item text', 6),
          _val('- Item\n text', 7),
        ),
        isNull,
      );
    });
  });

  group('MarkdownFormatHelper.stripMarkdownToPlainText', () {
    test('strips block and inline syntax into clean prose', () {
      const markdown = '''
# Sermon Title

> A **bold** and *italic* ~~old~~ `quote`

- Bullet item
* Star item
+ Plus item
1. Numbered item

---
***
___

Read [John 3](https://example.com) and see ![Cross](https://example.com/cross.png).
''';
      expect(
        MarkdownFormatHelper.stripMarkdownToPlainText(markdown),
        'Sermon Title A bold and italic old quote Bullet item Star item '
        'Plus item Numbered item Read John 3 and see Cross.',
      );
    });

    test('preserves underscores inside words while stripping italic underscores', () {
      expect(
        MarkdownFormatHelper.stripMarkdownToPlainText(
          'Use foo_bar and _emphasis_ with __strong__ and ***both***',
        ),
        'Use foo_bar and emphasis with strong and both',
      );
    });

    test('returns empty string for empty or rule-only input', () {
      expect(MarkdownFormatHelper.stripMarkdownToPlainText(''), '');
      expect(MarkdownFormatHelper.stripMarkdownToPlainText('  \n---\n  '), '');
    });
  });
}
