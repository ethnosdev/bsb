# Design Doc: Updating `bsb` to the Newest BSB USFM Text

Status: **Proposed (Ready to Implement)**  
Date: 2026-12-09  
Scope: `bsb` repository (`database_builder`, `flutter_app`, `docs`) + dependency bump on sibling `scripture` package (`../scripture`).  
Companion doc: [scripture_add_tag_support.md](./scripture_add_tag_support.md).

---

## 1. Finalized Design Decisions

1. **Map `\lf` → `\pmo` in `database_builder` (no `scripture` `ParagraphFormat` change):** Normalize or map `\lf` to `ParagraphFormat.pmo` inside `database_builder/lib/src/bsb_table.dart` so `database.db` and the `scripture` package continue using `pmo` unchanged.
2. **Support `\add ... \add*` in `scripture` and `bsb`:** Preserve `\add` / `\add*` tags in `database.db`, render added words italicized in `scripture` (including when nested inside `\wj ... \wj*`, with reverse italics inside already-italic `\d` paragraphs), and preserve balanced `\add` / `\add*` tags in `flutter_app`'s playlist passage trimmer.
3. **Clean up whitespace and quote artifacts in `database_builder`:** In `_normalizeUsfmLine` (before any `\wj` early return), unwrap the 57 chapter-opening `\add “\add*` spans, strip the 59 bare `’’` quote-validation artifacts, trim trailing spaces before `\add*` (208 occurrences), insert missing spaces after `\f*` before `\add`/`\wj`/`[a-zA-Z]`, and clean main-text punctuation/double-space artifacts while protecting `\f ... \f*` footnotes and both `. . .` and `...` ellipses.
4. **Use upstream `bsb_tables.tsv` directly:** Replace the manual Excel → sort → CSV export workflow by storing `database_builder/bsb_tables/bsb_tables.tsv` directly from upstream (keeping its native `BSB Sort` order so future `git diff`s stay minimal), sorting rows by `(Heb Sort, Greek Sort, BSB Sort)` inside `database_builder` at build time, and normalizing ` ,` → `,` in `_cleanEnglish` so **no manual edits** are required to `bsb_tables.tsv`.

---

## 2. Upstream USFM Changes & Impact (`bsb2usfm` v5.24)

| Change | Repo (`bsb_usfm`) | Upstream (`bsb_usfm` v5.24) | Action Required |
|---|---|---|---|
| `\usfm 3.1` header | 66 | 0 | Already ignored by `bsb_table.dart`. |
| `\mt2` + `\mt1` | 66 `\mt2` | 0 `\mt2` (merged into `\mt1`) | Already ignored by `bsb_table.dart`. |
| `\pmo` → `\lf` | 233 `\pmo` | 233 `\lf` | Map `\lf` → `pmo` in `bsb_table.dart`; no `scripture` `ParagraphFormat` change. |
| `\add` / `\add*` | 0 | 19,771 spans (2,174 inside 1,264 `\wj` spans; 7 on `\d \v 1`; 57 `\add “\add*`) | Add `\add` support in `scripture` + `passage_trim_helper.dart` + `_normalizeUsfmLine` cleanup. |
| `\wj` / `\wj*` tags | 1,420 spans | 2,302 spans (+882) | Re-verify `_normalizeUsfmLine` (`MRK 7:34` `\wj*).`) and word counts (`BBCCCVVVWWW` IDs). |
| `\ref` in footnotes/`\r` | 3,283 spans | 3,614 spans (+331) | Verify `HEB` 11:30 (`\r (Joshua–Malachi)` removed). `1PE` 3:1 & `EPH` 5:21 need **no manual edit** (`bsb_table.dart` strips `\|.*?\ref*` and `chapter_manager.dart` parses `Song of Solomon 1:1–17`). |
| Empty `\q1` / `\p` / `\ft` | 11,628 `\q1` | 11,563 `\q1` (-65) | Empty lines already skipped. |
| `vvv` artifacts | Fixed locally | 0 | Fixed upstream; keep defensive guard in `_normalizeUsfmLine` and tests. |
| `[’’]` → `’’` | 59 `[’’]` (stripped at build) | 0 `[’’]`, 59 bare `’’` (incl. 4 `’’’`) | Update `_normalizeUsfmLine` and `database_test.dart` to strip/check `’’`. |
| Stray punctuation & spacing | 283 `" ,"` (incl. footnotes) | 265 `" ,"` (263 in `\ft ,`, 2 main-text) + 208 ` \add*` + 3 stray ` .` + 4 ` ”` + 2 `‘ ` + 1 `“ ` + 3 `\f*` missing space + ~166 main-text double spaces | Clean main text in `_normalizeUsfmLine` while protecting `\f ... \f*` footnotes and both `. . .` and `...` ellipses. |
| Other upstream text edits | — | Brackets added (`1CH 1:17`, `DEU 32:43`) / removed (`EXO 38:28`, `JDG 16:14`); 9 verses gained space before `\f` | Expected upstream edits; space before `\f` is harmless in `UsfmParser`. |
| Habakkuk 3:19 | Fixed locally (`\b` + `\d`) | `\d` without `\b` | Manually add `\b` above `\d` in `HAB.usfm` (or verify rendering). |
| Judges 1:6 | Fixed locally | `\p` still mid-verse 6 | Manually move `\p` to start of verse 6 in `JDG.usfm`. |
| Jeremiah 22:24 | Fixed locally | Still `evenif` | Fix `evenif` → `even if` in `JER.usfm` (and guard in `_normalizeUsfmLine`). |

