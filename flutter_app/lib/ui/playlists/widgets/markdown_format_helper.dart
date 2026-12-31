import 'dart:math' as math;

import 'package:flutter/services.dart';

/// Pure, stateless helpers for editing Markdown in a text field and stripping
/// Markdown syntax for compact plain-text previews.
class MarkdownFormatHelper {
  const MarkdownFormatHelper._();

  static final RegExp _headingPrefix = RegExp(r'^(#{1,6})\s+');
  static final RegExp _bulletPrefix = RegExp(r'^[-*+]\s+');
  static final RegExp _numberedPrefix = RegExp(r'^\d+\.\s+');
  static final RegExp _blockquotePrefix = RegExp(r'^>\s?');
  static final RegExp _conflictingBlockPrefix = RegExp(
    r'^(?:>\s?|[-*+]\s+|\d+\.\s+)',
  );

  static final RegExp _newlineBulletLine = RegExp(r'^(\s*)([-*+])\s+(.*)$');
  static final RegExp _newlineNumberedLine = RegExp(r'^(\s*)(\d+)\.\s+(.*)$');
  static final RegExp _newlineBlockquoteLine = RegExp(r'^(\s*)>(?:\s+(.*))?$');

  static final RegExp _horizontalRuleLine = RegExp(
    r'^\s*(?:(?:-\s*){3,}|(?:\*\s*){3,}|(?:_\s*){3,})$',
  );
  static final RegExp _leadingBlockquoteMarkers = RegExp(r'^(?:\s*>\s?)+');
  static final RegExp _leadingHeadingMarker = RegExp(r'^\s*#{1,6}\s+');
  static final RegExp _trailingHeadingMarker = RegExp(r'\s+#+\s*$');
  static final RegExp _leadingUnorderedMarker = RegExp(r'^\s*[-*+]\s+');
  static final RegExp _leadingOrderedMarker = RegExp(r'^\s*\d+\.\s+');

  static final RegExp _imagePattern = RegExp(r'!\[([^\]]*)\]\([^)]*\)');
  static final RegExp _linkPattern = RegExp(r'\[([^\]]+)\]\([^)]*\)');
  static final RegExp _boldItalicAsterisk = RegExp(r'\*\*\*(.+?)\*\*\*');
  static final RegExp _boldItalicUnderscore = RegExp(r'___(.+?)___');
  static final RegExp _boldAsterisk = RegExp(r'\*\*(.+?)\*\*');
  static final RegExp _boldUnderscore = RegExp(r'__(.+?)__');
  static final RegExp _strikethroughPattern = RegExp(r'~~(.+?)~~');
  static final RegExp _inlineCodePattern = RegExp(r'`([^`]+)`');
  static final RegExp _italicAsterisk = RegExp(r'\*([^*\n]+?)\*');
  static final RegExp _italicUnderscore = RegExp(
    r'(?<!\w)_([^_\n]+?)_(?!\w)',
  );
  static final RegExp _whitespaceRun = RegExp(r'\s+');

  /// Toggles `**bold**` formatting around the selection or caret.
  static TextEditingValue toggleBold(TextEditingValue value) =>
      _toggleInlineMarker(value, '**');

