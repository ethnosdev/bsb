import 'package:bsb/infrastructure/reference.dart';
import 'package:database_builder/database_builder.dart';
import 'package:material_ui/material_ui.dart';

enum AudioVoice {
  female(
    id: 'afbella',
    dbId: 1,
    label: 'Female',
    sampleAssetPath: 'assets/audio/sample_afbella.opus',
  ),
  male(
    id: 'amliam',
    dbId: 2,
    label: 'Male',
    sampleAssetPath: 'assets/audio/sample_amliam.opus',
  );

  final String id;
  final int dbId;
  final String label;
  final String sampleAssetPath;

  const AudioVoice({
    required this.id,
    required this.dbId,
    required this.label,
    required this.sampleAssetPath,
  });

  static AudioVoice? tryFromId(String? id) => switch (id) {
    'afbella' => AudioVoice.female,
    'amliam' => AudioVoice.male,
    _ => null,
  };
}

enum AudioPlayContext {
  chapter('Chapter', Icons.menu_book_outlined),
  range('Range', Icons.view_stream_outlined),
  verse('Verse', Icons.format_quote_outlined);

  final String label;
  final IconData icon;

  const AudioPlayContext(this.label, this.icon);
}

enum AudioRepeatBehavior {
  stop('Stop after', Icons.repeat_one),
  repeat('Repeat', Icons.repeat),
  continueOn('Continue after', Icons.arrow_right_alt);

  final String label;
  final IconData icon;

  const AudioRepeatBehavior(this.label, this.icon);

  static AudioRepeatBehavior fromString(String? value) {
    switch (value) {
      case 'repeat':
      case 'repeatChapter':
        return AudioRepeatBehavior.repeat;
      case 'stop':
      case 'stopAfterChapter':
        return AudioRepeatBehavior.stop;
      case 'continueOn':
      case 'continuous':
      default:
        return AudioRepeatBehavior.continueOn;
    }
  }

  String toStorageString() {
    switch (this) {
      case AudioRepeatBehavior.repeat:
        return 'repeat';
      case AudioRepeatBehavior.stop:
        return 'stop';
      case AudioRepeatBehavior.continueOn:
        return 'continueOn';
    }
  }
}

/// Live countdown state while waiting between verses in pause-between-verses mode.
class VersePauseState {
  final bool isPaused;
  final int remainingSeconds;
  final int totalSeconds;
  final int? nextBookId;
  final int? nextChapter;
  final int? nextVerse;

  const VersePauseState({
    this.isPaused = false,
    this.remainingSeconds = 0,
    this.totalSeconds = kDefaultVersePauseSeconds,
    this.nextBookId,
    this.nextChapter,
    this.nextVerse,
  });

  static const VersePauseState idle = VersePauseState();

  /// Formatted countdown text for display in the player UI and lock screen.
  String? get statusText {
    if (!isPaused) return null;
    return 'Next verse in ${remainingSeconds}s...';
  }
}

/// Formats [reference] concisely with its book abbreviation (e.g. `Rom 8:31–39`).
String formatCompactPassageReference(Reference reference) {
  final abbr =
      bookIdToAbbreviationMap[reference.bookId] ??
      bookIdToFullNameMap[reference.bookId] ??
      'Book ${reference.bookId}';
  final verse = reference.verse;
  final endChapter = reference.endChapter;
  final endVerse = reference.endVerse;
  if (verse == null) {
    if (endChapter != null && endChapter != reference.chapter) {
      return '$abbr ${reference.chapter}–$endChapter';
    }
    return '$abbr ${reference.chapter}';
  }
  if (endChapter != null && endChapter != reference.chapter) {
    if (endVerse != null) {
      return '$abbr ${reference.chapter}:$verse–$endChapter:$endVerse';
    }
    return '$abbr ${reference.chapter}:$verse–$endChapter';
  }
  if (endVerse != null && endVerse != verse) {
    return '$abbr ${reference.chapter}:$verse–$endVerse';
  }
  return '$abbr ${reference.chapter}:$verse';
}

const int kDefaultVersePauseSeconds = 5;
const int kMinVersePauseSeconds = 1;
const int kMaxVersePauseSeconds = 60;
const List<int> kVersePausePresetSeconds = [3, 5, 8, 10, 15];

const List<double> kAudioSpeedOptions = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0];

class ChapterDownloadProgress {
  final int bookId;
  final int chapter;
  final double? progress;

  const ChapterDownloadProgress({
    required this.bookId,
    required this.chapter,
    this.progress,
  });
}

class BookDownloadProgress {
  final int bookId;
  final int completedInBatch;
  final int totalInBatch;
  final int currentChapter;
  final double? currentChapterProgress;

  const BookDownloadProgress({
    required this.bookId,
    required this.completedInBatch,
    required this.totalInBatch,
    required this.currentChapter,
    this.currentChapterProgress,
  });
}

enum BookDownloadStatus {
  completed,
  cancelled,
  interrupted,
  insufficientStorage,
}

class BookDownloadResult {
  final BookDownloadStatus status;
  final int completedInBatch;
  final int totalInBatch;
  final AudioDownloadErrorKind? errorKind;

