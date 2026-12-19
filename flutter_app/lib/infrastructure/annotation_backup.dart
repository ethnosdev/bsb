import 'dart:convert';

import 'package:bsb/infrastructure/annotation_models.dart';
import 'package:bsb/infrastructure/playlist_models.dart';
import 'package:bsb/infrastructure/reading_plan_models.dart';
import 'package:bsb/infrastructure/reading_plan_service.dart';
import 'package:bsb/infrastructure/reference.dart';

enum AnnotationImportMode { merge, replace }

class AnnotationImportResult {
  final int highlightsImported;
  final int notesImported;
  final int playlistsImported;
  final int readingPlansImported;
  final AnnotationImportMode mode;

  const AnnotationImportResult({
    required this.highlightsImported,
    required this.notesImported,
    this.playlistsImported = 0,
    this.readingPlansImported = 0,
    required this.mode,
  });
}

class AnnotationBackup {
  static const int currentVersion = 3;

  final int version;
  final String app;
  final DateTime exportedAt;
  final List<Highlight> highlights;
  final List<Note> notes;
  final List<Playlist> playlists;
  final List<UserPlanProgress> readingPlans;

  AnnotationBackup({
    this.version = currentVersion,
    this.app = 'bsb',
    required this.exportedAt,
    required this.highlights,
    required this.notes,
    this.playlists = const [],
    this.readingPlans = const [],
  });

  Map<String, dynamic> toMap() {
    return {
      'version': version,
      'app': app,
      'exported_at': exportedAt.toIso8601String(),
      'highlights': highlights.map((h) => h.toMap()).toList(),
      'notes': notes.map((n) => n.toMap()).toList(),
      'playlists': playlists.map((p) => p.toMap()).toList(),
      'reading_plans': readingPlans.map((rp) => rp.toMap()).toList(),
    };
  }

  static const Set<String> _recognizedDataKeys = {
    'highlights',
    'notes',
    'playlists',
    'reading_plans',
  };

  static List<T> _parseCollection<T>(
    Map<String, dynamic> map,
    String key,
    T Function(Map<String, dynamic>) parser,
  ) {
    if (!map.containsKey(key) || map[key] == null) return const [];
    final raw = map[key];
    if (raw is! List<dynamic>) {
      throw FormatException('Invalid backup: "$key" must be a JSON array');
    }
    final result = <T>[];
    for (int i = 0; i < raw.length; i++) {
      final entry = raw[i];
      if (entry is! Map<String, dynamic>) {
        throw FormatException(
          'Invalid backup: "$key[$i]" must be a JSON object',
        );
      }
      result.add(parser(entry));
    }
    return result;
  }

  factory AnnotationBackup.fromMap(Map<String, dynamic> map) {
    // Require at least one recognized BSB backup data key (rejects `{}` and unrelated JSON)
    final hasRecognizedDataKey = _recognizedDataKeys.any(map.containsKey);
    if (!hasRecognizedDataKey) {
      throw const FormatException(
        'Invalid backup format: missing BSB backup data sections',
      );
    }

    // Validate `app` when present
    final rawApp = map['app'];
    if (rawApp != null) {
      if (rawApp is! String || rawApp != 'bsb') {
        throw FormatException(
          'Invalid backup format: unrecognized app "$rawApp" (expected "bsb")',
        );
      }
    }
    final app = (rawApp as String?) ?? 'bsb';

    // Validate `version` (1..currentVersion)
    final rawVersion = map['version'];
    final int version;
    if (rawVersion == null) {
      version = 1;
    } else if (rawVersion is int) {
      version = rawVersion;
    } else if (rawVersion is num &&
        rawVersion.isFinite &&
        rawVersion == rawVersion.truncateToDouble()) {
      version = rawVersion.toInt();
    } else {
      throw FormatException('Invalid backup version: $rawVersion');
    }
    if (version < 1) {
      throw FormatException('Invalid backup version: $version (must be >= 1)');
    }
    if (version > currentVersion) {
      throw FormatException(
        'Unsupported backup version $version (maximum supported is $currentVersion). Please update the app.',
      );
    }

    // Validate `exported_at` when present
    DateTime exportedAt = DateTime.now();
    final rawExportedAt = map['exported_at'];
    if (rawExportedAt != null) {
      if (rawExportedAt is String) {
        final parsed = DateTime.tryParse(rawExportedAt);
        if (parsed == null) {
          throw FormatException(
            'Invalid backup "exported_at" date: $rawExportedAt',
          );
        }
        exportedAt = parsed;
      } else if (rawExportedAt is int) {
        exportedAt = DateTime.fromMillisecondsSinceEpoch(rawExportedAt);
      } else {
        throw const FormatException(
          'Invalid backup "exported_at": must be ISO-8601 string or epoch ms',
        );
      }
    }

    final highlights = _parseCollection(map, 'highlights', Highlight.fromMap);
    final notes = _parseCollection(map, 'notes', Note.fromMap);
    final playlists = _parseCollection(map, 'playlists', Playlist.fromMap);
    final readingPlans = _parseCollection(
      map,
      'reading_plans',
      UserPlanProgress.fromMap,
    );

    return AnnotationBackup(
      version: version,
      app: app,
      exportedAt: exportedAt,
      highlights: highlights,
      notes: notes,
      playlists: playlists,
      readingPlans: readingPlans,
    );
  }

