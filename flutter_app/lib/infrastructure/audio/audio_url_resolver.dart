import 'package:bsb/infrastructure/audio/audio_models.dart';
import 'package:database_builder/database_builder.dart';

class AudioUrlResolver {
  static const String defaultBaseUrl = 'https://bsb.ethnos.dev/audio/';

  final String baseUrl;

  const AudioUrlResolver({this.baseUrl = defaultBaseUrl});

  /// Returns the canonical stem for [bookId] and [chapter]
  /// (e.g. `"01_GEN_001"`, `"13_1CH_001"`, `"56_TIT_001"`).
  String getChapterStem(int bookId, int chapter) {
    final abbr = bookIdToAbbreviationMap[bookId];
    if (abbr == null) {
      throw ArgumentError('Invalid bookId: $bookId');
    }
    final paddedBook = bookId.toString().padLeft(2, '0');
    final paddedChapter = chapter.toString().padLeft(3, '0');
    return '${paddedBook}_${abbr}_$paddedChapter';
  }

  /// Returns the remote Ogg Opus filename for [bookId] and [chapter]
  /// (e.g. `"01_GEN_001.opus"`).
  String getRemoteChapterFileName(int bookId, int chapter) =>
      '${getChapterStem(bookId, chapter)}.opus';

  /// Returns the local stored filename for [bookId] and [chapter]:
  /// `.caf` on Apple platforms (remuxed), `.opus` on Android (native).
  String getLocalChapterFileName(
    int bookId,
    int chapter, {
    required bool isApplePlatform,
  }) =>
      '${getChapterStem(bookId, chapter)}.${isApplePlatform ? 'caf' : 'opus'}';

  /// Resolves the remote HTTPS download URL for [voice], [bookId], and [chapter].
  String getChapterUrl(AudioVoice voice, int bookId, int chapter) {
    final fileName = getRemoteChapterFileName(bookId, chapter);
    final cleanBase = baseUrl.endsWith('/') ? baseUrl : '$baseUrl/';
    return '$cleanBase${voice.id}/$fileName';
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
