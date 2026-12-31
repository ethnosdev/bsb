import 'package:bsb/app_state.dart';
import 'package:bsb/core/font_scale.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/ui/playlists/widgets/markdown_format_helper.dart';
import 'package:bsb/ui/playlists/widgets/playlist_note_markdown_view.dart';
import 'package:flutter/services.dart';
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

class PlaylistNoteEditorPage extends StatefulWidget {
  final String? initialTitle;
  final String? initialText;
  final bool isEditing;

  const PlaylistNoteEditorPage({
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
    return Navigator.of(context).push<PlaylistNoteEditorResult>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (ctx) => PlaylistNoteEditorPage(
          initialTitle: initialTitle,
          initialText: initialText,
          isEditing: isEditing,
        ),
      ),
    );
  }

  @override
  State<PlaylistNoteEditorPage> createState() => _PlaylistNoteEditorPageState();
}

class _PlaylistNoteEditorPageState extends State<PlaylistNoteEditorPage> {
  late final TextEditingController _titleController;
  late final TextEditingController _textController;
  late final FocusNode _titleFocusNode;
  late final FocusNode _bodyFocusNode;
  bool _isPreviewing = false;

  bool get _isDirty =>
      _titleController.text.trim() != (widget.initialTitle ?? '').trim() ||
      _textController.text.trim() != (widget.initialText ?? '').trim();

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.initialTitle ?? '');
    _textController = TextEditingController(text: widget.initialText ?? '');
    _titleFocusNode = FocusNode();
    _bodyFocusNode = FocusNode();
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
    _titleFocusNode.dispose();
    _bodyFocusNode.dispose();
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
      Navigator.of(
        context,
      ).pop(const PlaylistNoteEditorResult(isDeleted: true));
    }
  }

  void _save() {
    final text = _textController.text.trim();
    if (text.isEmpty) return;
    final trimmedTitle = _titleController.text.trim();
    final title = trimmedTitle.isEmpty ? null : trimmedTitle;
    Navigator.of(
      context,
    ).pop(PlaylistNoteEditorResult(title: title, text: text));
  }

  void _togglePreview() {
    if (!_isPreviewing) {
      FocusScope.of(context).unfocus();
    }
    setState(() {
      _isPreviewing = !_isPreviewing;
    });
  }

  void _applyFormat(
    TextEditingValue Function(TextEditingValue value) transform,
  ) {
    if (_isPreviewing) return;
    if (!_bodyFocusNode.hasFocus) {
      _bodyFocusNode.requestFocus();
    }
    _textController.value = transform(_textController.value);
  }

  void _applyInlineShortcut(
    TextEditingValue Function(TextEditingValue value) transform,
  ) {
    if (_isPreviewing || !_bodyFocusNode.hasFocus) return;
    _textController.value = transform(_textController.value);
  }

  double _currentTextSize() {
    if (getIt.isRegistered<AppState>()) {
      return getIt<AppState>().textSizeNotifier.value;
    }
    return FontScale.defaultBaseSize;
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
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.close),
            tooltip: 'Close',
            onPressed: _handleCancel,
          ),
          title: Text(widget.isEditing ? 'Edit Note' : 'Add Note'),
          actions: [
            IconButton(
              icon: Icon(
                _isPreviewing ? Icons.edit_outlined : Icons.visibility_outlined,
              ),
              tooltip: _isPreviewing ? 'Edit' : 'Preview',
              onPressed: _togglePreview,
            ),
            if (widget.isEditing)
              IconButton(
                icon: const Icon(Icons.delete_outline),
                tooltip: 'Delete note',
                onPressed: _delete,
              ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton(
                onPressed: isBlank ? null : _save,
                child: const Text('Save'),
              ),
            ),
          ],
        ),
        body: CallbackShortcuts(
          bindings: <ShortcutActivator, VoidCallback>{
            const SingleActivator(LogicalKeyboardKey.keyB, control: true): () =>
                _applyInlineShortcut(MarkdownFormatHelper.toggleBold),
            const SingleActivator(LogicalKeyboardKey.keyB, meta: true): () =>
                _applyInlineShortcut(MarkdownFormatHelper.toggleBold),
            const SingleActivator(LogicalKeyboardKey.keyI, control: true): () =>
                _applyInlineShortcut(MarkdownFormatHelper.toggleItalic),
            const SingleActivator(LogicalKeyboardKey.keyI, meta: true): () =>
                _applyInlineShortcut(MarkdownFormatHelper.toggleItalic),
            const SingleActivator(
              LogicalKeyboardKey.keyX,
              control: true,
              shift: true,
            ): () =>
                _applyInlineShortcut(MarkdownFormatHelper.toggleStrikethrough),
            const SingleActivator(
              LogicalKeyboardKey.keyX,
              meta: true,
              shift: true,
            ): () =>
                _applyInlineShortcut(MarkdownFormatHelper.toggleStrikethrough),
            const SingleActivator(LogicalKeyboardKey.enter, control: true):
                () {
                  if (!isBlank) _save();
                },
            const SingleActivator(LogicalKeyboardKey.enter, meta: true): () {
              if (!isBlank) _save();
            },
          },
          child: _isPreviewing ? _buildPreviewBody() : _buildWriteBody(),
        ),
      ),
    );
  }

  Widget _buildWriteBody() {
    final theme = Theme.of(context);

    return Column(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _titleController,
                  focusNode: _titleFocusNode,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Title (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: TextField(
                    controller: _textController,
                    focusNode: _bodyFocusNode,
                    autofocus: true,
                    maxLines: null,
                    expands: true,
                    textAlignVertical: TextAlignVertical.top,
                    keyboardType: TextInputType.multiline,
                    textCapitalization: TextCapitalization.sentences,
                    inputFormatters: const [_MarkdownNewlineFormatter()],
                    decoration: const InputDecoration(
                      labelText: 'Note',
                      border: OutlineInputBorder(),
                      alignLabelWithHint: true,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerLow,
            border: Border(
              top: BorderSide(color: theme.colorScheme.outlineVariant),
            ),
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                children: [
                  _buildToolbarButton(
                    icon: Icons.format_bold,
                    tooltip: 'Bold',
                    onPressed: () =>
                        _applyFormat(MarkdownFormatHelper.toggleBold),
                  ),
                  _buildToolbarButton(
                    icon: Icons.format_italic,
                    tooltip: 'Italic',
                    onPressed: () =>
                        _applyFormat(MarkdownFormatHelper.toggleItalic),
                  ),
                  _buildToolbarButton(
                    icon: Icons.format_strikethrough,
                    tooltip: 'Strikethrough',
                    onPressed: () =>
                        _applyFormat(MarkdownFormatHelper.toggleStrikethrough),
                  ),
                  _buildToolbarButton(
                    icon: Icons.title,
                    tooltip: 'Heading',
                    onPressed: () =>
                        _applyFormat(MarkdownFormatHelper.cycleHeading),
                  ),
                  _buildToolbarButton(
                    icon: Icons.format_list_bulleted,
                    tooltip: 'Bulleted list',
                    onPressed: () =>
                        _applyFormat(MarkdownFormatHelper.toggleBulletedList),
                  ),
                  _buildToolbarButton(
                    icon: Icons.format_list_numbered,
                    tooltip: 'Numbered list',
                    onPressed: () =>
                        _applyFormat(MarkdownFormatHelper.toggleNumberedList),
                  ),
                  _buildToolbarButton(
                    icon: Icons.format_quote,
                    tooltip: 'Quote',
                    onPressed: () =>
                        _applyFormat(MarkdownFormatHelper.toggleBlockquote),
                  ),
                  _buildToolbarButton(
                    icon: Icons.horizontal_rule,
                    tooltip: 'Horizontal rule',
                    onPressed: () =>
                        _applyFormat(MarkdownFormatHelper.insertHorizontalRule),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildToolbarButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return IconButton(
      icon: Icon(icon),
      tooltip: tooltip,
      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      onPressed: onPressed,
    );
  }

  Widget _buildPreviewBody() {
    final theme = Theme.of(context);
    final rawText = _textController.text;
    if (rawText.trim().isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Nothing to preview yet',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    final trimmedTitle = _titleController.text.trim();
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: PlaylistNoteMarkdownView(
          title: trimmedTitle.isEmpty ? null : trimmedTitle,
          data: rawText,
          textSize: _currentTextSize(),
          selectable: true,
        ),
      ),
    );
  }
}

class _MarkdownNewlineFormatter extends TextInputFormatter {
  const _MarkdownNewlineFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    return MarkdownFormatHelper.handleNewlineContinuation(oldValue, newValue) ??
        newValue;
  }
}
