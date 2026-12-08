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
  final List<(int, int)> deletedChapters = [];
  final List<int> deletedBooks = [];
  int deleteAllCalls = 0;

  Future<BookDownloadResult> Function(
    int bookId,
    AudioCancelToken cancelToken,
    void Function(BookDownloadProgress)? onProgress,
  )?
  onDownloadBook;

  Future<File> Function(
    int bookId,
    int chapter,
    AudioCancelToken? cancelToken,
    void Function(double?)? onProgress,
  )?
  onDownloadChapter;

  _MockAudioDownloadService({
    AudioStorageSnapshot initialSnapshot = const AudioStorageSnapshot(
      isInitialized: true,
      downloadedBytesByBook: {},
    ),
  }) : super(isApplePlatform: false) {
    storageNotifier.value = initialSnapshot;
  }

  @override
  Future<void> ensureIndexed() async {
    if (!storageNotifier.value.isInitialized) {
      storageNotifier.value = AudioStorageSnapshot(
        isInitialized: true,
        downloadedBytesByBook: storageNotifier.value.downloadedBytesByBook,
      );
    }
  }

  @override
  Future<void> deleteChapter(int bookId, int chapter) async {
    deletedChapters.add((bookId, chapter));
    final updated = <int, Map<int, int>>{
      for (final e in storageNotifier.value.downloadedBytesByBook.entries)
        e.key: Map<int, int>.from(e.value),
    };
    updated[bookId]?.remove(chapter);
    if (updated[bookId]?.isEmpty ?? false) {
      updated.remove(bookId);
    }
    storageNotifier.value = AudioStorageSnapshot(
      isInitialized: true,
      downloadedBytesByBook: updated,
    );
  }

  @override
  Future<void> deleteBook(int bookId) async {
    deletedBooks.add(bookId);
    final updated = <int, Map<int, int>>{
      for (final e in storageNotifier.value.downloadedBytesByBook.entries)
        if (e.key != bookId) e.key: Map<int, int>.from(e.value),
    };
    storageNotifier.value = AudioStorageSnapshot(
      isInitialized: true,
      downloadedBytesByBook: updated,
    );
  }

  @override
  Future<void> deleteAll() async {
    deleteAllCalls++;
    storageNotifier.value = const AudioStorageSnapshot(
      isInitialized: true,
      downloadedBytesByBook: {},
    );
  }

  @override
  Future<BookDownloadResult> downloadBook(
    int bookId, {
    required AudioCancelToken cancelToken,
    void Function(BookDownloadProgress)? onProgress,
  }) async {
    if (onDownloadBook != null) {
      return onDownloadBook!(bookId, cancelToken, onProgress);
    }
    return const BookDownloadResult(
      status: BookDownloadStatus.completed,
      completedInBatch: 1,
      totalInBatch: 1,
    );
  }

  @override
  Future<File> downloadChapter(
    int bookId,
    int chapter, {
    AudioCancelToken? cancelToken,
    void Function(double? progress)? onProgress,
    bool isBackgroundPreDownload = false,
  }) async {
    if (onDownloadChapter != null) {
      return onDownloadChapter!(bookId, chapter, cancelToken, onProgress);
    }
    return File('/tmp/mock.mp3');
  }
}

class _FakeDatabaseHelper extends DatabaseHelper {
  final Map<int, int> sizes;

  _FakeDatabaseHelper(this.sizes);

