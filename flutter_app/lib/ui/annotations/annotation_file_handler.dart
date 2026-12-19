import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'package:bsb/infrastructure/annotation_backup.dart';
import 'package:bsb/infrastructure/annotation_service.dart';
import 'package:bsb/infrastructure/service_locator.dart';

class AnnotationFileHandler {
  final AnnotationService _annotationService;

  AnnotationFileHandler({AnnotationService? annotationService})
    : _annotationService = annotationService ?? getIt<AnnotationService>();

  static String _todayDateString() {
    final now = DateTime.now();
    final y = now.year.toString().padLeft(4, '0');
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  static Rect? _getSharePositionOrigin(BuildContext context) {
    final box = context.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize) {
      return box.localToGlobal(Offset.zero) & box.size;
    }
    return null;
  }

  @visibleForTesting
  static String formatBackupCounts({
    required int highlights,
    required int notes,
    required int playlists,
    required int readingPlans,
  }) {
    String plural(int count, String singular) =>
        '$count $singular${count == 1 ? '' : 's'}';
    return '${plural(highlights, 'highlight')}, '
        '${plural(notes, 'note')}, '
        '${plural(playlists, 'playlist')}, '
        'and ${plural(readingPlans, 'reading plan')}';
  }

  static bool _isBackupEmpty(AnnotationBackup backup) =>
      backup.highlights.isEmpty &&
      backup.notes.isEmpty &&
      backup.playlists.isEmpty &&
      backup.readingPlans.isEmpty;

