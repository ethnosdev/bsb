import 'dart:convert';

import 'package:database_builder/database_builder.dart';

enum PlanTrack {
  throughTheBible(
    'through_the_bible',
    'Through the Bible',
    'Read the entire Bible in biblical order from Genesis to Revelation.',
  ),
  chronological(
    'chronological',
    'Chronological Bible',
    'Read the entire Bible in the historical order of events.',
  ),
  newTestament(
    'new_testament',
    'New Testament',
    'Read through the New Testament covering the life of Christ and the early church.',
  );

  final String id;
  final String title;
  final String description;
  const PlanTrack(this.id, this.title, this.description);

  List<PlanPace> get availablePaces {
    switch (this) {
      case PlanTrack.throughTheBible:
        return const [PlanPace.finishInYear, PlanPace.oneChapterADay];
      case PlanTrack.chronological:
        return const [PlanPace.finishInYear, PlanPace.oneChapterADay];
      case PlanTrack.newTestament:
        return const [PlanPace.finishIn90Days, PlanPace.oneChapterADay];
    }
  }

  static PlanTrack fromId(String id) {
    return PlanTrack.values.firstWhere(
      (t) => t.id == id,
      orElse: () => PlanTrack.throughTheBible,
    );
  }
}

enum PlanPace {
  finishInYear('finish_in_year', 'Finish in a year', 365),
  finishIn90Days('finish_in_90_days', 'Finish in 90 days', 90),
  oneChapterADay('one_chapter_a_day', 'One chapter a day', null);

  final String id;
  final String label;
  final int? targetDays;
  const PlanPace(this.id, this.label, this.targetDays);

  String get title => label;

  static PlanPace fromId(String id) {
    return PlanPace.values.firstWhere(
      (p) => p.id == id,
      orElse: () => PlanPace.finishInYear,
    );
  }
}

class ChapterRef {
  final int bookId;
  final int chapter;
  const ChapterRef(this.bookId, this.chapter);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChapterRef && other.bookId == bookId && other.chapter == chapter;

  @override
  int get hashCode => Object.hash(bookId, chapter);

  @override
  String toString() => '$bookId:$chapter';
}

class PlanReading {
  final int bookId;
  final int startChapter;
  final int endChapter;

  const PlanReading({
    required this.bookId,
    required this.startChapter,
    required this.endChapter,
  });

  String get id => '${bookId}_${startChapter}_$endChapter';

  String get referenceDisplay {
    final bookName =
        bookIdToFullNameMap[bookId] ??
        (bookIdToBookNameMap[bookId] ?? 'Book $bookId');
    if (startChapter == endChapter) {
      return '$bookName $startChapter';
    }
    return '$bookName $startChapter–$endChapter';
  }

  int get chapterCount => endChapter - startChapter + 1;

  Map<String, dynamic> toMap() => {
    'bookId': bookId,
    'startChapter': startChapter,
    'endChapter': endChapter,
  };

  factory PlanReading.fromMap(Map<String, dynamic> map) => PlanReading(
    bookId: map['bookId'] as int,
    startChapter: map['startChapter'] as int,
    endChapter: map['endChapter'] as int,
  );
}

class PlanDay {
  final int dayNumber;
  final List<PlanReading> readings;

  const PlanDay({required this.dayNumber, required this.readings});

  int get totalChapters => readings.fold(0, (sum, r) => sum + r.chapterCount);

  String get summaryDisplay =>
      readings.map((r) => r.referenceDisplay).join(', ');

  Map<String, dynamic> toMap() => {
    'dayNumber': dayNumber,
    'readings': readings.map((r) => r.toMap()).toList(),
  };

  factory PlanDay.fromMap(Map<String, dynamic> map) => PlanDay(
    dayNumber: map['dayNumber'] as int,
    readings: (map['readings'] as List<dynamic>)
        .map((r) => PlanReading.fromMap(r as Map<String, dynamic>))
        .toList(),
  );
}

class ReadingPlan {
  final String id;
  final PlanTrack track;
  final PlanPace pace;
  final String title;
  final String description;
  final int totalDays;
  final List<PlanDay> days;

  const ReadingPlan({
    required this.id,
    required this.track,
    required this.pace,
    required this.title,
    required this.description,
    required this.totalDays,
    required this.days,
  });

