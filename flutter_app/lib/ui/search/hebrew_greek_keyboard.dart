import 'package:bsb/core/font_family.dart';
import 'package:database_builder/database_builder.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

const _interkeySpace = 2.0;
const _innerKeyVerticalPadding = 12.0;

/// A custom in-app keyboard for Biblical Hebrew and Greek alphabets.
///
/// Ported from GBT's `lib/ui/search/keyboard.dart` and adapted to use BSB's
/// bundled `Ezra` (Hebrew/Aramaic) and `Galatia` (Greek) fonts. Language
/// switching and clearing live in the search bar, and searches run
/// automatically with debouncing.
class HebrewGreekKeyboard extends StatefulWidget {
  final TextEditingController controller;
  final String Function(String) fixFinalForms;
  final bool isHebrew;
  final Color backgroundColor;
  final Color keyColor;
  final Color keyTextColor;
  final Color? keyBorderColor;

  /// A notifier that the keyboard listens to for candidate word updates.
  /// Only the candidate row rebuilds when its value changes.
  final ValueListenable<List<String>>? candidatesNotifier;

  /// Triggered when a candidate word is tapped.
  final void Function(String candidate)? onCandidateTapped;

  const HebrewGreekKeyboard({
    super.key,
    required this.controller,
    required this.fixFinalForms,
    required this.isHebrew,
    this.backgroundColor = const Color(0xFFD1D5DB),
    this.keyColor = Colors.white,
    this.keyTextColor = Colors.black,
    this.keyBorderColor,
    this.candidatesNotifier,
    this.onCandidateTapped,
  });

  @override
  State<HebrewGreekKeyboard> createState() => _HebrewGreekKeyboardState();
}

class _HebrewGreekKeyboardState extends State<HebrewGreekKeyboard> {
  String get _fontFamily =>
      fontFamilyForLanguage(widget.isHebrew ? Language.hebrew : Language.greek);

  /// Handles the press of a standard letter or space key.
  /// Atomically updates the controller's text and selection, guarding against
  /// uninitialized selections (`selection.start < 0`).
  void _onKeyPressed(String text) {
    HapticFeedback.lightImpact();

    final controller = widget.controller;
    final currentText = controller.text;
    final selection = controller.selection;

    final int start;
    final int end;
    if (selection.start < 0 || selection.end < 0) {
      start = currentText.length;
      end = currentText.length;
    } else {
      start = selection.start.clamp(0, currentText.length);
      end = selection.end.clamp(0, currentText.length);
    }

    final safeStart = start <= end ? start : end;
    final safeEnd = start <= end ? end : start;

    final newText = currentText.replaceRange(safeStart, safeEnd, text);
    final newCursorOffset = safeStart + text.length;
    final processedText = widget.fixFinalForms(newText);
    final clampedOffset = newCursorOffset.clamp(0, processedText.length);

    controller.value = controller.value.copyWith(
      text: processedText,
      selection: TextSelection.collapsed(offset: clampedOffset),
      composing: TextRange.empty,
    );
  }

  /// Handles a single backspace press, correctly managing cursor position,
  /// selected text, and uninitialized selections.
  void _onBackspacePressed() {
    HapticFeedback.lightImpact();

    final controller = widget.controller;
    final text = controller.text;
    if (text.isEmpty) return;

    final selection = controller.selection;
    final int start;
    final int end;
    final bool isCollapsed;
    if (selection.start < 0 || selection.end < 0) {
      start = text.length;
      end = text.length;
      isCollapsed = true;
    } else {
      final rawStart = selection.start.clamp(0, text.length);
      final rawEnd = selection.end.clamp(0, text.length);
      start = rawStart <= rawEnd ? rawStart : rawEnd;
      end = rawStart <= rawEnd ? rawEnd : rawStart;
      isCollapsed = start == end;
    }

    if (isCollapsed) {
      if (start == 0) return;
      final newText = widget.fixFinalForms(
        text.substring(0, start - 1) + text.substring(start),
      );
      final newOffset = (start - 1).clamp(0, newText.length);
      controller.value = controller.value.copyWith(
        text: newText,
        selection: TextSelection.collapsed(offset: newOffset),
        composing: TextRange.empty,
      );
    } else {
      final newText = widget.fixFinalForms(text.replaceRange(start, end, ''));
      final newOffset = start.clamp(0, newText.length);
      controller.value = controller.value.copyWith(
        text: newText,
        selection: TextSelection.collapsed(offset: newOffset),
        composing: TextRange.empty,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: widget.backgroundColor,
      padding: const EdgeInsets.only(
        left: 8,
        top: _interkeySpace * 2,
        right: 8,
        bottom: 8,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildCandidateList(),
          const SizedBox(height: _interkeySpace),
          _buildKeyboardLayout(),
          const SizedBox(height: _interkeySpace),
          _buildActionRow(),
        ],
      ),
    );
  }

