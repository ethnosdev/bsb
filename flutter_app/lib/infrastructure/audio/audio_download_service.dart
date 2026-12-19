import 'dart:async';
import 'dart:developer' as dev;
import 'dart:io';
import 'dart:isolate';

import 'package:bsb/infrastructure/audio/audio_models.dart';
import 'package:bsb/infrastructure/audio/audio_url_resolver.dart';
import 'package:bsb/infrastructure/audio/ogg_opus_to_caf.dart';
import 'package:database_builder/database_builder.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Consolidated facade for local dual-voice Kokoro audio storage, lazy
/// indexing, HTTP downloads, pure-Dart Ogg Opus → CAF remuxing (Apple),
/// Ogg Opus validation (Android), pre-downloads, and coordinated deletion.
class AudioDownloadService {
  static const MethodChannel _storageChannel = MethodChannel(
    'dev.ethnos.bsb/audio_storage',
  );
  static const Set<String> _allowedContentTypes = {
    'audio/opus',
    'audio/ogg',
    'application/ogg',
    'application/octet-stream',
  };
  static const int _maxDownloadBytes = 100 * 1024 * 1024;
  static const Duration _connectTimeout = Duration(seconds: 15);
  static const Duration _readTimeout = Duration(seconds: 30);

  static final RegExp _audioFilenameRegex = RegExp(
    r'^(\d{2})_([A-Z0-9]{3})_(\d{3})\.(opus|caf)$',
  );
  static final RegExp _partFilenameRegex = RegExp(
    r'^(\d{2})_([A-Z0-9]{3})_(\d{3})\.(opus|caf)\.part$',
  );

  final AudioUrlResolver _urlResolver;
  final Future<Directory> Function() _rootDirectoryProvider;
  final bool _isApplePlatform;
  final HttpClient Function()? _httpClientFactory;

  AudioDownloadService({
    AudioUrlResolver? urlResolver,
    Future<Directory> Function()? rootDirectoryProvider,
    bool? isApplePlatform,
    @visibleForTesting this._httpClientFactory,
  }) : _urlResolver = urlResolver ?? const AudioUrlResolver(),
       _rootDirectoryProvider =
           rootDirectoryProvider ?? getApplicationSupportDirectory,
       _isApplePlatform =
           isApplePlatform ?? (Platform.isIOS || Platform.isMacOS);

  String get _localExtension => _isApplePlatform ? 'caf' : 'opus';

  final ValueNotifier<AudioStorageSnapshot> storageNotifier =
      ValueNotifier<AudioStorageSnapshot>(AudioStorageSnapshot.initial);

  /// Hook invoked after cancelling matching in-flight downloads and before
  /// deleting audio files on disk.
  Future<void> Function(AudioDeleteScope scope)? onBeforeDelete;

  HttpClient? _httpClient;
  Future<Directory>? _audioParentDirFuture;
  bool _backupExcluded = false;

  Future<void>? _indexFuture;
  bool _isInitialized = false;
  bool _isScanning = false;
  Map<AudioVoice, Map<int, Map<int, int>>> _bytesByVoice = {};
  final List<_IndexMutation> _scanMutations = [];

  final Map<(AudioVoice, int, int), _InFlightDownload> _inFlight = {};

  HttpClient _getOrCreateHttpClient() {
    return _httpClient ??=
        (_httpClientFactory?.call() ??
        (HttpClient()..connectionTimeout = _connectTimeout));
  }

  Future<Directory> _ensureAudioParentDir() {
    final existing = _audioParentDirFuture;
    if (existing != null) return existing;

    final future = () async {
      final rootDir = await _rootDirectoryProvider();
      final audioParentDir = Directory(p.join(rootDir.path, 'audio'));
      await audioParentDir.create(recursive: true);

      if (_isApplePlatform && !_backupExcluded) {
        try {
          await _storageChannel.invokeMethod<void>('excludeFromBackup', {
            'path': audioParentDir.path,
          });
        } on MissingPluginException {
          // Ignore when running in headless tests without platform plugins.
        } catch (e) {
          dev.log(
            'Failed to exclude audio directory from backup: $e',
            name: 'bsb.audio',
          );
        }
        _backupExcluded = true;
      }

      return audioParentDir;
    }();

    _audioParentDirFuture = future.catchError((Object e) {
      _audioParentDirFuture = null;
      throw e;
    });
    return _audioParentDirFuture!;
  }

  Future<Directory> _ensureVoiceDir(AudioVoice voice) async {
    final parent = await _ensureAudioParentDir();
    final voiceDir = Directory(p.join(parent.path, voice.id));
    await voiceDir.create(recursive: true);
    return voiceDir;
  }

