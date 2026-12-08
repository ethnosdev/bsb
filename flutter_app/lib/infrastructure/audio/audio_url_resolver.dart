import 'package:database_builder/database_builder.dart';

class AudioUrlResolver {
  static const String defaultBaseUrl = 'https://bsb.ethnos.dev/audio/hays/';

  final String baseUrl;

  const AudioUrlResolver({this.baseUrl = defaultBaseUrl});

  /// Returns the canonical MP3 filename for [bookId] and [chapter]
  /// (e.g. `"BSB_01_Gen_001.mp3"`).
  String getChapterFileName(int bookId, int chapter) {
    final prefix = bookIdToAudioPrefix[bookId];
    if (prefix == null) {
      throw ArgumentError('Invalid bookId: $bookId');
    }
    final paddedChapter = chapter.toString().padLeft(3, '0');
    return '${prefix}_$paddedChapter.mp3';
  }

  /// Resolves the audio download URL for a given book and chapter.
  String getChapterUrl(int bookId, int chapter) {
    final fileName = getChapterFileName(bookId, chapter);
    final cleanBase = baseUrl.endsWith('/') ? baseUrl : '$baseUrl/';
    return '$cleanBase$fileName';
  }

  /// Formats the chapter title (e.g. "Genesis 1").
  String getChapterTitle(int bookId, int chapter) {
    final bookName = bookIdToFullNameMap[bookId] ?? 'Book $bookId';
    return '$bookName $chapter';
  }

  /// Calculates the next chapter (advancing across books if needed).
  /// Returns `null` if at Revelation 22 (end of the Bible).
  (int, int)? getNextChapter(int bookId, int chapter) {
    final totalChapters = bookIdToChapterCountMap[bookId] ?? 1;
    if (chapter < totalChapters) {
      return (bookId, chapter + 1);
    } else if (bookId < 66) {
      return (bookId + 1, 1);
    }
    return null;
  }

  /// Calculates the previous chapter (moving to previous book if needed).
  /// Returns `null` if at Genesis 1.
  (int, int)? getPreviousChapter(int bookId, int chapter) {
    if (chapter > 1) {
      return (bookId, chapter - 1);
    } else if (bookId > 1) {
      final prevBookId = bookId - 1;
      final prevTotal = bookIdToChapterCountMap[prevBookId] ?? 1;
      return (prevBookId, prevTotal);
    }
    return null;
  }
}
