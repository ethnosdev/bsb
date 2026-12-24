# Search Bug Report: Romans 11:20, FTS4, and Bundled SQLite / FTS5

**Date:** 2026-12-24  
**Scope:** `flutter_app` search (`verses_search`), `sqflite` / `sqlite3` configuration, and future FTS5 evaluation

---

## Executive Summary

A user reported three search failures for **Romans 11:20** when the **Exact** toggle was off:

- `broken unbelief` (Exact OFF) → 0 results
- `broken off` (Exact ON/OFF) → showed Romans 11:20 only with Exact ON
- `broken off because of unbelief` (Exact ON/OFF) → showed Romans 11:20 only with Exact ON

**Root cause:** `DatabaseHelper.searchVerses` joined multi-word FTS4 clauses with an explicit uppercase `' AND '`. On SQLite builds compiled **without** `SQLITE_ENABLE_FTS3_PARENTHESIS` (typically stock Android), FTS4 uses **Standard Query Syntax**, where `AND` is not a boolean operator—it is searched as the literal word `"and"`. Romans 11:20 does not contain the word `"and"`.

**Fix:** Non-OR clauses are now joined with a space (FTS4 implicit AND), which works identically across Standard and Enhanced FTS4 query syntax. Clauses containing ` OR ` continue to use SQL `INTERSECT`. No database rebuild or version bump was required.

---

## 1. Root Cause Analysis

### FTS4 Standard vs. Enhanced Query Syntax

SQLite's FTS3/FTS4 `MATCH` parser behaves differently depending on the compile-time macro `SQLITE_ENABLE_FTS3_PARENTHESIS`:

| Feature | Standard Query Syntax (flag **OFF**) | Enhanced Query Syntax (flag **ON**) |
| --- | --- | --- |
| Space-separated terms (`broken* unbelief*`) | Implicit **AND** | Implicit **AND** |
| Explicit `AND` (`broken* AND unbelief*`) | **Literal word `"and"`** | Explicit **AND** |
| `OR` operator | Supported (binds tighter than space) | Supported |
| Parentheses `()` & explicit `NOT` | Not supported | Supported |

### Why every symptom matched

Romans 11:20 reads:

> *"That is correct: They were broken off because of unbelief, but you stand by faith. Do not be arrogant, but be afraid."*

It contains no literal `"and"`:

| Query | Exact | Previous FTS4 `MATCH` (US mode) | Result on Standard FTS4 |
| --- | --- | --- | --- |
| `broken unbelief` | OFF | `broken* AND unbelief*` | **0 results** (requires `"and"`) |
| `broken off` | ON | `"broken off*"` | **Finds Rom 11:20** (no `AND`) |
| `broken off` | OFF | `broken* AND off*` | Returns only the 12 verses with `"and"`; drops the 5 without `"and"` (Gen 17:14, Job 17:11, Jer 28:12, Rom 11:19, **Rom 11:20**) |
| `broken off because of unbelief` | ON | `"broken off because of unbelief*"` | **Finds Rom 11:20** (no `AND`) |
| `broken off because of unbelief` | OFF | `broken* AND off* AND because* AND of* AND unbelief*` | **0 results** (requires `"and"`) |

**British spelling mode was affected too:** Because `offense` already starts with `off`, `BsbTextLocalizer.expandFtsToken('off', isPrefix: true)` returns `['off']` without adding an `OR` term. As a result, `broken off` (Exact OFF) in UK mode went through the exact same `clauses.join(' AND ')` path instead of `INTERSECT`.

### Why local tests didn't catch it

`sqflite` uses each OS's built-in SQLite library:

- **macOS** (where `flutter test` runs) compiles SQLite **with** `ENABLE_FTS3_PARENTHESIS` (confirmed via `PRAGMA compile_options`).
- **iOS** system SQLite generally enables extended FTS features.
- **Android** system SQLite is typically compiled **without** `SQLITE_ENABLE_FTS3_PARENTHESIS`, silently reverting to Standard Query Syntax.

---

## 2. Fix Implemented & Verification

No `CHANGELOG.md` edit or version bump was included in this change.

### Code changes

