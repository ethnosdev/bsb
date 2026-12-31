## 2.12.0 - Unpublished

- Fix bug where scroll position is lost when switching tabs.
- Show Bible highlights and note markers in playlists, with toggles in Settings and playlist menus to hide or show them.
- Add a full-screen playlist note editor with a Markdown formatting toolbar and live preview.

## 2.11.0 - 2026.12.22

- Add settings toggle to show translator-added words in italics. Default off.
- Fix footnote reference bug.
- Fix clash between book-chooser swipe up/down shortcuts and full book labels.
- Migrate to shared sqlite library with fvs5.

# 2.10.0 - 2026.12.19

- New offline audio narration with a choice of Female or Male voices.
- Hear a quick sample before choosing a voice, and switch voices anytime from the audio player or Settings.
- Audio downloads are much smaller and saved to your device so you can listen offline, with separate storage controls for each voice in Settings.
- Updated BSB text to the latest version (v5.24) and cleaned up typos, brackets, punctuation, spacing, and list formatting.
- Words added by the translators now appear in italics.
- Better search results, including exact phrases and words next to quotes and dashes.
- Improved the recent searches list.
- Long-press a word to select just that single word.
- Improved links from other apps so they can use standard book abbreviations (like `GEN` or `JHN`).
- Updated the audio player progress bar.
- Smoother, faster swiping between chapters.
- Fix text auto-scrolling during audio playback. 
- Lots of bug fixes based on an app audit.
- Hebrew/Greek search.

# 2.9.0 - 2026.11.19

- Redesigned the theme chooser and custom theme editor.
- Added bundled per-verse audio timings for Souer audio playback.
- Updated the audio player to benefit from verse timings.

# 2.8.0 - 2026.11.16

- Add a British English spelling option in Settings.
- Fixed a bug in search.

# 2.7.0 - 2026.10.26

- Support deep linking to open chapters and verses from external apps via `bsb://bible/<bookId>/<chapter>[/<verse>]`.
- Open saved playlists as tabs in the app bar alongside chapters.
- Display note title and text in primary color to distinguish notes from scripture verses.
- Do not display a title for notes that do not have one.
- Replace link sharing with "Copy Share Code", including instructions to import from clipboard.
- Remove playlist QR code sharing.
- Make the reading plan finished notification show for less time.

# 2.6.1 - 2026.10.06

- Remove the vertical swipe feature to activate the verse chooser. (It was interfering with text scrolling.)
- Wait 5 seconds instead of 3 seconds before the verse scrubber auto disappears.
- Hide the verse scrubber immediately when a verse is selected.

# 2.6.0 - 2026.10.05

- Make the invisible tap area on the app bar to open the book chooser smaller.
- Swipe down on empty area of app bar to close all open tabs. 
- Swipe vertically on the right side of the text screen to show the verse chooser.
- Show more of the verses in a chapter in the verse scrubber (in right bar mode).
- Filter search results by book. No need for OT/NT filters.

# 2.5.0 - 2026.10.03

- Allow words of Jesus color to be set.
- Make the color theme preview more realistic.
- Fix bottom system bar hiding the brightness level in the custom color chooser.
- Fix "vvv" text errors in Genesis 35:18, Luke 9:33, and Acts 4:36.
- Remove quotation validation artifacts at the end of verses (e.g. Job 16:22).
- Scroll when trying to select off screen.
- Add to playlist option for highlighted text.
- Edit playlist button in presentation mode.
- Change "Compare" to "Compare Translations" in menu.
- Add "Memorize" to the context menu.
- Fix splash screen icon size on iOS.

# 2.4.0 - 2026.09.24

- Update About text.
- Don't add reference when only copying one or two word selection.
- Flick reference chip on the app bar down to close the chapter(s).
- Pressing the top x on the open chapters list view closes all the chapters.
- Tap any empty space in the app bar to go to book chooser.
- Additional color themes.
- Tap anywhere on Next Up card to go to next reading plan chapter.
- Added "Jump to current" in active reading plan dashboard.
- Keep screen awake while reading.
- Self-host audio files.
- Improve the audio player.

# 2.3.0 - 2026.09.22

- Fix two-tap bug on verse grid chooser.
- Shortcut for navigating to verse 1 in the grid verse chooser is to tap the chapter title.
- Show the sidebar verse chooser when chapter content doesn't all fit (not just a fixed 10 verses--but still a minimum of 4 verses).
- Keep the top visible verse at the top of the screen when resizing text.
- Reading Plans.
- Fix orientation change not restoring verse position.
- Fix spaces after em dashes in text.

# 2.2.0 - 2026.09.19

- Fix bug with chapter chooser not disappearing.
- Allow users to choose the old grid-style chapter chooser in settings.
- Add verse chooser layout option (Grid / Sidebar) in settings.
- Show full book name as a popup in the grid book chooser.
- Show book name and chapter number at the beginning of each chapter.
- Add words of Jesus in red option to settings.
- Playlists (ordered collection of Bible passages and notes).

# 2.1.0 - 2026.09.15

