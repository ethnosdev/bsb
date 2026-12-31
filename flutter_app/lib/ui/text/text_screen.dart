import 'dart:async';

import 'package:bsb/app_state.dart';
import 'package:bsb/core/font_family.dart';
import 'package:bsb/core/font_scale.dart';
import 'package:bsb/infrastructure/audio/audio_playback_manager.dart';
import 'package:bsb/infrastructure/reference.dart';
import 'package:bsb/ui/hebrew_greek/hebrew_greek_screen.dart';
import 'package:bsb/ui/home/chapter_chooser.dart';
import 'package:bsb/ui/shared/snappy_scroll_physics.dart';
import 'package:bsb/ui/shared/zoom_wrapper.dart';
import 'package:bsb/ui/text/chapter/chapter_text.dart';
import 'package:database_builder/database_builder.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:scripture/scripture.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:bsb/infrastructure/annotation_service.dart';
import 'package:bsb/infrastructure/memorize_scripture_launcher.dart';
import 'package:bsb/infrastructure/screen_wake_service.dart';
import 'package:bsb/infrastructure/search/bible_search_service.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/main.dart';
import 'package:bsb/ui/search/search_manager.dart';
import 'package:bsb/ui/search/search_page.dart';
import 'package:bsb/ui/settings/user_settings.dart';
import 'package:bsb/ui/tabs/tab_manager.dart';
import 'package:bsb/ui/playlists/widgets/add_to_playlist_sheet.dart';
import 'package:bsb/ui/text/highlight_palette_sheet.dart';
import 'package:bsb/ui/text/note_viewer_sheet.dart';

import 'screen_manager.dart';

class TextScreen extends StatefulWidget {
  const TextScreen({
    super.key,
    required this.bookId,
    required this.chapter,
    this.tabId,
    this.isTabActive = true,
    this.initialSectionHeading,
    this.initialTargetVerse,
    this.chapterChooserNotifier,
    this.loadScrollAnchor,
    this.onSaveScrollAnchor,
    this.onChapterChanged,
    this.onToggleDistractionFree,
    this.isDistractionFree = false,
  });

  final int bookId;
  final int chapter;
  final String? tabId;
  final bool isTabActive;
  final String? initialSectionHeading;
  final int? initialTargetVerse;
  final ValueNotifier<(int, int, int?)?>? chapterChooserNotifier;
  final ChapterScrollAnchor? Function(int bookId, int chapter)?
      loadScrollAnchor;
  final void Function(int bookId, int chapter, ChapterScrollAnchor anchor)?
      onSaveScrollAnchor;
  final void Function(
    int bookId,
    int chapter, [
    String? sectionHeading,
    int? targetVerse,
  ])?
  onChapterChanged;
  final VoidCallback? onToggleDistractionFree;
  final bool isDistractionFree;

  @override
  State<TextScreen> createState() => _TextScreenState();
}

