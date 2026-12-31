import 'dart:async';
import 'dart:developer';

import 'package:audio_service/audio_service.dart';
import 'package:bsb/app_state.dart';
import 'package:bsb/infrastructure/annotation_models.dart';
import 'package:bsb/infrastructure/audio/audio_playback_manager.dart';
import 'package:bsb/infrastructure/bsb_text_localizer.dart';
import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/infrastructure/reading_plan_models.dart';
import 'package:bsb/infrastructure/reading_plan_service.dart';
import 'package:bsb/infrastructure/reference.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/ui/settings/user_settings.dart';
import 'package:bsb/ui/shared/scripture_paragraph_style.dart';
import 'package:bsb/ui/tabs/tab_manager.dart';
import 'package:bsb/ui/text/annotation_disambiguation_sheet.dart';
import 'package:bsb/ui/text/chapter/chapter_manager.dart';
import 'package:bsb/ui/text/chapter/verse_scrubber.dart';
import 'package:bsb/ui/text/note_viewer_sheet.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show BoxParentData;
import 'package:database_builder/database_builder.dart';
import 'package:scripture/scripture.dart';
import 'package:scripture/usfm.dart';

class ChapterText extends StatefulWidget {
  const ChapterText({
    super.key,
    required this.bookId,
    required this.chapter,
    this.targetSection,
    this.targetVerse,
    this.activePageIndexListenable,
    this.isTabActiveListenable,
    this.loadScrollAnchor,
    this.onSaveScrollAnchor,
    this.showScrubberNotifier,
    this.zoomStartNotifier,
    this.pageIndex,
    this.onSelectionChanged,
    this.onWordSelectionModeChanged,
    this.onTargetSectionScrolled,
    this.onTargetVerseScrolled,
    this.onToggleDistractionFree,
    this.isDistractionFree = false,
  });

  final int bookId;
  final int chapter;
  final String? targetSection;
  final int? targetVerse;
  final ValueListenable<int>? activePageIndexListenable;
  final ValueListenable<bool>? isTabActiveListenable;
  final ChapterScrollAnchor? Function(int bookId, int chapter)?
      loadScrollAnchor;
  final void Function(int bookId, int chapter, ChapterScrollAnchor anchor)?
      onSaveScrollAnchor;
  final ValueListenable<int>? showScrubberNotifier;
  final ValueListenable<int>? zoomStartNotifier;
  final int? pageIndex;
  final void Function(ScriptureSelectionController controller)?
  onSelectionChanged;
  final ValueChanged<bool>? onWordSelectionModeChanged;
  final VoidCallback? onTargetSectionScrolled;
  final VoidCallback? onTargetVerseScrolled;
  final VoidCallback? onToggleDistractionFree;
  final bool isDistractionFree;

  @visibleForTesting
  static const Duration continuedLongPressDuration = Duration(milliseconds: 500);

  @override
  State<ChapterText> createState() => _ChapterTextState();
}

