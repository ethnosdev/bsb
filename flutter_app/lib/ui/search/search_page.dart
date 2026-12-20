import 'package:bsb/app_state.dart';
import 'package:bsb/core/font_family.dart';
import 'package:bsb/core/font_scale.dart';
import 'package:bsb/infrastructure/reference.dart';
import 'package:bsb/infrastructure/search/hebrew_greek_normalizer.dart';
import 'package:bsb/infrastructure/search/search_models.dart';
import 'package:bsb/infrastructure/search/search_query_parser.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/ui/hebrew_greek/reference_modal_sheet.dart';
import 'package:bsb/ui/hebrew_greek/verse_highlight_formatter.dart';
import 'package:bsb/ui/search/hebrew_greek_keyboard.dart';
import 'package:bsb/ui/search/search_manager.dart';
import 'package:bsb/ui/settings/user_settings.dart';
import 'package:bsb/ui/tabs/tab_manager.dart';
import 'package:database_builder/database_builder.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

class SearchPage extends StatefulWidget {
  const SearchPage({super.key});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  late final SearchManager _manager;
  late final TextEditingController _textController;
  late final FocusNode _focusNode;
  late final ScrollController _scrollController;
  late final ScrollController _bookScrollController;
  late final Listenable _resultsListenable;
  late final Listenable _originalResultsListenable;
  late final Listenable _appBarListenable;
  ValueNotifier<double>? _fallbackTextSizeNotifier;
  late final ValueListenable<double> _textSizeListenable;
  bool _skipDisposeRecord = false;
  final _tabManager = getIt<TabManager>();
  final _hasTextNotifier = ValueNotifier<bool>(false);

  @override
  void initState() {
    super.initState();
    _manager = getIt<SearchManager>();
    _manager.init();

    if (getIt.isRegistered<AppState>()) {
      _textSizeListenable = getIt<AppState>().textSizeNotifier;
    } else {
      _fallbackTextSizeNotifier = ValueNotifier<double>(
        getIt<UserSettings>().textSize,
      );
      _textSizeListenable = _fallbackTextSizeNotifier!;
    }

    _resultsListenable = Listenable.merge([
      _manager.resultsNotifier,
      _manager.isLoadingNotifier,
      _manager.searchErrorNotifier,
      _manager.isExactNotifier,
      _manager.compiledQueryNotifier,
    ]);

    _originalResultsListenable = Listenable.merge([
      _manager.originalResultsNotifier,
      _manager.originalFilteredTotalNotifier,
      _manager.originalHasMoreNotifier,
      _manager.isLoadingNotifier,
      _manager.isBuildingOriginalIndexNotifier,
      _manager.hasSubmittedOriginalSearchNotifier,
      _manager.searchErrorNotifier,
      _manager.isExactNotifier,
    ]);

    _appBarListenable = Listenable.merge([
      _manager.searchModeNotifier,
      _manager.activeResultsModeNotifier,
      _manager.matchingBooksNotifier,
    ]);

    _textController = TextEditingController(text: _manager.currentQuery);
    _hasTextNotifier.value = _manager.currentQuery.isNotEmpty;
    if (_manager.currentQuery.isNotEmpty) {
      _textController.selection = TextSelection.fromPosition(
        TextPosition(offset: _manager.currentQuery.length),
      );
    }

    _focusNode = FocusNode();
    _focusNode.addListener(_onFocusChange);

    _scrollController = ScrollController(
      initialScrollOffset: _manager.scrollOffset,
    );
    _scrollController.addListener(_onScroll);

    _bookScrollController = ScrollController(
      initialScrollOffset: _manager.bookFilterScrollOffset,
    );
    _bookScrollController.addListener(_onBookScroll);

    _textController.addListener(_onTextChanged);
  }

