import 'dart:async';
import 'dart:io';

import 'package:bsb/infrastructure/audio/audio_download_service.dart';
import 'package:bsb/infrastructure/audio/audio_models.dart';
import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/infrastructure/screen_wake_service.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/ui/settings/audio/audio_download_dialog.dart';
import 'package:bsb/ui/settings/audio/audio_manager_page.dart';
import 'package:bsb/ui/settings/audio/book_audio_page.dart';
import 'package:database_builder/database_builder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _MockAudioDownloadService extends AudioDownloadService {
  final List<(AudioVoice, int, int)> deletedChapters = [];
  final List<(AudioVoice, int)> deletedBooks = [];
  final List<AudioVoice> deletedVoices = [];

  Future<BookDownloadResult> Function(
    AudioVoice voice,
    int bookId,
    AudioCancelToken cancelToken,
    void Function(BookDownloadProgress)? onProgress,
  )?
  onDownloadBook;

  Future<File> Function(
    AudioVoice voice,
    int bookId,
    int chapter,
    AudioCancelToken? cancelToken,
    void Function(double?)? onProgress,
  )?
  onDownloadChapter;

  _MockAudioDownloadService({
    AudioStorageSnapshot initialSnapshot = const AudioStorageSnapshot(
      isInitialized: true,
      downloadedBytesByVoice: {},
    ),
  }) : super(isApplePlatform: false) {
    storageNotifier.value = initialSnapshot;
  }

  @override
  Future<void> ensureIndexed() async {
    if (!storageNotifier.value.isInitialized) {
      storageNotifier.value = AudioStorageSnapshot(
        isInitialized: true,
        downloadedBytesByVoice: storageNotifier.value.downloadedBytesByVoice,
      );
    }
  }

  Map<AudioVoice, Map<int, Map<int, int>>> _copyMap() => {
    for (final v in storageNotifier.value.downloadedBytesByVoice.entries)
      v.key: {
        for (final b in v.value.entries) b.key: Map<int, int>.from(b.value),
      },
  };

  @override
  Future<void> deleteChapter(AudioVoice voice, int bookId, int chapter) async {
    deletedChapters.add((voice, bookId, chapter));
    final updated = _copyMap();
    updated[voice]?[bookId]?.remove(chapter);
    if (updated[voice]?[bookId]?.isEmpty ?? false) {
      updated[voice]?.remove(bookId);
    }
    if (updated[voice]?.isEmpty ?? false) {
      updated.remove(voice);
    }
    storageNotifier.value = AudioStorageSnapshot(
      isInitialized: true,
      downloadedBytesByVoice: updated,
    );
  }

  @override
  Future<void> deleteBook(AudioVoice voice, int bookId) async {
    deletedBooks.add((voice, bookId));
    final updated = _copyMap();
    updated[voice]?.remove(bookId);
    if (updated[voice]?.isEmpty ?? false) {
      updated.remove(voice);
    }
    storageNotifier.value = AudioStorageSnapshot(
      isInitialized: true,
      downloadedBytesByVoice: updated,
    );
  }

  @override
  Future<void> deleteVoice(AudioVoice voice) async {
    deletedVoices.add(voice);
    final updated = _copyMap()..remove(voice);
    storageNotifier.value = AudioStorageSnapshot(
      isInitialized: true,
      downloadedBytesByVoice: updated,
    );
  }

  @override
  Future<BookDownloadResult> downloadBook(
    AudioVoice voice,
    int bookId, {
    required AudioCancelToken cancelToken,
    void Function(BookDownloadProgress)? onProgress,
  }) async {
    if (onDownloadBook != null) {
      return onDownloadBook!(voice, bookId, cancelToken, onProgress);
    }
    return const BookDownloadResult(
      status: BookDownloadStatus.completed,
      completedInBatch: 1,
      totalInBatch: 1,
    );
  }

  @override
  Future<File> downloadChapter(
    AudioVoice voice,
    int bookId,
    int chapter, {
    AudioCancelToken? cancelToken,
    void Function(double? progress)? onProgress,
    bool isBackgroundPreDownload = false,
  }) async {
    if (onDownloadChapter != null) {
      return onDownloadChapter!(
        voice,
        bookId,
        chapter,
        cancelToken,
        onProgress,
      );
    }
    return File('/tmp/mock.opus');
  }
}

