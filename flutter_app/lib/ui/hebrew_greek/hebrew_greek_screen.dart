import 'package:bsb/app_state.dart';
import 'package:bsb/core/font_scale.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/ui/hebrew_greek/hebrew_greek_manager.dart';
import 'package:bsb/ui/hebrew_greek/passage_cards.dart';
import 'package:bsb/ui/hebrew_greek/verse_page_manager.dart';
import 'package:bsb/ui/hebrew_greek/widgets/word_details_card.dart';
import 'package:bsb/ui/shared/snappy_scroll_physics.dart';
import 'package:bsb/ui/shared/zoom_wrapper.dart';
import 'package:database_builder/database_builder.dart';
import 'package:material_ui/material_ui.dart';

class HebrewGreekScreen extends StatefulWidget {
  const HebrewGreekScreen({
    super.key,
    required this.bookId,
    required this.chapter,
    required this.verse,
    required this.language,
    this.initialWordText,
    this.initialWordIndex,
  });

  final int bookId;
  final int chapter;
  final int verse;
  final Language language;
  final String? initialWordText;
  final int? initialWordIndex;

  @override
  State<HebrewGreekScreen> createState() => _HebrewGreekScreenState();
}

class _HebrewGreekScreenState extends State<HebrewGreekScreen> {
  final manager = HebrewGreekManager();
  late final PageController _pageController;
  late final int _initialVerse;
  int _pageIndex = 0;

  @override
  void initState() {
    super.initState();
    _initialVerse = widget.verse <= 0 ? 1 : widget.verse;
    manager.init(widget.bookId, widget.chapter, _initialVerse);
    _pageIndex = _initialVerse - 1;
    _pageController = PageController(initialPage: _pageIndex);
    _pageController.addListener(() {
      final currentIndex = (_pageController.page ?? _pageIndex.toDouble())
          .round();
      if (_pageIndex != currentIndex) {
        _pageIndex = currentIndex;
        manager.updateTitle(
          bookId: widget.bookId,
          chapter: widget.chapter,
          verse: _pageIndex + 1,
        );
      }
    });
  }

  @override
  void dispose() {
    _pageController.dispose();
    manager.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: ValueListenableBuilder<String>(
          valueListenable: manager.titleNotifier,
          builder: (context, title, child) {
            return Text(title);
          },
        ),
      ),
      body: SafeArea(
        top: false,
        child: ValueListenableBuilder<int?>(
          valueListenable: manager.verseCountNotifier,
          builder: (context, verseCount, child) {
            if (verseCount == null) {
              return const Center(child: CircularProgressIndicator());
            }
            final pageView = PageView.builder(
              controller: _pageController,
              physics: const SnappyScrollPhysics(),
              itemCount: verseCount,
              itemBuilder: (context, index) {
                final isInitialVerse = (index + 1) == _initialVerse;
                return _VersePageView(
                  bookId: widget.bookId,
                  chapter: widget.chapter,
                  verse: index + 1,
                  language: widget.language,
                  initialWordText: isInitialVerse
                      ? widget.initialWordText
                      : null,
                  initialWordIndex: isInitialVerse
                      ? widget.initialWordIndex
                      : null,
                );
              },
            );

            final appState = getIt.isRegistered<AppState>()
                ? getIt<AppState>()
                : null;
            if (appState == null) return pageView;

            return ValueListenableBuilder<double>(
              valueListenable: appState.textSizeNotifier,
              builder: (context, currentSize, _) {
                return ZoomWrapper(
                  initialScale: currentSize,
                  minScale: FontScale.minBaseSize,
                  maxScale: FontScale.maxBaseSize,
                  onScaleChanged: (newScale) {
                    appState.setTextSize(newScale);
                  },
                  builder: (context, scale) => pageView,
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _VersePageView extends StatefulWidget {
  const _VersePageView({
    required this.bookId,
    required this.chapter,
    required this.verse,
    required this.language,
    this.initialWordText,
    this.initialWordIndex,
  });

  final int bookId;
  final int chapter;
  final int verse;
  final Language language;
  final String? initialWordText;
  final int? initialWordIndex;

  @override
  State<_VersePageView> createState() => _VersePageViewState();
}

class _VersePageViewState extends State<_VersePageView> {
  late final VersePageManager verseManager;

  @override
  void initState() {
    super.initState();
    verseManager = VersePageManager(widget.language);
    verseManager.requestVerseContent(
      bookId: widget.bookId,
      chapter: widget.chapter,
      verse: widget.verse,
      initialWordText: widget.initialWordText,
      initialWordIndex: widget.initialWordIndex,
    );
  }

  @override
  void dispose() {
    verseManager.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appState = getIt.isRegistered<AppState>() ? getIt<AppState>() : null;
    if (appState == null) {
      return _buildBody(context, FontScale.defaultBaseSize);
    }

    return ValueListenableBuilder<double>(
      valueListenable: appState.textSizeNotifier,
      builder: (context, baseTextSize, _) =>
          _buildBody(context, baseTextSize),
    );
  }

  Widget _buildBody(BuildContext context, double baseTextSize) {
    return ListenableBuilder(
      listenable: verseManager,
      builder: (context, child) {
        if (verseManager.isLoading) {
          return const Center(child: CircularProgressIndicator());
        }

        return SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 16.0,
              vertical: 12.0,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                EnglishPassageCard(
                  words: verseManager.englishWords,
                  selectedWord: verseManager.selectedWord,
                  onWordSelected: verseManager.selectWord,
                  baseTextSize: baseTextSize,
                ),
                const SizedBox(height: 12),
                OriginalPassageCard(
                  language: verseManager.displayLanguage,
                  languageLabel: verseManager.displayLanguageLabel,
                  words: verseManager.originalWords,
                  selectedWord: verseManager.selectedWord,
                  onWordSelected: verseManager.selectWord,
                  baseTextSize: baseTextSize,
                ),
                const SizedBox(height: 16),
                if (verseManager.selectedWord != null)
                  WordDetailsCard(
                    word: verseManager.selectedWord!,
                    baseTextSize: baseTextSize,
                    isLoadingLexicon: verseManager.isLoadingLexicon,
                    lexiconContent: verseManager.lexiconContent,
                    exactCount: verseManager.exactCount,
                    strongsCount: verseManager.strongsCount,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
