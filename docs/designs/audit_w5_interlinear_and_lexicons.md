# W5: Hebrew/Greek Interlinear, Lexicon UI, Card Dedup & Similar Verses

| Field | Value |
|---|---|
| **Workstream** | W5 — Wave 2 (`v2.10.1` / `v2.11.0`) |
| **Status** | Ready for Implementation |
| **Depends On** | W7 (`audit_w7_database_v39_and_pipeline.md` — `v39` `database.db`, normalized `lexicon_content` / `lemma_norm`, cleaned BDB/Abbott-Smith data, `DatabaseHelper` v39 adapter) |
| **Blocks** | W6 (`audit_w6_accessibility_and_core_ui.md` — W6 adds final a11y polish on shared UI widgets) |
| **Audit IDs Covered** | `AUD-18`, `AUD-21` (UI half), `AUD-22`, `AUD-27`, `AUD-46`, `AUD-48`, `AUD-53` (`WordDetailsCard`), `AUD-55` (interlinear), `AUD-59` (H-G) |
| **Target Package** | `flutter_app/` |
| **Baseline Commit** | Post-W7 (`database.db` v39) |

---

## 1. Overview & Goals

Building directly on W7's `v39` database rebuild, this workstream hardens the entire Hebrew/Greek interlinear, lexicon modal, and Similar Verses experience in `flutter_app`:

1. **Per-Word Mixed Hebrew/Aramaic Correctness (`AUD-18`):** Use `word.language` (not chapter-level `this.language`) in `VersePageManager.selectWord` for both `getLexiconContent` and `getStrongNumberCount`, and derive `OriginalPassageCard` display language/label from the verse's `originalWords` (handling mixed verses like Daniel 2:4 and mixed chapters Ezra 4/6/7, Jeremiah 10, Daniel 2 cleanly).
2. **Untagged Token (`strongs <= 0`) Guard (`AUD-22`):** Guard `word.strongsNumber <= 0` across `VersePageManager`, `VerseReferenceModal`, `SimilarVerseManager`, and `SimilarVersesPage` — skipping Strong's lexicon and Strong's count/verse queries, reporting `0` lexical count, and hiding the Lexical Form segment on `SimilarVersesPage`.
3. **Resilient Reference Resolution & Modal UX (`AUD-21` UI Half):** Update `resolveReferenceString` and `showReferenceModal` in `reference_modal_sheet.dart` to parse OSIS verse ranges (`1Cor.1.19-1Cor.1.20`), colon forms (`1Cor.10:2`), `LXX:` prefixes (`LXX:Ps.30.4`), 2-part glued forms (`Mark14.39`, `1Cor15.29`), typo `Emph`, and chapter-only refs (`Gen.16`); fix missing `return` on `showModalBottomSheet` for `lex:` and use `Uri.tryParse`; display a brief SnackBar (`"Reference not included in BSB"`) if an external/Apocrypha `ref:` link is ever tapped.
4. **Skipped-Token Punctuation Carry-Over (`AUD-46`):** Extract a shared `buildEnglishDisplayWords(List<OriginalWord> words)` helper used by `VersePageManager`, `VerseReferenceModal`, and `SimilarVerseManager` that sorts by `(bsbSort, id)` and carries trailing punctuation from skipped `!hasEnglishChip` tokens onto the immediately preceding displayed English word (fixing Genesis 1:7, Genesis 1:11, and 6,408 tokens across the Bible).
5. **Async Lifecycle & Race Safety (`AUD-27`, `AUD-59`):** Add `_isDisposed` guards and monotonic request counters (`_loadRequestId`, `_selectRequestId`, `_modeRequestId`, `_lexiconRequestId`) across `VersePageManager`, `SimilarVerseManager`, and `_VerseReferenceModalState`; add `dispose()` to `HebrewGreekManager` and call it in `_HebrewGreekScreenState.dispose()`; remove dead `showEnglishNotifier`/`showInterlinearEnglish`/`toggleShowInterlinearEnglish`, eliminate undisposed fallback `ValueNotifier` allocations in `build()`, and promote per-call regexes in `database.dart:getOriginalLanguageData` to `static final`.
6. **Localized Card & Markdown Deduplication (`AUD-53`):** Extract shared `WordDetailsCard` and `LexiconMarkdownView` widgets in `flutter_app/lib/ui/hebrew_greek/widgets/` so `HebrewGreekScreen`, `VerseReferenceModal`, and `LexiconEntryModal` share one consistent, selectable, properly-styled word-details & lexicon presentation.
7. **`SimilarVersesPage` Performance, Filtering & Pagination (`AUD-48`):** Cache in-flight `Future<VerseDisplayContent>`s in a bounded LRU cache (max 200 entries), eliminate the O(W²·C) loop in `_formatEnglish` by pre-indexing words by ID, add horizontal book-filter chips (matching `SearchPage`) + incremental pagination (page size 50 with scroll listener & "Load more" footer), and render an inline retryable error state when `snapshot.hasError`.
8. **Real-DB & Concurrency Test Suite (`AUD-55`):** Add `sqflite_common_ffi` integration tests against `assets/database/database.db`, `Completer`-based race & post-dispose unit tests, and widget tests for book filtering & pagination.

---

## 2. Non-Goals / Explicitly Out of Scope

Do **not** implement any of the following in this PR:
- **NO `database_builder/` or `database.db` schema/data modifications:** Owned by W7 (already landed).
- **NO `LEFT JOIN pos` or `transliterateHebrew` YHWH changes:** Owned by W1 (already landed).
- **NO `PassageWordChip` 48dp touch-target / full VoiceOver/TalkBack semantics sweep:** Owned by W6 (`AUD-45`). (Keep clean `textDirection` on `WordDetailsCard` headword and existing widgets.)
- **NO `bsb_core` package extraction or `ChapterText` decomposition (`AUD-53` core):** Deferred post-Wave-2.
- **NO removal of `UserSettings.showInterlinearEnglish` key from `user_settings.dart`:** Leave `UserSettings` untouched unless unused elsewhere (only remove the dead proxy getters/notifier on `HebrewGreekManager` per `AUD-59`).

---

## 3. Architectural Invariants

