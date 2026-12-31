import 'package:bsb/ui/shared/markdown_style.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// Shared Markdown renderer for playlist notes.
///
/// Used by [PlaylistPresentationPage] and the playlist note editor preview,
/// keeping heading, emphasis, strikethrough, blockquote, horizontal rule,
/// safe image fallback, and external link confirmation behavior consistent.
class PlaylistNoteMarkdownView extends StatelessWidget {
  const PlaylistNoteMarkdownView({
    super.key,
    this.title,
    required this.data,
    required this.textSize,
    this.selectable = false,
    this.textColor,
  });

  final String? title;
  final String data;
  final double textSize;
  final bool selectable;
  final Color? textColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final noteTitle = (title != null && title!.trim().isNotEmpty)
        ? title!.trim()
        : null;
    final noteColor = textColor ?? theme.colorScheme.primary;
    final titleStyle = theme.textTheme.bodyMedium?.copyWith(
      fontSize: textSize,
      fontWeight: FontWeight.bold,
      color: noteColor,
    );

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (noteTitle != null) ...[
          Text(noteTitle, textAlign: TextAlign.left, style: titleStyle),
          const SizedBox(height: 8),
        ],
        MarkdownBody(
          data: data,
          imageBuilder: (Uri uri, String? title, String? alt) {
            final fallback = (alt != null && alt.trim().isNotEmpty)
                ? alt.trim()
                : (title != null && title.trim().isNotEmpty
                      ? title.trim()
                      : null);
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
          styleSheet: markdownStyleSheetFromTheme(theme).copyWith(
            p: theme.textTheme.bodyMedium?.copyWith(
              fontSize: textSize * 0.95,
              height: 1.5,
              color: noteColor,
            ),
            pPadding: EdgeInsets.zero,
            h1: theme.textTheme.headlineLarge?.copyWith(color: noteColor),
            h2: theme.textTheme.headlineMedium?.copyWith(color: noteColor),
            h3: theme.textTheme.headlineSmall?.copyWith(color: noteColor),
            h4: theme.textTheme.titleLarge?.copyWith(color: noteColor),
            h5: theme.textTheme.titleMedium?.copyWith(color: noteColor),
            h6: theme.textTheme.titleSmall?.copyWith(color: noteColor),
            em: TextStyle(color: noteColor, fontStyle: FontStyle.italic),
            strong: TextStyle(color: noteColor, fontWeight: FontWeight.bold),
            del: TextStyle(
              color: noteColor,
              decoration: TextDecoration.lineThrough,
              decorationColor: noteColor,
            ),
            blockquote: theme.textTheme.bodyMedium?.copyWith(
              fontSize: textSize * 0.95,
              color: noteColor,
            ),
            blockquoteDecoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(3),
              border: Border(left: BorderSide(color: noteColor, width: 3)),
            ),
            horizontalRuleDecoration: BoxDecoration(
              border: Border(
                top: BorderSide(
                  width: 1.5,
                  color: noteColor.withValues(alpha: 0.4),
                ),
              ),
            ),
            listBullet: theme.textTheme.bodyMedium?.copyWith(color: noteColor),
          ),
        ),
      ],
    );

    if (selectable) {
      // Wrap in material_ui's SelectionArea instead of MarkdownBody(selectable: true)
      // so text selection uses material_ui's Theme and MaterialLocalizations.
      return SelectionArea(child: content);
    }
    return content;
  }

  Future<void> _handleNoteLinkTap(BuildContext context, String? href) async {
    if (href == null || href.trim().isEmpty) return;
    final uri = Uri.tryParse(href.trim());
    if (uri == null) return;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') {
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
}
