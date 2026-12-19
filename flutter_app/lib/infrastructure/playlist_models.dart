import 'dart:convert';

import 'package:database_builder/database_builder.dart';
import 'package:flutter/foundation.dart';
import 'package:bsb/infrastructure/reference.dart';
import 'package:uuid/uuid.dart';

enum PlaylistItemType {
  reference,
  note;

  static PlaylistItemType fromString(String val) {
    return PlaylistItemType.values.firstWhere(
      (e) => e.name == val.toLowerCase(),
      orElse: () => PlaylistItemType.reference,
    );
  }
}

class PlaylistItem {
  final String id;
  final PlaylistItemType type;
  final Reference? reference;
  final int? startWordId;
  final int? endWordId;
  final String? noteTitle;
  final String? noteText;
  final int orderIndex;

  PlaylistItem({
    String? id,
    required this.type,
    this.reference,
    this.startWordId,
    this.endWordId,
    this.noteTitle,
    this.noteText,
    required this.orderIndex,
  }) : id = id ?? const Uuid().v4(),
       assert(
         type != PlaylistItemType.reference || reference != null,
         'Reference must not be null for reference item type',
       ),
       assert(
         type != PlaylistItemType.note || (noteText != null),
         'Note text must not be null for note item type',
       );

  factory PlaylistItem.reference({
    String? id,
    required Reference reference,
    int? startWordId,
    int? endWordId,
    required int orderIndex,
  }) {
    return PlaylistItem(
      id: id,
      type: PlaylistItemType.reference,
      reference: reference,
      startWordId: startWordId,
      endWordId: endWordId,
      orderIndex: orderIndex,
    );
  }

  factory PlaylistItem.note({
    String? id,
    String? title,
    String? noteTitle,
    required String text,
    required int orderIndex,
  }) {
    return PlaylistItem(
      id: id,
      type: PlaylistItemType.note,
      noteTitle: noteTitle ?? title,
      noteText: text,
      orderIndex: orderIndex,
    );
  }

  bool get isReference => type == PlaylistItemType.reference;
  bool get isNote => type == PlaylistItemType.note;
  bool get isTrimmed => startWordId != null || endWordId != null;

  static const _sentinel = Object();

  PlaylistItem copyWith({
    String? id,
    PlaylistItemType? type,
    Reference? reference,
    Object? startWordId = _sentinel,
    Object? endWordId = _sentinel,
    bool clearTrim = false,
    String? noteTitle,
    String? noteText,
    int? orderIndex,
    bool clearTitle = false,
  }) {
    return PlaylistItem(
      id: id ?? this.id,
      type: type ?? this.type,
      reference: reference ?? this.reference,
      startWordId: clearTrim
          ? null
          : (identical(startWordId, _sentinel)
                ? this.startWordId
                : startWordId as int?),
      endWordId: clearTrim
          ? null
          : (identical(endWordId, _sentinel)
                ? this.endWordId
                : endWordId as int?),
      noteTitle: clearTitle ? null : (noteTitle ?? this.noteTitle),
      noteText: noteText ?? this.noteText,
      orderIndex: orderIndex ?? this.orderIndex,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'type': type.name,
      'book_id': reference?.bookId,
      'chapter': reference?.chapter,
      'verse': reference?.verse,
      'end_chapter': reference?.endChapter,
      'end_verse': reference?.endVerse,
      'start_word_id': startWordId,
      'end_word_id': endWordId,
      'note_title': noteTitle,
      'note_text': noteText,
      'order_index': orderIndex,
    };
  }

  static int? _parseOptionalInt(
    Map<String, dynamic> map,
    String key,
    String context,
  ) {
    final val = map[key];
    if (val == null) return null;
    if (val is int) return val;
    if (val is num && val.isFinite && val == val.truncateToDouble()) {
      return val.toInt();
    }
    throw FormatException('$context: "$key" must be an integer');
  }

