import 'dart:async';

import 'package:bsb/infrastructure/audio/audio_download_service.dart';
import 'package:bsb/infrastructure/audio/audio_models.dart';
import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/ui/settings/audio/audio_download_dialog.dart';
import 'package:bsb/ui/settings/audio/book_audio_page.dart';
import 'package:bsb/ui/settings/user_settings.dart';
import 'package:database_builder/database_builder.dart';
import 'package:material_ui/material_ui.dart';

/// Main Audio Downloads management screen listing Kokoro attribution, a
/// `Female` / `Male` voice selector, per-voice storage usage, voice-scoped
/// `Delete All`, and all 66 Bible books.
class AudioManagerPage extends StatefulWidget {
  final AudioDownloadService? downloadService;
  final DatabaseHelper? dbHelper;
  final AudioVoice? initialVoice;

  const AudioManagerPage({
    super.key,
    this.downloadService,
    this.dbHelper,
    this.initialVoice,
  });

  @override
  State<AudioManagerPage> createState() => _AudioManagerPageState();
}

class _AudioManagerPageState extends State<AudioManagerPage> {
  late final AudioDownloadService _downloadService;
  late AudioVoice _selectedVoice;
  final Map<AudioVoice, Map<int, int>> _bundledSizesByVoice = {};

  @override
  void initState() {
    super.initState();
    _downloadService = widget.downloadService ?? getIt<AudioDownloadService>();
    _selectedVoice =
        widget.initialVoice ??
        (getIt.isRegistered<UserSettings>()
            ? getIt<UserSettings>().audioVoice
            : null) ??
        AudioVoice.female;
    unawaited(_downloadService.ensureIndexed());
    unawaited(_loadBundledSizes(_selectedVoice));
  }

  Future<void> _loadBundledSizes(AudioVoice voice) async {
    if (_bundledSizesByVoice.containsKey(voice)) return;
    final helper =
        widget.dbHelper ??
        (getIt.isRegistered<DatabaseHelper>() ? getIt<DatabaseHelper>() : null);
    if (helper == null) return;
    try {
      final sizes = await helper.getAudioChapterSizes(voice.dbId);
      if (mounted) {
        setState(() {
          _bundledSizesByVoice[voice] = sizes;
        });
      }
    } catch (_) {}
  }

  int? _bundledBookBytes(AudioVoice voice, int bookId, int totalChapters) {
    final sizes = _bundledSizesByVoice[voice];
    if (sizes == null) return null;
    var sum = 0;
    for (var ch = 1; ch <= totalChapters; ch++) {
      sum += sizes[bookId * 1000 + ch] ?? 0;
    }
    return sum;
  }

  void _selectVoice(AudioVoice voice) {
    if (_selectedVoice == voice) return;
    setState(() {
      _selectedVoice = voice;
    });
    unawaited(_loadBundledSizes(voice));
  }

  Future<void> _confirmDeleteAll(AudioVoice voice, int voiceBytes) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Delete All ${voice.label} Audio'),
        content: Text(
          'Delete all ${voice.label} audio (${formatAudioBytes(voiceBytes)})?',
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
      await _downloadService.deleteVoice(voice);
    }
  }

  Future<void> _confirmDeleteBook(
    AudioVoice voice,
    int bookId,
    String bookName,
    int diskBytes,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Delete $bookName'),
        content: Text(
          'Delete $bookName (${voice.label}, ${formatAudioBytes(diskBytes)})?',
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
      await _downloadService.deleteBook(voice, bookId);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final selectedVoice = _selectedVoice;

    return Scaffold(
      appBar: AppBar(title: const Text('Audio Downloads')),
      body: SafeArea(
        top: false,
        child: ValueListenableBuilder<AudioStorageSnapshot>(
          valueListenable: _downloadService.storageNotifier,
          builder: (context, snapshot, _) {
            if (!snapshot.isInitialized) {
              return const Center(
                child: CircularProgressIndicator(
                  semanticsLabel: 'Loading audio downloads',
                ),
              );
            }
            final voiceBytes = snapshot.voiceDownloadedBytes(selectedVoice);
            final combinedBytes = snapshot.totalDownloadedBytes;
            final otherVoiceHasDownloads = AudioVoice.values.any(
              (v) =>
                  v != selectedVoice && snapshot.voiceDownloadedBytes(v) > 0,
            );

            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Public-domain AI narration (Kokoro)',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 10),
                      SegmentedButton<AudioVoice>(
                        key: const ValueKey('audio_manager_voice_selector'),
                        segments: AudioVoice.values
                            .map(
                              (v) => ButtonSegment<AudioVoice>(
                                value: v,
                                label: Text(v.label),
                              ),
                            )
                            .toList(),
                        selected: {selectedVoice},
                        onSelectionChanged: (selection) {
                          if (selection.isNotEmpty) {
                            _selectVoice(selection.first);
                          }
                        },
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${selectedVoice.label}: ${formatAudioBytes(voiceBytes)} used',
                                  style: theme.textTheme.bodyMedium,
                                ),
                                if (otherVoiceHasDownloads)
                                  Text(
                                    'Total (all voices): ${formatAudioBytes(combinedBytes)}',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          TextButton(
                            onPressed: voiceBytes > 0
                                ? () => _confirmDeleteAll(
                                    selectedVoice,
                                    voiceBytes,
                                  )
                                : null,
                            child: const Text('Delete All'),
                          ),
                        ],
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
                          .bookDownloadedChapterCount(selectedVoice, bookId);
                      final diskBytes = snapshot.bookDownloadedBytes(
                        selectedVoice,
                        bookId,
                      );
                      final bundledBytes = _bundledBookBytes(
                        selectedVoice,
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
                            voice: selectedVoice,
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
                                voice: selectedVoice,
                                bookId: bookId,
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline),
                              tooltip: 'Delete $bookName',
                              onPressed: () => _confirmDeleteBook(
                                selectedVoice,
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
                            selectedVoice,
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
                                voice: selectedVoice,
                                bookId: bookId,
                                bundledChapterSizes:
                                    _bundledSizesByVoice[selectedVoice],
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