1. **Per-Word Language Authority (`AUD-18`):**
   - `VersePageManager.selectWord(word)` and `_VerseReferenceModalState._loadLexicon(word)` ALWAYS pass `word.language` (never chapter-level `this.language`) to `getLexiconContent` and `getStrongNumberCount`.
   - `OriginalPassageCard` receives `displayLanguage` and `displayLanguageLabel` derived from `originalWords` (`'Hebrew & Aramaic'` when a verse contains both Hebrew and Aramaic tokens, e.g. Daniel 2:4; `'Aramaic'` for Ezra 4:8, Jer 10:11; `'Hebrew'` for Ezra 4:7).
2. **Untagged Strong's Guard (`AUD-22`):**
   - Whenever `word.strongsNumber <= 0`:
     - Zero calls are made to `getLexiconContent`, `getStrongNumberCount`, or `getVersesWithStrongNumber`.
     - `lexiconContent == null`, `strongsCount == 0`.
     - `SimilarVerseManager` forces `WordSearchMode.exactForm` and ignores `switchMode(WordSearchMode.strongs)`.
     - `SimilarVersesPage` hides the Lexical Form segment and displays `'Exact Form (N)'`.
3. **Single English Display Pipeline (`AUD-46`):**
   - `buildEnglishDisplayWords(List<OriginalWord> words)` is the sole function converting raw `OriginalWord` tokens into English display chips/spans across `VersePageManager`, `VerseReferenceModal`, and `SimilarVerseManager`.
   - Trailing punctuation on any skipped `!hasEnglishChip` token (`. , ; : ? ! ” ’ ) ] — -`) is appended onto the immediately preceding displayed English word via `copyWith(punctuation: ...)`, preserving `word.id` and `clusterWordIds` intact.
4. **Async Cancellation & Post-Dispose Safety (`AUD-27`):**
   - Every async method in `VersePageManager`, `SimilarVerseManager`, `HebrewGreekManager`, and `_VerseReferenceModalState` captures a monotonic integer request ID before `await` and aborts silently if `_isDisposed` / `!mounted` or the counter has advanced.
5. **Bounded In-Flight Future LRU Cache (`AUD-48`):**
   - `SimilarVerseManager` stores `Future<VerseDisplayContent>` in a `LinkedHashMap` capped at `maxCacheEntries = 200`, touching entries on hit and evicting keys on error so failed queries can be retried.

---

## 4. Ordered File-by-File Implementation Plan

Execute steps in the exact numbered order below.

### Step 1: Promote Per-Call Regexes in `flutter_app/lib/infrastructure/database.dart` (`AUD-59`)

Modify **`flutter_app/lib/infrastructure/database.dart`**:
- Promote the two regexes currently constructed inside `getOriginalLanguageData` (around lines 242 and 258) to `static final` class fields on `DatabaseHelper`:
  ```dart
  static final RegExp _htmlTagRegex = RegExp(r'<[^>]+>');
  static final RegExp _multiWhitespaceRegex = RegExp(r'\s+');
  ```
- Reference `_htmlTagRegex` and `_multiWhitespaceRegex` inside `getOriginalLanguageData`.

---

### Step 2: Create `flutter_app/lib/infrastructure/english_display_words.dart` (`AUD-46`, `AUD-18`)

Create **`flutter_app/lib/infrastructure/english_display_words.dart`** containing two pure, unit-testable functions:

```dart
import 'package:bsb/infrastructure/verse_element.dart';
import 'package:database_builder/database_builder.dart';

/// Matches trailing/closing punctuation (including quotes, parens, brackets,
/// and em-dashes) carried by skipped `!hasEnglishChip` interlinear tokens.
/// Verified against all 6,408 skipped tokens with punctuation in `database.db`.
final RegExp _carryOverPunctRegex = RegExp(
  r'^[\s.,;:?!\u201D\u2019\)\]\u2014-]+$',
);

/// Builds the ordered list of English display words from raw [words].
///
/// 1. Sorts deterministically by `(bsbSort, id)`.
/// 2. Keeps only words where [OriginalWord.hasEnglishChip] is true.
/// 3. Carries trailing punctuation from skipped `!hasEnglishChip` tokens
///    (such as `-`, `. . .`, `vvv` in Gen 1:7 and Gen 1:11) onto the
///    immediately preceding displayed English word without losing `id` or
///    `clusterWordIds`.
List<OriginalWord> buildEnglishDisplayWords(List<OriginalWord> words) {
  if (words.isEmpty) return const [];

  final sorted = List<OriginalWord>.of(words)
    ..sort((a, b) {
      final cmp = a.bsbSort.compareTo(b.bsbSort);
      return cmp != 0 ? cmp : a.id.compareTo(b.id);
    });

  final result = <OriginalWord>[];
  for (final word in sorted) {
    if (word.hasEnglishChip) {
      result.add(word);
      continue;
    }

    final rawPunct = word.punctuation;
    if (rawPunct == null || rawPunct.trim().isEmpty) continue;
    if (result.isEmpty) continue;
    if (!_carryOverPunctRegex.hasMatch(rawPunct)) continue;

    final prev = result.last;
    final prevPunct = prev.punctuation;
    if (prevPunct == null || prevPunct.trim().isEmpty) {
      result[result.length - 1] = prev.copyWith(punctuation: rawPunct);
    } else if (!prevPunct.endsWith(rawPunct)) {
      result[result.length - 1] = prev.copyWith(
        punctuation: '$prevPunct$rawPunct',
      );
    }
  }
  return result;
}

/// Derives the primary display [Language] and human-readable card label for a
/// verse from its [words], cleanly handling mixed Hebrew/Aramaic verses such as
/// Daniel 2:4 (4 Hebrew + 8 Aramaic tokens).
({Language language, String label}) deriveVerseDisplayLanguage(
  List<OriginalWord> words,
  Language fallback,
) {
  if (words.isEmpty) {
    return (language: fallback, label: fallback.displayName);
  }
  final langs = <Language>{for (final w in words) w.language};
  if (langs.length == 1) {
    final only = langs.first;
    return (language: only, label: only.displayName);
  }
  if (langs.contains(Language.hebrew) && langs.contains(Language.aramaic)) {
    // Both Hebrew and Aramaic are RTL and share the Ezra font family.
    return (language: words.first.language, label: 'Hebrew & Aramaic');
  }
  return (language: words.first.language, label: words.first.language.displayName);
}
```

