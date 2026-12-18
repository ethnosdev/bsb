import 'dart:async';

import 'package:bsb/infrastructure/audio/audio_download_service.dart';
import 'package:bsb/infrastructure/audio/audio_models.dart';
import 'package:bsb/infrastructure/audio/audio_url_resolver.dart';
import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/ui/settings/audio/audio_download_dialog.dart';
import 'package:database_builder/database_builder.dart';
import 'package:material_ui/material_ui.dart';

/// Displays per-chapter audio download and immediate delete controls for a book
/// in the given [voice].
class BookAudioPage extends StatefulWidget {
  final AudioVoice voice;
  final int bookId;
  final Map<int, int>? bundledChapterSizes;
  final AudioDownloadService? downloadService;
  final DatabaseHelper? dbHelper;

  const BookAudioPage({
    super.key,
    required this.voice,
    required this.bookId,
    this.bundledChapterSizes,
    this.downloadService,
    this.dbHelper,
  });

  @override
  State<BookAudioPage> createState() => _BookAudioPageState();
}

class _BookAudioPageState extends State<BookAudioPage> {
  static const AudioUrlResolver _urlResolver = AudioUrlResolver();

  late final AudioDownloadService _downloadService;
  Map<int, int>? _bundledSizes;

  @override
  void initState() {
    super.initState();
    _downloadService = widget.downloadService ?? getIt<AudioDownloadService>();
    _bundledSizes = widget.bundledChapterSizes;
    unawaited(_downloadService.ensureIndexed());
    if (_bundledSizes == null) {
      unawaited(_loadBundledSizes());
    }
  }

  Future<void> _loadBundledSizes() async {
    final helper =
        widget.dbHelper ??
        (getIt.isRegistered<DatabaseHelper>() ? getIt<DatabaseHelper>() : null);
    if (helper == null) return;
    try {
      final sizes = await helper.getAudioChapterSizes(widget.voice.dbId);
      if (mounted) {
        setState(() {
          _bundledSizes = sizes;
        });
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final bookName =
        bookIdToBookNameMap[widget.bookId] ?? 'Book ${widget.bookId}';
    final chapterCount = bookIdToChapterCountMap[widget.bookId] ?? 1;

    return Scaffold(
      appBar: AppBar(title: Text('$bookName (${widget.voice.label})')),
      body: SafeArea(
        top: false,
        child: ValueListenableBuilder<AudioStorageSnapshot>(
          valueListenable: _downloadService.storageNotifier,
          builder: (context, snapshot, _) {
            return ListView.builder(
              itemCount: chapterCount,
              itemBuilder: (context, index) {
                final chapter = index + 1;
                final title = _urlResolver.getChapterTitle(
                  widget.bookId,
                  chapter,
                );
                final diskBytes = snapshot
                    .downloadedBytesByVoice[widget.voice]?[widget
                    .bookId]?[chapter];
                final isDownloaded = diskBytes != null;
                final bundledBytes =
                    _bundledSizes?[widget.bookId * 1000 + chapter];

                final String? subtitleText = isDownloaded
                    ? formatAudioBytes(diskBytes)
                    : (bundledBytes != null
                          ? formatAudioBytes(bundledBytes)
                          : null);

                return ListTile(
                  title: Text(title),
                  subtitle: subtitleText != null ? Text(subtitleText) : null,
                  trailing: isDownloaded
                      ? IconButton(
                          icon: const Icon(Icons.delete_outline),
                          tooltip: 'Delete $title',
                          onPressed: () => unawaited(
                            _downloadService.deleteChapter(
                              widget.voice,
                              widget.bookId,
                              chapter,
                            ),
                          ),
                        )
                      : IconButton(
                          icon: const Icon(Icons.download_outlined),
                          tooltip: 'Download $title',
                          onPressed: () => AudioDownloadDialog.showChapter(
                            context,
                            downloadService: _downloadService,
                            voice: widget.voice,
                            bookId: widget.bookId,
                            chapter: chapter,
                          ),
                        ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}
