# W6 — Accessibility, Core UI Stability, Performance & Localized Dead-Code Pruning

| Field | Value |
|---|---|
| **Workstream** | W6 (Wave 2 — `v2.10.1` / `v2.11.0`) |
| **Depends On** | W1, W2, W3B, W5 (touches shared UI widgets cleanly last) |
| **Audit IDs Covered** | `AUD-28`, `AUD-29`, `AUD-30`, `AUD-32` (`_RenderNumberGrid`), `AUD-45`, `AUD-50` (UI), `AUD-51`, `AUD-52`, `AUD-53` (dead-code pruning ONLY), `AUD-55` (core/a11y tests), `AUD-58` (UI) |
| **Explicit Exclusions** | **`AUD-31` (`ThemeSelectionPage` Light/Dark toggle) is EXPLICITLY EXCLUDED / DROPPED**; `AUD-53` (`ChapterText` decomposition & `bsb_core` extraction) is DEFERRED |
| **Baseline Commit** | `5b6592e` (`master`, `v2.10.0+40`) |
| **Target Packages** | `flutter_app` |
| **Status** | Ready for Implementation |

---

## 1. Overview & Goals

W6 is the final Wave 2 PR. It brings the entire app up to VoiceOver/TalkBack accessibility standards, eliminates root-level theme rebuild storms, fixes core reader lifecycle/disposal crashes, resolves OS font-scaling and landscape viewport overflows, bounds core reader memory/per-frame allocations, and prunes verified dead code:

1. **Screen-Reader Access for Core Navigation & Hidden Chrome (`AUD-28`, `AUD-32`):**
   - Make `BookChooser` tiles VoiceOver/TalkBack-activatable with full book names (`"1 Chronicles"`, `"Nahum"`, `"Psalms"`) while keeping parent `Listener` drag/swipe gestures intact.
   - Fix `_RenderNumberGrid` (`chapter_chooser.dart`): make `computeDryLayout` pure, guard `itemCount <= 0`, eliminate 150–176 per-frame undisposed `TextPainter` allocations by caching/disposing painters, AND implement `describeSemanticsConfiguration` + `assembleSemanticsNode` so every grid chapter/verse cell is a focusable, tappable screen-reader button (`"Chapter N"` / `"Verse N"`).
   - Hide off-screen `VerseScrubber`, `TextScreen` bottom action bar, and distraction-free `HomePage` AppBar from focus & pointer hit testing (`IgnorePointer` + `ExcludeSemantics`), and expose accessible slider semantics on `VerseScrubber`.
2. **Cross-App Accessibility & RTL (`AUD-45`, `AUD-58`):**
   - Add semantic labels, tooltips, selection states, ≥48dp touch targets, and explicit RTL directionality/right-alignment across Audio, Annotations/Playlists/Reading Plans, Hebrew/Greek, Tabs, Keypad, Color Picker, and Drawer.
3. **Root Rebuild Isolation & Theme Caching (`AUD-29`):**
   - Cache `lightThemeData` and `darkThemeData` inside `AppState`, invalidating only when `themeNotifier`, `appThemeIdNotifier`, or `customThemeNotifier` change, and narrow `_MyAppState`'s `ListenableBuilder` to `Listenable.merge([themeNotifier, appThemeIdNotifier, customThemeNotifier])`.
4. **Core Lifecycle, Disposal & Edge-Case Guards (`AUD-30`, `AUD-50`):**
   - Remove synchronous parent-notifier mutation from `TextScreen.dispose()`, delete dead `TextScreenManager.titleNotifier`/`updateTitle`, guard `mounted` in `AboutPage._lookupVersionNumber`, extract `_FootnoteDetailsDialog` `StatefulWidget` in `ChapterText` to own/dispose its `ScriptureSelectionController`, track/cancel `_resizeRestoreTimer`, guard `isAnimating`/`mounted` across chips/dialogs/menus, fix `NumericKeypadChooser` Back behavior, reset `_chosenChapter` in `ChapterChooser.didUpdateWidget`, remove `!` in `SnappyScrollPhysics.applyTo`, and guard `<= 0` dimensions in `ZoomWrapper._calculateAlignment`.
5. **Settings, OS Font Scaling & Landscape Responsiveness (`AUD-51`):**
   - Fix `SettingsPage` Text Size dialog overflow at 50pt, `await` `UserSettings.setTextSize`, apply `MediaQuery.textScalerOf(context)` + `.dispose()` to `TextPainter`s in `ChapterTabsBar` & `BookChooser._buildPopup`, relax rigid 36px chip heights to `minHeight: 36.0`, replace `RichText` with `Text.rich` in `ScriptureThemePreviewCard`, update `_maxTopInset` whenever `!isDistractionFree`, and clamp `VerseScrubber` height to actual `usableHeight` (hiding if `< 60`).
6. **Core Reader Performance (`AUD-52`):**
   - Bound `DatabaseHelper._chapterWordsCache` with LRU (max 20 entries), cache `ChapterManager.footnoteKeywords` as a `static final RegExp`, memoize `sortedVerses` in `_ChapterTextState.build`, and gate `_scheduleOverflowCheck`.
7. **Localized Dead-Code Pruning (`AUD-53`):**
   - Delete dead contrast schemes/`ExtendedColor`/`ColorFamily` in `core/theme.dart`, empty `ui/home/app_bar.dart`, unused `BibleTab.scrollOffset`, unused `TabManager.reorderTabs`, and unused `BookItem.onSwipeUp`/`onSwipeDown`.
8. **Automated Core & Accessibility Test Suite (`AUD-55`):**
   - Add semantics widget tests, `MyApp` theme-rebuild isolation test, and early-dispose tests for `TextScreen` and `AboutPage`.

---

## 2. Non-Goals / Out of Scope

- **DO NOT TOUCH `ThemeSelectionPage` Light/Dark segmented toggle (`AUD-31`):** Its preview-only behavior under `ThemeMode.system` is **intentional** and explicitly dropped from remediation.
- **DO NOT** decompose `ChapterText` (1,955 LOC) or extract a `bsb_core` package (`AUD-53` core is deferred to a future milestone).
- **DO NOT** delete the archived Hays/Souer timing files in `database_builder` (deferred).
- **Cross-Reference (W2 — Settings Audio Voice Reactivity):** Making `SettingsPage`'s Audio Voice tile reactive via `ValueListenableBuilder<AudioVoice?>` on `AudioPlaybackManager.voiceNotifier` is already covered in W2; verify it is present when W6 lands (if missing on the base branch, wrap the tile in `ValueListenableBuilder<AudioVoice?>`).
- **Cross-Reference (W5 — `WordDetailsCard` Dedup):** W5 extracts `WordDetailsCard` / `LexiconMarkdownView` from `hebrew_greek_screen.dart` and `reference_modal_sheet.dart`. Apply the RTL headword `textDirection` fix in Step 5.3 to `WordDetailsCard` (if W5 has landed) or directly in `hebrew_greek_screen.dart` & `reference_modal_sheet.dart` as noted below.

---

## 3. Architectural Invariants

1. **Preserve Existing Test Widget Type Predicates:**
   - `chapter_chooser_test.dart` and `passage_range_picker_test.dart` locate the number grids via `w.runtimeType.toString() == '_ChapterGridWidget'` and `'_VerseGridWidget'`. Keep these exact private class names.
2. **Preserve Chip Height at 1.0x Text Scale:**
   - `chapter_tabs_ui_test.dart` asserts `ChapterChip` and `CompositeChapterChip` heights equal `36.0` at default `1.0x` text scale. Using `ConstrainedBox(constraints: const BoxConstraints(minHeight: 36.0))` preserves `36.0` at `1.0x` while allowing chips to grow vertically under large OS font scaling (`>= 1.5x`).
