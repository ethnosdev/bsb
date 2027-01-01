# Interactive Bible Maps — Multi-Repo Orchestration Plan

> **Owner:** Orchestrator Agent  
> **Scope:** Coordinated v2 implementation across 4 repositories (`bible-maps`, `flutter_bible_maps`, `scripture`, `bsb`)  
> **Provenance:** Strictly 100% CC0 1.0 Public Domain across all 4 repositories  
> **Compatibility Policy:** Clean breaking v2 allowed in `bible-maps` and `flutter_bible_maps`; clean minor breaking `0.20.0` allowed in `scripture`.

---

## 1. Repository Map & Per-Repo Design Documents

Each subagent owns **strictly one repository** and implements its standalone design document:

| Repo | Absolute Path | Standalone Design Document | Subagent Role |
| --- | --- | --- | --- |
| **`bible-maps`** | `/Users/suragch/Dev/ethnosdev/public_domain/bible-maps` | `docs/V2_ATLAS_AND_SCRIPTURE_INDEX_DESIGN.md` | **Atlas & Scripture Data Engineer** |
| **`flutter_bible_maps`** | `/Users/suragch/Dev/ethnosdev/public_domain/flutter_bible_maps` | `docs/V2_RENDERER_AND_CONTROLLER_DESIGN.md` | **Flutter Map Renderer Engineer** |
| **`scripture`** | `/Users/suragch/Dev/ethnosdev/scripture` | `docs/SCRIPTURE_SPANS_0_20_DESIGN.md` | **Scripture Layout Engineer** |
| **`bsb`** | `/Users/suragch/Dev/ethnosdev/bsb` | `docs/designs/bible_maps_app_integration_design.md` | **BSB App & DB Engineer** |

*(Original research background is preserved in [bible_maps_feature_report.md](bible_maps_feature_report.md).)*

---

## 2. Dependency Graph & Parallel Execution Waves

```mermaid
flowchart TD
  W1A["Wave 1A: bible-maps Subagent<br/>v2 unified IDs, targets, layerPresets, detail_places,<br/>lockstep render/web/audit updates, manifest.json,<br/>CC0 full-Bible scan -> places-catalog + verse-places"]
  W1B["Wave 1B: scripture Subagent<br/>0.20.0 ScriptureSpan faint solid primary underline,<br/>RenderWord metrics, RenderParagraph runs,<br/>unified TapConflict router"]
  W2["Wave 2: flutter_bible_maps Subagent<br/>Sync v2 bundles, v2 models, BibleMapController,<br/>camera math, dynamic legend, LOD + label culling,<br/>animated multi-kind highlight overlay"]
  W3["Wave 3: bsb Subagent<br/>Sync v2 assets + verse-places.json, database_builder<br/>map_targets/map_links (v42), ChapterManager/Text,<br/>AnnotationDisambiguationSheet, BibleMapModalPage,<br/>Whole-Bible Integrity Test"]
  W4["Wave 4: Orchestrator E2E Verification<br/>Cross-repo contract check, full test suites,<br/>visual/device sanity check"]

  W1A --> W2
  W1A --> W3
  W1B --> W3
  W2 --> W3
  W3 --> W4
```

### Wave Execution Order

- **Wave 1 (Parallel — zero cross-dependencies):**
  - **Subagent 1 (`bible-maps`):**
    1. Implement v2 unified feature IDs, `targets`, `layerPresets` (with localized `titleKey`s in `en`, `es`, `he`, `ar`), tier-4 `detail_places` support, dynamic legend filtering & `showTitle` in `render.ts`, `dist/manifest.json` (`featureIndex`), and lockstep updates to `validate.ts`, `web-demo/`, `audit-tool/`, and `docs/BUNDLE_FORMAT.md`.
    2. Build and run `scripts/extract-scripture-places.ts --bsb-db /Users/suragch/Dev/ethnosdev/bsb/flutter_app/assets/database/database.db` to generate:
       - `data/scripture/places-catalog.json` (100% of biblical places classified into `supported` / `known_unsupported` / `unknown` — strictly CC0)
       - `data/scripture/disambiguation-overrides.json`
       - `data/scripture/verse-places.json` (with curated `phase1: true` starter subset + deterministic `mapId`, `featureId`, `layerPreset`, `variantOverride`)
       - `data/scripture/known-unsupported-places.json`, `docs/KNOWN_UNSUPPORTED_PLACES.md`, and `docs/FUTURE_MAPS_ROADMAP.md`
    3. Gate: `npm run typecheck && npm run build && npm run validate && npm test && npm run build:web`.
  - **Subagent 2 (`scripture`):**
    1. Implement `ScriptureSpan` (`SpanUnderlineStyle.solid`, `opacity: 0.28`, `thickness: 1.0`, `trimPunctuation: true`), `RenderWord.getUnderlineMetrics`, `RenderParagraph` continuous multi-word underline painting, and clean `0.20.0` `TapConflict` / `onSpanTapped` / `onTapConflict` unified tap router.
    2. Gate: `flutter pub get && flutter analyze && flutter test`.

