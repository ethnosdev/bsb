import 'package:material_ui/material_ui.dart';

/// Circular percentage progress indicator rendered inside the player's
/// play/pause button slot while downloading a chapter.
class AudioDownloadProgressIndicator extends StatelessWidget {
  final double? progress;
  final double indicatorSize;
  final double strokeWidth;
  final double fontSize;
  final Color color;
  final Color? backgroundColor;

  const AudioDownloadProgressIndicator({
    super.key,
    required this.progress,
    required this.indicatorSize,
    required this.strokeWidth,
    required this.fontSize,
    required this.color,
    this.backgroundColor,
  });

  @override
  Widget build(BuildContext context) {
    final clamped = progress?.clamp(0.0, 1.0);
    return Semantics(
      label: 'Downloading audio',
      value: clamped != null ? '${(clamped * 100).round()}%' : 'In progress',
      excludeSemantics: true,
      child: SizedBox(
        width: indicatorSize,
        height: indicatorSize,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: CircularProgressIndicator(
                value: clamped,
                strokeWidth: strokeWidth,
                color: color,
                backgroundColor:
                    backgroundColor ?? color.withValues(alpha: 0.2),
              ),
            ),
            if (clamped != null)
              Text(
                '${(clamped * 100).round()}%',
                style: TextStyle(
                  fontSize: fontSize,
                  fontWeight: FontWeight.w600,
                  color: color,
                  height: 1.0,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