1. **[database.dart](../flutter_app/lib/infrastructure/database.dart#L1028-L1080):**
   - Extracted `@visibleForTesting` `DatabaseHelper.buildFtsSubquery(List<String> clauses)`.
   - Replaced `clauses.join(' AND ')` with `clauses.join(' ')` (FTS4 implicit AND) for non-OR clause lists.
   - Kept SQL `INTERSECT` for multi-clause queries where any clause contains `' OR '`.
   - Added a comment explaining why explicit `AND` must not be used.
2. **[bible_search_localization_test.dart](../flutter_app/test/bible_search_localization_test.dart#L131-L181):**
   - Added unit tests for `DatabaseHelper.buildFtsSubquery` asserting that no uppercase `\bAND\b` operator is emitted for US/UK and Exact ON/OFF variants, verifying both the implicit-AND path (`broken unbelief`, UK `broken off`) and the `INTERSECT` path (UK `burnt offering`).
3. **[bible_search_localization_test.dart](../flutter_app/test/bible_search_localization_test.dart#L886-L945):**
   - Added integration tests against the bundled `database.db` confirming Romans 11:20 (`45011020`) is returned for `broken unbelief` (Exact OFF), `broken off` (Exact ON and OFF—all 17 matches including Gen 17:14 without `"and"`), and `broken off because of unbelief` (Exact ON and OFF), in both US and UK spelling modes.

### Verification results

- `cd flutter_app && flutter test test/bible_search_localization_test.dart test/bible_search_service_test.dart test/search_page_test.dart` → **70/70 passed**.
- **Caveat:** Because macOS SQLite enables `ENABLE_FTS3_PARENTHESIS`, the unit test is what enforces the no-`AND` contract. Testing on an Android device or emulator before release is still recommended to confirm end-to-end.

---

## 3. Why `hooks.user_defines.sqlite3.source: system` Exists

Both `pubspec.yaml` files contain:

```yaml
hooks:
  user_defines:
    sqlite3:
      source: system
```

- `package:sqlite3` (v3.x) uses a Dart build hook that **downloads and bundles its own native `libsqlite3`** by default. Setting `source: system` opts out and uses the OS SQLite instead.
- **How it got here:**
  1. Commit `d59671e` (*"fix sqflite on Android"*) switched `verses_search` from **FTS5 → FTS4** (since Android's system SQLite lacked FTS5) and added `source: system` to [database_builder/pubspec.yaml](../database_builder/pubspec.yaml).
  2. Commit `07bd452` (*"British English spelling option"*) added `sqflite_common_ffi` to `dev_dependencies` in [flutter_app/pubspec.yaml](../flutter_app/pubspec.yaml#L44-L49), pulling `sqlite3` (3.9.3) in transitively, and added the same hook block.
- **Should it be removed?**
  - **No, while using `sqflite`.** `flutter_app/lib/` has zero `package:sqlite3` imports—runtime database calls on Android/iOS go through `sqflite`, which always uses the OS SQLite. Removing `source: system` would bundle `libsqlite3` (~1.2–1.5 MB/ABI), slow builds, and require network access during the hook without changing runtime behavior.
  - **Yes, only if** the app migrates off `sqflite` to `package:sqlite3` or **Drift** using its bundled SQLite build.

---

## 4. Future Option: Bundled SQLite + FTS5 (with or without Drift)

### Would switching to Drift alone fix this?

**No.** Drift does not rewrite raw FTS `MATCH` strings. What eliminates OS-level SQLite differences is **bundling SQLite** instead of using the OS SQLite:

- Drift + system SQLite (`drift_sqflite` or keeping `source: system`) → **same problems** on Android.
- Drift (or `package:sqlite3` directly) + bundled SQLite → **eliminates platform mismatches**, and makes **FTS5** available everywhere.

### Benefits of Bundled SQLite

- **Identical SQLite everywhere:** Android, iOS, macOS, and `flutter test` run the exact same SQLite version and compile flags.
- **No dependency on aging Android OS SQLite:** Controls version and unlocks modern features (`RETURNING`, `UPSERT`, `STRICT` tables, window functions, JSON/math functions, query planner fixes).
- **Lower overhead on large reads (via FFI):** `sqflite` marshals every row across the Dart ↔ Java/Obj-C MethodChannel. Large queries in this app (e.g., `not` = 5,244 verses, `and` = >19,000 verses) benefit from direct `dart:ffi` access on a background isolate.
- **Unified database layer:** No split between `sqflite` (mobile) and `sqflite_common_ffi` (desktop/tests).

### Benefits of FTS5 over FTS4

- **Native full query syntax:** `AND`, `OR`, `NOT`, parentheses `()`, prefix `*`, and phrases work natively without compile-flag quirks like `SQLITE_ENABLE_FTS3_PARENTHESIS`.
  - Removes the need for the `INTERSECT` workaround when grouping `(burnt OR burned) offering*`.
  - Enables optional user features like exclusions (`faith NOT works`) or grouping (`(grace OR mercy) peace`).
- **Built-in `NEAR(a b, N)` proximity search:** Useful for Bible study (words within *N* tokens of each other).
- **Built-in `bm25()` relevance ranking:** Enables optional "Most relevant" sorting alongside canonical book/chapter/verse order.
- **Improved prefix & index tuning:** Native `prefix='2 3 4'` indexing for search-as-you-type, plus `detail=` / `columnsize=0` controls.
- **Better Unicode/diacritic handling:** Improved `unicode61` tokenizer (including `remove_diacritics 2`).
- **Optional Porter stemming:** Built-in English word-form matching (e.g., `believe`/`believed`/`believing`/`believes`), though irregular verbs like `break`/`broken` are not covered.
- **Active maintenance:** FTS5 is actively developed by SQLite; FTS3/4 are effectively in maintenance mode.

### Binary Size Impact

| Platform | Delivery Type | Approx. Size Added |
| --- | --- | --- |
| **Android** | App Bundle (`.aab`) / Split APK | **~1.2–1.5 MB** (single ABI per device) |
| **Android** | Universal APK (3 ABIs) | **~3.5–4.5 MB** |
| **iOS** | App Store (App Thinning, `arm64`) | **~1.2–1.8 MB** |

*(For reference, the bundled [database.db](../flutter_app/assets/database/database.db) is ~60 MB, so the native library adds roughly 2–3%.)*

### Caveats (What Bundled SQLite + FTS5 Does *Not* Solve Automatically)

- **Migration effort:** Requires moving `flutter_app` off `sqflite`, removing `source: system` from `flutter_app/pubspec.yaml`, rebuilding `database.db` with `USING fts5(...)`, and bumping `databaseVersion`.
- **BSB-specific logic remains:** `BsbTextLocalizer` (US↔UK spelling expansion) and `SearchQueryParser` (punctuation, apostrophes, hyphens) are still needed.
- **Contentless FTS5 limits:** Keeping `content=""` still disallows SQLite's `highlight()`, `snippet()`, and full `integrity-check`—Dart-side lazy highlighting stays as-is.
- **Stemming limits:** FTS5's built-in Porter stemmer does not handle irregular English verbs (`break`/`broken`, `speak`/`spoken`).

---

## 5. Comparison Summary

| Option | Fixes Rom 11:20 Bug | Binary Size Impact | DB Rebuild Needed | Extra Capabilities |
| --- | --- | --- | --- | --- |
| **Implicit AND (`clauses.join(' ')`) — *Implemented*** | Yes | 0 MB | No | None; minimal, zero-risk fix |
| **Always use SQL `INTERSECT`** | Yes | 0 MB | No | Slightly slower (N queries for N words) |
| **Bundled SQLite + FTS5 (`sqlite3` or Drift)** | Yes | ~1.2–1.5 MB/ABI | Yes (+ version bump) | Cross-platform parity, FFI perf, `bm25()`, `NEAR`, native `AND`/`OR`/`NOT`/`()` |

**Recommendation:** Ship the implemented `clauses.join(' ')` fix now (and verify on Android). Consider migrating to bundled SQLite + FTS5 later only if you want guaranteed cross-platform SQLite parity, relevance ranking, proximity/boolean search, or FFI performance.
