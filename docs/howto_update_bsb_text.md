# How to update the text of the BSB

Occasionally, the BSB team makes minor revisions to the text of the BSB. These should be incorporated into the app database.

## Check for updates

The CHANGELOG is located here:

- https://bereanbible.com/changelog.txt

Scroll to the bottom and see if there are any updates newer than in the app. The About page in the app tells the current text version.

## Download source files

Download the USFM files and the Translation Tables

- https://berean.bible/downloads.htm

## Prepare translation tables

- Download `bsb_tables.tsv` from the BSB downloads page.
- Store it directly at `database_builder/bsb_tables/bsb_tables.tsv` in its native `BSB Sort` order (no manual Excel sorting, CSV conversion, or TSV edits are needed; `database_builder` sorts rows by `(Heb Sort, Greek Sort, BSB Sort)` and normalizes stray ` ,` → `,` at build time).

## Prepare USFM files

- Unzip download
- Store in `database_builder/bsb_usfm/` folder.
- Check the Git diff to make sure it looks as expected.

## Manual source file edits

It is highly preferable that the source files be edited by the BSB team at the source, but if there are mistakes that haven't been fixed yet then edit them here.

Known errors (handled manually in `bsb_usfm/` until fixed upstream):

- Numbers 6:23 (change `sons:This` to `sons: This`)
- Judges 1:6 (move `\p` marker to the beginning of verse 6)
- Jeremiah 22:24 (change `evenif` to `even if`)
- Jeremiah 29:19 (change `LORD,which` to `LORD, which`)
- Habakkuk 3:19 (add `\b` on the line above `\d For the choirmaster. With stringed instruments.`)

Automated USFM normalizations applied at build time in `database_builder/lib/src/bsb_table.dart` (`_normalizeUsfmLine` / `createBsbTable`):

- `\lf` is mapped to `pmo` in `database.db`.
- `\add ... \add*` spans are preserved for italic rendering, with chapter-opening `\add “\add*` unwrapped to `“`, trailing space before `\add*` trimmed, and leading commas inside `\add , ...` moved outside.
- Bare `’’` (and `[’’]`) quote-validation artifacts are stripped, missing spaces after `\f*` before `\add`/`\wj`/`[a-zA-Z]` are inserted, and main-text punctuation/quote/double-space artifacts are cleaned while preserving footnotes and ellipses.

## Create and verify the database

- Run `dart run bin/main.dart --sync-asset` in `database_builder/` (builds atomically into `database.db.tmp`, runs FTS4 `'optimize'`, stamps `PRAGMA user_version`, runs `ANALYZE` and `VACUUM`, verifies integrity, atomically renames to `database.db`, and syncs `flutter_app/assets/database/database.db`).
- Run `dart test` in `database_builder/` to verify that the generated database passes all integrity, canon, text hygiene, interlinear, lexicon, and SHA-256 asset-parity checks.

## Update database version

Incrementing the version number is critical because it triggers existing installs of the app to delete their cached local copy and re-copy the fresh database from assets when upgraded:

- Open `database_builder/lib/src/schema.dart`.
- Increment `Schema.databaseVersion` (e.g., from `38` to `39`). Both `PRAGMA user_version` in `database.db` and `DatabaseHelper._databaseVersion` in `flutter_app` read from this single constant.

## Check the formatting

Check the formatting of verses and paragraphs to make sure they are still the same:

- Genesis 1: 
  - Primary titles
  - Secondary titles
  - Indented paragraphs
  - Verse 5 split over two paragraphs
  - Footnotes are clickable as well as links within footnotes
  - Verse 6 footnote contains italicized text.
- Deuteronomy 27:15–26
  - Curses (`li1`) and congregational responses (`qr`)
- Judges 1:6
  - Paragraph starts at beginning of verse, not middle.
- Psalms 1 
  - Three different heading types
  - q1 and q2 indentation
- Psalm 119
  - Acrostic titles
- Hab 3
  - Selah formatting and footnote
  - End of chapter "For the choirmaster..."
- Matthew 1
  - Lists of people indentation
  - Normal paragraphs are margin indented
- Matthew 3:15
  - Words of Jesus don't have any special format markers
- Matthew 27:37
  - Inscription on the cross

## Update the BSB version in the About Page

It should read something like this:

> BSB version: 3rd printing (7-31-2026)