class _FakeDatabaseHelper extends DatabaseHelper {
  final Map<int, Map<int, int>> sizesByVoiceId;

  _FakeDatabaseHelper(this.sizesByVoiceId);

  @override
  Future<Map<int, int>> getAudioChapterSizes(int voiceId) async =>
      sizesByVoiceId[voiceId] ?? const {};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() async {
    await getIt.reset();
  });

  Map<int, int> buildBundledSizes(int perChapterBytes) {
    final map = <int, int>{};
    for (final entry in bookIdToChapterCountMap.entries) {
      for (var ch = 1; ch <= entry.value; ch++) {
        map[entry.key * 1000 + ch] = perChapterBytes;
      }
    }
    return map;
  }

  group('AudioManagerPage and BookAudioPage', () {
    testWidgets(
      'displays Kokoro disclosure, Female/Male switcher, independent storage, and voice-scoped deletes',
      (tester) async {
        final service = _MockAudioDownloadService(
          initialSnapshot: const AudioStorageSnapshot(
            isInitialized: true,
            downloadedBytesByVoice: {
              AudioVoice.female: {
                2: {1: 500000, 2: 500000},
                8: {1: 400000, 2: 400000, 3: 400000, 4: 400000},
              },
              AudioVoice.male: {
                1: {1: 300000},
              },
            },
          ),
        );
        final dbHelper = _FakeDatabaseHelper({
          AudioVoice.female.dbId: buildBundledSizes(500000),
          AudioVoice.male.dbId: buildBundledSizes(400000),
        });

        await tester.pumpWidget(
          MaterialApp(
            home: AudioManagerPage(
              downloadService: service,
              dbHelper: dbHelper,
              initialVoice: AudioVoice.female,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Audio Downloads'), findsOneWidget);
        expect(find.text('Public-domain AI narration (Kokoro)'), findsOneWidget);
        expect(find.text('Female: 2.6 MB used'), findsOneWidget);
        expect(find.text('Total (all voices): 2.9 MB'), findsOneWidget);

        // Book 1 (Not downloaded in Female -> 50 * 500 KB = 25 MB)
        expect(find.text('Genesis'), findsOneWidget);
        expect(find.text('0 / 50 chapters · 25 MB'), findsOneWidget);

        // Book 2 (Partially downloaded in Female)
        expect(find.text('Exodus'), findsOneWidget);
        expect(find.text('2 / 40 chapters · 1.0 MB used'), findsOneWidget);

        // Switch to Male segment
        await tester.tap(find.text('Male'));
        await tester.pumpAndSettle();
        expect(find.text('Male: 300 KB used'), findsOneWidget);
        expect(find.text('Total (all voices): 2.9 MB'), findsOneWidget);
        expect(find.text('1 / 50 chapters · 300 KB used'), findsOneWidget);

        // Switch back to Female and delete Ruth
        await tester.tap(find.text('Female'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(find.text('Ruth'), 200);
        await tester.tap(find.byTooltip('Delete Ruth'));
        await tester.pumpAndSettle();
        expect(find.text('Delete Ruth (Female, 1.6 MB)?'), findsOneWidget);
        await tester.tap(find.text('Delete'));
        await tester.pumpAndSettle();
        expect(service.deletedBooks, [(AudioVoice.female, 8)]);
        expect(find.text('Female: 1.0 MB used'), findsOneWidget);

        // Delete All for Female leaves Male untouched
        await tester.tap(find.text('Delete All'));
        await tester.pumpAndSettle();
        expect(
          find.text('Delete all Female audio (1.0 MB)?'),
          findsOneWidget,
        );
        await tester.tap(find.text('Delete'));
        await tester.pumpAndSettle();

        expect(service.deletedVoices, [AudioVoice.female]);
        expect(find.text('Female: 0 B used'), findsOneWidget);
        // Combined total remains visible because Male still has downloads.
        expect(find.text('Total (all voices): 300 KB'), findsOneWidget);
      },
    );

    testWidgets(
      'BookAudioPage executes single-chapter delete immediately for its voice',
      (tester) async {
        final service = _MockAudioDownloadService(
          initialSnapshot: const AudioStorageSnapshot(
            isInitialized: true,
            downloadedBytesByVoice: {
              AudioVoice.male: {
                8: {1: 450000},
              },
            },
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: BookAudioPage(
              voice: AudioVoice.male,
              bookId: 8,
              bundledChapterSizes: buildBundledSizes(400000),
              downloadService: service,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Ruth (Male)'), findsOneWidget);
        expect(find.text('Ruth 1'), findsOneWidget);
        expect(find.text('450 KB'), findsOneWidget);
        expect(
          find.descendant(
            of: find.widgetWithText(ListTile, 'Ruth 2'),
            matching: find.text('400 KB'),
          ),
          findsOneWidget,
        );

        await tester.tap(find.byTooltip('Delete Ruth 1'));
        await tester.pumpAndSettle();

        expect(find.byType(AlertDialog), findsNothing);
        expect(service.deletedChapters, [(AudioVoice.male, 8, 1)]);
        expect(find.byTooltip('Download Ruth 1'), findsOneWidget);
      },
    );
  });

  group('AudioDownloadDialog', () {
    testWidgets('auto-pops on completion and releases wake lock', (
      tester,
    ) async {
      final wakeService = ScreenWakeService();
      final service = _MockAudioDownloadService();
      final completer = Completer<BookDownloadResult>();
      service.onDownloadBook = (voice, bookId, token, onProgress) {
        onProgress?.call(
          BookDownloadProgress(
            bookId: bookId,
            completedInBatch: 0,
            totalInBatch: 3,
            currentChapter: 1,
            currentChapterProgress: 0.5,
          ),
        );
        return completer.future;
      };

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => AudioDownloadDialog.showBook(
                  context,
                  downloadService: service,
                  voice: AudioVoice.female,
                  bookId: 8,
                  wakeService: wakeService,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pump();
      expect(find.byType(AudioDownloadDialog), findsOneWidget);
      expect(find.text('Chapter 1 of 3'), findsOneWidget);
      expect(wakeService.isAwake, isTrue);

      completer.complete(
        const BookDownloadResult(
          status: BookDownloadStatus.completed,
          completedInBatch: 3,
          totalInBatch: 3,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(AudioDownloadDialog), findsNothing);
      expect(wakeService.isAwake, isFalse);
    });

    testWidgets(
      'cancel stops batch, releases wake lock, and closes dialog',
      (tester) async {
        final wakeService = ScreenWakeService();
        final service = _MockAudioDownloadService();
        service.onDownloadBook = (voice, bookId, token, onProgress) {
          final completer = Completer<BookDownloadResult>();
          token.addListener(() {
            if (!completer.isCompleted) {
              completer.complete(
                const BookDownloadResult(
                  status: BookDownloadStatus.cancelled,
                  completedInBatch: 1,
                  totalInBatch: 4,
                ),
              );
            }
          });
          return completer.future;
        };

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () => AudioDownloadDialog.showBook(
                    context,
                    downloadService: service,
                    voice: AudioVoice.male,
                    bookId: 8,
                    wakeService: wakeService,
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pump();
        expect(wakeService.isAwake, isTrue);

        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        expect(find.byType(AudioDownloadDialog), findsNothing);
        expect(wakeService.isAwake, isFalse);
      },
    );
  });
}
