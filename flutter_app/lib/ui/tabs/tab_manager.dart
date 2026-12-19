import 'dart:convert';

import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/ui/settings/user_settings.dart';
import 'package:flutter/foundation.dart';

import 'bible_tab.dart';

class TabManager extends ChangeNotifier {
  final _userSettings = getIt<UserSettings>();

  final List<BibleTab> _tabs = [];
  String? _activeTabId;
  final List<String> _history = [];
  bool _isAddingTab = false;
  Future<void> _saveQueue = Future<void>.value();

  @visibleForTesting
  Future<void> flushPendingSaves() => _saveQueue;

  List<BibleTab> get tabs => List.unmodifiable(_tabs);

  String? get activeTabId => _activeTabId;

  BibleTab? get activeTab {
    if (_activeTabId == null) return null;
    for (final tab in _tabs) {
      if (tab.id == _activeTabId) return tab;
    }
    return _tabs.isNotEmpty ? _tabs.first : null;
  }

  int get activeIndex {
    if (_activeTabId == null) return -1;
    return _tabs.indexWhere((t) => t.id == _activeTabId);
  }

  bool get isAddingTab => _isAddingTab;

  int get tabCount => _tabs.length;

  Future<void> init() async {
    _tabs.clear();
    _history.clear();
    var droppedInvalid = false;

    final savedJsonList = _userSettings.savedTabsJson;
    if (savedJsonList != null && savedJsonList.isNotEmpty) {
      final seen = <String>{};
      for (final jsonStr in savedJsonList) {
        try {
          final decoded = jsonDecode(jsonStr);
          if (decoded is! Map<String, dynamic>) {
            droppedInvalid = true;
            continue;
          }
          final tab = BibleTab.fromJson(decoded);
          if (!tab.isValid) {
            debugPrint('Dropping invalid saved tab: $jsonStr');
            droppedInvalid = true;
            continue;
          }
          final key = tab.isPlaylist
              ? 'playlist_${tab.playlistId}'
              : '${tab.bookId}_${tab.chapter}';
          if (seen.add(key)) {
            _tabs.add(tab);
          }
        } catch (e) {
          debugPrint('Error parsing saved tab: $e');
          droppedInvalid = true;
        }
      }
    }

    final savedActiveId = _userSettings.savedActiveTabId;
    if (savedActiveId != null && _tabs.any((t) => t.id == savedActiveId)) {
      _activeTabId = savedActiveId;
    } else if (_tabs.isNotEmpty) {
      _activeTabId = _tabs.first.id;
    } else {
      _activeTabId = null;
    }

    if (_activeTabId != null) {
      _history.add(_activeTabId!);
    }
    if (droppedInvalid) {
      await _saveToPrefs();
    }
    notifyListeners();
  }

  void startAddingTab() {
    _isAddingTab = true;
    notifyListeners();
  }

  void cancelAddingTab() {
    _isAddingTab = false;
    notifyListeners();
  }

  void openTab(
    int bookId,
    int chapter, [
    String? sectionHeading,
    int? targetVerse,
  ]) {
    _isAddingTab = false;

    // Check if chapter is already open
    final existingIndex = _tabs.indexWhere(
      (t) => t.bookId == bookId && t.chapter == chapter,
    );

    if (existingIndex != -1) {
      final existingTab = _tabs[existingIndex];
      if (sectionHeading != null) {
        existingTab.sectionHeading = sectionHeading;
      }
      if (targetVerse != null) {
        existingTab.targetVerse = targetVerse;
      }
      _activeTabId = existingTab.id;
      _recordHistory(_activeTabId!);
      _saveToPrefs();
      notifyListeners();
      return;
    }

    final newTab = BibleTab(
      bookId: bookId,
      chapter: chapter,
      sectionHeading: sectionHeading,
      targetVerse: targetVerse,
    );
    _tabs.add(newTab);
    _activeTabId = newTab.id;
    _recordHistory(newTab.id);
    _saveToPrefs();
    notifyListeners();
  }