---

## 3. Changes in the `bsb` Repository

### A. `database_builder/lib/src/bsb_table.dart`
1. **Map `\lf` to `pmo`:**
   - In `createBsbTable` (`switch (marker)`), normalize `'lf'` to `'pmo'` (or handle `case 'lf':` by setting `format = ParagraphFormat.pmo` and passing `'pmo'` into `_shouldInsertBreak` / `oldMarker`) so `database.db` stores `'pmo'` and break insertion behaves identically to before.
   - No changes needed to `ParagraphFormat` in `scripture`.
2. **Update `_normalizeUsfmLine` (running non-`\wj` normalizations *before* `if (!line.contains(r'\wj')) return line;`):**
   - **Strip `’’` (and `[’’]`):** Replace `[’’]` and `’’` (two consecutive U+2019 characters—verified all 59 are quote-validation artifacts; the 4 lines ending in `’’’` at `DEU 27:26`, `EXO 20:26`, `EZK 45:17`, `JOB 4:21` cleanly reduce to a single closing `’`).
   - **Keep `vvv` stripping** as a defensive guard (and optionally guard `evenif` → `even if`).
   - **Unwrap chapter-opening `\add “\add*`:** Replace `\add “\add*` with `“` (all 57 occur at `\v 1`, e.g., `MAT 20:1`, `DAN 11:1`, `EXO 21:1`).
   - **Trim trailing space before `\add*` first:** `r' +\\add\*'` → `\add*` (208 occurrences, e.g. `\add his role \add*.` → `\add his role\add*.`). Running this before punctuation-spacing cleanup automatically resolves `ROM 11:3` (`as well ”`), `1CO 3:5` (`his role .`), `1CO 5:12` (`church ?`), `1TH 4:13` (`death ,`), and `2CO 8:20` (`gift .`).
   - **Normalize leading comma inside `\add`:** Move leading `,` inside `\add , ...` outside (`Jeshaiah \add , Shimei\add*,` → `Jeshaiah, \add Shimei\add*,`; `David\add , saying\add*,` → `David, \add saying\add*,`).
   - **Insert missing space after `\f*`:** When `\f*` is immediately followed by `\add`, `\wj`, or `[a-zA-Z]` (`1SA 1:20` `\f*\add saying,\add*`, `ACT 26:14` `\f*\wj ‘Saul`, `JDG 16:14` `\f*Then`), insert a space so words/tags don't glue together.
   - **Normalize main-text punctuation/quote whitespace (protecting `\f ... \f*` footnotes and ellipses):**
     - Split or mask `\f ... \f*` spans first so the 1,655 valid footnote `\ft ,` / `\ft ;` / `\ft .` / `\ft )` sequences are untouched.
     - Collapse spaces before `,`, `;`, `:`, `?`, `!`, `”`, `)` in main text.
     - Collapse space before a single `.` only when NOT part of `. . .` **or** `...` ellipses (e.g., `r'(?<!\.) \.(?!\.| \.)'` fixes `1CH 23:3` `38,000 .`, `REV 7:8` `12,000 .`, `REV 13:18` `666 .` while preserving `EPH 3:14` `... for` and `MRK 11:32` `...”).`).
     - Collapse stray spaces after opening quotes/parens (`“ \add` → `“\add`, `‘ I` → `‘I`, `“ Blessed` → `“Blessed`).
     - Collapse multiple spaces between words (`  +` → ` `) on verse lines (preserving single spaces after markers).
   - **Update `\wj` normalization:**
     - Include `.` in the trailing-punctuation shift regex (`r'\\wj\*([”\)?.]+)'` instead of `r'\\wj\*([”\)?]+)'`) to catch `MRK 7:34` (`\wj “Be opened!”\wj*).`).
     - Keep `\wj \v N` and splitting across `\v`. Since `\add` never crosses `\v` in the upstream files, splitting `\wj` at `\v` will not split an `\add` span.

