import 'package:bsb/app_state.dart';
import 'package:bsb/core/font_family.dart';
import 'package:bsb/core/font_scale.dart';
import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/infrastructure/english_display_words.dart';
import 'package:bsb/infrastructure/reference.dart';
import 'package:bsb/infrastructure/search/hebrew_greek_normalizer.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/infrastructure/verse_element.dart';
import 'package:bsb/ui/hebrew_greek/passage_cards.dart';
import 'package:bsb/ui/hebrew_greek/widgets/lexicon_markdown_view.dart';
import 'package:bsb/ui/hebrew_greek/widgets/word_details_card.dart';
import 'package:database_builder/database_builder.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

const Map<String, int> _osisBookToIdMap = {
  'Gen': 1,
  'Exod': 2,
  'Lev': 3,
  'Num': 4,
  'Deut': 5,
  'Josh': 6,
  'Judg': 7,
  'Ruth': 8,
  '1Sam': 9,
  '2Sam': 10,
  '1Kgs': 11,
  '1Ki': 11,
  '2Kgs': 12,
  '2King': 12,
  '1Chr': 13,
  '2Chr': 14,
  'Ezra': 15,
  'Neh': 16,
  'Esth': 17,
  'Job': 18,
  'Ps': 19,
  'Psa': 19,
  'Prov': 20,
  'Eccl': 21,
  'Song': 22,
  'Isa': 23,
  'Jer': 24,
  'Lam': 25,
  'Ezek': 26,
  'Exek': 26,
  'Dan': 27,
  'DAn': 27,
  'Hos': 28,
  'Joel': 29,
  'Amos': 30,
  'Am': 30,
  'Obad': 31,
  'Jonah': 32,
  'Jon': 32,
  'Mic': 33,
  'Nah': 34,
  'Hab': 35,
  'Zeph': 36,
  'Hag': 37,
  'Zech': 38,
  'Mal': 39,
  'Matt': 40,
  'Mat': 40,
  'Mark': 41,
  'Mar': 41,
  'Luke': 42,
  'John': 43,
  'Acts': 44,
  'Act': 44,
  'Rom': 45,
  '1Cor': 46,
  '2Cor': 47,
  'Gal': 48,
  'Eph': 49,
  'Emph': 49,
  'Phil': 50,
  'Phi': 50,
  'Col': 51,
  '1Thess': 52,
  '2Thess': 53,
  '1Tim': 54,
  '2Tim': 55,
  '2Ti': 55,
  'Titus': 56,
  'Phlm': 57,
  'Heb': 58,
  'Jas': 59,
  'Jam': 59,
  '1Pet': 60,
  '2Pet': 61,
  '1John': 62,
  '2John': 63,
  '3John': 64,
  'Jude': 65,
  'Rev': 66,
  'REv': 66,
};

final RegExp _packedRangeRegex = RegExp(r'^(\d+)-(\d+)$');
final RegExp _osisFullRegex = RegExp(r'^([1-3]?[A-Za-z]+)\.(\d+)[.:](\d+)$');
final RegExp _osisGluedRegex = RegExp(r'^([1-3]?[A-Za-z]+)(\d+)[.:](\d+)$');
final RegExp _osisChapterOnlyRegex = RegExp(r'^([1-3]?[A-Za-z]+)\.(\d+)$');
final RegExp _digitsOnlyRegex = RegExp(r'^\d+$');

({int bookId, int chapter, int verse})? _parseOsisEndpoint(
  String raw, {
  int? defaultBookId,
  int? defaultChapter,
}) {
  final part = raw.trim();
  if (part.isEmpty) return null;

  int? bookId;
  int? chapter;
  int? verse;

  final full = _osisFullRegex.firstMatch(part);
  if (full != null) {
    bookId = _osisBookToIdMap[full.group(1)!];
    chapter = int.tryParse(full.group(2)!);
    verse = int.tryParse(full.group(3)!);
  } else {
    final glued = _osisGluedRegex.firstMatch(part);
    if (glued != null) {
      bookId = _osisBookToIdMap[glued.group(1)!];
      chapter = int.tryParse(glued.group(2)!);
      verse = int.tryParse(glued.group(3)!);
    } else {
      final chOnly = _osisChapterOnlyRegex.firstMatch(part);
      if (chOnly != null) {
        bookId = _osisBookToIdMap[chOnly.group(1)!];
        chapter = int.tryParse(chOnly.group(2)!);
        verse = 1;
      } else if (defaultBookId != null &&
          defaultChapter != null &&
          _digitsOnlyRegex.hasMatch(part)) {
        bookId = defaultBookId;
        chapter = defaultChapter;
        verse = int.tryParse(part);
      }
    }
  }

  if (bookId == null || chapter == null || verse == null) return null;
  final maxChapter = bookIdToChapterCountMap[bookId];
  if (maxChapter == null || chapter < 1 || chapter > maxChapter || verse < 1) {
    return null;
  }
  return (bookId: bookId, chapter: chapter, verse: verse);
}

