# BSB App Integration for Interactive Bible Maps — Design Document

> **Repository:** `ethnosdev/bsb` (`database_builder/` + `flutter_app/`, CC0 1.0 Public Domain)  
> **Status:** Implementation Design Specification  
> **Upstream Dependencies:**
> - `bible-maps` v2 (`dist/bundles/*.bundle.json`, `dist/manifest.json`, `i18n/en.json`, `themes/app-{light,dark}.json`, `data/scripture/verse-places.json`)
> - `flutter_bible_maps` v2 (`BibleMapWidget`, `BibleMapController`, `BibleMapBundle`, `BibleMapTarget`)
> - `scripture` `0.20.0` (`ScriptureSpan`, `TapConflict`, `onSpanTapped`, `onTapConflict`)

---

## 1. Scope & Product Behavior

1. **Always On (No Settings Toggle):** Faint solid underlines in `Theme.of(context).colorScheme.primary` (very low opacity `~0.28`, `thickness: 1.0`) are always active in the main chapter reader (`ChapterText`). No `UserSettings`, `AppState`, or `SettingsPage` toggle is added.
2. **Verse Body Text Only:** Underlines appear on biblical verse text (`format.isBiblicalText && verse > 0`) in `ChapterText`—never on section headings (`s1`, `s2`), footnotes, or playlist/footnote-detail popups (`UsfmWidget.spans` defaults to `const []`).
3. **100% Offline & Tiny Footprint:** Bundle `bible-maps` English app assets (`manifest.json`, 7 `.bundle.json` files, `i18n/en.json`, `themes/app-light.json`, `themes/app-dark.json` — **~476 KB uncompressed / ~130 KB compressed**) directly inside `flutter_app/assets/maps/`.
4. **Full-Screen Minimal Map Modal:** Tapping a supported location opens a full-screen modal matched to the app's Light/Dark theme (`app-light` / `app-dark`), hiding the redundant canvas title (`showTitle: false`) while showing the place name + preset-resolved map title in the header bar, an optional zoom-reset button, and a Close button. The map opens briefly at overview, smoothly zooms into the target feature with its passage-appropriate `layerPreset` (e.g., `journey_1` vs. `no_routes`) and dynamically filtered legend, and plays a brief animated highlight (~1.8 s) that fades cleanly.
5. **Tap Conflicts:** Plain underlined location taps open the map directly (bypassing distraction-free mode toggle). If the tapped word also has a footnote and/or user note, `AnnotationDisambiguationSheet` displays **"View on Map"** alongside the conflicting item(s).
6. **Whole-Bible Verification Gate:** Automated tests in both `database_builder` and `flutter_app/test/` verify that **every** `map_id`, `feature_id`, `layer_preset`, variant override, and `BBCCCVVVWWW` word span across all 66 books / 1,189 chapters resolves cleanly against the bundled map assets.

---

## 2. `database_builder` Changes

### 2.1 New SQLite Tables (`database_builder/lib/src/schema.dart`)