3. **Preserve `BookChooser` Parent `Listener` Gestures:**
   - Adding `Semantics(button: true, label: fullBookName, onTap: ..., excludeSemantics: true)` on `BookItem` adds screen-reader activation WITHOUT registering a pointer `GestureRecognizer`, so tap/drag/popup/vertical-swipe on `BookChooser`'s parent `Listener` continue working identically.
4. **Preserve Distraction-Free Zero-Jump Invariant:**
   - `_ChapterTextState._maxTopInset` MUST NOT shrink while `widget.isDistractionFree == true` (preventing text jump when hiding the system status bar), and MUST update to `MediaQuery.paddingOf(context).top` whenever `!widget.isDistractionFree` (preventing stale portrait notch height in landscape).
5. **Backward-Compatible `BibleTab` JSON:**
   - Removing `BibleTab.scrollOffset` does not break persisted `SharedPreferences` tabs because `BibleTab.fromJson` simply ignores unknown keys.

---

## 4. Ordered File-by-File Implementation Plan

### Step 1: Root Rebuild Isolation & Theme Caching (`AUD-29`)

#### 1.1 `flutter_app/lib/app_state.dart`
- Add private theme cache fields and invalidation listener:
  ```dart
  ThemeData? _cachedLightThemeData;
  ThemeData? _cachedDarkThemeData;

  void _invalidateThemeCache() {
    _cachedLightThemeData = null;
    _cachedDarkThemeData = null;
  }
  ```
- In `AppState` constructor, attach `_invalidateThemeCache` to the 3 theme notifiers BEFORE `notifyListeners`:
  ```dart
  themeNotifier.addListener(_invalidateThemeCache);
  appThemeIdNotifier.addListener(_invalidateThemeCache);
  customThemeNotifier.addListener(_invalidateThemeCache);
  ```
  *(And remove those 3 listeners in `dispose()`!)*
- Update `lightThemeData` and `darkThemeData` getters (lines 65–79):
  ```dart
  ThemeData get lightThemeData {
    return _cachedLightThemeData ??= isCustomTheme
        ? _customThemeData
        : MaterialTheme.buildTheme(
            colorScheme: currentThemePreset.lightScheme,
            wordsOfJesusColor: getWordsOfJesusColor(Brightness.light),
          );
  }

  ThemeData get darkThemeData {
    return _cachedDarkThemeData ??= isCustomTheme
        ? _customThemeData
        : MaterialTheme.buildTheme(
            colorScheme: currentThemePreset.darkScheme,
            wordsOfJesusColor: getWordsOfJesusColor(Brightness.dark),
          );
  }
  ```

#### 1.2 `flutter_app/lib/main.dart`
- In `_MyAppState` (lines 36–53), memoize a merged `Listenable` of only the 3 theme notifiers so non-theme `AppState` changes (Text Size slider, Words of Jesus, Keep Screen Awake, British Spelling, Chooser styles) do NOT rebuild `MaterialApp`:
  ```dart
  class _MyAppState extends State<MyApp> {
    final manager = getIt<AppState>();
    late final Listenable _themeListenable;

    @override
    void initState() {
      super.initState();
      _themeListenable = Listenable.merge([
        manager.themeNotifier,
        manager.appThemeIdNotifier,
        manager.customThemeNotifier,
      ]);
    }

    @override
    Widget build(BuildContext context) {
      return ListenableBuilder(
        listenable: _themeListenable,
        builder: (context, _) {
          return MaterialApp(
            debugShowCheckedModeBanner: false,
            navigatorObservers: [routeObserver],
            title: Strings.appName,
            theme: manager.lightThemeData,
            darkTheme: manager.darkThemeData,
            themeMode: manager.themeMode,
            home: const HomePage(),
          );
        },
      );
    }
  }
  ```

---

### Step 2: Core Reader Lifecycle, Perf & Hidden-Chrome Semantics (`AUD-28`, `AUD-30`, `AUD-50`, `AUD-51`, `AUD-52`, `AUD-58`)

#### 2.1 `flutter_app/lib/ui/text/screen_manager.dart` (`AUD-30`, `AUD-53`)
- Delete dead `titleNotifier`, `updateTitle`, `_formatTitle`, and `dispose()` (lines 12–21, 50–53, 88–90), along with unused `import 'package:material_ui/material_ui.dart';` and `import 'package:flutter/scheduler.dart';`.
- Keep `maxPageIndex`, `currentBookAndChapterCount`, `bookAndChapterForPageIndex`, `pageIndexForBookAndChapter`, `verseLanguageLabel`, `bibleHubUrl`, and `bibleHubCrossReferenceUrl`.

#### 2.2 `flutter_app/lib/ui/text/text_screen.dart` (`AUD-28`, `AUD-30`, `AUD-50`)
- **Remove synchronous parent-notifier mutation in `dispose()` (lines 253–255) (`AUD-30`):**
  - Delete `if (widget.chapterChooserNotifier != null) { widget.chapterChooserNotifier!.value = null; }` (note: `HomePage._onTabManagerChanged` already clears `_chapterChooserNotifier.value = null` whenever tabs change!).
  - Remove calls to `_screenManager.updateTitle(...)` (lines 120, 134, 524) and `_screenManager.dispose()` (line 262).
- **Guard `mounted` after `await showMenu` in `_handleMore` (line 911) (`AUD-50`):**
  - Immediately after `final selected = await showMenu<String>(...);`, add `if (!mounted) return false;`.
- **Hide off-screen bottom action bar from pointer & screen-reader focus (`AUD-28`):**
  - In `_buildBottomMenuBar()` (lines 549–615), wrap `Material` inside `IgnorePointer` + `ExcludeSemantics`:
    ```dart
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
              child: SafeArea(...),
            ),
          ),
        ),
      ),
    );
    ```

#### 2.3 `flutter_app/lib/ui/home/home.dart` (`AUD-28`)
- In `build()` (lines 310–315), wrap the distraction-free `AppBar` with `ExcludeSemantics(excluding: _isDistractionFree)` alongside the existing `IgnorePointer(ignoring: _isDistractionFree)`:
  ```dart
  child: IgnorePointer(
    ignoring: _isDistractionFree,
    child: ExcludeSemantics(
      excluding: _isDistractionFree,
      child: AppBar(
        ...
  ```

#### 2.4 `flutter_app/lib/ui/about.dart` (`AUD-30`, `AUD-58`)
- **Add `if (!mounted) return;` in `_lookupVersionNumber()` (lines 290–293) (`AUD-30`):**
  ```dart
  Future<void> _lookupVersionNumber() async {
    final packageInfo = await PackageInfo.fromPlatform();
    if (!mounted) return;
    _versionNotifier.value = packageInfo.version;
  }
  ```
- **Replace `Theme.of(context).textTheme.titleMedium!.color!` (line 87) (`AUD-58`):**
  - Replace with `Theme.of(context).colorScheme.onSurface`.

#### 2.5 `flutter_app/lib/ui/text/chapter/chapter_text.dart` (`AUD-30`, `AUD-50`, `AUD-51`, `AUD-52`)
- **Track and cancel `_resizeRestoreTimer` (`AUD-50`):**
  - Add `Timer? _resizeRestoreTimer;` field to `_ChapterTextState`.
  - In `_scheduleRestoreVerseAfterResize(int? verse, [int attempt = 0])` (lines 1146–1159):
    ```dart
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
    ```
  - In `dispose()` (lines 389–406), add `_resizeRestoreTimer?.cancel();`.