  /// Toggles `*italic*` formatting while preserving any surrounding `**bold**`
  /// markers (so `***bold italic***` toggles cleanly to and from `**bold**`).
  static TextEditingValue toggleItalic(TextEditingValue value) {
    final text = value.text;
    final sel = _normalizeSelection(value);
    final start = sel.start;
    final end = sel.end;

    final outerLeft = _countStarsBefore(text, start);
    final outerRight = _countStarsAfter(text, end);

    if (start == end) {
      final shared = math.min(outerLeft, outerRight);
      if (shared.isOdd) {
        final newText = text.replaceRange(start - 1, end + 1, '');
        return _editingValue(newText, start - 1, start - 1);
      }
      final newText = text.replaceRange(start, end, '**');
      return _editingValue(newText, start + 1, start + 1);
    }

    final selected = text.substring(start, end);
    final innerLeft = _countLeadingStars(selected);
    final innerRight = _countTrailingStars(selected);

    if (innerLeft < selected.length) {
      if (math.min(outerLeft, outerRight).isOdd) {
        final newText =
            text.substring(0, start - 1) +
            selected +
            text.substring(end + 1);
        return _editingValue(newText, start - 1, end - 1);
      }
      if (math.min(innerLeft, innerRight).isOdd) {
        final unwrapped = selected.substring(1, selected.length - 1);
        final newText = text.replaceRange(start, end, unwrapped);
        return _editingValue(newText, start, end - 2);
      }
    } else if (math.min(outerLeft, outerRight).isOdd) {
      final newText =
          text.substring(0, start - 1) + selected + text.substring(end + 1);
      return _editingValue(newText, start - 1, end - 1);
    }

    final newText = text.replaceRange(start, end, '*$selected*');
    return _editingValue(newText, start + 1, end + 1);
  }

  /// Toggles `~~strikethrough~~` formatting around the selection or caret.
  static TextEditingValue toggleStrikethrough(TextEditingValue value) =>
      _toggleInlineMarker(value, '~~');

  /// Cycles the active line(s) through `# ` -> `## ` -> `### ` -> none.
  static TextEditingValue cycleHeading(TextEditingValue value) {
    final text = value.text;
    final sel = _normalizeSelection(value);
    final (rangeStart, rangeEnd) = _selectedLineRange(
      text,
      sel.start,
      sel.end,
    );
    final lines = text.substring(rangeStart, rangeEnd).split('\n');
    final targets = _targetLineIndices(lines);

    final firstMatch = _headingPrefix.firstMatch(lines[targets.first]);
    final currentLevel = firstMatch?.group(1)?.length ?? 0;
    final nextLevel = currentLevel == 0
        ? 1
        : (currentLevel < 3 ? currentLevel + 1 : 0);
    final nextPrefix = nextLevel == 0 ? '' : '${'#' * nextLevel} ';

    return _applyLineEdits(
      value: value,
      sel: sel,
      rangeStart: rangeStart,
      rangeEnd: rangeEnd,
      lines: lines,
      transform: (index, line) {
        if (!targets.contains(index)) return (0, '', line);
        final headingMatch = _headingPrefix.firstMatch(line);
        if (nextLevel == 0) {
          final oldLen = headingMatch?.end ?? 0;
          return (oldLen, '', line.substring(oldLen));
        }
        if (headingMatch != null) {
          final oldLen = headingMatch.end;
          return (oldLen, nextPrefix, '$nextPrefix${line.substring(oldLen)}');
        }
        final conflictMatch = _conflictingBlockPrefix.firstMatch(line);
        final oldLen = conflictMatch?.end ?? 0;
        return (oldLen, nextPrefix, '$nextPrefix${line.substring(oldLen)}');
      },
    );
  }

  /// Toggles `- ` bullet prefixes across touched lines, replacing `1. ` when
  /// switching from a numbered list.
  static TextEditingValue toggleBulletedList(TextEditingValue value) {
    final text = value.text;
    final sel = _normalizeSelection(value);
    final (rangeStart, rangeEnd) = _selectedLineRange(
      text,
      sel.start,
      sel.end,
    );
    final lines = text.substring(rangeStart, rangeEnd).split('\n');
    final targets = _targetLineIndices(lines);
    final allBulleted = targets.every((i) => _bulletPrefix.hasMatch(lines[i]));

    return _applyLineEdits(
      value: value,
      sel: sel,
      rangeStart: rangeStart,
      rangeEnd: rangeEnd,
      lines: lines,
      transform: (index, line) {
        if (!targets.contains(index)) return (0, '', line);
        final bulletMatch = _bulletPrefix.firstMatch(line);
        if (allBulleted) {
          final oldLen = bulletMatch?.end ?? 0;
          return (oldLen, '', line.substring(oldLen));
        }
        if (bulletMatch != null) {
          return (0, '', line);
        }
        final numberedMatch = _numberedPrefix.firstMatch(line);
        final oldLen = numberedMatch?.end ?? 0;
        const prefix = '- ';
        return (oldLen, prefix, '$prefix${line.substring(oldLen)}');
      },
    );
  }

