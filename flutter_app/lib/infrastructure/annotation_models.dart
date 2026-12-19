import 'package:database_builder/database_builder.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scripture/scripture.dart';

enum HighlightColor {
  yellow,
  green,
  blue,
  pink,
  purple;

  Color get previewColor {
    switch (this) {
      case HighlightColor.yellow:
        return const Color(0xFFFFF176);
      case HighlightColor.green:
        return const Color(0xFFA5D6A7);
      case HighlightColor.blue:
        return const Color(0xFF90CAF9);
      case HighlightColor.pink:
        return const Color(0xFFF48FB1);
      case HighlightColor.purple:
        return const Color(0xFFCE93D8);
    }
  }

  Color resolve(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    switch (this) {
      case HighlightColor.yellow:
        return isDark ? const Color(0x59FFC107) : const Color(0xFFFFF59D);
      case HighlightColor.green:
        return isDark ? const Color(0x594CAF50) : const Color(0xFFA5D6A7);
      case HighlightColor.blue:
        return isDark ? const Color(0x592196F3) : const Color(0xFF90CAF9);
      case HighlightColor.pink:
        return isDark ? const Color(0x59E91E63) : const Color(0xFFF48FB1);
      case HighlightColor.purple:
        return isDark ? const Color(0x599C27B0) : const Color(0xFFCE93D8);
    }
  }

  static HighlightColor fromString(String? name) {
    return HighlightColor.values.firstWhere(
      (c) => c.name == name,
      orElse: () => HighlightColor.yellow,
    );
  }
}

class Highlight {
  final String id;
  final int bookId;
  final int chapter;
  final int startWordId;
  final int endWordId;
  final HighlightColor color;
  final String? text;
  final DateTime createdAt;
  final DateTime updatedAt;

  Highlight({
    required this.id,
    required this.bookId,
    required this.chapter,
    required this.startWordId,
    required this.endWordId,
    required this.color,
    this.text,
    required this.createdAt,
    required this.updatedAt,
  }) : assert(startWordId <= endWordId);

  Highlight copyWith({
    String? id,
    int? bookId,
    int? chapter,
    int? startWordId,
    int? endWordId,
    HighlightColor? color,
    String? text,
    bool clearText = false,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return Highlight(
      id: id ?? this.id,
      bookId: bookId ?? this.bookId,
      chapter: chapter ?? this.chapter,
      startWordId: startWordId ?? this.startWordId,
      endWordId: endWordId ?? this.endWordId,
      color: color ?? this.color,
      text: clearText ? null : (text ?? this.text),
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'book_id': bookId,
      'chapter': chapter,
      'start_word_id': startWordId,
      'end_word_id': endWordId,
      'color': color.name,
      'text': text,
      'created_at': createdAt.millisecondsSinceEpoch,
      'updated_at': updatedAt.millisecondsSinceEpoch,
    };
  }

  factory Highlight.fromMap(Map<String, dynamic> map) {
    const ctx = 'Highlight';
    final id = _requireNonEmptyString(map, 'id', ctx);
    final bookId = _requireInt(map, 'book_id', ctx);
    final chapter = _requireInt(map, 'chapter', ctx);
    final startWordId = _requireInt(map, 'start_word_id', ctx);
    final endWordId = _requireInt(map, 'end_word_id', ctx);
    _validateBookChapterAndWordRange(
      bookId: bookId,
      chapter: chapter,
      startWordId: startWordId,
      endWordId: endWordId,
      context: ctx,
    );

    final rawColor = map['color'];
    if (rawColor != null && rawColor is! String) {
      throw const FormatException('Highlight: "color" must be a string');
    }
    final color = HighlightColor.fromString(rawColor as String?);
    final text = _optionalString(map, 'text', ctx);

    return Highlight(
      id: id,
      bookId: bookId,
      chapter: chapter,
      startWordId: startWordId,
      endWordId: endWordId,
      color: color,
      text: text,
      createdAt: _parseDateTime(map['created_at'], 'created_at', ctx),
      updatedAt: _parseDateTime(map['updated_at'], 'updated_at', ctx),
    );
  }

  HighlightRange toHighlightRange(Brightness brightness) {
    return HighlightRange(
      startId: startWordId,
      endId: endWordId,
      color: color.resolve(brightness),
    );
  }
}

class Note {
  final String id;
  final int bookId;
  final int chapter;
  final int startWordId;
  final int endWordId;
  final String content;
  final String? passageText;
  final DateTime createdAt;
  final DateTime updatedAt;