---

### Step 3: Update `flutter_app/lib/ui/hebrew_greek/passage_cards.dart` (`AUD-18`)

Modify **`flutter_app/lib/ui/hebrew_greek/passage_cards.dart`**:
1. Add optional `this.languageLabel` (`final String? languageLabel;`) to `OriginalPassageCard`.
2. Render `Text(languageLabel ?? language.displayName, ...)` as the card header.
3. For each chip in `OriginalPassageCard`, compute `fontFamily: fontFamilyForLanguage(word.language)` and `textDirection: word.language.isLTR ? TextDirection.ltr : TextDirection.rtl` so mixed-language verses render each word in its exact font and direction.

---

### Step 4: Create `flutter_app/lib/ui/hebrew_greek/widgets/lexicon_markdown_view.dart` (`AUD-53`)

Create **`flutter_app/lib/ui/hebrew_greek/widgets/lexicon_markdown_view.dart`**:

```dart
import 'package:bsb/core/font_scale.dart';
import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/ui/hebrew_greek/reference_modal_sheet.dart';
import 'package:bsb/ui/shared/markdown_style.dart';
import 'package:database_builder/database_builder.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';

/// Shared selectable Markdown renderer for BDB and Abbott-Smith lexicon entries.
///
/// Used by [WordDetailsCard] (in `HebrewGreekScreen` and `VerseReferenceModal`)
/// and [LexiconEntryModal], ensuring consistent link styling, `h3` stem headers,
/// and scaled `p` + `listBullet` font sizes.
class LexiconMarkdownView extends StatelessWidget {
  const LexiconMarkdownView({
    super.key,
    required this.content,
    required this.baseTextSize,
    this.defaultLanguage,
    this.targetStrongs,
    this.dbHelper,
  });

  final String content;
  final double baseTextSize;
  final Language? defaultLanguage;
  final int? targetStrongs;
  final DatabaseHelper? dbHelper;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bodySize = FontScale.lexiconBody(baseTextSize);

    return MarkdownBody(
      data: content,
      selectable: true,
      styleSheet: markdownStyleSheetFromTheme(theme).copyWith(
        a: TextStyle(
          color: theme.colorScheme.primary,
          decoration: TextDecoration.underline,
          decorationColor: theme.colorScheme.primary,
        ),
        h3: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.bold,
          color: theme.colorScheme.primary,
        ),
        p: theme.textTheme.bodyMedium?.copyWith(
          fontSize: bodySize,
          height: 1.5,
        ),
        listBullet: theme.textTheme.bodyMedium?.copyWith(
          fontSize: bodySize,
        ),
      ),
      onTapLink: (text, href, title) {
        if (href != null) {
          showReferenceModal(
            context: context,
            href: href,
            defaultLanguage: defaultLanguage,
            targetStrongs: targetStrongs,
            dbHelper: dbHelper,
          );
        }
      },
    );
  }
}
```

---

### Step 5: Create `flutter_app/lib/ui/hebrew_greek/widgets/word_details_card.dart` (`AUD-53`, `AUD-22`)

Create **`flutter_app/lib/ui/hebrew_greek/widgets/word_details_card.dart`**:

```dart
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
```

> [!NOTE]
> **Test alignment note:** Because `WordDetailsCard` unifies the Greek attribution header to `'Abbott-Smith Greek Lexicon'` across both `HebrewGreekScreen` and `VerseReferenceModal`, update the assertion in `flutter_app/test/hebrew_greek_test.dart` (line 859) from `expect(find.text('Abbott-Smith Lexicon'), findsOneWidget)` to `expect(find.text('Abbott-Smith Greek Lexicon'), findsOneWidget)`.

---

### Step 6: Update `flutter_app/lib/ui/hebrew_greek/verse_page_manager.dart` (`AUD-18`, `AUD-22`, `AUD-27`, `AUD-46`)

Modify **`flutter_app/lib/ui/hebrew_greek/verse_page_manager.dart`**:

1. Add lifecycle & race-guard fields:
   ```dart
   bool _isDisposed = false;
   int _loadRequestId = 0;
   int _selectRequestId = 0;

   @override
   void dispose() {
     _isDisposed = true;
     super.dispose();
   }

   void _safeNotify() {
     if (!_isDisposed) {
       notifyListeners();
     }
   }
   ```
2. Add derived verse-level display language getters (`AUD-18`):
   ```dart
   Language get displayLanguage =>
       deriveVerseDisplayLanguage(originalWords, language).language;

   String get displayLanguageLabel =>
       deriveVerseDisplayLanguage(originalWords, language).label;

   TextDirection get originalTextDirection =>
       displayLanguage.isLTR ? TextDirection.ltr : TextDirection.rtl;
   ```
3. Update `requestVerseContent(...)`:
   - Increment `final requestId = ++_loadRequestId;`.
   - Set `isLoading = true; _safeNotify();`.
   - After `await _dbHelper.getOriginalLanguageData(reference)`:
     - Check `if (_isDisposed || requestId != _loadRequestId) return;`.
     - Compute `originalWords = data.whereType<OriginalWord>().toList();`.
     - Compute `englishWords = buildEnglishDisplayWords(originalWords);` (`AUD-46`).
     - Set `isLoading = false;`.
     - Select `initialWord` (existing matching logic) and `await selectWord(initialWord);`, or `_safeNotify();`.
4. Update `selectWord(OriginalWord word)`:
   - Increment `final requestId = ++_selectRequestId;`.
   - Set `selectedWord = word; isLoadingLexicon = true; _safeNotify();`.
   - Guard `word.strongsNumber <= 0` (`AUD-22`) AND use **`word.language`** (`AUD-18`):
     ```dart
     final hasStrongs = word.strongsNumber > 0;
     final contentFuture = hasStrongs
         ? _dbHelper.getLexiconContent(word.language, word.strongsNumber)
         : Future<String?>.value(null);
     final exactFuture = _dbHelper.getExactWordCount(word.originalId);
     final strongsFuture = hasStrongs
         ? _dbHelper.getStrongNumberCount(word.language, word.strongsNumber)
         : Future<int>.value(0);

     final results = await Future.wait([
       contentFuture,
       exactFuture,
       strongsFuture,
     ]);

     if (_isDisposed || requestId != _selectRequestId) return;

     lexiconContent = results[0] as String?;
     exactCount = results[1] as int;
     strongsCount = results[2] as int;
     isLoadingLexicon = false;
     _safeNotify();
     ```