  Future<void> exportJson(BuildContext context) async {
    final AnnotationBackup backup;
    try {
      backup = await _annotationService.createBackup();
    } catch (e) {
      if (context.mounted) {
        _showErrorDialog(
          context,
          'Unable to prepare backup: $e',
          title: 'Export Failed',
        );
      }
      return;
    }

    if (!context.mounted) return;

    if (_isBackupEmpty(backup)) {
      final proceed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Export Backup'),
          content: const Text(
            'You currently have no highlights, notes, playlists, or reading plans saved. Do you still want to export an empty backup?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Export Anyway'),
            ),
          ],
        ),
      );
      if (proceed != true) return;
    }

    if (!context.mounted) return;

    final fileName = 'bsb_backup_${_todayDateString()}.json';
    final jsonContent = backup.toJson(pretty: true);

    await _saveOrShareFile(
      context: context,
      content: jsonContent,
      fileName: fileName,
      dialogTitle: 'Export Backup (JSON)',
    );
  }

  Future<void> exportMarkdown(BuildContext context) async {
    final AnnotationBackup backup;
    try {
      backup = await _annotationService.createBackup();
    } catch (e) {
      if (context.mounted) {
        _showErrorDialog(
          context,
          'Unable to prepare backup: $e',
          title: 'Export Failed',
        );
      }
      return;
    }

    if (!context.mounted) return;

    if (_isBackupEmpty(backup)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No highlights, notes, playlists, or reading plans to export as Markdown.',
          ),
        ),
      );
      return;
    }

    final fileName = 'bsb_annotations_${_todayDateString()}.md';
    final mdContent = backup.toMarkdown();

    await _saveOrShareFile(
      context: context,
      content: mdContent,
      fileName: fileName,
      dialogTitle: 'Export Annotations as Markdown',
    );
  }

  Future<void> _saveOrShareFile({
    required BuildContext context,
    required String content,
    required String fileName,
    required String dialogTitle,
  }) async {
    try {
      final isDesktop =
          Platform.isMacOS || Platform.isWindows || Platform.isLinux;

      if (isDesktop) {
        final savedUri = await FilePicker.saveFile(
          dialogTitle: dialogTitle,
          fileName: fileName,
          bytes: utf8.encode(content),
        );

        if (savedUri != null && context.mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('Saved to $fileName')));
        }
      } else {
        // Mobile (iOS, Android)
        final origin = _getSharePositionOrigin(context);
        final tempDir = await getTemporaryDirectory();
        final tempFile = File('${tempDir.path}/$fileName');
        await tempFile.writeAsString(content);

        await SharePlus.instance.share(
          ShareParams(
            files: [XFile(tempFile.path)],
            subject: fileName,
            sharePositionOrigin: origin,
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        _showErrorDialog(
          context,
          'Unable to save or share file: $e',
          title: 'Export Failed',
        );
      }
    }
  }

  Future<void> importJson(BuildContext context) async {
    final PlatformFile? file;
    try {
      file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
    } catch (e) {
      if (context.mounted) {
        _showErrorDialog(context, 'Unable to open file picker: $e');
      }
      return;
    }

    if (file == null) {
      return;
    }

    String content;
    try {
      final bytes = await file.readAsBytes();
      content = utf8.decode(bytes);
    } catch (e) {
      if (context.mounted) {
        _showErrorDialog(context, 'Unable to read the selected file: $e');
      }
      return;
    }

    AnnotationBackup backup;
    try {
      backup = AnnotationBackup.fromJson(content);
    } catch (e) {
      if (context.mounted) {
        _showErrorDialog(
          context,
          'The selected file is not a valid BSB annotations backup file.\n\nError: $e',
        );
      }
      return;
    }

    if (!context.mounted) return;
    await restoreFromParsedBackup(context, backup);
  }

  @visibleForTesting
  Future<void> restoreFromParsedBackup(
    BuildContext context,
    AnnotationBackup backup,
  ) async {
    final AnnotationBackup existingBackup;
    try {
      existingBackup = await _annotationService.createBackup();
    } catch (e) {
      if (context.mounted) {
        _showErrorDialog(context, 'Unable to check existing data: $e');
      }
      return;
    }
    final hasExisting = !_isBackupEmpty(existingBackup);

    if (!context.mounted) return;

    final mode = await showImportConfirmationDialog(
      context: context,
      highlightsCount: backup.highlights.length,
      notesCount: backup.notes.length,
      playlistsCount: backup.playlists.length,
      readingPlansCount: backup.readingPlans.length,
      hasExisting: hasExisting,
    );

    if (mode == null || !context.mounted) return;

    final AnnotationImportResult importResult;
    try {
      importResult = await _annotationService.restoreBackup(backup, mode: mode);
    } catch (e) {
      if (context.mounted) {
        _showErrorDialog(
          context,
          'Failed to restore backup. Your existing data was not changed.\n\nError: $e',
        );
      }
      return;
    }

    if (context.mounted) {
      final counts = formatBackupCounts(
        highlights: importResult.highlightsImported,
        notes: importResult.notesImported,
        playlists: importResult.playlistsImported,
        readingPlans: importResult.readingPlansImported,
      );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Imported $counts (${mode == AnnotationImportMode.merge ? 'merged' : 'replaced'}).',
          ),
        ),
      );
    }
  }

  @visibleForTesting
  Future<AnnotationImportMode?> showImportConfirmationDialog({
    required BuildContext context,
    required int highlightsCount,
    required int notesCount,
    required int playlistsCount,
    required int readingPlansCount,
    required bool hasExisting,
  }) async {
    AnnotationImportMode selectedMode = AnnotationImportMode.merge;
    final summary = formatBackupCounts(
      highlights: highlightsCount,
      notes: notesCount,
      playlists: playlistsCount,
      readingPlans: readingPlansCount,
    );

    return showDialog<AnnotationImportMode>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (dialogCtx, setDialogState) {
            return AlertDialog(
              title: const Text('Import Backup'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Found $summary in the backup file.',
                    style: Theme.of(ctx).textTheme.bodyMedium,
                  ),
                  if (hasExisting) ...[
                    const SizedBox(height: 16),
                    Text(
                      'Choose import option:',
                      style: Theme.of(ctx).textTheme.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    RadioGroup<AnnotationImportMode>(
                      groupValue: selectedMode,
                      onChanged: (mode) {
                        if (mode != null) {
                          setDialogState(() => selectedMode = mode);
                        }
                      },
                      child: Column(
                        children: const [
                          RadioListTile<AnnotationImportMode>(
                            title: Text('Merge with existing'),
                            subtitle: Text(
                              'Keeps existing items and adds new ones (updates matches).',
                            ),
                            value: AnnotationImportMode.merge,
                            contentPadding: EdgeInsets.zero,
                          ),
                          RadioListTile<AnnotationImportMode>(
                            title: Text('Replace all existing'),
                            subtitle: Text(
                              'Deletes all current highlights, notes, playlists, and reading plans and restores from backup.',
                            ),
                            value: AnnotationImportMode.replace,
                            contentPadding: EdgeInsets.zero,
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(null),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(selectedMode),
                  child: const Text('Import'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showErrorDialog(
    BuildContext context,
    String message, {
    String title = 'Import Failed',
  }) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }
}
