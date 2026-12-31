import 'dart:async';
import 'dart:developer';

import 'package:bsb/app_state.dart';
import 'package:bsb/core/font_scale.dart';
import 'package:bsb/infrastructure/annotation_models.dart';
import 'package:bsb/infrastructure/annotation_service.dart';
import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/infrastructure/playlist_models.dart';
import 'package:bsb/infrastructure/playlist_service.dart';
import 'package:bsb/infrastructure/reference.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/ui/playlists/playlist_editor_page.dart';
import 'package:bsb/ui/playlists/widgets/passage_trim_helper.dart';
import 'package:bsb/ui/playlists/widgets/playlist_note_markdown_view.dart';
import 'package:bsb/ui/settings/user_settings.dart';
import 'package:bsb/ui/shared/scripture_paragraph_style.dart';
import 'package:bsb/ui/shared/zoom_wrapper.dart';
import 'package:bsb/ui/tabs/tab_manager.dart';
import 'package:bsb/ui/text/note_viewer_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:scripture/scripture.dart';
import 'package:scripture/usfm.dart';

export 'package:bsb/ui/playlists/widgets/passage_trim_helper.dart'
    show stripFootnotesFromLines;

class PlaylistPresentationPage extends StatefulWidget {
  final Playlist? playlist;
  final String? playlistId;
  final AppState? appState;
  final bool embedded;
  final bool isTabActive;
  final double? initialScrollOffset;
  final ValueChanged<double>? onScrollOffsetChanged;
  final VoidCallback? onToggleDistractionFree;

  const PlaylistPresentationPage({
    super.key,
    this.playlist,
    this.playlistId,
    this.appState,
    this.embedded = false,
    this.isTabActive = true,
    this.initialScrollOffset,
    this.onScrollOffsetChanged,
    this.onToggleDistractionFree,
  }) : assert(playlist != null || playlistId != null);

  @override
  State<PlaylistPresentationPage> createState() =>
      _PlaylistPresentationPageState();
}

class _PlaylistPresentationPageState extends State<PlaylistPresentationPage> {
  final _dbHelper = getIt<DatabaseHelper>();
  late final AppState? _appState;
  late final AnnotationService? _annotationService;
  Playlist? _playlist;
  bool _isDistractionFree = false;

  final Map<String, PreparedPlaylistPassage> _passageCache = {};
  Map<(int, int), List<Highlight>> _chapterHighlights = {};
  Map<(int, int), List<Note>> _chapterNotes = {};
  int _annotationLoadGeneration = 0;
  bool _localShowHighlights = true;
  final _selectionController = ScriptureSelectionController();
  final _scrollController = ScrollController();
  Timer? _scrollRestoreTimer;
  bool _isLoading = true;
  bool _needsScrollRestore = false;
  double? _pendingScrollOffset;
  double _lastSavedScrollOffset = 0.0;
  bool _hasLoadedOrScrolled = false;
  bool _playlistDirty = false;
  bool _localizationDirty = false;
  bool _annotationsDirty = false;

  @override
  void initState() {
    super.initState();
    _playlist = widget.playlist;
    final initialOffset = widget.initialScrollOffset;
    if (initialOffset != null && initialOffset > 0.5) {
      _pendingScrollOffset = initialOffset;
      _needsScrollRestore = true;
      _lastSavedScrollOffset = initialOffset;
    }
    _appState =
        widget.appState ??
        (getIt.isRegistered<AppState>() ? getIt<AppState>() : null);
    _annotationService = getIt.isRegistered<AnnotationService>()
        ? getIt<AnnotationService>()
        : null;
    _localShowHighlights = getIt.isRegistered<UserSettings>()
        ? getIt<UserSettings>().showHighlightsInPlaylists
        : true;
    if (getIt.isRegistered<PlaylistService>()) {
      getIt<PlaylistService>().changeNotifier.addListener(
        _onPlaylistServiceChanged,
      );
    }
    _annotationService?.changeNotifier.addListener(_onAnnotationsChanged);
    _appState?.useBritishSpellingNotifier.addListener(_onLocalizationChanged);
    _initPlaylist();
  }

