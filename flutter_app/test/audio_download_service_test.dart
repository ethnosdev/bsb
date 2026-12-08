import 'dart:async';
import 'dart:io';

import 'package:bsb/infrastructure/audio/audio_download_service.dart';
import 'package:bsb/infrastructure/audio/audio_models.dart';
import 'package:bsb/infrastructure/audio/audio_url_resolver.dart';
import 'package:bsb/ui/settings/user_settings.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  late Directory tempDir;
  late HttpServer server;
  late String baseUrl;
  late Future<void> Function(HttpRequest request) requestHandler;
  late List<String> requestedPaths;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('audio_download_test_');
    requestedPaths = [];
    requestHandler = (request) async {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
    };
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      requestedPaths.add(request.uri.path);
      await requestHandler(request);
    });
    baseUrl = 'http://${server.address.address}:${server.port}/audio/hays/';
  });

  tearDown(() async {
    await server.close(force: true);
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  AudioDownloadService createService({
    bool isApplePlatform = false,
    UserSettings? userSettings,
  }) {
    return AudioDownloadService(
      urlResolver: AudioUrlResolver(baseUrl: baseUrl),
      rootDirectoryProvider: () async => tempDir,
      isApplePlatform: isApplePlatform,
      userSettings: userSettings,
    );
  }

  group('audio_models helpers', () {
    test('formatAudioBytes formats decimal base-1000 units', () {
      expect(formatAudioBytes(0), '0 B');
      expect(formatAudioBytes(1), '< 1 KB');
      expect(formatAudioBytes(999), '< 1 KB');
      expect(formatAudioBytes(1000), '1 KB');
      expect(formatAudioBytes(512345), '512 KB');
      expect(formatAudioBytes(3400000), '3.4 MB');
      expect(formatAudioBytes(9940000), '9.9 MB');
      expect(formatAudioBytes(10000000), '10 MB');
      expect(formatAudioBytes(168000000), '168 MB');
      expect(formatAudioBytes(1000000000), '1.00 GB');
      expect(formatAudioBytes(1250000000), '1.25 GB');
    });

    test('AudioDeleteScope matches expected chapters', () {
      const ch = AudioDeleteScope.chapter(1, 2);
      expect(ch.matches(1, 2), isTrue);
      expect(ch.matches(1, 3), isFalse);
      expect(ch.matches(2, 2), isFalse);

      const book = AudioDeleteScope.book(19);
      expect(book.matches(19, 1), isTrue);
      expect(book.matches(19, 150), isTrue);
      expect(book.matches(20, 1), isFalse);

      const all = AudioDeleteScope.all();
      expect(all.matches(1, 1), isTrue);
      expect(all.matches(66, 22), isTrue);
    });
  });

  group('AudioDownloadService', () {
    test(
      'creates audio/hays directory before invoking excludeFromBackup on Apple platforms',
      () async {
        const channel = MethodChannel('dev.ethnos.bsb/audio_storage');
        final calls = <(String method, String? path, bool existedAtCall)>[];

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              final args = call.arguments as Map<Object?, Object?>?;
              final path = args?['path'] as String?;
              final existed =
                  path != null &&
                  Directory(p.join(path, 'hays')).existsSync();
              calls.add((call.method, path, existed));
              return null;
            });

        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
        });

        final service = createService(isApplePlatform: true);
        addTearDown(service.dispose);

        await service.ensureIndexed();

        expect(calls.length, 1);
        expect(calls.first.$1, 'excludeFromBackup');
        expect(calls.first.$2, p.join(tempDir.path, 'audio'));
        expect(calls.first.$3, isTrue);
      },
    );

    test(
      'downloads chapter atomically, updates storageNotifier, and skips network on replay',
      () async {
        SharedPreferences.setMockInitialValues({});
        final userSettings = UserSettings();
        await userSettings.init();
        expect(userSettings.hasSeenAudioDownloadNotice, isFalse);

        final payload = List<int>.generate(4096, (i) => i % 251);
        requestHandler = (request) async {
          request.response.statusCode = HttpStatus.ok;
          request.response.headers.contentType = ContentType('audio', 'mpeg');
          request.response.contentLength = payload.length;
          request.response.add(payload);
          await request.response.close();
        };

        final service = createService(userSettings: userSettings);
        addTearDown(service.dispose);

        final progressValues = <double?>[];
        final file = await service.downloadChapter(
          1,
          1,
          onProgress: progressValues.add,
        );

        expect(await file.exists(), isTrue);
        expect(await file.readAsBytes(), payload);
        expect(File('${file.path}.part').existsSync(), isFalse);
        expect(progressValues.first, isNull);
        expect(progressValues.last, 1.0);
        expect(await service.isDownloaded(1, 1), isTrue);
        expect(service.storageNotifier.value.totalDownloadedChapters, 1);
        expect(
          service.storageNotifier.value.totalDownloadedBytes,
          payload.length,
        );
        expect(userSettings.hasSeenAudioDownloadNotice, isTrue);

        // Second call returns cached file with zero HTTP requests.
        requestedPaths.clear();
        final cached = await service.downloadChapter(1, 1);
        expect(cached.path, file.path);
        expect(requestedPaths, isEmpty);
      },
    );

    test(
      'ensureIndexed sweeps orphaned .part and 0-byte .mp3 while preserving active in-flight .part',
      () async {
        final haysDir = Directory(p.join(tempDir.path, 'audio', 'hays'))
          ..createSync(recursive: true);

        // Valid existing file
        final validFile = File(p.join(haysDir.path, 'BSB_01_Gen_001.mp3'))
          ..writeAsBytesSync([1, 2, 3, 4]);
        // Orphaned .part file
        final orphanPart = File(p.join(haysDir.path, 'BSB_01_Gen_002.mp3.part'))
          ..writeAsBytesSync([1, 2]);
        // 0-byte .mp3 file
        final emptyMp3 = File(p.join(haysDir.path, 'BSB_01_Gen_003.mp3'))
          ..writeAsBytesSync([]);

        // Start an in-flight download for Gen 4 that pauses after writing .part bytes.
        final partCreated = Completer<void>();
        final allowFinish = Completer<void>();
        requestHandler = (request) async {
          request.response.statusCode = HttpStatus.ok;
          request.response.headers.contentType = ContentType('audio', 'mpeg');
          request.response.contentLength = 10;
          request.response.add([1, 2, 3, 4, 5]);
          await request.response.flush();
          if (!partCreated.isCompleted) partCreated.complete();
          await allowFinish.future;
          request.response.add([6, 7, 8, 9, 10]);
          await request.response.close();
        };

        final service = createService();
        addTearDown(service.dispose);

        final downloadFuture = service.downloadChapter(1, 4);
        await partCreated.future;
        // Give IOSink a microtask to create BSB_01_Gen_004.mp3.part
        await Future<void>.delayed(const Duration(milliseconds: 20));

        final activePart = File(p.join(haysDir.path, 'BSB_01_Gen_004.mp3.part'));
        expect(activePart.existsSync(), isTrue);

        await service.ensureIndexed();

        expect(validFile.existsSync(), isTrue);
        expect(orphanPart.existsSync(), isFalse);
        expect(emptyMp3.existsSync(), isFalse);
        expect(activePart.existsSync(), isTrue);

        allowFinish.complete();
        final downloaded = await downloadFuture;
        expect(downloaded.existsSync(), isTrue);
        expect(service.storageNotifier.value.isInitialized, isTrue);
        expect(service.storageNotifier.value.totalDownloadedChapters, 2);
        expect(service.storageNotifier.value.totalDownloadedBytes, 14);
      },
    );

    test('rejects HTTP 404, 500, and 302 redirects', () async {
      final service = createService();
      addTearDown(service.dispose);

      // 404
      requestHandler = (request) async {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
      };
      await expectLater(
        () => service.downloadChapter(1, 1),
        throwsA(
          isA<AudioDownloadException>()
              .having((e) => e.kind, 'kind', AudioDownloadErrorKind.serverError)
              .having((e) => e.statusCode, 'statusCode', 404),
        ),
      );

      // 500
      requestHandler = (request) async {
        request.response.statusCode = HttpStatus.internalServerError;
        await request.response.close();
      };
      await expectLater(
        () => service.downloadChapter(1, 2),
        throwsA(
          isA<AudioDownloadException>()
              .having((e) => e.kind, 'kind', AudioDownloadErrorKind.serverError)
              .having((e) => e.statusCode, 'statusCode', 500),
        ),
      );

      // 302 redirect
      requestHandler = (request) async {
        request.response.statusCode = HttpStatus.found;
        request.response.headers.set('location', 'http://example.com/portal');
        await request.response.close();
      };
      await expectLater(
        () => service.downloadChapter(1, 3),
        throwsA(
          isA<AudioDownloadException>()
              .having(
                (e) => e.kind,
                'kind',
                AudioDownloadErrorKind.corruptResponse,
              )
              .having((e) => e.statusCode, 'statusCode', 302),
        ),
      );
    });

    test('rejects non-audio Content-Type responses', () async {
      final service = createService();
      addTearDown(service.dispose);

      for (final mime in [
        ContentType('text', 'html'),
        ContentType('text', 'plain'),
        ContentType('application', 'json'),
      ]) {
        requestHandler = (request) async {
          request.response.statusCode = HttpStatus.ok;
          request.response.headers.contentType = mime;
          request.response.write('<html>captive portal</html>');
          await request.response.close();
        };

        await expectLater(
          () => service.downloadChapter(1, 1),
          throwsA(
            isA<AudioDownloadException>().having(
              (e) => e.kind,
              'kind',
              AudioDownloadErrorKind.corruptResponse,
            ),
          ),
        );
      }
    });

    test('rejects truncated Content-Length responses and deletes .part', () async {
      final service = createService();
      addTearDown(service.dispose);

      requestHandler = (request) async {
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType('audio', 'mpeg');
        request.response.headers.set('content-length', '1000');
        final socket = await request.response.detachSocket(writeHeaders: true);
        socket.add([1, 2, 3, 4, 5]);
        await socket.flush();
        socket.destroy();
      };

      await expectLater(
        () => service.downloadChapter(1, 1),
        throwsA(isA<AudioDownloadException>()),
      );

      expect(await service.isDownloaded(1, 1), isFalse);
      final haysDir = Directory(p.join(tempDir.path, 'audio', 'hays'));
      expect(haysDir.listSync(), isEmpty);
    });

    test(
      'single-flight deduplicates requests and preDownloadChapter does not block interactive cancel',
      () async {
        final started = Completer<void>();
        final release = Completer<void>();
        var serverHits = 0;

        requestHandler = (request) async {
          serverHits++;
          request.response.statusCode = HttpStatus.ok;
          request.response.headers.contentType = ContentType('audio', 'mpeg');
          request.response.contentLength = 10;
          request.response.add([1, 2, 3]);
          await request.response.flush();
          if (!started.isCompleted) started.complete();
          try {
            await release.future;
            request.response.add([4, 5, 6, 7, 8, 9, 10]);
            await request.response.close();
          } catch (_) {}
        };

        final service = createService();
        addTearDown(service.dispose);

        // Start background pre-download first, then join interactively.
        final preFuture = service.preDownloadChapter(1, 5);
        await started.future;

        final token = AudioCancelToken();
        final interactiveFuture = service.downloadChapter(
          1,
          5,
          cancelToken: token,
        );
        // Allow interactiveFuture to attach to the in-flight entry before cancelling.
        await Future<void>.delayed(const Duration(milliseconds: 10));

        // Only 1 HTTP request was made.
        expect(serverHits, 1);

        // Cancelling the interactive token aborts the download even though
        // preDownloadChapter is attached.
        token.cancel();

        await expectLater(
          interactiveFuture,
          throwsA(
            isA<AudioDownloadException>().having(
              (e) => e.kind,
              'kind',
              AudioDownloadErrorKind.cancelled,
            ),
          ),
        );
        await preFuture;
        expect(await service.isDownloaded(1, 5), isFalse);
        release.complete();
      },
    );

    test(
      'ref-counted cancellation keeps transfer alive until all interactive tokens cancel',
      () async {
        final started = Completer<void>();
        final release = Completer<void>();
        requestHandler = (request) async {
          request.response.statusCode = HttpStatus.ok;
          request.response.headers.contentType = ContentType('audio', 'mpeg');
          request.response.contentLength = 6;
          request.response.add([1, 2, 3]);
          await request.response.flush();
          if (!started.isCompleted) started.complete();
          await release.future;
          request.response.add([4, 5, 6]);
          await request.response.close();
        };

        final service = createService();
        addTearDown(service.dispose);

        final tokenA = AudioCancelToken();
        final tokenB = AudioCancelToken();
        final futureA = service.downloadChapter(1, 6, cancelToken: tokenA);
        final futureB = service.downloadChapter(1, 6, cancelToken: tokenB);
        await started.future;

        tokenA.cancel();
        await expectLater(
          futureA,
          throwsA(
            isA<AudioDownloadException>().having(
              (e) => e.kind,
              'kind',
              AudioDownloadErrorKind.cancelled,
            ),
          ),
        );

        // Token B is still active; release server response and verify B succeeds.
        release.complete();
        final file = await futureB;
        expect(await file.readAsBytes(), [1, 2, 3, 4, 5, 6]);
      },
    );

    test(
      'downloadBook skips existing chapters, performs 1 transient retry, retains completed on cancel, and reports interruption',
      () async {
        final haysDir = Directory(p.join(tempDir.path, 'audio', 'hays'))
          ..createSync(recursive: true);
        // Pre-populate Jude chapter 1 (wait: Jude has 1 chapter; use Ruth (book 8, 4 chapters))
        File(
          p.join(haysDir.path, 'BSB_08_Rut_001.mp3'),
        ).writeAsBytesSync([9, 9, 9]);

        var ch2Attempts = 0;
        var failCh4 = false;

        requestHandler = (request) async {
          final path = request.uri.path;
          if (path.endsWith('BSB_08_Rut_002.mp3')) {
            ch2Attempts++;
            if (ch2Attempts == 1) {
              request.response.statusCode = HttpStatus.serviceUnavailable;
              await request.response.close();
              return;
            }
          }
          if (failCh4 && path.endsWith('BSB_08_Rut_004.mp3')) {
            request.response.statusCode = HttpStatus.internalServerError;
            await request.response.close();
            return;
          }
          request.response.statusCode = HttpStatus.ok;
          request.response.headers.contentType = ContentType('audio', 'mpeg');
          request.response.contentLength = 4;
          request.response.add([1, 2, 3, 4]);
          await request.response.close();
        };

        final service = createService();
        addTearDown(service.dispose);

        // First run: fail chapter 4 persistently to test interrupted reporting.
        failCh4 = true;
        final token1 = AudioCancelToken();
        final progressUpdates = <BookDownloadProgress>[];
        final interrupted = await service.downloadBook(
          8,
          cancelToken: token1,
          onProgress: progressUpdates.add,
        );

        expect(ch2Attempts, 2); // 1 transient retry succeeded
        expect(interrupted.status, BookDownloadStatus.interrupted);
        expect(interrupted.completedInBatch, 2); // ch 2 and ch 3 completed
        expect(interrupted.totalInBatch, 3); // ch 1 skipped
        expect(requestedPaths, isNot(contains('/audio/hays/BSB_08_Rut_001.mp3')));
        expect(await service.isDownloaded(8, 2), isTrue);
        expect(await service.isDownloaded(8, 3), isTrue);
        expect(await service.isDownloaded(8, 4), isFalse);

        // Resume: only ch 4 remains; succeeds cleanly.
        failCh4 = false;
        final token2 = AudioCancelToken();
        final completed = await service.downloadBook(8, cancelToken: token2);
        expect(completed.status, BookDownloadStatus.completed);
        expect(completed.completedInBatch, 1);
        expect(completed.totalInBatch, 1);
        expect(await service.isDownloaded(8, 4), isTrue);
      },
    );

    test('downloadBook cancel stops batch and keeps completed chapters', () async {
      final ch2Started = Completer<void>();
      requestHandler = (request) async {
        final path = request.uri.path;
        if (path.endsWith('BSB_08_Rut_001.mp3')) {
          request.response.statusCode = HttpStatus.ok;
          request.response.headers.contentType = ContentType('audio', 'mpeg');
          request.response.contentLength = 4;
          request.response.add([1, 2, 3, 4]);
          await request.response.close();
          return;
        }
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType('audio', 'mpeg');
        request.response.contentLength = 8;
        request.response.add([1, 2, 3, 4]);
        await request.response.flush();
        if (!ch2Started.isCompleted) ch2Started.complete();
        await Future<void>.delayed(const Duration(seconds: 5));
        try {
          await request.response.close();
        } catch (_) {}
      };

      final service = createService();
      addTearDown(service.dispose);

      final token = AudioCancelToken();
      final resultFuture = service.downloadBook(8, cancelToken: token);
      await ch2Started.future;
      token.cancel();

      final result = await resultFuture;
      expect(result.status, BookDownloadStatus.cancelled);
      expect(result.completedInBatch, 1);
      expect(result.totalInBatch, 4);
      expect(await service.isDownloaded(8, 1), isTrue);
      expect(await service.isDownloaded(8, 2), isFalse);
      expect(
        File(
          p.join(tempDir.path, 'audio', 'hays', 'BSB_08_Rut_002.mp3.part'),
        ).existsSync(),
        isFalse,
      );
    });

    test(
      'enforces Cancel -> Stop -> Delete ordering and prevents rename resurrection',
      () async {
        final started = Completer<void>();
        final events = <String>[];

        requestHandler = (request) async {
          request.response.statusCode = HttpStatus.ok;
          request.response.headers.contentType = ContentType('audio', 'mpeg');
          request.response.contentLength = 10;
          request.response.add([1, 2, 3]);
          await request.response.flush();
          if (!started.isCompleted) started.complete();
          await Future<void>.delayed(const Duration(seconds: 5));
          try {
            await request.response.close();
          } catch (_) {}
        };

        final service = createService();
        addTearDown(service.dispose);

        var partExistsDuringOnBeforeDelete = true;
        service.onBeforeDelete = (scope) async {
          partExistsDuringOnBeforeDelete = File(
            p.join(tempDir.path, 'audio', 'hays', 'BSB_01_Gen_001.mp3.part'),
          ).existsSync();
          events.add('onBeforeDelete:${scope.kind}');
        };

        final downloadFuture = service.downloadChapter(1, 1).catchError((
          Object e,
        ) {
          events.add('downloadError:${(e as AudioDownloadException).kind}');
          return File('');
        });

        await started.future;
        await service.deleteChapter(1, 1);
        await downloadFuture;

        expect(partExistsDuringOnBeforeDelete, isFalse);
        expect(events, containsAll([
          'onBeforeDelete:${AudioDeleteScopeKind.chapter}',
          'downloadError:${AudioDownloadErrorKind.cancelled}',
        ]));
        expect(await service.isDownloaded(1, 1), isFalse);
        final haysDir = Directory(p.join(tempDir.path, 'audio', 'hays'));
        expect(haysDir.listSync(), isEmpty);
      },
    );

    test('deleteAll removes all files while preserving audio parent directory', () async {
      requestHandler = (request) async {
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType('audio', 'mpeg');
        request.response.contentLength = 3;
        request.response.add([1, 2, 3]);
        await request.response.close();
      };

      final service = createService();
      addTearDown(service.dispose);

      await service.downloadChapter(1, 1);
      await service.downloadChapter(66, 22);
      expect(service.storageNotifier.value.totalDownloadedChapters, 2);

      await service.deleteAll();

      expect(service.storageNotifier.value.totalDownloadedChapters, 0);
      expect(service.storageNotifier.value.totalDownloadedBytes, 0);
      expect(Directory(p.join(tempDir.path, 'audio')).existsSync(), isTrue);
      expect(
        Directory(p.join(tempDir.path, 'audio', 'hays')).existsSync(),
        isTrue,
      );
      expect(
        Directory(p.join(tempDir.path, 'audio', 'hays')).listSync(),
        isEmpty,
      );
    });
  });
}