### B. `database_builder` TSV Loader, Sorting & `interlinear_table.dart`
Upstream ships `bsb_tables.tsv` sorted by `BSB Sort` (column 2), whereas `createInterlinearTable` relies on `(Heb Sort, Greek Sort)` order because `VerseId` (column 12) appears on the first row of each verse in original-language order and row insertion order sets sequential `id`s.

1. **Shared loader & sorter (`database_builder/lib/src/bsb_tables_loader.dart` or helper in `interlinear_table.dart`):**
   - Define `const bsbTablesPath = 'bsb_tables/bsb_tables.tsv';` in one place.
   - Provide `List<List<String>> loadSortedBsbTableRows({String path = bsbTablesPath})` that:
     - Reads the TSV, skips the header row, and splits each line on `\t`.
     - Sorts rows by `(double.parse(row[0]), double.parse(row[1]), double.parse(row[2]))` (`Heb Sort`, `Greek Sort`, then `BSB Sort` as tie-breaker). Using `double.parse` is required because `Heb Sort` contains fractional keys such as `'8132.5'` (all 754,647 rows parse cleanly as `double` and reproduce the exact 31,085-verse order of `bsb_tables.csv`).
     - Re-uses this single sorted row list across `createForeignTables` and `createInterlinearTable` in `create_database.dart` (avoiding reading/splitting the 754k-row file twice).
2. **Update all existing `'bsb_tables/bsb_tables.csv'` callers:**
   - `database_builder/lib/src/interlinear_table.dart` (lines 11, 92) — use the pre-sorted row list passed from `create_database.dart`.
   - `database_builder/lib/src/interlinear_text.dart` (line 4) — **must use `loadSortedBsbTableRows()`**, because it stops on `language == 'Greek'` and streams Hebrew verses in original order.
   - `database_builder/lib/src/utils/interlinear_utils.dart` (lines 4, 27, 49, 69)
   - `database_builder/lib/src/utils/transliterate_utils.dart` (lines 37, 74, 115)
   - `database_builder/test/hebrew_transliterate_benchmark_test.dart` (line 7 — update filename & skip message to `bsb_tables.tsv`)
3. **Normalize stray ` ,` in `interlinear_table.dart` (`_cleanEnglish`):**
   - Update `_cleanEnglish` to normalize ` ,` → `,` (i.e. `.replaceAll(' ,', ',')`). There are 20 ` ,` glosses in `bsb_tables.tsv` column 18 (`Numbers 24:11` `Therefore , flee`, `Leviticus 7:9` `Likewise , every`, `1 Samuel 8:19`, `2 Samuel 5:7`, `1 ,700`, etc.); normalizing in `_cleanEnglish` fixes all 20 automatically without needing any manual edits to `bsb_tables.tsv`.