  String toJson({bool pretty = true}) {
    final map = toMap();
    if (pretty) {
      return const JsonEncoder.withIndent('  ').convert(map);
    }
    return json.encode(map);
  }

  factory AnnotationBackup.fromJson(String jsonString) {
    final dynamic decoded = json.decode(jsonString);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException(
        'Invalid backup format: root must be a JSON object',
      );
    }
    return AnnotationBackup.fromMap(decoded);
  }

  String toMarkdown() {
    final buffer = StringBuffer();
    buffer.writeln('# BSB Highlights & Notes');
    buffer.writeln();
    buffer.writeln('*Exported on ${_formatDate(exportedAt)}*');
    buffer.writeln();

    if (highlights.isNotEmpty) {
      buffer.writeln('## Highlights (${highlights.length})');
      buffer.writeln();
      for (final h in highlights) {
        final ref = Reference.fromWordId(
          packedInt: h.startWordId,
          packedIntEnd: h.endWordId,
        );
        buffer.writeln('### $ref (${h.color.name})');
        if (h.text != null && h.text!.isNotEmpty) {
          buffer.writeln(_formatBlockquote(h.text!));
        }
        buffer.writeln();
      }
    }

    if (notes.isNotEmpty) {
      buffer.writeln('## Notes (${notes.length})');
      buffer.writeln();
      for (final n in notes) {
        final ref = Reference.fromWordId(
          packedInt: n.startWordId,
          packedIntEnd: n.endWordId,
        );
        buffer.writeln('### $ref');
        if (n.passageText != null && n.passageText!.isNotEmpty) {
          buffer.writeln(_formatBlockquote(n.passageText!));
          buffer.writeln();
        }
        buffer.writeln(n.content);
        buffer.writeln();
      }
    }

    if (playlists.isNotEmpty) {
      buffer.writeln('## Playlists (${playlists.length})');
      buffer.writeln();
      for (final p in playlists) {
        buffer.writeln('### ${p.title}');
        buffer.writeln();
        for (int i = 0; i < p.items.length; i++) {
          final item = p.items[i];
          if (item.isReference) {
            buffer.writeln('${i + 1}. **${item.reference}**');
          } else {
            final hasTitle =
                item.noteTitle != null && item.noteTitle!.trim().isNotEmpty;
            final noteBody = item.noteText ?? '';
            if (hasTitle) {
              buffer.writeln(
                _formatBlockquote('**${item.noteTitle!.trim()}**\n$noteBody'),
              );
            } else {
              buffer.writeln(_formatBlockquote('Note: $noteBody'));
            }
          }
        }
        buffer.writeln();
      }
    }

    if (readingPlans.isNotEmpty) {
      buffer.writeln('## Reading Plans (${readingPlans.length})');
      buffer.writeln();
      for (final rp in readingPlans) {
        final planDef = ReadingPlanService.resolvePlanDefinition(rp.planId);
        final heading = planDef?.title ?? rp.planId;
        buffer.writeln('### $heading');
        buffer.writeln(
          '- Completed Days: ${rp.completedDays.length} / ${rp.totalDays} (${(rp.progressPercentage * 100).toStringAsFixed(1)}%)',
        );
        buffer.writeln('- Started: ${_formatDate(rp.startedAt)}');
        if (rp.lastReadAt != null) {
          buffer.writeln('- Last Read: ${_formatDate(rp.lastReadAt!)}');
        }
        buffer.writeln();
      }
    }

    return buffer.toString();
  }

  static String _formatBlockquote(String text) {
    final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    return '> ${normalized.replaceAll('\n', '\n> ')}';
  }

  static String _formatDate(DateTime dt) {
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    return '${months[dt.month - 1]} ${dt.day}, ${dt.year}';
  }
}