  /// Toggles sequential `1. `, `2. `, ... prefixes across touched lines,
  /// replacing `- ` when switching from a bulleted list.
  static TextEditingValue toggleNumberedList(TextEditingValue value) {
    final text = value.text;
    final sel = _normalizeSelection(value);
    final (rangeStart, rangeEnd) = _selectedLineRange(
      text,
      sel.start,
      sel.end,
    );
    final lines = text.substring(rangeStart, rangeEnd).split('\n');
    final targets = _targetLineIndices(lines);
    final allNumbered = targets.every(
      (i) => _numberedPrefix.hasMatch(lines[i]),
    );
    var nextNumber = 1;

    return _applyLineEdits(
      value: value,
      sel: sel,
      rangeStart: rangeStart,
      rangeEnd: rangeEnd,
      lines: lines,
      transform: (index, line) {
        if (!targets.contains(index)) return (0, '', line);
        final numberedMatch = _numberedPrefix.firstMatch(line);
        if (allNumbered) {
          final oldLen = numberedMatch?.end ?? 0;
          return (oldLen, '', line.substring(oldLen));
        }
        final prefix = '${nextNumber++}. ';
        final existingMatch = numberedMatch ?? _bulletPrefix.firstMatch(line);
        final oldLen = existingMatch?.end ?? 0;
        return (oldLen, prefix, '$prefix${line.substring(oldLen)}');
      },
    );
  }

  /// Toggles `> ` blockquote prefixes across touched lines.
  static TextEditingValue toggleBlockquote(TextEditingValue value) {
    final text = value.text;
    final sel = _normalizeSelection(value);
    final (rangeStart, rangeEnd) = _selectedLineRange(
      text,
      sel.start,
      sel.end,
    );
    final lines = text.substring(rangeStart, rangeEnd).split('\n');
    final targets = _targetLineIndices(lines);
    final allQuoted = targets.every(
      (i) => _blockquotePrefix.hasMatch(lines[i]),
    );

    return _applyLineEdits(
      value: value,
      sel: sel,
      rangeStart: rangeStart,
      rangeEnd: rangeEnd,
      lines: lines,
      transform: (index, line) {
        if (!targets.contains(index)) return (0, '', line);
        final quoteMatch = _blockquotePrefix.firstMatch(line);
        if (allQuoted) {
          final oldLen = quoteMatch?.end ?? 0;
          return (oldLen, '', line.substring(oldLen));
        }
        if (quoteMatch != null) {
          return (0, '', line);
        }
        const prefix = '> ';
        return (0, prefix, '$prefix$line');
      },
    );
  }

  /// Inserts `---` on its own line with a preceding blank line whenever the
  /// previous line is non-empty (avoiding CommonMark Setext `<h2>` headings),
  /// plus a trailing newline with the caret placed on the new line below.
  static TextEditingValue insertHorizontalRule(TextEditingValue value) {
    final text = value.text;
    final sel = _normalizeSelection(value);
    final before = text.substring(0, sel.start);
    final after = text.substring(sel.end);

    final String insertion;
    if (before.isEmpty) {
      insertion = '---\n';
    } else if (before.endsWith('\n')) {
      final prevLine = _lineBeforeTrailingNewline(before);
      insertion = prevLine.trim().isEmpty ? '---\n' : '\n---\n';
    } else {
      final currentLineStart = before.lastIndexOf('\n') + 1;
      final currentLine = before.substring(currentLineStart);
      insertion = currentLine.trim().isEmpty ? '\n---\n' : '\n\n---\n';
    }

    final newText = '$before$insertion$after';
    final caret = before.length + insertion.length;
    return _editingValue(newText, caret, caret);
  }