  /// Returns `true` if the chapter audio file for [voice] exists locally and
  /// is non-empty.
  Future<bool> isDownloaded(AudioVoice voice, int bookId, int chapter) async {
    return (await getLocalFile(voice, bookId, chapter)) != null;
  }

  /// Returns the local chapter [File] (`.caf` on Apple, `.opus` on Android)
  /// if present and non-empty, else `null`.
  Future<File?> getLocalFile(AudioVoice voice, int bookId, int chapter) async {
    final dir = await _ensureVoiceDir(voice);
    final fileName = _urlResolver.getLocalChapterFileName(
      bookId,
      chapter,
      isApplePlatform: _isApplePlatform,
    );
    final file = File(p.join(dir.path, fileName));
    if (!await file.exists()) return null;
    final length = await file.length();
    if (length <= 0) return null;
    return file;
  }

  /// Lazily scans `<ApplicationSupport>/audio/{voice.id}/` for all voices once
  /// to populate [storageNotifier], sweeping orphaned `.part` and 0-byte files.
  Future<void> ensureIndexed() {
    final existing = _indexFuture;
    if (existing != null) return existing;

    final future = _performIndexScan();
    _indexFuture = future.catchError((Object e) {
      _indexFuture = null;
      throw e;
    });
    return _indexFuture!;
  }

  Future<void> _performIndexScan() async {
    _isScanning = true;
    _scanMutations.clear();
    try {
      final scanned = <AudioVoice, Map<int, Map<int, int>>>{};
      final expectedExt = _localExtension;

      for (final voice in AudioVoice.values) {
        final dir = await _ensureVoiceDir(voice);
        final booksMap = <int, Map<int, int>>{};

        await for (final entity in dir.list(followLinks: false)) {
          if (entity is! File) continue;
          final name = p.basename(entity.path);

          final partMatch = _partFilenameRegex.firstMatch(name);
          if (partMatch != null) {
            final parsed = _parseMatchedChapter(partMatch);
            if (parsed != null &&
                _inFlight.containsKey((voice, parsed.$1, parsed.$2))) {
              continue;
            }
            await _safeDeleteFile(entity);
            continue;
          }

          if (name.endsWith('.part')) {
            await _safeDeleteFile(entity);
            continue;
          }

          final audioMatch = _audioFilenameRegex.firstMatch(name);
          if (audioMatch == null) continue;
          if (audioMatch.group(4) != expectedExt) continue;

          final parsed = _parseMatchedChapter(audioMatch);
          if (parsed == null) continue;

          final length = await entity.length();
          if (length <= 0) {
            if (!_inFlight.containsKey((voice, parsed.$1, parsed.$2))) {
              await _safeDeleteFile(entity);
            }
            continue;
          }

          booksMap.putIfAbsent(parsed.$1, () => <int, int>{})[parsed.$2] =
              length;
        }

        if (booksMap.isNotEmpty) {
          scanned[voice] = booksMap;
        }
      }

      // Replay any mutations that occurred while scanning so newer downloads
      // or deletions are never overwritten.
      for (final mutation in _scanMutations) {
        if (mutation.scope != null) {
          _applyDeleteScope(scanned, mutation.scope!);
        } else if (mutation.voice != null &&
            mutation.bookId != null &&
            mutation.chapter != null &&
            mutation.bytes != null) {
          scanned
              .putIfAbsent(mutation.voice!, () => <int, Map<int, int>>{})
              .putIfAbsent(mutation.bookId!, () => <int, int>{})[mutation
                  .chapter!] =
              mutation.bytes!;
        }
      }

      _bytesByVoice = scanned;
      _isInitialized = true;
      _emitSnapshot();
    } finally {
      _isScanning = false;
      _scanMutations.clear();
    }
  }

  (int, int)? _parseMatchedChapter(RegExpMatch match) {
    final bookStr = match.group(1)!;
    final abbr = match.group(2)!;
    final chapterStr = match.group(3)!;

    final bookId = int.tryParse(bookStr);
    final chapter = int.tryParse(chapterStr);
    if (bookId == null || chapter == null) return null;

    final expectedAbbr = bookIdToAbbreviationMap[bookId];
    if (expectedAbbr != abbr) return null;

    final maxChapters = bookIdToChapterCountMap[bookId] ?? 0;
    if (chapter < 1 || chapter > maxChapters) return null;

    return (bookId, chapter);
  }