---

### Step 7: Update `flutter_app/lib/ui/hebrew_greek/hebrew_greek_manager.dart` (`AUD-27`, `AUD-59`)

Modify **`flutter_app/lib/ui/hebrew_greek/hebrew_greek_manager.dart`**:
- Remove dead `showEnglishNotifier`, `showInterlinearEnglish`, `toggleShowInterlinearEnglish`, and the unused `user_settings.dart` import (`AUD-59`).
- Add `_isDisposed` guard and `dispose()` (`AUD-27`):
  ```dart
  import 'package:bsb/infrastructure/database.dart';
  import 'package:bsb/infrastructure/service_locator.dart';
  import 'package:database_builder/database_builder.dart';
  import 'package:flutter/foundation.dart';
  import 'package:flutter/scheduler.dart';

  /// Manages the overall state of the Hebrew/Greek screen.
  /// See [VersePageManager] for the state of a single PageView page.
  class HebrewGreekManager {
    final _dbHelper = getIt<DatabaseHelper>();
    final titleNotifier = ValueNotifier('');
    final verseCountNotifier = ValueNotifier<int?>(null);
    bool _isDisposed = false;

    Future<void> init(int bookId, int chapter, int verse) async {
      final count = await _dbHelper.getVerseCount(bookId, chapter);
      if (_isDisposed) return;
      verseCountNotifier.value = count;
      updateTitle(bookId: bookId, chapter: chapter, verse: verse);
    }

    void updateTitle({
      required int bookId,
      required int chapter,
      required int verse,
    }) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (_isDisposed) return;
        titleNotifier.value = _formatTitle(bookId, chapter, verse);
      });
    }

    String _formatTitle(int bookId, int chapter, int verse) {
      final book = bookIdToFullNameMap[bookId]!;
      return '$book $chapter:$verse';
    }

    void dispose() {
      if (_isDisposed) return;
      _isDisposed = true;
      titleNotifier.dispose();
      verseCountNotifier.dispose();
    }
  }
  ```

---

### Step 8: Update `flutter_app/lib/ui/hebrew_greek/hebrew_greek_screen.dart` (`AUD-18`, `AUD-27`, `AUD-53`, `AUD-59`)

Modify **`flutter_app/lib/ui/hebrew_greek/hebrew_greek_screen.dart`**:
1. In `_HebrewGreekScreenState.dispose()`: call `manager.dispose();` before `super.dispose();` (`AUD-27`).
2. In `_VersePageViewState.build()`:
   - **Eliminate undisposed fallback `ValueNotifier` allocation in `build()` (`AUD-59`):** Replace `appState?.textSizeNotifier ?? ValueNotifier<double>(FontScale.defaultBaseSize)` with a helper method `_buildBody(BuildContext context, double baseTextSize)` called directly with `FontScale.defaultBaseSize` when `appState == null`, or wrapped in `ValueListenableBuilder<double>(valueListenable: appState.textSizeNotifier, ...)` when `appState != null`.
   - Pass derived per-verse language to `OriginalPassageCard` (`AUD-18`):
     ```dart
     OriginalPassageCard(
       language: verseManager.displayLanguage,
       languageLabel: verseManager.displayLanguageLabel,
       words: verseManager.originalWords,
       selectedWord: verseManager.selectedWord,
       onWordSelected: verseManager.selectWord,
       baseTextSize: baseTextSize,
     ),
     ```
   - Replace `_buildWordDetailsCard(...)` (lines 241–440) with `WordDetailsCard(...)` (`AUD-53`):
     ```dart
     if (verseManager.selectedWord != null)
       WordDetailsCard(
         word: verseManager.selectedWord!,
         baseTextSize: baseTextSize,
         isLoadingLexicon: verseManager.isLoadingLexicon,
         lexiconContent: verseManager.lexiconContent,
         exactCount: verseManager.exactCount,
         strongsCount: verseManager.strongsCount,
       ),
     ```
   - Remove now-unused `_launch`, `url_launcher`, `flutter_markdown_plus`, `markdown_style.dart`, `font_family.dart`, `reference_modal_sheet.dart`, `similar_verse_manager.dart`, and `similar_verses_page.dart` imports from `hebrew_greek_screen.dart`.

---

### Step 9: Update `flutter_app/lib/ui/hebrew_greek/reference_modal_sheet.dart` (`AUD-18`, `AUD-21` UI, `AUD-22`, `AUD-27`, `AUD-46`, `AUD-53`)

Modify **`flutter_app/lib/ui/hebrew_greek/reference_modal_sheet.dart`**:

1. **Expand `_osisBookToIdMap` and `resolveReferenceString` (`AUD-21` UI Half):**
   - Add `'Emph': 49` to `_osisBookToIdMap` (and remove dead glued keys `'Mark14'`/`'1Cor15'`).
   - Add static regexes and full OSIS range / colon / `LXX:` / 2-part glued / chapter-only parser:
     ```dart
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
     ```

2. **Fix `showReferenceModal` (`AUD-21` UI Half):**
   - Use `Uri.tryParse(href)` for `http://` / `https://`.
   - When `href.startsWith('ref:')` and `reference == null`, show a brief SnackBar (`"Reference not included in BSB"`):
     ```dart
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
     ```
   *(Notice the missing `return` before `showModalBottomSheet` for `lex:` is now fixed!)*

3. **Harden `_VerseReferenceModalState` (`AUD-18`, `AUD-22`, `AUD-27`, `AUD-46`, `AUD-53`):**
   - Add `int _lexiconRequestId = 0;` field.
   - In `_loadVerse()` and `build()`, replace `originalWords.where((w) => w.hasEnglishChip).toList()..sort(...)` with `buildEnglishDisplayWords(originalWords)`.
   - In `_loadLexicon(OriginalWord word)`:
     ```dart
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
     ```
   - In `build()`: derive `final derived = deriveVerseDisplayLanguage(originalWords, widget.reference.bookId <= 39 ? Language.hebrew : Language.greek);` and pass `language: derived.language, languageLabel: derived.label` to `OriginalPassageCard`.
   - Replace the inline word-details `Card` (lines 367–588) with `WordDetailsCard(word: _selectedWord!, baseTextSize: baseTextSize, isLoadingLexicon: _loadingLexicon, lexiconContent: _lexiconContent, dbHelper: _db, compact: true)`.