  static String makePlanId(PlanTrack track, PlanPace pace) =>
      '${track.id}_${pace.id}';
}

class UserPlanProgress {
  final String planId;
  final String trackId;
  final String paceId;
  final int totalDays;
  final DateTime startedAt;
  final DateTime? lastReadAt;
  final Set<int> completedDays;
  final Set<String> completedReadingIds; // "${dayNumber}_${reading.id}"
  final bool isActive;

  const UserPlanProgress({
    required this.planId,
    required this.trackId,
    required this.paceId,
    required this.totalDays,
    required this.startedAt,
    this.lastReadAt,
    this.completedDays = const {},
    this.completedReadingIds = const {},
    this.isActive = true,
  });

  PlanTrack get track => PlanTrack.fromId(trackId);
  PlanPace get pace => PlanPace.fromId(paceId);

  bool isReadingCompleted(int dayNumber, PlanReading reading) {
    return completedReadingIds.contains('${dayNumber}_${reading.id}');
  }

  bool isDayCompleted(PlanDay day) {
    if (completedDays.contains(day.dayNumber)) return true;
    if (day.readings.isEmpty) return false;
    return day.readings.every((r) => isReadingCompleted(day.dayNumber, r));
  }

  double get progressPercentage {
    if (totalDays <= 0) return 0.0;
    return (completedDays.length / totalDays).clamp(0.0, 1.0);
  }

  int get nextUncompletedDayNumber {
    for (int day = 1; day <= totalDays; day++) {
      if (!completedDays.contains(day)) {
        return day;
      }
    }
    return totalDays;
  }

  bool get isPlanFinished => totalDays > 0 && completedDays.length >= totalDays;

  UserPlanProgress copyWith({
    String? planId,
    String? trackId,
    String? paceId,
    int? totalDays,
    DateTime? startedAt,
    DateTime? lastReadAt,
    Set<int>? completedDays,
    Set<String>? completedReadingIds,
    bool? isActive,
  }) {
    return UserPlanProgress(
      planId: planId ?? this.planId,
      trackId: trackId ?? this.trackId,
      paceId: paceId ?? this.paceId,
      totalDays: totalDays ?? this.totalDays,
      startedAt: startedAt ?? this.startedAt,
      lastReadAt: lastReadAt ?? this.lastReadAt,
      completedDays: completedDays ?? this.completedDays,
      completedReadingIds: completedReadingIds ?? this.completedReadingIds,
      isActive: isActive ?? this.isActive,
    );
  }

  Map<String, dynamic> toMap() => {
    'plan_id': planId,
    'track_id': trackId,
    'pace_id': paceId,
    'total_days': totalDays,
    'started_at': startedAt.millisecondsSinceEpoch,
    'last_read_at': lastReadAt?.millisecondsSinceEpoch,
    'completed_days': jsonEncode(completedDays.toList()..sort()),
    'completed_readings': jsonEncode(completedReadingIds.toList()..sort()),
    'is_active': isActive ? 1 : 0,
  };

  static int _parseRequiredInt(
    Map<String, dynamic> map,
    String key,
    String context,
  ) {
    final val = map[key];
    if (val is int) return val;
    if (val is num && val.isFinite && val == val.truncateToDouble()) {
      return val.toInt();
    }
    throw FormatException('$context: "$key" must be an integer');
  }

  static DateTime _parseRequiredDateTime(
    Map<String, dynamic> map,
    String key,
    String context,
  ) {
    final val = map[key];
    if (val is int) return DateTime.fromMillisecondsSinceEpoch(val);
    if (val is num && val.isFinite && val == val.truncateToDouble()) {
      return DateTime.fromMillisecondsSinceEpoch(val.toInt());
    }
    if (val is String) {
      final parsed = DateTime.tryParse(val);
      if (parsed != null) return parsed;
    }
    throw FormatException(
      '$context: "$key" must be epoch milliseconds or an ISO-8601 string',
    );
  }

