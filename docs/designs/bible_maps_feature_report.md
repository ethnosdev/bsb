# Interactive Bible Maps for BSB — Technical Architecture & Research Report

> [!NOTE]
> **Scope & Provenance:** Every design choice in this report preserves **100% CC0 1.0 Public Domain** provenance across all four controlled repositories (`bible-maps`, `flutter_bible_maps`, `scripture`, and `bsb`) and **100% offline** bundled operation.

---

## 1. Executive Summary & Agreed Product Specification

### 1.1 Product & UX Requirements

| Area | Agreed Behavior |
| --- | --- |
| **Geographic scope** | Cities/towns/sites **plus** major landforms and regions (mountains, rivers, seas, lakes, regions/provinces/tribes). |
| **Incomplete map coverage** | Only locations supported in the bundled `bible-maps` snapshot receive underlines; all others render as plain text. Phase 1 may intentionally start with a curated subset. |
| **Full-Bible place audit** | Run a full scan of BSB text assigning every biblical place a status: **`supported`**, **`known_unsupported`** (saved to a prioritized backlog list), or **`unknown`** (archaeologically unlocated). Maintain a prioritized list of future maps needed. |
| **Disputed / multi-candidate sites** | Link to a single chosen candidate (e.g., default hypothesis for *Emmaus*, *Cana*, *Mount Sinai*) while keeping the map's disputed/uncertain visual styling (`?` / hollow marker) visible. |
| **Inline text styling** | Very faint **solid** underline spanning full multi-word names (e.g., *Sea of Galilee*), excluding leading/trailing punctuation, using the theme's **primary color** at very low opacity. Always on (no Settings toggle). Verse body text only (skip headings & footnotes). |
| **Map linking** | Each tagged location occurrence in the Bible text links deterministically to one specific `(mapId, featureId)`. |
| **Map modal UX** | Full-screen modal view with minimal controls: close button, map/place header, optional zoom-reset button, free pan/zoom, and theme auto-matched to the app's light/dark mode (`app-light` / `app-dark`). Highlight **only** the tapped location. |
| **Zoom & highlight choreography** | Open briefly at map overview → smoothly animate-zoom to an appropriate framing (~600–800 ms) → play a brief animated circle/highlight (~1.5–2 s) that fades cleanly. |
| **Tap conflict handling** | Plain underlined location opens the map directly (bypassing distraction-free toggle). If the word also has a footnote or user note, add **"View on Map"** to `AnnotationDisambiguationSheet`. |
| **Offline & asset size** | 100% offline, bundled inside the app. |
| **Licensing** | Strictly **100% CC0 / Public Domain** across all four repositories—no CC-BY, CC-BY-SA, or ODbL datasets. |

### 1.2 Empirical Findings from Auditing All Four Repositories

1. **Tiny Offline Footprint:** All 7 compiled vector map bundles in `bible-maps/dist/bundles/` (`30–129 KB` each) plus `bible-maps/i18n/en.json` (`14 KB`) and both app themes (`5.2 KB`) total **~476 KB uncompressed (~130 KB compressed)**—less than **0.8%** of the existing 57 MB `assets/database/database.db`.
2. **Existing `bible-maps` Inventory:** Across the 7 regional maps (`nt-palestine`, `pauls-journeys`, `exodus`, `twelve-tribes`, `monarchy`, `ancient-near-east`, `ot-empires`), there are **179 unique point IDs**, **78 unique label IDs**, **67 unique non-land polygons**, and **32 unique river polylines** (`201` place keys and `59` region keys in `i18n/en.json`), spanning scales from **267.5 m/unit** (`nt-palestine`) to **2,407.6 m/unit** (`ot-empires`).
3. **Hidden Goldmine Already Inside `database.db` (100% Public Domain):**
   - The `interlinear` table has **443,625 tokens** ordered by `bsb_sort` with exact Hebrew/Aramaic/Greek **Strong's numbers** and **POS tags**.
   - The embedded **BDB** (Brown-Driver-Briggs) and **Abbott-Smith** lexicons (`lexicon_entry` / `lexicon_content`) already classify geographical names (`**proper name, of a location**`, `**of a territory**`, `**of a river**`, `**of a mountain**`, etc.—**718+ pure-geo OT headwords, 40+ dual person/territory OT headwords, 104+ NT geo headwords**) and Abbott-Smith even enumerates verse references for homonyms (e.g., `G490` Syrian vs. Pisidian Antioch).
4. **Key Technical Gaps Identified:**
   - **`bible-maps`:** 20 of the 78 label IDs do not match polygon/river IDs 1:1 (e.g., `sea_of_galilee` vs `lake_sea_of_galilee`, `jordan_river` vs `river_jordan`, multi-segment `euphrates_river`, open seas and borderless regions with no geometry). Bundles need a unified `targets` focus-metadata map.
   - **`flutter_bible_maps`:** `TransformationController` is currently private inside `_BibleMapWidgetState`, and `_SelectionOverlayPainter` only paints a static circle on point features. It needs a `BibleMapController`, scale-aware framing math, and an animated multi-kind highlight painter.
   - **`package:scripture`:** `UsfmWidget` renders via custom `RenderBox`es (`RenderParagraph`/`RenderWord`) rather than `RichText`, attaches trailing/leading punctuation to word tokens (`Galilee,`, `(Jerusalem)`), and has no underline-span API or unified 3-way tap conflict router.
   - **`bsb`:** `BsbTextLocalizer` transforms US→UK spelling 1-to-1 without ever shifting `BBCCCVVVWWW` word IDs, making word-ID-keyed map spans completely immune to British localization.

### 1.3 System Architecture Overview

```mermaid
flowchart LR
  subgraph BM["bible-maps (CC0 Data & Pipeline)"]
    GEO["GeoJSON + maps/*.map.json + i18n/en.json"]
    BUILD["scripts/build-bundles.ts"]
    BUNDLES["*.bundle.json (+ targets index) & manifest.json"]
    GEO --> BUILD --> BUNDLES
  end

  subgraph DBB["bsb / database_builder (Build-Time Pipeline)"]
    USFM["66 BSB USFM files"]
    IL["Interlinear + BDB / Abbott-Smith (PD)"]
    REG["places_registry.json (supported / known_unsupported / unknown)"]
    SCAN["Place Scanner & Disambiguator"]
    SQL["database.db (+ map_links table)"]
    BACKLOG["known_unsupported_places.json & future_maps.md"]
    USFM --> SCAN
    IL --> SCAN
    BUNDLES --> SCAN
    REG --> SCAN
    SCAN --> SQL
    SCAN --> BACKLOG
  end

  subgraph SCR["package:scripture"]
    SPAN["ScriptureSpan + RenderParagraph faint solid underlines"]
    TAP["Unified Tap Resolver (footnote / note / span)"]
  end

  subgraph FBM["flutter_bible_maps"]
    CTRL["BibleMapController (overview -> zoom -> pulse)"]
    HL["Animated Multi-Kind Highlight Overlay"]
  end

  subgraph APP["bsb / flutter_app"]
    CH["ChapterText + ChapterManager (always on)"]
    DIS["AnnotationDisambiguationSheet (+ View on Map)"]
    MODAL["BibleMapModalPage (Full-Screen, Light/Dark)"]
    SQL --> CH
    BUNDLES --> MODAL
    CH --> SPAN
    CH --> TAP
    TAP --> DIS
    TAP --> MODAL
    DIS --> MODAL
    MODAL --> CTRL
    CTRL --> HL
  end
```

---

## 2. Angle 1: Full-Bible Place Scanning, Disambiguation & 3-State Registry (`database_builder`)

### 2.1 Comparing Matching Architectures