Bump `Schema.databaseVersion` from `41` → `42` (which triggers `DatabaseHelper`'s existing atomic asset replacement on app upgrade) and add:

```sql
CREATE TABLE IF NOT EXISTS map_targets (
  _id INTEGER PRIMARY KEY,
  map_id TEXT NOT NULL,          -- e.g. 'pauls-journeys'
  feature_id TEXT NOT NULL,      -- e.g. 'pisidian_antioch', 'sea_of_galilee', 'judea'
  layer_preset TEXT NOT NULL,    -- e.g. 'journey_1', 'no_routes', 'default'
  variant_group TEXT,            -- e.g. 'emmaus' (nullable)
  variant_value TEXT,            -- e.g. 'nicopolis' (nullable)
  UNIQUE (map_id, feature_id, layer_preset)
);

CREATE TABLE IF NOT EXISTS map_links (
  book_chapter INTEGER NOT NULL, -- BBCCC (e.g. 44013 for Acts 13)
  start_word_id INTEGER NOT NULL,-- BBCCCVVVWWW (inclusive)
  end_word_id INTEGER NOT NULL,  -- BBCCCVVVWWW (inclusive, >= start_word_id)
  target_id INTEGER NOT NULL REFERENCES map_targets(_id),
  PRIMARY KEY (book_chapter, start_word_id)
) WITHOUT ROWID;
```

### 2.2 BSB USFM Word-Span Aligner (`database_builder/lib/src/map_links_table.dart`)

1. **Inputs:**
   - Synced `bible-maps` artifacts (copied into `flutter_app/assets/maps/` + `database_builder/maps_data/verse-places.json` via a sync helper script `database_builder/tool/sync_bible_maps.dart --from-dir <path-to-bible-maps>`).
   - Unstripped `bible` table rows already built in `createBsbTable`.
   - `interlinear` + `english` tables (for exact multi-word phrase verification when a verse mentions the same place twice or contains compound phrases).
2. **Alignment Algorithm per Verse (`BBCCCVVV`):**
   - Tokenize the verse's unstripped `bible` lines with `UsfmParser.getWords(line, currentWordOffset)` from `package:scripture/usfm_core.dart` (identical to `ChapterText`, guaranteeing 1:1 `BBCCCVVVWWW` IDs—and verified 100% invariant under `BsbTextLocalizer` British English mode, including `Ezek 39:11`).
   - Filter `verse-places.json` entries to supported Phase-1 entries (`phase1 == true`, configurable via CLI flag `--include-all-supported` for later phases).
   - Match each verse entry's `surfaceHints` (longest-match first, case-preserving, stripping leading/trailing punctuation and possessive `'s`/`’s` during comparison) against the tokenized words of that verse to produce `(startWordId, endWordId)`.
   - Guard against overlapping spans: if two candidate spans overlap on any word ID, keep the longer/more specific span (e.g., *"Sea of Galilee"* wins over *"Galilee"*; *"Caesarea Philippi"* wins over *"Caesarea"*; *"Bethany beyond the Jordan"* wins over *"Bethany"* and *"Jordan"*).
   - Log a hard build warning/error if any `phase1: true` verse entry fails to align to words in BSB USFM so alignment bugs are caught immediately!
3. **Wire into `createDatabase()` (`database_builder/lib/src/create_database.dart`):**
   - Call `await createMapLinksTable(dbHelper)` after `createInterlinearTable(...)`.
4. **Extend `verifyBuildIntegrity()` (`database_builder/lib/src/database_helper.dart`):**
   - Assert `map_targets` and `map_links` are non-empty.
   - Verify every `map_links.target_id` exists in `map_targets` and `start_word_id <= end_word_id`.
   - Verify every `map_targets.(map_id, feature_id, layer_preset, variant_group, variant_value)` exists in the synced `manifest.json` + `.bundle.json` files!

---

## 3. `flutter_app` Changes

### 3.1 Dependencies & Bundled Assets (`flutter_app/pubspec.yaml`)

- Upgrade `scripture` dependency to `^0.20.0` (or local path `../../scripture` during active multi-repo development before publishing).
- Add `bible_maps` dependency (local path `../../public_domain/flutter_bible_maps` during pre-1.0 development, or git ref).
- Register assets:
  ```yaml
  assets:
    - assets/maps/manifest.json
    - assets/maps/bundles/
    - assets/maps/i18n/en.json
    - assets/maps/themes/app-light.json
    - assets/maps/themes/app-dark.json
  ```

### 3.2 Data Models & Database Query (`flutter_app/lib/infrastructure/`)

1. **`MapLink` model (`flutter_app/lib/infrastructure/map_link.dart`):**
   ```dart
   class MapLink {
     const MapLink({
       required this.startWordId,
       required this.endWordId,
       required this.mapId,
       required this.featureId,
       required this.layerPreset,
       this.variantGroup,
       this.variantValue,
     });

     final int startWordId;
     final int endWordId;
     final String mapId;
     final String featureId;
     final String layerPreset;
     final String? variantGroup;
     final String? variantValue;

     String get spanId => '$startWordId:$endWordId';
     Map<String, String>? get variantOverride =>
         variantGroup != null && variantValue != null
             ? {variantGroup!: variantValue!}
             : null;
   }
   ```
2. **`DatabaseHelper.getChapterMapLinks(int bookId, int chapter)` (`flutter_app/lib/infrastructure/database.dart`):**
   - Single clustered-PK query (`WHERE ml.book_chapter = ? ORDER BY ml.start_word_id ASC`) joining `map_links` and `map_targets` (`< 0.2 ms`).
3. **`BibleMapRepository` (`flutter_app/lib/infrastructure/bible_map_repository.dart`, registered as lazy singleton in `service_locator.dart`):**
   - Lazily loads & caches `BibleMapTranslations` (`en.json`), `BibleMapTheme` (`app-light.json`, `app-dark.json`), and `Map<String, BibleMapBundle>` by `mapId` from `rootBundle`.

### 3.3 Reader Integration (`ChapterManager` + `ChapterText`)

1. **`ChapterManager` (`flutter_app/lib/ui/text/chapter/chapter_manager.dart`):**
   - Add `final List<MapLink> mapLinks;` (default `const []`) to `ChapterContent`.
   - Fetch `_dbHelper.getChapterMapLinks(bookId, chapter)` concurrently inside `requestText()`'s existing `Future.wait([...])`.
2. **`ChapterText` (`flutter_app/lib/ui/text/chapter/chapter_text.dart`):**
   - Build `List<ScriptureSpan>` from `content.mapLinks` (always on):
     ```dart
     final primaryColor = Theme.of(context).colorScheme.primary;
     final mapSpans = [
       for (final link in mapLinks)
         ScriptureSpan(
           id: link.spanId,
           startWordId: link.startWordId,
           endWordId: link.endWordId,
           underlineStyle: SpanUnderlineStyle.solid,
           color: primaryColor,
           opacity: 0.28,
           thickness: 1.0,
           trimPunctuation: true,
         ),
     ];
     ```
   - Pass `spans: mapSpans`, `onSpanTapped: _onMapSpanTapped`, and `onTapConflict: _onTapConflict` to `UsfmWidget` (migrating from `0.19.0`'s `onAmbiguousTapped`).
   - `_onMapSpanTapped(ScriptureSpan span)` resolves the `MapLink` by `span.id` and pushes `BibleMapModalPage`.
   - `_onTapConflict(TapConflict conflict)` resolves any present subset of `{note, footnote, mapLink}` and opens `AnnotationDisambiguationSheet`.

### 3.4 Generalized `AnnotationDisambiguationSheet` (`flutter_app/lib/ui/text/annotation_disambiguation_sheet.dart`)

Refactor `AnnotationDisambiguationSheet` to accept optional callbacks/previews for each of the 3 item types (rendering only the tiles that are non-null):
- **My Note** (`Icons.sticky_note_2_outlined`)
- **Translation Footnote** (`Icons.info_outline`)
- **View on Map** (`Icons.map_outlined`, subtitle: resolved place name + map context, e.g. *"Jerusalem — View on Bible map"*)

### 3.5 Full-Screen Minimal Map Modal (`flutter_app/lib/ui/maps/bible_map_modal_page.dart`)

- Opened via `Navigator.of(context).push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => BibleMapModalPage(link: link)))`.
- **Theme Matching:** Select `app-dark` when `Theme.of(context).brightness == Brightness.dark`, else `app-light` (covers all 7 theme presets + custom light/dark themes). Set `Scaffold.backgroundColor = mapTheme.background`.
- **Header Chrome:**
  - `AppBar` with subtle transparent/tinted background matching `mapTheme.background`:
    - **Title:** Resolved place name from `BibleMapTranslations` (e.g., `Capernaum`, or `Emmaus (?)` if `target.confidence.isUncertain`, with optional subtle caption *"Uncertain location"*).
    - **Subtitle:** `bundle.resolvedTitle(translations, presetId: link.layerPreset)` (e.g., *"Paul's First Missionary Journey"* or *"The Eastern Mediterranean (New Testament)"*).
    - **Actions:**
      - `ListenableBuilder(listenable: _controller, ...)` showing a **Zoom Reset** `IconButton(icon: Icon(Icons.zoom_out_map), tooltip: 'Reset zoom', onPressed: _controller.resetView)` whenever `_controller.isTransformed` is `true`.
      - **Close** button (`leading` or `action` `IconButton(icon: Icon(Icons.close), ...)`).
- **Body:**
  ```dart
  BibleMapWidget(
    bundle: bundle,
    translations: translations,
    theme: mapTheme,
    controller: _controller,
    presetId: link.layerPreset,
    variants: effectiveVariants, // merges preset variants + link.variantOverride
    showUncertain: true,
    showFurniture: true,
    showTitle: false, // header bar already shows place + preset title
    initialFocusTargetId: link.featureId,
    onPlaceTap: null, // minimal distraction: highlight only the tapped location
  )
  ```

---

## 4. Whole-Bible Map & Location Integrity Test (`flutter_app/test/bible_maps_integrity_test.dart`)

Mandatory test suite running against the real prebuilt `flutter_app/assets/database/database.db` and `flutter_app/assets/maps/` assets:

1. **All `map_targets` Valid Against Bundled Assets:**
   - Load `assets/maps/manifest.json` and parse every listed `assets/maps/bundles/<mapId>.bundle.json` with `BibleMapBundle.fromJsonString`.
   - Load `assets/maps/i18n/en.json` and both `app-light.json` & `app-dark.json`.
   - Query every row in `SELECT _id, map_id, feature_id, layer_preset, variant_group, variant_value FROM map_targets`.
   - Assert for **every single row**:
     - `map_id` exists in `manifest.json` and loaded bundles.
     - `feature_id` exists in `bundle.targets`.
     - `layer_preset` exists in `bundle.layerPresets` (and its `titleKey`, if set, resolves in `en.json`).
     - If `variant_group != null`, `bundle.variants[variant_group]` exists and contains `variant_value`.
     - Applying the preset + `variantOverride` + `showUncertain: true` makes `feature_id` visible (its layer is in `effectiveVisibleLayers` and its variant matches).
2. **All `map_links` Valid Across All 66 Books / 1,189 Chapters:**
   - Query every row in `map_links` grouped by `book_chapter`.
   - Assert `target_id` exists in `map_targets` and `start_word_id <= end_word_id`.
   - Assert no two spans in the same chapter overlap (`prev.end_word_id < curr.start_word_id`).
   - Parse every chapter containing links using `UsfmParser.parse(lines, showHeadings: false)` and assert **both** `start_word_id` and `end_word_id` exist as real biblical word IDs in that chapter!

---

## 5. Verification Gates

```sh
# 1. Build & validate database_builder
cd database_builder && dart test && dart run bin/main.dart --sync-asset

# 2. Analyze & test flutter_app (including whole-Bible integrity test!)
cd ../flutter_app && flutter pub get && flutter analyze && flutter test
```