  /// Builds the top row for word candidates using a ValueListenableBuilder.
  Widget _buildCandidateList() {
    const candidateRowHeight = 32.0;

    if (widget.candidatesNotifier == null) {
      return const SizedBox(height: candidateRowHeight);
    }

    return ValueListenableBuilder<List<String>>(
      valueListenable: widget.candidatesNotifier!,
      builder: (context, candidates, child) {
        final direction = widget.isHebrew
            ? TextDirection.rtl
            : TextDirection.ltr;

        final slots = <Widget>[
          const Expanded(child: SizedBox()),
          const Expanded(child: SizedBox()),
          const Expanded(child: SizedBox()),
        ];

        final displayCandidates = candidates.take(3).toList();

        if (displayCandidates.length == 1) {
          slots[1] = _buildCandidateButton(displayCandidates[0]);
        } else if (displayCandidates.length == 2) {
          slots[0] = _buildCandidateButton(displayCandidates[0]);
          slots[1] = _buildCandidateButton(displayCandidates[1]);
        } else if (displayCandidates.length >= 3) {
          slots[0] = _buildCandidateButton(displayCandidates[0]);
          slots[1] = _buildCandidateButton(displayCandidates[1]);
          slots[2] = _buildCandidateButton(displayCandidates[2]);
        }

        return Directionality(
          textDirection: direction,
          child: SizedBox(
            height: candidateRowHeight,
            child: Center(child: Row(children: slots)),
          ),
        );
      },
    );
  }