  void _onFocusChange() {
    if (mounted) {
      setState(() {});
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    _manager.scrollOffset = _scrollController.offset;
    if (_manager.activeResultsModeNotifier.value.isOriginal &&
        _scrollController.position.extentAfter < 300 &&
        _manager.originalHasMoreNotifier.value) {
      _manager.loadMoreOriginal();
    }
  }

  void _onBookScroll() {
    _manager.bookFilterScrollOffset = _bookScrollController.offset;
  }

  void _onTextChanged() {
    final text = _textController.text;
    if (_manager.searchModeNotifier.value.isOriginal) {
      final textChanged = _manager.currentQuery != text;
      _hasTextNotifier.value = text.isNotEmpty;
      _manager.onOriginalTextValueChanged(_textController.value);
      if (textChanged) {
        if (_scrollController.hasClients && _scrollController.offset > 0) {
          _scrollController.jumpTo(0.0);
        }
        if (_bookScrollController.hasClients &&
            _bookScrollController.offset > 0) {
          _bookScrollController.jumpTo(0.0);
        }
      }
      return;
    }

    if (_manager.currentQuery == text) return;
    _hasTextNotifier.value = text.isNotEmpty;
    _manager.onQueryChanged(text);
    if (_scrollController.hasClients && _scrollController.offset > 0) {
      _scrollController.jumpTo(0.0);
    }
    if (_bookScrollController.hasClients && _bookScrollController.offset > 0) {
      _bookScrollController.jumpTo(0.0);
    }
  }

  void _cycleInputLanguage() {
    final nextMode = _manager.nextSearchMode();
    _focusNode.unfocus();
    _textController.removeListener(_onTextChanged);
    _textController.value = const TextEditingValue(
      selection: TextSelection.collapsed(offset: 0),
    );
    _hasTextNotifier.value = false;
    _manager.setSearchMode(nextMode);
    _textController.addListener(_onTextChanged);
    if (_scrollController.hasClients && _scrollController.offset > 0) {
      _scrollController.jumpTo(0.0);
    }
    if (_bookScrollController.hasClients && _bookScrollController.offset > 0) {
      _bookScrollController.jumpTo(0.0);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_focusNode.hasFocus) {
        _focusNode.requestFocus();
      }
    });
  }

  void _onCandidateTapped(String candidate) {
    _textController.removeListener(_onTextChanged);
    final updated = _manager.replaceWordAtCursor(
      _textController.value,
      candidate,
    );
    _textController.value = updated;
    _hasTextNotifier.value = updated.text.isNotEmpty;
    _textController.addListener(_onTextChanged);
  }

  void _clearCurrentQuery() {
    _manager.recordCurrentSearchIfHasResults();
    _textController.removeListener(_onTextChanged);
    _textController.value = const TextEditingValue(
      selection: TextSelection.collapsed(offset: 0),
    );
    _hasTextNotifier.value = false;
    _manager.clearSearch();
    _textController.addListener(_onTextChanged);
    if (_scrollController.hasClients && _scrollController.offset > 0) {
      _scrollController.jumpTo(0.0);
    }
    if (_bookScrollController.hasClients && _bookScrollController.offset > 0) {
      _bookScrollController.jumpTo(0.0);
    }
  }

  @override
  void dispose() {
    if (!_skipDisposeRecord) {
      _manager.recordCurrentSearchIfHasResults();
    }
    if (_scrollController.hasClients) {
      _manager.scrollOffset = _scrollController.offset;
    }
    if (_bookScrollController.hasClients) {
      _manager.bookFilterScrollOffset = _bookScrollController.offset;
    }
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _bookScrollController.removeListener(_onBookScroll);
    _bookScrollController.dispose();
    _textController.removeListener(_onTextChanged);
    _textController.dispose();
    _focusNode.removeListener(_onFocusChange);
    _focusNode.dispose();
    _hasTextNotifier.dispose();
    _fallbackTextSizeNotifier?.dispose();
    // Note: Do NOT dispose _manager as it is an application-level singleton
    // preserving search session state across page navigations.
    super.dispose();
  }

  void _navigateToVerse(int bookId, int chapter, int? verse) {
    if (_scrollController.hasClients) {
      _manager.scrollOffset = _scrollController.offset;
    }
    if (_bookScrollController.hasClients) {
      _manager.bookFilterScrollOffset = _bookScrollController.offset;
    }
    _skipDisposeRecord = true;
    _manager.recordCurrentSearchIfHasResults();
    _tabManager.openTab(bookId, chapter, null, verse);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return ListenableBuilder(
      listenable: _appBarListenable,
      builder: (context, child) {
        final inputMode = _manager.searchModeNotifier.value;
        final resultsMode = _manager.activeResultsModeNotifier.value;
        final showBookFilterBar =
            _manager.matchingBooksNotifier.value.length >= 2;
        final bottomHeight = showBookFilterBar ? 48.0 : 2.0;

        return Scaffold(
          appBar: AppBar(
            titleSpacing: 0,
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              tooltip: 'Back',
              onPressed: () {
                if (_scrollController.hasClients) {
                  _manager.scrollOffset = _scrollController.offset;
                }
                if (_bookScrollController.hasClients) {
                  _manager.bookFilterScrollOffset =
                      _bookScrollController.offset;
                }
                Navigator.of(context).pop();
              },
            ),
            title: _buildSearchField(theme, inputMode),
            actions: _buildAppBarActions(colorScheme, inputMode),
            bottom: PreferredSize(
              preferredSize: Size.fromHeight(bottomHeight),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (showBookFilterBar) _buildScopeFilterBar(colorScheme),
                  ValueListenableBuilder<bool>(
                    valueListenable: _manager.isLoadingNotifier,
                    builder: (context, isLoading, child) {
                      return ValueListenableBuilder<bool>(
                        valueListenable:
                            _manager.isBuildingOriginalIndexNotifier,
                        builder: (context, isBuilding, child) {
                          return (isLoading || isBuilding)
                              ? const LinearProgressIndicator(minHeight: 2)
                              : const SizedBox(height: 2);
                        },
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
          body: SafeArea(
            top: false,
            child: Column(
              children: [
                Expanded(
                  child: ValueListenableBuilder<double>(
                    valueListenable: _textSizeListenable,
                    builder: (context, currentTextSize, child) {
                      return ValueListenableBuilder<bool>(
                        valueListenable: _hasTextNotifier,
                        builder: (context, hasText, child) {
                          if (!hasText) {
                            return _buildEmptyQueryView();
                          }
                          if (resultsMode.isOriginal) {
                            return _buildOriginalResultsView(
                              resultsMode,
                              currentTextSize,
                            );
                          }
                          return _buildResultsView(currentTextSize);
                        },
                      );
                    },
                  ),
                ),
                if (inputMode.isOriginal && _focusNode.hasFocus)
                  HebrewGreekKeyboard(
                    controller: _textController,
                    backgroundColor: colorScheme.brightness == Brightness.dark
                        ? colorScheme.surfaceContainerLow
                        : colorScheme.surfaceContainerHigh,
                    keyColor: colorScheme.brightness == Brightness.dark
                        ? colorScheme.surfaceContainerHigh
                        : colorScheme.surfaceContainerLowest,
                    keyTextColor: colorScheme.onSurface,
                    keyBorderColor: colorScheme.outlineVariant,
                    isHebrew: inputMode == SearchMode.hebrew,
                    fixFinalForms: fixFinalForms,
                    candidatesNotifier: _manager.candidatesNotifier,
                    onCandidateTapped: _onCandidateTapped,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildSearchField(ThemeData theme, SearchMode inputMode) {
    final hintStyle = TextStyle(
      fontSize: 20,
      color: theme.textTheme.bodyMedium?.color?.withAlpha(120),
    );

    if (!inputMode.isOriginal) {
      return Directionality(
        textDirection: TextDirection.ltr,
        child: TextField(
          key: ValueKey(inputMode),
          controller: _textController,
          focusNode: _focusNode,
          autofocus: _manager.currentQuery.isEmpty,
          textInputAction: TextInputAction.search,
          style: const TextStyle(fontSize: 20),
          decoration: InputDecoration(
            hintText: 'Search verses',
            border: InputBorder.none,
            hintStyle: hintStyle,
          ),
          onSubmitted: (query) => _manager.submitSearch(query),
        ),
      );
    }

    final fontFamily = fontFamilyForLanguage(inputMode.language!);
    return Directionality(
      textDirection: inputMode.isRtl ? TextDirection.rtl : TextDirection.ltr,
      child: TextField(
        key: ValueKey(inputMode),
        controller: _textController,
        focusNode: _focusNode,
        autofocus: _manager.currentQuery.isEmpty,
        readOnly: true,
        showCursor: true,
        textInputAction: TextInputAction.search,
        style: TextStyle(fontFamily: fontFamily, fontSize: 20),
        decoration: InputDecoration(
          hintText: inputMode == SearchMode.hebrew
              ? 'Search Hebrew'
              : 'Search Greek',
          border: InputBorder.none,
          hintStyle: hintStyle,
        ),
        onTapOutside: (_) {
          // Prevent desktop platforms from dropping focus when tapping virtual
          // keyboard keys.
        },
        onSubmitted: (query) {
          _manager.submitOriginalSearch(query);
          _focusNode.unfocus();
        },
      ),
    );
  }

  List<Widget> _buildAppBarActions(
    ColorScheme colorScheme,
    SearchMode inputMode,
  ) {
    return [
      _buildExactPill(colorScheme),
      _buildInputLanguageButton(inputMode),
      ValueListenableBuilder<bool>(
        valueListenable: _hasTextNotifier,
        builder: (context, hasText, child) {
          if (!hasText) return const SizedBox.shrink();
          return IconButton(
            icon: const Icon(Icons.clear),
            tooltip: 'Clear',
            onPressed: _clearCurrentQuery,
          );
        },
      ),
    ];
  }

  Widget _buildInputLanguageButton(SearchMode inputMode) {
    final (icon, tooltip) = switch (inputMode) {
      SearchMode.english => (Icons.abc, 'Switch to Hebrew'),
      SearchMode.hebrew => (CustomIcons.aleph, 'Switch to Greek'),
      SearchMode.greek => (CustomIcons.alpha, 'Switch to English'),
    };
    return IconButton(
      icon: Icon(icon, size: inputMode == SearchMode.english ? 28 : 20),
      tooltip: tooltip,
      onPressed: _cycleInputLanguage,
    );
  }

  Widget _buildExactPill(ColorScheme colorScheme) {
    return ValueListenableBuilder<bool>(
      valueListenable: _manager.isExactNotifier,
      builder: (context, isExact, child) {
        return Padding(
          padding: const EdgeInsets.only(left: 12.0, right: 4.0),
          child: FilterChip(
            selected: isExact,
            showCheckmark: false,
            label: const Text('Exact'),
            tooltip: 'Match exact phrase or word',
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            labelPadding: const EdgeInsets.symmetric(horizontal: 4.0),
            padding: EdgeInsets.zero,
            labelStyle: TextStyle(
              fontSize: 12,
              fontWeight: isExact ? FontWeight.bold : FontWeight.w500,
            ),
            onSelected: (val) {
              _manager.setExactMatch(val);
              if (_scrollController.hasClients) {
                _scrollController.jumpTo(0.0);
              }
            },
          ),
        );
      },
    );
  }

  Widget _buildScopeFilterBar(ColorScheme colorScheme) {
    return ValueListenableBuilder<List<BookMatch>>(
      valueListenable: _manager.matchingBooksNotifier,
      builder: (context, matchingBooks, child) {
        return ValueListenableBuilder<int?>(
          valueListenable: _manager.selectedBookIdNotifier,
          builder: (context, selectedBookId, child) {
            return SizedBox(
              height: 46,
              child: SingleChildScrollView(
                controller: _bookScrollController,
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16.0,
                  vertical: 4.0,
                ),
                child: Row(
                  children: [
                    ChoiceChip(
                      label: const Text('All'),
                      selected: selectedBookId == null,
                      onSelected: (_) {
                        _manager.selectBook(null);
                        if (_scrollController.hasClients) {
                          _scrollController.jumpTo(0.0);
                        }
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
                          _manager.selectBook(selected ? match.bookId : null);
                          if (_scrollController.hasClients) {
                            _scrollController.jumpTo(0.0);
                          }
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
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildEmptyQueryView() {
    final colorScheme = Theme.of(context).colorScheme;
    return ValueListenableBuilder<List<String>>(
      valueListenable: _manager.recentSearchesNotifier,
      builder: (context, recents, child) {
        if (recents.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(32.0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.search,
                    size: 48,
                    color: Theme.of(
                      context,
                    ).textTheme.bodySmall?.color?.withAlpha(120),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Search the Bible',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Type words or a phrase to search across all 66 books.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      color: Theme.of(context).textTheme.bodySmall?.color,
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        return ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.symmetric(vertical: 16.0),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Recent Searches',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  TextButton(
                    onPressed: _manager.clearRecentSearches,
                    child: const Text('Clear all'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            for (final query in recents)
              _buildRecentSearchItem(query, colorScheme),
          ],
        );
      },
    );
  }

  Widget _buildRecentSearchItem(String query, ColorScheme colorScheme) {
    final detectedMode = detectSearchMode(query);
    final isOriginal = detectedMode.isOriginal;
    final fontFamily = isOriginal
        ? fontFamilyForLanguage(detectedMode.language!)
        : null;

    return Dismissible(
      key: ValueKey('recent_search_$query'),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        color: colorScheme.errorContainer,
        child: Icon(
          Icons.delete_outline,
          color: colorScheme.onErrorContainer,
        ),
      ),
      onDismissed: (_) => _manager.removeRecentSearch(query),
      child: ListTile(
        leading: const Icon(Icons.history, size: 20),
        title: Text(
          query,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textDirection: detectedMode.isRtl
              ? TextDirection.rtl
              : TextDirection.ltr,
          textAlign: TextAlign.left,
          style: fontFamily != null ? TextStyle(fontFamily: fontFamily) : null,
        ),
        trailing: IconButton(
          icon: const Icon(Icons.close, size: 18),
          tooltip: 'Remove from history',
          onPressed: () => _manager.removeRecentSearch(query),
        ),
        onTap: () {
          _textController.removeListener(_onTextChanged);
          _hasTextNotifier.value = query.isNotEmpty;
          _textController.text = query;
          _textController.selection = TextSelection.fromPosition(
            TextPosition(offset: query.length),
          );
          _textController.addListener(_onTextChanged);
          _manager.selectRecentSearch(query);
          if (detectedMode.isOriginal) {
            _focusNode.unfocus();
          }
          if (_scrollController.hasClients && _scrollController.offset > 0) {
            _scrollController.jumpTo(0.0);
          }
          if (_bookScrollController.hasClients &&
              _bookScrollController.offset > 0) {
            _bookScrollController.jumpTo(0.0);
          }
        },
      ),
    );
  }

  Widget _buildOriginalResultsView(SearchMode mode, double currentTextSize) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: _originalResultsListenable,
      builder: (context, child) {
        final searchError = _manager.searchErrorNotifier.value;
        final isLoading = _manager.isLoadingNotifier.value;
        final isBuilding = _manager.isBuildingOriginalIndexNotifier.value;
        final hasSubmitted = _manager.hasSubmittedOriginalSearchNotifier.value;
        final results = _manager.originalResultsNotifier.value;
        final totalFiltered = _manager.originalFilteredTotalNotifier.value;
        final hasMore = _manager.originalHasMoreNotifier.value;

        if (searchError != null) {
          return _buildErrorView(searchError);
        }
        if (!isLoading && _manager.isQueryTooShort) {
          return _buildTooShortView();
        }
        if (isBuilding) {
          return const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(),
                SizedBox(height: 16),
                Text('Preparing Hebrew & Greek index...'),
              ],
            ),
          );
        }
        if (isLoading) {
          return const Center(child: CircularProgressIndicator());
        }
        if (!hasSubmitted) {
          return const SizedBox.shrink();
        }
        if (results.isEmpty) {
          return _buildNoResultsView();
        }

        if (getIt.isRegistered<AppState>()) {
          return ValueListenableBuilder<bool>(
            valueListenable: getIt<AppState>().useBritishSpellingNotifier,
            builder: (context, useBritish, child) {
              return _buildOriginalListView(
                theme: theme,
                mode: mode,
                currentTextSize: currentTextSize,
                results: results,
                totalFiltered: totalFiltered,
                hasMore: hasMore,
                useBritish: useBritish,
              );
            },
          );
        }

        return _buildOriginalListView(
          theme: theme,
          mode: mode,
          currentTextSize: currentTextSize,
          results: results,
          totalFiltered: totalFiltered,
          hasMore: hasMore,
          useBritish: false,
        );
      },
    );
  }

  Widget _buildOriginalListView({
    required ThemeData theme,
    required SearchMode mode,
    required double currentTextSize,
    required List<Reference> results,
    required int totalFiltered,
    required bool hasMore,
    required bool useBritish,
  }) {
    final fontFamily = fontFamilyForLanguage(mode.language!);
    final isExact = _manager.submittedOriginalExact;
    final wordsKey = (_manager.submittedOriginalWords.toList()..sort()).join(
      '|',
    );

    return ListView.builder(
      controller: _scrollController,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: results.length + 1 + (hasMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 16.0,
              vertical: 8.0,
            ),
            child: Text(
              '$totalFiltered ${totalFiltered == 1 ? 'verse' : 'verses'} found${isExact ? ' (exact)' : ''}',
              style: TextStyle(
                fontSize: 12,
                color: theme.textTheme.bodySmall?.color,
              ),
            ),
          );
        }

        if (hasMore && index == results.length + 1) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 12.0),
            child: Center(
              child: TextButton(
                onPressed: _manager.loadMoreOriginal,
                child: Text(
                  'Load more (${results.length} of $totalFiltered)',
                ),
              ),
            ),
          );
        }

        final ref = results[index - 1];
        return _buildOriginalVerseTile(
          theme: theme,
          mode: mode,
          ref: ref,
          fontFamily: fontFamily,
          baseTextSize: currentTextSize,
          wordsKey: wordsKey,
          isExact: isExact,
          useBritish: useBritish,
        );
      },
    );
  }

  Widget _buildOriginalVerseTile({
    required ThemeData theme,
    required SearchMode mode,
    required Reference ref,
    required String fontFamily,
    required double baseTextSize,
    required String wordsKey,
    required bool isExact,
    required bool useBritish,
  }) {
    final bookName = bookIdToFullNameMap[ref.bookId] ?? '';
    final formattedReference = '$bookName ${ref.chapter}:${ref.verse}';
    final isRtl = mode.isRtl;

    return FutureBuilder<VerseDisplayContent>(
      key: ValueKey('${ref.packedVerse}_${wordsKey}_${isExact}_$useBritish'),
      future: _manager.getOriginalVerseContent(
        ref,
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
                _manager.getOriginalVerseContent(
                  ref,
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
                        mode.language!,
                      ),
                      height: 1.4,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            onTap: () {
              showVerseReferenceModal(
                context: context,
                reference: ref,
                initialNormalizedWords: _manager.submittedOriginalWords,
                initialMatchPrefix: !_manager.submittedOriginalExact,
                onOpenInReader: () =>
                    _navigateToVerse(ref.bookId, ref.chapter, ref.verse),
              );
            },
          );
        }

        return const SizedBox(height: 80);
      },
    );
  }

  Widget _buildResultsView(double currentTextSize) {
    return ListenableBuilder(
      listenable: _resultsListenable,
      builder: (context, child) {
        final searchError = _manager.searchErrorNotifier.value;
        final isLoading = _manager.isLoadingNotifier.value;
        final results = _manager.resultsNotifier.value;
        final isExact = _manager.isExactNotifier.value;
        final compiledQuery = _manager.compiledQueryNotifier.value;

        if (searchError != null) {
          return _buildErrorView(searchError);
        }
        if (!isLoading && _manager.isQueryTooShort) {
          return _buildTooShortView();
        }
        if (!isLoading && results.isEmpty) {
          return _buildNoResultsView();
        }

        return ListView.builder(
          controller: _scrollController,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          itemCount: results.isEmpty ? 0 : results.length + 1,
          itemBuilder: (context, index) {
            // Results count header
            if (index == 0) {
              return Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16.0,
                  vertical: 8.0,
                ),
                child: Text(
                  '${results.length} ${results.length == 1 ? 'verse' : 'verses'} found${isExact ? ' (exact)' : ''}',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).textTheme.bodySmall?.color,
                  ),
                ),
              );
            }

            final item = results[index - 1];
            return _buildSearchResultTile(item, compiledQuery, currentTextSize);
          },
        );
      },
    );
  }

  Widget _buildSearchResultTile(
    SearchResult item,
    CompiledSearchQuery? compiledQuery,
    double textSize,
  ) {
    final ref = item.reference;
    final bookName = bookIdToFullNameMap[ref.bookId] ?? '';
    final refTitle = '$bookName ${ref.chapter}:${ref.verse}';
    final spans = item.matchSpans.isNotEmpty
        ? item.matchSpans
        : (compiledQuery?.computeSpans(item.text) ?? const []);

    return ListTile(
      title: Text(
        refTitle,
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 4.0),
        child: Text.rich(
          _buildHighlightedTextSpan(item.text, spans),
          style: TextStyle(fontSize: textSize, height: 1.35),
        ),
      ),
      onTap: () => _navigateToVerse(ref.bookId, ref.chapter, ref.verse),
    );
  }

  TextSpan _buildHighlightedTextSpan(String text, List<(int, int)> spans) {
    if (spans.isEmpty) {
      return TextSpan(text: text);
    }

    final children = <TextSpan>[];
    int currentIndex = 0;
    final highlightColor = Theme.of(context).colorScheme.primary;

    for (final (start, end) in spans) {
      if (start > currentIndex && start <= text.length) {
        children.add(TextSpan(text: text.substring(currentIndex, start)));
      }
      if (start < text.length) {
        final actualEnd = end.clamp(0, text.length);
        if (actualEnd > start) {
          children.add(
            TextSpan(
              text: text.substring(start, actualEnd),
              style: TextStyle(
                color: highlightColor,
                fontWeight: FontWeight.bold,
              ),
            ),
          );
          currentIndex = actualEnd;
        }
      }
    }

    if (currentIndex < text.length) {
      children.add(TextSpan(text: text.substring(currentIndex)));
    }

    return TextSpan(children: children);
  }

  Widget _buildErrorView(String message) {
    final colorScheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, size: 48, color: colorScheme.error),
            const SizedBox(height: 16),
            Text(
              'Search failed',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: Theme.of(context).textTheme.bodySmall?.color,
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.tonal(
              onPressed: _manager.retrySearch,
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTooShortView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.short_text,
              size: 48,
              color: Theme.of(
                context,
              ).textTheme.bodySmall?.color?.withAlpha(120),
            ),
            const SizedBox(height: 16),
            Text(
              'Type at least 2 characters',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              'Or enable Exact to search for a single character.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: Theme.of(context).textTheme.bodySmall?.color,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNoResultsView() {
    final isExact = _manager.isExactNotifier.value;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.search_off_outlined,
              size: 48,
              color: Theme.of(
                context,
              ).textTheme.bodySmall?.color?.withAlpha(120),
            ),
            const SizedBox(height: 16),
            Text(
              isExact ? 'No exact matches found' : 'No verses found',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
            if (isExact) ...[
              const SizedBox(height: 8),
              Text(
                'Try turning off Exact match or checking your spelling.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: Theme.of(context).textTheme.bodySmall?.color,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
