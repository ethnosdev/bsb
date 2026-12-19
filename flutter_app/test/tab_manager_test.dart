import 'dart:convert';

import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/ui/settings/user_settings.dart';
import 'package:bsb/ui/tabs/bible_tab.dart';
import 'package:bsb/ui/tabs/tab_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late UserSettings userSettings;
  late TabManager tabManager;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    if (getIt.isRegistered<UserSettings>()) {
      getIt.unregister<UserSettings>();
    }
    userSettings = UserSettings();
    await userSettings.init();
    getIt.registerSingleton<UserSettings>(userSettings);

    tabManager = TabManager();
  });

  tearDown(() {
    getIt.reset();
  });

  group('TabManager', () {
    test('initial state is empty', () async {
      await tabManager.init();
      expect(tabManager.tabs, isEmpty);
      expect(tabManager.activeTab, isNull);
      expect(tabManager.activeTabId, isNull);
      expect(tabManager.isAddingTab, isFalse);
    });

    test('openTab adds a tab and sets it active', () async {
      await tabManager.init();
      tabManager.openTab(1, 1); // Genesis 1

      expect(tabManager.tabs.length, 1);
      expect(tabManager.activeTab?.bookId, 1);
      expect(tabManager.activeTab?.chapter, 1);
      expect(tabManager.activeTab?.label, 'GEN 1');
    });

    test('openTab with existing book and chapter focuses existing without duplicate', () async {
      await tabManager.init();
      tabManager.openTab(1, 1); // GEN 1
      tabManager.openTab(45, 8); // ROM 8

      expect(tabManager.tabs.length, 2);
      expect(tabManager.activeTab?.label, 'ROM 8');

      // Re-open GEN 1
      tabManager.openTab(1, 1);
      expect(tabManager.tabs.length, 2);
      expect(tabManager.activeTab?.label, 'GEN 1');
    });

    test('updateActiveChapter updates the current tab in place', () async {
      await tabManager.init();
      tabManager.openTab(1, 1); // GEN 1
      expect(tabManager.activeTab?.label, 'GEN 1');

      tabManager.updateActiveChapter(1, 2); // Swipe to GEN 2
      expect(tabManager.activeTab?.label, 'GEN 2');
      expect(tabManager.tabs.length, 1);
    });

    test('updateActiveChapter updates sectionHeading and targetVerse when provided', () async {
      await tabManager.init();
      tabManager.openTab(43, 2); // JHN 2
      expect(tabManager.activeTab?.label, 'JHN 2');
      expect(tabManager.activeTab?.sectionHeading, isNull);

      tabManager.updateActiveChapter(43, 3, "John's Testimony about Jesus", 22);
      expect(tabManager.activeTab?.label, 'JHN 3');
      expect(
        tabManager.activeTab?.sectionHeading,
        "John's Testimony about Jesus",
      );
      expect(tabManager.activeTab?.targetVerse, 22);
    });

    test(
      'closeTab on active tab falls back to most recently visited tab (LRU)',
      () async {
        await tabManager.init();
        tabManager.openTab(1, 1); // GEN 1
        tabManager.openTab(19, 23); // PSA 23
        tabManager.openTab(45, 8); // ROM 8

        // Visit order: GEN 1 -> PSA 23 -> ROM 8 (active)
        // Switch to GEN 1
        final gen1Id = tabManager.tabs[0].id;
        tabManager.selectTab(gen1Id);
        // Visit order: PSA 23 -> ROM 8 -> GEN 1 (active)

        // Close GEN 1 -> should fall back to ROM 8
        tabManager.closeTab(gen1Id);
        expect(tabManager.tabs.length, 2);
        expect(tabManager.activeTab?.label, 'ROM 8');

        // Close ROM 8 -> should fall back to PSA 23
        final rom8Id = tabManager.tabs.firstWhere((t) => t.label == 'ROM 8').id;
        tabManager.closeTab(rom8Id);
        expect(tabManager.tabs.length, 1);
        expect(tabManager.activeTab?.label, 'PSA 23');

        // Close PSA 23 -> should be empty
        final psa23Id = tabManager.tabs.first.id;
        tabManager.closeTab(psa23Id);
        expect(tabManager.tabs, isEmpty);
        expect(tabManager.activeTab, isNull);
      },
    );

    test('isAddingTab toggles correctly', () async {
      await tabManager.init();
      expect(tabManager.isAddingTab, isFalse);

      tabManager.startAddingTab();
      expect(tabManager.isAddingTab, isTrue);

      tabManager.cancelAddingTab();
      expect(tabManager.isAddingTab, isFalse);

      tabManager.startAddingTab();
      tabManager.openTab(43, 3); // JHN 3
      expect(tabManager.isAddingTab, isFalse);
    });

    test('persistence restores tabs and active tab, deduplicating on save', () async {
      await tabManager.init();
      tabManager.openTab(1, 1); // GEN 1
      tabManager.openTab(45, 8); // ROM 8

      // Simulate swiping ROM 8 to GEN 1 so temporary duplicate exists in session
      tabManager.updateActiveChapter(1, 1);
      expect(tabManager.tabs.length, 2);
      await tabManager.flushPendingSaves();

      // Now create a new TabManager instance loading from the same userSettings
      final newManager = TabManager();
      await newManager.init();

      // Should have deduplicated to 1 unique tab
      expect(newManager.tabs.length, 1);
      expect(newManager.tabs.first.label, 'GEN 1');
    });

    test('reorderTabs moves tab properly', () async {
      await tabManager.init();
      tabManager.openTab(1, 1); // GEN 1
      tabManager.openTab(2, 1); // EXO 1
      tabManager.openTab(3, 1); // LEV 1

      expect(tabManager.tabs.map((t) => t.label).toList(), [
        'GEN 1',
        'EXO 1',
        'LEV 1',
      ]);

      tabManager.reorderTabs(0, 3);
      expect(tabManager.tabs.map((t) => t.label).toList(), [
        'EXO 1',
        'LEV 1',
        'GEN 1',
      ]);
    });

    test('reorderItem moves tab properly', () async {
      await tabManager.init();
      tabManager.openTab(1, 1); // GEN 1
      tabManager.openTab(2, 1); // EXO 1
      tabManager.openTab(3, 1); // LEV 1

      expect(tabManager.tabs.map((t) => t.label).toList(), [
        'GEN 1',
        'EXO 1',
        'LEV 1',
      ]);

      // Move index 0 to index 2
      tabManager.reorderItem(0, 2);
      expect(tabManager.tabs.map((t) => t.label).toList(), [
        'EXO 1',
        'LEV 1',
        'GEN 1',
      ]);

      // Move index 2 back to index 0
      tabManager.reorderItem(2, 0);
      expect(tabManager.tabs.map((t) => t.label).toList(), [
        'GEN 1',
        'EXO 1',
        'LEV 1',
      ]);
    });

    test('openPlaylistTab adds playlist tab, focuses existing on duplicate, and updates title', () async {
      await tabManager.init();
      tabManager.openPlaylistTab('p1', 'My Study');

      expect(tabManager.tabs.length, 1);
      expect(tabManager.activeTab?.isPlaylist, isTrue);
      expect(tabManager.activeTab?.playlistId, 'p1');
      expect(tabManager.activeTab?.label, 'My Study');

      // Open a second playlist tab
      tabManager.openPlaylistTab('p2', 'Grace');
      expect(tabManager.tabs.length, 2);
      expect(tabManager.activeTab?.playlistId, 'p2');

      // Re-opening p1 focuses p1 and updates title if changed
      tabManager.openPlaylistTab('p1', 'My Study (Updated)');
      expect(tabManager.tabs.length, 2);
      expect(tabManager.activeTab?.playlistId, 'p1');
      expect(tabManager.activeTab?.label, 'My Study (Updated)');

      // Updating playlist title directly
      tabManager.updatePlaylistTitle('p2', 'Grace & Peace');
      expect(
        tabManager.tabs.firstWhere((t) => t.playlistId == 'p2').label,
        'Grace & Peace',
      );

      // Closing playlist tab
      tabManager.closePlaylistTab('p1');
      expect(tabManager.tabs.length, 1);
      expect(tabManager.activeTab?.playlistId, 'p2');
    });

    test('playlist tabs are preserved across init persistence', () async {
      await tabManager.init();
      tabManager.openTab(1, 1);
      tabManager.openPlaylistTab('p10', 'Faith');
      await Future<void>.delayed(Duration.zero);

      // Reinitialize new tab manager
      final newManager = TabManager();
      await newManager.init();

      expect(newManager.tabs.length, 2);
      expect(newManager.tabs[0].label, 'GEN 1');
      expect(newManager.tabs[1].isPlaylist, isTrue);
      expect(newManager.tabs[1].label, 'Faith');
      expect(newManager.activeTab?.playlistId, 'p10');
    });

    test('BibleTab.isValid validates chapters and playlists accurately', () {
      expect(BibleTab(bookId: 1, chapter: 1).isValid, isTrue);
      expect(BibleTab(bookId: 65, chapter: 1).isValid, isTrue);
      expect(BibleTab(bookId: 19, chapter: 150).isValid, isTrue);
      expect(BibleTab(playlistId: 'p1', playlistTitle: 'Study').isValid, isTrue);

      expect(BibleTab(bookId: null, chapter: 1).isValid, isFalse);
      expect(BibleTab(bookId: 1, chapter: null).isValid, isFalse);
      expect(BibleTab(bookId: 0, chapter: 1).isValid, isFalse);
      expect(BibleTab(bookId: 67, chapter: 1).isValid, isFalse);
      expect(BibleTab(bookId: 1, chapter: 0).isValid, isFalse);
      expect(BibleTab(bookId: 65, chapter: 2).isValid, isFalse);
      expect(BibleTab(playlistId: '').isValid, isFalse);
      expect(BibleTab(playlistId: '   ').isValid, isFalse);
    });

    test('init drops malformed, non-object, and invalid saved tabs', () async {
      await userSettings.setSavedTabsJson([
        'not valid json',
        '["not", "an", "object"]',
        jsonEncode({'id': 'bad-book', 'bookId': 99, 'chapter': 1}),
        jsonEncode({'id': 'bad-chapter', 'bookId': 65, 'chapter': 2}),
        jsonEncode({'id': 'bad-playlist', 'playlistId': '   '}),
        jsonEncode({'id': 'valid-gen', 'bookId': 1, 'chapter': 1}),
        jsonEncode({'id': 'valid-pl', 'playlistId': 'p42', 'playlistTitle': 'Grace'}),
      ]);
      await userSettings.setSavedActiveTabId('bad-book');

      await tabManager.init();
      expect(tabManager.tabs.map((t) => t.id).toList(), [
        'valid-gen',
        'valid-pl',
      ]);
      expect(tabManager.activeTabId, 'valid-gen');
      expect(userSettings.savedTabsJson, hasLength(2));
      expect(userSettings.savedActiveTabId, 'valid-gen');
    });

    test('openTabOrReuse clears isAddingTab across all paths', () async {
      await tabManager.init();
      tabManager.openTab(1, 1);

      // Path (a): exact chapter already open
      tabManager.startAddingTab();
      tabManager.openTabOrReuse(1, 1);
      expect(tabManager.isAddingTab, isFalse);

      // Path (b): reusing a tab from previousChapters
      tabManager.startAddingTab();
      tabManager.openTabOrReuse(1, 2, previousChapters: [(bookId: 1, chapter: 1)]);
      expect(tabManager.isAddingTab, isFalse);
      expect(tabManager.tabs, hasLength(1));
      expect(tabManager.activeTab?.chapter, 2);

      // Path (c): fallthrough to openTab
      tabManager.startAddingTab();
      tabManager.openTabOrReuse(43, 3);
      expect(tabManager.isAddingTab, isFalse);
      expect(tabManager.tabs, hasLength(2));
      expect(tabManager.activeTab?.bookId, 43);
    });

    test('saveToPrefs deduplication preserves activeTabId and target metadata', () async {
      await tabManager.init();
      tabManager.openTab(1, 1); // GEN 1 (inactive duplicate)
      tabManager.openTab(45, 8); // ROM 8
      final secondTabId = tabManager.activeTabId!;

      // Swipe second tab to GEN 1 with targetVerse
      tabManager.updateActiveChapter(1, 1, 'Creation', 5);
      await tabManager.flushPendingSaves();

      expect(userSettings.savedTabsJson, hasLength(1));
      expect(userSettings.savedActiveTabId, secondTabId);

      final savedTab = BibleTab.fromJson(
        jsonDecode(userSettings.savedTabsJson!.single) as Map<String, dynamic>,
      );
      expect(savedTab.id, secondTabId);
      expect(savedTab.targetVerse, 5);
      expect(savedTab.sectionHeading, 'Creation');
    });

    test('rapid mutations serialize deterministically via flushPendingSaves', () async {
      await tabManager.init();
      tabManager.openTab(1, 1);
      final genId = tabManager.activeTabId!;
      tabManager.openTab(19, 23);
      tabManager.closeTab(genId);
      tabManager.openTab(43, 3);
      final jhnId = tabManager.activeTabId!;

      await tabManager.flushPendingSaves();

      final newManager = TabManager();
      await newManager.init();
      expect(newManager.tabs.map((t) => t.label).toList(), ['PSA 23', 'JHN 3']);
      expect(newManager.activeTabId, jhnId);
    });

    test('reconcilePlaylistTabs closes removed tabs with LRU fallback and updates titles', () async {
      await tabManager.init();
      tabManager.openTab(1, 1); // GEN 1
      tabManager.openPlaylistTab('p1', 'Old Title');
      final p1TabId = tabManager.activeTabId!;
      tabManager.openPlaylistTab('p2', 'Removed Playlist');

      tabManager.reconcilePlaylistTabs({'p1': 'New Title'});

      expect(tabManager.tabs.map((t) => t.label).toList(), [
        'GEN 1',
        'New Title',
      ]);
      expect(tabManager.activeTabId, p1TabId);
    });
  });
}