- Fix section header navigation bug (#39).
- Enter distraction-free mode on tap.
- Fix reference in section heading not tapable.

# 2.0.0 - 2026.09.12

- Multi-color highlighting.
- Personal note-taking.
- Import/export annotations (highlights and notes).
- Replaced old chapter chooser dialog with a new keypad.
- Added section headings dialog to chapter chooser.
- Tab view for multiple open chapters.
- Full text search.
- Hebrew and Greek lexicons.
- Added selection handles to verse text selection.
- Verse navigation.
- Hebrew transliteration.
- Audio playback.
- Book chooser list option.
- Link to cross references on Bible Hub.
- Distraction free mode.

# 1.6.0 - 2026.09.04

- Migrate to Swift Package Manager on iOS (#37 @monte-hague)
- Update the BSB text to the July 31, 2026 revision. (https://bereanbible.com/changelog.txt)
- Footnotes include italicized words.
- Updated Android Gradle.

# 1.5.0 - 2025.11.24

- Rewrite of text layout engine.
- Better poetry indentation for line wrapping.
- Custom text selection for copying text.
- Put reference above copied text.
- Fix bug where copied text includes section titles.
- Optimized database storage.
- Added more empty space below chapter to allow scrolling end of chapter higher.
- Remember scroll position for adjacent chapters.

# 1.4.2 - 2025.07.22

- Fix chapter text not snapping into place when swiping between chapters.

# 1.4.1 - 2025.07.21

- Fix home screen for Android 15 where bottom system buttons covering the last row of books.

# 1.4.0 - 2025.04.09

- Update BSB source text for 2025.02.07 update. See BSB [changelog](https://bereanbible.com/changelog.txt) for details.

# 1.3.0 - 2025.02.14

- Greek transliteration.
- Fix some footnote links and cross references not working.
- Add footnote cross reference text for extrabiblical sources.
- Hide the original footnote dialog when a link is tapped if there is only one link.
- Fix Hebrew/Greek: words from some verses were getting added to adjacent verses.

# 1.2.0 - 2025.02.05

- Swipe up/down on book chooser to go to first/last chapter.
- Long press verse menu: Compare translations on Bible Hub.
- Long press verse menu: Copy verse to clipboard.

# 1.1.6 - 2025.02.01

- Make swiping between pages snappier.

# 1.1.5 - 2025.02.01

- Change title for chapter and verse halfway between swipe.
- Refactor chapter PageView logic to simplify and fix display error.

# 1.1.4 - 2025.02.01

- Fix footnote cross reference.

# 1.1.3 - 2025.02.01

- Tapping footnote cross reference shows the passage.
- Tapping footnote source text abbreviation shows the meaning.

# 1.1.2 - 2025.01.31

- List verses with the same Strong's number.

# 1.1.1 - 2025.01.30

- Put Hebrew/Greek in the correct word order.
- Add Hebrew/Greek fonts.
- Improve the Hebrew/Greek UI.
- Link Strong's number to BibleHub.

# 1.1.0 - 2025.01.29

- Hebrew/Greek interlinear on long press. Storing the Hebrew/Greek/English in foreign tables to cut down the database size by about 2MB. Auto-generating the transliteration as needed to save about 5MB.
- Fix italics formatting in Habakkuk 3:19.
- Text page: Tap title to show chapter chooser.

# 1.0.0 - 2025.01.16

- Stable release.
- Update help tips.
- iOS setup info and resources.

# 0.9.0 - 2025.01.16

- Chapter navigation dialog when double tapping in text.
- Taller chapter chooser tiles for all books except Psalms.

# 0.8.1 - 2025.01.15

- Fix URLs still not opening on Android.

# 0.8.1 - 2025.01.15

- Increase vertical offset for chapter chooser popup label.
- Allow internet permission for Android.

# 0.8.0 - 2025.01.15

- Update logo.
- Add logo to menu drawer.
- Increase font size for help, footnotes, and book names.
- Expand some book chooser names.
- Update help tips.
- Improve chapter chooser (popup labels, resizing, etc).
- Double tap book name to go to chapter 1.
- Make text selectable (but only a single paragraph at a time works).
- Make cross references a footnote on the section title.
- Increase the tap size of the footnote to the preceding word.

# 0.7.0 - 2025.01.14

- Update chapter chooser dialog.

# 0.6.0 - 2025.01.09

- Add app drawer menu.
- Light-dark modes with default to system setting.
- Update theme colors.
- Change text size.
- Show footnotes.
- Help page.
- About page.

# 0.5.0 - 2025.01.08

- Swipe to navigate between chapters when on text page.

# 0.4.1 - 2025.01.06

- Fix chapter gridview offset error on Android.

# 0.4.0 - 2025.01.04

- Visual chapter chooser widget.
- Add previous chapter button.

# 0.3.0 - 2025.01.02

- Formatting for poetry.
- Add fonts for italic and bold.
- Make verse numbers superscript.
- Remove text justification.
- Adjust space between paragraphs.

# 0.2.0 - 2024.12.26

- update launcher image
- increase font size
- use dark mode for text reading
- adjust the location of the chapter chooser display for OT/NT
- add verse numbers
- add button to advance to next chapter

# 0.1.0 - 2024.12.24

- Pages: Book selection, Bible text
- Quick chapter select