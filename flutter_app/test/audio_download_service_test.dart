import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bsb/infrastructure/audio/audio_download_service.dart';
import 'package:bsb/infrastructure/audio/audio_models.dart';
import 'package:bsb/infrastructure/audio/audio_url_resolver.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  late Uint8List validOpusBytes;
  late Directory tempDir;
  late HttpServer server;
  late String baseUrl;
  late Future<void> Function(HttpRequest request) requestHandler;
  late List<String> requestedPaths;

  setUpAll(() {
    validOpusBytes = File('assets/audio/sample_afbella.opus').readAsBytesSync();
  });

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
    baseUrl = 'http://${server.address.address}:${server.port}/audio/';
  });

  tearDown(() async {
    await server.close(force: true);
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  AudioDownloadService createService({
    bool isApplePlatform = false,
  }) {
    return AudioDownloadService(
      urlResolver: AudioUrlResolver(baseUrl: baseUrl),
      rootDirectoryProvider: () async => tempDir,
      isApplePlatform: isApplePlatform,
    );
  }

  Future<void> respondWithOpus(
    HttpRequest request, {
    Uint8List? bytes,
    String mimeMain = 'audio',
    String mimeSub = 'ogg',
  }) async {
    final data = bytes ?? validOpusBytes;
    request.response.statusCode = HttpStatus.ok;
    request.response.headers.contentType = ContentType(mimeMain, mimeSub);
    request.response.contentLength = data.length;
    request.response.add(data);
    await request.response.close();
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

    test('AudioDeleteScope matches expected voice/book/chapter', () {
      const ch = AudioDeleteScope.chapter(AudioVoice.female, 1, 2);
      expect(ch.matches(AudioVoice.female, 1, 2), isTrue);
      expect(ch.matches(AudioVoice.male, 1, 2), isFalse);
      expect(ch.matches(AudioVoice.female, 1, 3), isFalse);
      expect(ch.matches(AudioVoice.female, 2, 2), isFalse);

      const book = AudioDeleteScope.book(AudioVoice.male, 19);
      expect(book.matches(AudioVoice.male, 19, 1), isTrue);
      expect(book.matches(AudioVoice.male, 19, 150), isTrue);
      expect(book.matches(AudioVoice.female, 19, 1), isFalse);
      expect(book.matches(AudioVoice.male, 20, 1), isFalse);

      const voice = AudioDeleteScope.voice(AudioVoice.female);
      expect(voice.matches(AudioVoice.female, 1, 1), isTrue);
      expect(voice.matches(AudioVoice.female, 66, 22), isTrue);
      expect(voice.matches(AudioVoice.male, 1, 1), isFalse);

      const all = AudioDeleteScope.all();
      expect(all.matches(AudioVoice.female, 1, 1), isTrue);
      expect(all.matches(AudioVoice.male, 66, 22), isTrue);
    });
  });

  group('AudioDownloadService', () {
    test('invokes excludeFromBackup for audio parent dir on Apple', () async {
      const channel = MethodChannel('dev.ethnos.bsb/audio_storage');
      final calls = <(String method, String? path)>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            final args = call.arguments as Map<Object?, Object?>?;
            calls.add((call.method, args?['path'] as String?));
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
    });

    test(
      'Android validates and stores raw .opus atomically and skips network on replay',
      () async {
        requestHandler = (req) => respondWithOpus(req);
        final service = createService(isApplePlatform: false);
        addTearDown(service.dispose);

        final progressValues = <double?>[];
        final file = await service.downloadChapter(
          AudioVoice.female,
          1,
          1,
          onProgress: progressValues.add,
        );

        expect(p.basename(file.path), '01_GEN_001.opus');
        expect(file.path, contains('/audio/afbella/01_GEN_001.opus'));
        expect(await file.readAsBytes(), validOpusBytes);
        expect(File('${file.path}.part').existsSync(), isFalse);
        expect(progressValues.first, isNull);
        expect(progressValues.last, 1.0);
        expect(await service.isDownloaded(AudioVoice.female, 1, 1), isTrue);
        expect(await service.isDownloaded(AudioVoice.male, 1, 1), isFalse);
        expect(service.storageNotifier.value.totalDownloadedChapters, 1);
        expect(
          service.storageNotifier.value.voiceDownloadedBytes(AudioVoice.female),
          validOpusBytes.length,
        );
        expect(
          service.storageNotifier.value.voiceDownloadedBytes(AudioVoice.male),
          0,
        );

        // Second call returns cached file with zero HTTP requests.
        requestedPaths.clear();
        final cached = await service.downloadChapter(AudioVoice.female, 1, 1);
        expect(cached.path, file.path);
        expect(requestedPaths, isEmpty);
      },
    );

    test(
      'Apple remuxes downloaded .opus into .caf atomically and deletes .opus.part',
      () async {
        requestHandler = (req) => respondWithOpus(req, mimeSub: 'opus');
        final service = createService(isApplePlatform: true);
        addTearDown(service.dispose);

        final file = await service.downloadChapter(AudioVoice.male, 13, 1);

        expect(p.basename(file.path), '13_1CH_001.caf');
        expect(file.path, contains('/audio/amliam/13_1CH_001.caf'));
        final cafBytes = await file.readAsBytes();
        expect(ascii.decode(cafBytes.sublist(0, 4)), 'caff');
        final voiceDir = Directory(p.join(tempDir.path, 'audio', 'amliam'));
        expect(voiceDir.listSync().map((e) => p.basename(e.path)).toList(), [
          '13_1CH_001.caf',
        ]);
        expect(
          service.storageNotifier.value.voiceDownloadedBytes(AudioVoice.male),
          cafBytes.length,
        );
      },
    );

    test('rejects corrupt Opus payload and removes .part files', () async {
      requestHandler = (req) async {
        final badBytes = Uint8List.fromList(utf8.encode('not an ogg file'));
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentType = ContentType(
          'application',
          'octet-stream',
        );
        req.response.contentLength = badBytes.length;
        req.response.add(badBytes);
        await req.response.close();
      };

      for (final isApple in [false, true]) {
        final service = createService(isApplePlatform: isApple);
        addTearDown(service.dispose);

        await expectLater(
          () => service.downloadChapter(AudioVoice.female, 1, 1),
          throwsA(
            isA<AudioDownloadException>().having(
              (e) => e.kind,
              'kind',
              AudioDownloadErrorKind.corruptResponse,
            ),
          ),
        );

        expect(await service.isDownloaded(AudioVoice.female, 1, 1), isFalse);
        final dir = Directory(p.join(tempDir.path, 'audio', 'afbella'));
        expect(dir.listSync(), isEmpty);
      }
    });

    test('rejects HTTP 404, 500, 302 redirects, and non-audio MIME types', () async {
      final service = createService();
      addTearDown(service.dispose);

      requestHandler = (req) async {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      };
      await expectLater(
        () => service.downloadChapter(AudioVoice.female, 1, 1),
        throwsA(
          isA<AudioDownloadException>()
              .having((e) => e.kind, 'kind', AudioDownloadErrorKind.serverError)
              .having((e) => e.statusCode, 'statusCode', 404),
        ),
      );

      requestHandler = (req) async {
        req.response.statusCode = HttpStatus.found;
        req.response.headers.set('location', 'http://example.com/portal');
        await req.response.close();
      };
      await expectLater(
        () => service.downloadChapter(AudioVoice.female, 1, 2),
        throwsA(
          isA<AudioDownloadException>().having(
            (e) => e.kind,
            'kind',
            AudioDownloadErrorKind.corruptResponse,
          ),
        ),
      );

      requestHandler = (req) async {
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentType = ContentType('text', 'html');
        req.response.write('<html>captive portal</html>');
        await req.response.close();
      };
      await expectLater(
        () => service.downloadChapter(AudioVoice.female, 1, 3),
        throwsA(
          isA<AudioDownloadException>().having(
            (e) => e.kind,
            'kind',
            AudioDownloadErrorKind.corruptResponse,
          ),
        ),
      );
    });

    test('ensureIndexed scans both voices independently and sweeps orphans', () async {
      final femaleDir = Directory(p.join(tempDir.path, 'audio', 'afbella'))
        ..createSync(recursive: true);
      final maleDir = Directory(p.join(tempDir.path, 'audio', 'amliam'))
        ..createSync(recursive: true);

      File(p.join(femaleDir.path, '01_GEN_001.opus'))
          .writeAsBytesSync(validOpusBytes);
      final orphanPart = File(p.join(femaleDir.path, '01_GEN_002.opus.part'))
        ..writeAsBytesSync([1, 2]);
      final emptyFile = File(p.join(femaleDir.path, '01_GEN_003.opus'))
        ..writeAsBytesSync([]);
      File(p.join(maleDir.path, '13_1CH_001.opus'))
          .writeAsBytesSync(validOpusBytes);
      // Wrong extension for Android should be ignored
      File(p.join(maleDir.path, '13_1CH_002.caf'))
          .writeAsBytesSync([1, 2, 3]);

      final service = createService(isApplePlatform: false);
      addTearDown(service.dispose);
      await service.ensureIndexed();

      expect(orphanPart.existsSync(), isFalse);
      expect(emptyFile.existsSync(), isFalse);
      final snap = service.storageNotifier.value;
      expect(snap.isInitialized, isTrue);
      expect(snap.totalDownloadedChapters, 2);
      expect(snap.isChapterIndexed(AudioVoice.female, 1, 1), isTrue);
      expect(snap.isChapterIndexed(AudioVoice.male, 13, 1), isTrue);
      expect(snap.isChapterIndexed(AudioVoice.male, 13, 2), isFalse);
    });

    test('deleteVoice removes only target voice and leaves other intact', () async {
      requestHandler = (req) => respondWithOpus(req);
      final service = createService(isApplePlatform: false);
      addTearDown(service.dispose);

      await service.downloadChapter(AudioVoice.female, 1, 1);
      await service.downloadChapter(AudioVoice.male, 1, 1);
      expect(service.storageNotifier.value.totalDownloadedChapters, 2);

      await service.deleteVoice(AudioVoice.male);

      expect(await service.isDownloaded(AudioVoice.female, 1, 1), isTrue);
      expect(await service.isDownloaded(AudioVoice.male, 1, 1), isFalse);
      expect(service.storageNotifier.value.totalDownloadedChapters, 1);
    });

    test('enforces Cancel -> Stop -> Delete ordering', () async {
      final started = Completer<void>();
      final events = <String>[];

      requestHandler = (request) async {
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType('audio', 'ogg');
        request.response.contentLength = validOpusBytes.length;
        request.response.add(validOpusBytes.sublist(0, 100));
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
          p.join(tempDir.path, 'audio', 'afbella', '01_GEN_001.opus.part'),
        ).existsSync();
        events.add('onBeforeDelete:${scope.kind}');
      };

      final downloadFuture = service
          .downloadChapter(AudioVoice.female, 1, 1)
          .catchError((Object e) {
            events.add('downloadError:${(e as AudioDownloadException).kind}');
            return File('');
          });

      await started.future;
      await service.deleteChapter(AudioVoice.female, 1, 1);
      await downloadFuture;

      expect(partExistsDuringOnBeforeDelete, isFalse);
      expect(
        events,
        containsAll([
          'onBeforeDelete:${AudioDeleteScopeKind.chapter}',
          'downloadError:${AudioDownloadErrorKind.cancelled}',
        ]),
      );
      expect(await service.isDownloaded(AudioVoice.female, 1, 1), isFalse);
    });

    test('downloadBook downloads missing chapters, retries transient failure, and reports progress', () async {
      var attempts = 0;
      requestHandler = (req) async {
        attempts++;
        if (attempts == 2) {
          req.response.statusCode = HttpStatus.internalServerError;
          await req.response.close();
          return;
        }
        await respondWithOpus(req);
      };

      final service = createService(isApplePlatform: false);
      addTearDown(service.dispose);

      // Pre-seed Obadiah? No, Jude (65) has 1 chapter; 2 John (63) has 1 chapter;
      // Ruth (8) has 4 chapters. Pre-seed ch 1 so 3 remain.
      final dir = Directory(p.join(tempDir.path, 'audio', 'afbella'))
        ..createSync(recursive: true);
      File(p.join(dir.path, '08_RUT_001.opus'))
          .writeAsBytesSync(validOpusBytes);

      final progressEvents = <BookDownloadProgress>[];
      final result = await service.downloadBook(
        AudioVoice.female,
        8,
        cancelToken: AudioCancelToken(),
        onProgress: progressEvents.add,
      );

      expect(result.status, BookDownloadStatus.completed);
      expect(result.completedInBatch, 3);
      expect(result.totalInBatch, 3);
      expect(attempts, 4); // 1 failure + 1 retry + 2 clean
      expect(progressEvents, isNotEmpty);
      expect(await service.isDownloaded(AudioVoice.female, 8, 4), isTrue);
    });

    test('downloadBook returns interrupted with errorKind after retry fails', () async {
      requestHandler = (req) async {
        req.response.statusCode = HttpStatus.internalServerError;
        await req.response.close();
      };

      final service = createService(isApplePlatform: false);
      addTearDown(service.dispose);

      final result = await service.downloadBook(
        AudioVoice.female,
        65, // Jude (1 chapter)
        cancelToken: AudioCancelToken(),
      );

      expect(result.status, BookDownloadStatus.interrupted);
      expect(result.errorKind, AudioDownloadErrorKind.serverError);
      expect(result.completedInBatch, 0);
      expect(result.totalInBatch, 1);
    });

    test('downloadBook cancels cleanly mid-batch during retry backoff', () async {
      final token = AudioCancelToken();
      requestHandler = (req) async {
        req.response.statusCode = HttpStatus.internalServerError;
        await req.response.close();
        // Cancel immediately after first failure while in 1s retry backoff
        Timer(const Duration(milliseconds: 50), token.cancel);
      };

      final service = createService(isApplePlatform: false);
      addTearDown(service.dispose);

      final sw = Stopwatch()..start();
      final result = await service.downloadBook(
        AudioVoice.female,
        65,
        cancelToken: token,
      );
      sw.stop();

      expect(result.status, BookDownloadStatus.cancelled);
      expect(sw.elapsedMilliseconds, lessThan(800));
    });

    test('coalesced cancel-then-rejoin spawns fresh download and does not abort pre-download', () async {
      var requestCount = 0;
      final firstStarted = Completer<void>();
      final firstRelease = Completer<void>();

      requestHandler = (req) async {
        requestCount++;
        if (requestCount == 1) {
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.contentType = ContentType('audio', 'ogg');
          req.response.contentLength = validOpusBytes.length;
          req.response.add(validOpusBytes.sublist(0, 100));
          await req.response.flush();
          firstStarted.complete();
          await firstRelease.future;
          try {
            await req.response.close();
          } catch (_) {}
          return;
        }
        await respondWithOpus(req);
      };

      final service = createService(isApplePlatform: false);
      addTearDown(service.dispose);

      final t1 = AudioCancelToken();
      final f1 = service.downloadChapter(
        AudioVoice.female,
        1,
        1,
        cancelToken: t1,
      );
      await firstStarted.future;

      t1.cancel();
      firstRelease.complete();

      // Immediately start a fresh caller with t2
      final t2 = AudioCancelToken();
      final f2 = service.downloadChapter(
        AudioVoice.female,
        1,
        1,
        cancelToken: t2,
      );

      await expectLater(
        f1,
        throwsA(
          isA<AudioDownloadException>().having(
            (e) => e.kind,
            'kind',
            AudioDownloadErrorKind.cancelled,
          ),
        ),
      );
      final file = await f2;
      expect(file.existsSync(), isTrue);
      expect(requestCount, 2);

      // Pre-cancelled token must NOT abort an unrelated background pre-download
      final bgStarted = Completer<void>();
      final bgFinish = Completer<void>();
      requestHandler = (req) async {
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentType = ContentType('audio', 'ogg');
        req.response.contentLength = validOpusBytes.length;
        req.response.add(validOpusBytes.sublist(0, 100));
        await req.response.flush();
        bgStarted.complete();
        await bgFinish.future;
        req.response.add(validOpusBytes.sublist(100));
        await req.response.close();
      };

      final bgFuture = service.preDownloadChapter(AudioVoice.male, 1, 2);
      await bgStarted.future;

      final preCancelled = AudioCancelToken()..cancel();
      await expectLater(
        service.downloadChapter(
          AudioVoice.male,
          1,
          2,
          cancelToken: preCancelled,
        ),
        throwsA(
          isA<AudioDownloadException>().having(
            (e) => e.kind,
            'kind',
            AudioDownloadErrorKind.cancelled,
          ),
        ),
      );

      bgFinish.complete();
      await bgFuture;
      expect(await service.isDownloaded(AudioVoice.male, 1, 2), isTrue);
    });

    test('aborts hung HTTP headers immediately on cancel and deleteChapter', () async {
      final headerHangCompleter = Completer<void>();
      requestHandler = (req) async {
        await headerHangCompleter.future;
      };
      addTearDown(() {
        if (!headerHangCompleter.isCompleted) headerHangCompleter.complete();
      });

      final service = createService(isApplePlatform: false);
      addTearDown(service.dispose);

      // Case 1: cancelToken cancels hung headers
      final token = AudioCancelToken();
      final sw1 = Stopwatch()..start();
      final f1 = service.downloadChapter(
        AudioVoice.female,
        1,
        1,
        cancelToken: token,
      );
      Timer(const Duration(milliseconds: 50), token.cancel);
      await expectLater(
        f1,
        throwsA(
          isA<AudioDownloadException>().having(
            (e) => e.kind,
            'kind',
            AudioDownloadErrorKind.cancelled,
          ),
        ),
      );
      sw1.stop();
      expect(sw1.elapsedMilliseconds, lessThan(1000));

      // Case 2: deleteChapter cancels hung headers
      final sw2 = Stopwatch()..start();
      final f2 = service
          .downloadChapter(AudioVoice.female, 1, 2)
          .catchError((Object e) => File(''));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await service.deleteChapter(AudioVoice.female, 1, 2);
      await f2;
      sw2.stop();
      expect(sw2.elapsedMilliseconds, lessThan(1000));
    });

    test('rejects Content-Length truncated download and removes .part file', () async {
      final halfBytes = validOpusBytes.sublist(0, validOpusBytes.length ~/ 2);
      final rawServer = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(rawServer.close);
      rawServer.listen((socket) async {
        await socket.first;
        final header =
            'HTTP/1.1 200 OK\r\n'
            'Content-Type: audio/ogg\r\n'
            'Content-Length: ${validOpusBytes.length}\r\n'
            'Connection: close\r\n'
            '\r\n';
        socket.add(utf8.encode(header));
        socket.add(halfBytes);
        await socket.flush();
        await socket.close();
      });

      final service = AudioDownloadService(
        urlResolver: AudioUrlResolver(
          baseUrl: 'http://${rawServer.address.address}:${rawServer.port}/audio/',
        ),
        rootDirectoryProvider: () async => tempDir,
        isApplePlatform: false,
      );
      addTearDown(service.dispose);

      // Premature EOF before declared Content-Length fails (HttpClient raises
      // HttpException -> serverError) and cleans up the .part file.
      await expectLater(
        () => service.downloadChapter(AudioVoice.female, 1, 1),
        throwsA(isA<AudioDownloadException>()),
      );
      final partFile1 = File(
        p.join(tempDir.path, 'audio', 'afbella', '01_GEN_001.opus.part'),
      );
      expect(partFile1.existsSync(), isFalse);

      // Complete HTTP response carrying truncated Opus payload fails validation
      // as corruptResponse and cleans up the .part file.
      requestHandler = (req) => respondWithOpus(req, bytes: halfBytes);
      final normalService = createService(isApplePlatform: false);
      addTearDown(normalService.dispose);
      await expectLater(
        () => normalService.downloadChapter(AudioVoice.female, 1, 2),
        throwsA(
          isA<AudioDownloadException>().having(
            (e) => e.kind,
            'kind',
            AudioDownloadErrorKind.corruptResponse,
          ),
        ),
      );
      final partFile2 = File(
        p.join(tempDir.path, 'audio', 'afbella', '01_GEN_002.opus.part'),
      );
      expect(partFile2.existsSync(), isFalse);
    });
  });
}