  /// Auto-continues `- `, `N. `, or `> ` when a single newline is inserted at
  /// the end of a non-empty list/quote line, or clears the prefix when the line
  /// contains only the marker. Returns `null` when no special handling applies.
  static TextEditingValue? handleNewlineContinuation(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (!oldValue.selection.isValid || !oldValue.selection.isCollapsed) {
      return null;
    }
    if (!newValue.selection.isValid || !newValue.selection.isCollapsed) {
      return null;
    }

    final oldOffset = oldValue.selection.start.clamp(0, oldValue.text.length);
    if (newValue.text.length != oldValue.text.length + 1) return null;
    if (newValue.selection.start != oldOffset + 1) return null;
    if (newValue.text[oldOffset] != '\n') return null;
    if (newValue.text.substring(0, oldOffset) !=
        oldValue.text.substring(0, oldOffset)) {
      return null;
    }
    if (newValue.text.substring(oldOffset + 1) !=
        oldValue.text.substring(oldOffset)) {
      return null;
    }

    // Only trigger when Enter is pressed at the end of a line.
    if (oldOffset < oldValue.text.length && oldValue.text[oldOffset] != '\n') {
      return null;
    }

    final lineStart = oldOffset > 0
        ? oldValue.text.lastIndexOf('\n', oldOffset - 1) + 1
        : 0;
    final line = oldValue.text.substring(lineStart, oldOffset);

    String? continuation;
    String? content;

    final bulletMatch = _newlineBulletLine.firstMatch(line);
    if (bulletMatch != null) {
      continuation = '${bulletMatch.group(1)}${bulletMatch.group(2)} ';
      content = bulletMatch.group(3) ?? '';
    } else {
      final numberedMatch = _newlineNumberedLine.firstMatch(line);
      if (numberedMatch != null) {
        final number = int.tryParse(numberedMatch.group(2) ?? '');
        if (number != null) {
          continuation = '${numberedMatch.group(1)}${number + 1}. ';
          content = numberedMatch.group(3) ?? '';
        }
      } else {
        final quoteMatch = _newlineBlockquoteLine.firstMatch(line);
        if (quoteMatch != null) {
          continuation = '${quoteMatch.group(1)}> ';
          content = quoteMatch.group(2) ?? '';
        }
      }
    }

    if (continuation == null || content == null) {
      return null;
    }

    if (content.trim().isEmpty) {
      final cleared =
          oldValue.text.substring(0, lineStart) +
          oldValue.text.substring(oldOffset);
      return _editingValue(cleared, lineStart, lineStart);
    }

    final inserted =
        newValue.text.substring(0, oldOffset + 1) +
        continuation +
        newValue.text.substring(oldOffset + 1);
    final caret = oldOffset + 1 + continuation.length;
    return _editingValue(inserted, caret, caret);
  }