Reference? resolveReferenceString(String refStr) {
  var clean = refStr.trim();
  if (clean.isEmpty) return null;

  // 1. Single packed integer (e.g. "18008012")
  final packed = int.tryParse(clean);
  if (packed != null) {
    final bookId = packed ~/ 1000000;
    final chapter = (packed % 1000000) ~/ 1000;
    final maxChapter = bookIdToChapterCountMap[bookId];
    if (maxChapter == null || chapter < 1 || chapter > maxChapter) {
      return null;
    }
    try {
      return Reference.fromVerseId(packedInt: packed);
    } catch (_) {
      return null;
    }
  }

  // 2. Packed range (e.g. "46001019-46001020")
  final packedRange = _packedRangeRegex.firstMatch(clean);
  if (packedRange != null) {
    final start = int.tryParse(packedRange.group(1)!);
    final end = int.tryParse(packedRange.group(2)!);
    if (start != null && end != null && start <= end) {
      try {
        return Reference.fromVerseId(packedInt: start, packedIntEnd: end);
      } catch (_) {
        return null;
      }
    }
  }

  // 3. Human-readable canonical string (e.g. "Genesis 1:1")
  final parsed = Reference.tryParse(clean);
  if (parsed != null) return parsed;

  // 4. OSIS formats: strip optional "LXX:" prefix, handle ranges, colons,
  //    glued book+chapter ("Mark14.39"), and chapter-only ("Gen.16").
  if (clean.startsWith('LXX:')) {
    clean = clean.substring(4).trim();
  }

  final dashIdx = clean.indexOf('-');
  if (dashIdx > 0) {
    final start = _parseOsisEndpoint(clean.substring(0, dashIdx));
    if (start == null) return null;
    final end = _parseOsisEndpoint(
      clean.substring(dashIdx + 1),
      defaultBookId: start.bookId,
      defaultChapter: start.chapter,
    );
    try {
      if (end != null &&
          end.bookId == start.bookId &&
          (end.chapter > start.chapter ||
              (end.chapter == start.chapter && end.verse >= start.verse))) {
        return Reference(
          bookId: start.bookId,
          chapter: start.chapter,
          verse: start.verse,
          endChapter: end.chapter == start.chapter ? null : end.chapter,
          endVerse: end.chapter == start.chapter && end.verse == start.verse
              ? null
              : end.verse,
        );
      }
      return Reference(
        bookId: start.bookId,
        chapter: start.chapter,
        verse: start.verse,
      );
    } catch (_) {
      return null;
    }
  }

  final single = _parseOsisEndpoint(clean);
  if (single != null) {
    try {
      return Reference(
        bookId: single.bookId,
        chapter: single.chapter,
        verse: single.verse,
      );
    } catch (_) {
      return null;
    }
  }

  return null;
}

Future<void> showVerseReferenceModal({
  required BuildContext context,
  required Reference reference,
  int? initialStrongs,
  int? initialOriginalId,
  String? initialExactWord,
  Set<String>? initialNormalizedWords,
  bool initialMatchPrefix = false,
  VoidCallback? onOpenInReader,
  DatabaseHelper? dbHelper,
}) {
  final db = dbHelper ?? getIt<DatabaseHelper>();
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (context) => VerseReferenceModal(
      reference: reference,
      initialStrongs: initialStrongs,
      initialOriginalId: initialOriginalId,
      initialExactWord: initialExactWord,
      initialNormalizedWords: initialNormalizedWords,
      initialMatchPrefix: initialMatchPrefix,
      onOpenInReader: onOpenInReader,
      dbHelper: db,
    ),
  );
}