  Widget _buildCandidateButton(String candidate) {
    final fixed = widget.fixFinalForms(candidate);
    return Expanded(
      child: TextButton(
        style: TextButton.styleFrom(
          backgroundColor: widget.backgroundColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8.0),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 4.0),
        ),
        onPressed: () {
          HapticFeedback.lightImpact();
          widget.onCandidateTapped?.call(candidate);
        },
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            fixed,
            style: TextStyle(
              color: widget.keyTextColor,
              fontSize: 18.0,
              fontFamily: _fontFamily,
            ),
          ),
        ),
      ),
    );
  }

  /// Builds the appropriate keyboard layout based on the current language.
  Widget _buildKeyboardLayout() {
    if (widget.isHebrew) {
      const List<String> row1 = ['א', 'ב', 'ג', 'ד', 'ה', 'ו', 'ז', 'ח'];
      const List<String> row2 = ['ט', 'י', 'כ', 'ל', 'מ', 'נ', 'ס'];
      const List<String> row3 = ['ע', 'פ', 'צ', 'ק', 'ר', 'ש', 'ת'];

      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildLetterRow(row1, TextDirection.rtl),
          const SizedBox(height: _interkeySpace),
          _buildLetterRow(row2, TextDirection.rtl),
          const SizedBox(height: _interkeySpace),
          _buildLetterRow(row3, TextDirection.rtl),
        ],
      );
    } else {
      const List<String> row1 = ['α', 'β', 'γ', 'δ', 'ε', 'ζ', 'η', 'θ'];
      const List<String> row2 = ['ι', 'κ', 'λ', 'μ', 'ν', 'ξ', 'ο', 'π'];
      const List<String> row3 = ['ρ', 'σ', 'τ', 'υ', 'φ', 'χ', 'ψ', 'ω'];

      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildLetterRow(row1, TextDirection.ltr),
          const SizedBox(height: _interkeySpace),
          _buildLetterRow(row2, TextDirection.ltr),
          const SizedBox(height: _interkeySpace),
          _buildLetterRow(row3, TextDirection.ltr),
        ],
      );
    }
  }

  Widget _buildLetterRow(List<String> letters, TextDirection direction) {
    return Row(
      textDirection: direction,
      mainAxisAlignment: MainAxisAlignment.center,
      children: letters
          .map(
            (letter) => _KeyboardKey(
              text: letter,
              fontFamily: _fontFamily,
              onKeyPressed: () => _onKeyPressed(letter),
              keyColor: widget.keyColor,
              textColor: widget.keyTextColor,
              borderColor: widget.keyBorderColor,
            ),
          )
          .toList(),
    );
  }

  /// Moves the cursor one character visually left (`-1`) or right (`+1`).
  ///
  /// In RTL (Hebrew), visual left advances the string offset (`+1`) and visual
  /// right moves it back (`-1`). Uninitialized selections start from the end
  /// of the text, and non-collapsed selections collapse to the edge in the
  /// pressed visual direction.
  void _moveCursor(int visualDelta) {
    HapticFeedback.lightImpact();

    final controller = widget.controller;
    final text = controller.text;
    final selection = controller.selection;
    final logicalDelta = widget.isHebrew ? -visualDelta : visualDelta;

    final int newOffset;
    if (selection.start < 0 || selection.end < 0) {
      newOffset = (text.length + logicalDelta).clamp(0, text.length);
    } else if (!selection.isCollapsed) {
      final minOffset =
          (selection.start <= selection.end ? selection.start : selection.end)
              .clamp(0, text.length);
      final maxOffset =
          (selection.start <= selection.end ? selection.end : selection.start)
              .clamp(0, text.length);
      newOffset = logicalDelta < 0 ? minOffset : maxOffset;
    } else {
      newOffset = (selection.start + logicalDelta).clamp(0, text.length);
    }

    controller.value = controller.value.copyWith(
      selection: TextSelection.collapsed(offset: newOffset),
      composing: TextRange.empty,
    );
  }

  /// Builds the bottom action row: [←] [→] [Space] [Delete] (flex 1:1:4:2,
  /// aligning with the 8-key Greek rows and Hebrew top row).
  Widget _buildActionRow() {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          // Visual Left Arrow
          _buildArrowButton(
            icon: Icons.arrow_left,
            tooltip: 'Move cursor left',
            onPressed: () => _moveCursor(-1),
          ),

          // Visual Right Arrow
          _buildArrowButton(
            icon: Icons.arrow_right,
            tooltip: 'Move cursor right',
            onPressed: () => _moveCursor(1),
          ),

          // Space Key
          _KeyboardKey(
            text: ' ',
            fontFamily: _fontFamily,
            onKeyPressed: () => _onKeyPressed(' '),
            keyColor: widget.keyColor,
            textColor: widget.keyTextColor,
            borderColor: widget.keyBorderColor,
            flex: 4,
          ),

          // Backspace / Delete
          Expanded(
            flex: 2,
            child: Padding(
              padding: const EdgeInsets.all(_interkeySpace),
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: widget.keyColor,
                  foregroundColor: widget.keyTextColor,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8.0),
                    side: _keyBorderSide(widget.keyBorderColor),
                  ),
                  padding: const EdgeInsets.symmetric(
                    vertical: _innerKeyVerticalPadding + 3,
                  ),
                ),
                onPressed: _onBackspacePressed,
                child: Directionality(
                  textDirection: widget.isHebrew
                      ? TextDirection.rtl
                      : TextDirection.ltr,
                  child: Tooltip(
                    message: 'Backspace',
                    child: Icon(
                      Icons.backspace_outlined,
                      size: 24,
                      color: widget.keyTextColor,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildArrowButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return Expanded(
      flex: 1,
      child: Padding(
        padding: const EdgeInsets.all(_interkeySpace),
        child: ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: widget.keyColor,
            foregroundColor: widget.keyTextColor,
            minimumSize: Size.zero,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8.0),
              side: _keyBorderSide(widget.keyBorderColor),
            ),
            padding: const EdgeInsets.symmetric(
              vertical: _innerKeyVerticalPadding + 3,
              horizontal: 0,
            ),
          ),
          onPressed: onPressed,
          child: Tooltip(
            message: tooltip,
            child: Icon(icon, size: 24, color: widget.keyTextColor),
          ),
        ),
      ),
    );
  }
}

BorderSide _keyBorderSide(Color? borderColor) =>
    borderColor == null ? BorderSide.none : BorderSide(color: borderColor);

class _KeyboardKey extends StatelessWidget {
  final String text;
  final String fontFamily;
  final VoidCallback onKeyPressed;
  final Color keyColor;
  final Color textColor;
  final Color? borderColor;
  final int flex;

  const _KeyboardKey({
    required this.text,
    required this.fontFamily,
    required this.onKeyPressed,
    this.keyColor = Colors.white,
    this.textColor = Colors.black,
    this.borderColor,
    this.flex = 1,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      flex: flex,
      child: Padding(
        padding: const EdgeInsets.all(_interkeySpace),
        child: ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: keyColor,
            foregroundColor: textColor,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8.0),
              side: _keyBorderSide(borderColor),
            ),
            padding: const EdgeInsets.symmetric(
              vertical: _innerKeyVerticalPadding,
            ),
          ),
          onPressed: onKeyPressed,
          child: Text(
            text,
            style: TextStyle(
              fontSize: 22.0,
              fontWeight: FontWeight.bold,
              fontFamily: fontFamily,
            ),
          ),
        ),
      ),
    );
  }
}