  /// Strips block and inline Markdown syntax into clean single-line prose for
  /// compact previews (e.g. 2-line list tile subtitles).
  static String stripMarkdownToPlainText(String markdown) {
    if (markdown.isEmpty) return '';

    final normalized = markdown.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final strippedLines = <String>[];

    for (final rawLine in normalized.split('\n')) {
      if (_horizontalRuleLine.hasMatch(rawLine)) {
        continue;
      }

      var line = rawLine.replaceFirst(_leadingBlockquoteMarkers, '');
      line = line.replaceFirst(_leadingHeadingMarker, '');
      line = line.replaceFirst(_trailingHeadingMarker, '');
      line = line.replaceFirst(_leadingUnorderedMarker, '');
      line = line.replaceFirst(_leadingOrderedMarker, '');

      line = line.replaceAllMapped(_imagePattern, (m) => m.group(1) ?? '');
      line = line.replaceAllMapped(_linkPattern, (m) => m.group(1) ?? '');
      line = line.replaceAllMapped(
        _boldItalicAsterisk,
        (m) => m.group(1) ?? '',
      );
      line = line.replaceAllMapped(
        _boldItalicUnderscore,
        (m) => m.group(1) ?? '',
      );
      line = line.replaceAllMapped(_boldAsterisk, (m) => m.group(1) ?? '');
      line = line.replaceAllMapped(_boldUnderscore, (m) => m.group(1) ?? '');
      line = line.replaceAllMapped(
        _strikethroughPattern,
        (m) => m.group(1) ?? '',
      );
      line = line.replaceAllMapped(_inlineCodePattern, (m) => m.group(1) ?? '');
      line = line.replaceAllMapped(_italicAsterisk, (m) => m.group(1) ?? '');
      line = line.replaceAllMapped(_italicUnderscore, (m) => m.group(1) ?? '');

      final trimmed = line.replaceAll(_whitespaceRun, ' ').trim();
      if (trimmed.isNotEmpty) {
        strippedLines.add(trimmed);
      }
    }

    return strippedLines.join(' ').replaceAll(_whitespaceRun, ' ').trim();
  }

  static TextEditingValue _toggleInlineMarker(
    TextEditingValue value,
    String marker,
  ) {
    final text = value.text;
    final sel = _normalizeSelection(value);
    final start = sel.start;
    final end = sel.end;
    final markerLen = marker.length;

    if (start == end) {
      final hasLeft =
          start >= markerLen &&
          text.substring(start - markerLen, start) == marker;
      final hasRight =
          end + markerLen <= text.length &&
          text.substring(end, end + markerLen) == marker;
      if (hasLeft && hasRight) {
        final newText = text.replaceRange(start - markerLen, end + markerLen, '');
        return _editingValue(newText, start - markerLen, start - markerLen);
      }
      final newText = text.replaceRange(start, end, '$marker$marker');
      return _editingValue(newText, start + markerLen, start + markerLen);
    }

    final selected = text.substring(start, end);
    if (selected.length >= markerLen * 2 &&
        selected.startsWith(marker) &&
        selected.endsWith(marker)) {
      final unwrapped = selected.substring(
        markerLen,
        selected.length - markerLen,
      );
      final newText = text.replaceRange(start, end, unwrapped);
      return _editingValue(newText, start, end - markerLen * 2);
    }

    final hasOuterLeft =
        start >= markerLen &&
        text.substring(start - markerLen, start) == marker;
    final hasOuterRight =
        end + markerLen <= text.length &&
        text.substring(end, end + markerLen) == marker;
    if (hasOuterLeft && hasOuterRight) {
      final newText =
          text.substring(0, start - markerLen) +
          selected +
          text.substring(end + markerLen);
      return _editingValue(newText, start - markerLen, end - markerLen);
    }

    final newText = text.replaceRange(start, end, '$marker$selected$marker');
    return _editingValue(newText, start + markerLen, end + markerLen);
  }