| Approach | Accuracy on Homonyms & Dual Names | Pipeline Complexity | Runtime Cost | Supports 3-State Full-Bible Audit? |
| --- | --- | --- | --- | --- |
| **A. Runtime string matching in Flutter** (against `i18n/en.json`) | Low — fails on *Judah* (person vs. land), *Antioch* (Syria vs. Pisidia), *Succoth* (Egypt vs. Gilead), *Carmel* (Mt. vs. town), archaic names (*Jebus*, *Chinnereth*) | Low | Per-chapter string scan on every page turn | No |
| **B. Build-time regex/surface matcher only** | Medium — still struggles with person-vs-place and translated compounds without lexical grounding | Medium | O(log N) SQLite query | Partial (high false positives/negatives) |
| **C. Build-time Lexical + Surface Pipeline (Recommended)** (`interlinear` Strong's/POS + BDB/Abbott-Smith + USFM alignment + curated disambiguation rules) | **Very High** — original-language Strong's IDs anchor every reference; rules + verse overrides resolve homonyms & dual names cleanly | Medium-High (one-time tool in `database_builder`) | **Near-zero** (single indexed SQLite query per chapter) | **Yes — 100% deterministic audit across all 31,102 verses** |

### 2.2 Strict CC0 / Public Domain Strategy

Because [bsb/LICENSE](../../LICENSE) and `bible-maps/LICENSE` are both **CC0 1.0 Universal**, we must **not** import OpenBible.info (CC-BY 4.0 / ODbL), Pleiades (CC-BY 3.0), STEPBible TIPNR (CC-BY 4.0), Theographic (CC-BY-SA 4.0), or OSM (ODbL).

Our audit of [database.db](../../flutter_app/assets/database/database.db) proves we already have a complete **100% Public Domain** extraction substrate:

| Signal | Source (Already in `bsb`) | License | What It Gives Us |
| --- | --- | --- | --- |
| **BSB Verse Text** | `database_builder/bsb_usfm/*.usfm` | CC0 / PD | Exact surface words & deterministic `BBCCCVVVWWW` word IDs |
| **Word-Level Interlinear** | `interlinear` (443,625 rows) | PD (Berean Interlinear) | Hebrew/Aramaic/Greek Strong's + POS + BSB English phrase in `bsb_sort` order |
| **OT Lexicon (BDB)** | `lexicon_entry` / `lexicon_content` (lang `0`, `1`) | Public Domain (1906) | Explicit headword tags: `**proper name, of a location**` (757+), `**of a territory**` (24+), `**of a mountain**` (15+), `**of a river**` (15+), plus dual tags (`**masculine** and **of a territory**`) |
| **NT Lexicon (Abbott-Smith)** | `lexicon_entry` / `lexicon_content` (lang `2`) | Public Domain (1922) | Capitalized Greek geographical headwords + **explicit verse lists distinguishing homonyms** (e.g., `G490` Antioch in Syria vs. Pisidia) |
| **Coordinate & Era Grounding** | `bible-maps/data/places.geojson` + Wikidata QIDs | CC0 1.0 | Verified coordinates, Wikidata QIDs, confidence tiers, and era map memberships |

### 2.3 The 3-State Biblical Place Registry

Maintain a version-controlled, human-auditable canonical registry in `database_builder/data/places_registry.json` (dedicated CC0) covering **every distinct geographic entity discovered in BSB**:

```jsonc
{
  "jerusalem": {
    "status": "supported",
    "kind": "city",
    "strongs": ["H3389", "A3390", "G2414", "G2419"],
    "aliases": ["Jerusalem", "Jebus", "Salem"],
    "wikidataQid": "Q1218",
    "maps": {
      "ancient-near-east": "jerusalem",
      "exodus": "jerusalem",
      "twelve-tribes": "jerusalem",
      "monarchy": "jerusalem",
      "ot-empires": "jerusalem",
      "nt-palestine": "jerusalem",
      "pauls-journeys": "jerusalem"
    },
    "phase1": true
  },
  "mount_of_olives": {
    "status": "known_unsupported",
    "kind": "mountain",
    "strongs": ["H2132+H2022", "G1636+G3735"],
    "aliases": ["Mount of Olives", "Olivet"],
    "wikidataQid": "Q205543",
    "suggestedMaps": ["jerusalem-nt", "jerusalem-ot"],
    "bsbOccurrences": 15,
    "notes": "East of Jerusalem across Kidron Valley; requires city-scale map."
  },
  "garden_of_eden": {
    "status": "unknown",
    "kind": "region",
    "strongs": ["H5731"],
    "aliases": ["Eden", "Garden of Eden"],
    "bsbOccurrences": 18,
    "notes": "Archaeological location unknown."
  }
}
```

#### Status Semantics & Automated Backlog Generation

1. **`supported`**: Has a verified geometry/label in the synced `bible-maps` manifest AND is mapped to one or more `(map_id, feature_id)` targets. Eligible to be underlined in BSB (optionally gated by `"phase1": true` during initial rollout).
2. **`known_unsupported`**: Real-world geographical location whose ancient site/region is reasonably identified (or has standard scholarly candidates), but is **not yet present** in the bundled `bible-maps` atlas. At build time, `database_builder` automatically writes:
   - `database_builder/reports/known_unsupported_places.json` (machine-readable, sorted by BSB occurrence count and grouped by suggested map/era)
   - `database_builder/reports/known_unsupported_places.md` (human-readable backlog for `bible-maps` authoring)
3. **`unknown`**: Biblical place whose historical/archaeological location is not currently known (e.g., *Eden*, *Nod*, *Havilah*, *Ophir*, and unlocated minor border towns in Joshua 15–19 & 1 Chronicles). Never underlined; explicitly recorded so repeated scans do not re-flag them as unreviewed.

> [!TIP]
> **Automatic Graduation Loop:** When `bible-maps` adds a new place or map and `sync_maps` refreshes the manifest, `database_builder`'s validation script detects any `known_unsupported` entry whose canonical ID or `wikidataQid` now exists in `bible-maps` and flags it for one-line promotion to `supported`.

### 2.4 Five-Stage Full-Bible Scanner & Disambiguation Pipeline

```mermaid
flowchart TD
  S1["Stage 1: Candidate Discovery<br/>BDB geo headwords + Hebrew Proper POS + Abbott-Smith geo + USFM geo-phrases"]
  S2["Stage 2: Normalization & Compound Joining<br/>Merge H/A/G Strongs, handle 'vvv' Hebrew compounds, join 'Sea of X' / 'Mount X'"]
  S3["Stage 3: Disambiguation<br/>Homonym rules (book/context/Abbott-Smith) + Dual person-vs-place classifier + manual override YAML"]
  S4["Stage 4: BSB USFM Word-ID Alignment<br/>Tokenize via UsfmParser -> exact (startWordId, endWordId) per verse"]
  S5["Stage 5: Map Linking & Export<br/>Assign (mapId, featureId) by book/era -> filter supported/phase1 -> SQLite + backlog reports"]
  S1 --> S2 --> S3 --> S4 --> S5
```

#### Critical Empirical Quirks Found in `database.db` (Must Be Handled in Stages 2–4)

1. **`vvv` Companion Rows in Berean Interlinear:** Hebrew two-word compound place names (`Beth + El`, `Beth + Lechem`, `Beer + Sheba`, `Kadesh + Barnea`, `Kiriath + Jearim`, `Beth + Shemesh`, `Beth + Horon`, `Beth + Shan`) span two rows in `interlinear`, with the English gloss on one row and `vvv` on the companion row. Stage 2 must collapse adjacent `vvv` tokens sharing the compound Strong's ID rather than counting them twice.
2. **Multi-Language Strong's Convergence:** The same place has up to 4 Strong's IDs across Hebrew, Aramaic, and Greek (e.g., *Jerusalem*: `H3389`, `A3390`, `G2414`, `G2419`; *Babylon*: `H894`, `A895`, `G897`). The registry maps all Strong's IDs to one canonical `placeId`.
3. **Common-Noun False Positives in BDB:** Entries like `H1004` (*house*) or `H6944` (*holy*) mention compound place names inside their definitions. Filtering strictly by **headword line** + requiring Hebrew `pos` to contain `Proper` (or explicit compound-phrase rules for *Mount of Olives*, *Sea of Galilee*, *Valley of Hinnom*, *Dead/Salt Sea*) eliminates >99% of common-noun noise.
4. **Multi-Word Geographic Phrases:** In `Matt 4:18` (*"beside the Sea of Galilee,"*), `Sea` (`G2281`) and `of Galilee` (`G1056`) are separate interlinear tokens. Stage 2 runs a greedy phrase-expander around geo Strong's tokens (`Sea of <X>`, `Mount <X>`, `Mount of <X>`, `<X> River`, `River <X>`, `Valley of <X>`, `Wilderness of <X>`, `Plains of <X>`, `Pisidian Antioch`, `Caesarea Philippi`, `Bethany beyond the Jordan`) so the entire phrase receives a single continuous underline.
5. **Three Classes of Disambiguation (Stage 3):**
   - **Homonym Places (same name, different coordinates):**
     - *Antioch* (`G490`): Syrian (`syrian_antioch`) vs. Pisidian (`pisidian_antioch`) — deterministically resolved by chapter/verse (`Acts 13:14`, `14:19`, `14:21`, `2 Tim 3:11` → Pisidian; all others → Syrian).
     - *Caesarea*: Maritima (`caesarea`) vs. Philippi (`caesarea_philippi`, adjacent `Philippi`).
     - *Bethany*: near Jerusalem (`bethany`) vs. east of Jordan (`bethany_beyond_jordan`, John 1:28).
     - *Succoth*: Egypt (`succoth`, Exodus 12–13, Num 33) vs. Gilead (`succoth_gilead`, Gen 33, Josh 13, Judg 8, 1 Kgs 7, Ps 60/108).
     - *Bethlehem*: Judea (`bethlehem`) vs. Zebulun (Josh 19:15 — `known_unsupported`).
     - *Philadelphia*: OT Rabbah (`philadelphia` in `exodus`/`twelve-tribes`/`monarchy`) vs. NT Asia Minor (`known_unsupported` in Rev 1:11, 3:7).
     - *Carmel*: Mount Carmel (`mount_carmel`) vs. town of Carmel in Judah (1 Sam 25 — `known_unsupported`).
     - *Mizpah*, *Ramah*, *Kadesh* vs. *Kedesh*, *Gilgal*: resolved by book/chapter context rules + explicit verse override file.
   - **Dual Person / People / Tribe / Territory Names:** (e.g., *Judah* `H3063`, *Israel* `H3478`, *Benjamin*, *Ephraim*, *Dan*, *Moab* `H4124`, *Edom*, *Ammon*, *Aram* `H758`, *Egypt* `H4714`, *Assyria* `H804`, *Samaria* `H8111` city vs. region).
     - **Conservative Precision Rule:** Only underline when the occurrence is clearly **geographic** (preceded by spatial prepositions/constructs like `in`, `to`, `into`, `from`, `toward`, `land of`, `territory of`, `border of`, `hill country of`, `cities of`, `wilderness of`, `went up to`, `fled to`, `dwelt in`; NOT `son(s) of`, `house of`, `people of`, `God of`, `men of`, `king of` unless explicitly desired, or patriarchal person narrative in Genesis).
     - **Phase-1 Safety Shortcut:** During Phase 1, you can defer the trickiest high-frequency dual names (*Israel*, *Judah*, *Dan*, *Benjamin*) until their verse-level classifier is audited, while immediately shipping 100% crisp cities, mountains, rivers, seas, and unambiguous regions (*Jerusalem*, *Bethlehem*, *Nazareth*, *Capernaum*, *Galilee*, *Judea*, *Samaria*, *Egypt*, *Babylon*, *Ephesus*, *Corinth*, *Rome*, *Jordan River*, *Sea of Galilee*, *Dead Sea*, *Mount Carmel*, *Mount Sinai*, etc.)!
   - **Gentilics / Demonyms:** Exclude demonyms (*Israelites*, *Egyptians*, *Galilean*, *Samaritan*, *Philistines*)—only underline actual place referents.
6. **Exact USFM Word-ID Alignment (Stage 4):**
   - Run the exact `UsfmParser.getWords()` logic from `package:scripture/usfm_core.dart` (which `database_builder/pubspec.yaml` **already depends on**!) over each verse's **unstripped** `bible` rows so `(startWordId, endWordId)` matches `ChapterText` (and user `Highlight`/`Note` word IDs) 1:1. (Also reuse the `'vvv'` + `bsb_sort` clustering logic already proven in [word_cluster.dart](../../flutter_app/lib/infrastructure/word_cluster.dart).)
   - **British Localization Invariance (Verified Empirically):** Verified in [bsb_text_localizer.dart](../../flutter_app/lib/infrastructure/bsb_text_localizer.dart#L1-L5): US→UK spelling transforms 1-to-1 at read time without ever adding/removing words or altering `BBCCCVVVWWW` IDs. Notably, `Ezek 39:11` (`"Valley of the Travelers"` → `"Valley of the Travellers"`) is modified in UK mode—another decisive win for word-ID spans over runtime string matching!

### 2.5 Deterministic Era-to-Map Selection Rules

Because each tagged occurrence in BSB links to **one specific map**, `database_builder` computes `map_id` deterministically at build time using a book/chapter era priority table (with per-passage overrides), selecting the **first map in the era's priority list that contains the canonical place**:

| Biblical Section | Primary Map | Fallback Priority Order |
| --- | --- | --- |
| **Genesis 1–50** | `ancient-near-east` | `exodus` → `twelve-tribes` → `monarchy` |
| **Exodus – Deuteronomy** | `exodus` | `ancient-near-east` → `twelve-tribes` → `monarchy` |
| **Joshua – Ruth** | `twelve-tribes` | `monarchy` → `exodus` → `ancient-near-east` |
| **1 Samuel – 2 Kings 16, 1 Chron – 2 Chron 28, Psalms (Davidic), Song** | `monarchy` | `twelve-tribes` → `ot-empires` → `ancient-near-east` |
| **2 Kings 17–25, 2 Chron 29–36, Ezra–Esther, Isaiah–Malachi** | `ot-empires` | `monarchy` → `ancient-near-east` → `twelve-tribes` |
| **Matthew – John** | `nt-palestine` | `pauls-journeys` → `monarchy` |
| **Acts 1–12** (Jerusalem/Judea/Samaria/Galilee) | `nt-palestine` | `pauls-journeys` |
| **Acts 13–28, Romans – Revelation** | `pauls-journeys` | `nt-palestine` → `ot-empires` |

*(Example: `Jerusalem` links to `ancient-near-east` in Gen 14, `twelve-tribes` in Josh 15, `monarchy` in 2 Sam 5, `ot-empires` in Dan 1, `nt-palestine` in Matt 21, and `pauls-journeys` in Acts 15 / Gal 2. Any passage-specific exception—like `Acts 8` Philip in Gaza/Azotus/Caesarea on `nt-palestine`, or `Jonah` Nineveh/Joppa on `ot-empires`—is a 1-line override.)*

### 2.6 Proposed SQLite Schema (`database.db`)

Add two small, tightly normalized tables to [schema.dart](../../database_builder/lib/src/schema.dart) (bumping `Schema.databaseVersion` from `41` → `42`):

```sql
-- Lookup table of distinct (map_id, feature_id, variant) targets (~250 rows, < 15 KB)
CREATE TABLE IF NOT EXISTS map_targets (
  _id INTEGER PRIMARY KEY,
  map_id TEXT NOT NULL,          -- e.g. 'nt-palestine'
  feature_id TEXT NOT NULL,      -- e.g. 'emmaus_nicopolis', 'sea_of_galilee', 'judea'
  variant_group TEXT,            -- e.g. 'emmaus' (nullable)
  variant_value TEXT,            -- e.g. 'nicopolis' (nullable)
  UNIQUE (map_id, feature_id)
);

-- Word-ID spans clustered by book_chapter (BBCCC) for instant single-query chapter loads
CREATE TABLE IF NOT EXISTS map_links (
  book_chapter INTEGER NOT NULL, -- BBCCC (e.g. 40004 for Matt 4)
  start_word_id INTEGER NOT NULL,-- BBCCCVVVWWW
  end_word_id INTEGER NOT NULL,  -- BBCCCVVVWWW (>= start_word_id)
  target_id INTEGER NOT NULL REFERENCES map_targets(_id),
  PRIMARY KEY (book_chapter, start_word_id)
) WITHOUT ROWID;
```

- **Size estimate:** Even at **10,000 linked occurrences** across the whole Bible, `map_links` (`4 × 4–8 byte ints`) occupies **< 160 KB** in SQLite (`< 0.3%` of `database.db`).
- **Query latency:** `SELECT start_word_id, end_word_id, map_id, feature_id, variant_group, variant_value FROM map_links JOIN map_targets ... WHERE book_chapter = ?` hits the `WITHOUT ROWID` clustered primary key directly (**< 0.2 ms** per chapter).
- **Disputed site guarantee:** Storing optional `(variant_group, variant_value)` on `map_targets` lets `bsb` pass `variants: {variantGroup: variantValue}` and `showUncertain: true` to `BibleMapWidget`, guaranteeing the single chosen disputed candidate is always rendered with its `?`/hollow marker.

---

## 3. Angle 2: `bible-maps` Data Contract & Future Atlas Roadmap

### 3.1 Critical Bundle Audit Discovery: Label-to-Geometry ID Mismatches

Auditing all 7 compiled bundles in `bible-maps/dist/bundles/` revealed **20 of 78 label IDs** have no exact-matching polygon or line ID:

| Mismatch Category | Examples in Current 7 Bundles | Why It Matters for Zoom & Highlight |
| --- | --- | --- |
| **Lake `lake_` prefix** | Label `sea_of_galilee` → polygon `water:lake_sea_of_galilee`; `dead_sea` → `water:lake_dead_sea` | Highlighting the Sea of Galilee should pulse the lake polygon, not just a text point. |
| **River prefix/suffix & multi-segment lines** | Label `jordan_river` → `rivers:river_jordan` (+ `river_jordan_upper`); `nile_river` → `river_nile` + `river_rosetta_branch` + `river_damietta_branch`; `euphrates_river` → 7 segments (`river_firat`, `river_al_furat`, `river_euphrates`, ...) | Framing & highlighting a river requires unioning its segment paths' bounding boxes and glowing all segments. |
| **Open seas (no polygon)** | `mediterranean_sea`, `red_sea`, `aegean_sea`, `adriatic_sea`, `ionian_sea`, `persian_gulf`, `caspian_sea` | Part of `water_bg`; only a `water_labels` point exists. Must frame & softly halo the label region. |
| **Borderless regions** | `goshen`, `sinai_wilderness`, `syrian_desert`, `lydia`, `media`, `persia`, `urartu` (and `ot-empires` where polygons are `empire_*` layers) | No `regions` polygon exists; must frame a reasonable regional radius around the label anchor and softly halo the label. |

### 3.2 Proposed Backwards-Compatible `.bundle.json` Extension

Add an optional top-level `targets` dictionary emitted by `bible-maps/scripts/build-bundles.ts` (fully backwards-compatible—older renderers ignore it; web demo & Flutter both benefit):

```jsonc
{
  "id": "nt-palestine",
  // ... existing fields ...
  "targets": {
    "jerusalem": {
      "kind": "point",
      "x": 500.1,
      "y": 720.4,
      "labelBox": { "minX": 412.0, "minY": 706.0, "maxX": 491.1, "maxY": 726.0 },
      "importance": 1,
      "confidence": "high",
      "layerId": "major_places"
    },
    "judea": {
      "kind": "polygon",
      "x": 446.0,
      "y": 754.0,
      "bounds": { "minX": 356.0, "minY": 670.0, "maxX": 580.0, "maxY": 930.0 },
      "geometryRefs": ["regions:judea"],
      "confidence": "high"
    },
    "sea_of_galilee": {
      "kind": "polygon",
      "x": 604.2,
      "y": 324.0,
      "bounds": { "minX": 586.0, "minY": 288.0, "maxX": 621.0, "maxY": 362.0 },
      "geometryRefs": ["water:lake_sea_of_galilee"],
      "confidence": "high"
    },
    "jordan_river": {
      "kind": "line",
      "x": 592.0,
      "y": 540.0,
      "bounds": { "minX": 580.0, "minY": 360.0, "maxX": 605.0, "maxY": 718.0 },
      "geometryRefs": ["rivers:river_jordan"],
      "confidence": "high"
    },
    "mediterranean_sea": {
      "kind": "label",
      "x": 160.0,
      "y": 420.0,
      "bounds": { "minX": 40.0, "minY": 260.0, "maxX": 290.0, "maxY": 580.0 },
      "confidence": "high"
    }
  }
}
```

- **Why compute `targets` in `bible-maps` instead of guessing in Flutter?**
  1. `build-bundles.ts` already knows exact projected label boxes, polygon vertices, and which multi-segment river IDs belong to `euphrates_river` or `nile_river` (via a tiny static mapping table in `maps/*.map.json` or `scripts/lib/target-geometry.ts`).
  2. Size cost is tiny (~3–6 KB per bundle).
  3. Both the web demo and `flutter_bible_maps` get identical zoom/highlight framing.
- **Machine-Readable Capability Manifest:** Extend `bible-maps`'s release `manifest.json` (synced via `tool/sync_maps.dart`) to include a `featureIndex`: `{ mapId -> [{ id, kind, confidence, group?, variant?, wikidataQid? }] }` so `bsb/database_builder` can automatically validate links and classify `supported` vs. `known_unsupported` with zero manual duplication.

### 3.3 Empirical Backlog: Top Missing Places & Prioritized Future Maps

Our scan of `database.db` against the current 7 `bible-maps` bundles surfaced the highest-frequency biblical places **not yet supported**, naturally clustering into **7 future map additions / enhancements**:

| Priority | Proposed Map / Enhancement | Target Scale | Top High-Frequency Missing BSB Places Unlocked (with approx. BSB mentions) |
| --- | --- | --- | --- |
| **1** | **`jerusalem-nt` & `jerusalem-ot`** (City-scale maps; already noted in `bible-maps/README.md`) | City (~5–15 m/unit) | **Zion** (161), **Mount of Olives / Olivet** (15), **Kidron Valley** (11), **Valley of Hinnom** (13), **Moriah / Temple Mount**, **Gethsemane**, **Golgotha** (3), **Pool of Siloam**, **Pool of Bethesda**, **City of David**, **Gihon Spring**, **En-rogel**, Jerusalem gates |
| **2** | **Enrich `monarchy` & `twelve-tribes` (or add `judah-benjamin` detail map)** | Regional (~100–270 m/unit) | **Gilead** (134), **Lebanon** (71), **Bashan** (60), **Gibeah** (42), **Beth-shemesh** (42), **Kiriath-jearim** (39), **Ramah** (36), **Beth-horon** (28), **Geba** (19), **Keilah** (18), **Kadesh** (18), **Negev**, **Shephelah**, **Sharon**, **Jezreel Valley**, **Adullam**, **Libnah**, **Michmash**, **Nob**, **Anathoth**, **Ziph**, **Maon**, **Carmel (Judah)**, **Azekah**, **Socoh**, **Timnah**, **Endor**, **Aphek**, **Peniel/Penuel** |
| **3** | **`seven-churches-asia`** (Western Asia Minor / Revelation & Pauline Epistles) | Regional (~400–600 m/unit) | **Laodicea** (6), **Thyatira** (4), **Philadelphia (Asia)** (2), **Patmos** (1), **Hierapolis** (1), **Assos** (2), **Chios**, **Samos**, **Cos**, **Cnidus** (+ tight zoom for Ephesus, Smyrna, Pergamum, Sardis, Miletus, Troas, Colossae) |
| **4** | **`galilee-ministry`** (Tight Sea of Galilee & Jezreel detail map) | Sub-regional (~60–100 m/unit) | **Gennesaret** (3), **Dalmanutha**, **Bethphage**, **Arimathea**, plus spacious uncrowded zoom for **Capernaum**, **Bethsaida**, **Chorazin**, **Magdala**, **Tiberias**, **Nazareth**, **Cana**, **Nain**, **Gadara/Gerasenes**, **Mount Tabor** |
| **5** | **`exodus` / `ancient-near-east` additions** | Regional | **Gomorrah** (19, uncertain), **Horeb** (17, alias of Mt. Sinai), **Zoar**, **Wilderness of Paran**, **Wilderness of Zin**, **Wilderness of Shur**, **Wilderness of Judah**, **Brook of Egypt**, **Hormah**, **Jazer** |
| **6** | **`wider-biblical-world`** (Table of Nations, Solomon's Trade, Prophets, Pentecost) | Macro (~3,000–4,500 m/unit) | **Sheba** (23), **Cush / Ethiopia** (30+), **Tarshish** (24, disputed), **Arabia**, **Libya / Put**, **Spain**, **Ophir** (unknown/disputed), **Parthia**, **Elam**, **Mesopotamia** |
| **7** | **`pauls-voyage-aegean-italy`** (Optional split/enhancement of `pauls-journeys`) | Sub-regional | **Cenchreae** (2), **Neapolis**, **Amphipolis**, **Apollonia**, **Lasea**, **Phoenix**, **Cauda**, **Three Taverns**, **Forum of Appius**, **Pamphylia** (5), **Pisidia** (2), **Mysia** (2), **Pontus** (2) |

---

## 4. Angle 3: `flutter_bible_maps` Camera Controller, Zoom Math & Highlight Animations

### 4.1 Current Gaps in `flutter_bible_maps`

Inspecting `flutter_bible_maps/lib/src/bible_map_widget.dart` and `flutter_bible_maps/lib/src/models.dart`:
1. `_transform` (`TransformationController`) is private to `_BibleMapWidgetState`—there is no programmatic pan/zoom/animation controller.
2. `_SelectionOverlayPainter` (`flutter_bible_maps/lib/src/bible_map_widget.dart`) only searches `BibleMapLayerKind.point` and draws a static translucent filled circle—it does not support polygons, rivers, labels, or brief fade-out animations.
3. `_onTransformChanged` calls `setState` whenever scale changes by `>= 0.15` to recompute `_labelScale`, which during a smooth 60 fps zoom animation could trigger unnecessary full-map repaints every ~6 frames if not deferred or throttled.

### 4.2 Proposed `BibleMapController` API

```dart
class BibleMapFocusOptions {
  const BibleMapFocusOptions({
    this.holdOverviewDuration = const Duration(milliseconds: 220),
    this.zoomDuration = const Duration(milliseconds: 700),
    this.highlightDuration = const Duration(milliseconds: 1800),
    this.zoomCurve = Curves.easeInOutCubic,
    this.paddingFraction = 0.22,
    this.animate = true,
  });

  final Duration holdOverviewDuration;
  final Duration zoomDuration;
  final Duration highlightDuration;
  final Curve zoomCurve;
  final double paddingFraction;
  final bool animate;
}

class BibleMapController extends ChangeNotifier {
  /// Whether the camera is currently zoomed/panned away from full overview.
  bool get isTransformed => _isTransformed;
  double get currentScale => _currentScale;

  /// Smoothly transitions from overview (or current view) to [targetId] and
  /// triggers the brief feature-appropriate highlight animation.
  /// If called before first layout, queues and executes post-frame.
  void focusTarget(
    String targetId, {
    BibleMapFocusOptions options = const BibleMapFocusOptions(),
  });

  /// Smoothly resets camera back to 1.0 overview.
  void resetView({Duration duration = const Duration(milliseconds: 400)});

  /// Cancels any active camera animation (automatically called on user pan/pinch).
  void cancelCameraAnimation();
}
```

And on `BibleMapWidget`:
- Add optional `controller: BibleMapController?`, `initialFocusTargetId: String?`, `initialFocusOptions: BibleMapFocusOptions`, and `highlightColor: Color?`.
- Respect `MediaQuery.disableAnimationsOf(context)`: if `true`, set `animate = false` so the map opens directly at the target framing with a gentle static/fade highlight instead of motion.

### 4.3 Adaptive Zoom Framing Math (Multi-Scale & Viewport-Aware)

Because `InteractiveViewer` scales its `AspectRatio` child (size `(childW, childH)` centered inside modal container `(viewW, viewH)`), a target viewport point `(vx, vy)` maps to child coordinates `(cx, cy) = (vx * childW / vp.width, vy * childH / vp.height)`.

#### Choosing the Appropriate Scale $S$ by Feature Kind

| Target Kind | Formula for Target Viewport Span $W_{\text{target}}$ | Resulting Framing Feel |
| --- | --- | --- |
| **`point`** (city, town, site, mountain) | Choose a context radius in viewport units that scales smoothly with `bundle.scaleMetersPerUnit`: e.g., target visible ground width $\approx \text{clamp}(85\text{ km} \text{ on Levant maps},\; 550\text{ km} \text{ on Med/ANE maps})$, which simplifies cleanly to: $S = \text{clamp}\big(\text{baseZoom}(bundle),\; 2.2,\; 4.5\big)$ where `nt-palestine`/`monarchy`/`twelve-tribes` ($\sim 270\text{–}312\text{ m/u}$) zoom to **~2.6×–3.0×**, `exodus` ($720\text{ m/u}$) to **~2.8×–3.2×**, and `pauls-journeys`/`ancient-near-east`/`ot-empires` ($\sim 1922\text{–}2408\text{ m/u}$) to **~3.4×–4.2×**. Also ensure both the marker AND its `labelBox` fit comfortably inside the zoomed viewport with margin. | Close enough to spot the city immediately, wide enough to recognize surrounding coastlines, seas, and neighboring landmarks. |
| **`polygon`** (region, tribe, lake, empire) | Fit `target.bounds` into ~62% of the visible screen: $S = \min\big(\frac{viewW \cdot 0.62}{boundsW \cdot scaleX},\; \frac{viewH \cdot 0.62}{boundsH \cdot scaleY}\big)$, clamped to `[1.25, maxScale]`. | Frames *Galilee*, *Judea*, *Tribe of Judah*, or *Sea of Galilee* cleanly with surrounding borders in view. |
| **`line`** (river) | Same bounding-box fit into ~68% of the screen, clamped to `[1.3, 4.5]`. | Shows the full course of the *Jordan*, *Jabbok*, or *Euphrates* without over-zooming. |
| **`label`** (open sea / borderless region) | Fit synthetic `target.bounds` (or `labelBox.inflate(80)`) into ~65% of the screen, clamped to `[1.2, 3.0]`. | Keeps *Mediterranean Sea*, *Goshen*, or *Wilderness of Sinai* readable in regional context. |

#### Exact `Matrix4` Calculation with Edge Clamping

Given the child's offset `(originX, originY)` inside the modal container and target focal point `(fx, fy)` (weighted 70% marker + 30% label center for points so labels aren't clipped):

$$t_x = \frac{viewW}{2} - S \cdot (originX + fx), \qquad t_y = \frac{viewH}{2} - S \cdot (originY + fy)$$

Clamp $(t_x, t_y)$ against the scaled child's boundaries (matching `InteractiveViewer`'s `boundaryMargin`) so zooming to edge cities (like *Rome*, *Alexandria*, *Ur*, or *Dan*) never leaves dead whitespace on screen. Animate from `Matrix4.identity()` to the target `Matrix4` using `Matrix4Tween` + `CurvedAnimation(curve: Curves.easeInOutCubic)`.

> [!IMPORTANT]
> **Gesture Interruption & Performance:**
> - Hook `InteractiveViewer.onInteractionStart` to call `controller.cancelCameraAnimation()` immediately so the user can seize pan/zoom at any instant.
> - During the camera animation (~700 ms), **freeze `_labelScale`** (or update it once when the animation completes) so the GPU smoothly scales the cached vector canvas at 60/120 fps without rebuilding `BibleMapPainter` mid-flight!

### 4.4 Brief Highlight Animation Choreography

```mermaid
sequenceDiagram
  participant User
  participant Modal as BibleMapModalPage
  participant Cam as Camera AnimationController
  participant HL as Highlight AnimationController

  User->>Modal: Taps underlined "Capernaum"
  Modal->>Modal: Opens at 1.0x full overview (0ms)
  Note over Modal,Cam: Brief orientation pause (0 -> 220ms)
  Cam->>Cam: Matrix4Tween zoom to Capernaum (220 -> 920ms)
  HL->>HL: Begin brief highlight pulse (820 -> 2620ms)
  Note over HL: Ripple + crisp ring / polygon glow fades smoothly to 0
  Note over Modal: Clean map left at zoomed view; user can pan/zoom or reset
```

Rendered in a dedicated `_HighlightOverlayPainter` on `CustomPaint.foregroundPainter` (taking `repaint: _highlightController` so base map `BibleMapPainter` **never repaints** during the pulse):

| Feature Kind | Highlight Visual (Light & Dark Theme Contrast-Safe) |
| --- | --- |
| **Point** (city, town, site, mountain) | Dual-element animation: (1) an expanding outer ripple ring (`r` → `r + 22` vp units, alpha `0.65 → 0`), plus (2) a crisp, high-contrast circle (`r + 7` vp units, warm amber/terracotta accent `#D95F2B` on light / `#F4A261` on dark with subtle white/dark casing) that fades in swiftly (`0–15%`), holds gently (`15–65%`), and fades out cleanly (`65–100%`). Radius scales inversely with $\sqrt{S}$ so it stays visually balanced at any zoom level. |
| **Region / Lake Polygon** | Traces `compiled.polygonPaths[ref]` with a soft translucent fill flash (`alpha: 0 → 0.22 → 0`) and a crisp glowing outline stroke (`strokeWidth: 3.0 / sqrt(S)`). |
| **River Line** | Traces all `compiled.linePaths[ref]` segments with a wide soft outer halo (`strokeWidth: 9 / sqrt(S)`, alpha `0.35 → 0`) and bright inner highlight stroke (`strokeWidth: 3 / sqrt(S)`). |
| **Borderless Region / Open Sea (label-only)** | Soft rounded-pill / elliptical halo framing the `labelBox` (`alpha: 0 → 0.30 → 0`) with a subtle dashed/solid border pulse. |

---

## 5. Angle 4: `package:scripture` First-Class Underline & Entity-Span API

### 5.1 Respecting `scripture`'s Architecture Boundary

As documented in `scripture/lib/src/flutter/word.dart`, `RenderWord` and `RenderParagraph` must remain **USFM-agnostic** and domain-agnostic. Therefore, `package:scripture` should expose a general-purpose **interactive text-decoration span** primitive (`ScriptureSpan` / `TextRangeDecoration`), usable for maps today and for cross-references, people, or glossary links tomorrow.

### 5.2 Why `RenderParagraph` Canvas Painting Beats `TextStyle.decoration`

| Criterion | `TextStyle.decoration` on `WordWidget` | `RenderParagraph` Range Painting (Recommended) |
| --- | --- | --- |
| **Multi-word continuity (*Sea of Galilee*)** | Breaks at every `SpaceWidget` gap | **Continuous solid hairline** across spaces using `_paintRange`'s line-run merger |
| **Exclude leading/trailing punctuation (`(Jerusalem)`, `Galilee,`)** | Forces splitting every punctuated word into `TextSpan` sub-runs | Trims punctuation cleanly using `RenderWord`'s existing `_textPainter.getBoxesForSelection` |
| **Exact line weight, baseline & opacity** | `TextDecoration.underline` thickness and offset vary by font and often collide with descenders | Crisp, pixel-consistent solid line (`strokeWidth = 1.0`, `primary` at very low alpha `~0.25–0.30`) positioned cleanly below the alphabetic baseline (`baseline + 2.5px`) |
| **Coexistence with `\wj`, `\add`, & Highlights** | Mutating `TextStyle` risks colliding with `segments` | Zero mutation of `WordWidget` styles; draws in the theme's `colorScheme.primary` at very low opacity |
| **Line wrapping & RTL** | Works per word | Reuses `RenderParagraph`'s existing top-down/left-right line grouping—handles wrapped multi-word phrases and RTL automatically |

### 5.3 Concrete API Additions to `package:scripture`

#### 1. Model (`lib/src/flutter/scripture_span.dart`)

```dart
enum SpanUnderlineStyle { none, solid, dotted, dashed }

class ScriptureSpan {
  const ScriptureSpan({
    required this.id,
    required this.startWordId,
    required this.endWordId,
    this.underlineStyle = SpanUnderlineStyle.solid,
    this.color,
    this.opacity = 0.28,
    this.thickness = 1.0,
    this.trimPunctuation = true,
  });

  /// Opaque caller identifier (e.g., serialized targetId or index into chapter links).
  final String id;
  final int startWordId;
  final int endWordId;
  final SpanUnderlineStyle underlineStyle;

  /// Explicit underline color (bsb passes `Theme.of(context).colorScheme.primary`);
  /// when null, falls back to the word's resolved text color * [opacity].
  final Color? color;
  final double opacity;
  final double thickness;
  final bool trimPunctuation;
}
```

#### 2. `RenderWord` Helper (`lib/src/flutter/word.dart`)

Expose a lightweight 10-line measurement helper on `RenderWord` (zero extra layout passes—reuses `_textPainter`):

```dart
/// Returns horizontal span (relative to this RenderWord's origin) and alphabetic
/// baseline for the word's inner text, optionally trimming leading/trailing punctuation.
({double left, double right, double baseline, Color color}) getUnderlineMetrics({
  bool trimLeadingPunctuation = false,
  bool trimTrailingPunctuation = false,
}) {
  final text = _text;
  var start = 0;
  var end = text.length;
  if (trimLeadingPunctuation) {
    while (start < end && _isLeadingPunct(text.codeUnitAt(start))) start++;
  }
  if (trimTrailingPunctuation) {
    while (end > start && _isTrailingPunct(text.codeUnitAt(end - 1))) end--;
  }
  final baseline = _textPainter.computeDistanceToActualBaseline(TextBaseline.alphabetic);
  final resolvedColor = _style.color ?? const Color(0xFF000000);
  if (start == 0 && end == text.length || start >= end) {
    return (left: 0.0, right: size.width, baseline: baseline, color: resolvedColor);
  }
  final boxes = _textPainter.getBoxesForSelection(
    TextSelection(baseOffset: start, extentOffset: end),
  );
  if (boxes.isEmpty) {
    return (left: 0.0, right: size.width, baseline: baseline, color: resolvedColor);
  }
  return (
    left: boxes.first.left,
    right: boxes.last.right,
    baseline: baseline,
    color: resolvedColor,
  );
}
```

*(Note: Also handle English possessives like `Jerusalem’s` / `Jerusalem's` cleanly—either trimming `'s`/`’s` when `trimTrailingPunctuation` is enabled or keeping it consistent across all names.)*

#### 3. `RenderParagraph` Faint Solid Underline Painting (`lib/src/flutter/paragraph.dart`)

Add `spans: List<ScriptureSpan>` to `ParagraphWidget` / `RenderParagraph`. In `paint()`, right after `defaultPaint(context, offset)` (so underlines remain subtly visible even over solid user highlight fills!):
1. For each `ScriptureSpan` whose `[startWordId, endWordId]` intersects the paragraph's words:
   - Collect per-word segments `(left, right, baselineY, color)` for words with `id >= startWordId && id <= endWordId` (applying `trimLeadingPunctuation` on `id == startWordId` and `trimTrailingPunctuation` on `id == endWordId`).
   - Group into visual line runs (same `baselineY` tolerance `< 5.0`), merging `left..right` across intermediate `SpaceWidget`s.
   - Paint a crisp, very faint solid hairline (`canvas.drawLine`, `strokeWidth: span.thickness`, `strokeCap: StrokeCap.round`) along each merged line run at `y = baselineY + 2.5`, using `(span.color ?? wordColor).withValues(alpha: span.opacity)` (where `bsb` passes `Theme.of(context).colorScheme.primary` at `~0.25–0.30` opacity).

#### 4. Unified Tap Conflict Resolution (`lib/src/usfm/flutter/usfm_widget.dart`)

> [!WARNING]
> **Subtle Tap Bug Prevented:** Today in `scripture/lib/src/usfm/flutter/usfm_widget.dart`, words with footnotes or notes attach a direct `WordWidget.onTap` (`TapGestureRecognizer`) **in addition to** `SelectableScripture.onWordTapped`. If a location word also has a footnote or note, `WordWidget`'s gesture recognizer would win the arena and bypass any `UsfmWidget`-level span check!

**Clean Fix in `UsfmWidget`:**
1. Add `spans: List<ScriptureSpan> = const []`, `onSpanTapped: ValueChanged<ScriptureSpan>?`, and generalize `AmbiguousTapCallback` (backwards-compatibly!) or add `onTapConflict`:
   ```dart
   class TapConflict {
     const TapConflict({
       required this.wordId,
       this.footnoteText,
       this.noteId,
       this.span,
     });
     final int wordId;
     final String? footnoteText;
     final String? noteId;
     final ScriptureSpan? span;
   }
   ```
2. Build a fast lookup map `_wordSpanMap: Map<int, ScriptureSpan>` for all `wordId`s in each span's `[startWordId..endWordId]`.
3. Route **both** `getWordTapCallback` and `SelectableScripture.onWordTapped` through a single `_dispatchWordTap(int wordId)` method:
   - Count active targets among `{footnoteText, noteId, span}`.
   - `count >= 2` → call `onTapConflict` (falling back to existing `onAmbiguousTapped` if only footnote+note are present).
   - `count == 1` → invoke the single corresponding callback (`onFootnoteTapped`, `onNoteTapped`, or `onSpanTapped`). Note: `onSpanTapped` does **not** fall through to `onWordTapped`, so tapping a location never triggers `bsb`'s distraction-free toggle!
   - `count == 0` → call `onWordTapped(wordId)`.
4. **Long-press selection & active selection:** Untouched! `SelectableScripture._handleTap` already clears active selection before invoking `onWordTapped`, and `getWordTapCallback` already checks `widget.selectionController.hasSelection`.

---

## 6. Angle 5: `bsb` App Integration, UX, Performance & Edge Cases

### 6.1 Asset Bundling & Lazy Caching

- **Asset Sync:** Bundle only what the BSB English app needs in `flutter_app/assets/maps/`:
  - `manifest.json`
  - `bundles/*.bundle.json` (all 7 maps = **457 KB**)
  - `i18n/en.json` (**14 KB**)
  - `themes/app-light.json`, `themes/app-dark.json` (**5.2 KB**)
  - **Total = ~476 KB uncompressed (~130 KB compressed in APK/IPA).**
- **Dependency:** Add `bible_maps` to `flutter_app/pubspec.yaml` (git or path dependency while pre-1.0, pub.dev once published).
- **`BibleMapRepository` (registered in `getIt`):** Lazily loads and caches `BibleMapBundle`, `BibleMapTranslations`, and `BibleMapTheme` in memory on first map tap. Parsing a 34–129 KB JSON bundle takes ~10–25 ms on first open and `< 1 ms` on subsequent opens.

### 6.2 Chapter Loading & Reader Integration (Always On)

Underlines for supported biblical locations are **always on** (no Settings toggle or `UserSettings`/`AppState` preference needed):
- `ChapterManager` ([chapter_manager.dart](../../flutter_app/lib/ui/text/chapter/chapter_manager.dart)): Extend `ChapterContent` with `List<MapLinkSpan> mapLinks` and fetch `_dbHelper.getChapterMapLinks(bookId, chapter)` concurrently inside `requestText()`'s existing `Future.wait([...])` alongside `getChapter`, `getHighlights`, and `getNotes`.
- `ChapterText`: Maps `content.mapLinks` to `List<ScriptureSpan>` with `underlineStyle: SpanUnderlineStyle.solid`, `color: Theme.of(context).colorScheme.primary`, and very low opacity (`~0.25–0.30`), passing them directly into `UsfmWidget(spans: ...)`.

### 6.3 Conflict Resolution UI (`AnnotationDisambiguationSheet`)

Extend [AnnotationDisambiguationSheet](../../flutter_app/lib/ui/text/annotation_disambiguation_sheet.dart) so each of the 3 tiles (`My Note`, `Translation Footnote`, `View on Map`) is rendered conditionally whenever present:
- Icon: `Icons.map_outlined` (or `Icons.place_outlined`)
- Title: `'View on Map'`
- Subtitle: e.g., `'Jerusalem — Judea and Galilee in the Time of Jesus'`

### 6.4 Full-Screen Map Modal (`BibleMapModalPage`)

Pushed via `Navigator.of(context).push(MaterialPageRoute(fullscreenDialog: true, ...))` using `material_ui`:

- **Theme Auto-Matching:** Inspect `Theme.of(context).brightness`:
  - `Brightness.dark` → `app-dark.json`
  - `Brightness.light` (including Light, Sepia, and light custom presets) → `app-light.json`
  - Match the `Scaffold.backgroundColor` to `mapTheme.background` (ocean/canvas color) for seamless edge-to-edge cartography.
- **Minimal Chrome Layout:**
  - Clean top overlay bar (or `AppBar` with subtle backdrop):
    - **Title:** Resolved place name (e.g., *Capernaum*, or *Emmaus (?)* with subtle *"Uncertain location"* caption if `confidence.isUncertain`).
    - **Subtitle:** Era map title (e.g., *Judea and Galilee in the Time of Jesus*).
    - **Actions:** Optional **Zoom Reset** icon (`Icons.zoom_out_map` / `Icons.center_focus_strong`, shown via `ListenableBuilder(listenable: _mapController)` when zoomed/panned) + **Close** button (`Icons.close`).
  - **Body:** `BibleMapWidget` with `controller: _mapController`, `initialFocusTargetId: link.featureId`, `showUncertain: true`, `variants: link.variantOverride`, `showFurniture: true`, and `onPlaceTap: null` (clean, minimal distraction—only the tapped location highlights).

### 6.5 Comprehensive Edge-Case Matrix

| Edge Case | How the Design Handles It |
| --- | --- |
| **Multi-word name wraps across lines** (*"Sea of\nGalilee"*) | `RenderParagraph` splits the underline into two clean baseline-aligned solid runs—one under *"Sea of"* and one under *"Galilee"*. |
| **Leading/trailing punctuation & quotes** (*"(Jerusalem),"*, *"“Bethlehem”"*, *"Galilee:"*) | `RenderWord.getUnderlineMetrics(trimLeadingPunctuation: ..., trimTrailingPunctuation: ...)` stops the underline strictly under word letters. |
| **Possessives** (*"Jerusalem’s"*, *"Egypt’s"*) | Either strip trailing `'s`/`’s` in `getUnderlineMetrics` or align via `UsfmParser` cleanly so `’s` is not awkwardly underlined. |
| **Inline footnote mid- or post-span** (`Jerusalem\f ... \f*,`) | `UsfmParser` assigns `Jerusalem` its own `wordId` and attaches `*` as a `FootnoteWidget` sibling inside `TextAtomWidget`. Since `RenderParagraph` only measures `RenderWord` children, `*` is never underlined, and tapping `Jerusalem` opens `AnnotationDisambiguationSheet` with *Translation Footnote* + *View on Map*. |
| **User highlight + Red-letter (`\wj`) + `\add` italics** | Underline paints *after* `defaultPaint` in `Theme.of(context).colorScheme.primary` at very low alpha (`~0.25–0.30`), keeping it subtle yet consistent across red letters, user highlights, all 7 presets (Light, Dark, Sepia, OLED, etc.), and custom themes. |
| **British localization (`BsbTextLocalizer`)** | Confirmed 1-to-1 word-count invariant; `BBCCCVVVWWW` IDs never shift. |
| **Disputed place tapped when `showUncertain` or variant differs** | `map_targets` stores `(variant_group, variant_value)`; modal forces `showUncertain: true` and `variants: {group: value}` so the chosen candidate is guaranteed visible with its `?`/hollow marker. |
| **Accessibility (`disableAnimations` / Screen Readers)** | When `MediaQuery.disableAnimationsOf(context)` is true, skip camera motion and open directly framed on the target with a calm fade highlight. Provide `Semantics` labels on Close / Reset / Map title. |
| **Screen rotation / macOS window resize** | `BibleMapWidget` recomputes child-to-viewport transform cleanly on `LayoutBuilder` constraint changes without crashing or stranding the camera off-screen. |
| **Other `UsfmWidget` call sites** (`_FootnoteDetailsDialog`, `PlaylistPresentationPage`, `PassageTrimDialog`) | `spans` defaults to `const []`—only `ChapterText` wires up `map_links`, keeping playlists and footnote popups clean. |

### 6.6 Whole-Bible Map & Location Integrity Test

Add an automated end-to-end integrity test (enforced both inside `database_builder`'s `verifyBuildIntegrity()` and as a Dart/Flutter test under `flutter_app/test/`) that validates **every single `map_targets` and `map_links` row across all 66 books / 1,189 chapters** against the actual bundled map assets:

1. **Every `map_id` exists:** Every distinct `map_id` referenced in `map_targets` exists in `flutter_app/assets/maps/manifest.json` and loads cleanly from `flutter_app/assets/maps/bundles/<map_id>.bundle.json` via `BibleMapBundle.fromJsonString`.
2. **Every `feature_id` exists on its target map:** Every `(map_id, feature_id)` pair in `map_targets` exists in that bundle's `targets` index (and resolves to a valid point, polygon, line, or label feature in the bundle).
3. **Every variant override is valid & visible:** Whenever `variant_group` / `variant_value` is set, `variant_group` exists in `bundle.variants` and `variant_value` is a listed option; rendering that map with `showUncertain: true` and `variants: {variantGroup: variantValue}` guarantees the target feature is visible.
4. **Every `map_links` span points to real BSB words:** Every `(book_chapter, start_word_id, end_word_id)` row references an existing `target_id`, has `start_word_id <= end_word_id` within `book_chapter`, and both word IDs exist in that chapter's unstripped `UsfmParser.parse()` word map (with zero overlapping spans).

---

## 7. Phased Implementation Roadmap

### Phase 0 — Full-Bible Place Scanner & 3-State Registry (`bsb/database_builder`)
1. Build a Dart CLI tool (`database_builder/bin/scan_places.dart`) that scans `database.db` (`interlinear` + BDB + Abbott-Smith + BSB USFM) against `bible-maps`'s feature list.
2. Emit the initial 3-state `places_registry.json` (`supported` / `known_unsupported` / `unknown`) plus generated reports:
   - `database_builder/reports/known_unsupported_places.json` & `.md`
   - `database_builder/reports/future_maps_roadmap.md`
3. Curate a rock-solid **Phase-1 starter subset** (`"phase1": true`, e.g., 40–80 unambiguous high-impact cities, mountains, rivers, seas, and regions across the Gospels, Acts, and major OT narratives) and add automated disambiguation regression tests (e.g., Syrian vs. Pisidian Antioch, Bethany vs. Bethany beyond the Jordan, Succoth Egypt vs. Gilead, person vs. place *Judah*).

### Phase 1 — `bible-maps` & `flutter_bible_maps` Upgrades
1. **`bible-maps`:**
   - Add target-to-geometry resolver (`lake_*`, multi-segment rivers, borderless regions/seas) and emit `targets` in `scripts/build-bundles.ts`.
   - Document `targets` in `docs/BUNDLE_FORMAT.md` and validate in `scripts/validate.ts`.
   - Emit `featureIndex` in `manifest.json` during `npm run build` / `package:release`.
2. **`flutter_bible_maps`:**
   - Parse `BibleMapTarget` in `lib/src/models.dart`.
   - Implement `BibleMapController`, scale-aware `Matrix4` framing math (with edge clamping & gesture interruption), and `_HighlightOverlayPainter` (point ripple+ring, polygon fill+outline, river glow, label pill).
   - Add unit tests for zoom-matrix math across all 7 bundle scales and widget tests for animation cancellation & `disableAnimations`.

### Phase 2 — `package:scripture` First-Class Spans
1. Add `ScriptureSpan` model and `RenderWord.getUnderlineMetrics()`.
2. Add faint solid underline rendering to `RenderParagraph` (supporting multi-word line merging, punctuation trimming, RTL, and custom primary-color + low-opacity styling).
3. Unify tap dispatch in `UsfmWidget` with `TapConflict` / `onSpanTapped`.
4. Add unit + widget tests covering multi-word wrapping, punctuation trimming, footnote/note/span 2-way and 3-way tap conflicts, and selection-clear precedence.

### Phase 3 — `bsb` End-to-End Integration
1. Add `map_targets` & `map_links` tables to `database_builder`, populate from the Phase-1 `supported` subset, bump `Schema.databaseVersion` (`41` → `42`), and rebuild `database.db`.
2. Sync `bible-maps` bundles, `en.json`, and `app-light`/`app-dark` themes into `flutter_app/assets/maps/` (~476 KB).
3. Extend `AnnotationDisambiguationSheet` with the optional `"View on Map"` tile.
4. Wire `ChapterManager` (`DatabaseHelper.getChapterMapLinks`) → `ChapterText` → `UsfmWidget.spans` (always on, faint solid `colorScheme.primary` underline) → `BibleMapModalPage` (full-screen, light/dark matched, overview → zoom → brief highlight pulse).
5. Add the **whole-Bible integrity test** (Section 6.6) in `database_builder` and `flutter_app/test/` asserting every `map_id`, `feature_id`, variant, and `BBCCCVVVWWW` span across the entire Bible is valid against the bundled map assets.
6. Verify across iOS, Android, and macOS (Light, Dark, Sepia, British English mode, VoiceOver/reduce-motion).

### Phase 4 — Progressive Expansion Loop
1. Author new maps in `bible-maps` following the data-driven priority order (`jerusalem-nt`/`ot` → `monarchy`/`twelve-tribes` town & region enrichment → `seven-churches-asia` → `galilee-ministry` → `wider-biblical-world`).
2. Graduate remaining dual person/territory names (*Judah*, *Israel*, *Benjamin*, *Dan*, *Samaria*) with audited verse-level rules.
3. Re-run `sync_maps` + `database_builder` to automatically promote `known_unsupported` entries to `supported` with zero Flutter code changes!