- **Wave 2 (Starts as soon as `bible-maps` finishes Wave 1A):**
  - **Subagent 3 (`flutter_bible_maps`):**
    1. Run `dart run tool/sync_maps.dart --from-dir ../bible-maps` (after updating `sync_maps.dart` to preserve `schemaVersion: 2` `manifest.json`).
    2. Implement v2 models, `BibleMapController`, `camera_math.dart`, dynamic legend filtering, `showTitle: false`, zoom-tiered LOD (`minZoom`) + runtime priority label-collision culling up to `16×`, and `_HighlightOverlayPainter`.
    3. Update `example/lib/main.dart` and add full unit + widget test suites.
    4. Gate: `flutter pub get && flutter analyze && flutter test`.

- **Wave 3 (Starts once Waves 1A, 1B, and 2 are green):**
  - **Subagent 4 (`bsb`):**
    1. Sync `bible-maps` v2 assets into `flutter_app/assets/maps/` and `verse-places.json` into `database_builder/maps_data/`.
    2. Point `flutter_app/pubspec.yaml` & `database_builder/pubspec.yaml` at the updated `scripture` (`0.20.0`) and `bible_maps` (v2).
    3. Implement `map_targets` & `map_links` tables in `database_builder` (bump `Schema.databaseVersion` `41` → `42`), run `dart run bin/main.dart --sync-asset`.
    4. Implement `MapLink`, `BibleMapRepository`, `ChapterManager`/`ChapterText` (always on, faint solid `colorScheme.primary` underline), generalized `AnnotationDisambiguationSheet`, `BibleMapModalPage` (`showTitle: false`, `presetId`, theme auto-match), and the **Whole-Bible Map & Location Integrity Test**.
    5. Gate: `database_builder` tests + `flutter_app` `flutter analyze && flutter test` (including whole-Bible integrity test!).

- **Wave 4 (Orchestrator Final Verification):**
  - Cross-check all 4 git working trees, verify zero non-CC0 contamination, verify `bsb`'s whole-Bible integrity test passes against the exact synced bundles, and compile a handoff summary (including Phase-1 place counts, `known_unsupported` top-backlog summary, and bundle/DB size deltas).

---

## 3. Shared Cross-Repo Interface Contracts (Frozen Before Wave 1)

Orchestrator must enforce these exact contract points across subagents so waves integrate on the first try:

| Interface | Producer → Consumer | Exact Contract |
| --- | --- | --- |
| **Bundle JSON** | `bible-maps` → `flutter_bible_maps` | `schemaVersion: 2`, `targets: Record<string, FocusTarget>`, `layerPresets: Record<string, LayerPreset>`, `layers[].minZoom?`, `layers[].printVisible?`, `legendItems[].layerId?`, `typography.place["4"]?`, `typography.marker["4"]?` |
| **Manifest JSON** | `bible-maps` → `flutter_bible_maps`, `bsb` | `schemaVersion: 2`, `maps`, `themes`, `languages`, `featureIndex[mapId].{presets, variants, targets}` |
| **Verse-Places JSON** | `bible-maps` → `bsb/database_builder` | `schemaVersion: 2`, `entries[]: { verse (BBCCCVVV), placeId, strongs[], surfaceHints[], mapId, featureId, layerPreset, variantOverride?: {group, value}, phase1: bool }` |
| **Flutter Map Widget** | `flutter_bible_maps` → `bsb/flutter_app` | `BibleMapWidget(bundle, translations, theme, controller, presetId, variants, showUncertain: true, showFurniture: true, showTitle: false, initialFocusTargetId, onPlaceTap: null)` + `BibleMapController.{focusTarget, resetView, isTransformed}` |
| **Scripture Spans** | `scripture` (`0.20.0`) → `bsb/flutter_app` | `ScriptureSpan(id, startWordId, endWordId, underlineStyle: SpanUnderlineStyle.solid, color, opacity: 0.28, thickness: 1.0, trimPunctuation: true)` + `UsfmWidget(spans, onSpanTapped, onTapConflict)` + `TapConflict(wordId, footnoteText?, noteId?, span?)` |

---

## 4. Phase-1 Starter Subset Guidelines

- The full-Bible scanner in `bible-maps` MUST scan **100% of BSB** so `places-catalog.json`, `known-unsupported-places.json`, `KNOWN_UNSUPPORTED_PLACES.md`, and `FUTURE_MAPS_ROADMAP.md` are complete from day one.
- For initial Phase-1 underlining in `bsb` (`phase1: true` in `verse-places.json`), prioritize **high-precision, unambiguous supported locations** (~50–100 major cities, mountains, rivers, seas, and unambiguous regions across Gospels, Acts, and key OT narratives—e.g. *Jerusalem*, *Bethlehem*, *Nazareth*, *Capernaum*, *Jericho*, *Caesarea*, *Caesarea Philippi*, *Galilee*, *Sea of Galilee*, *Jordan River*, *Dead Sea*, *Judea*, *Samaria*, *Damascus*, *Tyre*, *Sidon*, *Ephesus*, *Corinth*, *Athens*, *Rome*, *Philippi*, *Thessalonica*, *Antioch*, *Egypt*, *Babylon*, *Nineveh*, *Ur*, *Hebron*, *Beersheba*, *Mount Carmel*, *Mount Sinai*, *Emmaus*, *Cana*, etc.) while deferring the trickiest dual person/tribe names (*Israel*, *Judah*, *Dan*, *Benjamin*) until their verse-level rules are individually audited in Phase 2+.
- Every `phase1: true` entry MUST pass 100% USFM word alignment and the whole-Bible integrity test with zero errors.