  /// Downloads [voice] [bookId] [chapter] atomically into
  /// `<AppSupport>/audio/{voice.id}/` if not already present on disk,
  /// coalescing concurrent transfers for the same `(voice, bookId, chapter)`.
  Future<File> downloadChapter(
    AudioVoice voice,
    int bookId,
    int chapter, {
    AudioCancelToken? cancelToken,
    void Function(double? progress)? onProgress,
    bool isBackgroundPreDownload = false,
  }) async {
    if (cancelToken?.isCancelled ?? false) {
      throw const AudioDownloadException(
        AudioDownloadErrorKind.cancelled,
        'Download cancelled',
      );
    }

    final existingFile = await getLocalFile(voice, bookId, chapter);
    if (existingFile != null) {
      return existingFile;
    }

    final key = (voice, bookId, chapter);
    late final _InFlightDownload entry;
    while (true) {
      if (cancelToken?.isCancelled ?? false) {
        throw const AudioDownloadException(
          AudioDownloadErrorKind.cancelled,
          'Download cancelled',
        );
      }

      final existing = _inFlight[key];
      if (existing != null && existing.isAborted) {
        await existing.doneFuture.catchError((_) => File(''));
        final completedFile = await getLocalFile(voice, bookId, chapter);
        if (completedFile != null) return completedFile;
        continue;
      }

      if (existing != null) {
        entry = existing;
        break;
      }

      final fresh = _InFlightDownload(
        voice: voice,
        bookId: bookId,
        chapter: chapter,
      );
      _inFlight[key] = fresh;
      fresh.start(() => _performDownload(voice, bookId, chapter, fresh));
      entry = fresh;
      break;
    }

    if (onProgress != null) {
      entry.progressListeners.add(onProgress);
      if (entry.hasEmittedProgress) {
        onProgress(entry.lastProgress);
      }
    }

    final callerCompleter = Completer<File>();
    var detached = false;

    void onCallerCancelled() {
      if (detached) return;
      detached = true;
      if (cancelToken != null) {
        entry.interactiveTokens.remove(cancelToken);
      }
      entry.maybeAbortIfNoInteractiveCallers();
      if (!callerCompleter.isCompleted) {
        callerCompleter.completeError(
          const AudioDownloadException(
            AudioDownloadErrorKind.cancelled,
            'Download cancelled',
          ),
        );
      }
    }

    if (!isBackgroundPreDownload) {
      if (cancelToken != null) {
        entry.interactiveTokens.add(cancelToken);
        cancelToken.addListener(onCallerCancelled);
      } else {
        entry.anonymousInteractiveCount++;
      }
    }

    entry.doneFuture.then(
      (file) {
        if (!callerCompleter.isCompleted) {
          callerCompleter.complete(file);
        }
      },
      onError: (Object e, StackTrace st) {
        if (!callerCompleter.isCompleted) {
          callerCompleter.completeError(e, st);
        }
      },
    );

    try {
      return await callerCompleter.future;
    } finally {
      if (onProgress != null) {
        entry.progressListeners.remove(onProgress);
      }
      if (!isBackgroundPreDownload && !detached) {
        detached = true;
        if (cancelToken != null) {
          cancelToken.removeListener(onCallerCancelled);
          entry.interactiveTokens.remove(cancelToken);
        } else {
          entry.anonymousInteractiveCount--;
        }
      } else if (cancelToken != null) {
        cancelToken.removeListener(onCallerCancelled);
      }
    }
  }

  /// Fire-and-forget pre-download for upcoming chapters; catches and logs all
  /// errors without interrupting active playback.
  Future<void> preDownloadChapter(
    AudioVoice voice,
    int bookId,
    int chapter,
  ) async {
    try {
      await downloadChapter(
        voice,
        bookId,
        chapter,
        isBackgroundPreDownload: true,
      );
    } catch (e) {
      dev.log(
        'Pre-download skipped/failed for ${voice.id} $bookId:$chapter: $e',
        name: 'bsb.audio',
      );
    }
  }