  /// Opens a tab for [bookId]:[chapter], but first checks whether any of the
  /// [previousChapters] already have an open tab. If one does, that tab is
  /// reused (navigated to the new chapter) instead of opening a new tab.
  void openTabOrReuse(
    int bookId,
    int chapter, {
    List<({int bookId, int chapter})> previousChapters = const [],
    String? sectionHeading,
    int? targetVerse,
  }) {
    _isAddingTab = false;

    // If the exact chapter is already open, just select it.
    final existingIndex = _tabs.indexWhere(
      (t) => t.bookId == bookId && t.chapter == chapter,
    );
    if (existingIndex != -1) {
      final tab = _tabs[existingIndex];
      if (sectionHeading != null) tab.sectionHeading = sectionHeading;
      if (targetVerse != null) tab.targetVerse = targetVerse;
      _activeTabId = tab.id;
      _recordHistory(tab.id);
      _saveToPrefs();
      notifyListeners();
      return;
    }

    // Try to find an open tab for one of the previous chapters and reuse it.
    for (final prev in previousChapters) {
      final prevIndex = _tabs.indexWhere(
        (t) => t.bookId == prev.bookId && t.chapter == prev.chapter,
      );
      if (prevIndex != -1) {
        final tab = _tabs[prevIndex];
        tab.bookId = bookId;
        tab.chapter = chapter;
        tab.sectionHeading = sectionHeading;
        tab.targetVerse = targetVerse;
        tab.scrollOffset = 0.0;
        _activeTabId = tab.id;
        _recordHistory(tab.id);
        _saveToPrefs();
        notifyListeners();
        return;
      }
    }

    // No reusable tab found — fall through to normal open.
    openTab(bookId, chapter, sectionHeading, targetVerse);
  }

  void selectTab(String tabId) {
    if (!_tabs.any((t) => t.id == tabId)) return;
    _activeTabId = tabId;
    _isAddingTab = false;
    _recordHistory(tabId);
    _saveToPrefs();
    notifyListeners();
  }

  void closeTab(String tabId) {
    final index = _tabs.indexWhere((t) => t.id == tabId);
    if (index == -1) return;

    final isClosingActive = _activeTabId == tabId;
    _tabs.removeAt(index);
    _history.removeWhere((id) => id == tabId);

    if (isClosingActive) {
      if (_history.isNotEmpty) {
        // Find most recently visited remaining tab
        String? nextActiveId;
        for (int i = _history.length - 1; i >= 0; i--) {
          final id = _history[i];
          if (_tabs.any((t) => t.id == id)) {
            nextActiveId = id;
            break;
          }
        }
        _activeTabId =
            nextActiveId ?? (_tabs.isNotEmpty ? _tabs.last.id : null);
      } else if (_tabs.isNotEmpty) {
        final newIndex = index.clamp(0, _tabs.length - 1);
        _activeTabId = _tabs[newIndex].id;
      } else {
        _activeTabId = null;
        _isAddingTab = false;
      }
    }

    _saveToPrefs();
    notifyListeners();
  }

  void closeAllTabs() {
    _tabs.clear();
    _history.clear();
    _activeTabId = null;
    _isAddingTab = false;
    _saveToPrefs();
    notifyListeners();
  }

  void openPlaylistTab(String playlistId, String playlistTitle) {
    _isAddingTab = false;

    // Check if playlist tab is already open
    final existingIndex = _tabs.indexWhere(
      (t) => t.isPlaylist && t.playlistId == playlistId,
    );

    if (existingIndex != -1) {
      final existingTab = _tabs[existingIndex];
      existingTab.playlistTitle = playlistTitle;
      _activeTabId = existingTab.id;
      _recordHistory(_activeTabId!);
      _saveToPrefs();
      notifyListeners();
      return;
    }

    final newTab = BibleTab(
      playlistId: playlistId,
      playlistTitle: playlistTitle,
    );
    _tabs.add(newTab);
    _activeTabId = newTab.id;
    _recordHistory(newTab.id);
    _saveToPrefs();
    notifyListeners();
  }

  void updatePlaylistTitle(String playlistId, String title) {
    bool changed = false;
    for (final tab in _tabs) {
      if (tab.isPlaylist && tab.playlistId == playlistId) {
        if (tab.playlistTitle != title) {
          tab.playlistTitle = title;
          changed = true;
        }
      }
    }
    if (changed) {
      _saveToPrefs();
      notifyListeners();
    }
  }

  void closePlaylistTab(String playlistId) {
    final index = _tabs.indexWhere(
      (t) => t.isPlaylist && t.playlistId == playlistId,
    );
    if (index != -1) {
      closeTab(_tabs[index].id);
    }
  }