Future<void> showReferenceModal({
  required BuildContext context,
  required String href,
  Language? defaultLanguage,
  int? targetStrongs,
  DatabaseHelper? dbHelper,
}) async {
  final db = dbHelper ?? getIt<DatabaseHelper>();

  if (href.startsWith('http://') || href.startsWith('https://')) {
    final uri = Uri.tryParse(href);
    if (uri != null && await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
    return;
  }

  if (href.startsWith('ref:')) {
    final refStr = href.substring(4);
    final reference = resolveReferenceString(refStr);
    if (reference != null) {
      return showVerseReferenceModal(
        context: context,
        reference: reference,
        initialStrongs: targetStrongs,
        dbHelper: db,
      );
    }
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(
        content: Text('Reference not included in BSB'),
        duration: Duration(seconds: 2),
      ),
    );
    return;
  }

  if (href.startsWith('lex:')) {
    final lemma = href.substring(4);
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (context) => LexiconEntryModal(
        lemma: lemma,
        language: defaultLanguage,
        dbHelper: db,
      ),
    );
  }
}

class VerseReferenceModal extends StatefulWidget {
  const VerseReferenceModal({
    super.key,
    required this.reference,
    this.initialStrongs,
    this.initialOriginalId,
    this.initialExactWord,
    this.initialNormalizedWords,
    this.initialMatchPrefix = false,
    this.onOpenInReader,
    this.dbHelper,
  });

  final Reference reference;
  final int? initialStrongs;
  final int? initialOriginalId;
  final String? initialExactWord;
  final Set<String>? initialNormalizedWords;
  final bool initialMatchPrefix;
  final VoidCallback? onOpenInReader;
  final DatabaseHelper? dbHelper;

  @override
  State<VerseReferenceModal> createState() => _VerseReferenceModalState();
}

class _VerseReferenceModalState extends State<VerseReferenceModal> {
  DatabaseHelper get _db => widget.dbHelper ?? getIt<DatabaseHelper>();

  bool _loading = true;
  String? _englishText;
  List<VerseElement> _interlinear = [];
  OriginalWord? _selectedWord;
  String? _lexiconContent;
  bool _loadingLexicon = false;
  int _lexiconRequestId = 0;

  @override
  void initState() {
    super.initState();
    _loadVerse();
  }

  Future<void> _loadVerse() async {
    final packed = widget.reference.packedVerse;
    final english = await _db.getVerseText(packed);
    final elements = await _db.getOriginalLanguageData(widget.reference);

    final originalWords = elements.whereType<OriginalWord>().toList();
    OriginalWord? initialWord;
    if (widget.initialOriginalId != null && widget.initialOriginalId! > 0) {
      initialWord = originalWords
          .where((w) => w.originalId == widget.initialOriginalId)
          .firstOrNull;
    }
    if (initialWord == null &&
        widget.initialExactWord != null &&
        widget.initialExactWord!.isNotEmpty) {
      initialWord = originalWords
          .where((w) => w.word == widget.initialExactWord)
          .firstOrNull;
    }
    if (initialWord == null &&
        widget.initialStrongs != null &&
        widget.initialStrongs! > 0) {
      initialWord = originalWords
          .where((w) => w.strongsNumber == widget.initialStrongs)
          .firstOrNull;
    }
    if (initialWord == null &&
        widget.initialNormalizedWords != null &&
        widget.initialNormalizedWords!.isNotEmpty) {
      initialWord = originalWords.where((w) {
        final terms = extractOriginalIndexTerms(w.word);
        return widget.initialMatchPrefix
            ? terms.any(
                (term) => widget.initialNormalizedWords!.any(term.startsWith),
              )
            : terms.any(widget.initialNormalizedWords!.contains);
      }).firstOrNull;
    }
    final englishWords = buildEnglishDisplayWords(originalWords);
    initialWord ??= englishWords.firstOrNull ?? originalWords.firstOrNull;

    if (mounted) {
      setState(() {
        _englishText = english;
        _interlinear = elements;
        _selectedWord = initialWord;
        _loading = false;
      });
      if (initialWord != null) {
        _loadLexicon(initialWord);
      }
    }
  }

  Future<void> _loadLexicon(OriginalWord word) async {
    final requestId = ++_lexiconRequestId;
    if (word.strongsNumber <= 0) {
      if (mounted) {
        setState(() {
          _lexiconContent = null;
          _loadingLexicon = false;
        });
      }
      return;
    }

    setState(() {
      _loadingLexicon = true;
    });

    final content = await _db.getLexiconContent(
      word.language,
      word.strongsNumber,
    );

    if (!mounted ||
        requestId != _lexiconRequestId ||
        _selectedWord?.id != word.id) {
      return;
    }

    setState(() {
      _lexiconContent = content;
      _loadingLexicon = false;
    });
  }

