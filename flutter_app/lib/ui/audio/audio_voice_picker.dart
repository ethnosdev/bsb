import 'dart:async';

import 'package:bsb/infrastructure/audio/audio_models.dart';
import 'package:bsb/infrastructure/audio/audio_playback_manager.dart';
import 'package:bsb/infrastructure/audio/audio_voice_preview_player.dart';
import 'package:material_ui/material_ui.dart';

AudioVoicePreviewPlayer _createPreviewPlayer(AudioPlaybackManager? manager) {
  return AudioVoicePreviewPlayer(
    onBeforePlay: manager == null
        ? null
        : () async {
            if (manager.audioHandler.player.playing ||
                manager.audioHandler.isInVersePause) {
              await manager.pause();
            }
          },
  );
}

/// Shows the combined first-play **"Choose Audio Voice"** dialog with
/// instant offline preview buttons for each voice and an offline download note.
///
/// Returns the chosen [AudioVoice], or `null` if cancelled.
Future<AudioVoice?> showFirstPlayVoiceDialog(
  BuildContext context, {
  AudioPlaybackManager? manager,
  AudioVoicePreviewPlayer? previewPlayer,
}) async {
  final ownsPlayer = previewPlayer == null;
  final player = previewPlayer ?? _createPreviewPlayer(manager);
  var ownershipTransferred = false;
  try {
    return await showDialog<AudioVoice>(
      context: context,
      barrierDismissible: false,
      builder: (_) {
        ownershipTransferred = true;
        return _FirstPlayVoiceDialog(
          previewPlayer: player,
          ownsPlayer: ownsPlayer,
        );
      },
    );
  } finally {
    await player.stop();
    if (ownsPlayer && !ownershipTransferred) {
      await player.dispose();
    }
  }
}

/// Shows a modal bottom sheet for switching between voices with preview buttons.
Future<void> showVoicePickerSheet(
  BuildContext context, {
  required AudioVoice? currentVoice,
  required FutureOr<void> Function(AudioVoice voice, bool shouldAutoPlay)
  onSelected,
  AudioPlaybackManager? manager,
  AudioVoicePreviewPlayer? previewPlayer,
}) async {
  final ownsPlayer = previewPlayer == null;
  final player = previewPlayer ?? _createPreviewPlayer(manager);
  final wasPlayingBeforeSheet =
      manager != null &&
      (manager.audioHandler.player.playing ||
          manager.audioHandler.isInVersePause ||
          (manager.audioHandler.isDownloadingChapter &&
              manager.audioHandler.pendingAutoPlay));
  var ownershipTransferred = false;
  try {
    final chosen = await showModalBottomSheet<AudioVoice>(
      context: context,
      builder: (_) {
        ownershipTransferred = true;
        return _VoicePickerSheet(
          currentVoice: currentVoice,
          previewPlayer: player,
          ownsPlayer: ownsPlayer,
        );
      },
    );
    if (chosen != null) {
      await player.stop();
      await onSelected(chosen, wasPlayingBeforeSheet);
    }
  } finally {
    await player.stop();
    if (ownsPlayer && !ownershipTransferred) {
      await player.dispose();
    }
  }
}

class _FirstPlayVoiceDialog extends StatefulWidget {
  final AudioVoicePreviewPlayer previewPlayer;
  final bool ownsPlayer;

  const _FirstPlayVoiceDialog({
    required this.previewPlayer,
    required this.ownsPlayer,
  });

  @override
  State<_FirstPlayVoiceDialog> createState() => _FirstPlayVoiceDialogState();
}

class _FirstPlayVoiceDialogState extends State<_FirstPlayVoiceDialog> {
  AudioVoice? _selectedVoice;

