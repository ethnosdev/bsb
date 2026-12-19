import 'package:bsb/app_state.dart';
import 'package:bsb/core/font_family.dart';
import 'package:bsb/core/font_scale.dart';
import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/infrastructure/reference.dart';
import 'package:bsb/infrastructure/search/search_models.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/infrastructure/verse_element.dart';
import 'package:bsb/ui/hebrew_greek/reference_modal_sheet.dart';
import 'package:database_builder/database_builder.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'similar_verse_manager.dart';

class SimilarVersesPage extends StatefulWidget {
  const SimilarVersesPage({
    super.key,
    required this.word,
    this.initialMode = WordSearchMode.exactForm,
    this.initialExactCount,
    this.initialStrongsCount,
    this.dbHelper,
  });

  final OriginalWord word;
  final WordSearchMode initialMode;
  final int? initialExactCount;
  final int? initialStrongsCount;
  final DatabaseHelper? dbHelper;

  @override
  State<SimilarVersesPage> createState() => _SimilarVersesPageState();
}

class _SimilarVersesPageState extends State<SimilarVersesPage> {
  late final SimilarVerseManager manager;
  late final ScrollController _scrollController;
  late final ScrollController _bookScrollController;

  @override
  void initState() {
    super.initState();
    manager = SimilarVerseManager(dbHelper: widget.dbHelper);
    _scrollController = ScrollController()..addListener(_onScroll);
    _bookScrollController = ScrollController();
    manager.init(
      widget.word,
      initialMode: widget.initialMode,
      initialExactCount: widget.initialExactCount,
      initialStrongsCount: widget.initialStrongsCount,
    );
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _bookScrollController.dispose();
    manager.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.hasClients &&
        _scrollController.position.extentAfter < 300 &&
        manager.hasMore) {
      manager.loadMore();
    }
  }

  void _scrollToTop() {
    if (_scrollController.hasClients && _scrollController.offset > 0) {
      _scrollController.jumpTo(0.0);
    }
  }

  Future<void> _launch(String webpage) async {
    final url = Uri.tryParse(webpage);
    if (url != null && await canLaunchUrl(url)) {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    }
  }

  Widget _buildBookFilterBar(ThemeData theme) {
    return ValueListenableBuilder<List<BookMatch>>(
      valueListenable: manager.matchingBooksNotifier,
      builder: (context, matchingBooks, child) {
        if (matchingBooks.length <= 1) {
          return const SizedBox.shrink();
        }
        final totalCount = matchingBooks.fold<int>(
          0,
          (sum, b) => sum + b.count,
        );
        return ValueListenableBuilder<int?>(
          valueListenable: manager.selectedBookIdNotifier,
          builder: (context, selectedBookId, child) {
            return SingleChildScrollView(
              controller: _bookScrollController,
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(
                horizontal: 16.0,
                vertical: 4.0,
              ),
              child: Row(
                children: [
                  ChoiceChip(
                    label: Text('All ($totalCount)'),
                    selected: selectedBookId == null,
                    onSelected: (_) {
                      manager.selectBook(null);
                      _scrollToTop();
                    },
                    labelStyle: TextStyle(
                      fontSize: 12,
                      fontWeight: selectedBookId == null
                          ? FontWeight.bold
                          : FontWeight.normal,
                    ),
                  ),
                  for (final match in matchingBooks) ...[
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: Text('${match.bookName} (${match.count})'),
                      selected: selectedBookId == match.bookId,
                      onSelected: (selected) {
                        manager.selectBook(selected ? match.bookId : null);
                        _scrollToTop();
                      },
                      labelStyle: TextStyle(
                        fontSize: 12,
                        fontWeight: selectedBookId == match.bookId
                            ? FontWeight.bold
                            : FontWeight.normal,
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildVerseList({
    required ThemeData theme,
    required String fontFamily,
    required double baseTextSize,
    required bool useBritish,
  }) {
    return ValueListenableBuilder<List<Reference>>(
      valueListenable: manager.similarVersesNotifier,
      builder: (context, verseList, child) {
        if (verseList.isEmpty) {
          return const Center(child: Text('No occurrences found.'));
        }

        return ValueListenableBuilder<bool>(
          valueListenable: manager.hasMoreNotifier,
          builder: (context, hasMore, child) {
            return ValueListenableBuilder<int>(
              valueListenable: manager.filteredTotalCountNotifier,
              builder: (context, totalFiltered, child) {
                return ListView.builder(
                  controller: _scrollController,
                  itemCount: verseList.length + (hasMore ? 1 : 0),
                  itemBuilder: (context, index) {
                    if (index == verseList.length) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12.0),
                        child: Center(
                          child: TextButton(
                            onPressed: manager.loadMore,
                            child: Text(
                              'Load more (${verseList.length} of $totalFiltered)',
                            ),
                          ),
                        ),
                      );
                    }
                    final reference = verseList[index];
                    final formattedReference = manager.formatReference(
                      reference,
                    );
                    return _buildVerseTile(
                      context: context,
                      reference: reference,
                      formattedReference: formattedReference,
                      theme: theme,
                      fontFamily: fontFamily,
                      baseTextSize: baseTextSize,
                      useBritish: useBritish,
                    );
                  },
                );
              },
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fontFamily = fontFamilyForLanguage(widget.word.language);
    final baseTextSize = getIt.isRegistered<AppState>()
        ? getIt<AppState>().textSizeNotifier.value
        : FontScale.defaultBaseSize;
    final hasStrongs = widget.word.strongsNumber > 0;
    final isRtl = !widget.word.language.isLTR;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.word.word,
          textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
          style: TextStyle(fontFamily: fontFamily),
        ),
        actions: [
          if (hasStrongs)
            IconButton(
              icon: const Icon(Icons.open_in_browser),
              tooltip: "View on Bible Hub",
              onPressed: () {
                final lang = widget.word.language == Language.greek
                    ? 'greek'
                    : 'hebrew';
                _launch(
                  'https://biblehub.com/$lang/${widget.word.strongsNumber}.htm',
                );
              },
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 16.0,
                vertical: 8.0,
              ),
              child: ValueListenableBuilder<({int exact, int strongs})>(
                valueListenable: manager.countsNotifier,
                builder: (context, counts, child) {
                  if (!hasStrongs) {
                    return Center(
                      child: Text(
                        'Exact Form (${counts.exact})',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    );
                  }
                  return ValueListenableBuilder<WordSearchMode>(
                    valueListenable: manager.searchModeNotifier,
                    builder: (context, mode, child) {
                      return SegmentedButton<WordSearchMode>(
                        expandedInsets: EdgeInsets.zero,
                        segments: [
                          ButtonSegment<WordSearchMode>(
                            value: WordSearchMode.exactForm,
                            label: Text('Exact Form (${counts.exact})'),
                            icon: const Icon(
                              Icons.check,
                              color: Colors.transparent,
                            ),
                          ),
                          ButtonSegment<WordSearchMode>(
                            value: WordSearchMode.strongs,
                            label: Text('Lexical Form (${counts.strongs})'),
                            icon: const Icon(
                              Icons.check,
                              color: Colors.transparent,
                            ),
                          ),
                        ],
                        selected: {mode},
                        onSelectionChanged: (Set<WordSearchMode> newSelection) {
                          manager.switchMode(newSelection.first);
                          _scrollToTop();
                        },
                      );
                    },
                  );
                },
              ),
            ),
            _buildBookFilterBar(theme),
            Expanded(
              child: ValueListenableBuilder<bool>(
                valueListenable: manager.isLoadingNotifier,
                builder: (context, isLoading, child) {
                  if (isLoading) {
                    return const Center(child: CircularProgressIndicator());
                  }

                  if (getIt.isRegistered<AppState>()) {
                    return ValueListenableBuilder<bool>(
                      valueListenable:
                          getIt<AppState>().useBritishSpellingNotifier,
                      builder: (context, useBritish, child) {
                        return _buildVerseList(
                          theme: theme,
                          fontFamily: fontFamily,
                          baseTextSize: baseTextSize,
                          useBritish: useBritish,
                        );
                      },
                    );
                  }

                  return _buildVerseList(
                    theme: theme,
                    fontFamily: fontFamily,
                    baseTextSize: baseTextSize,
                    useBritish: widget.dbHelper?.useBritishSpelling ?? false,
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildVerseTile({
    required BuildContext context,
    required Reference reference,
    required String formattedReference,
    required ThemeData theme,
    required String fontFamily,
    required double baseTextSize,
    required bool useBritish,
  }) {
    return FutureBuilder<VerseDisplayContent>(
      key: ValueKey(
        '${reference.packedVerse}_${manager.searchModeNotifier.value.name}_$useBritish',
      ),
      future: manager.getVerseContent(
        reference,
        theme.colorScheme.primary,
      ),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return ListTile(
            leading: Icon(Icons.error_outline, color: theme.colorScheme.error),
            title: Text(
              formattedReference,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            subtitle: const Text('Could not load verse.'),
            trailing: TextButton(
              onPressed: () {
                manager.getVerseContent(
                  reference,
                  theme.colorScheme.primary,
                  forceRefresh: true,
                );
                setState(() {});
              },
              child: const Text('Retry'),
            ),
          );
        }

        if (snapshot.connectionState == ConnectionState.done &&
            snapshot.hasData) {
          final content = snapshot.data!;
          final isRtl = !widget.word.language.isLTR;
          return ListTile(
            title: Text(
              formattedReference,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 4.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text.rich(
                    content.english,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontSize: FontScale.similarEnglish(baseTextSize),
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text.rich(
                    content.original,
                    textDirection: isRtl
                        ? TextDirection.rtl
                        : TextDirection.ltr,
                    textAlign: isRtl ? TextAlign.right : TextAlign.left,
                    style: TextStyle(
                      fontFamily: fontFamily,
                      fontSize: FontScale.similarOriginal(
                        baseTextSize,
                        widget.word.language,
                      ),
                      height: 1.4,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            onTap: () {
              final isExact =
                  manager.searchModeNotifier.value == WordSearchMode.exactForm;
              showVerseReferenceModal(
                context: context,
                reference: reference,
                initialStrongs: widget.word.strongsNumber > 0
                    ? widget.word.strongsNumber
                    : null,
                initialOriginalId: isExact ? widget.word.originalId : null,
                initialExactWord: isExact ? widget.word.word : null,
                dbHelper: widget.dbHelper,
              );
            },
          );
        } else {
          return const SizedBox(height: 80);
        }
      },
    );
  }
}