  /// Reconciles open playlist tabs against the currently persisted playlists
  /// (keyed as `playlistId -> title`).
  ///
  /// - Closes any playlist tab whose `playlistId` is absent from
  ///   [playlistTitlesById] and updates `_activeTabId` via LRU history fallback.
  /// - Updates `playlistTitle` on remaining playlist tabs whose title changed.
  /// - Persists and notifies listeners once if any tab was removed or updated.
  void reconcilePlaylistTabs(Map<String, String> playlistTitlesById) {
    bool changed = false;
    final removedTabIds = <String>{};

    for (final tab in List<BibleTab>.from(_tabs)) {
      if (!tab.isPlaylist) continue;
      final pid = tab.playlistId;
      if (pid == null || !playlistTitlesById.containsKey(pid)) {
        _tabs.remove(tab);
        _history.removeWhere((id) => id == tab.id);
        removedTabIds.add(tab.id);
        changed = true;
      } else {
        final newTitle = playlistTitlesById[pid]!;
        if (tab.playlistTitle != newTitle) {
          tab.playlistTitle = newTitle;
          changed = true;
        }
      }
    }

    if (removedTabIds.isNotEmpty &&
        _activeTabId != null &&
        removedTabIds.contains(_activeTabId)) {
      String? nextActiveId;
      for (int i = _history.length - 1; i >= 0; i--) {
        final id = _history[i];
        if (_tabs.any((t) => t.id == id)) {
          nextActiveId = id;
          break;
        }
      }
      _activeTabId = nextActiveId ?? (_tabs.isNotEmpty ? _tabs.last.id : null);
      if (_tabs.isEmpty) {
        _isAddingTab = false;
      }
    }

    if (changed) {
      _saveToPrefs();
      notifyListeners();
    }
  }

  BibleTab? tabById(String tabId) {
    for (final tab in _tabs) {
      if (tab.id == tabId) return tab;
    }
    return null;
  }

  void updateActiveChapter(
    int bookId,
    int chapter, [
    String? sectionHeading,
    int? targetVerse,
  ]) {
    final current = activeTab;
    if (current == null) return;
    _applyChapterToTab(current, bookId, chapter, sectionHeading, targetVerse);
  }

  void updateTabChapter(
    String tabId,
    int bookId,
    int chapter, [
    String? sectionHeading,
    int? targetVerse,
  ]) {
    final tab = tabById(tabId);
    if (tab == null) return;
    _applyChapterToTab(tab, bookId, chapter, sectionHeading, targetVerse);
  }

  void _applyChapterToTab(
    BibleTab tab,
    int bookId,
    int chapter, [
    String? sectionHeading,
    int? targetVerse,
  ]) {
    if (tab.isPlaylist) return;
    if (tab.bookId == bookId &&
        tab.chapter == chapter &&
        tab.sectionHeading == sectionHeading &&
        tab.targetVerse == targetVerse) {
      return;
    }

    tab.bookId = bookId;
    tab.chapter = chapter;
    tab.sectionHeading = sectionHeading;
    tab.targetVerse = targetVerse;

    _saveToPrefs();
    notifyListeners();
  }

  void reorderTabs(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _tabs.length) return;
    if (newIndex < 0 || newIndex > _tabs.length) return;

    if (newIndex > oldIndex) {
      newIndex -= 1;
    }
    final item = _tabs.removeAt(oldIndex);
    _tabs.insert(newIndex, item);
    _saveToPrefs();
    notifyListeners();
  }

  void reorderItem(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _tabs.length) return;
    final item = _tabs.removeAt(oldIndex);
    final targetIndex = newIndex.clamp(0, _tabs.length);
    _tabs.insert(targetIndex, item);
    _saveToPrefs();
    notifyListeners();
  }

  void _recordHistory(String tabId) {
    _history.remove(tabId);
    _history.add(tabId);
  }

  Future<void> _saveToPrefs() {
    final keyToIndex = <String, int>{};
    final uniqueTabs = <BibleTab>[];

    for (final tab in _tabs) {
      final key = tab.isPlaylist
          ? 'playlist_${tab.playlistId}'
          : '${tab.bookId}_${tab.chapter}';
      final existingIdx = keyToIndex[key];
      if (existingIdx == null) {
        keyToIndex[key] = uniqueTabs.length;
        uniqueTabs.add(tab);
      } else if (tab.id == _activeTabId) {
        // Keep the active tab (preserving its ID and target metadata) over an
        // inactive duplicate pointing to the same chapter/playlist.
        uniqueTabs[existingIdx] = tab;
      }
    }

    final snapshotJson = uniqueTabs
        .map((tab) => jsonEncode(tab.toJson()))
        .toList();
    final snapshotActiveId =
        (_activeTabId != null && uniqueTabs.any((t) => t.id == _activeTabId))
        ? _activeTabId
        : (uniqueTabs.isNotEmpty ? uniqueTabs.first.id : null);

    _saveQueue = _saveQueue.catchError((_) {}).then((_) async {
      await _userSettings.setSavedTabsJson(snapshotJson);
      await _userSettings.setSavedActiveTabId(snapshotActiveId);
    });
    return _saveQueue;
  }
}