  const BookDownloadResult({
    required this.status,
    required this.completedInBatch,
    required this.totalInBatch,
    this.errorKind,
  });
}

enum AudioDownloadErrorKind {
  offline,
  timeout,
  serverError,
  insufficientStorage,
  corruptResponse,
  cancelled,
}

class AudioDownloadException implements Exception {
  final AudioDownloadErrorKind kind;
  final String message;
  final int? statusCode;

  const AudioDownloadException(
    this.kind,
    this.message, {
    this.statusCode,
  });

  @override
  String toString() => 'AudioDownloadException($kind): $message';
}

enum AudioDeleteScopeKind { chapter, book, voice, all }

class AudioDeleteScope {
  final AudioDeleteScopeKind kind;
  final AudioVoice? voice;
  final int? bookId;
  final int? chapter;

  const AudioDeleteScope._(
    this.kind, {
    this.voice,
    this.bookId,
    this.chapter,
  });

  const AudioDeleteScope.chapter(AudioVoice voice, int bookId, int chapter)
    : this._(
        AudioDeleteScopeKind.chapter,
        voice: voice,
        bookId: bookId,
        chapter: chapter,
      );

  const AudioDeleteScope.book(AudioVoice voice, int bookId)
    : this._(AudioDeleteScopeKind.book, voice: voice, bookId: bookId);

  const AudioDeleteScope.voice(AudioVoice voice)
    : this._(AudioDeleteScopeKind.voice, voice: voice);

  const AudioDeleteScope.all() : this._(AudioDeleteScopeKind.all);

  bool matches(AudioVoice voice, int bookId, int chapter) {
    switch (kind) {
      case AudioDeleteScopeKind.chapter:
        return this.voice == voice &&
            this.bookId == bookId &&
            this.chapter == chapter;
      case AudioDeleteScopeKind.book:
        return this.voice == voice && this.bookId == bookId;
      case AudioDeleteScopeKind.voice:
        return this.voice == voice;
      case AudioDeleteScopeKind.all:
        return true;
    }
  }
}

class AudioStorageSnapshot {
  final bool isInitialized;
  final Map<AudioVoice, Map<int, Map<int, int>>> downloadedBytesByVoice;

  const AudioStorageSnapshot({
    required this.isInitialized,
    required this.downloadedBytesByVoice,
  });

  static const AudioStorageSnapshot initial = AudioStorageSnapshot(
    isInitialized: false,
    downloadedBytesByVoice: {},
  );

  int get totalDownloadedBytes {
    var total = 0;
    for (final books in downloadedBytesByVoice.values) {
      for (final chapters in books.values) {
        for (final bytes in chapters.values) {
          total += bytes;
        }
      }
    }
    return total;
  }

  int get totalDownloadedChapters {
    var count = 0;
    for (final books in downloadedBytesByVoice.values) {
      for (final chapters in books.values) {
        count += chapters.length;
      }
    }
    return count;
  }

  int voiceDownloadedBytes(AudioVoice voice) {
    final books = downloadedBytesByVoice[voice];
    if (books == null) return 0;
    var total = 0;
    for (final chapters in books.values) {
      for (final bytes in chapters.values) {
        total += bytes;
      }
    }
    return total;
  }

  int voiceDownloadedChapters(AudioVoice voice) {
    final books = downloadedBytesByVoice[voice];
    if (books == null) return 0;
    var count = 0;
    for (final chapters in books.values) {
      count += chapters.length;
    }
    return count;
  }

  int bookDownloadedBytes(AudioVoice voice, int bookId) {
    final chapters = downloadedBytesByVoice[voice]?[bookId];
    if (chapters == null) return 0;
    var total = 0;
    for (final bytes in chapters.values) {
      total += bytes;
    }
    return total;
  }

  int bookDownloadedChapterCount(AudioVoice voice, int bookId) =>
      downloadedBytesByVoice[voice]?[bookId]?.length ?? 0;

  bool isChapterIndexed(AudioVoice voice, int bookId, int chapter) =>
      downloadedBytesByVoice[voice]?[bookId]?.containsKey(chapter) ?? false;
}

class AudioCancelToken {
  bool _isCancelled = false;
  final Set<VoidCallback> _listeners = <VoidCallback>{};

  bool get isCancelled => _isCancelled;

  void cancel() {
    if (_isCancelled) return;
    _isCancelled = true;
    final snapshot = List<VoidCallback>.of(_listeners);
    for (final listener in snapshot) {
      listener();
    }
  }

  void addListener(VoidCallback listener) {
    _listeners.add(listener);
  }

  void removeListener(VoidCallback listener) {
    _listeners.remove(listener);
  }
}

/// Formats byte counts using decimal base-1000 units.
String formatAudioBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes < 1000) return '< 1 KB';
  if (bytes < 1000000) return '${(bytes / 1000).round()} KB';
  if (bytes < 10000000) return '${(bytes / 1000000).toStringAsFixed(1)} MB';
  if (bytes < 1000000000) return '${(bytes / 1000000).round()} MB';
  return '${(bytes / 1000000000).toStringAsFixed(2)} GB';
}