  static Set<int> _parseCompletedDays(dynamic raw) {
    if (raw == null) return <int>{};
    final dynamic decoded;
    if (raw is String) {
      try {
        decoded = jsonDecode(raw);
      } catch (e) {
        throw FormatException(
          'UserPlanProgress: malformed JSON in "completed_days": $e',
        );
      }
    } else if (raw is List<dynamic>) {
      decoded = raw;
    } else {
      throw const FormatException(
        'UserPlanProgress: "completed_days" must be a JSON string or list',
      );
    }

    if (decoded is! List<dynamic>) {
      throw const FormatException(
        'UserPlanProgress: "completed_days" must decode to a list',
      );
    }
    final result = <int>{};
    for (final entry in decoded) {
      if (entry is int) {
        if (entry < 1) {
          throw FormatException(
            'UserPlanProgress: completed day must be >= 1 (got $entry)',
          );
        }
        result.add(entry);
      } else if (entry is num &&
          entry.isFinite &&
          entry == entry.truncateToDouble() &&
          entry.toInt() >= 1) {
        result.add(entry.toInt());
      } else {
        throw FormatException(
          'UserPlanProgress: invalid entry in "completed_days": $entry',
        );
      }
    }
    return result;
  }

  static Set<String> _parseCompletedReadings(dynamic raw) {
    if (raw == null) return <String>{};
    final dynamic decoded;
    if (raw is String) {
      try {
        decoded = jsonDecode(raw);
      } catch (e) {
        throw FormatException(
          'UserPlanProgress: malformed JSON in "completed_readings": $e',
        );
      }
    } else if (raw is List<dynamic>) {
      decoded = raw;
    } else {
      throw const FormatException(
        'UserPlanProgress: "completed_readings" must be a JSON string or list',
      );
    }

    if (decoded is! List<dynamic>) {
      throw const FormatException(
        'UserPlanProgress: "completed_readings" must decode to a list',
      );
    }
    final result = <String>{};
    for (final entry in decoded) {
      if (entry is! String) {
        throw FormatException(
          'UserPlanProgress: invalid entry in "completed_readings": $entry',
        );
      }
      result.add(entry);
    }
    return result;
  }

  factory UserPlanProgress.fromMap(Map<String, dynamic> map) {
    const ctx = 'UserPlanProgress';
    final rawPlanId = map['plan_id'];
    if (rawPlanId is! String || rawPlanId.trim().isEmpty) {
      throw const FormatException(
        'UserPlanProgress: "plan_id" must be a non-empty string',
      );
    }

    final rawTrackId = map['track_id'];
    if (rawTrackId != null && rawTrackId is! String) {
      throw const FormatException(
        'UserPlanProgress: "track_id" must be a string',
      );
    }

    final rawPaceId = map['pace_id'];
    if (rawPaceId != null && rawPaceId is! String) {
      throw const FormatException(
        'UserPlanProgress: "pace_id" must be a string',
      );
    }

    final int totalDays;
    if (map['total_days'] == null) {
      totalDays = 0;
    } else {
      totalDays = _parseRequiredInt(map, 'total_days', ctx);
      if (totalDays < 0) {
        throw FormatException(
          'UserPlanProgress: "total_days" must be >= 0 (got $totalDays)',
        );
      }
    }

    final startedAt = _parseRequiredDateTime(map, 'started_at', ctx);
    final DateTime? lastReadAt = map['last_read_at'] == null
        ? null
        : _parseRequiredDateTime(map, 'last_read_at', ctx);

    final rawIsActive = map['is_active'];
    final bool isActive;
    if (rawIsActive == null) {
      isActive = false;
    } else if (rawIsActive is bool) {
      isActive = rawIsActive;
    } else if (rawIsActive is int) {
      isActive = rawIsActive == 1;
    } else if (rawIsActive is num &&
        rawIsActive.isFinite &&
        rawIsActive == rawIsActive.truncateToDouble()) {
      isActive = rawIsActive.toInt() == 1;
    } else {
      throw const FormatException(
        'UserPlanProgress: "is_active" must be 0, 1, or bool',
      );
    }

    return UserPlanProgress(
      planId: rawPlanId,
      trackId: (rawTrackId as String?) ?? '',
      paceId: (rawPaceId as String?) ?? '',
      totalDays: totalDays,
      startedAt: startedAt,
      lastReadAt: lastReadAt,
      completedDays: _parseCompletedDays(map['completed_days']),
      completedReadingIds: _parseCompletedReadings(map['completed_readings']),
      isActive: isActive,
    );
  }
}