  static TextEditingValue _applyLineEdits({
    required TextEditingValue value,
    required TextSelection sel,
    required int rangeStart,
    required int rangeEnd,
    required List<String> lines,
    required (int oldPrefixLen, String newPrefix, String newLine) Function(
      int index,
      String line,
    )
    transform,
  }) {
    final newLines = <String>[];
    final lineStarts = <int>[];
    final newLineStarts = <int>[];
    final oldPrefixLens = <int>[];
    final newPrefixLens = <int>[];

    var oldCursor = rangeStart;
    var newCursor = rangeStart;
    for (var i = 0; i < lines.length; i++) {
      lineStarts.add(oldCursor);
      newLineStarts.add(newCursor);
      final (oldPrefixLen, newPrefix, newLine) = transform(i, lines[i]);
      oldPrefixLens.add(oldPrefixLen);
      newPrefixLens.add(newPrefix.isEmpty && oldPrefixLen == 0 ? 0 : newPrefix.length);
      newLines.add(newLine);
      oldCursor += lines[i].length + (i < lines.length - 1 ? 1 : 0);
      newCursor += newLine.length + (i < lines.length - 1 ? 1 : 0);
    }

    int mapOffset(int offset) {
      for (var i = lines.length - 1; i >= 0; i--) {
        if (offset >= lineStarts[i]) {
          final col = offset - lineStarts[i];
          final oldLen = oldPrefixLens[i];
          final newLen = newPrefixLens[i];
          if (col <= oldLen) {
            return newLineStarts[i] + newLen;
          }
          return newLineStarts[i] + newLen + (col - oldLen);
        }
      }
      return offset;
    }

    final newBlock = newLines.join('\n');
    final newText = value.text.replaceRange(rangeStart, rangeEnd, newBlock);
    final newStart = mapOffset(sel.start).clamp(0, newText.length);
    final newEnd = sel.isCollapsed
        ? newStart
        : mapOffset(sel.end).clamp(newStart, newText.length);
    return _editingValue(newText, newStart, newEnd);
  }

  static Set<int> _targetLineIndices(List<String> lines) {
    final nonEmpty = <int>{};
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].trim().isNotEmpty) {
        nonEmpty.add(i);
      }
    }
    if (nonEmpty.isNotEmpty) return nonEmpty;
    return {for (var i = 0; i < lines.length; i++) i};
  }

  static (int, int) _selectedLineRange(String text, int start, int end) {
    final prevNewline = start > 0 ? text.lastIndexOf('\n', start - 1) : -1;
    final rangeStart = prevNewline + 1;

    final effectiveEnd = (end > start && end > 0 && text[end - 1] == '\n')
        ? end - 1
        : end;
    final nextNewline = text.indexOf('\n', effectiveEnd);
    final rangeEnd = nextNewline == -1 ? text.length : nextNewline;
    return (rangeStart, rangeEnd);
  }

  static String _lineBeforeTrailingNewline(String textEndingWithNewline) {
    if (textEndingWithNewline.length <= 1) return '';
    final prevNewline = textEndingWithNewline.lastIndexOf(
      '\n',
      textEndingWithNewline.length - 2,
    );
    return textEndingWithNewline.substring(
      prevNewline + 1,
      textEndingWithNewline.length - 1,
    );
  }

  static int _countStarsBefore(String text, int index) {
    var count = 0;
    var i = index - 1;
    while (i >= 0 && text[i] == '*') {
      count++;
      i--;
    }
    return count;
  }

  static int _countStarsAfter(String text, int index) {
    var count = 0;
    var i = index;
    while (i < text.length && text[i] == '*') {
      count++;
      i++;
    }
    return count;
  }

  static int _countLeadingStars(String text) {
    var count = 0;
    while (count < text.length && text[count] == '*') {
      count++;
    }
    return count;
  }

  static int _countTrailingStars(String text) {
    var count = 0;
    var i = text.length - 1;
    while (i >= 0 && text[i] == '*') {
      count++;
      i--;
    }
    return count;
  }

  static TextSelection _normalizeSelection(TextEditingValue value) {
    final textLen = value.text.length;
    final sel = value.selection;
    if (!sel.isValid) {
      return TextSelection.collapsed(offset: textLen);
    }
    return TextSelection(
      baseOffset: sel.start.clamp(0, textLen),
      extentOffset: sel.end.clamp(0, textLen),
    );
  }

  static TextEditingValue _editingValue(String text, int start, int end) =>
      TextEditingValue(
        text: text,
        selection: TextSelection(baseOffset: start, extentOffset: end),
      );
}