class _TextScreenState extends State<TextScreen>
    with RouteAware, WidgetsBindingObserver {
  final _screenManager = TextScreenManager();
  static const _initialPageOffset = 10000;
  late final PageController _pageController;
  final _internalChapterNotifier = ValueNotifier<(int, int, int?)?>(null);
  ValueNotifier<(int, int, int?)?> get _chapterNotifier =>
      widget.chapterChooserNotifier ?? _internalChapterNotifier;
  final _showBottomBarNotifier = ValueNotifier<bool>(false);
  final _isWordSelectionModeNotifier = ValueNotifier<bool>(false);
  late final ValueNotifier<int> _activePageIndexNotifier;
  late final ValueNotifier<bool> _isTabActiveNotifier;
  final _showScrubberNotifier = ValueNotifier<int>(0);
  bool _hasHorizontalUserDrag = false;
  double _horizontalDragStartPixels = 0.0;
  int _horizontalDragStartPage = 0;
  bool _swipedTowardsNextChapter = false;
  int _pageIndex = 0;
  int? _targetSectionBookId;
  int? _targetSectionChapter;
  String? _pendingSectionHeading;
  int? _targetVerseBookId;
  int? _targetVerseChapter;
  int? _pendingTargetVerse;
  ScriptureSelectionController? _activeController;
  final ValueNotifier<int> _zoomStartNotifier = ValueNotifier<int>(0);
  final _moreKey = GlobalKey();
  late Language _currentLanguage;
  Widget? _cachedPageView;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (getIt.isRegistered<AppState>()) {
      getIt<AppState>().keepScreenAwakeNotifier.addListener(
        _onKeepScreenAwakeSettingChanged,
      );
    }
    _updateWakelock(true);
    _pendingSectionHeading = widget.initialSectionHeading;
    if (widget.initialSectionHeading != null) {
      _targetSectionBookId = widget.bookId;
      _targetSectionChapter = widget.chapter;
    }
    _pendingTargetVerse = widget.initialTargetVerse;
    if (widget.initialTargetVerse != null) {
      _targetVerseBookId = widget.bookId;
      _targetVerseChapter = widget.chapter;
    }
    _currentLanguage = widget.bookId >= 40 ? Language.greek : Language.hebrew;
    _pageIndex = _screenManager.pageIndexForBookAndChapter(
      bookId: widget.bookId,
      chapter: widget.chapter,
    );
    _activePageIndexNotifier = ValueNotifier<int>(_pageIndex);
    _isTabActiveNotifier = ValueNotifier<bool>(widget.isTabActive);
    _pageController = PageController(
      initialPage: _initialPageOffset + _pageIndex,
      viewportFraction: 1.0,
    );
    _pageController.addListener(() {
      final page = _pageController.page ?? _initialPageOffset;
      final currentIndex = (page - _initialPageOffset).round();
      if (currentIndex != _pageIndex) {
        _pageIndex = currentIndex;
        _activePageIndexNotifier.value = currentIndex;
        if (_pendingSectionHeading != null || _pendingTargetVerse != null) {
          _pendingSectionHeading = null;
          _targetSectionBookId = null;
          _targetSectionChapter = null;
          _pendingTargetVerse = null;
          _targetVerseBookId = null;
          _targetVerseChapter = null;
          _cachedPageView = null;
        }
        // Hide the bottom bar when swiping to a new page
        _activeController?.clear();
        if (_showBottomBarNotifier.value) {
          _showBottomBarNotifier.value = false;
        }
        if (_isWordSelectionModeNotifier.value) {
          _isWordSelectionModeNotifier.value = false;
        }
        if (widget.isTabActive) {
          final (bookId, chapter) = _screenManager.bookAndChapterForPageIndex(
            _pageIndex,
          );
          widget.onChapterChanged?.call(bookId, chapter);
        }
      }
    });
  }

  @override
  void didUpdateWidget(covariant TextScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.tabId != oldWidget.tabId) {
      if (getIt.isRegistered<ScreenWakeService>()) {
        final oldLease = oldWidget.tabId != null
            ? 'reader_${oldWidget.tabId}'
            : 'reader';
        getIt<ScreenWakeService>().release(oldLease);
      }
      _cachedPageView = null;
      final isCurrent = ModalRoute.of(context)?.isCurrent ?? true;
      _updateWakelock(isCurrent);
    }
    if (widget.isTabActive != oldWidget.isTabActive) {
      _isTabActiveNotifier.value = widget.isTabActive;
      _cachedPageView = null;
      if (!widget.isTabActive) {
        _activeController?.clear();
        _showBottomBarNotifier.value = false;
        _isWordSelectionModeNotifier.value = false;
        _updateWakelock(false);
      } else {
        final isCurrent = ModalRoute.of(context)?.isCurrent ?? true;
        _updateWakelock(isCurrent);
      }
    }

    if (widget.isDistractionFree != oldWidget.isDistractionFree ||
        widget.onToggleDistractionFree != oldWidget.onToggleDistractionFree) {
      _cachedPageView = null;
    }

    final bookOrChapterChanged =
        widget.bookId != oldWidget.bookId ||
        widget.chapter != oldWidget.chapter;
    final newSectionHeading =
        widget.initialSectionHeading != null &&
        widget.initialSectionHeading != oldWidget.initialSectionHeading;
    final newTargetVerse =
        widget.initialTargetVerse != null &&
        widget.initialTargetVerse != oldWidget.initialTargetVerse;

    if (widget.isTabActive &&
        bookOrChapterChanged &&
        _chapterNotifier.value != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _chapterNotifier.value = null;
        }
      });
    }

    final (currentBookId, currentChapter) = _screenManager
        .bookAndChapterForPageIndex(_pageIndex);
    final matchesCurrentPage =
        widget.bookId == currentBookId && widget.chapter == currentChapter;

    if ((!matchesCurrentPage && bookOrChapterChanged) ||
        newSectionHeading ||
        newTargetVerse) {
      _navigateToChapterAndSection(
        widget.bookId,
        widget.chapter,
        widget.initialSectionHeading,
        widget.initialTargetVerse,
        false,
      );
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final modalRoute = ModalRoute.of(context);
    if (modalRoute != null) {
      routeObserver.subscribe(this, modalRoute);
    }
  }

  @override
  void didPushNext() {
    // Another route was pushed over TextScreen (e.g. Settings, Search, Reading Plans)
    _updateWakelock(false);
  }

  @override
  void didPopNext() {
    // Returned to TextScreen
    _updateWakelock(true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final isCurrent = ModalRoute.of(context)?.isCurrent ?? true;
      _updateWakelock(isCurrent);
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _updateWakelock(false);
    }
  }

  void _onKeepScreenAwakeSettingChanged() {
    final isCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    _updateWakelock(isCurrent);
  }

  String get _wakeLeaseName =>
      widget.tabId != null ? 'reader_${widget.tabId}' : 'reader';

  void _updateWakelock(bool isVisible) {
    if (!getIt.isRegistered<ScreenWakeService>()) return;
    final keepAwakeSetting = getIt.isRegistered<AppState>()
        ? getIt<AppState>().keepScreenAwake
        : (getIt.isRegistered<UserSettings>()
              ? getIt<UserSettings>().keepScreenAwake
              : true);
    final shouldKeepAwake = isVisible && widget.isTabActive && keepAwakeSetting;
    final wakeService = getIt<ScreenWakeService>();
    if (shouldKeepAwake) {
      wakeService.acquire(_wakeLeaseName);
    } else {
      wakeService.release(_wakeLeaseName);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    routeObserver.unsubscribe(this);
    if (getIt.isRegistered<AppState>()) {
      getIt<AppState>().keepScreenAwakeNotifier.removeListener(
        _onKeepScreenAwakeSettingChanged,
      );
    }
    _updateWakelock(false);
    _pageController.dispose();
    _showBottomBarNotifier.dispose();
    _isWordSelectionModeNotifier.dispose();
    _activePageIndexNotifier.dispose();
    _isTabActiveNotifier.dispose();
    _showScrubberNotifier.dispose();
    _zoomStartNotifier.dispose();
    _internalChapterNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        _cachedPageView ??= _buildChapterTextPageView(),
        if (widget.isTabActive) _buildChapterChooserOverlay(),
        if (widget.isTabActive) _buildBottomMenuBar(),
      ],
    );
  }

  bool _isTargetSection(int bookId, int chapter) {
    return _pendingSectionHeading != null &&
        bookId == _targetSectionBookId &&
        chapter == _targetSectionChapter;
  }

  bool _isTargetVerse(int bookId, int chapter) {
    return _pendingTargetVerse != null &&
        bookId == _targetVerseBookId &&
        chapter == _targetVerseChapter;
  }

  bool _resolveShowVerseGrid() {
    final appState = getIt.isRegistered<AppState>() ? getIt<AppState>() : null;
    if (appState != null) {
      return appState.showVerseGridNotifier.value;
    }
    final userSettings = getIt.isRegistered<UserSettings>()
        ? getIt<UserSettings>()
        : null;
    return userSettings?.showVerseGrid ?? false;
  }

  Widget _buildChapterTextPageView() {
    final pageView = NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.metrics.axis == Axis.horizontal) {
          if (notification is ScrollStartNotification) {
            if (notification.dragDetails != null) {
              _hasHorizontalUserDrag = true;
              _horizontalDragStartPixels = notification.metrics.pixels;
              _horizontalDragStartPage = _pageIndex;
              _swipedTowardsNextChapter = false;
            }
          } else if (notification is ScrollUpdateNotification) {
            if (_hasHorizontalUserDrag) {
              final dragDelta =
                  notification.metrics.pixels - _horizontalDragStartPixels;
              if (dragDelta > 10.0) {
                _swipedTowardsNextChapter = true;
              } else if (notification.dragDetails != null &&
                  dragDelta < -10.0) {
                _swipedTowardsNextChapter = false;
              }
            }
          } else if (notification is ScrollEndNotification) {
            if (_hasHorizontalUserDrag) {
              final settledBack =
                  _pageIndex == _horizontalDragStartPage &&
                  (notification.metrics.pixels - _horizontalDragStartPixels)
                          .abs() <
                      50.0;
              if (_swipedTowardsNextChapter && settledBack) {
                if (!_resolveShowVerseGrid()) {
                  _showScrubberNotifier.value++;
                }
              }
              _hasHorizontalUserDrag = false;
              _swipedTowardsNextChapter = false;
            }
          }
        }
        return false;
      },
      child: PageView.builder(
        controller: _pageController,
        allowImplicitScrolling: widget.isTabActive,
        physics: const SnappyScrollPhysics(),
        itemBuilder: (context, index) {
          final pageIndex = index - _initialPageOffset;
          final (bookId, chapter) = _screenManager.bookAndChapterForPageIndex(
            pageIndex,
          );
          return ChapterText(
            key: ValueKey('chapter_${bookId}_$chapter'),
            bookId: bookId,
            chapter: chapter,
            activePageIndexListenable: _activePageIndexNotifier,
            isTabActiveListenable: _isTabActiveNotifier,
            loadScrollAnchor: widget.loadScrollAnchor,
            onSaveScrollAnchor: widget.onSaveScrollAnchor,
            showScrubberNotifier: _showScrubberNotifier,
            zoomStartNotifier: _zoomStartNotifier,
            pageIndex: pageIndex,
            onToggleDistractionFree: widget.onToggleDistractionFree,
            isDistractionFree: widget.isDistractionFree,
            targetSection: _isTargetSection(bookId, chapter)
                ? _pendingSectionHeading
                : null,
            targetVerse: _isTargetVerse(bookId, chapter)
                ? _pendingTargetVerse
                : null,
            onTargetSectionScrolled: () {
              if (mounted) {
                setState(() {
                  _pendingSectionHeading = null;
                  _targetSectionBookId = null;
                  _targetSectionChapter = null;
                  _cachedPageView = null;
                });
              } else {
                _pendingSectionHeading = null;
                _targetSectionBookId = null;
                _targetSectionChapter = null;
                _cachedPageView = null;
              }
              if (getIt.isRegistered<TabManager>()) {
                final tab = widget.tabId != null
                    ? getIt<TabManager>().tabById(widget.tabId!)
                    : getIt<TabManager>().activeTab;
                if (tab != null) {
                  tab.sectionHeading = null;
                }
              }
            },
            onTargetVerseScrolled: () {
              if (mounted) {
                setState(() {
                  _pendingTargetVerse = null;
                  _targetVerseBookId = null;
                  _targetVerseChapter = null;
                  _cachedPageView = null;
                });
              } else {
                _pendingTargetVerse = null;
                _targetVerseBookId = null;
                _targetVerseChapter = null;
                _cachedPageView = null;
              }
              if (getIt.isRegistered<TabManager>()) {
                final tab = widget.tabId != null
                    ? getIt<TabManager>().tabById(widget.tabId!)
                    : getIt<TabManager>().activeTab;
                if (tab != null) {
                  tab.targetVerse = null;
                }
              }
            },
            onSelectionChanged: (controller) {
              _activeController = controller;
              final hasSelection = controller.hasSelection;
              if (!hasSelection && _isWordSelectionModeNotifier.value) {
                _isWordSelectionModeNotifier.value = false;
              }
              if (hasSelection && controller.startId != null) {
                final startId = controller.startId!;
                final reference = Reference.fromWordId(packedInt: startId);
                setState(() {
                  _currentLanguage = languageForVerse(
                    bookId: reference.bookId,
                    chapter: reference.chapter,
                    verse: reference.verse ?? 1,
                  );
                });
              }
              if (_showBottomBarNotifier.value != hasSelection) {
                _showBottomBarNotifier.value = hasSelection;
              }
            },
            onWordSelectionModeChanged: (isWordMode) {
              if (_isWordSelectionModeNotifier.value != isWordMode) {
                _isWordSelectionModeNotifier.value = isWordMode;
              }
            },
          );
        },
      ),
    );

    final appState = getIt.isRegistered<AppState>() ? getIt<AppState>() : null;
    if (appState == null) return pageView;

    return ValueListenableBuilder<double>(
      valueListenable: appState.textSizeNotifier,
      child: pageView,
      builder: (context, currentSize, child) {
        return ZoomWrapper(
          initialScale: currentSize,
          minScale: FontScale.minBaseSize,
          maxScale: FontScale.maxBaseSize,
          onZoomStart: (_) {
            _zoomStartNotifier.value++;
          },
          onScaleChanged: (newScale) {
            appState.setTextSize(newScale);
          },
          builder: (context, scale) => child!,
        );
      },
    );
  }

  Widget _buildChapterChooserOverlay() {
    return ValueListenableBuilder<(int, int, int?)?>(
      valueListenable: _chapterNotifier,
      builder: (context, bookChapter, child) {
        if (bookChapter == null) {
          return const SizedBox();
        }
        final (bookId, chapterCount, initialChapter) = bookChapter;
        return ChapterChooser(
          bookId: bookId,
          chapterCount: chapterCount,
          initialChapter: initialChapter,
          onChapterSelected: (chapter) {
            _chapterNotifier.value = null;
            if (chapter == null) return;
            _navigateToChapterAndSection(bookId, chapter);
            widget.onChapterChanged?.call(bookId, chapter);
          },
          onSectionSelected: (chapter, sectionHeading) {
            _chapterNotifier.value = null;
            _navigateToChapterAndSection(bookId, chapter, sectionHeading);
            widget.onChapterChanged?.call(bookId, chapter, sectionHeading);
          },
          onVerseSelected: (chapter, verse) {
            _chapterNotifier.value = null;
            _navigateToChapterAndSection(bookId, chapter, null, verse);
            widget.onChapterChanged?.call(bookId, chapter, null, verse);
          },
        );
      },
    );
  }

  void _navigateToChapterAndSection(
    int bookId,
    int chapter, [
    String? sectionHeading,
    int? targetVerse,
    bool triggerRebuild = true,
  ]) {
    final (currentBookId, currentChapter) = _screenManager
        .bookAndChapterForPageIndex(_pageIndex);
    final isSameChapter = currentBookId == bookId && currentChapter == chapter;
    final pageIndex = isSameChapter
        ? _pageIndex
        : _screenManager.pageIndexForBookAndChapter(
            bookId: bookId,
            chapter: chapter,
          );
    final index = pageIndex + _initialPageOffset;

    final targetChanged =
        _targetSectionBookId != bookId ||
        _targetSectionChapter != chapter ||
        _pendingSectionHeading != sectionHeading ||
        _targetVerseBookId != bookId ||
        _targetVerseChapter != chapter ||
        _pendingTargetVerse != targetVerse;

    void applyState() {
      _targetSectionBookId = bookId;
      _targetSectionChapter = chapter;
      _pendingSectionHeading = sectionHeading;
      _targetVerseBookId = bookId;
      _targetVerseChapter = chapter;
      _pendingTargetVerse = targetVerse;
      _pageIndex = pageIndex;
      _activePageIndexNotifier.value = pageIndex;
      if (targetChanged) {
        _cachedPageView = null;
      }
    }

    if (triggerRebuild) {
      setState(applyState);
    } else {
      applyState();
    }

    if (_pageController.hasClients) {
      final currentPage = (_pageController.page ?? _initialPageOffset).round();
      if (currentPage != index) {
        _activeController?.clear();
        _showBottomBarNotifier.value = false;
        _isWordSelectionModeNotifier.value = false;
        _pageController.jumpToPage(index);
      }
    }
  }

  Widget _buildBottomMenuBar() {
    return ValueListenableBuilder(
      valueListenable: _showBottomBarNotifier,
      builder: (context, showBar, child) {
        final language = _currentLanguage;
        final theme = Theme.of(context);
        final navBarBgColor =
            theme.bottomNavigationBarTheme.backgroundColor ??
            theme.colorScheme.surface;

        return Align(
          alignment: Alignment.bottomCenter,
          child: AnimatedSlide(
            offset: showBar ? Offset.zero : const Offset(0, 1),
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeInOut,
            child: IgnorePointer(
              ignoring: !showBar,
              child: ExcludeSemantics(
                excluding: !showBar,
                child: Material(
                  color: navBarBgColor,
                  elevation: 8,
                  child: SafeArea(
                    top: false,
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _isWordSelectionModeNotifier,
                      builder: (context, isWordMode, _) {
                        return BottomNavigationBar(
                          elevation: 0,
                          backgroundColor: Colors.transparent,
                          type: BottomNavigationBarType.fixed,
                          selectedItemColor: theme.colorScheme.onSurface,
                          unselectedItemColor: theme.colorScheme.onSurface,
                          selectedFontSize: 12.0,
                          unselectedFontSize: 12.0,
                          items: [
                            const BottomNavigationBarItem(
                              icon: Icon(Icons.border_color),
                              label: 'Highlight',
                            ),
                            const BottomNavigationBarItem(
                              icon: Icon(Icons.edit_note),
                              label: 'Note',
                            ),
                            const BottomNavigationBarItem(
                              icon: Icon(Icons.content_copy),
                              label: 'Copy',
                            ),
                            BottomNavigationBarItem(
                              icon: _getLanguageIcon(language),
                              label: _getLanguageLabel(language),
                            ),
                            isWordMode
                                ? const BottomNavigationBarItem(
                                    icon: Icon(Icons.search),
                                    label: 'Search',
                                  )
                                : BottomNavigationBarItem(
                                    icon: Icon(Icons.more_horiz, key: _moreKey),
                                    label: 'More',
                                  ),
                          ],
                          onTap: (index) => _handleBottomBarTap(index, language),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  String _getLanguageLabel(Language language) {
    switch (language) {
      case Language.greek:
        return 'Greek';
      case Language.hebrew:
        return 'Hebrew';
      case Language.aramaic:
        return 'Aramaic';
    }
  }

  Icon _getLanguageIcon(Language language) {
    switch (language) {
      case Language.greek:
        return const Icon(CustomIcons.alpha);
      case Language.hebrew:
      case Language.aramaic:
        return const Icon(CustomIcons.aleph);
    }
  }

  Future<void> _handleBottomBarTap(int index, Language language) async {
    if (_activeController == null || !_activeController!.hasSelection) return;

    final isWordMode = _isWordSelectionModeNotifier.value;
    final startId = _activeController!.startId!;
    final endId = _activeController!.endId!;

    // Extract context using the Extension
    final reference = Reference.fromWordId(
      packedInt: startId,
      packedIntEnd: endId,
    );

    bool shouldClear = true;
    switch (index) {
      case 0:
        shouldClear = await _handleHighlight(reference);
      case 1:
        shouldClear = await _handleNote(reference);
      case 2:
        await _handleCopy();
      case 3:
        _handleHebrewGreek(reference, language, isWordMode: isWordMode);
      case 4:
        shouldClear = isWordMode
            ? _handleSearch()
            : await _handleMore(reference);
    }

    if (shouldClear) {
      // Clear selection after action
      _activeController?.clear();
    }
  }

  Future<bool> _handleHighlight(Reference reference) async {
    if (_activeController == null || !_activeController!.hasSelection) {
      return false;
    }
    final startId = _activeController!.startId!;
    final endId = _activeController!.endId!;
    final selectedText = _activeController!.getSelectedText();
    final annotationService = getIt<AnnotationService>();

    bool acted = false;
    await HighlightPaletteSheet.show(
      context: context,
      onColorSelected: (color) async {
        acted = true;
        await annotationService.addHighlight(
          bookId: reference.bookId,
          chapter: reference.chapter,
          startWordId: startId,
          endWordId: endId,
          color: color,
          text: selectedText,
        );
      },
      onClear: () async {
        acted = true;
        await annotationService.clearHighlightsInRange(
          bookId: reference.bookId,
          chapter: reference.chapter,
          startWordId: startId,
          endWordId: endId,
        );
      },
    );
    return acted;
  }

  Future<bool> _handleNote(Reference reference) async {
    if (_activeController == null || !_activeController!.hasSelection) {
      return false;
    }
    final startId = _activeController!.startId!;
    final endId = _activeController!.endId!;
    final bodyText = _activeController!.getSelectedText();
    final fullRef = Reference.fromWordId(
      packedInt: startId,
      packedIntEnd: endId,
    );
    final annotationService = getIt<AnnotationService>();

    bool acted = false;
    await NoteViewerSheet.show(
      context: context,
      title: fullRef.toString(),
      passageText: bodyText,
      content: '',
      initialEditMode: true,
      onSave: (content) async {
        await annotationService.saveNote(
          bookId: reference.bookId,
          chapter: reference.chapter,
          startWordId: startId,
          endWordId: endId,
          content: content,
          passageText: bodyText,
        );
        acted = true;
      },
    );
    return acted;
  }

  Future<void> _handleCopy() async {
    if (_activeController == null || !_activeController!.hasSelection) return;

    final bodyText = _activeController!.getSelectedText();
    final reference = Reference.fromWordId(
      packedInt: _activeController!.startId!,
      packedIntEnd: _activeController!.endId!,
    );

    final wordCount = bodyText.trim().split(RegExp(r'\s+')).length;
    final StringBuffer fullText = StringBuffer();
    if (wordCount > 2) {
      fullText.writeln(reference);
    }
    fullText.write(bodyText);

    await Clipboard.setData(ClipboardData(text: fullText.toString()));

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Copied to clipboard'),
          duration: Duration(milliseconds: 300),
        ),
      );
    }
  }

  bool _handleSearch() {
    if (_activeController == null || !_activeController!.hasSelection) {
      return false;
    }
    final rawText = _activeController!.getSelectedText();
    final cleaned = BibleSearchService.cleanSelectionForSearch(rawText);
    if (cleaned.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No searchable word selected'),
            duration: Duration(milliseconds: 1200),
          ),
        );
      }
      return false;
    }

    // Append trailing space for multi-word exact phrases so ParsedExactQuery
    // matches the final word as a whole word (e.g., "in the " excludes "in them").
    final query = cleaned.contains(' ') ? '$cleaned ' : cleaned;

    if (getIt.isRegistered<SearchManager>()) {
      unawaited(getIt<SearchManager>().launchSearch(query, isExact: true));
    }

    Navigator.of(context).push(
      MaterialPageRoute(builder: (context) => const SearchPage()),
    );
    return true;
  }

  void _handleHebrewGreek(
    Reference reference,
    Language language, {
    bool isWordMode = false,
  }) {
    String? initialWordText;
    int? initialWordIndex;
    if (isWordMode &&
        _activeController != null &&
        _activeController!.hasSelection &&
        _activeController!.startId != null) {
      final cleaned = BibleSearchService.cleanSelectionForSearch(
        _activeController!.getSelectedText(),
      );
      if (cleaned.isNotEmpty) {
        initialWordText = cleaned.split(' ').first;
        initialWordIndex = _activeController!.startId! % 1000;
      }
    }

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => HebrewGreekScreen(
          bookId: reference.bookId,
          chapter: reference.chapter,
          verse: reference.verse ?? 1,
          language: language,
          initialWordText: initialWordText,
          initialWordIndex: initialWordIndex,
        ),
      ),
    );
  }

  Future<bool> _handleMore(Reference reference) async {
    final RenderBox? button =
        _moreKey.currentContext?.findRenderObject() as RenderBox?;
    final RenderBox? overlay =
        Navigator.of(context).overlay?.context.findRenderObject()
            as RenderBox? ??
        Overlay.of(context).context.findRenderObject() as RenderBox?;

    final RelativeRect position;
    if (button != null && overlay != null) {
      final buttonRect = Rect.fromPoints(
        button.localToGlobal(Offset.zero, ancestor: overlay),
        button.localToGlobal(
          button.size.bottomRight(Offset.zero),
          ancestor: overlay,
        ),
      );
      position = RelativeRect.fromRect(buttonRect, Offset.zero & overlay.size);
    } else {
      final size = MediaQuery.of(context).size;
      position = RelativeRect.fromLTRB(
        size.width - 150,
        size.height - 80,
        0,
        0,
      );
    }

    final selected = await showMenu<String>(
      context: context,
      position: position,
      items: const [
        PopupMenuItem<String>(
          value: 'compare',
          child: Text('Compare Translations'),
        ),
        PopupMenuItem<String>(
          value: 'cross_reference',
          child: Text('Cross Reference'),
        ),
        PopupMenuItem<String>(
          value: 'add_to_playlist',
          child: Text('Add to Playlist'),
        ),
        PopupMenuItem<String>(value: 'memorize', child: Text('Memorize')),
        PopupMenuItem<String>(value: 'play', child: Text('Play Audio')),
      ],
    );

    if (!mounted) return false;

    if (selected == 'play') {
      if (getIt.isRegistered<AudioPlaybackManager>()) {
        unawaited(
          getIt<AudioPlaybackManager>().playSelection(reference),
        );
      }
      return true;
    } else if (selected == 'compare') {
      _handleCompare(reference);
      return true;
    } else if (selected == 'cross_reference') {
      _handleCrossReference(reference);
      return true;
    } else if (selected == 'add_to_playlist') {
      return await _handleAddToPlaylist(reference);
    } else if (selected == 'memorize') {
      _handleMemorize(reference);
      return true;
    }
    return false;
  }

  void _handleMemorize(Reference reference) {
    final startId = _activeController?.startId;
    final endId = _activeController?.endId;
    final selectedText = _activeController?.getSelectedText() ?? '';
    final fullRef = (startId != null && endId != null)
        ? Reference.fromWordId(packedInt: startId, packedIntEnd: endId)
        : reference;

    MemorizeScriptureLauncher.launchMemorize(
      prompt: fullRef.toString(),
      text: selectedText,
      version: 'BSB',
    );
  }

  Future<bool> _handleAddToPlaylist(Reference reference) async {
    final startId = _activeController?.startId;
    final endId = _activeController?.endId;
    final selectedText = _activeController?.getSelectedText();
    final result = await AddToPlaylistSheet.show(
      context: context,
      reference: reference,
      startWordId: startId,
      endWordId: endId,
      selectedText: selectedText,
    );
    return result == true;
  }

  void _handleCompare(Reference reference) {
    final url = _screenManager.bibleHubUrl(
      bookId: reference.bookId,
      chapter: reference.chapter,
      verse: reference.verse ?? 1,
    );
    _launch(url);
  }

  void _handleCrossReference(Reference reference) {
    final url = _screenManager.bibleHubCrossReferenceUrl(
      bookId: reference.bookId,
      chapter: reference.chapter,
      verse: reference.verse ?? 1,
    );
    _launch(url);
  }

  Future<void> _launch(String webpage) async {
    final url = Uri.parse(webpage);
    if (await canLaunchUrl(url)) {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    }
  }
}
