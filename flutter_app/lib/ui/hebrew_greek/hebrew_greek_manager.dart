import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:database_builder/database_builder.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// Manages the overall state of the Hebrew/Greek screen.
/// See [VersePageManager] for the state of a single PageView page.
class HebrewGreekManager {
  final _dbHelper = getIt<DatabaseHelper>();
  final titleNotifier = ValueNotifier('');
  final verseCountNotifier = ValueNotifier<int?>(null);
  bool _isDisposed = false;

  Future<void> init(int bookId, int chapter, int verse) async {
    final count = await _dbHelper.getVerseCount(bookId, chapter);
    if (_isDisposed) return;
    verseCountNotifier.value = count;
    updateTitle(bookId: bookId, chapter: chapter, verse: verse);
  }

  void updateTitle({
    required int bookId,
    required int chapter,
    required int verse,
  }) {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (_isDisposed) return;
      titleNotifier.value = _formatTitle(bookId, chapter, verse);
    });
  }

  String _formatTitle(int bookId, int chapter, int verse) {
    final book = bookIdToFullNameMap[bookId]!;
    return '$book $chapter:$verse';
  }

  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    titleNotifier.dispose();
    verseCountNotifier.dispose();
  }
}