  @override
  void dispose() {
    if (widget.ownsPlayer) {
      // Defer disposal until after Flutter finishes unmounting descendant
      // ValueListenableBuilders so their removeListener() calls succeed.
      scheduleMicrotask(() => unawaited(widget.previewPlayer.dispose()));
    } else {
      unawaited(widget.previewPlayer.stop());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return AlertDialog(
      title: const Text('Choose Audio Voice'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ValueListenableBuilder<AudioVoice?>(
            valueListenable: widget.previewPlayer.playingVoiceNotifier,
            builder: (context, playingVoice, _) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: AudioVoice.values.map((voice) {
                  final isSelected = _selectedVoice == voice;
                  final isPreviewing = playingVoice == voice;
                  return Semantics(
                    inMutuallyExclusiveGroup: true,
                    selected: isSelected,
                    child: ListTile(
                      key: ValueKey('voice_option_${voice.id}'),
                      selected: isSelected,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        isSelected
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked,
                        color: isSelected
                            ? colorScheme.primary
                            : colorScheme.onSurfaceVariant,
                      ),
                      title: Text(voice.label),
                      trailing: IconButton(
                        key: ValueKey('voice_preview_${voice.id}'),
                        icon: Icon(
                          isPreviewing
                              ? Icons.stop_circle_outlined
                              : Icons.volume_up_outlined,
                        ),
                        tooltip: isPreviewing
                            ? 'Stop ${voice.label} preview'
                            : 'Preview ${voice.label} voice',
                        color: isPreviewing ? colorScheme.primary : null,
                        onPressed: () => unawaited(
                          widget.previewPlayer.togglePreview(voice),
                        ),
                      ),
                      onTap: () {
                        setState(() {
                          _selectedVoice = voice;
                        });
                      },
                    ),
                  );
                }).toList(),
              );
            },
          ),
          const SizedBox(height: 12),
          Text(
            'Audio chapters are downloaded to your device for offline listening. '
            'You can change voices or manage downloads anytime in Settings.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          key: const ValueKey('voice_cancel_button'),
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Cancel'),
        ),
        TextButton(
          key: const ValueKey('voice_confirm_button'),
          onPressed: _selectedVoice != null
              ? () => Navigator.of(context).pop(_selectedVoice)
              : null,
          child: const Text('Download & Play'),
        ),
      ],
    );
  }
}

class _VoicePickerSheet extends StatefulWidget {
  final AudioVoice? currentVoice;
  final AudioVoicePreviewPlayer previewPlayer;
  final bool ownsPlayer;

  const _VoicePickerSheet({
    required this.currentVoice,
    required this.previewPlayer,
    required this.ownsPlayer,
  });

  @override
  State<_VoicePickerSheet> createState() => _VoicePickerSheetState();
}

class _VoicePickerSheetState extends State<_VoicePickerSheet> {
  @override
  void dispose() {
    if (widget.ownsPlayer) {
      // Defer disposal until after Flutter finishes unmounting descendant
      // ValueListenableBuilders so their removeListener() calls succeed.
      scheduleMicrotask(() => unawaited(widget.previewPlayer.dispose()));
    } else {
      unawaited(widget.previewPlayer.stop());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Audio Voice',
                style: theme.textTheme.titleMedium,
              ),
            ),
          ),
          ValueListenableBuilder<AudioVoice?>(
            valueListenable: widget.previewPlayer.playingVoiceNotifier,
            builder: (context, playingVoice, _) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: AudioVoice.values.map((voice) {
                  final isSelected = widget.currentVoice == voice;
                  final isPreviewing = playingVoice == voice;
                  return Semantics(
                    inMutuallyExclusiveGroup: true,
                    selected: isSelected,
                    child: ListTile(
                      key: ValueKey('voice_option_${voice.id}'),
                      selected: isSelected,
                      leading: Icon(
                        isSelected
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked,
                        color: isSelected
                            ? colorScheme.primary
                            : colorScheme.onSurfaceVariant,
                      ),
                      title: Text(voice.label),
                      trailing: IconButton(
                        key: ValueKey('voice_preview_${voice.id}'),
                        icon: Icon(
                          isPreviewing
                              ? Icons.stop_circle_outlined
                              : Icons.volume_up_outlined,
                        ),
                        tooltip: isPreviewing
                            ? 'Stop ${voice.label} preview'
                            : 'Preview ${voice.label} voice',
                        color: isPreviewing ? colorScheme.primary : null,
                        onPressed: () => unawaited(
                          widget.previewPlayer.togglePreview(voice),
                        ),
                      ),
                      onTap: () => Navigator.of(context).pop(voice),
                    ),
                  );
                }).toList(),
              );
            },
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}