  @override
  Future<Map<int, int>> getAudioChapterSizes() async => sizes;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() async {
    await getIt.reset();
  });

  Map<int, int> buildBundledSizes() {
    final map = <int, int>{};
    for (final entry in bookIdToChapterCountMap.entries) {
      for (var ch = 1; ch <= entry.value; ch++) {
        map[entry.key * 1000 + ch] = 3000000;
      }
    }
    return map;
  }

  group('AudioManagerPage and BookAudioPage', () {
    testWidgets(
      'displays Barry Hays attribution, 3 book states, and delete confirmations without active-playback warning',
      (tester) async {
        // Book 1 (Genesis, 50 chapters): 0 downloaded -> bundled 150 MB
        // Book 2 (Exodus, 40 chapters): 2 downloaded -> 6.8 MB used
        // Book 8 (Ruth, 4 chapters): all 4 downloaded -> 12 MB
        final service = _MockAudioDownloadService(
          initialSnapshot: const AudioStorageSnapshot(
            isInitialized: true,
            downloadedBytesByBook: {
              2: {1: 3400000, 2: 3400000},
              8: {1: 3000000, 2: 3000000, 3: 3000000, 4: 3000000},
            },
          ),
        );
        final dbHelper = _FakeDatabaseHelper(buildBundledSizes());

        await tester.pumpWidget(
          MaterialApp(
            home: AudioManagerPage(
              downloadService: service,
              dbHelper: dbHelper,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Audio Downloads'), findsOneWidget);
        expect(find.text('Audio narrated by Barry Hays'), findsOneWidget);
        expect(find.text('19 MB used'), findsOneWidget);

        // Book 1 (Not downloaded)
        expect(find.text('Genesis'), findsOneWidget);
        expect(find.text('0 / 50 chapters · 150 MB'), findsOneWidget);

        // Book 2 (Partially downloaded)
        expect(find.text('Exodus'), findsOneWidget);
        expect(find.text('2 / 40 chapters · 6.8 MB used'), findsOneWidget);
        expect(find.byTooltip('Download Remaining Exodus'), findsOneWidget);
        expect(find.byTooltip('Delete Exodus'), findsOneWidget);

        // Book 8 (Fully downloaded)
        await tester.scrollUntilVisible(find.text('Ruth'), 200);
        expect(find.text('Ruth'), findsOneWidget);
        expect(find.text('4 / 4 chapters · 12 MB'), findsOneWidget);
        expect(find.byTooltip('Delete Ruth'), findsOneWidget);

        // Whole-book delete confirmation dialog: freed size, Cancel/Delete, no active-playback text
        await tester.tap(find.byTooltip('Delete Ruth'));
        await tester.pumpAndSettle();
        expect(find.text('Delete Ruth (12 MB)?'), findsOneWidget);
        expect(find.textContaining('playing'), findsNothing);
        expect(find.text('Cancel'), findsOneWidget);
        expect(find.text('Delete'), findsOneWidget);

        await tester.tap(find.text('Delete'));
        await tester.pumpAndSettle();
        expect(service.deletedBooks, [8]);
        expect(find.text('6.8 MB used'), findsOneWidget);

        // Delete All confirmation dialog
        await tester.tap(find.text('Delete All'));
        await tester.pumpAndSettle();
        expect(
          find.text('Delete all downloaded audio (6.8 MB)?'),
          findsOneWidget,
        );
        expect(find.textContaining('playing'), findsNothing);
        await tester.tap(find.text('Delete'));
        await tester.pumpAndSettle();

        expect(service.deleteAllCalls, 1);
        expect(find.text('0 B used'), findsOneWidget);
        final deleteAllButton = tester.widget<TextButton>(
          find.widgetWithText(TextButton, 'Delete All'),
        );
        expect(deleteAllButton.onPressed, isNull);
      },
    );

    testWidgets(
      'BookAudioPage executes single-chapter delete immediately with no confirmation dialog',
      (tester) async {
        final service = _MockAudioDownloadService(
          initialSnapshot: const AudioStorageSnapshot(
            isInitialized: true,
            downloadedBytesByBook: {
              8: {1: 3400000},
            },
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: BookAudioPage(
              bookId: 8,
              bundledChapterSizes: buildBundledSizes(),
              downloadService: service,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Ruth'), findsOneWidget);
        expect(find.text('Ruth 1'), findsOneWidget);
        expect(find.text('3.4 MB'), findsOneWidget);
        expect(find.text('Ruth 2'), findsOneWidget);
        expect(
          find.descendant(
            of: find.widgetWithText(ListTile, 'Ruth 2'),
            matching: find.text('3.0 MB'),
          ),
          findsOneWidget,
        );

        await tester.tap(find.byTooltip('Delete Ruth 1'));
        await tester.pumpAndSettle();

        // No AlertDialog shown; deleted immediately
        expect(find.byType(AlertDialog), findsNothing);
        expect(service.deletedChapters, [(8, 1)]);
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
      service.onDownloadBook = (bookId, token, onProgress) {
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
      expect(find.text('Keep app open while downloading'), findsOneWidget);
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
        service.onDownloadBook = (bookId, token, onProgress) {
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

    testWidgets(
      'book interruption releases wake lock and Retry Remaining re-acquires and finishes',
      (tester) async {
        final wakeService = ScreenWakeService();
        final service = _MockAudioDownloadService();
        var attempt = 0;
        final retryCompleter = Completer<BookDownloadResult>();

        service.onDownloadBook = (bookId, token, onProgress) {
          attempt++;
          if (attempt == 1) {
            return Future.value(
              const BookDownloadResult(
                status: BookDownloadStatus.interrupted,
                completedInBatch: 2,
                totalInBatch: 4,
                errorKind: AudioDownloadErrorKind.offline,
              ),
            );
          }
          return retryCompleter.future;
        };

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () => AudioDownloadDialog.showBook(
                    context,
                    downloadService: service,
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
        await tester.pumpAndSettle();

        expect(
          find.text('Downloaded 2 of 4 chapters — connection interrupted'),
          findsOneWidget,
        );
        expect(find.text('Retry Remaining'), findsOneWidget);
        expect(find.text('Close'), findsOneWidget);
        expect(wakeService.isAwake, isFalse);

        await tester.tap(find.text('Retry Remaining'));
        await tester.pump();
        expect(wakeService.isAwake, isTrue);

        retryCompleter.complete(
          const BookDownloadResult(
            status: BookDownloadStatus.completed,
            completedInBatch: 2,
            totalInBatch: 2,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(AudioDownloadDialog), findsNothing);
        expect(wakeService.isAwake, isFalse);
      },
    );

    testWidgets(
      'single-chapter interruption releases wake lock, offers Retry/Close, and insufficientStorage shows Close',
      (tester) async {
        final wakeService = ScreenWakeService();
        final service = _MockAudioDownloadService();
        var attempt = 0;
        service.onDownloadChapter = (bookId, chapter, token, onProgress) async {
          attempt++;
          if (attempt == 1) {
            throw const AudioDownloadException(
              AudioDownloadErrorKind.offline,
              'offline',
            );
          }
          throw const AudioDownloadException(
            AudioDownloadErrorKind.insufficientStorage,
            'disk full',
          );
        };

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () => AudioDownloadDialog.showChapter(
                    context,
                    downloadService: service,
                    bookId: 8,
                    chapter: 1,
                    wakeService: wakeService,
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        expect(find.text('Download interrupted'), findsOneWidget);
        expect(find.text('Retry'), findsOneWidget);
        expect(wakeService.isAwake, isFalse);

        await tester.tap(find.text('Retry'));
        await tester.pumpAndSettle();

        expect(find.text('Not enough storage space'), findsOneWidget);
        expect(find.text('Close'), findsOneWidget);
        expect(wakeService.isAwake, isFalse);

        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        expect(find.byType(AudioDownloadDialog), findsNothing);
      },
    );
  });
}
