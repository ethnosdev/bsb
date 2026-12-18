import 'dart:async';

import 'package:bsb/infrastructure/audio/audio_download_service.dart';
import 'package:bsb/infrastructure/audio/audio_models.dart';
import 'package:bsb/infrastructure/audio/audio_url_resolver.dart';
import 'package:bsb/infrastructure/reference.dart';

/// Schedules at most one background pre-download per chapter load generation
/// when playback approaches the end of the current chapter.
class AudioPreDownloadScheduler {
  static const int _preDownloadThresholdMs = 30000;

  final AudioDownloadService _downloadService;
  final AudioUrlResolver _urlResolver;
  int? _triggeredGeneration;

  AudioPreDownloadScheduler(
    this._downloadService, {
    this._urlResolver = const AudioUrlResolver(),
  });

  void maybeSchedule({
    required int generation,
    required AudioVoice voice,
    required bool playing,
    required bool hasLoadedSource,
    required bool isLoopSeeking,
    required Duration position,
    required Duration? duration,
    required double speed,
    required int? bookId,
    required int? chapter,
    required AudioPlayContext playContext,
    required AudioRepeatBehavior repeatBehavior,
    required Reference? activeRange,
  }) {
    if (!playing ||
        !hasLoadedSource ||
        isLoopSeeking ||
        duration == null ||
        duration <= Duration.zero ||
        speed <= 0 ||
        bookId == null ||
        chapter == null ||
        generation == _triggeredGeneration) {
      return;
    }

    (int, int)? next;
    if (playContext == AudioPlayContext.range && activeRange != null) {
      final endChapter = activeRange.endChapter ?? activeRange.chapter;
      if (bookId == activeRange.bookId && chapter < endChapter) {
        next = (bookId, chapter + 1);
      } else if (repeatBehavior == AudioRepeatBehavior.continueOn) {
        next = _urlResolver.getNextChapter(bookId, chapter);
      }
    } else if (repeatBehavior == AudioRepeatBehavior.continueOn) {
      next = _urlResolver.getNextChapter(bookId, chapter);
    }

    if (next == null) return;

    final remainingAdjustedMs = (duration - position).inMilliseconds / speed;
    if (remainingAdjustedMs > _preDownloadThresholdMs) return;

    _triggeredGeneration = generation;
    unawaited(_downloadService.preDownloadChapter(voice, next.$1, next.$2));
  }
}
