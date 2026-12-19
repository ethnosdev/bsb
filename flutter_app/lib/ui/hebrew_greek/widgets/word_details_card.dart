import 'package:bsb/core/font_family.dart';
import 'package:bsb/core/font_scale.dart';
import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/infrastructure/verse_element.dart';
import 'package:bsb/ui/hebrew_greek/reference_modal_sheet.dart';
import 'package:bsb/ui/hebrew_greek/similar_verses/similar_verse_manager.dart';
import 'package:bsb/ui/hebrew_greek/similar_verses/similar_verses_page.dart';
import 'package:bsb/ui/hebrew_greek/widgets/lexicon_markdown_view.dart';
import 'package:database_builder/database_builder.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// Shared word-details and lexicon card rendered in both `HebrewGreekScreen`
/// and `VerseReferenceModal`.
class WordDetailsCard extends StatelessWidget {
  const WordDetailsCard({
    super.key,
    required this.word,
    required this.baseTextSize,
    required this.isLoadingLexicon,
    required this.lexiconContent,
    this.exactCount,
    this.strongsCount,
    this.dbHelper,
    this.compact = false,
  });

  final OriginalWord word;
  final double baseTextSize;
  final bool isLoadingLexicon;
  final String? lexiconContent;
  final int? exactCount;
  final int? strongsCount;
  final DatabaseHelper? dbHelper;

  /// When `true` (used inside `VerseReferenceModal`), uses sheet headword scale
  /// and flat tinted card styling; when `false` (used in `HebrewGreekScreen`),
  /// uses hero headword scale and subtle elevation.
  final bool compact;

  Future<void> _openBibleHub(BuildContext context) async {
    final lang = word.language == Language.greek ? 'greek' : 'hebrew';
    final url = 'https://biblehub.com/$lang/${word.strongsNumber}.htm';
    if (compact) {
      await showReferenceModal(
        context: context,
        href: url,
        dbHelper: dbHelper,
      );
      return;
    }
    final uri = Uri.tryParse(url);
    if (uri != null && await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fontFamily = fontFamilyForLanguage(word.language);
    final lexiconTitle = word.language == Language.greek
        ? 'Abbott-Smith Greek Lexicon'
        : 'Brown-Driver-Briggs Lexicon';
    final headwordSize = compact
        ? FontScale.sheetHeadword(baseTextSize)
        : FontScale.heroWord(baseTextSize);
    final hasStrongs = word.strongsNumber > 0;

    return Card(
      elevation: compact ? 0 : 1,
      color: compact
          ? theme.colorScheme.surfaceContainerHighest.withAlpha(50)
          : null,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(compact ? 12 : 16),
        side: BorderSide(
          color: theme.colorScheme.outlineVariant.withAlpha(compact ? 80 : 120),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Selectable headword with explicit RTL/LTR directionality
            Center(
              child: SelectableText(
                word.word,
                textDirection: word.language.isLTR
                    ? TextDirection.ltr
                    : TextDirection.rtl,
                style: TextStyle(
                  fontFamily: fontFamily,
                  fontSize: headwordSize,
                  fontWeight: compact ? FontWeight.bold : FontWeight.w600,
                  color: compact ? theme.colorScheme.primary : null,
                ),
              ),
            ),
            if (word.transliteration.isNotEmpty)
              Center(
                child: Padding(
                  padding: const EdgeInsets.only(top: 2.0),
                  child: Text(
                    word.transliteration,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            SizedBox(height: compact ? 6 : 8),
            Center(
              child: Text(
                word.isVvv && word.partOfTranslation != null
                    ? 'Translated as part of "${word.partOfTranslation}"'
                    : (word.isUntranslated
                          ? '(not translated in English text)'
                          : word.englishGloss),
                textAlign: TextAlign.center,
                style:
                    (compact
                            ? theme.textTheme.titleMedium
                            : theme.textTheme.titleLarge)
                        ?.copyWith(
                          fontWeight: compact
                              ? FontWeight.w600
                              : FontWeight.w500,
                          fontStyle: (word.isUntranslated || word.isVvv)
                              ? FontStyle.italic
                              : FontStyle.normal,
                        ),
              ),
            ),
            if (word.partOfSpeech.isNotEmpty) ...[
              const SizedBox(height: 4),
              Center(
                child: Text(
                  word.partOfSpeech,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontStyle: FontStyle.italic,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
            if (hasStrongs) ...[
              const SizedBox(height: 8),
              Center(
                child: Chip(
                  label: Text(
                    '${word.language == Language.greek ? "G" : "H"}${word.strongsNumber}',
                  ),
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
            const SizedBox(height: 12),

            // Action Buttons Row: Occurrences, Bible Hub
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 8,
              children: [
                ActionChip(
                  avatar: const Icon(Icons.format_list_numbered, size: 18),
                  label: const Text('Occurrences'),
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => SimilarVersesPage(
                          word: word,
                          initialMode: WordSearchMode.exactForm,
                          initialExactCount: exactCount,
                          initialStrongsCount: hasStrongs ? strongsCount : 0,
                          dbHelper: dbHelper,
                        ),
                      ),
                    );
                  },
                ),
                if (hasStrongs)
                  ActionChip(
                    avatar: const Icon(Icons.open_in_browser, size: 18),
                    label: const Text('Bible Hub'),
                    onPressed: () => _openBibleHub(context),
                  ),
              ],
            ),
            Divider(height: compact ? 24 : 32),

            // Lexicon Attribution Header (unified across all views)
            Row(
              children: [
                Icon(
                  Icons.menu_book,
                  size: compact ? 18 : 20,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    lexiconTitle,
                    style:
                        (compact
                                ? theme.textTheme.titleSmall
                                : theme.textTheme.titleMedium)
                            ?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: theme.colorScheme.primary,
                            ),
                  ),
                ),
              ],
            ),
            SizedBox(height: compact ? 10 : 12),

            // Lexicon Body
            if (isLoadingLexicon)
              Center(
                child: Padding(
                  padding: EdgeInsets.all(compact ? 16.0 : 24.0),
                  child: const CircularProgressIndicator(),
                ),
              )
            else if (lexiconContent != null && lexiconContent!.isNotEmpty)
              LexiconMarkdownView(
                content: lexiconContent!,
                baseTextSize: baseTextSize,
                defaultLanguage: word.language,
                targetStrongs: hasStrongs ? word.strongsNumber : null,
                dbHelper: dbHelper,
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8.0),
                child: Text(
                  'No lexicon entry available for this word.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontStyle: FontStyle.italic,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
