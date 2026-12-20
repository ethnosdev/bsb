import 'package:bsb/infrastructure/playlist_models.dart';
import 'package:bsb/infrastructure/playlist_service.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/ui/playlists/playlist_editor_page.dart';
import 'package:bsb/ui/playlists/playlist_share_handler.dart';
import 'package:bsb/ui/tabs/tab_manager.dart';
import 'package:material_ui/material_ui.dart';

class PlaylistsPage extends StatefulWidget {
  const PlaylistsPage({super.key});

  @override
  State<PlaylistsPage> createState() => _PlaylistsPageState();
}

class _PlaylistsPageState extends State<PlaylistsPage> {
  final _playlistService = getIt<PlaylistService>();
  late final PlaylistShareHandler _shareHandler;
  List<Playlist> _playlists = [];
  bool _isLoading = true;
  String? _loadError;
  bool _isEditorOrPresentationOpen = false;

  @override
  void initState() {
    super.initState();
    _shareHandler = PlaylistShareHandler(playlistService: _playlistService);
    _playlistService.changeNotifier.addListener(_loadPlaylists);
    _loadPlaylists();
  }

  @override
  void dispose() {
    _playlistService.changeNotifier.removeListener(_loadPlaylists);
    _shareHandler.dispose();
    super.dispose();
  }