  void _onWordSelected(OriginalWord word) {
    if (_selectedWord?.id == word.id) return;
    setState(() {
      _selectedWord = word;
    });
    _loadLexicon(word);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final originalWords = _interlinear.whereType<OriginalWord>().toList();
    final englishWords = buildEnglishDisplayWords(originalWords);
    final derived = deriveVerseDisplayLanguage(
      originalWords,
      widget.reference.bookId <= 39 ? Language.hebrew : Language.greek,
    );
    final baseTextSize = getIt.isRegistered<AppState>()
        ? getIt<AppState>().textSizeNotifier.value
        : FontScale.defaultBaseSize;

    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      expand: false,
      builder: (context, scrollController) {
        return SafeArea(
          top: false,
          child: Column(
            children: [
              // Drag handle
              Center(
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 8),
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.onSurfaceVariant.withAlpha(100),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              // Header
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16.0,
                  vertical: 4.0,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.auto_stories,
                      size: 22,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        widget.reference.toString(),
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    if (widget.onOpenInReader != null)
                      IconButton(
                        icon: const Icon(Icons.menu_book_outlined),
                        tooltip: 'Open in Bible',
                        onPressed: () {
                          Navigator.pop(context);
                          widget.onOpenInReader!.call();
                        },
                      ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      tooltip: 'Close',
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),

              // Content
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : ListView(
                        controller: scrollController,
                        padding: const EdgeInsets.all(16.0),
                        children: [
                          EnglishPassageCard(
                            words: englishWords,
                            selectedWord: _selectedWord,
                            onWordSelected: _onWordSelected,
                            fallbackText: _englishText,
                            baseTextSize: baseTextSize,
                          ),
                          const SizedBox(height: 12),
                          OriginalPassageCard(
                            language: derived.language,
                            languageLabel: derived.label,
                            words: originalWords,
                            selectedWord: _selectedWord,
                            onWordSelected: _onWordSelected,
                            baseTextSize: baseTextSize,
                          ),
                          const SizedBox(height: 16),

                          // Word Details & Lexicon Section
                          if (_selectedWord != null)
                            WordDetailsCard(
                              word: _selectedWord!,
                              baseTextSize: baseTextSize,
                              isLoadingLexicon: _loadingLexicon,
                              lexiconContent: _lexiconContent,
                              dbHelper: _db,
                              compact: true,
                            ),
                        ],
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class LexiconEntryModal extends StatefulWidget {
  const LexiconEntryModal({
    super.key,
    required this.lemma,
    this.language,
    this.dbHelper,
  });

  final String lemma;
  final Language? language;
  final DatabaseHelper? dbHelper;

  @override
  State<LexiconEntryModal> createState() => _LexiconEntryModalState();
}

class _LexiconEntryModalState extends State<LexiconEntryModal> {
  DatabaseHelper get _db => widget.dbHelper ?? getIt<DatabaseHelper>();

  bool _loading = true;
  String? _content;

  @override
  void initState() {
    super.initState();
    _loadEntry();
  }

  Future<void> _loadEntry() async {
    final result = await _db.getLexiconContentByLemma(
      widget.language,
      widget.lemma,
    );
    if (mounted) {
      setState(() {
        _content = result;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fontFamily = fontFamilyForLanguage(
      widget.language ?? Language.hebrew,
    );
    final baseTextSize = getIt.isRegistered<AppState>()
        ? getIt<AppState>().textSizeNotifier.value
        : FontScale.defaultBaseSize;

    return DraggableScrollableSheet(
      initialChildSize: 0.7,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      expand: false,
      builder: (context, scrollController) {
        return SafeArea(
          top: false,
          child: Column(
            children: [
              Center(
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 8),
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.onSurfaceVariant.withAlpha(100),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16.0,
                  vertical: 4.0,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.menu_book,
                      size: 22,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        widget.lemma,
                        textDirection:
                            (widget.language ?? Language.hebrew) == Language.greek
                            ? TextDirection.ltr
                            : TextDirection.rtl,
                        style: TextStyle(
                          fontFamily: fontFamily,
                          fontSize: FontScale.sheetRootLemma(baseTextSize),
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      tooltip: 'Close',
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : ListView(
                        controller: scrollController,
                        padding: const EdgeInsets.all(16.0),
                        children: [
                          if (_content != null && _content!.isNotEmpty)
                            LexiconMarkdownView(
                              content: _content!,
                              baseTextSize: baseTextSize,
                              defaultLanguage: widget.language,
                              dbHelper: _db,
                            )
                          else
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 24.0),
                              child: Center(
                                child: Text(
                                  'No lexicon entry found for "${widget.lemma}".',
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontStyle: FontStyle.italic,
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}
