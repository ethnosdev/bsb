import 'package:audio_service/audio_service.dart';
import 'package:audio_video_progress_bar/audio_video_progress_bar.dart';
import 'package:bsb/infrastructure/audio/audio_models.dart';
import 'package:bsb/infrastructure/audio/audio_playback_manager.dart';
import 'package:bsb/ui/audio/audio_download_progress_indicator.dart';
import 'package:material_ui/material_ui.dart';

class AudioPlayerBottomBar extends StatelessWidget {
  final AudioPlaybackManager manager;
  final VoidCallback? onOpenExpandedSheet;

  const AudioPlayerBottomBar({
    super.key,
    required this.manager,
    this.onOpenExpandedSheet,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Material(
      elevation: 6,
      color: colorScheme.surfaceContainerHigh,
      shape: Border(
        top: BorderSide(
          color: colorScheme.outlineVariant.withValues(alpha: 0.4),
          width: 1,
        ),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Slim progress bar along the top edge of the mini player
            StreamBuilder<PositionData>(
              stream: manager.positionDataStream,
              builder: (context, snapshot) {
                final data =
                    snapshot.data ??
                    const PositionData(
                      Duration.zero,
                      Duration.zero,
                      Duration.zero,
                    );

                return ExcludeSemantics(
                  child: IgnorePointer(
                    child: SizedBox(
                      height: 3,
                      child: ProgressBar(
                        progress: data.position,
                        buffered: data.bufferedPosition,
                        total: data.duration,
                        onSeek: null,
                        timeLabelLocation: TimeLabelLocation.none,
                        barHeight: 3.0,
                        thumbRadius: 0.0,
                        progressBarColor: colorScheme.primary,
                        baseBarColor: colorScheme.onSurface.withValues(
                          alpha: 0.1,
                        ),
                        bufferedBarColor: colorScheme.onSurface.withValues(
                          alpha: 0.2,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),

            // Mini Player Body
            Padding(
              padding: const EdgeInsets.only(
                left: 14.0,
                right: 6.0,
                top: 4.0,
                bottom: 4.0,
              ),
              child: StreamBuilder<MediaItem?>(
                stream: manager.mediaItemStream,
                builder: (context, mediaSnapshot) {
                  final mediaItem = mediaSnapshot.data;

                  return Row(
                    children: [
                      // Tappable title and subtitle that opens the expanded sheet
                      Expanded(
                        child: Semantics(
                          button: true,
                          hint: 'Expand audio player',
                          child: InkWell(
                            onTap: onOpenExpandedSheet,
                            borderRadius: BorderRadius.circular(8),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: 6.0,
                                horizontal: 2.0,
                              ),
                              child: Row(
                                children: [
                                  Flexible(
                                    child: ValueListenableBuilder<int?>(
                                      valueListenable:
                                          manager.currentVerseNotifier,
                                      builder: (context, verse, _) {
                                        return ValueListenableBuilder<
                                          VersePauseState
                                        >(
                                          valueListenable:
                                              manager.versePauseStateNotifier,
                                          builder: (context, pauseState, _) {
                                            final title = manager
                                                .formatDisplayTitle(
                                                  mediaItem,
                                                  verse,
                                                );
                                            final displayTitle =
                                                pauseState.isPaused
                                                ? '$title (${pauseState.remainingSeconds}s)'
                                                : title;
                                            return Text(
                                              displayTitle,
                                              style: theme.textTheme.titleSmall
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.bold,
                                                  ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            );
                                          },
                                        );
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Icon(
                                    Icons.keyboard_arrow_up,
                                    size: 16,
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),

                      // Previous Verse, Play/Pause, Next Verse
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ValueListenableBuilder<bool>(
                            valueListenable: manager.hasPreviousVerseNotifier,
                            builder: (context, hasPrevVerse, _) {
                              return IconButton(
                                icon: const Icon(Icons.fast_rewind),
                                tooltip: 'Previous Verse',
                                iconSize: 22,
                                visualDensity: VisualDensity.compact,
                                onPressed: hasPrevVerse
                                    ? manager.skipToPreviousVerse
                                    : null,
                              );
                            },
                          ),

                          // Play / Pause / Buffering / Downloading
                          SizedBox(
                            width: 40,
                            height: 40,
                            child: ValueListenableBuilder<
                              ChapterDownloadProgress?
                            >(
                              valueListenable: manager.downloadProgressNotifier,
                              builder: (context, downloadProgress, _) {
                                if (downloadProgress != null) {
                                  return Center(
                                    child: AudioDownloadProgressIndicator(
                                      progress: downloadProgress.progress,
                                      indicatorSize: 30,
                                      strokeWidth: 2.5,
                                      fontSize: 9,
                                      color: colorScheme.primary,
                                    ),
                                  );
                                }

                                return StreamBuilder<PlaybackState>(
                                  stream: manager.playbackStateStream,
                                  builder: (context, stateSnapshot) {
                                    final state = stateSnapshot.data;
                                    final playing = state?.playing ?? false;
                                    final processingState =
                                        state?.processingState ??
                                        AudioProcessingState.idle;

                                    if (processingState ==
                                            AudioProcessingState.loading ||
                                        processingState ==
                                            AudioProcessingState.buffering) {
                                      return const Center(
                                        child: SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        ),
                                      );
                                    }

                                    return IconButton(
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints.tightFor(
                                        width: 40,
                                        height: 40,
                                      ),
                                      style: IconButton.styleFrom(
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      icon: Icon(
                                        playing
                                            ? Icons.pause
                                            : Icons.play_arrow,
                                      ),
                                      tooltip: playing ? 'Pause' : 'Play',
                                      iconSize: 26,
                                      visualDensity: VisualDensity.compact,
                                      onPressed: playing
                                          ? manager.pause
                                          : manager.play,
                                    );
                                  },
                                );
                              },
                            ),
                          ),

                          ValueListenableBuilder<bool>(
                            valueListenable: manager.hasNextVerseNotifier,
                            builder: (context, hasNextVerse, _) {
                              return IconButton(
                                icon: const Icon(Icons.fast_forward),
                                tooltip: 'Next Verse',
                                iconSize: 22,
                                visualDensity: VisualDensity.compact,
                                onPressed: hasNextVerse
                                    ? manager.skipToNextVerse
                                    : null,
                              );
                            },
                          ),
                        ],
                      ),

                      // Close Button
                      IconButton(
                        icon: const Icon(Icons.close),
                        tooltip: 'Close Player',
                        iconSize: 20,
                        visualDensity: VisualDensity.compact,
                        onPressed: manager.closePlayer,
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