4. **Deduplicate `_LexiconEntryModalState` (`AUD-53`):**
   - Replace the inline `MarkdownBody` (lines 722–757) with `LexiconMarkdownView(content: _content!, baseTextSize: baseTextSize, defaultLanguage: widget.language, dbHelper: _db)`.

---

### Step 10: Update `flutter_app/lib/ui/hebrew_greek/similar_verses/similar_verse_manager.dart` (`AUD-22`, `AUD-27`, `AUD-46`, `AUD-48`)

Modify **`flutter_app/lib/ui/hebrew_greek/similar_verses/similar_verse_manager.dart`**:

1. Import `dart:collection` (`LinkedHashMap`), `english_display_words.dart`, and `search_models.dart` (`BookMatch`).
2. Add constants & state fields:
   ```dart
   static const int maxCacheEntries = 200;
   static const int pageSize = 50;

   final matchingBooksNotifier = ValueNotifier<List<BookMatch>>([]);
   final selectedBookIdNotifier = ValueNotifier<int?>(null);
   final filteredTotalCountNotifier = ValueNotifier<int>(0);
   final hasMoreNotifier = ValueNotifier<bool>(false);

   /// Bounded LRU cache of in-flight and completed [Future]s.
   /// Prevents duplicate concurrent SQLite JOINs during rebuilds and bounds RAM.
   final LinkedHashMap<(int, WordSearchMode, int, bool), Future<VerseDisplayContent>>
       _inFlightCache = LinkedHashMap();

   List<Reference> _allVerses = const [];
   List<Reference> _filteredVerses = const [];
   int _visibleCount = pageSize;
   bool _isDisposed = false;
   int _initRequestId = 0;
   int _modeRequestId = 0;

   bool get hasStrongs => word.strongsNumber > 0;
   int get totalFilteredCount => _filteredVerses.length;
   bool get hasMore => _visibleCount < _filteredVerses.length;
   ```
   Expose `@visibleForTesting int get cacheLength => _inFlightCache.length;` for LRU unit tests.
3. Update `init(...)` (`AUD-22`, `AUD-27`):
   ```dart
   Future<void> init(
     OriginalWord word, {
     WordSearchMode initialMode = WordSearchMode.strongs,
     int? initialExactCount,
     int? initialStrongsCount,
   }) async {
     final initId = ++_initRequestId;
     this.word = word;
     final effectiveMode = hasStrongs ? initialMode : WordSearchMode.exactForm;
     searchModeNotifier.value = effectiveMode;
     exactCount = initialExactCount ?? 0;
     strongsCount = hasStrongs ? (initialStrongsCount ?? 0) : 0;
     countsNotifier.value = (exact: exactCount, strongs: strongsCount);
     isLoadingNotifier.value = true;

     final exactFuture = _dbHelper.getExactWordCount(word.originalId);
     final strongsFuture = hasStrongs
         ? _dbHelper.getStrongNumberCount(word.language, word.strongsNumber)
         : Future<int>.value(0);

     final counts = await Future.wait([exactFuture, strongsFuture]);
     if (_isDisposed || initId != _initRequestId) return;

     exactCount = counts[0];
     strongsCount = counts[1];
     countsNotifier.value = (exact: exactCount, strongs: strongsCount);

     await _loadVersesForMode(effectiveMode);
   }
   ```
4. Update `switchMode(...)` and `_loadVersesForMode(...)` (`AUD-22`, `AUD-27`, `AUD-48`):
   ```dart
   Future<void> switchMode(WordSearchMode mode) async {
     if (mode == WordSearchMode.strongs && !hasStrongs) return;
     if (searchModeNotifier.value == mode && !isLoadingNotifier.value) return;
     searchModeNotifier.value = mode;
     await _loadVersesForMode(mode);
   }

   Future<void> _loadVersesForMode(WordSearchMode mode) async {
     final modeId = ++_modeRequestId;
     isLoadingNotifier.value = true;

     final List<Reference> verses;
     if (mode == WordSearchMode.exactForm) {
       verses = await _dbHelper.getVersesWithExactWord(word.originalId);
     } else if (hasStrongs) {
       verses = await _dbHelper.getVersesWithStrongNumber(
         word.language,
         word.strongsNumber,
       );
     } else {
       verses = const [];
     }

     if (_isDisposed || modeId != _modeRequestId) return;

     _allVerses = verses;
     _rebuildBookMatches();
     if (selectedBookIdNotifier.value != null &&
         !matchingBooksNotifier.value
             .any((b) => b.bookId == selectedBookIdNotifier.value)) {
       selectedBookIdNotifier.value = null;
     }
     _applyFilterAndResetPagination();
     isLoadingNotifier.value = false;
   }
   ```
5. Add book filtering & incremental pagination methods (`AUD-48`):
   ```dart
   void _rebuildBookMatches() {
     final counts = <int, int>{};
     for (final ref in _allVerses) {
       counts[ref.bookId] = (counts[ref.bookId] ?? 0) + 1;
     }
     final books = counts.entries
         .map(
           (e) => BookMatch(
             bookId: e.key,
             bookName: bookIdToBookNameMap[e.key] ?? 'Book ${e.key}',
             count: e.value,
           ),
         )
         .toList()
       ..sort((a, b) => a.bookId.compareTo(b.bookId));
     matchingBooksNotifier.value = books;
   }

   void selectBook(int? bookId) {
     if (_isDisposed || selectedBookIdNotifier.value == bookId) return;
     selectedBookIdNotifier.value = bookId;
     _applyFilterAndResetPagination();
   }

   void _applyFilterAndResetPagination() {
     final bookId = selectedBookIdNotifier.value;
     _filteredVerses = bookId == null
         ? _allVerses
         : _allVerses.where((r) => r.bookId == bookId).toList();
     _visibleCount = pageSize;
     filteredTotalCountNotifier.value = _filteredVerses.length;
     _publishVisibleSlice();
   }

   void loadMore() {
     if (_isDisposed || !hasMore) return;
     _visibleCount += pageSize;
     _publishVisibleSlice();
   }

   void _publishVisibleSlice() {
     final end = _visibleCount < _filteredVerses.length
         ? _visibleCount
         : _filteredVerses.length;
     similarVersesNotifier.value = _filteredVerses.sublist(0, end);
     hasMoreNotifier.value = end < _filteredVerses.length;
   }
   ```