### C. `database_builder/lib/src/verse_search_table.dart`
- `cleanVerseText` already strips `\\[a-zA-Z0-9*]+`, so `\add` and `\add*` are stripped cleanly during FTS indexing.
- Update `_footnoteRegex` replacement callback (line 12) to also insert `' '` when `match.input[match.end]` is `\` (e.g., `\f*\add saying,\add*` or `\f*\wj ‘Saul`), not just `[a-zA-Z]`.
- Verify `WHERE format NOT IN (...)` (`'s1', 's2', 'r', 'd', 'ms', 'mr', 'b', 'qa'`)—`pmo` (from `\lf`) is biblical text, so it remains included in search indexing.

### D. `database_builder/bsb_usfm/*.usfm` & `bsb_tables/bsb_tables.tsv`
1. Copy the updated USFM files from `database_builder/update/bsb_usfm/` into `database_builder/bsb_usfm/`.
2. Apply remaining manual USFM fixes (until fixed upstream):
   - `JDG.usfm` 1:6: move `\p` to the beginning of verse 6.
   - `HAB.usfm` 3:19: add `\b` on the line above `\d For the choirmaster. With stringed instruments.`.
   - `JER.usfm` 22:24: `evenif` → `even if`.
3. Replace `database_builder/bsb_tables/bsb_tables.csv` with `database_builder/update/bsb_tables.tsv` at `database_builder/bsb_tables/bsb_tables.tsv` (kept in its native `BSB Sort` order; no manual edits required).
4. Delete the temporary `database_builder/update/` directory once copied (it is not in `.gitignore` and holds an 85 MB duplicate `bsb_tables.tsv`).

### E. `database_builder/test/database_test.dart`
- **Update existing tests that change with `\add`:**
  - `zero rows where text starts with a non-wj backslash marker` (line 342): allow `\add%` as well (1,464 rows start with `\add`).
  - `Matthew 5:15 has properly formatted Words of Jesus` (lines 378–389): update `contains('Neither do people light a lamp')` to account for `Neither do \add people\add* light a lamp` (e.g., check `cleanVerseText(text)` or assert the `\add people\add*` markup directly).
  - Update the `[’’]` test to assert **0 rows** containing either `[’’]` or `’’` (`U+2019 U+2019`).
- **Add new integrity tests:**
  - `pmo` rows exist (233, mapped from `\lf`) and zero `'lf'` format rows exist in `bible`.
  - `\add` and `\add*` tags are balanced within every row in `bible`, zero `\add “\add*` rows remain, and zero `\add` tags appear in `verses_search`.
  - Zero rows in `bible` (after stripping `\f ... \f*` footnotes and excluding `. . .` and `...` ellipses) have stray punctuation spacing (` ,`, ` ?`, ` !`, ` ;`, ` :`, ` ”`, ` )`, stray ` .`, `‘ `, `“ `), or `\f*` immediately followed by `[a-zA-Z\\]`.
  - Repaired verses (Gen 35:18, Num 24:11, Jdg 1:6, Jer 22:24, Hab 3:19, Job 16:22, Luk 9:33, Act 4:36) remain clean.
  - Interlinear table built from sorted `bsb_tables.tsv` preserves exact verse coverage (31,085 verses), monotonic references, Genesis 35:18 (`him`, not `vvv him`), and Numbers 24:11 (`Therefore, flee`).

### F. `flutter_app` Updates
1. **`pubspec.yaml`** (both `database_builder/pubspec.yaml` and `flutter_app/pubspec.yaml`): bump `scripture:` to `^0.17.0` (use `dependency_overrides` pointing to `../../scripture` while developing locally, then switch back to version constraint after publishing `scripture`).
2. **`flutter_app/lib/ui/playlists/widgets/passage_trim_helper.dart`:**
   - Update `trimPassageLines` (lines 146–249) to track both `wjOpen` and `addOpen` explicitly as state booleans across tokens (fixing the existing `!keptTokens.contains(r'\wj')` / `!keptTokens.contains(r'\wj*')` bug, which fails whenever a verse has multiple `\wj` or `\add` spans).
   - Keep word tokenization aligned 1-to-1 with `UsfmParser.getWords` (1 whitespace-delimited chunk = 1 `wordId`) and preserve inline `\wj`/`\add` tags within kept chunks without using `keptTokens.join(' ')` to insert stray spaces around tags and punctuation (`\add word\add* ,`). When closing both open spans at the end of a trimmed slice, close `\add*` before `\wj*`.
   - Add unit tests in `flutter_app/test/passage_trim_helper_test.dart` covering `\add`, nested `\wj` + `\add`, and multi-span verses.
3. **`flutter_app/lib/ui/playlists/playlist_presentation_page.dart`:**
   - In `stripFootnotesFromLines` (line 35), defensively insert `' '` when `\f*` is immediately followed by `\` (e.g., `\f*\add` or `\f*\wj`), matching `cleanVerseText`.
4. **`flutter_app/lib/ui/playlists/widgets/passage_range_picker_dialog.dart`:**
   - `cleanPassagePreview` uses `cleanVerseText`, which strips `\\[a-zA-Z0-9*]+`—already strips `\add` / `\add*`. `headingFormats` excludes titles/headers, so `ParagraphFormat.pmo` continues to be treated as verse text automatically.
5. **`flutter_app/lib/infrastructure/bsb_text_localizer.dart`:**
   - Verify `BsbTextLocalizer.localize` handles `\add` / `\add*` boundaries without corrupting word matching (e.g., `\add color\add*` → `\add colour\add*`, and `\add` tags don't interfere with contextual phrase patterns). Add a test in `flutter_app/test/bsb_text_localizer_test.dart`.
6. **`flutter_app/assets/database/database.db` & `flutter_app/lib/infrastructure/database.dart`:**
   - Copy rebuilt `database_builder/database.db` → `flutter_app/assets/database/database.db`.
   - Increment `_databaseVersion` (34 → 35).
7. **`flutter_app/lib/ui/about.dart` & `CHANGELOG.md`:**
   - Update `"BSB text: ..."` printing/date in `about.dart`.
   - Record the USFM update and fixes in `CHANGELOG.md`.

### G. Documentation Updates
- **`docs/howto_update_bsb_text.md`:**
  - Replace the Excel / manual sort / CSV export instructions under `## Prepare translation tables` with downloading `bsb_tables.tsv` directly to `database_builder/bsb_tables/bsb_tables.tsv` (noting that `database_builder` sorts by `(Heb Sort, Greek Sort, BSB Sort)` and normalizes ` ,` → `,` automatically at build time, so no manual TSV edits are needed).
  - Update `Known errors:` for USFM (remove Gen 35:18, Num 24:11, Luk 9:33, Act 4:36; update Hab 3:19 to only `\b` above `\d`; keep Jdg 1:6 and Jer 22:24; document `’’`, `\add`, `\lf` → `pmo` mapping, and whitespace cleanup).
- **`database_builder/bsb_tables/README.md`:** Replace the outdated warning about manually sorting in Hebrew/Greek order with a note that `bsb_tables.tsv` is kept in native `BSB Sort` order and sorted automatically at build time.
- **`database_builder/lib/src/utils/paratext_markers.md`:** Note that upstream `\lf` (233) maps to `pmo` in the DB, document `\add` / `\add*`, and update marker counts.

---

## 4. Verification Plan
1. Run `flutter test` in `../scripture`.
2. Run `dart run bin/main.dart` and `dart test` in `database_builder/`.
3. Diff `verses_search` text (and word counts per `BBCCCVVV` verse) between old and new `database.db` to confirm no unintended text/word-ID changes affect audio timings or existing user highlights.
4. Run `flutter test` in `flutter_app/` (noting `flutter_app/test/bsb_text_localizer_test.dart` runs a full 31,086-verse `UsfmParser.getWords` word-ID audit against `flutter_app/assets/database/database.db`).
5. Manually inspect key chapters in the app: Genesis 1 (`\lf` → `pmo`), Psalm 9:1 (`\d` with `\add` reverse italics), 1 Samuel 13:1 (`forty-\add*two`), Matthew 20:1 (unwrapped `\add “\add*`), Revelation 2–3 (`\lf` → `pmo` + `\wj` + `\add`), 1 Corinthians 3 (`\add` punctuation), Judges 1:6, Habakkuk 3:19, Jeremiah 22:24, Job 16:22, and British spelling mode on passages with `\add`.
