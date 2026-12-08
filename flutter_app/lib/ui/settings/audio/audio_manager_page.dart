import 'dart:async';

import 'package:bsb/infrastructure/audio/audio_download_service.dart';
import 'package:bsb/infrastructure/audio/audio_models.dart';
import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/ui/settings/audio/audio_download_dialog.dart';
import 'package:bsb/ui/settings/audio/book_audio_page.dart';
import 'package:database_builder/database_builder.dart';
import 'package:material_ui/material_ui.dart';

/// Main Audio Downloads management screen listing Barry Hays attribution,
/// total storage usage, `Delete All`, and all 66 Bible books.
class AudioManagerPage extends StatefulWidget {
  final AudioDownloadService? downloadService;
  final DatabaseHelper? dbHelper;

  const AudioManagerPage({
    super.key,
    this.downloadService,
    this.dbHelper,
  });

  @override
  State<AudioManagerPage> createState() => _AudioManagerPageState();
}

class _AudioManagerPageState extends State<AudioManagerPage> {
  late final AudioDownloadService _downloadService;
  Map<int, int>? _bundledSizes;

  @override
  void initState() {
    super.initState();
    _downloadService = widget.downloadService ?? getIt<AudioDownloadService>();
    unawaited(_downloadService.ensureIndexed());
    unawaited(_loadBundledSizes());
  }

  Future<void> _loadBundledSizes() async {
    final helper =
        widget.dbHelper ??
        (getIt.isRegistered<DatabaseHelper>() ? getIt<DatabaseHelper>() : null);
    if (helper == null) return;
    try {
      final sizes = await helper.getAudioChapterSizes();
      if (mounted) {
        setState(() {
          _bundledSizes = sizes;
        });
      }
    } catch (_) {}
  }

  int? _bundledBookBytes(int bookId, int totalChapters) {
    final sizes = _bundledSizes;
    if (sizes == null) return null;
    var sum = 0;
    for (var ch = 1; ch <= totalChapters; ch++) {
      sum += sizes[bookId * 1000 + ch] ?? 0;
    }
    return sum;
  }

  Future<void> _confirmDeleteAll(int totalBytes) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete All Audio'),
        content: Text(
          'Delete all downloaded audio (${formatAudioBytes(totalBytes)})?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _downloadService.deleteAll();
    }
  }

  Future<void> _confirmDeleteBook(
    int bookId,
    String bookName,
    int diskBytes,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Delete $bookName'),
        content: Text(
          'Delete $bookName (${formatAudioBytes(diskBytes)})?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _downloadService.deleteBook(bookId);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Audio Downloads')),
      body: SafeArea(
        top: false,
        child: ValueListenableBuilder<AudioStorageSnapshot>(
          valueListenable: _downloadService.storageNotifier,
          builder: (context, snapshot, _) {
            final totalBytes = snapshot.totalDownloadedBytes;

            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Audio narrated by Barry Hays',
                              style: theme.textTheme.titleSmall,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${formatAudioBytes(totalBytes)} used',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      TextButton(
                        onPressed: totalBytes > 0
                            ? () => _confirmDeleteAll(totalBytes)
                            : null,
                        child: const Text('Delete All'),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView.builder(
                    itemCount: 66,
                    itemBuilder: (context, index) {
                      final bookId = index + 1;
                      final bookName =
                          bookIdToBookNameMap[bookId] ?? 'Book $bookId';
                      final totalChapters =
                          bookIdToChapterCountMap[bookId] ?? 1;
                      final downloadedCount = snapshot
                          .bookDownloadedChapterCount(bookId);
                      final diskBytes = snapshot.bookDownloadedBytes(bookId);
                      final bundledBytes = _bundledBookBytes(
                        bookId,
                        totalChapters,
                      );

                      final String subtitle;
                      final Widget trailing;

                      if (downloadedCount == 0) {
                        subtitle = bundledBytes != null
                            ? '0 / $totalChapters chapters · ${formatAudioBytes(bundledBytes)}'
                            : '0 / $totalChapters chapters';
                        trailing = IconButton(
                          icon: const Icon(Icons.download_outlined),
                          tooltip: 'Download $bookName',
                          onPressed: () => AudioDownloadDialog.showBook(
                            context,
                            downloadService: _downloadService,
                            bookId: bookId,
                          ),
                        );
                      } else if (downloadedCount < totalChapters) {
                        subtitle =
                            '$downloadedCount / $totalChapters chapters · ${formatAudioBytes(diskBytes)} used';
                        trailing = Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.download_outlined),
                              tooltip: 'Download Remaining $bookName',
                              onPressed: () => AudioDownloadDialog.showBook(
                                context,
                                downloadService: _downloadService,
                                bookId: bookId,
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline),
                              tooltip: 'Delete $bookName',
                              onPressed: () => _confirmDeleteBook(
                                bookId,
                                bookName,
                                diskBytes,
                              ),
                            ),
                          ],
                        );
                      } else {
                        subtitle =
                            '$totalChapters / $totalChapters chapters · ${formatAudioBytes(diskBytes)}';
                        trailing = IconButton(
                          icon: const Icon(Icons.delete_outline),
                          tooltip: 'Delete $bookName',
                          onPressed: () => _confirmDeleteBook(
                            bookId,
                            bookName,
                            diskBytes,
                          ),
                        );
                      }

                      return ListTile(
                        title: Text(bookName),
                        subtitle: Text(subtitle),
                        trailing: trailing,
                        onTap: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => BookAudioPage(
                                bookId: bookId,
                                bundledChapterSizes: _bundledSizes,
                                downloadService: _downloadService,
                                dbHelper: widget.dbHelper,
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