  Note({
    required this.id,
    required this.bookId,
    required this.chapter,
    required this.startWordId,
    required this.endWordId,
    required this.content,
    this.passageText,
    required this.createdAt,
    required this.updatedAt,
  }) : assert(startWordId <= endWordId);

  Note copyWith({
    String? id,
    int? bookId,
    int? chapter,
    int? startWordId,
    int? endWordId,
    String? content,
    String? passageText,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return Note(
      id: id ?? this.id,
      bookId: bookId ?? this.bookId,
      chapter: chapter ?? this.chapter,
      startWordId: startWordId ?? this.startWordId,
      endWordId: endWordId ?? this.endWordId,
      content: content ?? this.content,
      passageText: passageText ?? this.passageText,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'book_id': bookId,
      'chapter': chapter,
      'start_word_id': startWordId,
      'end_word_id': endWordId,
      'content': content,
      'passage_text': passageText,
      'created_at': createdAt.millisecondsSinceEpoch,
      'updated_at': updatedAt.millisecondsSinceEpoch,
    };
  }

  factory Note.fromMap(Map<String, dynamic> map) {
    const ctx = 'Note';
    final id = _requireNonEmptyString(map, 'id', ctx);
    final bookId = _requireInt(map, 'book_id', ctx);
    final chapter = _requireInt(map, 'chapter', ctx);
    final startWordId = _requireInt(map, 'start_word_id', ctx);
    final endWordId = _requireInt(map, 'end_word_id', ctx);
    _validateBookChapterAndWordRange(
      bookId: bookId,
      chapter: chapter,
      startWordId: startWordId,
      endWordId: endWordId,
      context: ctx,
    );

    final content = _requireString(map, 'content', ctx);
    final passageText = _optionalString(map, 'passage_text', ctx);

    return Note(
      id: id,
      bookId: bookId,
      chapter: chapter,
      startWordId: startWordId,
      endWordId: endWordId,
      content: content,
      passageText: passageText,
      createdAt: _parseDateTime(map['created_at'], 'created_at', ctx),
      updatedAt: _parseDateTime(map['updated_at'], 'updated_at', ctx),
    );
  }

  NoteMarker toNoteMarker() {
    return NoteMarker(id: id, wordId: endWordId);
  }
}

int _requireInt(Map<String, dynamic> map, String key, String context) {
  final val = map[key];
  if (val is int) return val;
  if (val is num && val.isFinite && val == val.truncateToDouble()) {
    return val.toInt();
  }
  throw FormatException('$context: "$key" must be an integer');
}

String _requireNonEmptyString(
  Map<String, dynamic> map,
  String key,
  String context,
) {
  final val = map[key];
  if (val is! String || val.trim().isEmpty) {
    throw FormatException('$context: "$key" must be a non-empty string');
  }
  return val;
}

String _requireString(Map<String, dynamic> map, String key, String context) {
  final val = map[key];
  if (val is! String) {
    throw FormatException('$context: "$key" must be a string');
  }
  return val;
}

String? _optionalString(Map<String, dynamic> map, String key, String context) {
  final val = map[key];
  if (val == null) return null;
  if (val is! String) {
    throw FormatException('$context: "$key" must be a string or null');
  }
  return val;
}

void _validateBookChapterAndWordRange({
  required int bookId,
  required int chapter,
  required int startWordId,
  required int endWordId,
  required String context,
}) {
  final maxChapters = bookIdToChapterCountMap[bookId];
  if (maxChapters == null) {
    throw FormatException('$context: invalid book_id $bookId (expected 1..66)');
  }
  if (chapter < 1 || chapter > maxChapters) {
    throw FormatException(
      '$context: invalid chapter $chapter for book $bookId (expected 1..$maxChapters)',
    );
  }
  if (startWordId < 0 || endWordId < 0) {
    throw FormatException(
      '$context: word IDs must be non-negative ($startWordId..$endWordId)',
    );
  }
  if (startWordId > endWordId) {
    throw FormatException(
      '$context: start_word_id ($startWordId) must be <= end_word_id ($endWordId)',
    );
  }
}

DateTime _parseDateTime(dynamic val, String key, String context) {
  if (val == null) return DateTime.now();
  if (val is int) return DateTime.fromMillisecondsSinceEpoch(val);
  if (val is String) {
    final parsed = DateTime.tryParse(val);
    if (parsed != null) return parsed;
    throw FormatException('$context: invalid ISO-8601 date for "$key": $val');
  }
  throw FormatException(
    '$context: "$key" must be epoch milliseconds (int) or ISO-8601 string',
  );
}
