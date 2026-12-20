import 'package:bsb/core/font_scale.dart';
import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/ui/hebrew_greek/reference_modal_sheet.dart';
import 'package:bsb/ui/shared/markdown_style.dart';
import 'package:database_builder/database_builder.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';

/// Shared selectable Markdown renderer for BDB and Abbott-Smith lexicon entries.
///
/// Used by [WordDetailsCard] (in `HebrewGreekScreen` and `VerseReferenceModal`)
/// and [LexiconEntryModal], ensuring consistent link styling, `h3` stem headers,
/// and scaled `p` + `listBullet` font sizes.
class LexiconMarkdownView extends StatelessWidget {
  const LexiconMarkdownView({
    super.key,
    required this.content,
    required this.baseTextSize,
    this.defaultLanguage,
    this.targetStrongs,
    this.dbHelper,
  });

  final String content;
  final double baseTextSize;
  final Language? defaultLanguage;
  final int? targetStrongs;
  final DatabaseHelper? dbHelper;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bodySize = FontScale.lexiconBody(baseTextSize);

    // Wrap in material_ui's SelectionArea instead of MarkdownBody(selectable: true)
    // so text selection, handles, magnifier, and the context menu use material_ui's
    // Theme and MaterialLocalizations rather than package:flutter/material.dart's
    // (which throws No MaterialLocalizations found inside material_ui's MaterialApp).
    return SelectionArea(
      child: MarkdownBody(
        data: content,
        styleSheet: markdownStyleSheetFromTheme(theme).copyWith(
          a: TextStyle(
            color: theme.colorScheme.primary,
            decoration: TextDecoration.underline,
            decorationColor: theme.colorScheme.primary,
          ),
          h3: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.bold,
            color: theme.colorScheme.primary,
          ),
          p: theme.textTheme.bodyMedium?.copyWith(
            fontSize: bodySize,
            height: 1.5,
          ),
          listBullet: theme.textTheme.bodyMedium?.copyWith(
            fontSize: bodySize,
          ),
        ),
        onTapLink: (text, href, title) {
          if (href != null) {
            showReferenceModal(
              context: context,
              href: href,
              defaultLanguage: defaultLanguage,
              targetStrongs: targetStrongs,
              dbHelper: dbHelper,
            );
          }
        },
      ),
    );
  }
}