- **Update `_maxTopInset` whenever `!widget.isDistractionFree` (`AUD-51`):**
  - In `didChangeDependencies()` (lines 277–283):
    ```dart
    @override
    void didChangeDependencies() {
      super.didChangeDependencies();
      final topInset = MediaQuery.paddingOf(context).top;
      if (!widget.isDistractionFree) {
        _maxTopInset = topInset;
      } else if (topInset > _maxTopInset) {
        _maxTopInset = topInset;
      }
    }
    ```
  - In `didUpdateWidget`: when `oldWidget.isDistractionFree && !widget.isDistractionFree`, refresh `_maxTopInset = MediaQuery.paddingOf(context).top;`.
- **Memoize `sortedVerses` & gate `_scheduleOverflowCheck` (`AUD-52`):**
  - Add cache fields to `_ChapterTextState`:
    ```dart
    List<UsfmLine>? _cachedVerseLines;
    List<int> _cachedSortedVerses = const [];
    List<UsfmLine>? _lastOverflowCheckLines;
    double? _lastOverflowCheckTextSize;
    double? _lastOverflowCheckScreenHeight;
    ```
  - Reset `_cachedVerseLines = null; _cachedSortedVerses = const []; _lastOverflowCheckLines = null;` when `bookId` or `chapter` changes in `didUpdateWidget`.
  - In `build()` (lines 1397–1406):
    ```dart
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
    ```
- **Fix `_showDetailsDialog` `mounted` guard & extract `_FootnoteDetailsDialog` `StatefulWidget` (`AUD-30`):**
  - At the top of `_showDetailsDialog` (line 1731): add `if (!mounted) return;`.
  - Also add `if (!mounted) return;` inside `_FootnoteDialogState.didChangeDependencies`'s `onTapKeyword` callback right after `await widget.manager.lookupFootnoteDetails(keyword)` (line 1837) before calling `widget.onShowDetails(keyword, text)`.
  - Extract the dialog body into a private `StatefulWidget`:
    ```dart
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
      State<_FootnoteDetailsDialog> createState() =>
          _FootnoteDetailsDialogState();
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
        // Identical UI to previous _showDetailsDialog Dialog, using
        // selectionController: _selectionController and widget.fontSize /
        // widget.passage / widget.reference / widget.onFootnoteTapped.
      }
    }
    ```

#### 2.6 `flutter_app/lib/ui/text/chapter/chapter_manager.dart` (`AUD-52`)
- Replace per-call regex compilation in `footnoteKeywords()` (lines 217–227) with a cached `static final RegExp`:
  ```dart
  static final RegExp _footnoteKeywordsRegex = _buildFootnoteKeywordsRegex();

  static RegExp _buildFootnoteKeywordsRegex() {
    const scriptureRef = r'(?:\d+:\d+(?:[–\-—]\d+)?|\d+(?:[–\-—]\d+)?\b(?!:))';
    final sortedBookNames = List<String>.from(validBookNames)
      ..sort((a, b) => b.length.compareTo(a.length));
    final patterns = [
      ...sortedBookNames.map((kw) => '\\b$kw $scriptureRef'),
      ...sourceTexts.keys.map((kw) => '\\b$kw\\b'),
      ...validExtraBiblicalTexts.keys,
    ].join('|');
    return RegExp('($patterns)');
  }

  RegExp footnoteKeywords() => _footnoteKeywordsRegex;
  ```

