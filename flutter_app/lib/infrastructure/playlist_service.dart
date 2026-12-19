import 'package:bsb/ui/tabs/tab_manager.dart';
import 'package:flutter/foundation.dart';
import 'package:bsb/infrastructure/annotation_database.dart';
import 'package:bsb/infrastructure/playlist_models.dart';
import 'package:bsb/infrastructure/service_locator.dart';

class PlaylistService {
  final AnnotationDatabaseHelper _dbHelper;
  final ValueNotifier<int> changeNotifier = ValueNotifier<int>(0);

  PlaylistService({AnnotationDatabaseHelper? dbHelper})
    : _dbHelper = dbHelper ?? getIt<AnnotationDatabaseHelper>();

  Future<List<Playlist>> getPlaylists() async {
    return await _dbHelper.getAllPlaylists();
  }

  Future<Playlist?> getPlaylist(String id) async {
    return await _dbHelper.getPlaylistById(id);
  }

  Future<void> savePlaylist(Playlist playlist) async {
    await _dbHelper.savePlaylist(playlist);
    if (getIt.isRegistered<TabManager>()) {
      getIt<TabManager>().updatePlaylistTitle(playlist.id, playlist.title);
    }
    changeNotifier.value++;
  }

  Future<void> updatePlaylistMetadata(Playlist playlist) async {
    await _dbHelper.updatePlaylistMetadata(playlist);
    if (getIt.isRegistered<TabManager>()) {
      getIt<TabManager>().updatePlaylistTitle(playlist.id, playlist.title);
    }
    changeNotifier.value++;
  }

  Future<void> deletePlaylist(String id) async {
    await _dbHelper.deletePlaylist(id);
    changeNotifier.value++;
  }

  Future<Playlist> duplicatePlaylist(Playlist playlist) async {
    final newPlaylist = playlist.copyWithFreshIds(
      title: '${playlist.title} (Copy)',
    );
    await savePlaylist(newPlaylist);
    return newPlaylist;
  }

  /// Notifies listeners (`PlaylistsPage`, `PlaylistPresentationPage`) that
  /// playlists changed outside `PlaylistService` (e.g., backup restore).
  void notifyChanged() {
    changeNotifier.value++;
  }

  Future<Playlist> touchPlaylist(Playlist playlist) async {
    final updated = playlist.copyWith(updatedAt: DateTime.now());
    await updatePlaylistMetadata(updated);
    return updated;
  }

  Future<void> clearAllPlaylists() async {
    await _dbHelper.clearAllPlaylists();
    changeNotifier.value++;
  }

  Future<void> batchInsertPlaylists(List<Playlist> playlists) async {
    await _dbHelper.batchInsertPlaylists(playlists);
    changeNotifier.value++;
  }
}