  Future<void> _loadPlaylists() async {
    if (_isEditorOrPresentationOpen) return;
    try {
      final list = await _playlistService.getPlaylists();
      if (mounted) {
        setState(() {
          _playlists = list;
          _loadError = null;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loadError = 'Unable to load playlists.';
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _createPlaylist() async {
    final title = await showDialog<String>(
      context: context,
      builder: (_) => const _CreatePlaylistDialog(),
    );

    if (title != null && title.isNotEmpty && mounted) {
      final newPlaylist = Playlist(title: title);
      await _playlistService.savePlaylist(newPlaylist);

      if (mounted) {
        _isEditorOrPresentationOpen = true;
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => PlaylistEditorPage(playlist: newPlaylist),
          ),
        );
        _isEditorOrPresentationOpen = false;
        if (mounted) _loadPlaylists();
      }
    }
  }

  Future<void> _openEditor(Playlist playlist) async {
    final touched = await _playlistService.touchPlaylist(playlist);
    if (mounted) {
      _isEditorOrPresentationOpen = true;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => PlaylistEditorPage(playlist: touched),
        ),
      );
      _isEditorOrPresentationOpen = false;
      if (mounted) _loadPlaylists();
    }
  }

  Future<void> _present(Playlist playlist) async {
    final touched = await _playlistService.touchPlaylist(playlist);
    if (getIt.isRegistered<TabManager>()) {
      getIt<TabManager>().openPlaylistTab(touched.id, touched.title);
    }
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _deletePlaylist(Playlist playlist) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Playlist'),
        content: Text('Are you sure you want to delete "${playlist.title}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await _playlistService.deletePlaylist(playlist.id);
      if (getIt.isRegistered<TabManager>()) {
        getIt<TabManager>().closePlaylistTab(playlist.id);
      }
    }
  }

  String _formatDate(DateTime dt) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${months[dt.month - 1]} ${dt.day}, ${dt.year}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Playlists'),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert),
            onSelected: (val) {
              if (val == 'import_file') {
                _shareHandler.importPlaylistFromFile(context);
              } else if (val == 'import_clipboard') {
                _shareHandler.importFromClipboard(context);
              }
            },
            itemBuilder: (context) => [
              const PopupMenuItem(
                value: 'import_file',
                child: Row(
                  children: [
                    Icon(Icons.file_open_outlined),
                    SizedBox(width: 12),
                    Expanded(child: Text('Import from File')),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'import_clipboard',
                child: Row(
                  children: [
                    Icon(Icons.paste_outlined),
                    SizedBox(width: 12),
                    Expanded(child: Text('Import from Clipboard')),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _loadError != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_loadError!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton.tonal(
                      onPressed: () {
                        setState(() {
                          _isLoading = true;
                          _loadError = null;
                        });
                        _loadPlaylists();
                      },
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            )
          : _playlists.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32.0),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.playlist_play_rounded,
                      size: 72,
                      color: theme.colorScheme.primary.withValues(alpha: 0.5),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'No Playlists Yet',
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'A playlist is an ordered collection of passages and notes for leading a study or reading topically.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 24),
                    FilledButton.icon(
                      icon: const Icon(Icons.add),
                      label: const Text('Create Playlist'),
                      onPressed: _createPlaylist,
                    ),
                  ],
                ),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              itemCount: _playlists.length,
              itemBuilder: (context, index) {
                final playlist = _playlists[index];
                return Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    title: Text(
                      playlist.title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    subtitle: Text(
                      _formatDate(playlist.updatedAt),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    trailing: PopupMenuButton<String>(
                      icon: const Icon(Icons.more_vert),
                      onSelected: (val) {
                        if (val == 'present') {
                          _present(playlist);
                        } else if (val == 'edit') {
                          _openEditor(playlist);
                        } else if (val == 'duplicate') {
                          _playlistService.duplicatePlaylist(playlist);
                        } else if (val == 'share_file') {
                          _shareHandler.exportPlaylistFile(context, playlist);
                        } else if (val == 'share_code') {
                          _shareHandler.copyShareCode(context, playlist);
                        } else if (val == 'delete') {
                          _deletePlaylist(playlist);
                        }
                      },
                      itemBuilder: (context) => [
                        const PopupMenuItem(
                          value: 'present',
                          child: Row(
                            children: [
                              Icon(Icons.play_circle_outline),
                              SizedBox(width: 12),
                              Expanded(child: Text('Present')),
                            ],
                          ),
                        ),
                        const PopupMenuItem(
                          value: 'edit',
                          child: Row(
                            children: [
                              Icon(Icons.edit_outlined),
                              SizedBox(width: 12),
                              Expanded(child: Text('Edit')),
                            ],
                          ),
                        ),
                        const PopupMenuItem(
                          value: 'duplicate',
                          child: Row(
                            children: [
                              Icon(Icons.copy_outlined),
                              SizedBox(width: 12),
                              Expanded(child: Text('Duplicate')),
                            ],
                          ),
                        ),
                        const PopupMenuItem(
                          value: 'share_file',
                          child: Row(
                            children: [
                              Icon(Icons.share_outlined),
                              SizedBox(width: 12),
                              Expanded(child: Text('Share File (.bsbplaylist)')),
                            ],
                          ),
                        ),
                        const PopupMenuItem(
                          value: 'share_code',
                          child: Row(
                            children: [
                              Icon(Icons.copy_outlined),
                              SizedBox(width: 12),
                              Expanded(child: Text('Copy Share Code')),
                            ],
                          ),
                        ),
                        const PopupMenuItem(
                          value: 'delete',
                          child: Row(
                            children: [
                              Icon(Icons.delete_outline),
                              SizedBox(width: 12),
                              Expanded(child: Text('Delete')),
                            ],
                          ),
                        ),
                      ],
                    ),
                    onTap: () => _present(playlist),
                  ),
                );
              },
            ),
      floatingActionButton: _playlists.isNotEmpty
          ? FloatingActionButton(
              onPressed: _createPlaylist,
              tooltip: 'New Playlist',
              child: const Icon(Icons.add),
            )
          : null,
    );
  }
}

class _CreatePlaylistDialog extends StatefulWidget {
  const _CreatePlaylistDialog();

  @override
  State<_CreatePlaylistDialog> createState() => _CreatePlaylistDialogState();
}

class _CreatePlaylistDialogState extends State<_CreatePlaylistDialog> {
  final TextEditingController _titleController = TextEditingController();

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  void _submit() {
    final trimmed = _titleController.text.trim();
    if (trimmed.isNotEmpty) {
      Navigator.of(context).pop(trimmed);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Create New Playlist'),
      content: TextField(
        controller: _titleController,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: 'Playlist Title',
          border: OutlineInputBorder(),
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Create')),
      ],
    );
  }
}