#### 2.7 `flutter_app/lib/infrastructure/database.dart` (`AUD-52`)
- Bound `_chapterWordsCache` (lines 105–125) to an LRU cache of **20** entries (using Dart's insertion-ordered `Map`—remove & re-insert on hit, evict `_chapterWordsCache.keys.first` when `length >= _maxChapterWordsCacheEntries`):
  ```dart
  static const int _maxChapterWordsCacheEntries = 20;
  final Map<int, Map<int, String>> _chapterWordsCache = {};

  Future<Map<int, String>> getChapterWords(int bookId, int chapter) async {
    final key = bookId * 1000 + chapter;
    final cached = _chapterWordsCache.remove(key);
    if (cached != null) {
      _chapterWordsCache[key] = cached; // Promote to most-recently used
      return cached;
    }
    final lines = await getChapter(bookId, chapter);
    final passage = UsfmParser.parse(lines, showHeadings: false);
    final map = <int, String>{};
    for (final p in passage.paragraphs) {
      if (!p.format.isBiblicalText) continue;
      for (final el in p.content) {
        if (el is Word && el.id >= 0) {
          map[el.id] = el.text;
        }
      }
    }
    if (_chapterWordsCache.length >= _maxChapterWordsCacheEntries) {
      _chapterWordsCache.remove(_chapterWordsCache.keys.first);
    }
    _chapterWordsCache[key] = map;
    return map;
  }
  ```
  *(Note: When `setUseBritishSpelling` toggles spelling, continue clearing `_chapterWordsCache.clear()` if already present, or add `_chapterWordsCache.clear();` in `setUseBritishSpelling` so cached words never become stale across spelling switches!)*

---

### Step 3: Choosers, `_RenderNumberGrid`, `VerseScrubber`, Physics & Zoom (`AUD-28`, `AUD-32`, `AUD-50`, `AUD-51`, `AUD-53`, `AUD-58`)

#### 3.1 `flutter_app/lib/ui/home/book_chooser.dart` (`AUD-28`, `AUD-51`, `AUD-53`)
- **Pass `textScaler` and dispose `TextPainter` in `_buildPopup` (lines 490–504) (`AUD-51`):**
  ```dart
  final textPainter = TextPainter(
    text: TextSpan(text: fullName, style: textStyle),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final popupWidth = textPainter.width + paddingH * 2;
  final popupHeight = textPainter.height + paddingV * 2;
  textPainter.dispose();
  ```
- **Remove dead `onSwipeUp` / `onSwipeDown` from `BookItem` (`AUD-53`):**
  - Remove `onSwipeUp` and `onSwipeDown` parameters/fields from `BookItem` (lines 672–673, 685–686) and their call-site arguments in `_buildRow` (lines 547–548).
  - Keep `onTap: _onBookSelected` on `BookItem` and wire it into `Semantics`!
- **Add full-book-name `Semantics` on `BookItem` (`AUD-28`):**
  - In `_BookItemState.build` (lines 715–758):
    ```dart
    final fullBookName =
        widget.fullName ?? bookIdToBookNameMap[widget.bookId] ?? widget.title;

    return Expanded(
      child: Semantics(
        button: true,
        label: fullBookName,
        onTap: widget.onTap != null
            ? () => widget.onTap!(widget.bookId, widget.chapterCount)
            : null,
        excludeSemantics: true,
        child: Material(
          color: backgroundColor,
          child: Container(
            ...
          ),
        ),
      ),
    );
    ```

#### 3.2 `flutter_app/lib/ui/home/chapter_chooser.dart` (`AUD-28`, `AUD-32`, `AUD-50`, `AUD-58`)
- **Reset `_chosenChapter` in `ChapterChooser.didUpdateWidget` (lines 100–110) (`AUD-50`):**
  ```dart
  @override
  void didUpdateWidget(covariant ChapterChooser oldWidget) {
    super.didUpdateWidget(oldWidget);
    final bookChanged =
        widget.bookId != oldWidget.bookId ||
        widget.bookName != oldWidget.bookName ||
        widget.chapterCount != oldWidget.chapterCount;
    final initialChanged = widget.initialChapter != oldWidget.initialChapter;
    if (bookChanged || initialChanged) {
      if (_resolveShowVerseGrid()) {
        if (widget.initialChapter != null) {
          _chosenChapter = widget.initialChapter;
        } else if (widget.chapterCount == 1) {
          _chosenChapter = 1;
        } else {
          _chosenChapter = null;
        }
      } else {
        _chosenChapter = null;
      }
    }
  }
  ```
- **Guard `mounted` in `_openSectionHeadings` (`AUD-50`):**
  - In BOTH `_KeypadChapterChooserState._openSectionHeadings` (line 677) and `_GridChapterChooserState._openSectionHeadings` (line 822), add `if (!mounted) return;` immediately after `await showDialog<SectionHeading>(...)`.
- **Fix `NumericKeypadChooser` `PopScope` (`AUD-50`):**
  - At lines 435–440:
    ```dart
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          (widget.onBackPressed ?? widget.onDismiss)?.call();
        }
      },
    ```
  - Now pressing Android Back on `KeypadVerseChooser` steps back to chapters instead of dismissing the entire chooser!
- **Add backspace tooltip/semantics on `NumericKeypadChooser` (`AUD-58`):**
  - In `_buildBottomRow` (lines 581–595), wrap the backspace `FilledButton.tonal` (or its child `Icon`) with `Tooltip(message: 'Delete', child: Semantics(label: 'Delete', button: true, enabled: _enteredText.isNotEmpty, excludeSemantics: true, child: FilledButton.tonal(...)))`.
- **Fix `_RenderNumberGrid` (`AUD-28` + `AUD-32` — Concrete Chosen Approach: Pure Layout + Cached/Disposed `TextPainter`s + `assembleSemanticsNode`):**
  - Keeping `_RenderNumberGrid` (inside `_NumberGridWidget`, `_ChapterGridWidget`, `_VerseGridWidget`) preserves 100% visual/gesture fidelity (including the floating 2× magnified offset tile during scrubbing), keeps `_ChapterGridWidget`/`_VerseGridWidget` class names intact for tests, and solves ALL performance, purity, div-by-0, and VoiceOver/TalkBack defects cleanly:
  1. Add `required this.itemSemanticPrefix` (`'Chapter'` on `_ChapterGridWidget`, `'Verse'` on `_VerseGridWidget`) and pass `textScaler: MediaQuery.textScalerOf(context)` from `_NumberGridWidget.createRenderObject`/`updateRenderObject` into `_RenderNumberGrid`.
  2. **Pure `computeDryLayout` + `itemCount <= 0` guard:**
     Extract a pure helper returning a Dart record:
     ```dart
     ({Size gridSize, Size tileSize, int rows, int columns}) _computeLayout(
       BoxConstraints constraints,
     ) {
       if (itemCount <= 0) {
         return (gridSize: Size.zero, tileSize: Size.zero, rows: 0, columns: 0);
       }
       final rows = (itemCount / 10).ceil();
       final columns = itemCount < 10 ? itemCount : 10;
       const desiredTileWidth = 36.0;
       final desiredTileHeight = (itemCount > 100) ? 24.0 : 36.0;

       final maxGridWidth = constraints.maxWidth.isFinite
           ? constraints.maxWidth
           : columns * desiredTileWidth;
       final gridWidth = min(maxGridWidth, columns * desiredTileWidth);
       final tileWidth = gridWidth / columns;

       final maxGridHeight = constraints.maxHeight.isFinite
           ? constraints.maxHeight
           : rows * desiredTileHeight;
       final gridHeight = min(maxGridHeight, rows * desiredTileHeight);
       final tileHeight = gridHeight / rows;

       return (
         gridSize: Size(tileWidth * columns, tileHeight * rows),
         tileSize: Size(tileWidth, tileHeight),
         rows: rows,
         columns: columns,
       );
     }

     @override
     Size computeDryLayout(BoxConstraints constraints) =>
         _computeLayout(constraints).gridSize;

     @override
     void performLayout() {
       final layout = _computeLayout(constraints);
       _gridSize = layout.gridSize;
       _tileSize = layout.tileSize;
       _rows = layout.rows;
       _columns = layout.columns;
       size = _gridSize;

       final newFontSize = itemCount > 0
           ? _calculateOptimalFontSize(itemCount.toString(), _tileSize)
           : (textStyle.fontSize ?? 14.0);
       if (newFontSize != _scaledFontSize || _paintersDirty) {
         _scaledFontSize = newFontSize;
         _rebuildCachedPainters();
       }
       markNeedsSemanticsUpdate();
     }
     ```
     Also guard `computeMinIntrinsicWidth`/`Max`/`Height` to return `0.0` when `itemCount <= 0`, and guard `_getItemAtPosition` to return `null` when `itemCount <= 0 || _tileSize.width <= 0 || _tileSize.height <= 0`.
  3. **Cached & disposed `TextPainter`s (0 allocations per scrub frame):**
     - In `_calculateOptimalFontSize(String sampleText, Size tileSize)`: ALWAYS call `textPainter.dispose()` on every temporary painter before returning or continuing the loop!
     - Store `List<TextPainter> _normalPainters = [];` (length `itemCount`), `TextPainter? _highlightPainter;`, `TextPainter? _offsetPainter;`, `int? _cachedHighlightIndex;`, and `bool _paintersDirty = true;`.
     - Mark `_paintersDirty = true` (and `markNeedsLayout()` / `markNeedsPaint()`) when `itemCount`, `textStyle`, `textColor`, `highlightTextColor`, or `textScaler` changes.
     - In `_rebuildCachedPainters()`: dispose every painter in `_normalPainters` + `_highlightPainter` + `_offsetPainter`, then build and `layout()` 1..`itemCount` once.
     - For the single `_highlightedItem`, lazily build/cache `_highlightPainter` (normal size, `highlightTextColor`) and `_offsetPainter` (`_scaledFontSize * 2`, `highlightTextColor`) only when `_highlightedItem != _cachedHighlightIndex`, disposing the previous ones!
     - Override `dispose()` on `_RenderNumberGrid`: dispose all `_normalPainters`, `_highlightPainter`, `_offsetPainter`, and clear `_cellSemanticsNodes`, then call `super.dispose()`.
  4. **Screen-reader semantics (`describeSemanticsConfiguration` & `assembleSemanticsNode`):**
     ```dart
     final List<SemanticsNode> _cellSemanticsNodes = [];

     @override
     void describeSemanticsConfiguration(SemanticsConfiguration config) {
       super.describeSemanticsConfiguration(config);
       config
         ..isSemanticBoundary = true
         ..explicitChildNodes = true;
     }

     @override
     void assembleSemanticsNode(
       SemanticsNode node,
       SemanticsConfiguration config,
       Iterable<SemanticsNode> children,
     ) {
       if (itemCount <= 0 || _tileSize.width <= 0 || _tileSize.height <= 0) {
         _cellSemanticsNodes.clear();
         node.updateWith(config: config, childrenInInversePaintOrder: const []);
         return;
       }

       // Resize pooled SemanticsNode list cleanly
       while (_cellSemanticsNodes.length > itemCount) {
         _cellSemanticsNodes.removeLast();
       }
       while (_cellSemanticsNodes.length < itemCount) {
         _cellSemanticsNodes.add(SemanticsNode());
       }

       for (var i = 0; i < itemCount; i++) {
         final index = i + 1;
         final row = i ~/ _columns;
         final col = i % _columns;
         final cellRect = Rect.fromLTWH(
           col * _tileSize.width,
           row * _tileSize.height,
           _tileSize.width,
           _tileSize.height,
         );
         final cellConfig = SemanticsConfiguration()
           ..isButton = true
           ..label = '$_itemSemanticPrefix $index'
           ..textDirection = TextDirection.ltr
           ..onTap = onItemSelected != null
               ? () => onItemSelected!(index)
               : null;
         final cellNode = _cellSemanticsNodes[i];
         cellNode.rect = cellRect;
         cellNode.updateWith(config: cellConfig);
       }

       node.updateWith(
         config: config,
         childrenInInversePaintOrder: _cellSemanticsNodes,
       );
     }
     ```
     *(Also call `markNeedsSemanticsUpdate()` in `set itemCount`, `set itemSemanticPrefix`, and `set onItemSelected`.)*

#### 3.3 `flutter_app/lib/ui/text/chapter/verse_scrubber.dart` (`AUD-28`, `AUD-51`)
- **Clamp height to actual `usableHeight` & hide on ultra-short viewports (`AUD-51`):**
  - Replace lines 216–222 with:
    ```dart
    final double rawUsableHeight = stackHeight - topBound - bottomBound;
    if (rawUsableHeight < 60.0) {
      return const SizedBox.shrink();
    }
    final double usableHeight = rawUsableHeight;
    final double minBarHeight = usableHeight < 160.0 ? usableHeight : 160.0;
    final double idealItemHeight = totalVerses <= 30 ? 20.0 : 16.0;
    final double calculatedBarHeight = (totalVerses * idealItemHeight)
        .clamp(minBarHeight, usableHeight);
    ```
- **Exclude hidden scrubber from pointers & semantics + expose accessible slider semantics (`AUD-28`):**
  - Change `IgnorePointer(ignoring: !widget.isActive, ...)` (line 264) to:
    ```dart
    final currentIndex = widget.verses.indexOf(_currentScrubbedVerse);
    final safeIndex = currentIndex >= 0 ? currentIndex : 0;
    final canIncrease = safeIndex < widget.verses.length - 1;
    final canDecrease = safeIndex > 0;

    ...
    child: IgnorePointer(
      ignoring: !isActuallyVisible,
      child: ExcludeSemantics(
        excluding: !isActuallyVisible,
        child: Semantics(
          slider: true,
          label: 'Verse scrubber',
          value: 'Verse $_currentScrubbedVerse of ${widget.verses.last}',
          increasedValue: canIncrease
              ? 'Verse ${widget.verses[safeIndex + 1]}'
              : null,
          decreasedValue: canDecrease
              ? 'Verse ${widget.verses[safeIndex - 1]}'
              : null,
          onIncrease: canIncrease
              ? () {
                  final next = widget.verses[safeIndex + 1];
                  setState(() => _currentScrubbedVerse = next);
                  widget.onVerseSelected(next);
                }
              : null,
          onDecrease: canDecrease
              ? () {
                  final prev = widget.verses[safeIndex - 1];
                  setState(() => _currentScrubbedVerse = prev);
                  widget.onVerseSelected(prev);
                }
              : null,
          onDismiss: widget.onDismiss,
          excludeSemantics: true,
          child: Listener(
            key: const ValueKey('verse_scrubber_gesture_area'),
            ...
          ),
        ),
      ),
    ),
    ```

#### 3.4 `flutter_app/lib/ui/shared/snappy_scroll_physics.dart` (`AUD-50`)
- Line 7: remove `!` force-unwrap:
  ```dart
  @override
  SnappyScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return SnappyScrollPhysics(parent: buildParent(ancestor));
  }
  ```

#### 3.5 `flutter_app/lib/ui/shared/zoom_wrapper.dart` (`AUD-50`)
- In `_calculateAlignment(Size widgetSize, Offset focalPoint)` (lines 101–107):
  ```dart
  Alignment _calculateAlignment(Size widgetSize, Offset focalPoint) {
    if (widgetSize.width <= 0 || widgetSize.height <= 0) {
      return Alignment.center;
    }
    final dx = focalPoint.dx.clamp(0.0, widgetSize.width);
    final dy = focalPoint.dy.clamp(0.0, widgetSize.height);
    return Alignment(
      (dx / widgetSize.width) * 2 - 1,
      (dy / widgetSize.height) * 2 - 1,
    );
  }
  ```

---

### Step 4: Tabs, Settings, Color Picker, Preview Card, Drawer & Theme Cleanup (`AUD-50`, `AUD-51`, `AUD-53`, `AUD-58`)

#### 4.1 `flutter_app/lib/ui/tabs/chapter_chip.dart` (`AUD-50`, `AUD-51`, `AUD-58`)
- **Guard `_handleFlingClose` (`AUD-50`):**
  ```dart
  void _handleFlingClose() {
    if (widget.onClose == null || _slideController.isAnimating) return;
    _slideController.forward().then((_) {
      if (mounted) {
        widget.onClose?.call();
      }
    });
  }
  ```
- **Relax fixed `height: 36.0` to `minHeight: 36.0` (`AUD-51`):**
  - Replace `SizedBox(height: 36.0, child: Material(...))` with `ConstrainedBox(constraints: const BoxConstraints(minHeight: 36.0), child: Material(...))`.
  - Replace the close button's `SizedBox(height: 36.0, ...)` with `ConstrainedBox(constraints: const BoxConstraints(minWidth: 36.0, minHeight: 36.0), ...)`.
- **Add full-title semantics & close button semantics/tooltip (`AUD-58`):**
  - Wrap the chip label `InkWell` area in `Semantics(button: true, selected: widget.isActive, label: widget.tab.fullTitle, child: ...)` with `Text(widget.tab.label, semanticsLabel: widget.tab.fullTitle, ...)`.
  - Wrap the close `GestureDetector` with:
    ```dart
    Semantics(
      button: true,
      label: 'Close ${widget.tab.fullTitle}',
      excludeSemantics: true,
      child: Tooltip(
        message: 'Close tab',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onClose,
          ...
        ),
      ),
    )
    ```

#### 4.2 `flutter_app/lib/ui/tabs/composite_chip.dart` (`AUD-50`, `AUD-51`, `AUD-58`)
- **Guard `_handleFlingClose` (`AUD-50`):**
  ```dart
  void _handleFlingClose() {
    if (widget.onCloseAll == null || _slideController.isAnimating) return;
    _slideController.forward().then((_) {
      if (mounted) {
        widget.onCloseAll?.call();
      }
    });
  }
  ```
- **Relax fixed `height: 36.0` to `minHeight: 36.0` (`AUD-51`):**
  - Replace `SizedBox(height: 36.0, ...)` with `ConstrainedBox(constraints: const BoxConstraints(minHeight: 36.0), ...)`.
- **Add full-title semantics (`AUD-58`):**
  - Wrap `Material` in:
    ```dart
    Semantics(
      button: true,
      label:
          '${widget.activeTab.fullTitle}, plus ${widget.otherTabsCount} more ${widget.otherTabsCount == 1 ? 'tab' : 'tabs'}',
      hint: 'View all open tabs',
      excludeSemantics: true,
      child: Material(...),
    )
    ```

#### 4.3 `flutter_app/lib/ui/tabs/chapter_tabs_bar.dart` (`AUD-51`)
- Pass `textScaler: MediaQuery.textScalerOf(context)` to every `TextPainter` in `_estimateChipWidth` and `_estimateCompositeChipWidth`, and ALWAYS call `textPainter.dispose()` / `countPainter.dispose()` before returning!
- Compute a font-scale-aware height for the horizontal `ReorderableListView`'s bounding box (lines 180–183) so chips stay `36.0` at 1.0x text scale and expand smoothly up to `kToolbarHeight` (`56.0`) at large OS font scales without clipping:
  ```dart
  final labelStyle = Theme.of(context).textTheme.labelMedium;
  final samplePainter = TextPainter(
    text: TextSpan(text: 'GEN 1', style: labelStyle),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final chipHeight = (samplePainter.height + 18.0).clamp(36.0, kToolbarHeight);
  samplePainter.dispose();
  ```
  Use `SizedBox(height: chipHeight, child: ReorderableListView.builder(...))`.

#### 4.4 `flutter_app/lib/ui/tabs/bible_tab.dart` & `flutter_app/lib/ui/tabs/tab_manager.dart` (`AUD-53`)
- In `bible_tab.dart`: remove unused `scrollOffset` field, constructor param, `copyWith` param, `toJson` entry, and `fromJson` read (existing persisted JSON containing `'scrollOffset'` is safely ignored).
- In `tab_manager.dart`:
  - Remove `tab.scrollOffset = 0.0;` in `openTabOrReuse` (line 160).
  - Delete unused method `reorderTabs(int oldIndex, int newIndex)` (lines 333–344) (`reorderItem` is the active method used by `ChapterTabsBar`).

#### 4.5 `flutter_app/lib/ui/settings/settings_page.dart` & `user_settings.dart` (`AUD-51`)
- **`flutter_app/lib/ui/settings/settings_page.dart`** (lines 193–231):
  - Replace rigid `SizedBox(height: 150, child: StatefulBuilder(builder: (context, setState) => Column(children: [const Spacer(), ...])))` with a non-overflowing layout that supports 50pt + large OS font scale:
    ```dart
    content: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 150),
      child: StatefulBuilder(
        builder: (context, setState) => Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(height: 12),
            Text(
              'Text Size',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: appState.textSize),
            ),
            const SizedBox(height: 20),
            Slider(
              value: appState.textSize,
              min: FontScale.minBaseSize,
              max: FontScale.maxBaseSize,
              divisions:
                  (FontScale.maxBaseSize - FontScale.minBaseSize).toInt(),
              label: appState.textSize.toStringAsFixed(1),
              onChanged: (value) {
                setState(() {
                  appState.updateTextSizePreview(value);
                });
              },
              onChangeEnd: (value) {
                appState.setTextSize(value);
              },
            ),
          ],
        ),
      ),
    ),
    ```
  - *(Note: Verify W2's `ValueListenableBuilder<AudioVoice?>` on the Audio Voice tile at line 451 is intact; do not touch `ThemeSelectionPage`.)*
- **`flutter_app/lib/ui/settings/user_settings.dart`** (lines 19–21):
  - Add `await`:
    ```dart
    Future<void> setTextSize(double size) async {
      await _prefs.setDouble(_textSizeKey, size);
    }
    ```

#### 4.6 `flutter_app/lib/ui/settings/theme/app_color_picker.dart` (`AUD-50`, `AUD-58`)
- **Guard `sheetContext.mounted` in `onClearRecentColors` (lines 136–147) (`AUD-50`):**
  ```dart
  onClearRecentColors: () async {
    if (onClearRecentColors != null) {
      onClearRecentColors();
    } else if (getIt.isRegistered<UserSettings>()) {
      await getIt<UserSettings>().clearCustomColorHistory();
    }
    if (!sheetContext.mounted) return;
    setSheetState(() {
      currentRecentColors.clear();
    });
  },
  ```
- **Add semantics to starter/recent swatches & 2D Saturation-Value square (`AUD-58`):**
  - Add a static name lookup map for `starterColors` (e.g. `0xFFFFFFFF: 'Clean White'`, `0xFFF7F1E5: 'Sepia Parchment'`, …, `0xFF865328: 'Warm Terracotta'`, falling back to `_formatHex(color)` for custom/recent colors).
  - Wrap each swatch `GestureDetector` in `_buildSwatch` with:
    ```dart
    Semantics(
      button: true,
      selected: isSelected,
      label: _colorLabel(color),
      child: Tooltip(
        message: _colorLabel(color),
        child: GestureDetector(...),
      ),
    )
    ```
  - Wrap `_SaturationValueSquare`'s `RawGestureDetector` with:
    ```dart
    Semantics(
      label: 'Color saturation and brightness',
      value:
          'Saturation ${(hsvColor.saturation * 100).round()}%, brightness ${(hsvColor.value * 100).round()}%',
      hint: 'Drag to adjust shade, or use the Hex Color field above',
      child: RawGestureDetector(...),
    )
    ```

#### 4.7 `flutter_app/lib/ui/settings/theme/scripture_theme_preview_card.dart` (`AUD-51`)
- Line 147: replace `RichText(text: TextSpan(...))` with `Text.rich(TextSpan(...))` so the preview scripture text respects `MediaQuery.textScalerOf(context)`.

#### 4.8 `flutter_app/lib/ui/home/drawer.dart` (`AUD-58`)
- Remove the cramped hardcoded `SizedBox(width: 200, ...)` wrapper (lines 14–16), letting Material's standard responsive `Drawer` width (`304.0` default, or `width: null`) accommodate large OS font scales without truncating `"Highlights & Notes"` or `"Reading Plans"`.
- Line 25: replace `Theme.of(context).textTheme.titleMedium!.color!` with `Theme.of(context).colorScheme.onSurface`.

#### 4.9 `flutter_app/lib/core/theme.dart` & `flutter_app/lib/ui/home/app_bar.dart` (`AUD-53`)
- **`flutter_app/lib/core/theme.dart`:** Delete dead methods & classes:
  - `lightMediumContrastScheme()`, `lightMediumContrast()`
  - `lightHighContrastScheme()`, `lightHighContrast()`
  - `darkMediumContrastScheme()`, `darkMediumContrast()`
  - `darkHighContrastScheme()`, `darkHighContrast()`
  - `extendedColors` getter
  - `class ExtendedColor`
  - `class ColorFamily`
- **Delete empty file** `flutter_app/lib/ui/home/app_bar.dart`.

---

### Step 5: Cross-App Accessibility & RTL (`AUD-45`)

#### 5.1 Audio Accessibility
- **`flutter_app/lib/ui/audio/audio_player_modal_sheet.dart`:**
  - **64×64 Play/Pause button (lines 660–710):** Wrap `Material`/`InkWell` in:
    ```dart
    final String playPauseLabel = isDownloading
        ? 'Downloading audio'
        : (isLoading ? 'Loading audio' : (playing ? 'Pause' : 'Play'));
    ```
    Wrap in `Tooltip(message: playPauseLabel, child: Semantics(button: true, enabled: !(isLoading || isDownloading), label: playPauseLabel, excludeSemantics: !isDownloading, child: Material(...)))`.
  - **Speed button (lines 629–646):** Wrap in `Tooltip(message: 'Playback speed', child: Semantics(button: true, label: 'Playback speed, ${speed}x', excludeSemantics: true, child: TextButton(...)))`.
  - **Pause After Verse button (lines 740–766):** Wrap in `Tooltip(message: 'Pause after each verse', child: Semantics(button: true, label: pauseEnabled ? 'Pause after verse, $pauseSeconds seconds' : 'Pause after verse, off', excludeSemantics: true, child: TextButton(...)))`.
  - **Bottom action chips (lines 778–860):**
    - Voice chip: `Tooltip(message: 'Audio voice', child: Semantics(button: true, label: 'Audio voice, ${activeVoice.label}', excludeSemantics: true, child: OutlinedButton(...)))`.
    - Repeat chip: `Tooltip(message: 'Repeat behavior', child: Semantics(button: true, label: 'Repeat behavior, ${repeatBehavior.label}', excludeSemantics: true, child: OutlinedButton(...)))`.
    - Context chip: `Tooltip(message: 'Playback scope', child: Semantics(button: true, label: 'Playback scope, $label', excludeSemantics: true, child: OutlinedButton(...)))`.
- **`flutter_app/lib/ui/audio/audio_voice_picker.dart`:**
  - On BOTH `_FirstPlayVoiceDialog` (lines 103–138) and `_VoicePickerSheet` (lines 201–231):
    - Set `selected: isSelected` on each `ListTile`.
    - Wrap each `ListTile` in `Semantics(inMutuallyExclusiveGroup: true, selected: isSelected, child: ListTile(...))`.
- **`flutter_app/lib/ui/audio/audio_download_progress_indicator.dart`:**
  - Wrap `SizedBox` in:
    ```dart
    Semantics(
      label: 'Downloading audio',
      value: clamped != null ? '${(clamped * 100).round()}%' : 'In progress',
      excludeSemantics: true,
      child: SizedBox(...),
    )
    ```
- **`flutter_app/lib/ui/audio/audio_player_bottom_bar.dart`:**
  - **3px top progress bar (lines 48–62):** Set `onSeek: null` (making it purely decorative instead of an un-hittable 3px seek bar) and wrap the `SizedBox(height: 3, ...)` in `ExcludeSemantics(child: IgnorePointer(child: ...))`.
  - **Mini-player expandable title (`InkWell`, lines 84–138):** Wrap in `Semantics(button: true, hint: 'Expand audio player', child: InkWell(...))`.

#### 5.2 Annotations, Playlists & Reading Plans Accessibility
- **`flutter_app/lib/ui/text/highlight_palette_sheet.dart`:**
  - Add a capitalized display name getter (or local helper): `'Yellow'`, `'Green'`, `'Blue'`, `'Pink'`, `'Purple'`.
  - On `_ColorButton`: accept `required this.label` (`'Highlight ${colorLabel}'`) and wrap `InkWell` in `Semantics(button: true, label: label, child: Tooltip(message: label, child: InkWell(...)))` with container size `48 × 48` (or `ConstrainedBox(constraints: const BoxConstraints(minWidth: 48, minHeight: 48))` centered around the 44px circle).
  - On the Clear button (`Icons.format_color_reset`): wrap in `Semantics(button: true, label: 'Remove highlight', child: Tooltip(message: 'Remove highlight', child: InkWell(...)))`.
- **`flutter_app/lib/ui/annotations/highlights_and_notes_page.dart`:**
  - On each highlight card's color swatch bar (lines 515–524): wrap the 6×52 `Container` in `Semantics(label: '${highlight.color.name} highlight', child: Container(...))`.
  - On highlight delete `IconButton` (lines 541–549) and note edit/delete `IconButton`s (lines 681–698): remove `padding: EdgeInsets.zero` and `constraints: const BoxConstraints()` (restoring Material's standard ≥48×48dp touch target, using `visualDensity: VisualDensity.compact` only or default 48dp target, and remove the redundant `SizedBox(width: 12)` between edit/delete since the 48dp buttons already provide comfortable spacing).
- **`flutter_app/lib/ui/playlists/widgets/passage_range_picker_dialog.dart`:**
  - In `_buildSelectorRow` (lines 555–618), wrap each `_buildBtn` with a descriptive `Semantics(label: ..., button: true)` (or add optional `String? semanticLabel` parameter to `_buildBtn` wrapping `OutlinedButton` in `Semantics(button: true, label: semanticLabel, excludeSemantics: true, child: ...)`):
    - Book button: `semanticLabel: _bookId == null ? 'Select book' : 'Book: $bookLabel'`
    - Start chapter: `semanticLabel: _startChapter == null ? 'Start chapter' : 'Start chapter $_startChapter'`
    - Start verse: `semanticLabel: _startVerse == null ? 'Start verse' : 'Start verse $_startVerse'`
    - End chapter: `semanticLabel: _endChapter == null ? 'End chapter' : 'End chapter $_endChapter'`
    - End verse: `semanticLabel: _endVerse == null ? 'End verse' : 'End verse $_endVerse'`
- **`flutter_app/lib/ui/reading_plans/widgets/plan_day_tile.dart`:**
  - On each reading's `Checkbox` (lines 118–124): wrap in `Semantics(label: 'Mark ${reading.referenceDisplay} ${isReadingDone ? 'incomplete' : 'complete'}', child: Checkbox(...))`.
  - On each reading's `Read` `TextButton.icon` (lines 142–150): wrap in `Semantics(button: true, label: 'Read ${reading.referenceDisplay}', excludeSemantics: true, child: TextButton.icon(...))`.
- **`flutter_app/lib/ui/playlists/playlist_presentation_page.dart`:**
  - Around lines 362–375, wrap the distraction-free `AppBar` with `ExcludeSemantics(excluding: _isDistractionFree)` alongside the existing `IgnorePointer(ignoring: _isDistractionFree)`.

#### 5.3 Hebrew/Greek Accessibility & RTL
- **`flutter_app/lib/ui/hebrew_greek/passage_cards.dart`:**
  - Update `PassageWordChip` (lines 10–62):
    ```dart
    return Semantics(
      button: true,
      selected: isSelected,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
          child: Container(
            alignment: Alignment.center,
            padding: padding,
            decoration: ...,
            child: Text(
              text,
              textDirection: textDirection,
              style: ...,
            ),
          ),
        ),
      ),
    );
    ```
    *(Note: `minWidth: 36, minHeight: 36` with `Wrap(spacing: 4, runSpacing: 6)` yields ≥40–42dp effective hit pitch without breaking dense multi-word verse wrapping on small phones.)*
- **`flutter_app/lib/ui/hebrew_greek/hebrew_greek_screen.dart` & `reference_modal_sheet.dart`** *(or `word_details_card.dart` if W5 has landed)*:
  - Set explicit `textDirection: (word.language == Language.hebrew || word.language == Language.aramaic) ? TextDirection.rtl : TextDirection.ltr` on the headword `SelectableText` / `Text` in:
    1. `HebrewGreekScreen` `_buildWordDetailsCard` (line 264) — or W5's shared `WordDetailsCard`.
    2. `VerseReferenceModal` selected-word headword (line 446) — or W5's shared `WordDetailsCard`.
    3. `LexiconEntryModal` AppBar lemma `Text(widget.lemma, ...)` (line 715), using `(widget.language ?? Language.hebrew) == Language.greek ? TextDirection.ltr : TextDirection.rtl`.
  - Add `tooltip: 'Close'` to the close `IconButton` in BOTH `VerseReferenceModal` (line 397) and `LexiconEntryModal` (line 725).
- **`flutter_app/lib/ui/hebrew_greek/similar_verses/similar_verses_page.dart`:**
  - Compute `final isRtl = !widget.word.language.isLTR;`.
  - On the `AppBar` title (line 74): `Text(widget.word.word, textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr, style: TextStyle(fontFamily: fontFamily))`.
  - In `_buildVerseTile` (lines 222–252): change inner `Column` to `crossAxisAlignment: CrossAxisAlignment.stretch` and set `textAlign: isRtl ? TextAlign.right : TextAlign.left` on the original-language `Text.rich`:
    ```dart
    Text.rich(
      content.original,
      textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
      textAlign: isRtl ? TextAlign.right : TextAlign.left,
      style: TextStyle(...),
    )
    ```

---

## 5. Automated Test Plan (`AUD-55`)

### 5.1 Updates to Existing Tests
1. **`flutter_app/test/tab_manager_test.dart`:**
   - Remove the obsolete `test('reorderTabs moves tab properly', ...)` test (lines 153–171) since `reorderItem` is already tested immediately below at line 173.
2. **`flutter_app/test/screen_manager_test.dart`:**
   - Remove `tearDown(() => manager.dispose());` since dead `TextScreenManager.dispose()` / `titleNotifier` are deleted.

### 5.2 New Regression & Accessibility Tests
Create `flutter_app/test/accessibility_and_core_ui_test.dart` (plus targeted additions to existing files):
1. **`BookChooser` Semantics (`AUD-28`):**
   - Enable `tester.ensureSemantics()`, pump `BookChooser` at narrow 400×800 width (where tiles visually show `'1Ch'` and `'Nam'`).
   - Verify semantic nodes exist with labels `'1 Chronicles'` and `'Nahum'`, `isButton == true`, and activating `'Nahum'` via `tester.semantics.tap(...)` selects bookId `34`!
2. **`GridChapterChooser` & `GridVerseChooser` Semantics + Purity (`AUD-28`, `AUD-32`):**
   - Pump `GridChapterChooser(bookName: 'Ruth', chapterCount: 4)` with semantics enabled.
   - Verify semantic buttons `'Chapter 1'` .. `'Chapter 4'` exist and `tester.semantics.tap` on `'Chapter 3'` invokes `onChapterSelected(3)`.
   - Pump `GridVerseChooser(bookName: 'Psalm', chapter: 23, verseCount: 6)` → verify `'Verse 1'` .. `'Verse 6'` and tap activation.
   - Edge case: pump `GridChapterChooser(bookName: 'Empty', chapterCount: 0)` → verify no division-by-zero exception.
3. **`VerseScrubber` Semantics & Short-Viewport Clamp (`AUD-28`, `AUD-51`):**
   - Pump `VerseScrubber(verses: [1..20], isVisible: false, canScroll: true)` → verify semantics tree excludes `'Verse scrubber'`.
   - Pump with `isVisible: true` → verify `'Verse scrubber'` slider semantics exist and `onIncrease` fires `onVerseSelected(2)`.
   - Pump inside a `400 × 80` container → verify zero overflow exceptions (hides cleanly when `rawUsableHeight < 60`).
4. **Hidden Chrome Exclusion (`AUD-28`):**
   - `TextScreen`: when bottom selection bar is hidden (`showBar == false`), verify `'Highlight'` / `'Note'` / `'Copy'` are excluded from the semantics tree.
   - `HomePage`: in distraction-free mode, verify AppBar actions (`'Open Chapter'`, `'More options'`) are excluded from semantics.
5. **Cross-App Accessibility (`AUD-45`):**
   - `AudioPlayerModalSheet`: verify Play/Pause button has semantic label `'Play'` / `'Pause'`, and Speed / Pause After Verse / Voice / Repeat / Context buttons have descriptive semantic labels.
   - `AudioVoicePicker`: verify selected voice tile exposes `isSelected == true` and `inMutuallyExclusiveGroup == true`.
   - `HighlightPaletteSheet`: verify each color swatch exposes `'Highlight Yellow'` .. `'Highlight Purple'` and clear button exposes `'Remove highlight'`.
   - `PassageWordChip`: verify `isButton == true` and `isSelected` matches widget state.
   - `SimilarVersesPage` (Hebrew word): verify original-language `Text.rich` has `textDirection == TextDirection.rtl` and `textAlign == TextAlign.right`.
6. **`MyApp` Theme-Rebuild Isolation (`AUD-29`):**
   - Verify `appState.lightThemeData` returns the `identical` `ThemeData` instance across repeated reads and across `appState.setTextSize(28.0)`, and returns a new instance after `appState.setAppThemeId(...)` or `appState.setThemeMode(...)`.
   - Pump `MyApp` (or a test harness matching `_MyAppState`'s `Listenable.merge`), count `MaterialApp` builds: changing `textSizeNotifier` or `wordsOfJesusInRedNotifier` triggers **0** rebuilds; changing `themeNotifier` or `appThemeIdNotifier` triggers **1** rebuild.
7. **Early-Dispose Lifecycle Safety (`AUD-30`, `AUD-50`):**
   - `TextScreen`: pass a parent-owned `ValueNotifier<(int, int, int?)?>`, unmount `TextScreen` during a widget tree swap while listening to the notifier, and assert zero `setState`/`markNeedsBuild` errors during teardown.
   - `AboutPage`: pump `AboutPage` with a delayed `PackageInfo` mock and pop/unmount immediately before completion → assert zero `ValueNotifier used after being disposed` errors.
   - `NumericKeypadChooser`: pump with `onBackPressed` and `onDismiss`, invoke system back (`Navigator.maybePop` / `PopScope`) → assert `onBackPressed` is called (NOT `onDismiss`).
   - `SettingsPage` Text Size dialog: pump at 50pt with `textScaler: TextScaler.linear(1.5)` → assert zero `RenderFlex overflowed` exceptions.
   - `DatabaseHelper._chapterWordsCache`: verify LRU eviction keeps cache size `<= 20` after loading 25 distinct chapters.

---

## 6. Verification & Acceptance Checklist

Run all verification commands and confirm 0 issues / 0 failures:

```bash
cd flutter_app && flutter analyze
cd flutter_app && flutter test
cd database_builder && dart analyze
cd database_builder && dart test
```

Targeted regression verification:
```bash
cd flutter_app && flutter test \
  test/accessibility_and_core_ui_test.dart \
  test/book_chooser_test.dart \
  test/chapter_chooser_test.dart \
  test/chapter_tabs_ui_test.dart \
  test/tab_manager_test.dart \
  test/verse_scrubber_test.dart \
  test/settings_page_test.dart \
  test/about_page_test.dart \
  test/screen_manager_test.dart \
  test/audio_player_ui_test.dart \
  test/audio_voice_picker_test.dart \
  test/highlight_and_note_ui_test.dart \
  test/highlights_and_notes_page_test.dart \
  test/hebrew_greek_test.dart \
  test/zoom_wrapper_test.dart \
  test/font_scale_test.dart \
  test/theme_settings_test.dart
```

Acceptance criteria:
- [ ] **`ThemeSelectionPage` Light/Dark segmented toggle (`AUD-31`) was NOT modified.**
- [ ] `BookChooser`, `GridChapterChooser`, `GridVerseChooser`, `VerseScrubber`, hidden `TextScreen` bottom bar, and hidden `HomePage` AppBar pass VoiceOver/TalkBack semantics tests.
- [ ] `_RenderNumberGrid` has pure `computeDryLayout`, `itemCount <= 0` guard, cached/disposed `TextPainter`s, and semantic cell nodes.
- [ ] `MyApp` only rebuilds `MaterialApp` on theme notifier changes, and `AppState` caches `lightThemeData`/`darkThemeData`.
- [ ] `TextScreen.dispose()`, `AboutPage._lookupVersionNumber()`, and `ChapterText._showDetailsDialog` have zero disposal/mounted leaks.
- [ ] `SettingsPage` Text Size dialog does not overflow at 50pt; `ChapterTabsBar`, `BookChooser`, `ChapterChip`, `CompositeChapterChip`, `ScriptureThemePreviewCard`, and `AppDrawer` handle large OS font scales cleanly.
- [ ] `_chapterWordsCache` is bounded at 20 entries (LRU), `footnoteKeywords` regex is `static final`, and `sortedVerses` + overflow checks are memoized.
- [ ] Dead code in `core/theme.dart`, `ui/home/app_bar.dart`, `bible_tab.dart`, `tab_manager.dart`, `screen_manager.dart`, and `book_chooser.dart` is removed.
- [ ] `flutter analyze`, `flutter test`, `dart analyze`, and `dart test` all pass with 0 failures.