6. **Bounded LRU in-flight `Future` cache in `getVerseContent(...)` (`AUD-48`):**
   ```dart
   Future<VerseDisplayContent> getVerseContent(
     Reference reference,
     Color highlightColor, {
     bool forceRefresh = false,
   }) {
     final mode = searchModeNotifier.value;
     final key = (
       reference.packedVerse,
       mode,
       highlightColor.toARGB32(),
       _dbHelper.useBritishSpelling,
     );
     if (!forceRefresh) {
       final existing = _inFlightCache.remove(key);
       if (existing != null) {
         // LRU touch: move to most-recently-used tail.
         _inFlightCache[key] = existing;
         return existing;
       }
     } else {
       _inFlightCache.remove(key);
     }

     final future = _fetchVerseContent(reference, mode, highlightColor);
     _inFlightCache[key] = future;
     while (_inFlightCache.length > maxCacheEntries) {
       _inFlightCache.remove(_inFlightCache.keys.first);
     }

     // Evict failed futures so retries do not stick on a cached error.
     future.catchError((Object _) {
       if (identical(_inFlightCache[key], future)) {
         _inFlightCache.remove(key);
       }
       return const VerseDisplayContent(
         english: TextSpan(),
         original: TextSpan(),
       );
     });

     return future;
   }

   Future<VerseDisplayContent> _fetchVerseContent(
     Reference reference,
     WordSearchMode mode,
     Color highlightColor,
   ) async {
     final data = await _dbHelper.getOriginalLanguageData(reference);
     return VerseDisplayContent(
       english: _formatEnglish(data, mode, highlightColor),
       original: _formatOriginal(data, mode, highlightColor),
     );
   }
   ```
   *(Important: pass captured `mode` into `_formatEnglish`/`_formatOriginal` so switching modes mid-fetch cannot format a verse using the wrong mode!)*
7. **O(W) `_formatEnglish` + `buildEnglishDisplayWords` (`AUD-46`, `AUD-48`):**
   ```dart
   TextSpan _formatEnglish(
     List<VerseElement> data,
     WordSearchMode mode,
     Color highlightColor,
   ) {
     final spans = <TextSpan>[];
     final isExact = mode == WordSearchMode.exactForm;
     final allOriginalWords = data.whereType<OriginalWord>().toList();
     final wordById = <int, OriginalWord>{
       for (final w in allOriginalWords) w.id: w,
     };
     final englishWords = buildEnglishDisplayWords(allOriginalWords);

     for (int i = 0; i < englishWords.length; i++) {
       final element = englishWords[i];
       final bool isMatch;
       if (isExact) {
         isMatch =
             element.originalId == word.originalId ||
             element.clusterWordIds.any(
               (cid) => wordById[cid]?.originalId == word.originalId,
             );
       } else {
         isMatch =
             hasStrongs &&
             (element.strongsNumber == word.strongsNumber ||
                 element.clusterWordIds.any(
                   (cid) => wordById[cid]?.strongsNumber == word.strongsNumber,
                 ));
       }

       final color = isMatch ? highlightColor : null;
       final bold = isMatch ? FontWeight.bold : null;
       final punct = element.punctuation ?? '';
       final hasTrailingSpace =
           punct.endsWith(' ') || (i == englishWords.length - 1);
       final trailingSpace = hasTrailingSpace ? '' : ' ';

       spans.add(
         TextSpan(
           text: '${element.englishGloss}$punct$trailingSpace',
           style: TextStyle(color: color, fontWeight: bold),
         ),
       );
     }
     return TextSpan(children: spans);
   }
   ```
8. Update `dispose()`:
   ```dart
   void dispose() {
     _isDisposed = true;
     _inFlightCache.clear();
     similarVersesNotifier.dispose();
     searchModeNotifier.dispose();
     isLoadingNotifier.dispose();
     countsNotifier.dispose();
     matchingBooksNotifier.dispose();
     selectedBookIdNotifier.dispose();
     filteredTotalCountNotifier.dispose();
     hasMoreNotifier.dispose();
   }
   ```

---

### Step 11: Update `flutter_app/lib/ui/hebrew_greek/similar_verses/similar_verses_page.dart` (`AUD-22`, `AUD-48`)

Modify **`flutter_app/lib/ui/hebrew_greek/similar_verses/similar_verses_page.dart`**:

1. Add `late final ScrollController _scrollController;` and `late final ScrollController _bookScrollController;` in `_SimilarVersesPageState`:
   - In `initState()`: attach `_scrollController.addListener(_onScroll)` where `_onScroll()` calls `manager.loadMore()` whenever `_scrollController.hasClients && _scrollController.position.extentAfter < 300 && manager.hasMore`.
   - Dispose both controllers in `dispose()`.
2. **Untagged `strongs <= 0` Mode Header (`AUD-22`):**
   - When `widget.word.strongsNumber > 0`: render the existing two-segment `SegmentedButton<WordSearchMode>` (`Exact Form (${counts.exact})` and `Lexical Form (${counts.strongs})`), resetting `_scrollController` to `0.0` when `onSelectionChanged` switches modes.
   - When `widget.word.strongsNumber <= 0`: hide the Lexical Form segment and render a clean centered label `Text('Exact Form (${counts.exact})', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600))`.
3. **Horizontal Book-Filter Chips (`AUD-48` — matching `SearchPage._buildScopeFilterBar`):**
   - Below the mode selector, render a `_buildBookFilterBar(theme)` listening to `manager.matchingBooksNotifier` and `manager.selectedBookIdNotifier`:
     - When `matchingBooks.length <= 1`, return `const SizedBox.shrink()`.
     - Otherwise render a horizontal `SingleChildScrollView(controller: _bookScrollController, scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 4.0), ...)` containing:
       - `ChoiceChip(label: Text('All ($totalCount)'), selected: selectedBookId == null, onSelected: (_) { manager.selectBook(null); _scrollToTop(); })`
       - For each `match` in `matchingBooks`: `ChoiceChip(label: Text('${match.bookName} (${match.count})'), selected: selectedBookId == match.bookId, onSelected: (selected) { manager.selectBook(selected ? match.bookId : null); _scrollToTop(); })`
