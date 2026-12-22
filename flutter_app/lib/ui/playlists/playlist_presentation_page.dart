import 'dart:developer';

import 'package:bsb/app_state.dart';
import 'package:bsb/core/font_scale.dart';
import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/infrastructure/playlist_models.dart';
import 'package:bsb/infrastructure/playlist_service.dart';
import 'package:bsb/infrastructure/reference.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/ui/playlists/playlist_editor_page.dart';
import 'package:bsb/ui/playlists/widgets/passage_trim_helper.dart';
import 'package:bsb/ui/shared/markdown_style.dart';
import 'package:bsb/ui/shared/scripture_paragraph_style.dart';
import 'package:bsb/ui/shared/zoom_wrapper.dart';
import 'package:bsb/ui/tabs/tab_manager.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:scripture/scripture.dart';
import 'package:scripture/usfm.dart';
import 'package:url_launcher/url_launcher.dart';

export 'package:bsb/ui/playlists/widgets/passage_trim_helper.dart'
    show stripFootnotesFromLines;

class PlaylistPresentationPage extends StatefulWidget {
  final Playlist? playlist;
  final String? playlistId;
  final AppState? appState;
  final bool embedded;
  final VoidCallback? onToggleDistractionFree;

  const PlaylistPresentationPage({
    super.key,
    this.playlist,
    this.playlistId,
    this.appState,
    this.embedded = false,
    this.onToggleDistractionFree,
  }) : assert(playlist != null || playlistId != null);

  @override
  State<PlaylistPresentationPage> createState() =>
      _PlaylistPresentationPageState();
}

class _PlaylistPresentationPageState extends State<PlaylistPresentationPage> {
  final _dbHelper = getIt<DatabaseHelper>();
  late final AppState? _appState;
  Playlist? _playlist;
  bool _isDistractionFree = false;

