import 'package:material_ui/material_ui.dart';

class PlaylistNoteEditorResult {
  final String? title;
  final String text;
  final bool isDeleted;

  const PlaylistNoteEditorResult({
    this.title,
    this.text = '',
    this.isDeleted = false,
  });
}

class PlaylistNoteEditorDialog extends StatefulWidget {
  final String? initialTitle;
  final String? initialText;
  final bool isEditing;

  const PlaylistNoteEditorDialog({
    super.key,
    this.initialTitle,
    this.initialText,
    this.isEditing = false,
  });

  static Future<PlaylistNoteEditorResult?> show(
    BuildContext context, {
    String? initialTitle,
    String? initialText,
    bool isEditing = false,
  }) {
    return showDialog<PlaylistNoteEditorResult>(
      context: context,
      builder: (ctx) => PlaylistNoteEditorDialog(
        initialTitle: initialTitle,
        initialText: initialText,
        isEditing: isEditing,
      ),
    );
  }

  @override
  State<PlaylistNoteEditorDialog> createState() =>
      _PlaylistNoteEditorDialogState();
}

class _PlaylistNoteEditorDialogState extends State<PlaylistNoteEditorDialog> {
  late final TextEditingController _titleController;
  late final TextEditingController _textController;

  bool get _isDirty =>
      _titleController.text.trim() != (widget.initialTitle ?? '').trim() ||
      _textController.text.trim() != (widget.initialText ?? '').trim();

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.initialTitle ?? '');
    _textController = TextEditingController(text: widget.initialText ?? '');
    _titleController.addListener(_onChanged);
    _textController.addListener(_onChanged);
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _titleController.removeListener(_onChanged);
    _textController.removeListener(_onChanged);
    _titleController.dispose();
    _textController.dispose();
    super.dispose();
  }

  Future<bool> _confirmDiscard() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard changes?'),
        content: const Text(
          'You have unsaved changes to this note. Discard them?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep editing'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    return result == true;
  }

  Future<void> _handleCancel() async {
    if (_isDirty) {
      final discard = await _confirmDiscard();
      if (!discard || !mounted) return;
    }
    Navigator.of(context).pop();
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Note'),
        content: const Text(
          'Are you sure you want to delete this note from the playlist?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      Navigator.of(context)
          .pop(const PlaylistNoteEditorResult(isDeleted: true));
    }
  }

  @override
  Widget build(BuildContext context) {
    final isBlank = _textController.text.trim().isEmpty;

    return PopScope(
      canPop: !_isDirty,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        final discard = await _confirmDiscard();
        if (discard && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: AlertDialog(
        scrollable: true,
        title: Text(widget.isEditing ? 'Edit Note' : 'Add Note'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _titleController,
                decoration: const InputDecoration(
                  labelText: 'Title (optional)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _textController,
                autofocus: true,
                maxLines: 6,
                minLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Note',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          if (widget.isEditing)
            TextButton.icon(
              icon: const Icon(Icons.delete_outline),
              label: const Text('Delete'),
              onPressed: _delete,
            ),
          TextButton(onPressed: _handleCancel, child: const Text('Cancel')),
          FilledButton(
            onPressed: isBlank
                ? null
                : () {
                    final text = _textController.text.trim();
                    final title = _titleController.text.trim().isEmpty
                        ? null
                        : _titleController.text.trim();
                    Navigator.of(
                      context,
                    ).pop(PlaylistNoteEditorResult(title: title, text: text));
                  },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }
}
