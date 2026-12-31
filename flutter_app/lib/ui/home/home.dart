import 'dart:async';

import 'package:bsb/app_state.dart';
import 'package:bsb/infrastructure/audio/audio_models.dart';
import 'package:bsb/infrastructure/audio/audio_playback_manager.dart';
import 'package:bsb/infrastructure/deep_link_handler.dart';
import 'package:bsb/infrastructure/playlist_service.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/ui/audio/audio_player_bottom_bar.dart';
import 'package:bsb/ui/audio/audio_player_modal_sheet.dart';
import 'package:bsb/ui/audio/audio_voice_picker.dart';
import 'package:bsb/ui/home/book_chooser.dart';
import 'package:bsb/ui/home/drawer.dart';
import 'package:bsb/ui/home/list_book_chooser.dart';
import 'package:bsb/ui/playlists/playlist_editor_page.dart';
import 'package:bsb/ui/playlists/playlist_presentation_page.dart';
import 'package:bsb/ui/playlists/playlist_share_handler.dart';
import 'package:bsb/ui/search/search_page.dart';
import 'package:bsb/ui/settings/user_settings.dart';
import 'package:bsb/ui/tabs/bible_tab.dart';
import 'package:bsb/ui/tabs/chapter_tabs_bar.dart';
import 'package:bsb/ui/tabs/tab_manager.dart';
import 'package:bsb/ui/text/text_screen.dart';
import 'package:database_builder/database_builder.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  static const int _maxLiveTabs = 3;
  // LRU order: index 0 is least recently used, last is most recently used.
  // Never pre-populated with unvisited restored tabs so session restore is lazy.
  final List<String> _liveTabIds = [];

  final _tabManager = getIt<TabManager>();
  final _chapterChooserNotifier = ValueNotifier<(int, int, int?)?>(null);
  AudioPlaybackManager? _cachedAudioManager;
  int? _syncedAudioBookId;
  int? _syncedAudioChapter;
  PlaylistShareHandler? _playlistShareHandler;
  DeepLinkHandler? _deepLinkHandler;
  bool _isDistractionFree = false;

  bool _resolveShowVerseGrid() {
    final appState = getIt.isRegistered<AppState>() ? getIt<AppState>() : null;
    if (appState != null) {
      return appState.showVerseGridNotifier.value;
    }
    final userSettings = getIt.isRegistered<UserSettings>()
        ? getIt<UserSettings>()
        : null;
    return userSettings?.showVerseGrid ?? false;
  }

  @override
  void initState() {
    super.initState();
    _syncLiveTabs();
    _tabManager.addListener(_onTabManagerChanged);
    if (getIt.isRegistered<AudioPlaybackManager>()) {
      _attachAudioManager(getIt<AudioPlaybackManager>());
    }
    _playlistShareHandler = PlaylistShareHandler();
    _deepLinkHandler = DeepLinkHandler(
      playlistShareHandler: _playlistShareHandler,
      tabManager: _tabManager,
    );
    unawaited(_deepLinkHandler!.init(context));
  }

  void _syncLiveTabs() {
    // Drop any live tabs that have been closed or reconciled away.
    _liveTabIds.removeWhere((id) => _tabManager.tabById(id) == null);

    // Promote the currently active tab to most-recently-used.
    final activeId = _tabManager.activeTab?.id;
    if (activeId != null && _tabManager.tabById(activeId) != null) {
      _liveTabIds.remove(activeId);
      _liveTabIds.add(activeId);
    }

    // Evict least-recently-used tabs beyond the cache cap.
    while (_liveTabIds.length > _maxLiveTabs) {
      _liveTabIds.removeAt(0);
    }
  }

  Widget _buildLiveTabSlot({
    required BibleTab tab,
    required bool isVisible,
    required AudioPlaybackManager? audioManager,
  }) {
    final tabId = tab.id;
    final Widget child = tab.isPlaylist
        ? SafeArea(
            top: false,
            bottom: false,
            child: PlaylistPresentationPage(
              key: ValueKey('playlist_tab_$tabId'),
              playlistId: tab.playlistId,
              embedded: true,
              isTabActive: isVisible,
              initialScrollOffset: _tabManager.getPlaylistScrollOffset(tabId),
              onScrollOffsetChanged: (offset) =>
                  _tabManager.savePlaylistScrollOffset(tabId, offset),
              onToggleDistractionFree: _toggleDistractionFree,
            ),
          )
        : SafeArea(
            top: false,
            bottom: false,
            child: TextScreen(
              key: ValueKey('text_tab_$tabId'),
              tabId: tabId,
              bookId: tab.bookId!,
              chapter: tab.chapter!,
              isTabActive: isVisible,
              initialSectionHeading: tab.sectionHeading,
              initialTargetVerse: tab.targetVerse,
              chapterChooserNotifier: isVisible
                  ? _chapterChooserNotifier
                  : null,
              loadScrollAnchor: (b, c) =>
                  _tabManager.getChapterScrollAnchor(tabId, b, c),
              onSaveScrollAnchor: (b, c, anchor) =>
                  _tabManager.saveChapterScrollAnchor(tabId, b, c, anchor),
              onToggleDistractionFree: _toggleDistractionFree,
              isDistractionFree: _isDistractionFree,
              onChapterChanged:
                  (bookId, chapter, [sectionHeading, targetVerse]) {
                    _tabManager.updateTabChapter(
                      tabId,
                      bookId,
                      chapter,
                      sectionHeading,
                      targetVerse,
                    );
                    if (audioManager != null &&
                        audioManager.isPlayerVisible.value &&
                        audioManager.audioTabIdNotifier.value == tabId) {
                      final currentAudioBook =
                          _syncedAudioBookId ??
                          audioManager.audioHandler.currentBookId;
                      final currentAudioChapter =
                          _syncedAudioChapter ??
                          audioManager.audioHandler.currentChapter;
                      if (bookId != currentAudioBook ||
                          chapter != currentAudioChapter) {
                        _syncedAudioBookId = bookId;
                        _syncedAudioChapter = chapter;
                        unawaited(
                          audioManager.navigateTabToChapter(
                            bookId,
                            chapter,
                            targetVerse: targetVerse,
                          ),
                        );
                      }
                    }
                  },
            ),
          );

    return Offstage(
      key: ValueKey('tab_slot_$tabId'),
      offstage: !isVisible,
      child: TickerMode(enabled: isVisible, child: child),
    );
  }

  void _onTabManagerChanged() {
    _syncLiveTabs();
    if (_chapterChooserNotifier.value != null) {
      _chapterChooserNotifier.value = null;
    }
    final manager = _cachedAudioManager;
    if (manager != null && manager.isPlayerVisible.value) {
      final audioTabId = manager.audioTabIdNotifier.value;
      if (audioTabId != null && _tabManager.tabById(audioTabId) == null) {
        _syncedAudioBookId = null;
        _syncedAudioChapter = null;
        unawaited(manager.closePlayer());
      }
    }
  }

  void _onPlayerVisibilityChanged() {
    final manager = _cachedAudioManager;
    if (manager != null) {
      if (manager.isPlayerVisible.value) {
        manager.audioTabIdNotifier.value ??= _tabManager.activeTabId;
      } else {
        _syncedAudioBookId = null;
        _syncedAudioChapter = null;
      }
    }
    if (mounted) {
      setState(() {});
    }
  }

  void _attachAudioManager(AudioPlaybackManager manager) {
    _cachedAudioManager = manager;
    manager.isPlayerVisible.addListener(_onPlayerVisibilityChanged);
    manager.playbackErrorNotifier.addListener(_onAudioError);
    manager.onChapterChanged = _onAudioChapterChanged;
    manager.selectFirstVoice = _selectFirstAudioVoice;
  }

  Future<AudioVoice?> _selectFirstAudioVoice() async {
    if (!mounted) return null;
    return showFirstPlayVoiceDialog(context, manager: _cachedAudioManager);
  }

  AudioPlaybackManager? get _audioManager {
    if (_cachedAudioManager == null &&
        getIt.isRegistered<AudioPlaybackManager>()) {
      _attachAudioManager(getIt<AudioPlaybackManager>());
    }
    return _cachedAudioManager;
  }

  @override
  void dispose() {
    _tabManager.removeListener(_onTabManagerChanged);
    if (_isDistractionFree) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    _cachedAudioManager?.isPlayerVisible.removeListener(
      _onPlayerVisibilityChanged,
    );
    _cachedAudioManager?.playbackErrorNotifier.removeListener(_onAudioError);
    if (_cachedAudioManager?.onChapterChanged == _onAudioChapterChanged) {
      _cachedAudioManager?.onChapterChanged = null;
    }
    if (_cachedAudioManager?.selectFirstVoice == _selectFirstAudioVoice) {
      _cachedAudioManager?.selectFirstVoice = null;
    }
    _deepLinkHandler?.dispose();
    _playlistShareHandler?.dispose();
    _chapterChooserNotifier.dispose();
    super.dispose();
  }

  void _onAudioChapterChanged(int bookId, int chapter) {
    if (!mounted) return;
    final prevBook = _syncedAudioBookId;
    final prevChapter = _syncedAudioChapter;
    _syncedAudioBookId = bookId;
    _syncedAudioChapter = chapter;

    final audioTabId = _cachedAudioManager?.audioTabIdNotifier.value;
    if (audioTabId == null) {
      _tabManager.updateActiveChapter(bookId, chapter);
      return;
    }

    final audioTab = _tabManager.tabById(audioTabId);
    if (audioTab == null || audioTab.isPlaylist) return;
    if (audioTab.bookId == bookId && audioTab.chapter == chapter) return;

    final isOnSyncedChapter =
        prevBook == null ||
        prevChapter == null ||
        (audioTab.bookId == prevBook && audioTab.chapter == prevChapter);
    if (isOnSyncedChapter) {
      _tabManager.updateTabChapter(audioTabId, bookId, chapter);
    }
  }

  void _openExpandedAudioSheet(AudioPlaybackManager audioManager) {
    showAudioPlayerModalSheet(context, audioManager);
  }

  void _onAudioError() {
    final err = _cachedAudioManager?.playbackErrorNotifier.value;
    if (err != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(err), duration: const Duration(seconds: 4)),
      );
    }
  }

  void _toggleDistractionFree() {
    if (_isDistractionFree) {
      _exitDistractionFree();
    } else {
      _enterDistractionFree();
    }
  }

  void _enterDistractionFree() {
    setState(() {
      _isDistractionFree = true;
    });
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  void _exitDistractionFree() {
    setState(() {
      _isDistractionFree = false;
    });
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  Widget _buildBookChooser() {
    void onSelected(int bookId, int chapter, [String? sectionHeading]) {
      _chapterChooserNotifier.value = null;
      _tabManager.openTab(bookId, chapter, sectionHeading);
    }

    void onVerseSelected(int bookId, int chapter, int verse) {
      _chapterChooserNotifier.value = null;
      _tabManager.openTab(bookId, chapter, null, verse);
    }

    final appState = getIt.isRegistered<AppState>() ? getIt<AppState>() : null;
    if (appState != null) {
      return ValueListenableBuilder<BookChooserStyle>(
        valueListenable: appState.bookChooserStyleNotifier,
        builder: (context, style, _) {
          if (style == BookChooserStyle.list) {
            return ListBookChooser(
              onSelected: onSelected,
              onVerseSelected: onVerseSelected,
            );
          }
          return BookChooser(
            onSelected: onSelected,
            onVerseSelected: onVerseSelected,
          );
        },
      );
    }

    final userSettings = getIt.isRegistered<UserSettings>()
        ? getIt<UserSettings>()
        : null;
    final style = userSettings?.bookChooserStyle ?? BookChooserStyle.grid;
    if (style == BookChooserStyle.list) {
      return ListBookChooser(
        onSelected: onSelected,
        onVerseSelected: onVerseSelected,
      );
    }
    return BookChooser(
      onSelected: onSelected,
      onVerseSelected: onVerseSelected,
    );
  }

  @override
  Widget build(BuildContext context) {
    final audioManager = _audioManager;

    return ListenableBuilder(
      listenable: _tabManager,
      builder: (context, child) {
        final tabs = _tabManager.tabs;
        final activeTab = _tabManager.activeTab;
        final isAdding = _tabManager.isAddingTab;
        final hasTabs = tabs.isNotEmpty && activeTab != null;

        if (!hasTabs && _isDistractionFree) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _isDistractionFree) {
              _exitDistractionFree();
            }
          });
        }

        return ValueListenableBuilder<(int, int, int?)?>(
          valueListenable: _chapterChooserNotifier,
          builder: (context, chapterChooserValue, _) {
            return PopScope(
              canPop:
                  !isAdding &&
                  !_isDistractionFree &&
                  chapterChooserValue == null,
              onPopInvokedWithResult: (didPop, result) {
                if (!didPop) {
                  if (_chapterChooserNotifier.value != null) {
                    _chapterChooserNotifier.value = null;
                  } else if (_isDistractionFree) {
                    _exitDistractionFree();
                  } else if (isAdding) {
                    _tabManager.cancelAddingTab();
                  }
                }
              },
              child: Scaffold(
                drawer: _isDistractionFree ? null : const AppDrawer(),
                onDrawerChanged: (isOpen) {
                  if (isOpen) {
                    _chapterChooserNotifier.value = null;
                  }
                },
                drawerEnableOpenDragGesture: !_isDistractionFree,
                extendBodyBehindAppBar: hasTabs && !isAdding,
                appBar: (hasTabs && !isAdding)
                    ? PreferredSize(
                        preferredSize: const Size.fromHeight(kToolbarHeight),
                        child: AnimatedSlide(
                          key: const Key('app_bar_animated_slide'),
                          offset: _isDistractionFree
                              ? const Offset(0, -1)
                              : Offset.zero,
                          duration: const Duration(milliseconds: 250),
                          curve: Curves.easeInOut,
                          child: AnimatedOpacity(
                            opacity: _isDistractionFree ? 0.0 : 1.0,
                            duration: const Duration(milliseconds: 250),
                            child: IgnorePointer(
                              ignoring: _isDistractionFree,
                              child: ExcludeSemantics(
                                excluding: _isDistractionFree,
                                child: AppBar(
                                titleSpacing: 0,
                                title: SizedBox(
                                  height: kToolbarHeight,
                                  child: ChapterTabsBar(
                                    tabManager: _tabManager,
                                    onTabsSheetOpened: () {
                                      _chapterChooserNotifier.value = null;
                                    },
                                    onActiveTabTapped: (tab) async {
                                      if (_chapterChooserNotifier.value !=
                                          null) {
                                        _chapterChooserNotifier.value = null;
                                        return;
                                      }
                                      if (tab.isPlaylist) {
                                        if (getIt
                                            .isRegistered<PlaylistService>()) {
                                          final playlist =
                                              await getIt<PlaylistService>()
                                                  .getPlaylist(tab.playlistId!);
                                          if (playlist != null &&
                                              context.mounted) {
                                            await Navigator.push(
                                              context,
                                              MaterialPageRoute(
                                                builder: (context) =>
                                                    PlaylistEditorPage(
                                                      playlist: playlist,
                                                    ),
                                              ),
                                            );
                                          }
                                        }
                                        return;
                                      }
                                      final chapterCount =
                                          bookIdToChapterCountMap[tab.bookId] ??
                                          1;
                                      final initialChapter =
                                          _resolveShowVerseGrid()
                                          ? tab.chapter
                                          : null;
                                      _chapterChooserNotifier.value = (
                                        tab.bookId!,
                                        chapterCount,
                                        initialChapter,
                                      );
                                    },
                                    onEmptySpaceTapped: () {
                                      _chapterChooserNotifier.value = null;
                                      _tabManager.startAddingTab();
                                    },
                                    onCloseAll: () {
                                      _chapterChooserNotifier.value = null;
                                      _tabManager.closeAllTabs();
                                    },
                                  ),
                                ),
                                actions: [
                                  IconButton(
                                    icon: const Icon(Icons.add),
                                    tooltip: 'Open Chapter',
                                    onPressed: () {
                                      _chapterChooserNotifier.value = null;
                                      _tabManager.startAddingTab();
                                    },
                                  ),
                                  PopupMenuButton<String>(
                                    icon: const Icon(Icons.more_vert),
                                    tooltip: 'More options',
                                    onSelected: (value) async {
                                      _chapterChooserNotifier.value = null;
                                      if (value == 'search') {
                                        Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                            builder: (context) =>
                                                const SearchPage(),
                                          ),
                                        );
                                      } else if (value == 'edit_playlist') {
                                        if (getIt
                                            .isRegistered<PlaylistService>()) {
                                          final playlist =
                                              await getIt<PlaylistService>()
                                                  .getPlaylist(
                                                    activeTab.playlistId!,
                                                  );
                                          if (playlist != null &&
                                              context.mounted) {
                                            await Navigator.push(
                                              context,
                                              MaterialPageRoute(
                                                builder: (context) =>
                                                    PlaylistEditorPage(
                                                      playlist: playlist,
                                                    ),
                                              ),
                                            );
                                          }
                                        }
                                      } else if (value ==
                                          'toggle_playlist_highlights') {
                                        final appState =
                                            getIt.isRegistered<AppState>()
                                            ? getIt<AppState>()
                                            : null;
                                        if (appState != null) {
                                          await appState
                                              .setShowHighlightsInPlaylists(
                                                !appState
                                                    .showHighlightsInPlaylists,
                                              );
                                        } else if (getIt
                                            .isRegistered<UserSettings>()) {
                                          final settings =
                                              getIt<UserSettings>();
                                          await settings
                                              .setShowHighlightsInPlaylists(
                                                !settings
                                                    .showHighlightsInPlaylists,
                                              );
                                          if (mounted) setState(() {});
                                        }
                                      } else if (value == 'play') {
                                        if (activeTab.bookId != null &&
                                            activeTab.chapter != null) {
                                          audioManager?.playOrToggleChapter(
                                            activeTab.bookId!,
                                            activeTab.chapter!,
                                          );
                                        }
                                      }
                                    },
                                    itemBuilder: (context) {
                                      if (!activeTab.isPlaylist) {
                                        return const [
                                          PopupMenuItem(
                                            value: 'search',
                                            child: Row(
                                              children: [
                                                Icon(Icons.search),
                                                SizedBox(width: 12),
                                                Expanded(child: Text('Search')),
                                              ],
                                            ),
                                          ),
                                          PopupMenuItem(
                                            value: 'play',
                                            child: Row(
                                              children: [
                                                Icon(Icons.play_arrow),
                                                SizedBox(width: 12),
                                                Expanded(
                                                  child: Text('Play Audio'),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ];
                                      }
                                      final showHighlights =
                                          getIt.isRegistered<AppState>()
                                          ? getIt<AppState>()
                                                .showHighlightsInPlaylists
                                          : (getIt.isRegistered<UserSettings>()
                                                ? getIt<UserSettings>()
                                                      .showHighlightsInPlaylists
                                                : true);
                                      return [
                                        const PopupMenuItem(
                                          value: 'edit_playlist',
                                          child: Row(
                                            children: [
                                              Icon(Icons.edit_outlined),
                                              SizedBox(width: 12),
                                              Expanded(
                                                child: Text('Edit Playlist'),
                                              ),
                                            ],
                                          ),
                                        ),
                                        PopupMenuItem(
                                          value: 'toggle_playlist_highlights',
                                          child: Row(
                                            children: [
                                              Icon(
                                                showHighlights
                                                    ? Icons
                                                          .format_color_reset_outlined
                                                    : Icons.border_color,
                                              ),
                                              const SizedBox(width: 12),
                                              Expanded(
                                                child: Text(
                                                  showHighlights
                                                      ? 'Hide Highlights & Notes'
                                                      : 'Show Highlights & Notes',
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const PopupMenuItem(
                                          value: 'search',
                                          child: Row(
                                            children: [
                                              Icon(Icons.search),
                                              SizedBox(width: 12),
                                              Expanded(child: Text('Search')),
                                            ],
                                          ),
                                        ),
                                      ];
                                    },
                                  ),
                                ],
                              ),
                              ),
                            ),
                          ),
                        ),
                      )
                    : AppBar(
                        titleSpacing: 0,
                        title: const Text('Berean Standard Bible'),
                        leading: isAdding
                            ? IconButton(
                                icon: const Icon(Icons.arrow_back),
                                tooltip: 'Cancel',
                                onPressed: _tabManager.cancelAddingTab,
                              )
                            : null,
                        actions: [
                          if (isAdding)
                            IconButton(
                              icon: const Icon(Icons.close),
                              tooltip: 'Cancel',
                              onPressed: _tabManager.cancelAddingTab,
                            )
                          else
                            IconButton(
                              icon: const Icon(Icons.search),
                              tooltip: 'Search',
                              onPressed: () {
                                _chapterChooserNotifier.value = null;
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (context) => const SearchPage(),
                                  ),
                                );
                              },
                            ),
                        ],
                      ),
                body: Stack(
                  fit: StackFit.expand,
                  children: [
                    for (final liveTabId in _liveTabIds)
                      if (_tabManager.tabById(liveTabId) case final tab?)
                        _buildLiveTabSlot(
                          tab: tab,
                          isVisible:
                              hasTabs && !isAdding && tab.id == activeTab.id,
                          audioManager: audioManager,
                        ),
                    if (!hasTabs || isAdding)
                      SafeArea(child: _buildBookChooser()),
                  ],
                ),
                bottomNavigationBar:
                    (!_isDistractionFree &&
                        audioManager != null &&
                        audioManager.isPlayerVisible.value)
                    ? AudioPlayerBottomBar(
                        manager: audioManager,
                        onOpenExpandedSheet: () =>
                            _openExpandedAudioSheet(audioManager),
                      )
                    : null,
              ),
            );
          },
        );
      },
    );
  }
}