  void _prepareScrollRestoreForReload() {
    if (!_needsScrollRestore && _hasLoadedOrScrolled) {
      final offset = _scrollController.hasClients
          ? _scrollController.offset.clamp(0.0, double.infinity)
          : _lastSavedScrollOffset;
      _lastSavedScrollOffset = offset;
      if (offset > 0.5) {
        _pendingScrollOffset = offset;
        _needsScrollRestore = true;
      }
    }
  }

  void _onLocalizationChanged() {
    if (!mounted) return;
    if (!widget.isTabActive) {
      _localizationDirty = true;
      return;
    }
    _prepareScrollRestoreForReload();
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

  void _onAnnotationsChanged() {
    if (!mounted) return;
    if (!widget.isTabActive) {
      _annotationsDirty = true;
      return;
    }
    unawaited(_loadAnnotations());
  }

  Future<void> _onPlaylistServiceChanged() async {
    if (!mounted) return;
    if (!widget.isTabActive) {
      _playlistDirty = true;
      return;
    }
    await _reloadFromPlaylistService();
  }

  Future<void> _reloadFromPlaylistService() async {
    final id = _playlist?.id ?? widget.playlistId ?? widget.playlist?.id;
    if (id != null && getIt.isRegistered<PlaylistService>()) {
      final updated = await getIt<PlaylistService>().getPlaylist(id);
      if (!mounted) return;
      if (updated == null) {
        _scrollRestoreTimer?.cancel();
        _scrollRestoreTimer = null;
        _needsScrollRestore = false;
        _pendingScrollOffset = null;
        setState(() {
          _playlist = null;
          _passageCache.clear();
          _isLoading = false;
        });
        return;
      }
      _prepareScrollRestoreForReload();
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
    if (oldWidget.isTabActive && !widget.isTabActive) {
      _saveScrollOffset();
      _selectionController.clear();
    } else if (!oldWidget.isTabActive && widget.isTabActive) {
      if (_playlistDirty) {
        _playlistDirty = false;
        _localizationDirty = false;
        _annotationsDirty = false;
        unawaited(_reloadFromPlaylistService());
      } else if (_localizationDirty) {
        _localizationDirty = false;
        _annotationsDirty = false;
        _prepareScrollRestoreForReload();
        setState(() {
          _passageCache.clear();
          _isLoading = true;
        });
        unawaited(_loadPassages());
      } else if (_annotationsDirty) {
        _annotationsDirty = false;
        unawaited(_loadAnnotations());
      }
    }
    if (widget.playlist != oldWidget.playlist ||
        widget.playlistId != oldWidget.playlistId) {
      _scrollRestoreTimer?.cancel();
      _scrollRestoreTimer = null;
      _playlistDirty = false;
      _localizationDirty = false;
      _annotationsDirty = false;
      _hasLoadedOrScrolled = false;
      _passageCache.clear();
      _chapterHighlights = {};
      _chapterNotes = {};
      _isLoading = true;
      final initialOffset = widget.initialScrollOffset;
      if (initialOffset != null && initialOffset > 0.5) {
        _pendingScrollOffset = initialOffset;
        _needsScrollRestore = true;
        _lastSavedScrollOffset = initialOffset;
      } else {
        _pendingScrollOffset = null;
        _needsScrollRestore = false;
        _lastSavedScrollOffset = 0.0;
      }
      _initPlaylist();
    }
  }

  void _saveScrollOffset() {
    if (_needsScrollRestore) return;
    if (_scrollController.hasClients) {
      _lastSavedScrollOffset = _scrollController.offset.clamp(
        0.0,
        double.infinity,
      );
      _hasLoadedOrScrolled = true;
    }
    if (_hasLoadedOrScrolled) {
      widget.onScrollOffsetChanged?.call(_lastSavedScrollOffset);
    }
  }

  void _scheduleScrollRestore([
    int attempt = 0,
    double previousMaxScroll = -1.0,
  ]) {
    final targetOffset = _pendingScrollOffset;
    if (!_needsScrollRestore || targetOffset == null) return;
    _scrollRestoreTimer?.cancel();
    _scrollRestoreTimer = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_needsScrollRestore) return;
      if (!_scrollController.hasClients ||
          !_scrollController.position.hasContentDimensions) {
        if (attempt < 15) {
          _scrollRestoreTimer = Timer(const Duration(milliseconds: 50), () {
            _scrollRestoreTimer = null;
            if (mounted && _needsScrollRestore) {
              _scheduleScrollRestore(attempt + 1, previousMaxScroll);
            }
          });
        } else {
          _needsScrollRestore = false;
          _pendingScrollOffset = null;
        }
        return;
      }
      final maxScroll = _scrollController.position.maxScrollExtent;
      if (targetOffset > 50.0 && maxScroll <= 0.0 && attempt < 15) {
        _scrollRestoreTimer = Timer(const Duration(milliseconds: 50), () {
          _scrollRestoreTimer = null;
          if (mounted && _needsScrollRestore) {
            _scheduleScrollRestore(attempt + 1, maxScroll);
          }
        });
        return;
      }
      _scrollController.jumpTo(targetOffset.clamp(0.0, maxScroll));
      final reachedTarget =
          (_scrollController.offset - targetOffset).abs() <= 2.0;
      final maxScrollGrew = maxScroll > previousMaxScroll + 1.0;
      if (!reachedTarget && attempt < 15 && (attempt == 0 || maxScrollGrew)) {
        _scrollRestoreTimer = Timer(const Duration(milliseconds: 50), () {
          _scrollRestoreTimer = null;
          if (mounted && _needsScrollRestore) {
            _scheduleScrollRestore(attempt + 1, maxScroll);
          }
        });
        return;
      }
      _lastSavedScrollOffset = _scrollController.offset;
      _hasLoadedOrScrolled = true;
      _needsScrollRestore = false;
      _pendingScrollOffset = null;
    });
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
    if (_hasLoadedOrScrolled && !_needsScrollRestore) {
      final offset = _scrollController.hasClients
          ? _scrollController.offset.clamp(0.0, double.infinity)
          : _lastSavedScrollOffset;
      widget.onScrollOffsetChanged?.call(offset);
    }
    _scrollRestoreTimer?.cancel();
    _scrollRestoreTimer = null;
    if (getIt.isRegistered<PlaylistService>()) {
      getIt<PlaylistService>().changeNotifier.removeListener(
        _onPlaylistServiceChanged,
      );
    }
    _annotationService?.changeNotifier.removeListener(_onAnnotationsChanged);
    _appState?.useBritishSpellingNotifier.removeListener(
      _onLocalizationChanged,
    );
    _selectionController.dispose();
    _scrollController.dispose();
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
          _passageCache[item.id] = preparePlaylistPassage(
            lines,
            item.startWordId,
            item.endWordId,
          );
        } catch (e) {
          log('Error loading passage for ${item.reference}: $e');
        }
      }
    }
    await _loadAnnotations(triggerSetState: false);
    if (mounted) {
      setState(() {
        _isLoading = false;
        _hasLoadedOrScrolled = true;
      });
      if (_needsScrollRestore) {
        _scheduleScrollRestore();
      }
    }
  }

  Future<void> _loadAnnotations({bool triggerSetState = true}) async {
    final service = _annotationService;
    final currentPlaylist = _playlist;
    if (service == null || currentPlaylist == null) return;

    final chapters = <(int, int)>{};
    for (final item in currentPlaylist.items) {
      final ref = item.reference;
      if (!item.isReference || ref == null) continue;
      final endChapter = ref.endChapter ?? ref.chapter;
      for (int c = ref.chapter; c <= endChapter; c++) {
        chapters.add((ref.bookId, c));
      }
    }

    final generation = ++_annotationLoadGeneration;
    if (chapters.isEmpty) {
      if (!mounted || generation != _annotationLoadGeneration) return;
      _chapterHighlights = {};
      _chapterNotes = {};
      if (triggerSetState) setState(() {});
      return;
    }

    final chapterList = chapters.toList();
    try {
      final results = await Future.wait<Object>([
        for (final (bookId, chapter) in chapterList)
          service.getHighlights(bookId, chapter),
        for (final (bookId, chapter) in chapterList)
          service.getNotes(bookId, chapter),
      ]);
      if (!mounted || generation != _annotationLoadGeneration) return;

      final nextHighlights = <(int, int), List<Highlight>>{};
      final nextNotes = <(int, int), List<Note>>{};
      final count = chapterList.length;
      for (int i = 0; i < count; i++) {
        final key = chapterList[i];
        nextHighlights[key] = results[i] as List<Highlight>;
        nextNotes[key] = results[count + i] as List<Note>;
      }

      _chapterHighlights = nextHighlights;
      _chapterNotes = nextNotes;
      if (triggerSetState) {
        setState(() {});
      }
    } catch (e) {
      log('Error loading playlist annotations: $e');
    }
  }

  void _toggleShowHighlights() {
    final appState = _appState;
    if (appState != null) {
      unawaited(
        appState.setShowHighlightsInPlaylists(
          !appState.showHighlightsInPlaylists,
        ),
      );
      return;
    }
    final next = !_localShowHighlights;
    setState(() {
      _localShowHighlights = next;
    });
    if (getIt.isRegistered<UserSettings>()) {
      unawaited(getIt<UserSettings>().setShowHighlightsInPlaylists(next));
    }
  }

  Future<void> _onNoteTapped(String noteId) async {
    final service = _annotationService;
    if (service == null) return;
    final note = await service.getNoteById(noteId);
    if (note == null || !mounted) return;

    final ref = Reference.fromWordId(
      packedInt: note.startWordId,
      packedIntEnd: note.endWordId,
    );

    String? passageText = note.passageText;
    if (passageText == null || passageText.isEmpty) {
      passageText = await _dbHelper.getTextForRange(
        bookId: note.bookId,
        chapter: note.chapter,
        startWordId: note.startWordId,
        endWordId: note.endWordId,
      );
    }
    if (!mounted) return;

    await NoteViewerSheet.show(
      context: context,
      title: ref.toString(),
      passageText: passageText,
      content: note.content,
      onSave: (newContent) => service.saveNote(
        bookId: note.bookId,
        chapter: note.chapter,
        startWordId: note.startWordId,
        endWordId: note.endWordId,
        content: newContent,
        passageText: passageText,
        existingNoteId: note.id,
      ),
      onDelete: () => service.deleteNote(note.id),
    );
  }

  ({List<HighlightRange> highlights, List<NoteMarker> noteMarkers})
  _resolvePassageAnnotations({
    required PlaylistItem item,
    required PreparedPlaylistPassage prepared,
    required Brightness brightness,
  }) {
    final ref = item.reference;
    if (ref == null || prepared.keptWordIdPairs.isEmpty) {
      return (highlights: const [], noteMarkers: const []);
    }

    final endChapter = ref.endChapter ?? ref.chapter;
    final highlightRanges = <HighlightRange>[];
    final noteMarkers = <NoteMarker>[];

    for (int c = ref.chapter; c <= endChapter; c++) {
      final chapterHighlights = _chapterHighlights[(ref.bookId, c)];
      if (chapterHighlights != null) {
        for (final h in chapterHighlights) {
          final mapped = mapRawRangeToRendered(
            prepared,
            h.startWordId,
            h.endWordId,
          );
          if (mapped != null) {
            highlightRanges.add(
              HighlightRange(
                startId: mapped.startId,
                endId: mapped.endId,
                color: h.color.resolve(brightness),
              ),
            );
          }
        }
      }

      final chapterNotes = _chapterNotes[(ref.bookId, c)];
      if (chapterNotes != null) {
        for (final n in chapterNotes) {
          final mappedWordId = mapRawNoteToRenderedWordId(
            prepared,
            n.startWordId,
            n.endWordId,
          );
          if (mappedWordId != null) {
            noteMarkers.add(NoteMarker(id: n.id, wordId: mappedWordId));
          }
        }
      }
    }

    return (highlights: highlightRanges, noteMarkers: noteMarkers);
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
      bool showHighlights,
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
          : NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                if (notification is ScrollStartNotification &&
                    notification.dragDetails != null) {
                  _scrollRestoreTimer?.cancel();
                  _needsScrollRestore = false;
                  _pendingScrollOffset = null;
                  _hasLoadedOrScrolled = true;
                } else if (notification is ScrollEndNotification) {
                  _saveScrollOffset();
                }
                return false;
              },
              child: ListView.separated(
                controller: _scrollController,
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
                      showHighlights: showHighlights,
                    );
                  } else {
                    return _buildNoteView(context, item, currentTextSize);
                  }
                },
              ),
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
                  return ValueListenableBuilder<bool>(
                    valueListenable: appState.showHighlightsInPlaylistsNotifier,
                    builder: (context, showHighlights, _) {
                      return ZoomWrapper(
                        initialScale: currentSize,
                        minScale: FontScale.minBaseSize,
                        maxScale: FontScale.maxBaseSize,
                        onScaleChanged: (newScale) {
                          appState.setTextSize(newScale);
                        },
                        builder: (context, scale) => buildContent(
                          scale,
                          isRed,
                          addedWordsInItalics,
                          showHighlights,
                        ),
                      );
                    },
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
        _localShowHighlights,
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
                      if (appState != null)
                        ValueListenableBuilder<bool>(
                          valueListenable:
                              appState.showHighlightsInPlaylistsNotifier,
                          builder: (context, showHighlights, _) => IconButton(
                            icon: Icon(
                              showHighlights
                                  ? Icons.border_color
                                  : Icons.format_color_reset_outlined,
                            ),
                            tooltip: showHighlights
                                ? 'Hide highlights & notes'
                                : 'Show highlights & notes',
                            onPressed: _playlist == null
                                ? null
                                : _toggleShowHighlights,
                          ),
                        )
                      else
                        IconButton(
                          icon: Icon(
                            _localShowHighlights
                                ? Icons.border_color
                                : Icons.format_color_reset_outlined,
                          ),
                          tooltip: _localShowHighlights
                              ? 'Hide highlights & notes'
                              : 'Show highlights & notes',
                          onPressed: _playlist == null
                              ? null
                              : _toggleShowHighlights,
                        ),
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
    required bool showHighlights,
  }) {
    final theme = Theme.of(context);
    final ref = item.reference!;
    final prepared = _passageCache[item.id];
    final lines = prepared?.lines ?? const <UsfmLine>[];
    final annotations = (showHighlights && prepared != null)
        ? _resolvePassageAnnotations(
            item: item,
            prepared: prepared,
            brightness: theme.brightness,
          )
        : (
            highlights: const <HighlightRange>[],
            noteMarkers: const <NoteMarker>[],
          );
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
              showVerseNumbers: prepared?.showVerseNumbers ?? true,
              highlights: annotations.highlights,
              noteMarkers: annotations.noteMarkers,
              onNoteTapped: showHighlights ? _onNoteTapped : null,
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
    final VoidCallback? toggleDistraction = widget.embedded
        ? widget.onToggleDistractionFree
        : _toggleDistractionFree;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: toggleDistraction,
      child: PlaylistNoteMarkdownView(
        title: item.noteTitle,
        data: item.noteText ?? '',
        textSize: textSize,
      ),
    );
  }
}