  final Map<String, List<UsfmLine>> _passageCache = {};
  final _selectionController = ScriptureSelectionController();
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _playlist = widget.playlist;
    _appState =
        widget.appState ??
        (getIt.isRegistered<AppState>() ? getIt<AppState>() : null);
    if (getIt.isRegistered<PlaylistService>()) {
      getIt<PlaylistService>().changeNotifier.addListener(
        _onPlaylistServiceChanged,
      );
    }
    _appState?.useBritishSpellingNotifier.addListener(_onLocalizationChanged);
    _initPlaylist();
  }

  void _onLocalizationChanged() {
    if (!mounted) return;
    setState(() {
      _passageCache.clear();
      _isLoading = true;
    });
    _loadPassages();
  }

  Future<void> _initPlaylist() async {
    if (widget.playlist != null) {
      _playlist = widget.playlist;
      await _loadPassages();
    } else if (widget.playlistId != null &&
        getIt.isRegistered<PlaylistService>()) {
      final p = await getIt<PlaylistService>().getPlaylist(widget.playlistId!);
      if (mounted) {
        setState(() {
          _playlist = p;
        });
        if (p != null) {
          await _loadPassages();
        } else {
          setState(() => _isLoading = false);
        }
      }
    }
  }

  Future<void> _onPlaylistServiceChanged() async {
    final id = _playlist?.id ?? widget.playlistId ?? widget.playlist?.id;
    if (id != null && getIt.isRegistered<PlaylistService>()) {
      final updated = await getIt<PlaylistService>().getPlaylist(id);
      if (!mounted) return;
      if (updated == null) {
        setState(() {
          _playlist = null;
          _passageCache.clear();
          _isLoading = false;
        });
        return;
      }
      setState(() {
        _playlist = updated;
        _passageCache.clear();
        _isLoading = true;
      });
      await _loadPassages();
    }
  }

  @override
  void didUpdateWidget(covariant PlaylistPresentationPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.playlist != oldWidget.playlist ||
        widget.playlistId != oldWidget.playlistId) {
      _passageCache.clear();
      _isLoading = true;
      _initPlaylist();
    }
  }

  double _maxTopInset = 0.0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final topInset = MediaQuery.paddingOf(context).top;
    if (topInset > _maxTopInset) {
      _maxTopInset = topInset;
    }
  }

  @override
  void dispose() {
    if (getIt.isRegistered<PlaylistService>()) {
      getIt<PlaylistService>().changeNotifier.removeListener(
        _onPlaylistServiceChanged,
      );
    }
    _appState?.useBritishSpellingNotifier.removeListener(
      _onLocalizationChanged,
    );
    _selectionController.dispose();
    if (!widget.embedded && _isDistractionFree) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    super.dispose();
  }

  Future<void> _loadPassages() async {
    final currentPlaylist = _playlist;
    if (currentPlaylist == null) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }
    for (final item in currentPlaylist.items) {
      if (item.isReference && item.reference != null) {
        try {
          final lines = await _dbHelper.getRange(item.reference!);
          _passageCache[item.id] = trimPassageLines(
            lines,
            item.startWordId,
            item.endWordId,
          );
        } catch (e) {
          log('Error loading passage for ${item.reference}: $e');
        }
      }
    }
    if (mounted) {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _openEditor() async {
    if (_playlist == null) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => PlaylistEditorPage(playlist: _playlist!),
      ),
    );
  }

  void _toggleDistractionFree() {
    setState(() {
      _isDistractionFree = !_isDistractionFree;
    });
    if (_isDistractionFree) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
  }

  void _exitDistractionFree() {
    setState(() {
      _isDistractionFree = false;
    });
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  void _openInBibleTab(Reference ref) {
    if (getIt.isRegistered<TabManager>()) {
      getIt<TabManager>().openTab(ref.bookId, ref.chapter, null, ref.verse);
      if (!widget.embedded) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final appState = _appState;
    final theme = Theme.of(context);
    final topPadding = _maxTopInset + kToolbarHeight + 16.0;
    final double baseTextSize =
        appState?.textSizeNotifier.value ?? FontScale.defaultBaseSize;
    final bool defaultIsRed =
        appState?.wordsOfJesusInRedNotifier.value ?? false;
    final bool defaultAddedItalics =
        appState?.addedWordsInItalicsNotifier.value ?? false;

    Widget buildContent(
      double currentTextSize,
      bool isRed,
      bool addedWordsInItalics,
    ) {
      if (_isLoading) {
        return const Center(child: CircularProgressIndicator());
      }
      if (_playlist == null) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(32.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.playlist_remove_rounded,
                  size: 56,
                  color: theme.colorScheme.onSurfaceVariant.withValues(
                    alpha: 0.6,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Playlist not found',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'This playlist may have been deleted.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        );
      }
      final items = _playlist!.items;
      return items.isEmpty
          ? Center(
              child: Text(
                'No passages or notes in this playlist yet.',
                style: theme.textTheme.bodyMedium,
              ),
            )
          : ListView.separated(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: topPadding,
                bottom: 40,
              ),
              itemCount: items.length,
              separatorBuilder: (context, index) => const SizedBox(height: 32),
              itemBuilder: (context, index) {
                final item = items[index];
                if (item.isReference) {
                  return _buildPassageView(
                    context: context,
                    item: item,
                    textSize: currentTextSize,
                    isRed: isRed,
                    addedWordsInItalics: addedWordsInItalics,
                  );
                } else {
                  return _buildNoteView(context, item, currentTextSize);
                }
              },
            );
    }

    Widget contentBody;
    if (appState != null) {
      contentBody = ValueListenableBuilder<double>(
        valueListenable: appState.textSizeNotifier,
        builder: (context, currentSize, _) {
          return ValueListenableBuilder<bool>(
            valueListenable: appState.wordsOfJesusInRedNotifier,
            builder: (context, isRed, _) {
              return ValueListenableBuilder<bool>(
                valueListenable: appState.addedWordsInItalicsNotifier,
                builder: (context, addedWordsInItalics, _) {
                  return ZoomWrapper(
                    initialScale: currentSize,
                    minScale: FontScale.minBaseSize,
                    maxScale: FontScale.maxBaseSize,
                    onScaleChanged: (newScale) {
                      appState.setTextSize(newScale);
                    },
                    builder: (context, scale) =>
                        buildContent(scale, isRed, addedWordsInItalics),
                  );
                },
              );
            },
          );
        },
      );
    } else {
      contentBody = buildContent(
        baseTextSize,
        defaultIsRed,
        defaultAddedItalics,
      );
    }

    final bodyContent = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.embedded
          ? widget.onToggleDistractionFree
          : _toggleDistractionFree,
      child: SafeArea(top: false, bottom: true, child: contentBody),
    );

    if (widget.embedded) {
      return bodyContent;
    }

    return PopScope(
      canPop: !_isDistractionFree,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _isDistractionFree) {
          _exitDistractionFree();
        }
      },
      child: Scaffold(
        extendBodyBehindAppBar: true,
        appBar: PreferredSize(
          preferredSize: const Size.fromHeight(kToolbarHeight),
          child: AnimatedSlide(
            offset: _isDistractionFree ? const Offset(0, -1) : Offset.zero,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeInOut,
            child: AnimatedOpacity(
              opacity: _isDistractionFree ? 0.0 : 1.0,
              duration: const Duration(milliseconds: 250),
              child: IgnorePointer(
                ignoring: _isDistractionFree,
                child: ExcludeSemantics(
                  excluding: _isDistractionFree,
                  child: AppBar(
                    title: Text(_playlist?.title ?? ''),
                    actions: [
                      IconButton(
                        icon: const Icon(Icons.edit_outlined),
                        tooltip: 'Edit playlist',
                        onPressed: _playlist == null ? null : _openEditor,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        body: bodyContent,
      ),
    );
  }

  Widget _buildPassageView({
    required BuildContext context,
    required PlaylistItem item,
    required double textSize,
    required bool isRed,
    required bool addedWordsInItalics,
  }) {
    final theme = Theme.of(context);
    final ref = item.reference!;
    final lines = _passageCache[item.id] ?? [];
    final titleStyle = theme.textTheme.bodyMedium?.copyWith(
      fontSize: textSize,
      fontWeight: FontWeight.bold,
      color: theme.colorScheme.onSurface,
    );

    final VoidCallback? toggleDistraction = widget.embedded
        ? widget.onToggleDistractionFree
        : _toggleDistractionFree;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: toggleDistraction,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Passage Title (Left aligned)
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Text(
                  ref.toString(),
                  textAlign: TextAlign.left,
                  style: titleStyle,
                ),
              ),
              IconButton(
                icon: const Icon(Icons.open_in_new, size: 20),
                tooltip: 'Open in Bible Reader tab',
                onPressed: () => _openInBibleTab(ref),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Scripture Text
          if (lines.isEmpty)
            Padding(
              padding: const EdgeInsets.all(8.0),
              child: Text(
                'Unable to load scripture for $ref',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontStyle: FontStyle.italic,
                ),
              ),
            )
          else
            UsfmWidget(
              verseLines: lines,
              selectionController: _selectionController,
              showSelectionHandles: false,
              showHeadings: false,
              showVerseNumbers: true,
              onTapWhitespace: toggleDistraction,
              onWordTapped: (_) => toggleDistraction?.call(),
              styleBuilder: (format) => buildScriptureParagraphStyle(
                context,
                format: format,
                baseStyle: theme.textTheme.bodyMedium!.copyWith(
                  fontSize: textSize,
                  height: 1.5,
                ),
                wordsOfJesusInRed: isRed,
                addedWordsInItalics: addedWordsInItalics,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildNoteView(
    BuildContext context,
    PlaylistItem item,
    double textSize,
  ) {
    final theme = Theme.of(context);
    final hasTitle =
        item.noteTitle != null && item.noteTitle!.trim().isNotEmpty;
    final noteTitle = hasTitle ? item.noteTitle!.trim() : null;
    final noteColor = theme.colorScheme.primary;
    final titleStyle = theme.textTheme.bodyMedium?.copyWith(
      fontSize: textSize,
      fontWeight: FontWeight.bold,
      color: noteColor,
    );

    final VoidCallback? toggleDistraction = widget.embedded
        ? widget.onToggleDistractionFree
        : _toggleDistractionFree;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: toggleDistraction,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Note Title (Left aligned)
          if (noteTitle != null) ...[
            Text(noteTitle, textAlign: TextAlign.left, style: titleStyle),
            const SizedBox(height: 8),
          ],
          MarkdownBody(
            data: item.noteText ?? '',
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
              blockquote: theme.textTheme.bodyMedium?.copyWith(
                fontSize: textSize * 0.95,
                color: noteColor,
              ),
              listBullet: theme.textTheme.bodyMedium?.copyWith(
                color: noteColor,
              ),
            ),
          ),
        ],
      ),
    );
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