  /// Sequentially downloads all non-downloaded chapters in [bookId] for [voice].
  Future<BookDownloadResult> downloadBook(
    AudioVoice voice,
    int bookId, {
    required AudioCancelToken cancelToken,
    void Function(BookDownloadProgress)? onProgress,
  }) async {
    final chapterCount = bookIdToChapterCountMap[bookId];
    if (chapterCount == null) {
      throw ArgumentError('Invalid bookId: $bookId');
    }

    final remaining = <int>[];
    for (var ch = 1; ch <= chapterCount; ch++) {
      if (cancelToken.isCancelled) {
        return const BookDownloadResult(
          status: BookDownloadStatus.cancelled,
          completedInBatch: 0,
          totalInBatch: 0,
          errorKind: AudioDownloadErrorKind.cancelled,
        );
      }
      if (!await isDownloaded(voice, bookId, ch)) {
        remaining.add(ch);
      }
    }

    final totalInBatch = remaining.length;
    if (totalInBatch == 0) {
      return const BookDownloadResult(
        status: BookDownloadStatus.completed,
        completedInBatch: 0,
        totalInBatch: 0,
      );
    }

    var completedInBatch = 0;

    for (final chapter in remaining) {
      if (cancelToken.isCancelled) {
        return BookDownloadResult(
          status: BookDownloadStatus.cancelled,
          completedInBatch: completedInBatch,
          totalInBatch: totalInBatch,
          errorKind: AudioDownloadErrorKind.cancelled,
        );
      }

      onProgress?.call(
        BookDownloadProgress(
          bookId: bookId,
          completedInBatch: completedInBatch,
          totalInBatch: totalInBatch,
          currentChapter: chapter,
          currentChapterProgress: null,
        ),
      );

      final outcome = await _downloadChapterWithSingleRetry(
        voice,
        bookId,
        chapter,
        cancelToken: cancelToken,
        onProgress: (chapterProgress) {
          onProgress?.call(
            BookDownloadProgress(
              bookId: bookId,
              completedInBatch: completedInBatch,
              totalInBatch: totalInBatch,
              currentChapter: chapter,
              currentChapterProgress: chapterProgress,
            ),
          );
        },
      );

      if (outcome != null) {
        return BookDownloadResult(
          status: outcome.$1,
          completedInBatch: completedInBatch,
          totalInBatch: totalInBatch,
          errorKind: outcome.$2,
        );
      }

      completedInBatch++;
    }

    return BookDownloadResult(
      status: BookDownloadStatus.completed,
      completedInBatch: completedInBatch,
      totalInBatch: totalInBatch,
    );
  }