4. **Hoist `useBritishSpellingNotifier`, Add Pagination Footer & Inline Error State (`AUD-48`):**
   - Wrap the `ListView.builder` (NOT each individual row) with `ValueListenableBuilder<bool>(valueListenable: getIt<AppState>().useBritishSpellingNotifier, ...)` when `AppState` is registered.
   - Listen to `manager.hasMoreNotifier` and `manager.filteredTotalCountNotifier`:
     - `itemCount: verseList.length + (hasMore ? 1 : 0)`
     - When `index == verseList.length` (footer): render a centered `Padding` with `TextButton(onPressed: manager.loadMore, child: Text('Load more (${verseList.length} of $totalFiltered)'))`.
   - In `_buildVerseTile`:
     - Handle `snapshot.hasError`:
       ```dart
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
       ```
     - While loading (`!snapshot.hasData`), keep `const SizedBox(height: 80)` placeholder.
     - On `onTap`: pass `initialStrongs: widget.word.strongsNumber > 0 ? widget.word.strongsNumber : null` so untagged tokens never pass `-1` into `VerseReferenceModal`.

---

## 5. Automated Test Plan (`AUD-55` Interlinear)

### 5.1 Update Existing Tests (`flutter_app/test/hebrew_greek_test.dart`)
- Update line 859 (`'Abbott-Smith Lexicon'` → `'Abbott-Smith Greek Lexicon'`) to reflect unified `WordDetailsCard` attribution.
- Add unit tests for:
  1. **`buildEnglishDisplayWords` (`AUD-46`):**
     - Carries `.` from skipped `-` token onto preceding displayed word (`above` + `-` `.` → `above.`).
     - Carries punctuation across multiple consecutive skipped tokens (Gen 1:11: `according to its kind` + 3 skipped `-` + `-` `.` → `according to its kind.`).
     - Handles leading skipped token with punctuation gracefully (no crash).
     - Preserves `id` and `clusterWordIds` on modified words.
  2. **`resolveReferenceString` & `showReferenceModal` (`AUD-21` UI):**
     - `'1Cor.1.19-1Cor.1.20'` → `Reference(bookId: 46, chapter: 1, verse: 19, endVerse: 20)`
     - `'Matt.26.26-28'` → `Reference(bookId: 40, chapter: 26, verse: 26, endVerse: 28)`
     - `'1Cor.10:2'` → `Reference(bookId: 46, chapter: 10, verse: 2)`
     - `'LXX:Ps.30.4'` → `Reference(bookId: 19, chapter: 30, verse: 4)`
     - `'Mark14.39'` → `Reference(bookId: 41, chapter: 14, verse: 39)`
     - `'1Cor15.29'` → `Reference(bookId: 46, chapter: 15, verse: 29)`
     - `'Emph.3.16'` → `Reference(bookId: 49, chapter: 3, verse: 16)`
     - `'Gen.16'` → `Reference(bookId: 1, chapter: 16, verse: 1)`
     - `'Sir.42.14'`, `'2Macc.7.20'`, `'67014005'` → `null`
     - Widget test: tapping an unresolvable `ref:Sir.42.14` link in `showReferenceModal` shows SnackBar `'Reference not included in BSB'`.
     - Widget test: `showReferenceModal(href: 'lex:...')` returns a `Future` that completes when the `LexiconEntryModal` bottom sheet is dismissed.
  3. **`strongs == -1` Guard (`AUD-22`):**
     - `VersePageManager.selectWord` with `strongsNumber: -1` makes **0** calls to `getLexiconContent` / `getStrongNumberCount`, sets `lexiconContent == null`, `strongsCount == 0`.
     - `SimilarVerseManager.init` with `strongsNumber: -1` forces `WordSearchMode.exactForm`, ignores `switchMode(WordSearchMode.strongs)`, and makes **0** Strong's DB calls.
     - `SimilarVersesPage` widget test with `strongsNumber: -1` hides `'Lexical Form'` and displays `'Exact Form (...)'`.
  4. **`Completer`-Based Async Race & Post-Dispose Tests (`AUD-27`):**
     - `VersePageManager`: start `selectWord(wordA)` (slow `Completer`) then `selectWord(wordB)` (fast `Completer`); complete `wordB`, then complete `wordA` → state remains `wordB` (never overwritten by stale `wordA`).
     - `VersePageManager`: start `requestVerseContent` / `selectWord`, call `dispose()`, then complete `Completer` → zero exceptions (`FlutterError` / disposed `ChangeNotifier`).
     - `SimilarVerseManager`: start `switchMode(strongs)` (slow `Completer`) then `switchMode(exactForm)` (fast `Completer`); complete `exactForm` then `strongs` → `similarVersesNotifier` retains `exactForm` results.
     - `SimilarVerseManager`: call `dispose()` while `init()` / `switchMode()` is pending, then complete → zero exceptions.
     - `HebrewGreekManager`: call `dispose()` while `init()` is pending and after `updateTitle()` schedules a post-frame callback → pump frame + complete `Completer` → zero exceptions.
     - `VerseReferenceModal`: tap `wordA` (slow lexicon `Completer`), tap `wordB` (fast lexicon `Completer`); complete `wordB` then `wordA` → modal shows `wordB`'s lexicon.
  5. **`SimilarVerseManager` LRU In-Flight Cache, Book Filter & Pagination Tests (`AUD-48`):**
     - Calling `getVerseContent(ref, color)` twice synchronously before the first `Completer` resolves invokes `getOriginalLanguageData` **once** (in-flight coalescing) and returns the same `Future`.
     - Calling `getVerseContent` for 220 distinct verses caps `cacheLength <= 200` (LRU eviction).
     - Error in `getOriginalLanguageData` evicts the failed key and renders `'Could not load verse.'` + `'Retry'` button in `SimilarVersesPage`; tapping `'Retry'` reloads successfully.
     - Widget test with 120 references spanning 3 books (e.g. Genesis 60, Exodus 40, Psalms 20):
       - Initially renders 50 items + `'Load more (50 of 120)'` footer.
       - Horizontal book chips display `'All (120)'`, `'Genesis (60)'`, `'Exodus (40)'`, `'Psalms (20)'`.
       - Tapping `'Exodus (40)'` filters list to 40 Exodus verses and hides `'Load more'`.
       - Tapping `'All (120)'` restores 50-item first page; tapping `'Load more'` advances to 100 items.
  6. **`WordDetailsCard` Consistency Widget Tests (`AUD-53`):**
     - Both `HebrewGreekScreen` and `VerseReferenceModal` render `partOfSpeech`, Strong's chip (`G...` / `H...`), `SelectableText` headword, `'Abbott-Smith Greek Lexicon'` / `'Brown-Driver-Briggs Lexicon'`, and `LexiconMarkdownView` with matching `listBullet.fontSize == FontScale.lexiconBody(baseTextSize)`.

