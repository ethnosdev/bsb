import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bsb/infrastructure/playlist_models.dart';
import 'package:bsb/infrastructure/playlist_service.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

class PlaylistShareHandler {
  static const MethodChannel _contentUriChannel = MethodChannel(
    'dev.ethnos.bsb/content_uri',
  );
  static const int maxPlaylistFileBytes = 2 * 1024 * 1024;

  final PlaylistService? _playlistService;
  final Future<Uint8List?> Function(Uri uri, int maxBytes)? _readContentUri;

  PlaylistShareHandler({
    PlaylistService? playlistService,
    this._readContentUri,
  }) : _playlistService =
           playlistService ??
           (getIt.isRegistered<PlaylistService>()
               ? getIt<PlaylistService>()
               : null);

  static Future<Uint8List?> _defaultReadContentUri(Uri uri, int maxBytes) {
    return _contentUriChannel.invokeMethod<Uint8List>('readContentUri', {
      'uri': uri.toString(),
      'maxBytes': maxBytes,
    });
  }

  static Rect? _getSharePositionOrigin(BuildContext context) {
    final box = context.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize) {
      return box.localToGlobal(Offset.zero) & box.size;
    }
    return null;
  }

  static String sanitizeFileName(String title) {
    return title.replaceAll(RegExp(r'[\\/:*?"<>| ]'), '_');
  }

  // --- Compression & URL Encoding ---

  static const int maxCompressedBytes = 256 * 1024; // 256 KB
  static const int maxInflatedBytes = 1024 * 1024; // 1 MB
  static const int _inflateChunkSize = 4096;

  /// Decompresses a zlib stream while aborting as soon as output exceeds
  /// [maxBytes], preventing OOM zlib-bomb attacks.
  @visibleForTesting
  static Uint8List inflateWithLimit(
    List<int> compressed, {
    int maxBytes = maxInflatedBytes,
  }) {
    if (compressed.length > maxCompressedBytes) {
      throw FormatException(
        'Compressed payload (${compressed.length} bytes) exceeds $maxCompressedBytes byte limit',
      );
    }
    final outSink = _BoundedByteSink(maxBytes);
    final inSink = ZLibDecoder().startChunkedConversion(outSink);
    for (
      var offset = 0;
      offset < compressed.length;
      offset += _inflateChunkSize
    ) {
      final end = (offset + _inflateChunkSize < compressed.length)
          ? offset + _inflateChunkSize
          : compressed.length;
      inSink.addSlice(compressed, offset, end, false);
    }
    inSink.close();
    return outSink.takeBytes();
  }

  static String encodePlaylistToUrl(Playlist playlist) {
    final jsonStr = playlist.toJson();
    final bytes = utf8.encode(jsonStr);
    final compressed = zlib.encode(bytes);
    final base64Str = base64Url.encode(compressed);
    return 'bsb://playlist?data=$base64Str';
  }

  static Playlist? decodePlaylistFromUrl(String urlOrData) {
    try {
      String data = urlOrData.trim();
      final regex = RegExp(r'bsb://playlist\?data=([A-Za-z0-9_\-]+)');
      final match = regex.firstMatch(data);
      if (match != null) {
        data = match.group(1)!;
      } else if (data.startsWith('bsb://playlist')) {
        final uri = Uri.parse(data);
        data = uri.queryParameters['data'] ?? '';
      } else if (data.contains('data=')) {
        final dataMatch = RegExp(r'data=([A-Za-z0-9_\-]+)').firstMatch(data);
        if (dataMatch != null) {
          data = dataMatch.group(1)!;
        } else {
          final uri = Uri.tryParse(data);
          if (uri != null && uri.queryParameters.containsKey('data')) {
            data = uri.queryParameters['data']!;
          }
        }
      }

      if (data.isEmpty) return null;

      // Normalize base64Url padding
      var normalized = data.replaceAll('-', '+').replaceAll('_', '/');
      while (normalized.length % 4 != 0) {
        normalized += '=';
      }

      final maxBase64Chars = ((maxCompressedBytes + 2) ~/ 3) * 4;
      if (normalized.length > maxBase64Chars) {
        return null;
      }

      final compressed = base64.decode(normalized);
      final decompressed = inflateWithLimit(compressed);
      final jsonStr = utf8.decode(decompressed);
      return Playlist.fromJson(jsonStr);
    } catch (_) {
      // Fallback: Check if it is direct JSON within size limit
      try {
        final trimmed = urlOrData.trim();
        if (!trimmed.startsWith('{')) return null;
        if (utf8.encode(trimmed).length > maxInflatedBytes) return null;
        return Playlist.fromJson(trimmed);
      } catch (_) {
        return null;
      }
    }
  }

  // --- Export File ---

  Future<void> exportPlaylistFile(
    BuildContext context,
    Playlist playlist,
  ) async {
    final safeTitle = sanitizeFileName(playlist.title);
    final fileName = '$safeTitle.bsbplaylist';
    final jsonContent = playlist.toJson(pretty: true);

    final isDesktop =
        Platform.isMacOS || Platform.isWindows || Platform.isLinux;

    if (isDesktop) {
      final savedUri = await FilePicker.saveFile(
        dialogTitle: 'Export Playlist',
        fileName: fileName,
        bytes: utf8.encode(jsonContent),
      );

      if (savedUri != null && context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Saved playlist to $fileName')));
      }
    } else {
      final origin = _getSharePositionOrigin(context);
      final tempDir = await getTemporaryDirectory();
      final tempFile = File('${tempDir.path}/$fileName');
      await tempFile.writeAsString(jsonContent);

      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(tempFile.path)],
          subject: playlist.title,
          sharePositionOrigin: origin,
        ),
      );
    }
  }

  // --- Copy Share Code ---

  Future<void> copyShareCode(BuildContext context, Playlist playlist) async {
    final code = encodePlaylistToUrl(playlist);
    final text =
        'BSB Playlist: ${playlist.title}\n'
        'To import in the BSB app, copy this message and select "Import from Clipboard" in the Playlists menu:\n'
        '$code';
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Playlist share code copied to clipboard!'),
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  // --- Import File ---

  Future<void> importPlaylistFromFile(BuildContext context) async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['bsbplaylist', 'json'],
    );

    if (file == null) return;

    String content;
    try {
      final bytes = await file.readAsBytes();
      if (bytes.length > maxInflatedBytes) {
        if (context.mounted) {
          _showErrorDialog(context, 'The selected playlist file is too large.');
        }
        return;
      }
      content = utf8.decode(bytes);
    } catch (e) {
      if (context.mounted) {
        _showErrorDialog(context, 'Unable to read file: $e');
      }
      return;
    }

    Playlist playlist;
    try {
      playlist = Playlist.fromJson(content);
    } catch (e) {
      if (context.mounted) {
        _showErrorDialog(context, 'The file is not a valid BSB playlist.');
      }
      return;
    }

    if (!context.mounted) return;
    await _showImportConfirmationDialog(context, playlist);
  }

  // --- Import From Clipboard ---

  Future<void> importFromClipboard(BuildContext context) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';

    if (text.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Clipboard is empty.')));
      }
      return;
    }

    final playlist = decodePlaylistFromUrl(text);
    if (playlist == null) {
      if (context.mounted) {
        _showErrorDialog(
          context,
          'No valid BSB playlist link or data was found in your clipboard.',
        );
      }
      return;
    }

    if (!context.mounted) return;
    await _showImportConfirmationDialog(context, playlist);
  }

  void dispose() {}

  Future<void> handlePlaylistUri(BuildContext context, Uri uri) async {
    final playlist = decodePlaylistFromUrl(uri.toString());
    if (!context.mounted) return;
    if (playlist == null) {
      _showErrorDialog(
        context,
        'This link does not contain a valid BSB playlist.',
      );
      return;
    }
    await _showImportConfirmationDialog(context, playlist);
  }

  Future<void> handleFileUri(BuildContext context, Uri uri) async {
    Uint8List? bytes;
    try {
      if (uri.isScheme('content')) {
        final reader = _readContentUri ?? _defaultReadContentUri;
        bytes = await reader(uri, maxPlaylistFileBytes);
        if (bytes == null) {
          if (context.mounted) {
            _showErrorDialog(context, 'Unable to open the playlist file.');
          }
          return;
        }
      } else if (uri.isScheme('file')) {
        final file = File(uri.toFilePath());
        if (!await file.exists()) {
          if (context.mounted) {
            _showErrorDialog(context, 'The playlist file could not be found.');
          }
          return;
        }
        final length = await file.length();
        if (length > maxPlaylistFileBytes) {
          if (context.mounted) {
            _showErrorDialog(
              context,
              'This playlist file is too large to import (max 2 MB).',
            );
          }
          return;
        }
        bytes = await file.readAsBytes();
      } else {
        if (context.mounted) {
          _showErrorDialog(context, 'Unsupported playlist file link.');
        }
        return;
      }
    } on PlatformException catch (e) {
      if (context.mounted) {
        final msg = e.code == 'FILE_TOO_LARGE'
            ? 'This playlist file is too large to import (max 2 MB).'
            : (e.message ?? 'Unable to read the playlist file.');
        _showErrorDialog(context, msg);
      }
      return;
    } catch (_) {
      if (context.mounted) {
        _showErrorDialog(context, 'Unable to read the playlist file.');
      }
      return;
    }

    Playlist playlist;
    try {
      final content = utf8.decode(bytes);
      playlist = Playlist.fromJson(content);
    } catch (_) {
      if (context.mounted) {
        _showErrorDialog(context, 'The file is not a valid BSB playlist.');
      }
      return;
    }

    if (!context.mounted) return;
    await _showImportConfirmationDialog(context, playlist);
  }

  /// Persists an imported [playlist] under brand-new playlist and item UUIDs
  /// so imports never overwrite existing local playlists or steal items.
  @visibleForTesting
  Future<Playlist> saveImportedPlaylist(Playlist playlist) async {
    final service = _playlistService;
    if (service == null) {
      throw StateError('PlaylistService is not available');
    }
    final isolated = playlist.copyWithFreshIds();
    await service.savePlaylist(isolated);
    return isolated;
  }

  // --- Dialogs ---

  Future<void> _showImportConfirmationDialog(
    BuildContext context,
    Playlist playlist,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Import Playlist'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              playlist.title,
              style: Theme.of(ctx).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              'Contains ${playlist.passageCount} passage${playlist.passageCount == 1 ? '' : 's'} and ${playlist.noteCount} note${playlist.noteCount == 1 ? '' : 's'}.',
              style: Theme.of(ctx).textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            const Text(
              'Would you like to import this playlist into your collection?',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Import'),
          ),
        ],
      ),
    );

    if (confirmed == true && _playlistService != null) {
      try {
        final imported = await saveImportedPlaylist(playlist);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Imported "${imported.title}" successfully!'),
            ),
          );
        }
      } catch (e) {
        if (context.mounted) {
          _showErrorDialog(context, 'Unable to save imported playlist: $e');
        }
      }
    }
  }

  void _showErrorDialog(BuildContext context, String message) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Import Failed'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }
}

class _BoundedByteSink implements Sink<List<int>> {
  _BoundedByteSink(this.maxBytes);

  final int maxBytes;
  final BytesBuilder _builder = BytesBuilder(copy: false);
  int _totalBytes = 0;

  @override
  void add(List<int> chunk) {
    _totalBytes += chunk.length;
    if (_totalBytes > maxBytes) {
      throw FormatException(
        'Inflated playlist payload exceeds $maxBytes byte limit',
      );
    }
    _builder.add(chunk);
  }

  @override
  void close() {}

  Uint8List takeBytes() => _builder.takeBytes();
}