  Future<(BookDownloadStatus, AudioDownloadErrorKind)?>
  _downloadChapterWithSingleRetry(
    AudioVoice voice,
    int bookId,
    int chapter, {
    required AudioCancelToken cancelToken,
    required void Function(double?) onProgress,
  }) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      if (cancelToken.isCancelled) {
        return (BookDownloadStatus.cancelled, AudioDownloadErrorKind.cancelled);
      }
      try {
        await downloadChapter(
          voice,
          bookId,
          chapter,
          cancelToken: cancelToken,
          onProgress: onProgress,
        );
        return null;
      } on AudioDownloadException catch (e) {
        if (e.kind == AudioDownloadErrorKind.cancelled ||
            cancelToken.isCancelled) {
          return (
            BookDownloadStatus.cancelled,
            AudioDownloadErrorKind.cancelled,
          );
        }
        if (e.kind == AudioDownloadErrorKind.insufficientStorage) {
          return (
            BookDownloadStatus.insufficientStorage,
            AudioDownloadErrorKind.insufficientStorage,
          );
        }
        final isTransient =
            e.kind == AudioDownloadErrorKind.offline ||
            e.kind == AudioDownloadErrorKind.timeout ||
            e.kind == AudioDownloadErrorKind.serverError;
        if (attempt == 0 && isTransient) {
          final cancelledDuringBackoff = await _waitCancellable(
            const Duration(seconds: 1),
            cancelToken,
          );
          if (cancelledDuringBackoff) {
            return (
              BookDownloadStatus.cancelled,
              AudioDownloadErrorKind.cancelled,
            );
          }
          continue;
        }
        return (BookDownloadStatus.interrupted, e.kind);
      } catch (e) {
        dev.log(
          'Unexpected download error for ${voice.id} $bookId:$chapter: $e',
          name: 'bsb.audio',
        );
        return (
          BookDownloadStatus.interrupted,
          AudioDownloadErrorKind.serverError,
        );
      }
    }
    return (
      BookDownloadStatus.interrupted,
      AudioDownloadErrorKind.serverError,
    );
  }

  Future<bool> _waitCancellable(
    Duration duration,
    AudioCancelToken cancelToken,
  ) async {
    if (cancelToken.isCancelled) return true;
    final completer = Completer<bool>();
    late final Timer timer;
    void onCancel() {
      timer.cancel();
      if (!completer.isCompleted) completer.complete(true);
    }

    timer = Timer(duration, () {
      cancelToken.removeListener(onCancel);
      if (!completer.isCompleted) completer.complete(false);
    });
    cancelToken.addListener(onCancel);
    return completer.future;
  }

  Future<File> _performDownload(
    AudioVoice voice,
    int bookId,
    int chapter,
    _InFlightDownload entry,
  ) async {
    final dir = await _ensureVoiceDir(voice);
    final stem = _urlResolver.getChapterStem(bookId, chapter);
    final opusPartFile = File(p.join(dir.path, '$stem.opus.part'));
    final cafPartFile = File(p.join(dir.path, '$stem.caf.part'));
    final localFileName = _urlResolver.getLocalChapterFileName(
      bookId,
      chapter,
      isApplePlatform: _isApplePlatform,
    );
    final targetFile = File(p.join(dir.path, localFileName));
    final uri = Uri.parse(_urlResolver.getChapterUrl(voice, bookId, chapter));

    dev.log('Starting download: $uri', name: 'bsb.audio');
    entry.emitProgress(null);

    HttpClientRequest? request;
    IOSink? sink;
    Future<void>? sinkDone;
    Object? sinkWriteError;
    StreamSubscription<List<int>>? subscription;
    Timer? stallTimer;
    Completer<void>? streamCompleter;
    final abortCompleter = Completer<Never>();
    abortCompleter.future.ignore();

    void triggerAbort() {
      stallTimer?.cancel();
      if (!abortCompleter.isCompleted) {
        abortCompleter.completeError(
          const AudioDownloadException(
            AudioDownloadErrorKind.cancelled,
            'Download cancelled',
          ),
        );
      }
      if (streamCompleter != null && !streamCompleter.isCompleted) {
        streamCompleter.completeError(
          const AudioDownloadException(
            AudioDownloadErrorKind.cancelled,
            'Download cancelled',
          ),
        );
      }
      subscription?.cancel();
      request?.abort();
    }

    try {
      entry.onAbort = triggerAbort;
      if (entry.isAborted) {
        triggerAbort();
        throw const AudioDownloadException(
          AudioDownloadErrorKind.cancelled,
          'Download cancelled',
        );
      }

      final client = _getOrCreateHttpClient();
      final reqFuture = client.getUrl(uri);
      reqFuture.then((r) {
        if (entry.isAborted) {
          try {
            r.abort();
          } catch (_) {}
        }
      }, onError: (_) {});
      request = await Future.any<HttpClientRequest>([
        reqFuture,
        abortCompleter.future,
      ]);
      request.followRedirects = false;

      if (entry.isAborted) {
        request.abort();
        throw const AudioDownloadException(
          AudioDownloadErrorKind.cancelled,
          'Download cancelled',
        );
      }

      final respFuture = request.close().timeout(_readTimeout);
      respFuture.ignore();
      final response = await Future.any<HttpClientResponse>([
        respFuture,
        abortCompleter.future,
      ]);

      if (entry.isAborted) {
        request.abort();
        throw const AudioDownloadException(
          AudioDownloadErrorKind.cancelled,
          'Download cancelled',
        );
      }

      final statusCode = response.statusCode;
      if (statusCode >= 300 && statusCode < 400) {
        request.abort();
        throw AudioDownloadException(
          AudioDownloadErrorKind.corruptResponse,
          'Redirects are not allowed (HTTP $statusCode)',
          statusCode: statusCode,
        );
      }
      if (statusCode != HttpStatus.ok) {
        request.abort();
        throw AudioDownloadException(
          AudioDownloadErrorKind.serverError,
          'Download failed with HTTP $statusCode',
          statusCode: statusCode,
        );
      }

      final mimeType = response.headers.contentType?.mimeType.toLowerCase();
      if (mimeType == null || !_allowedContentTypes.contains(mimeType)) {
        request.abort();
        throw AudioDownloadException(
          AudioDownloadErrorKind.corruptResponse,
          'Unexpected Content-Type: $mimeType',
        );
      }

      final contentLength = response.contentLength;
      if (contentLength > _maxDownloadBytes) {
        request.abort();
        throw AudioDownloadException(
          AudioDownloadErrorKind.corruptResponse,
          'Content-Length $contentLength exceeds limit',
        );
      }

      if (await opusPartFile.exists()) {
        await _safeDeleteFile(opusPartFile);
      }

      streamCompleter = Completer<void>();
      sink = opusPartFile.openWrite();
      sinkDone = sink.done.catchError((Object error, StackTrace st) {
        sinkWriteError = error;
        stallTimer?.cancel();
        subscription?.cancel();
        request?.abort();
        if (!streamCompleter!.isCompleted) {
          streamCompleter.completeError(error, st);
        }
      });
      var bytesWritten = 0;

      void resetStallTimer() {
        stallTimer?.cancel();
        stallTimer = Timer(_readTimeout, () {
          if (!streamCompleter!.isCompleted) {
            subscription?.cancel();
            request?.abort();
            streamCompleter.completeError(
              TimeoutException('Download stalled', _readTimeout),
            );
          }
        });
      }

      if (entry.isAborted) {
        triggerAbort();
      } else {
        resetStallTimer();
        subscription = response.listen(
          (chunk) {
            if (entry.isAborted) return;
            resetStallTimer();
            bytesWritten += chunk.length;
            if (bytesWritten > _maxDownloadBytes) {
              stallTimer?.cancel();
              subscription?.cancel();
              request?.abort();
              if (!streamCompleter!.isCompleted) {
                streamCompleter.completeError(
                  const AudioDownloadException(
                    AudioDownloadErrorKind.corruptResponse,
                    'Download exceeded 100 MB sanity cap',
                  ),
                );
              }
              return;
            }
            try {
              sink!.add(chunk);
            } catch (e, st) {
              stallTimer?.cancel();
              subscription?.cancel();
              request?.abort();
              if (!streamCompleter!.isCompleted) {
                streamCompleter.completeError(e, st);
              }
              return;
            }
            if (contentLength > 0) {
              entry.emitProgress(
                (bytesWritten / contentLength).clamp(0.0, 1.0),
              );
            }
          },
          onError: (Object error, StackTrace st) {
            stallTimer?.cancel();
            if (!streamCompleter!.isCompleted) {
              streamCompleter.completeError(error, st);
            }
          },
          onDone: () {
            stallTimer?.cancel();
            if (!streamCompleter!.isCompleted) {
              streamCompleter.complete();
            }
          },
          cancelOnError: true,
        );
      }

      await streamCompleter.future;

      if (sinkWriteError != null) {
        throw sinkWriteError!;
      }
      await sink.flush();
      await sink.close();
      await sinkDone;
      sink = null;
      if (sinkWriteError != null) {
        throw sinkWriteError!;
      }

      if (bytesWritten <= 0) {
        throw const AudioDownloadException(
          AudioDownloadErrorKind.corruptResponse,
          'Downloaded file is empty',
        );
      }
      if (contentLength > 0 && bytesWritten != contentLength) {
        throw AudioDownloadException(
          AudioDownloadErrorKind.corruptResponse,
          'Truncated download: expected $contentLength bytes, got $bytesWritten',
        );
      }

      if (entry.isAborted) {
        throw const AudioDownloadException(
          AudioDownloadErrorKind.cancelled,
          'Download cancelled',
        );
      }

      final int committedBytes;
      if (_isApplePlatform) {
        await _runRemuxInIsolate(opusPartFile.path, cafPartFile.path);
        await _safeDeleteFile(opusPartFile);
        if (entry.isAborted) {
          await _safeDeleteFile(cafPartFile);
          throw const AudioDownloadException(
            AudioDownloadErrorKind.cancelled,
            'Download cancelled',
          );
        }
        await cafPartFile.rename(targetFile.path);
        committedBytes = await targetFile.length();
      } else {
        await _runValidateInIsolate(opusPartFile.path);
        if (entry.isAborted) {
          throw const AudioDownloadException(
            AudioDownloadErrorKind.cancelled,
            'Download cancelled',
          );
        }
        await opusPartFile.rename(targetFile.path);
        committedBytes = bytesWritten;
      }

      _recordDownloadedChapter(voice, bookId, chapter, committedBytes);
      dev.log(
        'Completed download: ${voice.id}/$localFileName ($committedBytes bytes)',
        name: 'bsb.audio',
      );
      return targetFile;
    } catch (e) {
      if (sink != null) {
        try {
          await sink.close();
        } catch (_) {}
        if (sinkDone != null) {
          try {
            await sinkDone;
          } catch (_) {}
        }
      }
      await _safeDeleteFile(opusPartFile);
      await _safeDeleteFile(cafPartFile);
      if (entry.isAborted) {
        throw const AudioDownloadException(
          AudioDownloadErrorKind.cancelled,
          'Download cancelled',
        );
      }
      throw _mapDownloadError(e);
    } finally {
      stallTimer?.cancel();
      await subscription?.cancel();
      entry.onAbort = null;
      final key = (voice, bookId, chapter);
      if (identical(_inFlight[key], entry)) {
        _inFlight.remove(key);
      }
    }
  }

  static Future<void> _runRemuxInIsolate(String opusPath, String cafPath) {
    return Isolate.run(() => remuxOggOpusFileToCaf(opusPath, cafPath));
  }

  static Future<void> _runValidateInIsolate(String opusPath) {
    return Isolate.run(() => validateOggOpusFile(opusPath));
  }

  AudioDownloadException _mapDownloadError(Object error) {
    if (error is AudioDownloadException) return error;
    if (error is OggOpusFormatException) {
      return AudioDownloadException(
        AudioDownloadErrorKind.corruptResponse,
        error.message,
      );
    }
    if (error is TimeoutException) {
      return AudioDownloadException(
        AudioDownloadErrorKind.timeout,
        error.message ?? 'Download timed out',
      );
    }
    if (error is FileSystemException) {
      if (_isInsufficientStorageError(error)) {
        return AudioDownloadException(
          AudioDownloadErrorKind.insufficientStorage,
          error.message,
        );
      }
      return AudioDownloadException(
        AudioDownloadErrorKind.serverError,
        error.message,
      );
    }
    if (error is SocketException) {
      return AudioDownloadException(
        AudioDownloadErrorKind.offline,
        error.message,
      );
    }
    if (error is HttpException || error is HandshakeException) {
      return AudioDownloadException(
        AudioDownloadErrorKind.serverError,
        error.toString(),
      );
    }
    return AudioDownloadException(
      AudioDownloadErrorKind.serverError,
      error.toString(),
    );
  }

  bool _isInsufficientStorageError(FileSystemException e) {
    // POSIX ENOSPC is 28 on macOS/iOS/Linux/Android.
    if (e.osError?.errorCode == 28) return true;
    final lower = '${e.message} ${e.osError?.message ?? ''}'.toLowerCase();
    return lower.contains('no space left') || lower.contains('enospc');
  }

  /// Deletes a single downloaded chapter for [voice] (`Cancel -> Stop -> Delete`).
  Future<void> deleteChapter(AudioVoice voice, int bookId, int chapter) =>
      _deleteScope(AudioDeleteScope.chapter(voice, bookId, chapter));

  /// Deletes all downloaded chapters for [bookId] in [voice]
  /// (`Cancel -> Stop -> Delete`).
  Future<void> deleteBook(AudioVoice voice, int bookId) =>
      _deleteScope(AudioDeleteScope.book(voice, bookId));

  /// Deletes all downloaded chapters for [voice] (`Cancel -> Stop -> Delete`).
  Future<void> deleteVoice(AudioVoice voice) =>
      _deleteScope(AudioDeleteScope.voice(voice));

  /// Deletes all downloaded chapters across all voices
  /// (`Cancel -> Stop -> Delete`), preserving `<ApplicationSupport>/audio/` so
  /// backup exclusion remains intact.
  Future<void> deleteAll() => _deleteScope(const AudioDeleteScope.all());

  Future<void> _deleteScope(AudioDeleteScope scope) async {
    // Step 1: Force-cancel any matching in-flight downloads and await cleanup.
    final matching = _inFlight.entries
        .where((e) => scope.matches(e.key.$1, e.key.$2, e.key.$3))
        .map((e) => e.value)
        .toList();
    for (final entry in matching) {
      entry.forceCancel();
    }
    if (matching.isNotEmpty) {
      await Future.wait(
        matching.map((entry) => entry.doneFuture.catchError((_) => File(''))),
      );
    }

    // Step 2: Stop and reset active audio player if needed.
    await onBeforeDelete?.call(scope);

    // Step 3: Remove matching files from audio/{voice.id}/ and update index.
    final targetVoices = scope.voice != null
        ? [scope.voice!]
        : AudioVoice.values;

    for (final voice in targetVoices) {
      final dir = await _ensureVoiceDir(voice);
      if (scope.kind == AudioDeleteScopeKind.chapter) {
        final stem = _urlResolver.getChapterStem(scope.bookId!, scope.chapter!);
        await _safeDeleteFile(File(p.join(dir.path, '$stem.opus')));
        await _safeDeleteFile(File(p.join(dir.path, '$stem.caf')));
        await _safeDeleteFile(File(p.join(dir.path, '$stem.opus.part')));
        await _safeDeleteFile(File(p.join(dir.path, '$stem.caf.part')));
      } else if (await dir.exists()) {
        await for (final entity in dir.list(followLinks: false)) {
          if (entity is! File) continue;
          final name = p.basename(entity.path);
          if (scope.kind == AudioDeleteScopeKind.all ||
              scope.kind == AudioDeleteScopeKind.voice) {
            if (name.endsWith('.opus') ||
                name.endsWith('.caf') ||
                name.endsWith('.part')) {
              await _safeDeleteFile(entity);
            }
            continue;
          }

          final match =
              _audioFilenameRegex.firstMatch(name) ??
              _partFilenameRegex.firstMatch(name);
          if (match == null) continue;
          final parsed = _parseMatchedChapter(match);
          if (parsed != null && scope.matches(voice, parsed.$1, parsed.$2)) {
            await _safeDeleteFile(entity);
          }
        }
      }
    }

    _removeIndexedScope(scope);
    dev.log(
      'Deleted audio for scope ${scope.kind}'
      '${scope.voice != null ? ' (${scope.voice!.id})' : ''}',
      name: 'bsb.audio',
    );
  }

  void _recordDownloadedChapter(
    AudioVoice voice,
    int bookId,
    int chapter,
    int bytes,
  ) {
    if (_isScanning) {
      _scanMutations.add(
        _IndexMutation.upsert(
          voice: voice,
          bookId: bookId,
          chapter: chapter,
          bytes: bytes,
        ),
      );
    }
    _bytesByVoice
        .putIfAbsent(voice, () => <int, Map<int, int>>{})
        .putIfAbsent(bookId, () => <int, int>{})[chapter] = bytes;
    _emitSnapshot();
  }

  void _removeIndexedScope(AudioDeleteScope scope) {
    if (_isScanning) {
      _scanMutations.add(_IndexMutation.delete(scope: scope));
    }
    _applyDeleteScope(_bytesByVoice, scope);
    _emitSnapshot();
  }

  void _applyDeleteScope(
    Map<AudioVoice, Map<int, Map<int, int>>> target,
    AudioDeleteScope scope,
  ) {
    switch (scope.kind) {
      case AudioDeleteScopeKind.chapter:
        final books = target[scope.voice!];
        final chapters = books?[scope.bookId!];
        if (chapters != null) {
          chapters.remove(scope.chapter!);
          if (chapters.isEmpty) books!.remove(scope.bookId!);
          if (books!.isEmpty) target.remove(scope.voice!);
        }
      case AudioDeleteScopeKind.book:
        final books = target[scope.voice!];
        if (books != null) {
          books.remove(scope.bookId!);
          if (books.isEmpty) target.remove(scope.voice!);
        }
      case AudioDeleteScopeKind.voice:
        target.remove(scope.voice!);
      case AudioDeleteScopeKind.all:
        target.clear();
    }
  }

  void _emitSnapshot() {
    final copy = <AudioVoice, Map<int, Map<int, int>>>{
      for (final voiceEntry in _bytesByVoice.entries)
        voiceEntry.key: Map<int, Map<int, int>>.unmodifiable({
          for (final bookEntry in voiceEntry.value.entries)
            bookEntry.key: Map<int, int>.unmodifiable(bookEntry.value),
        }),
    };
    storageNotifier.value = AudioStorageSnapshot(
      isInitialized: _isInitialized,
      downloadedBytesByVoice: Map<AudioVoice, Map<int, Map<int, int>>>.unmodifiable(
        copy,
      ),
    );
  }

  Future<void> _safeDeleteFile(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  void dispose() {
    _httpClient?.close(force: true);
    _httpClient = null;
    storageNotifier.dispose();
  }
}