### 5.2 Add Real-DB Integration Tests (`flutter_app/test/real_db_interlinear_integration_test.dart`)
Create **`flutter_app/test/real_db_interlinear_integration_test.dart`** using `sqflite_common_ffi` opening `assets/database/database.db` read-only (mirroring `real_db_usfm_integration_test.dart`):
1. **Mixed Hebrew/Aramaic (`AUD-18`):**
   - Load Daniel 2:4 (`27002004`) via `VersePageManager(Language.aramaic)`:
     - Assert `displayLanguageLabel == 'Hebrew & Aramaic'`.
     - Select Hebrew word `וַֽיְדַבְּר֧וּ` (`H1696`, `word.language == Language.hebrew`) → assert `lexiconContent != null` and `strongsCount > 1000` (Hebrew `דָּבַר`, NOT 0!).
     - Select Aramaic word `מַלְכָּא֙` (`H4430`, `word.language == Language.aramaic`) → assert `lexiconContent != null` and `strongsCount > 100`.
   - Load Ezra 4:7 (`15004007`) and Ezra 4:8 (`15004008`) via `VersePageManager(Language.hebrew)`:
     - Assert Ezra 4:7 `displayLanguage == Language.hebrew` and Ezra 4:8 `displayLanguage == Language.aramaic`; selecting `רְח֣וּם` (`H7348`, Aramaic) in Ezra 4:8 returns non-null lexicon & `strongsCount > 0`.
2. **Gen 1:7 & Gen 1:11 Punctuation Preservation (`AUD-46`):**
   - Load Genesis 1:7 (`1001007`) and Genesis 1:11 (`1001011`) via `VersePageManager(Language.hebrew)`:
     - Join `englishWords.map((w) => '${w.englishGloss}${w.punctuation ?? ''}').join(' ')`:
     - Gen 1:7 contains `'above. And it was so.'` (NOT `'above And it was so.'`).
     - Gen 1:11 contains `'according to its kind. And it was so.'` (NOT `'according to its kind And it was so.'`).
3. **`strongs == -1` Real Token (`AUD-22`):**
   - Locate Gen 1:11 token `ב֖וֹ` (`strongsNumber == -1`) → selecting it in `VersePageManager` yields `lexiconContent == null`, `strongsCount == 0`, and `exactCount > 0`.
4. **Matt 3:11 Recovered POS (`AUD-16` end-to-end):**
   - Load Matt 3:11 (`40003011`) → assert `ὑμᾶς` is present (not dropped) and has `partOfSpeech == 'PPro-A2P'`.
5. **Real `lex:` & OSIS `ref:` Resolution (`AUD-20`, `AUD-21`):**
   - Verify `getLexiconContentByLemma(Language.hebrew, 'אֵל')` returns `אֵל` (not `אֲבִיאֵל`), unpointed `getLexiconContentByLemma(Language.hebrew, 'אל')` resolves, and Aramaic `getLexiconContentByLemma(Language.aramaic, 'אלה')` resolves.

---

## 6. Verification & Acceptance Checklist

Run every command below and confirm all pass with zero warnings/errors:

```bash
# 1. Static analysis across both packages
cd flutter_app && flutter analyze
cd database_builder && dart analyze

# 2. Targeted interlinear & real-DB tests
cd flutter_app && flutter test test/hebrew_greek_test.dart test/real_db_interlinear_integration_test.dart test/real_db_usfm_integration_test.dart

# 3. Full test suites across both packages
cd flutter_app && flutter test
cd database_builder && dart test
```

### Final Acceptance Criteria
- [ ] Dan 2:4 displays `'Hebrew & Aramaic'` and resolves lexicons + occurrence counts for both Hebrew and Aramaic words; Ezra 4:7/4:8 & Jer 10:11 resolve accurately regardless of chapter-level language
- [ ] `strongs == -1` tokens never query Strong's lexicon/counts and hide `'Lexical Form'` on `SimilarVersesPage`
- [ ] `resolveReferenceString` parses OSIS ranges, colons, `LXX:`, 2-part glued forms, and chapter-only refs; `showReferenceModal` returns the `lex:` modal Future, uses `Uri.tryParse`, and shows `"Reference not included in BSB"` SnackBar on unresolvable `ref:` links
- [ ] Gen 1:7 (`above.`) and Gen 1:11 (`according to its kind.`) preserve skipped-token punctuation across `HebrewGreekScreen`, `VerseReferenceModal`, and `SimilarVersesPage`
- [ ] Zero post-dispose exceptions or stale-request overwrites under `Completer` race tests across `VersePageManager`, `SimilarVerseManager`, `HebrewGreekManager`, and `VerseReferenceModal`
- [ ] `HebrewGreekScreen`, `VerseReferenceModal`, and `LexiconEntryModal` all use shared `WordDetailsCard` and `LexiconMarkdownView`
- [ ] `SimilarVersesPage` supports horizontal book-filter chips (when >1 book), 50-item incremental pagination, bounded 200-entry LRU in-flight cache, O(W) English highlighting, and retryable inline error tiles
- [ ] Dead `showEnglishNotifier`/`showInterlinearEnglish`/`toggleShowInterlinearEnglish`, per-build `ValueNotifier` allocations, and per-call regexes in `getOriginalLanguageData` are removed
- [ ] `flutter analyze`, `flutter test`, `dart analyze`, and `dart test` all pass 100%