  factory PlaylistItem.fromMap(Map<String, dynamic> map) {
    const ctx = 'PlaylistItem';
    final rawType = map['type'];
    if (rawType is! String) {
      throw const FormatException('PlaylistItem: "type" must be a string');
    }
    final normalizedType = rawType.toLowerCase();
    final PlaylistItemType type;
    if (normalizedType == PlaylistItemType.reference.name) {
      type = PlaylistItemType.reference;
    } else if (normalizedType == PlaylistItemType.note.name) {
      type = PlaylistItemType.note;
    } else {
      throw FormatException('PlaylistItem: unknown type "$rawType"');
    }

    final rawId = map['id'];
    if (rawId != null && (rawId is! String || rawId.trim().isEmpty)) {
      throw const FormatException(
        'PlaylistItem: "id" must be a non-empty string',
      );
    }

    final orderIndex = _parseOptionalInt(map, 'order_index', ctx) ?? 0;
    final startWordId = _parseOptionalInt(map, 'start_word_id', ctx);
    final endWordId = _parseOptionalInt(map, 'end_word_id', ctx);
    if ((startWordId != null && startWordId < 0) ||
        (endWordId != null && endWordId < 0)) {
      throw const FormatException(
        'PlaylistItem: trim word IDs must be non-negative',
      );
    }
    if (startWordId != null && endWordId != null && startWordId > endWordId) {
      throw FormatException(
        'PlaylistItem: start_word_id ($startWordId) must be <= end_word_id ($endWordId)',
      );
    }

    Reference? reference;
    String? noteTitle;
    String? noteText;

    if (type == PlaylistItemType.reference) {
      final bookId = _parseOptionalInt(map, 'book_id', ctx);
      final chapter = _parseOptionalInt(map, 'chapter', ctx);
      if (bookId == null || chapter == null) {
        throw const FormatException(
          'PlaylistItem: reference item requires "book_id" and "chapter"',
        );
      }
      final maxChapters = bookIdToChapterCountMap[bookId];
      if (maxChapters == null) {
        throw FormatException(
          'PlaylistItem: invalid book_id $bookId (expected 1..66)',
        );
      }
      if (chapter < 1 || chapter > maxChapters) {
        throw FormatException(
          'PlaylistItem: invalid chapter $chapter for book $bookId (expected 1..$maxChapters)',
        );
      }
      final verse = _parseOptionalInt(map, 'verse', ctx);
      final endChapter = _parseOptionalInt(map, 'end_chapter', ctx);
      final endVerse = _parseOptionalInt(map, 'end_verse', ctx);

      if (verse != null && verse < 0) {
        throw FormatException('PlaylistItem: invalid verse $verse');
      }
      if (endChapter != null &&
          (endChapter < chapter || endChapter > maxChapters)) {
        throw FormatException(
          'PlaylistItem: invalid end_chapter $endChapter (expected $chapter..$maxChapters)',
        );
      }
      if (endVerse != null) {
        if (verse == null || endVerse < 0) {
          throw FormatException('PlaylistItem: invalid end_verse $endVerse');
        }
        if ((endChapter == null || endChapter == chapter) && endVerse < verse) {
          throw FormatException(
            'PlaylistItem: end_verse ($endVerse) must be >= verse ($verse)',
          );
        }
      }

      reference = Reference(
        bookId: bookId,
        chapter: chapter,
        verse: verse,
        endChapter: endChapter,
        endVerse: endVerse,
      );
    } else {
      final rawNoteText = map['note_text'];
      if (rawNoteText is! String) {
        throw const FormatException(
          'PlaylistItem: note item requires string "note_text"',
        );
      }
      final rawNoteTitle = map['note_title'];
      if (rawNoteTitle != null && rawNoteTitle is! String) {
        throw const FormatException(
          'PlaylistItem: "note_title" must be a string or null',
        );
      }
      noteTitle = rawNoteTitle as String?;
      noteText = rawNoteText;
    }

    return PlaylistItem(
      id: (rawId as String?) ?? const Uuid().v4(),
      type: type,
      reference: reference,
      startWordId: startWordId,
      endWordId: endWordId,
      noteTitle: noteTitle,
      noteText: noteText,
      orderIndex: orderIndex,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PlaylistItem &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          type == other.type &&
          reference == other.reference &&
          startWordId == other.startWordId &&
          endWordId == other.endWordId &&
          noteTitle == other.noteTitle &&
          noteText == other.noteText &&
          orderIndex == other.orderIndex;

  @override
  int get hashCode => Object.hash(
    id,
    type,
    reference,
    startWordId,
    endWordId,
    noteTitle,
    noteText,
    orderIndex,
  );
}

class Playlist {
  final String id;
  final String title;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<PlaylistItem> items;

  Playlist({
    String? id,
    required this.title,
    DateTime? createdAt,
    DateTime? updatedAt,
    List<PlaylistItem>? items,
  }) : id = id ?? const Uuid().v4(),
       createdAt = createdAt ?? DateTime.now(),
       updatedAt = updatedAt ?? DateTime.now(),
       items = List.unmodifiable(
         (items != null)
             ? (List<PlaylistItem>.from(items)
                 ..sort((a, b) => a.orderIndex.compareTo(b.orderIndex)))
             : const <PlaylistItem>[],
       );

  int get passageCount => items.where((i) => i.isReference).length;
  int get noteCount => items.where((i) => i.isNote).length;
  bool get isEmpty => items.isEmpty;

  Playlist copyWith({
    String? id,
    String? title,
    DateTime? createdAt,
    DateTime? updatedAt,
    List<PlaylistItem>? items,
  }) {
    return Playlist(
      id: id ?? this.id,
      title: title ?? this.title,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      items: items ?? this.items,
    );
  }

  /// Returns a deep copy of this playlist with brand-new UUID v4 identifiers
  /// for the playlist and every [PlaylistItem], preventing SQLite PK
  /// collisions when duplicating or importing shared playlists.
  Playlist copyWithFreshIds({
    String? title,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    const uuid = Uuid();
    final now = DateTime.now();
    return Playlist(
      id: uuid.v4(),
      title: title ?? this.title,
      createdAt: createdAt ?? now,
      updatedAt: updatedAt ?? now,
      items: items.map((i) => i.copyWith(id: uuid.v4())).toList(),
    );
  }

  Map<String, dynamic> toMap({bool includeItems = true}) {
    final map = <String, dynamic>{
      'id': id,
      'title': title,
      'created_at': createdAt.millisecondsSinceEpoch,
      'updated_at': updatedAt.millisecondsSinceEpoch,
    };
    if (includeItems) {
      map['items'] = items.map((i) => i.toMap()).toList();
    }
    return map;
  }

  factory Playlist.fromMap(
    Map<String, dynamic> map, [
    List<PlaylistItem>? externalItems,
  ]) {
    if (externalItems == null &&
        !map.containsKey('title') &&
        !map.containsKey('items')) {
      throw const FormatException(
        'Invalid playlist: must contain at least "title" or "items"',
      );
    }

    final rawId = map['id'];
    if (rawId != null && (rawId is! String || rawId.trim().isEmpty)) {
      throw const FormatException('Playlist: "id" must be a non-empty string');
    }

    final rawTitle = map['title'];
    if (rawTitle != null && rawTitle is! String) {
      throw const FormatException('Playlist: "title" must be a string');
    }

    DateTime parseDate(dynamic val, String key) {
      if (val == null) return DateTime.now();
      if (val is int) {
        return DateTime.fromMillisecondsSinceEpoch(val);
      }
      if (val is String) {
        final parsed = DateTime.tryParse(val);
        if (parsed != null) return parsed;
        throw FormatException('Playlist: invalid date for "$key": $val');
      }
      throw FormatException(
        'Playlist: "$key" must be epoch milliseconds or ISO-8601 string',
      );
    }

    final List<PlaylistItem> resolvedItems;
    if (externalItems != null) {
      resolvedItems = externalItems;
    } else if (map.containsKey('items') && map['items'] != null) {
      final rawItems = map['items'];
      if (rawItems is! List<dynamic>) {
        throw const FormatException('Playlist: "items" must be a list');
      }
      resolvedItems = <PlaylistItem>[];
      for (final entry in rawItems) {
        if (entry is! Map<String, dynamic>) {
          throw const FormatException(
            'Playlist: each entry in "items" must be a JSON object',
          );
        }
        resolvedItems.add(PlaylistItem.fromMap(entry));
      }
    } else {
      resolvedItems = const [];
    }

    return Playlist(
      id: (rawId as String?) ?? const Uuid().v4(),
      title: (rawTitle as String?) ?? 'Untitled Playlist',
      createdAt: parseDate(map['created_at'], 'created_at'),
      updatedAt: parseDate(map['updated_at'], 'updated_at'),
      items: resolvedItems,
    );
  }

  String toJson({bool pretty = false}) {
    final map = toMap(includeItems: true);
    if (pretty) {
      return const JsonEncoder.withIndent('  ').convert(map);
    }
    return json.encode(map);
  }

  factory Playlist.fromJson(String jsonString) {
    final dynamic decoded = json.decode(jsonString);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid playlist JSON');
    }
    return Playlist.fromMap(decoded);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Playlist &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          title == other.title &&
          listEquals(items, other.items);

  @override
  int get hashCode => Object.hash(id, title, Object.hashAll(items));
}