class _IndexMutation {
  final AudioDeleteScope? scope;
  final AudioVoice? voice;
  final int? bookId;
  final int? chapter;
  final int? bytes;

  const _IndexMutation.upsert({
    required this.voice,
    required this.bookId,
    required this.chapter,
    required this.bytes,
  }) : scope = null;

  const _IndexMutation.delete({required this.scope})
    : voice = null,
      bookId = null,
      chapter = null,
      bytes = null;
}

class _InFlightDownload {
  final AudioVoice voice;
  final int bookId;
  final int chapter;

  final Set<AudioCancelToken> interactiveTokens = <AudioCancelToken>{};
  int anonymousInteractiveCount = 0;
  final Set<void Function(double?)> progressListeners =
      <void Function(double?)>{};

  bool _forceCancelled = false;
  bool _aborted = false;
  bool hasEmittedProgress = false;
  double? lastProgress;
  VoidCallback? onAbort;

  late final Future<File> doneFuture;

  _InFlightDownload({
    required this.voice,
    required this.bookId,
    required this.chapter,
  });

  bool get isAborted => _aborted || _forceCancelled;

  void start(Future<File> Function() runner) {
    doneFuture = runner();
    // Prevent unhandled async errors if all interactive callers detached early.
    doneFuture.ignore();
  }

  void emitProgress(double? value) {
    hasEmittedProgress = true;
    lastProgress = value;
    for (final listener in List<void Function(double?)>.of(progressListeners)) {
      listener(value);
    }
  }

  void maybeAbortIfNoInteractiveCallers() {
    final hasTokens = interactiveTokens.any((t) => !t.isCancelled);
    if (!hasTokens && anonymousInteractiveCount <= 0) {
      _abort();
    }
  }

  void forceCancel() {
    _forceCancelled = true;
    _abort();
  }

  void _abort() {
    if (_aborted) return;
    _aborted = true;
    onAbort?.call();
  }
}