class _ChapterTextState extends State<ChapterText>
    with AutomaticKeepAliveClientMixin {
  final manager = ChapterManager();
  final _selectionController = ScriptureSelectionController();
  final _scrollController = ScrollController();
  double? _lastScreenHeight;
  String? _lastScrolledSection;
  int? _lastScrolledVerse;
  String? _activeTargetSection;
  int? _activeTargetVerse;

  int? _verseAtZoomStart;
  double? _lastRenderedTextSize;

  static const int _keepAlivePageDistance = 1;

  final GlobalKey _contentColumnKey = GlobalKey();
  final _scrubberStateNotifier =
      ValueNotifier<({bool canScroll, bool isVisible})>((
        canScroll: false,
        isVisible: false,
      ));
  bool _isScrubbing = false;
  Timer? _verseScrubberTimer;
  Timer? _sectionScrollTimer;
  Timer? _verseScrollTimer;
  Timer? _resizeRestoreTimer;
  Timer? _anchorRestoreTimer;

  bool _lastKnownIsTabActive = true;
  bool _hasBeenActiveOrScrolled = false;
  ChapterScrollAnchor? _pendingScrollAnchor;
  ChapterScrollAnchor? _lastKnownScrollAnchor;
  ChapterScrollAnchor? _anchorAtDeactivate;
  double? _textSizeAtDeactivate;
  double? _screenHeightAtDeactivate;
  bool _hasPendingAnchorRestore = false;
  bool _isAnchorRestoreScheduled = false;

  List<UsfmLine>? _cachedVerseLines;
  List<int> _cachedSortedVerses = const [];
  List<UsfmLine>? _lastOverflowCheckLines;
  double? _lastOverflowCheckTextSize;
  double? _lastOverflowCheckScreenHeight;

  List<Highlight>? _cachedRawHighlights;
  Brightness? _cachedHighlightBrightness;
  int? _cachedHighlightAudioVerse;
  Color? _cachedHighlightPrimaryColor;
  List<HighlightRange> _cachedHighlightRanges = const [];

  RenderPassage? _cachedBoundsPassage;
  Object? _cachedBoundsLines;
  int? _cachedBoundsVerse;
  Size? _cachedBoundsPassageSize;
  double? _cachedBoundsPassageOffset;
  (double, double)? _cachedVerseBounds;

  void _invalidateVerseBoundsCache() {
    _cachedBoundsPassage = null;
    _cachedBoundsLines = null;
    _cachedBoundsVerse = null;
    _cachedBoundsPassageSize = null;
    _cachedBoundsPassageOffset = null;
    _cachedVerseBounds = null;
  }

  AudioPlaybackManager? _audioManager;
  StreamSubscription<MediaItem?>? _audioMediaSub;
  MediaItem? _audioMediaItem;
  int? _lastAudioMediaBookId;
  int? _lastAudioMediaChapter;
  int? _lastRenderedAudioVerse;
  int? _lastAutoScrolledVerse;
  bool _isAutoScrollPaused = false;
  DateTime? _lastManualScrollTime;
  bool _isUserDragging = false;
  bool _isCurrentVerseOffScreen = false;
  bool _audioScrollScheduled = false;
  bool _hasInitiallyShownScrubber = false;

  final Set<int> _activePointers = {};
  int? _primaryPointerId;
  Offset? _pointerDownPosition;
  bool _pointerMovedBeyondSlop = false;
  Timer? _continuedLongPressTimer;
  bool _isWordSelectionMode = false;

  bool get _doesContentOverflow => _scrubberStateNotifier.value.canScroll;
  bool get _isVerseScrubberVisible => _scrubberStateNotifier.value.isVisible;

  void _updateScrubberState({bool? canScroll, bool? isVisible}) {
    final current = _scrubberStateNotifier.value;
    final next = (
      canScroll: canScroll ?? current.canScroll,
      isVisible: isVisible ?? current.isVisible,
    );
    if (next != current) {
      _scrubberStateNotifier.value = next;
    }
  }

  bool get _isTabActive => widget.isTabActiveListenable?.value ?? true;

  @override
  bool get wantKeepAlive {
    final activeListenable = widget.activePageIndexListenable;
    final pageIndex = widget.pageIndex;
    if (activeListenable == null || pageIndex == null) {
      return true;
    }
    final distance = (pageIndex - activeListenable.value).abs();
    if (!_isTabActive) {
      // Inactive tabs keep only their current chapter mounted; ±1 neighbors
      // are dropped and remounted when the tab becomes active again.
      return distance == 0;
    }
    return distance <= _keepAlivePageDistance;
  }

  String get _chapterTitle {
    final book =
        bookIdToFullNameMap[widget.bookId] ??
        (bookIdToBookNameMap[widget.bookId] == 'Psalms'
            ? 'Psalm'
            : bookIdToBookNameMap[widget.bookId] ?? '');
    return '$book ${widget.chapter}';
  }

  bool get _isPageActive {
    if (widget.activePageIndexListenable == null || widget.pageIndex == null) {
      return true;
    }
    return widget.activePageIndexListenable!.value == widget.pageIndex;
  }

  bool get _isActive => _isTabActive && _isPageActive;

  bool get _isVerseSidebarEnabled {
    final appState = getIt.isRegistered<AppState>() ? getIt<AppState>() : null;
    final userSettings = getIt.isRegistered<UserSettings>()
        ? getIt<UserSettings>()
        : null;
    final showVerseGrid =
        appState?.showVerseGridNotifier.value ??
        userSettings?.showVerseGrid ??
        false;
    return !showVerseGrid;
  }

  void _scheduleOverflowCheck(List<int> sortedVerses) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _checkContentOverflow(sortedVerses);
    });
  }

  void _checkContentOverflow(List<int> sortedVerses) {
    if (!mounted) return;
    if (sortedVerses.length < 4) {
      _updateScrubberState(canScroll: false, isVisible: false);
      return;
    }

    final renderBox =
        _contentColumnKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null || !renderBox.hasSize) return;

    final contentHeight = _topPadding + renderBox.size.height;
    final viewportHeight =
        (_scrollController.hasClients &&
            _scrollController.position.hasViewportDimension)
        ? _scrollController.position.viewportDimension
        : MediaQuery.sizeOf(context).height;

    final overflows = contentHeight > viewportHeight;
    _updateScrubberState(
      canScroll: overflows,
      isVisible: overflows ? null : false,
    );

    if (overflows && !_hasInitiallyShownScrubber && _isVerseSidebarEnabled) {
      _hasInitiallyShownScrubber = true;
      if (_isActive) {
        _showVerseScrubberWithTimeout();
      }
    }
  }

  void _handleActivePageChange() {
    if (_isActive) {
      _hasBeenActiveOrScrolled = true;
    } else if (_hasBeenActiveOrScrolled && !_hasPendingAnchorRestore) {
      _saveCurrentScrollAnchor();
    }
    updateKeepAlive();
    if (!_isVerseSidebarEnabled) return;
    if (_isActive && _doesContentOverflow) {
      _showVerseScrubberWithTimeout();
    } else {
      _hideVerseScrubber();
    }
  }

  void _handleTabActiveChange() {
    final isTabActive = _isTabActive;
    if (isTabActive == _lastKnownIsTabActive) return;
    _lastKnownIsTabActive = isTabActive;
    manager.setTabActive(isTabActive);

    if (!isTabActive) {
      // Save scroll anchor before clearing transient UI and dropping neighbors.
      if (_isPageActive &&
          _hasBeenActiveOrScrolled &&
          !_hasPendingAnchorRestore) {
        final anchor = _computeScrollAnchor() ?? _lastKnownScrollAnchor;
        _anchorAtDeactivate = anchor;
        _textSizeAtDeactivate = _lastRenderedTextSize;
        _screenHeightAtDeactivate = _lastScreenHeight;
        if (anchor != null) {
          _lastKnownScrollAnchor = anchor;
          widget.onSaveScrollAnchor?.call(
            widget.bookId,
            widget.chapter,
            anchor,
          );
        }
      }
      _cancelContinuedLongPressTimer();
      _isScrubbing = false;
      _hideVerseScrubber();
      _selectionController.clear();
      _setWordSelectionMode(false);
    } else {
      if (_isPageActive) {
        _hasBeenActiveOrScrolled = true;
      }
      // If text size or screen height changed while inactive, restore using
      // the saved verse anchor so the user lands back on the same verse.
      final anchor = _anchorAtDeactivate;
      final textSizeChanged =
          _textSizeAtDeactivate != null &&
          _lastRenderedTextSize != null &&
          (_lastRenderedTextSize! - _textSizeAtDeactivate!).abs() > 0.01;
      final heightChanged =
          _screenHeightAtDeactivate != null &&
          _lastScreenHeight != null &&
          (_lastScreenHeight! - _screenHeightAtDeactivate!).abs() > 10.0;
      _anchorAtDeactivate = null;
      _textSizeAtDeactivate = null;
      _screenHeightAtDeactivate = null;

      final activeVerse = _activeAudioVerse();
      final audioWillAutoScroll =
          _isPageActive &&
          activeVerse != null &&
          activeVerse > 0 &&
          !_isAutoScrollPaused &&
          widget.targetVerse == null;
      if (_isPageActive &&
          anchor != null &&
          (textSizeChanged || heightChanged) &&
          !audioWillAutoScroll) {
        _scheduleAnchorRestore(anchor);
      }
      if (_isPageActive) {
        if (activeVerse != _lastRenderedAudioVerse) {
          _lastRenderedAudioVerse = activeVerse;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              setState(() {});
            }
          });
        }
        if (activeVerse != null && activeVerse > 0) {
          if (_isAutoScrollPaused) {
            _scheduleOffScreenCheck(activeVerse);
          } else if (activeVerse != _lastAutoScrolledVerse &&
              widget.targetVerse == null) {
            _scheduleAudioAutoScroll(activeVerse);
          }
        }
      }
    }

    updateKeepAlive();
  }

  void _handleShowScrubberRequest() {
    if (!_isVerseSidebarEnabled || !_doesContentOverflow) return;
    if (_isActive) {
      _showVerseScrubberWithTimeout();
    }
  }

  void _showVerseScrubberWithTimeout({
    Duration duration = const Duration(seconds: 5),
  }) {
    if (!_isVerseSidebarEnabled || !_doesContentOverflow) return;
    _verseScrubberTimer?.cancel();
    _updateScrubberState(isVisible: true);
    _verseScrubberTimer = Timer(duration, () {
      if (mounted && !_isScrubbing) {
        _updateScrubberState(isVisible: false);
      }
    });
  }

  void _hideVerseScrubber() {
    _verseScrubberTimer?.cancel();
    _updateScrubberState(isVisible: false);
  }

  void _scrollFromScrubber(int verse) {
    _cancelPendingAnchorRestore();
    _verseScrollTimer?.cancel();
    _activeTargetVerse = null;
    _lastScrolledVerse = widget.targetVerse;
    _performScrollToVerse(verse);
  }

  @override
  void initState() {
    super.initState();
    _lastKnownIsTabActive = _isTabActive;
    _hasBeenActiveOrScrolled = _isActive;
    manager.setTabActive(_lastKnownIsTabActive);
    widget.activePageIndexListenable?.addListener(_handleActivePageChange);
    widget.isTabActiveListenable?.addListener(_handleTabActiveChange);
    widget.showScrubberNotifier?.addListener(_handleShowScrubberRequest);
    widget.zoomStartNotifier?.addListener(_handleZoomStart);
    _scrollController.addListener(_onScrollPositionChanged);
    _attachAudioListeners();
    manager.requestText(bookId: widget.bookId, chapter: widget.chapter);
    _selectionController.addListener(_handleSelectionChange);
    if (widget.targetSection != null) {
      _scrollToTargetSection(widget.targetSection);
    }
    if (widget.targetVerse != null) {
      _scrollToTargetVerse(widget.targetVerse);
    }
    if (widget.targetSection == null && widget.targetVerse == null) {
      final savedAnchor = widget.loadScrollAnchor?.call(
        widget.bookId,
        widget.chapter,
      );
      if (savedAnchor != null &&
          (savedAnchor.verse > 1 || savedAnchor.verseOffset > 0.5)) {
        _pendingScrollAnchor = savedAnchor;
        _hasPendingAnchorRestore = true;
      }
    }
  }

  void _handleZoomStart() {
    if (!_isActive) return;
    _verseAtZoomStart = _getTopVisibleVerse();
  }

  double _maxTopInset = 0.0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final topInset = MediaQuery.paddingOf(context).top;
    if (!_isTabActive) {
      if (_maxTopInset == 0.0 && topInset > 0.0) {
        _maxTopInset = topInset;
      }
      return;
    }
    if (!widget.isDistractionFree) {
      _maxTopInset = topInset;
    } else if (topInset > _maxTopInset) {
      _maxTopInset = topInset;
    }
  }

  double get _topPadding => _maxTopInset + 16.0;

  void _handleReaderTap() {
    if (_selectionController.hasSelection) {
      _selectionController.clear();
      return;
    }
    if (_isVerseScrubberVisible && !_isScrubbing) {
      _hideVerseScrubber();
      return;
    }
    widget.onToggleDistractionFree?.call();
  }

  @override
  void didUpdateWidget(covariant ChapterText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.activePageIndexListenable !=
        oldWidget.activePageIndexListenable) {
      oldWidget.activePageIndexListenable?.removeListener(
        _handleActivePageChange,
      );
      widget.activePageIndexListenable?.addListener(_handleActivePageChange);
      updateKeepAlive();
    } else if (widget.pageIndex != oldWidget.pageIndex) {
      updateKeepAlive();
    }
    if (widget.isTabActiveListenable != oldWidget.isTabActiveListenable) {
      oldWidget.isTabActiveListenable?.removeListener(_handleTabActiveChange);
      widget.isTabActiveListenable?.addListener(_handleTabActiveChange);
      _handleTabActiveChange();
    }
    if (widget.showScrubberNotifier != oldWidget.showScrubberNotifier) {
      oldWidget.showScrubberNotifier?.removeListener(
        _handleShowScrubberRequest,
      );
      widget.showScrubberNotifier?.addListener(_handleShowScrubberRequest);
    }
    if (widget.zoomStartNotifier != oldWidget.zoomStartNotifier) {
      oldWidget.zoomStartNotifier?.removeListener(_handleZoomStart);
      widget.zoomStartNotifier?.addListener(_handleZoomStart);
    }
    if (widget.bookId != oldWidget.bookId ||
        widget.chapter != oldWidget.chapter) {
      if (_hasBeenActiveOrScrolled && !_hasPendingAnchorRestore) {
        _saveCurrentScrollAnchor(
          bookId: oldWidget.bookId,
          chapter: oldWidget.chapter,
        );
      }
      _cancelPendingAnchorRestore();
      _lastKnownScrollAnchor = null;
      _anchorAtDeactivate = null;
      _hasBeenActiveOrScrolled = _isActive;
      _hasInitiallyShownScrubber = false;
      _updateScrubberState(canScroll: false, isVisible: false);
      _cachedRawHighlights = null;
      _cachedHighlightRanges = const [];
      _cachedVerseLines = null;
      _cachedSortedVerses = const [];
      _lastOverflowCheckLines = null;
      _invalidateVerseBoundsCache();
      _verseAtZoomStart = null;
      _lastRenderedTextSize = null;
      _lastRenderedAudioVerse = null;
      _lastAutoScrolledVerse = null;
      _isAutoScrollPaused = false;
      _lastManualScrollTime = null;
      _isCurrentVerseOffScreen = false;
      _verseScrubberTimer?.cancel();
      _cancelContinuedLongPressTimer();
      _setWordSelectionMode(false);
      _activePointers.clear();
      _primaryPointerId = null;
      _pointerDownPosition = null;
      _pointerMovedBeyondSlop = false;
      manager.requestText(bookId: widget.bookId, chapter: widget.chapter);
      if (widget.targetSection == null && widget.targetVerse == null) {
        final savedAnchor = widget.loadScrollAnchor?.call(
          widget.bookId,
          widget.chapter,
        );
        if (savedAnchor != null &&
            (savedAnchor.verse > 1 || savedAnchor.verseOffset > 0.5)) {
          _pendingScrollAnchor = savedAnchor;
          _hasPendingAnchorRestore = true;
        }
      }
    }
    if (oldWidget.isDistractionFree && !widget.isDistractionFree) {
      _maxTopInset = MediaQuery.paddingOf(context).top;
    }
    if (oldWidget.isDistractionFree &&
        !widget.isDistractionFree &&
        _isActive) {
      final activeVerse = _activeAudioVerse();
      if (activeVerse != null && activeVerse > 0) {
        if (_isAutoScrollPaused) {
          _scheduleOffScreenCheck(activeVerse);
        } else {
          _scheduleAudioAutoScroll(activeVerse);
        }
      }
    }
    if (widget.targetSection == null) {
      _sectionScrollTimer?.cancel();
      _lastScrolledSection = null;
    }
    if (widget.targetVerse == null) {
      _verseScrollTimer?.cancel();
      _lastScrolledVerse = null;
    }
    if (widget.targetSection != null &&
        (widget.targetSection != oldWidget.targetSection ||
            widget.targetSection != _lastScrolledSection)) {
      _cancelPendingAnchorRestore();
      _scrollToTargetSection(widget.targetSection);
    }
    if (widget.targetVerse != null &&
        (widget.targetVerse != oldWidget.targetVerse ||
            widget.targetVerse != _lastScrolledVerse)) {
      _cancelPendingAnchorRestore();
      _scrollToTargetVerse(widget.targetVerse);
    }
  }

  @override
  void dispose() {
    if (_hasBeenActiveOrScrolled && !_hasPendingAnchorRestore) {
      final anchor = _isActive
          ? (_computeScrollAnchor() ?? _lastKnownScrollAnchor)
          : (_anchorAtDeactivate ?? _lastKnownScrollAnchor);
      if (anchor != null) {
        widget.onSaveScrollAnchor?.call(widget.bookId, widget.chapter, anchor);
      }
    }
    _cancelContinuedLongPressTimer();
    _verseScrubberTimer?.cancel();
    _sectionScrollTimer?.cancel();
    _verseScrollTimer?.cancel();
    _resizeRestoreTimer?.cancel();
    _anchorRestoreTimer?.cancel();
    _detachAudioListeners();
    _scrollController.removeListener(_onScrollPositionChanged);
    widget.showScrubberNotifier?.removeListener(_handleShowScrubberRequest);
    widget.zoomStartNotifier?.removeListener(_handleZoomStart);
    widget.isTabActiveListenable?.removeListener(_handleTabActiveChange);
    widget.activePageIndexListenable?.removeListener(_handleActivePageChange);
    _selectionController.removeListener(_handleSelectionChange);
    _selectionController.dispose();
    _scrollController.dispose();
    _scrubberStateNotifier.dispose();
    manager.dispose();
    super.dispose();
  }

  void _cancelContinuedLongPressTimer() {
    _continuedLongPressTimer?.cancel();
    _continuedLongPressTimer = null;
  }

  void _setWordSelectionMode(bool value) {
    if (_isWordSelectionMode == value) return;
    _isWordSelectionMode = value;
    if (mounted) {
      widget.onWordSelectionModeChanged?.call(value);
    }
  }

  void _handlePointerDown(PointerDownEvent event) {
    _activePointers.add(event.pointer);
    if (_activePointers.length == 1) {
      _primaryPointerId = event.pointer;
      _pointerDownPosition = event.position;
      _pointerMovedBeyondSlop = false;
    } else {
      // Multi-touch (e.g. pinch-to-zoom) cancels escalation
      _pointerMovedBeyondSlop = true;
      _cancelContinuedLongPressTimer();
    }
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (event.pointer != _primaryPointerId || _pointerDownPosition == null) {
      return;
    }
    if ((event.position - _pointerDownPosition!).distance > kTouchSlop) {
      _pointerMovedBeyondSlop = true;
      _cancelContinuedLongPressTimer();
    }
  }

  void _handlePointerUpOrCancel(PointerEvent event) {
    _activePointers.remove(event.pointer);
    if (event.pointer == _primaryPointerId) {
      _cancelContinuedLongPressTimer();
      _primaryPointerId = null;
      _pointerDownPosition = null;
    }
  }

  void _handleSelectionRequested(int wordId, List<UsfmLine> verseLines) {
    _cancelContinuedLongPressTimer();
    _setWordSelectionMode(false);
    ScriptureLogic.highlightVerse(_selectionController, verseLines, wordId);

    if (_primaryPointerId != null && !_pointerMovedBeyondSlop) {
      _continuedLongPressTimer = Timer(
        ChapterText.continuedLongPressDuration,
        () => _promoteToWordSelection(wordId),
      );
    }
  }

  void _promoteToWordSelection(int wordId) {
    _continuedLongPressTimer = null;
    if (!mounted ||
        _primaryPointerId == null ||
        _pointerMovedBeyondSlop ||
        !_selectionController.hasSelection) {
      return;
    }
    HapticFeedback.selectionClick();
    _setWordSelectionMode(true);
    _selectionController.selectWord(wordId);
  }

  void _handleSelectionChange() {
    if (_selectionController.hasSelection) {
      _hideVerseScrubber();
    } else {
      _cancelContinuedLongPressTimer();
      _setWordSelectionMode(false);
    }
    if (mounted && widget.onSelectionChanged != null) {
      widget.onSelectionChanged!(_selectionController);
    }
  }

  void _scrollToTargetSection([String? section, int attempt = 0]) {
    final target = section ?? widget.targetSection;
    if (target == null || target.isEmpty) return;
    if (target == _lastScrolledSection) return;
    if (attempt == 0 && target == _activeTargetSection) return;

    _sectionScrollTimer?.cancel();
    _activeTargetSection = target;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        _activeTargetSection = null;
        return;
      }
      final targetOffset = _performScrollToSection(
        target,
        animate: _isTabActive,
      );
      if (targetOffset != null) {
        _lastScrolledSection = target;
        _activeTargetSection = null;
        final targetAnchor = _anchorForPixels(targetOffset);
        if (targetAnchor != null) {
          _recordScrollAnchor(targetAnchor);
          if (!_isTabActive) {
            _anchorAtDeactivate = targetAnchor;
          }
        }
        if (target == widget.targetSection) {
          widget.onTargetSectionScrolled?.call();
        }
      } else if (attempt < 15) {
        _sectionScrollTimer = Timer(const Duration(milliseconds: 50), () {
          if (mounted && widget.targetSection == target) {
            _scrollToTargetSection(target, attempt + 1);
          } else {
            _activeTargetSection = null;
          }
        });
      } else {
        _activeTargetSection = null;
      }
    });
  }

  double? _performScrollToSection(String target, {bool animate = true}) {
    if (!_scrollController.hasClients) return null;
    if (!_scrollController.position.hasContentDimensions) return null;

    final renderObject = context.findRenderObject();
    if (renderObject == null || !renderObject.attached) return null;

    RenderPassage? passage;
    void findPassage(RenderObject ro) {
      if (passage != null) return;
      if (ro is RenderPassage) {
        passage = ro;
        return;
      }
      ro.visitChildren(findPassage);
    }

    findPassage(renderObject);

    if (passage == null || !passage!.hasSize) return null;

    RenderBox? child = passage!.firstChild;
    while (child != null) {
      if (child is RenderParagraph) {
        final text = _getParagraphText(child);
        if (_matchesHeading(text, target)) {
          final parentData = child.parentData as PassageParentData;
          final passageOffset = _getPassageOffsetInColumn(passage!);
          final targetOffset = passageOffset + parentData.offset.dy;
          final maxScroll = _scrollController.position.maxScrollExtent;
          if (targetOffset > 50.0 && maxScroll <= 0.0) {
            return null;
          }
          final scrollOffset = targetOffset.clamp(0.0, maxScroll);
          if (animate) {
            _scrollController.animateTo(
              scrollOffset,
              duration: const Duration(milliseconds: 350),
              curve: Curves.easeInOut,
            );
          } else {
            _scrollController.jumpTo(scrollOffset);
          }
          return scrollOffset;
        }
      }
      child = (child.parentData as PassageParentData).nextSibling;
    }
    return null;
  }

  void _scrollToTargetVerse([int? verse, int attempt = 0]) {
    final target = verse ?? widget.targetVerse;
    if (target == null || target <= 0) return;
    if (target == _lastScrolledVerse) return;
    if (attempt == 0 && target == _activeTargetVerse) return;

    _verseScrollTimer?.cancel();
    _activeTargetVerse = target;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        _activeTargetVerse = null;
        return;
      }
      final success = _performScrollToVerse(target, animate: _isTabActive);
      if (success) {
        _lastScrolledVerse = target;
        _activeTargetVerse = null;
        final targetAnchor = ChapterScrollAnchor(verse: target);
        _recordScrollAnchor(targetAnchor);
        if (!_isTabActive) {
          _anchorAtDeactivate = targetAnchor;
        }
        if (target == widget.targetVerse) {
          widget.onTargetVerseScrolled?.call();
        }
      } else if (attempt < 15) {
        _verseScrollTimer = Timer(const Duration(milliseconds: 50), () {
          if (mounted && widget.targetVerse == target) {
            _scrollToTargetVerse(target, attempt + 1);
          } else {
            _activeTargetVerse = null;
          }
        });
      } else {
        _activeTargetVerse = null;
      }
    });
  }

  RenderPassage? _findRenderPassage() {
    final renderObject = context.findRenderObject();
    if (renderObject == null || !renderObject.attached) return null;

    RenderPassage? passage;
    void findPassage(RenderObject ro) {
      if (passage != null) return;
      if (ro is RenderPassage) {
        passage = ro;
        return;
      }
      ro.visitChildren(findPassage);
    }

    findPassage(renderObject);
    return passage;
  }

  int? _extractVerseFromElement(RenderBox elem) {
    if (elem is RenderVerseNumber) {
      return int.tryParse(elem.number);
    }
    if (elem is RenderWord) {
      final v = (elem.id ~/ 1000) % 1000;
      return v > 0 ? v : null;
    }
    if (elem is RenderTextAtom) {
      RenderBox? atomChild = elem.firstChild;
      while (atomChild != null) {
        if (atomChild is RenderWord) {
          final v = (atomChild.id ~/ 1000) % 1000;
          if (v > 0) return v;
        }
        atomChild = (atomChild.parentData as TextAtomParentData).nextSibling;
      }
    }
    return null;
  }

  int? _getVerseAtPassageY(RenderPassage passage, double passageY) {
    if (passageY <= 0) return 1;

    int? lastSeenVerse;

    RenderBox? child = passage.firstChild;
    while (child != null) {
      if (child is RenderParagraph) {
        final parentData = child.parentData as PassageParentData;
        final paragraphTop = parentData.offset.dy;
        final paragraphBottom = paragraphTop + child.size.height;

        RenderBox? elem = child.firstChild;
        while (elem != null) {
          final elemData = elem.parentData as ParagraphParentData;
          final elemY = paragraphTop + elemData.offset.dy;
          final v = _extractVerseFromElement(elem);

          if (v != null) {
            if (elemY <= passageY + 4.0) {
              lastSeenVerse = v;
            } else {
              return lastSeenVerse ?? v;
            }
          }
          elem = elemData.nextSibling;
        }

        if (passageY < paragraphBottom) {
          final dyInParagraph = (passageY - paragraphTop).clamp(
            0.0,
            child.size.height,
          );
          final wordId = child.getWordClosestToOffset(
            Offset(50.0, dyInParagraph),
          );
          if (wordId != null && wordId > 0) {
            final ref = Reference.fromWordId(packedInt: wordId);
            if (ref.verse != null && ref.verse! > 0) {
              return ref.verse;
            }
          }
          if (lastSeenVerse != null) return lastSeenVerse;
        }
      }
      child = (child.parentData as PassageParentData).nextSibling;
    }

    return lastSeenVerse ?? 1;
  }

  double _getPassageOffsetInColumn(RenderPassage passage) {
    final columnBox =
        _contentColumnKey.currentContext?.findRenderObject() as RenderBox?;
    if (columnBox != null && columnBox.attached && passage.attached) {
      try {
        return passage.localToGlobal(Offset.zero, ancestor: columnBox).dy;
      } catch (_) {}
    }
    return (passage.parentData is BoxParentData)
        ? (passage.parentData as BoxParentData).offset.dy
        : 0.0;
  }

  int? _getTopVisibleVerse() {
    if (!_scrollController.hasClients) return null;
    final passage = _findRenderPassage();
    if (passage == null || !passage.hasSize) return null;

    final scrollOffset = _scrollController.position.pixels;
    final passageOffset = _getPassageOffsetInColumn(passage);

    final passageY = scrollOffset - passageOffset;
    return _getVerseAtPassageY(passage, passageY);
  }

  double? _findVerseDyInParagraph(
    RenderParagraph paragraph,
    String targetVerseStr,
    int expectedPackedRef,
  ) {
    RenderBox? elem = paragraph.firstChild;
    while (elem != null) {
      final elemData = elem.parentData as ParagraphParentData;
      if (elem is RenderVerseNumber && elem.number == targetVerseStr) {
        return elemData.offset.dy;
      }
      if (elem is RenderWord && elem.id ~/ 1000 == expectedPackedRef) {
        return elemData.offset.dy;
      }
      if (elem is RenderTextAtom) {
        RenderBox? atomChild = elem.firstChild;
        while (atomChild != null) {
          if (atomChild is RenderWord &&
              atomChild.id ~/ 1000 == expectedPackedRef) {
            final atomData = atomChild.parentData as TextAtomParentData;
            return elemData.offset.dy + atomData.offset.dy;
          }
          atomChild = (atomChild.parentData as TextAtomParentData).nextSibling;
        }
      }
      elem = elemData.nextSibling;
    }
    return null;
  }

  double? _getVerseOffset(RenderPassage passage, int targetVerse) {
    if (targetVerse == 1) return 0.0;

    final passageOffset = _getPassageOffsetInColumn(passage);
    final targetVerseStr = targetVerse.toString();
    final expectedPackedRef =
        widget.bookId * 1000000 + widget.chapter * 1000 + targetVerse;

    RenderBox? child = passage.firstChild;
    while (child != null) {
      if (child is RenderParagraph) {
        final verseDy = _findVerseDyInParagraph(
          child,
          targetVerseStr,
          expectedPackedRef,
        );

        if (verseDy != null) {
          final parentData = child.parentData as PassageParentData;
          return passageOffset + parentData.offset.dy + verseDy;
        }
      }
      child = (child.parentData as PassageParentData).nextSibling;
    }
    return null;
  }

  ChapterScrollAnchor? _anchorForPixels(double pixels) {
    if (pixels <= 0.5) {
      return const ChapterScrollAnchor(verse: 1, verseOffset: 0.0);
    }
    final passage = _findRenderPassage();
    if (passage == null || !passage.hasSize) return null;
    final passageOffset = _getPassageOffsetInColumn(passage);
    final verse = _getVerseAtPassageY(passage, pixels - passageOffset) ?? 1;
    final verseTop = _getVerseOffset(passage, verse) ?? 0.0;
    final verseOffset = (pixels - verseTop).clamp(0.0, 2000.0);
    return ChapterScrollAnchor(verse: verse, verseOffset: verseOffset);
  }

  ChapterScrollAnchor? _computeScrollAnchor() {
    if (!_scrollController.hasClients ||
        !_scrollController.position.hasContentDimensions) {
      return null;
    }
    return _anchorForPixels(_scrollController.position.pixels);
  }

  void _recordScrollAnchor(
    ChapterScrollAnchor anchor, {
    int? bookId,
    int? chapter,
  }) {
    _lastKnownScrollAnchor = anchor;
    widget.onSaveScrollAnchor?.call(
      bookId ?? widget.bookId,
      chapter ?? widget.chapter,
      anchor,
    );
  }

  void _saveCurrentScrollAnchor({int? bookId, int? chapter}) {
    final anchor = _computeScrollAnchor();
    if (anchor == null) return;
    _recordScrollAnchor(anchor, bookId: bookId, chapter: chapter);
  }

  void _cancelPendingAnchorRestore() {
    _anchorRestoreTimer?.cancel();
    _anchorRestoreTimer = null;
    _isAnchorRestoreScheduled = false;
    _pendingScrollAnchor = null;
    _hasPendingAnchorRestore = false;
  }

  bool _performScrollToAnchor(ChapterScrollAnchor anchor) {
    if (!_scrollController.hasClients ||
        !_scrollController.position.hasContentDimensions) {
      return false;
    }
    final maxScroll = _scrollController.position.maxScrollExtent;
    if (anchor.verse <= 1) {
      if (anchor.verseOffset > 50.0 && maxScroll <= 0.0) {
        return false;
      }
      _scrollController.jumpTo(anchor.verseOffset.clamp(0.0, maxScroll));
      return true;
    }
    final passage = _findRenderPassage();
    if (passage == null || !passage.hasSize) return false;
    final verseTop = _getVerseOffset(passage, anchor.verse);
    if (verseTop == null) return false;
    final targetOffset = verseTop + anchor.verseOffset;
    if (targetOffset > 50.0 && maxScroll <= 0.0) {
      return false;
    }
    _scrollController.jumpTo(targetOffset.clamp(0.0, maxScroll));
    return true;
  }

  void _scheduleAnchorRestore(ChapterScrollAnchor anchor, [int attempt = 0]) {
    _anchorRestoreTimer?.cancel();
    _anchorRestoreTimer = null;
    _pendingScrollAnchor = anchor;
    _hasPendingAnchorRestore = true;
    _isAnchorRestoreScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_hasPendingAnchorRestore) {
        _isAnchorRestoreScheduled = false;
        return;
      }
      final current = _pendingScrollAnchor;
      if (current == null) {
        _hasPendingAnchorRestore = false;
        _isAnchorRestoreScheduled = false;
        return;
      }
      final success = _performScrollToAnchor(current);
      if (success) {
        _lastKnownScrollAnchor = current;
        _pendingScrollAnchor = null;
        _hasPendingAnchorRestore = false;
        _isAnchorRestoreScheduled = false;
        _anchorRestoreTimer = null;
      } else if (attempt < 15) {
        _anchorRestoreTimer = Timer(const Duration(milliseconds: 50), () {
          _anchorRestoreTimer = null;
          if (mounted && _hasPendingAnchorRestore) {
            _scheduleAnchorRestore(current, attempt + 1);
          } else {
            _isAnchorRestoreScheduled = false;
          }
        });
      } else {
        _pendingScrollAnchor = null;
        _hasPendingAnchorRestore = false;
        _isAnchorRestoreScheduled = false;
        _anchorRestoreTimer = null;
      }
    });
  }

  bool _performScrollToVerse(int targetVerse, {bool animate = true}) {
    if (!_scrollController.hasClients) return false;
    if (!_scrollController.position.hasContentDimensions) return false;

    if (targetVerse == 1) {
      if (animate) {
        _scrollController.animateTo(
          0.0,
          duration: const Duration(milliseconds: 350),
          curve: Curves.easeInOut,
        );
      } else {
        _scrollController.jumpTo(0.0);
      }
      return true;
    }

    final passage = _findRenderPassage();
    if (passage == null || !passage.hasSize) return false;

    final targetOffset = _getVerseOffset(passage, targetVerse);
    if (targetOffset == null) return false;

    final maxScroll = _scrollController.position.maxScrollExtent;
    if (targetOffset > 50.0 && maxScroll <= 0.0) {
      return false;
    }
    final scrollOffset = targetOffset.clamp(0.0, maxScroll);
    if (animate) {
      _scrollController.animateTo(
        scrollOffset,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeInOut,
      );
    } else {
      _scrollController.jumpTo(scrollOffset);
    }
    return true;
  }

  void _attachAudioListeners() {
    if (!getIt.isRegistered<AudioPlaybackManager>()) return;
    _audioManager = getIt<AudioPlaybackManager>();
    _audioManager!.isPlayerVisible.addListener(_onAudioStateChanged);
    _audioManager!.currentVerseNotifier.addListener(_onAudioStateChanged);
    _audioManager!.expandedPlayerHeightNotifier.addListener(
      _onExpandedPlayerHeightChanged,
    );
    _audioMediaSub = _audioManager!.mediaItemStream.listen((item) {
      _audioMediaItem = item;
      final bookId = item?.extras?['bookId'] as int?;
      final chapter = item?.extras?['chapter'] as int?;
      if (bookId == _lastAudioMediaBookId &&
          chapter == _lastAudioMediaChapter) {
        return;
      }
      _lastAudioMediaBookId = bookId;
      _lastAudioMediaChapter = chapter;
      _onAudioStateChanged();
    });
  }

  void _detachAudioListeners() {
    _audioMediaSub?.cancel();
    _audioMediaSub = null;
    _lastAudioMediaBookId = null;
    _lastAudioMediaChapter = null;
    _audioManager?.isPlayerVisible.removeListener(_onAudioStateChanged);
    _audioManager?.currentVerseNotifier.removeListener(_onAudioStateChanged);
    _audioManager?.expandedPlayerHeightNotifier.removeListener(
      _onExpandedPlayerHeightChanged,
    );
    _audioManager = null;
  }

  void _onExpandedPlayerHeightChanged() {
    if (!mounted || !_isActive) return;
    final activeVerse = _activeAudioVerse();
    if (activeVerse == null || activeVerse <= 0) return;
    if (_isAutoScrollPaused) {
      _scheduleOffScreenCheck(activeVerse);
    } else {
      _scheduleAudioAutoScroll(activeVerse);
    }
  }

  (int?, int?) _loadedAudioChapter() {
    final handler = _audioManager?.audioHandler;
    final bookId =
        handler?.currentBookId ?? (_audioMediaItem?.extras?['bookId'] as int?);
    final chapter =
        handler?.currentChapter ??
        (_audioMediaItem?.extras?['chapter'] as int?);
    return (bookId, chapter);
  }

  int? _activeAudioVerse() {
    final manager = _audioManager;
    if (manager == null || !manager.isPlayerVisible.value) return null;
    final (bookId, chapter) = _loadedAudioChapter();
    if (bookId != widget.bookId || chapter != widget.chapter) return null;
    return manager.currentVerseNotifier.value;
  }

  void _onAudioStateChanged() {
    if (!mounted) return;
    final activeVerse = _activeAudioVerse();

    if (!_isTabActive) {
      if (activeVerse == null) {
        _lastAutoScrolledVerse = null;
        _isAutoScrollPaused = false;
        _lastManualScrollTime = null;
        _isCurrentVerseOffScreen = false;
      }
      return;
    }

    if (activeVerse == null) {
      if (_lastRenderedAudioVerse == null &&
          _lastAutoScrolledVerse == null &&
          !_isAutoScrollPaused &&
          _lastManualScrollTime == null &&
          !_isCurrentVerseOffScreen) {
        return;
      }
      _lastRenderedAudioVerse = null;
      _lastAutoScrolledVerse = null;
      _isAutoScrollPaused = false;
      _lastManualScrollTime = null;
      _isCurrentVerseOffScreen = false;
      setState(() {});
      return;
    }

    if (_isActive && activeVerse > 0) {
      if (activeVerse != _lastAutoScrolledVerse) {
        if (_isAutoScrollPaused &&
            _lastManualScrollTime != null &&
            DateTime.now().difference(_lastManualScrollTime!) >=
                const Duration(seconds: 10)) {
          _isAutoScrollPaused = false;
          _lastManualScrollTime = null;
          _isCurrentVerseOffScreen = false;
        }
        if (!_isAutoScrollPaused) {
          _scheduleAudioAutoScroll(activeVerse);
        } else {
          _scheduleOffScreenCheck(activeVerse);
        }
      } else if (_isAutoScrollPaused) {
        _scheduleOffScreenCheck(activeVerse);
      }
    } else {
      _isCurrentVerseOffScreen = false;
    }

    if (activeVerse != _lastRenderedAudioVerse) {
      _lastRenderedAudioVerse = activeVerse;
      setState(() {});
    }
  }

  void _pauseAutoScrollForManualInteraction() {
    if (_activeAudioVerse() == null) {
      return;
    }
    _lastManualScrollTime = DateTime.now();
    if (!_isAutoScrollPaused) {
      setState(() {
        _isAutoScrollPaused = true;
      });
    }
    final activeVerse = _activeAudioVerse();
    if (activeVerse != null) {
      _updateCurrentVerseOffScreen(activeVerse);
    }
  }

  void _onScrollPositionChanged() {
    if (!_isAutoScrollPaused) return;
    final activeVerse = _activeAudioVerse();
    if (activeVerse == null) return;
    _updateCurrentVerseOffScreen(activeVerse);
  }

  void _syncAutoScrollPauseAfterManualScroll() {
    if (!mounted || !_isAutoScrollPaused) return;
    final activeVerse = _activeAudioVerse();
    if (activeVerse == null ||
        !_scrollController.hasClients ||
        !_scrollController.position.hasContentDimensions) {
      return;
    }
    final passage = _findRenderPassage();
    if (passage == null || !passage.hasSize) return;
    final bounds = _getVerseVerticalBounds(passage, activeVerse);
    if (bounds == null) return;

    final offScreen = _isVerseOutsideViewport(bounds.$1, bounds.$2);
    if (!offScreen) {
      setState(() {
        _isAutoScrollPaused = false;
        _lastManualScrollTime = null;
        _isCurrentVerseOffScreen = false;
      });
    } else if (_isCurrentVerseOffScreen != true) {
      setState(() {
        _isCurrentVerseOffScreen = true;
      });
    }
  }

  void _scheduleOffScreenCheck(int verse) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _updateCurrentVerseOffScreen(verse);
      }
    });
  }

  void _updateCurrentVerseOffScreen(int verse) {
    if (!_scrollController.hasClients ||
        !_scrollController.position.hasContentDimensions) {
      return;
    }
    final passage = _findRenderPassage();
    if (passage == null || !passage.hasSize) return;
    final bounds = _getVerseVerticalBounds(passage, verse);
    if (bounds == null) return;
    final offScreen = _isVerseOutsideViewport(bounds.$1, bounds.$2);
    if (offScreen != _isCurrentVerseOffScreen && mounted) {
      setState(() {
        _isCurrentVerseOffScreen = offScreen;
      });
    }
  }

  void _scheduleAudioAutoScroll(int verse, {bool force = false}) {
    if (_audioScrollScheduled && !force) return;
    _audioScrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _audioScrollScheduled = false;
      if (!mounted) return;
      final current = _activeAudioVerse();
      if (current == null) return;
      _autoScrollToVerseIfNeeded(current, force: force);
    });
  }

  (double, double)? _getVerseVerticalBounds(RenderPassage passage, int verse) {
    final passageOffset = _getPassageOffsetInColumn(passage);
    final passageSize = passage.size;
    final currentLines = manager.contentNotifier.value.lines;
    if (_cachedVerseBounds != null &&
        identical(_cachedBoundsPassage, passage) &&
        identical(_cachedBoundsLines, currentLines) &&
        _cachedBoundsVerse == verse &&
        _cachedBoundsPassageSize == passageSize &&
        _cachedBoundsPassageOffset == passageOffset) {
      return _cachedVerseBounds;
    }
    final targetVerseStr = verse.toString();
    final expectedPackedRef =
        widget.bookId * 1000000 + widget.chapter * 1000 + verse;

    double? minTop;
    double? maxBottom;

    void recordBounds(double top, double bottom) {
      minTop = (minTop == null || top < minTop!) ? top : minTop;
      maxBottom = (maxBottom == null || bottom > maxBottom!)
          ? bottom
          : maxBottom;
    }

    RenderBox? child = passage.firstChild;
    while (child != null) {
      if (child is RenderParagraph) {
        final pData = child.parentData as PassageParentData;
        final paragraphTop = passageOffset + pData.offset.dy;

        RenderBox? elem = child.firstChild;
        while (elem != null) {
          final elemData = elem.parentData as ParagraphParentData;
          bool matches = false;
          if (elem is RenderVerseNumber && elem.number == targetVerseStr) {
            matches = true;
          } else if (elem is RenderWord &&
              elem.id ~/ 1000 == expectedPackedRef) {
            matches = true;
          } else if (elem is RenderTextAtom) {
            RenderBox? atomChild = elem.firstChild;
            while (atomChild != null) {
              if (atomChild is RenderWord &&
                  atomChild.id ~/ 1000 == expectedPackedRef) {
                matches = true;
                break;
              }
              atomChild =
                  (atomChild.parentData as TextAtomParentData).nextSibling;
            }
          }

          if (matches) {
            final top = paragraphTop + elemData.offset.dy;
            final bottom = top + elem.size.height;
            recordBounds(top, bottom);
          }
          elem = elemData.nextSibling;
        }
      }
      child = (child.parentData as PassageParentData).nextSibling;
    }

    if (minTop == null || maxBottom == null) return null;
    final result = (minTop!, maxBottom!);
    _cachedBoundsPassage = passage;
    _cachedBoundsLines = currentLines;
    _cachedBoundsVerse = verse;
    _cachedBoundsPassageSize = passageSize;
    _cachedBoundsPassageOffset = passageOffset;
    _cachedVerseBounds = result;
    return result;
  }

  double _expandedPlayerOverlap(double viewportHeight) {
    final sheetHeight =
        _audioManager?.expandedPlayerHeightNotifier.value ?? 0.0;
    if (sheetHeight <= 0.0 || !mounted) return 0.0;
    final screenHeight = _lastScreenHeight ?? MediaQuery.sizeOf(context).height;
    final sheetTopGlobal = screenHeight - sheetHeight;
    final storageContext = _scrollController.position.context.storageContext;
    final scrollBox = storageContext.findRenderObject() as RenderBox?;
    if (scrollBox != null && scrollBox.hasSize && scrollBox.attached) {
      final scrollBottomGlobal = scrollBox
          .localToGlobal(Offset(0, viewportHeight))
          .dy;
      return (scrollBottomGlobal - sheetTopGlobal).clamp(0.0, viewportHeight);
    }
    return sheetHeight.clamp(0.0, viewportHeight);
  }

  bool _isVerseOutsideViewport(double verseTop, double verseBottom) {
    final scrollOffset = _scrollController.offset;
    final viewportHeight = _scrollController.position.viewportDimension;
    final bottomObscured = _expandedPlayerOverlap(viewportHeight);
    // _getVerseVerticalBounds returns offsets relative to the content Column,
    // which is shifted down inside the scroll view by _topPadding.
    final scrollVerseTop = verseTop + _topPadding;
    final scrollVerseBottom = verseBottom + _topPadding;
    final visibleTop = scrollOffset + _topPadding;
    final visibleBottom = scrollOffset + viewportHeight - bottomObscured;
    return scrollVerseTop < visibleTop + 8.0 ||
        scrollVerseBottom > visibleBottom - 24.0;
  }

  void _autoScrollToVerseIfNeeded(int verse, {bool force = false}) {
    if (!_scrollController.hasClients ||
        !_scrollController.position.hasContentDimensions) {
      return;
    }
    final passage = _findRenderPassage();
    if (passage == null || !passage.hasSize) return;

    final bounds = _getVerseVerticalBounds(passage, verse);
    if (bounds == null) return;

    _lastAutoScrolledVerse = verse;
    if (!force && !_isVerseOutsideViewport(bounds.$1, bounds.$2)) {
      return;
    }

    final maxScroll = _scrollController.position.maxScrollExtent;
    const double topMargin = 16.0;
    final scrollVerseTop = bounds.$1 + _topPadding;
    final targetOffset = (scrollVerseTop - _topPadding - topMargin).clamp(
      0.0,
      maxScroll,
    );
    _scrollController.animateTo(
      targetOffset,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeInOut,
    );
  }

  void _jumpToCurrentAudioVerse() {
    final activeVerse = _activeAudioVerse();
    if (activeVerse == null) return;
    setState(() {
      _isAutoScrollPaused = false;
      _lastManualScrollTime = null;
      _isCurrentVerseOffScreen = false;
    });
    _autoScrollToVerseIfNeeded(activeVerse, force: true);
  }

  void _scheduleRestoreVerseAfterResize(int? verse, [int attempt = 0]) {
    if (verse == null || !_isActive) return;
    _resizeRestoreTimer?.cancel();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isActive) return;
      final success = _performScrollToVerse(verse, animate: false);
      if (!success && attempt < 5) {
        _resizeRestoreTimer?.cancel();
        _resizeRestoreTimer = Timer(const Duration(milliseconds: 30), () {
          if (mounted && _isActive) {
            _scheduleRestoreVerseAfterResize(verse, attempt + 1);
          }
        });
      }
    });
  }

  String _getParagraphText(RenderBox p) {
    final words = <String>[];
    void collectWords(RenderObject ro) {
      if (ro is RenderWord) {
        words.add(ro.text);
        return;
      }
      ro.visitChildren(collectWords);
    }

    collectWords(p);
    return words.join(' ');
  }

  bool _matchesHeading(String text, String target) {
    final cleanText = BsbTextLocalizer.localizeHeading(text)
        .replaceAll(RegExp(r'[^\w\s]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim()
        .toLowerCase();
    final cleanTarget = BsbTextLocalizer.localizeHeading(target)
        .replaceAll(RegExp(r'[^\w\s]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim()
        .toLowerCase();
    if (cleanText.isEmpty || cleanTarget.isEmpty) return false;
    return cleanText == cleanTarget ||
        cleanText.startsWith(cleanTarget) ||
        cleanTarget.startsWith(cleanText);
  }

  Widget _buildReadingPlanButton() {
    if (!getIt.isRegistered<ReadingPlanService>()) {
      return const SizedBox.shrink();
    }
    final service = getIt<ReadingPlanService>();
    return ValueListenableBuilder<UserPlanProgress?>(
      valueListenable: service.activeProgressNotifier,
      builder: (context, progress, child) {
        if (progress == null || progress.isPlanFinished) {
          return const SizedBox.shrink();
        }
        final plan = service.getActivePlan();
        if (plan == null) return const SizedBox.shrink();

        final nextDayNum = progress.nextUncompletedDayNumber;
        if (nextDayNum <= 0 || nextDayNum > plan.days.length) {
          return const SizedBox.shrink();
        }

        final currentDay = plan.days[nextDayNum - 1];

        final readingIndex = currentDay.readings.indexWhere(
          (r) =>
              r.bookId == widget.bookId &&
              widget.chapter >= r.startChapter &&
              widget.chapter <= r.endChapter,
        );

        if (readingIndex == -1) return const SizedBox.shrink();

        final reading = currentDay.readings[readingIndex];
        final isCompleted = progress.isReadingCompleted(nextDayNum, reading);
        final isLastChapterOfReading = widget.chapter == reading.endChapter;

        // Remaining unread readings in this day: prefer ones after current, then wrap
        // around to earlier unread readings so jumping to the last reading doesn't
        // falsely declare the entire day completed.
        final remainingUnreadReadings = <PlanReading>[
          for (int i = readingIndex + 1; i < currentDay.readings.length; i++)
            if (!progress.isReadingCompleted(
              nextDayNum,
              currentDay.readings[i],
            ))
              currentDay.readings[i],
          for (int i = 0; i < readingIndex; i++)
            if (!progress.isReadingCompleted(
              nextDayNum,
              currentDay.readings[i],
            ))
              currentDay.readings[i],
        ];

        final completesDay =
            isLastChapterOfReading && remainingUnreadReadings.isEmpty;

        return Padding(
          padding: const EdgeInsets.only(top: 48.0, bottom: 24.0),
          child: Align(
            alignment: Alignment.centerRight,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Reading plan',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant
                        .withValues(alpha: 0.7),
                  ),
                ),
                const SizedBox(height: 6),
                FilledButton.tonal(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  onPressed: () async {
                    if (isLastChapterOfReading && !isCompleted) {
                      await service.toggleReadingComplete(nextDayNum, reading);
                    }

                    if (!completesDay) {
                      int nextBookId = widget.bookId;
                      int nextChapter = widget.chapter + 1;

                      if (isLastChapterOfReading) {
                        final nextReading = remainingUnreadReadings.first;
                        nextBookId = nextReading.bookId;
                        nextChapter = nextReading.startChapter;
                      }

                      if (getIt.isRegistered<TabManager>()) {
                        getIt<TabManager>().openTabOrReuse(
                          nextBookId,
                          nextChapter,
                          previousChapters: [
                            (bookId: widget.bookId, chapter: widget.chapter),
                          ],
                        );
                      }
                    } else {
                      final updatedProgress =
                          service.activeProgressNotifier.value;
                      final isActuallyComplete =
                          updatedProgress?.isDayCompleted(currentDay) ?? false;
                      if (isActuallyComplete && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Day $nextDayNum completed!'),
                            behavior: SnackBarBehavior.floating,
                            duration: const Duration(seconds: 2),
                          ),
                        );
                      }
                    }
                  },
                  child: Text(completesDay ? 'Finished' : 'Next Chapter'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  List<HighlightRange> _resolveHighlightRanges({
    required List<Highlight> rawHighlights,
    required Brightness brightness,
    required int? activeAudioVerse,
    required Color primaryColor,
  }) {
    final normalizedAudioVerse =
        (activeAudioVerse != null && activeAudioVerse > 0)
        ? activeAudioVerse
        : null;
    if (identical(rawHighlights, _cachedRawHighlights) &&
        brightness == _cachedHighlightBrightness &&
        normalizedAudioVerse == _cachedHighlightAudioVerse &&
        primaryColor == _cachedHighlightPrimaryColor) {
      return _cachedHighlightRanges;
    }
    _cachedRawHighlights = rawHighlights;
    _cachedHighlightBrightness = brightness;
    _cachedHighlightAudioVerse = normalizedAudioVerse;
    _cachedHighlightPrimaryColor = primaryColor;
    if (normalizedAudioVerse == null && rawHighlights.isEmpty) {
      _cachedHighlightRanges = const [];
      return _cachedHighlightRanges;
    }
    _cachedHighlightRanges = <HighlightRange>[
      if (normalizedAudioVerse != null)
        HighlightRange(
          startId:
              (widget.bookId * 1000000 +
                  widget.chapter * 1000 +
                  normalizedAudioVerse) *
              1000,
          endId:
              (widget.bookId * 1000000 +
                  widget.chapter * 1000 +
                  normalizedAudioVerse) *
              1000 +
              999,
          color: primaryColor.withValues(alpha: 0.12),
        ),
      ...rawHighlights.map((h) => h.toHighlightRange(brightness)),
    ];
    return _cachedHighlightRanges;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final screenHeight = MediaQuery.sizeOf(context).height;
    if (_lastScreenHeight != null &&
        _isActive &&
        (screenHeight - _lastScreenHeight!).abs() > 10) {
      final verseToRestore = _getTopVisibleVerse();
      _scheduleRestoreVerseAfterResize(verseToRestore);
    }
    _lastScreenHeight = screenHeight;
    final brightness = Theme.of(context).brightness;
    final textSizeListenable = getIt.isRegistered<AppState>()
        ? getIt<AppState>().textSizeNotifier
        : ValueNotifier<double>(manager.textSize);
    final wordsOfJesusInRedListenable = getIt.isRegistered<AppState>()
        ? getIt<AppState>().wordsOfJesusInRedNotifier
        : ValueNotifier<bool>(false);
    final addedWordsInItalicsListenable = getIt.isRegistered<AppState>()
        ? getIt<AppState>().addedWordsInItalicsNotifier
        : ValueNotifier<bool>(false);

    return ValueListenableBuilder<double>(
      valueListenable: textSizeListenable,
      builder: (context, currentTextSize, child) {
        if (_lastRenderedTextSize != null &&
            (currentTextSize - _lastRenderedTextSize!).abs() > 0.01) {
          _invalidateVerseBoundsCache();
          if (_isActive) {
            final verseToRestore = _verseAtZoomStart ?? _getTopVisibleVerse();
            _verseAtZoomStart = null;
            _scheduleRestoreVerseAfterResize(verseToRestore);
          }
        }
        _lastRenderedTextSize = currentTextSize;

        return ValueListenableBuilder<bool>(
          valueListenable: wordsOfJesusInRedListenable,
          builder: (context, wordsOfJesusInRed, child) {
            return ValueListenableBuilder<bool>(
              valueListenable: addedWordsInItalicsListenable,
              builder: (context, addedWordsInItalics, child) {
                return ValueListenableBuilder<ChapterContent>(
              valueListenable: manager.contentNotifier,
              builder: (context, content, child) {
                final verseLines = content.lines;
                final rawHighlights = content.highlights;
                final noteMarkers = content.noteMarkers;

                if (verseLines.isNotEmpty &&
                    widget.targetSection != null &&
                    _lastScrolledSection != widget.targetSection) {
                  _scrollToTargetSection(widget.targetSection);
                }
                if (verseLines.isNotEmpty &&
                    widget.targetVerse != null &&
                    _lastScrolledVerse != widget.targetVerse) {
                  _scrollToTargetVerse(widget.targetVerse);
                }
                if (verseLines.isNotEmpty &&
                    _hasPendingAnchorRestore &&
                    _pendingScrollAnchor != null &&
                    widget.targetSection == null &&
                    widget.targetVerse == null &&
                    !_isAnchorRestoreScheduled) {
                  _scheduleAnchorRestore(_pendingScrollAnchor!);
                }
                if (!identical(verseLines, _cachedVerseLines)) {
                  _cachedVerseLines = verseLines;
                  final verses = <int>{};
                  for (final line in verseLines) {
                    if (line.verse > 0) {
                      verses.add(line.verse);
                    }
                  }
                  _cachedSortedVerses = verses.toList()..sort();
                }
                final sortedVerses = _cachedSortedVerses;

                if (sortedVerses.isNotEmpty &&
                    (!identical(verseLines, _lastOverflowCheckLines) ||
                        _lastOverflowCheckTextSize != currentTextSize ||
                        _lastOverflowCheckScreenHeight != screenHeight)) {
                  _lastOverflowCheckLines = verseLines;
                  _lastOverflowCheckTextSize = currentTextSize;
                  _lastOverflowCheckScreenHeight = screenHeight;
                  _scheduleOverflowCheck(sortedVerses);
                }

                final activeAudioVerse = _activeAudioVerse();
                if (verseLines.isNotEmpty &&
                    _isActive &&
                    widget.targetVerse == null &&
                    activeAudioVerse != null &&
                    activeAudioVerse > 0 &&
                    !_isAutoScrollPaused &&
                    _lastAutoScrolledVerse != activeAudioVerse) {
                  _scheduleAudioAutoScroll(activeAudioVerse);
                }

                final highlights = _resolveHighlightRanges(
                  rawHighlights: rawHighlights,
                  brightness: brightness,
                  activeAudioVerse: activeAudioVerse,
                  primaryColor: Theme.of(context).colorScheme.primary,
                );

                return ClipRect(
                  child: Stack(
                    children: [
                      NotificationListener<ScrollNotification>(
                        onNotification: (notification) {
                          if (notification is ScrollStartNotification &&
                              notification.dragDetails != null) {
                            _hasBeenActiveOrScrolled = true;
                            _cancelPendingAnchorRestore();
                            _isUserDragging = true;
                            _pauseAutoScrollForManualInteraction();
                            if (_isVerseScrubberVisible && !_isScrubbing) {
                              _hideVerseScrubber();
                            }
                          } else if (notification is ScrollUpdateNotification &&
                              notification.dragDetails != null) {
                            _lastManualScrollTime = DateTime.now();
                          } else if (notification is ScrollEndNotification) {
                            if (_hasBeenActiveOrScrolled &&
                                !_hasPendingAnchorRestore) {
                              _saveCurrentScrollAnchor();
                            }
                            if (_isUserDragging || _isAutoScrollPaused) {
                              _isUserDragging = false;
                              _lastManualScrollTime = DateTime.now();
                              _syncAutoScrollPauseAfterManualScroll();
                            }
                          }
                          return false;
                        },
                        child: SingleChildScrollView(
                          controller: _scrollController,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _handleReaderTap,
                            child: SizedBox(
                              width: double.infinity,
                              child: Padding(
                                padding: EdgeInsets.only(
                                  left: 16.0,
                                  top: _topPadding,
                                  right: 16.0,
                                  bottom: screenHeight * 0.8,
                                ),
                                child: Column(
                                  key: _contentColumnKey,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        bottom: 24.0,
                                      ),
                                      child: Text(
                                        _chapterTitle,
                                        key: ValueKey(
                                          'chapter_header_${widget.bookId}_${widget.chapter}',
                                        ),
                                        style: Theme.of(context)
                                            .textTheme
                                            .headlineMedium
                                            ?.copyWith(
                                              fontSize: currentTextSize * 1.5,
                                              fontWeight: FontWeight.bold,
                                            ),
                                        textAlign: TextAlign.center,
                                      ),
                                    ),
                                    Listener(
                                      behavior: HitTestBehavior.translucent,
                                      onPointerDown: _handlePointerDown,
                                      onPointerMove: _handlePointerMove,
                                      onPointerUp: _handlePointerUpOrCancel,
                                      onPointerCancel: _handlePointerUpOrCancel,
                                      child: UsfmWidget(
                                        verseLines: verseLines,
                                        selectionController:
                                            _selectionController,
                                        autoScrollEdgeInsets: EdgeInsets.only(
                                          top: _topPadding,
                                          bottom: 80.0,
                                        ),
                                        highlights: highlights,
                                        noteMarkers: noteMarkers,
                                        onFootnoteTapped: _onFootnoteTapped,
                                        onNoteTapped: _onNoteTapped,
                                        onAmbiguousTapped: _onAmbiguousTapped,
                                        onTapWhitespace: _handleReaderTap,
                                        onWordTapped: (id) {
                                          log("Tapped word $id");
                                          _handleReaderTap();
                                        },
                                        onSelectionRequested: (wordId) =>
                                            _handleSelectionRequested(
                                              wordId,
                                              verseLines,
                                            ),
                                        styleBuilder: (format) =>
                                            buildScriptureParagraphStyle(
                                              context,
                                              format: format,
                                              baseStyle: Theme.of(context)
                                                  .textTheme
                                                  .bodyMedium!
                                                  .copyWith(
                                                    fontSize: currentTextSize,
                                                  ),
                                              wordsOfJesusInRed:
                                                  wordsOfJesusInRed,
                                              addedWordsInItalics:
                                                  addedWordsInItalics,
                                            ),
                                      ),
                                    ),
                                    _buildReadingPlanButton(),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      _buildVerseScrubberOverlay(sortedVerses),
                      if (_isActive &&
                          _isAutoScrollPaused &&
                          _isCurrentVerseOffScreen &&
                          activeAudioVerse != null &&
                          activeAudioVerse > 0)
                        Positioned(
                          bottom: 16.0,
                          left: 0,
                          right: 0,
                          child: Center(
                            child: ActionChip(
                              avatar: const Icon(Icons.my_location, size: 16),
                              label: Text('Jump to verse $activeAudioVerse'),
                              onPressed: _jumpToCurrentAudioVerse,
                            ),
                          ),
                        ),
                    ],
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
  }

  Widget _buildVerseScrubberOverlay(List<int> sortedVerses) {
    final appState = getIt.isRegistered<AppState>() ? getIt<AppState>() : null;
    if (appState != null) {
      return ValueListenableBuilder<bool>(
        valueListenable: appState.showVerseGridNotifier,
        builder: (context, showVerseGrid, child) {
          if (showVerseGrid) {
            return const SizedBox.shrink();
          }
          return _buildVerseScrubberWidget(sortedVerses);
        },
      );
    }
    final userSettings = getIt.isRegistered<UserSettings>()
        ? getIt<UserSettings>()
        : null;
    if (userSettings?.showVerseGrid ?? false) {
      return const SizedBox.shrink();
    }
    return _buildVerseScrubberWidget(sortedVerses);
  }

  Widget _buildVerseScrubberWidget(List<int> sortedVerses) {
    Widget buildForActiveTab() {
      return ValueListenableBuilder<({bool canScroll, bool isVisible})>(
        valueListenable: _scrubberStateNotifier,
        builder: (context, scrubberState, _) {
          if (widget.activePageIndexListenable != null &&
              widget.pageIndex != null) {
            return ValueListenableBuilder<int>(
              valueListenable: widget.activePageIndexListenable!,
              builder: (context, activeIndex, _) {
                final isCurrentActivePage = activeIndex == widget.pageIndex;
                return VerseScrubber(
                  verses: sortedVerses,
                  isActive: isCurrentActivePage,
                  isVisible: scrubberState.isVisible,
                  canScroll: scrubberState.canScroll,
                  isDistractionFree: widget.isDistractionFree,
                  onVerseSelected: (verse) {
                    _scrollFromScrubber(verse);
                    _hideVerseScrubber();
                  },
                  onDismiss: () {
                    _hideVerseScrubber();
                  },
                  onInteractionStart: () {
                    _isScrubbing = true;
                    _verseScrubberTimer?.cancel();
                  },
                  onInteractionEnd: () {
                    _isScrubbing = false;
                    if (_isVerseScrubberVisible) {
                      _showVerseScrubberWithTimeout();
                    }
                  },
                );
              },
            );
          }
          return VerseScrubber(
            verses: sortedVerses,
            isVisible: scrubberState.isVisible,
            canScroll: scrubberState.canScroll,
            isDistractionFree: widget.isDistractionFree,
            onVerseSelected: (verse) {
              _scrollFromScrubber(verse);
              _hideVerseScrubber();
            },
            onDismiss: () {
              _hideVerseScrubber();
            },
            onInteractionStart: () {
              _isScrubbing = true;
              _verseScrubberTimer?.cancel();
            },
            onInteractionEnd: () {
              _isScrubbing = false;
              if (_isVerseScrubberVisible) {
                _showVerseScrubberWithTimeout();
              }
            },
          );
        },
      );
    }

    final tabActiveListenable = widget.isTabActiveListenable;
    if (tabActiveListenable == null) {
      return buildForActiveTab();
    }
    return ValueListenableBuilder<bool>(
      valueListenable: tabActiveListenable,
      builder: (context, isTabActive, _) {
        if (!isTabActive) {
          return const SizedBox.shrink();
        }
        return buildForActiveTab();
      },
    );
  }

  Future<void> _onAmbiguousTapped({
    required int wordId,
    required String footnoteText,
    required String noteId,
  }) async {
    final note = await manager.getNoteById(noteId);
    final ref = Reference.fromWordId(packedInt: wordId);

    if (!mounted) return;

    await AnnotationDisambiguationSheet.show(
      context: context,
      title: ref.toString(),
      notePreview: note?.content ?? '',
      footnotePreview: footnoteText
          .replaceAll(RegExp(r'\\[a-z0-9*]+'), '')
          .trim(),
      onSelectNote: () => _onNoteTapped(noteId),
      onSelectFootnote: () => _onFootnoteTapped(footnoteText),
    );
  }

  Future<void> _onNoteTapped(String noteId) async {
    final note = await manager.getNoteById(noteId);
    if (note == null || !mounted) return;

    final ref = Reference.fromWordId(
      packedInt: note.startWordId,
      packedIntEnd: note.endWordId,
    );

    String? passageText = note.passageText;
    if (passageText == null || passageText.isEmpty) {
      passageText = await getIt<DatabaseHelper>().getTextForRange(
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
      onSave: (newContent) => manager.saveNote(
        bookId: note.bookId,
        chapter: note.chapter,
        startWordId: note.startWordId,
        endWordId: note.endWordId,
        content: newContent,
        passageText: passageText,
        existingNoteId: note.id,
      ),
      onDelete: () => manager.deleteNote(note.id),
    );
  }

  void _onFootnoteTapped(String footnoteText) {
    showDialog(
      context: context,
      builder: (context) => _FootnoteDialog(
        footnoteText: footnoteText,
        manager: manager,
        onShowDetails: _showDetailsDialog,
      ),
    );
  }

  Future<void> _showDetailsDialog(String title, List<UsfmLine> passage) async {
    if (!mounted) return;
    final fontSize = manager.textSize;
    final reference = Reference.tryParse(title);
    await showDialog(
      context: context,
      builder: (BuildContext context) {
        return _FootnoteDetailsDialog(
          title: title,
          passage: passage,
          fontSize: fontSize,
          reference: reference,
          onFootnoteTapped: _onFootnoteTapped,
        );
      },
    );
  }
}

class _FootnoteDetailsDialog extends StatefulWidget {
  const _FootnoteDetailsDialog({
    required this.title,
    required this.passage,
    required this.fontSize,
    required this.reference,
    required this.onFootnoteTapped,
  });

  final String title;
  final List<UsfmLine> passage;
  final double fontSize;
  final Reference? reference;
  final ValueChanged<String> onFootnoteTapped;

  @override
  State<_FootnoteDetailsDialog> createState() => _FootnoteDetailsDialogState();
}

class _FootnoteDetailsDialogState extends State<_FootnoteDetailsDialog> {
  final _selectionController = ScriptureSelectionController();

  @override
  void dispose() {
    _selectionController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reference = widget.reference;
    return Dialog(
      child: Container(
        padding: const EdgeInsets.all(16.0),
        constraints: const BoxConstraints(maxHeight: 400),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                if (reference != null) const SizedBox(width: 48),
                Expanded(
                  child: Text(
                    widget.title,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: widget.fontSize,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (reference != null)
                  IconButton(
                    icon: const Icon(Icons.open_in_new),
                    tooltip: 'Open in new tab',
                    onPressed: () {
                      Navigator.of(context)
                          .popUntil((route) => route is! PopupRoute);
                      if (getIt.isRegistered<TabManager>()) {
                        getIt<TabManager>().openTab(
                          reference.bookId,
                          reference.chapter,
                          null,
                          reference.verse,
                        );
                      }
                    },
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Flexible(
              child: SingleChildScrollView(
                child: UsfmWidget(
                  verseLines: widget.passage,
                  selectionController: _selectionController,
                  selectionColor: Theme.of(context).colorScheme.primary
                      .withValues(alpha: 0.3),
                  onFootnoteTapped: widget.onFootnoteTapped,
                  styleBuilder: (format) => buildScriptureParagraphStyle(
                    context,
                    format: format,
                    baseStyle: Theme.of(context).textTheme.bodyMedium!
                        .copyWith(fontSize: widget.fontSize),
                    wordsOfJesusInRed: getIt.isRegistered<AppState>()
                        ? getIt<AppState>().wordsOfJesusInRedNotifier.value
                        : false,
                    addedWordsInItalics: getIt.isRegistered<AppState>()
                        ? getIt<AppState>().addedWordsInItalicsNotifier.value
                        : false,
                  ),
                  showHeadings: false,
                  showVerseNumbers: false,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FootnoteDialog extends StatefulWidget {
  final String footnoteText;
  final ChapterManager manager;
  final void Function(String keyword, List<UsfmLine> details) onShowDetails;

  const _FootnoteDialog({
    required this.footnoteText,
    required this.manager,
    required this.onShowDetails,
  });

  @override
  State<_FootnoteDialog> createState() => _FootnoteDialogState();
}

class _FootnoteDialogState extends State<_FootnoteDialog> {
  final List<GestureRecognizer> _recognizers = [];
  TextSpan? _content;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _disposeRecognizers();
    _content = formatFootnote(
      footnote: widget.footnoteText,
      highlightColor: Theme.of(context).colorScheme.primary,
      keywords: widget.manager.footnoteKeywords(),
      recognizersToDispose: _recognizers,
      onTapKeyword: (keyword, count) async {
        if (count == 1) {
          Navigator.of(context).pop();
        }
        final text = await widget.manager.lookupFootnoteDetails(keyword);
        if (!mounted || text == null) return;
        widget.onShowDetails(keyword, text);
      },
    );
  }

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      content: SelectableText.rich(
        _content ?? const TextSpan(),
        style: TextStyle(fontSize: widget.manager.textSize),
      ),
    );
  }
}

TextSpan formatFootnote({
  required String footnote,
  required Color highlightColor,
  required RegExp keywords,
  required void Function(String tappedKeyword, int keywordCount) onTapKeyword,
  List<GestureRecognizer>? recognizersToDispose,
}) {
  // Make semicolon-separated content display on new lines
  final note = footnote.replaceAll('; ', ';\n');

  final List<TextSpan> spans = [];
  int start = 0;
  bool isItalic = false;

  // Match \fqa* first (without trailing spaces), then \fqa (with trailing space separator), then keywords
  final tagOrKeywordPattern = RegExp(
    r'(\\fqa\*)|(\\fqa)\s*|' + keywords.pattern,
  );
  final matches = tagOrKeywordPattern.allMatches(note);

  final keywordCount = matches
      .where((m) => m.group(1) == null && m.group(2) == null)
      .length;

  for (final match in matches) {
    // Add text before the match
    if (match.start > start) {
      final text = note.substring(start, match.start);
      if (text.isNotEmpty) {
        spans.add(
          TextSpan(
            text: text,
            style: isItalic
                ? const TextStyle(fontStyle: FontStyle.italic)
                : null,
          ),
        );
      }
    }

    final isFqaClose = match.group(1) != null;
    final isFqaOpen = match.group(2) != null;
    final matchedText = match.group(0)!;

    if (isFqaClose) {
      isItalic = false;
    } else if (isFqaOpen) {
      isItalic = true;
    } else {
      // Add the matched keyword as a tappable span
      final recognizer = TapGestureRecognizer()
        ..onTap = () {
          onTapKeyword(matchedText, keywordCount);
        };
      recognizersToDispose?.add(recognizer);
      spans.add(
        TextSpan(
          text: matchedText,
          style: TextStyle(
            color: highlightColor,
            fontStyle: isItalic ? FontStyle.italic : null,
          ),
          recognizer: recognizer,
        ),
      );
    }

    start = match.end;
  }

  // Add remaining text after the last match
  if (start < note.length) {
    final text = note.substring(start);
    if (text.isNotEmpty) {
      spans.add(
        TextSpan(
          text: text,
          style: isItalic ? const TextStyle(fontStyle: FontStyle.italic) : null,
        ),
      );
    }
  }

  return TextSpan(children: spans);
}
