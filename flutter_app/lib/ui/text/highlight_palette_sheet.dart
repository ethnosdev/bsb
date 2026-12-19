import 'package:bsb/infrastructure/annotation_models.dart';
import 'package:material_ui/material_ui.dart';

class HighlightPaletteSheet extends StatelessWidget {
  final ValueChanged<HighlightColor> onColorSelected;
  final VoidCallback onClear;

  const HighlightPaletteSheet({
    super.key,
    required this.onColorSelected,
    required this.onClear,
  });

  static Future<void> show({
    required BuildContext context,
    required ValueChanged<HighlightColor> onColorSelected,
    required VoidCallback onClear,
  }) {
    return showModalBottomSheet(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (context) => HighlightPaletteSheet(
        onColorSelected: onColorSelected,
        onClear: onClear,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: theme.colorScheme.onSurfaceVariant.withValues(
                  alpha: 0.4,
                ),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                ...HighlightColor.values.map((color) {
                  final colorLabel =
                      '${color.name[0].toUpperCase()}${color.name.substring(1)}';
                  return _ColorButton(
                    color: color.previewColor,
                    label: 'Highlight $colorLabel',
                    onTap: () {
                      Navigator.of(context).pop();
                      onColorSelected(color);
                    },
                  );
                }),
                // Clear button
                Semantics(
                  button: true,
                  label: 'Remove highlight',
                  excludeSemantics: true,
                  child: Tooltip(
                    message: 'Remove highlight',
                    child: InkWell(
                      onTap: () {
                        Navigator.of(context).pop();
                        onClear();
                      },
                      borderRadius: BorderRadius.circular(24),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        child: Center(
                          child: Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: theme.colorScheme.outlineVariant,
                                width: 1.5,
                              ),
                            ),
                            child: Icon(
                              Icons.format_color_reset,
                              color: theme.colorScheme.onSurfaceVariant,
                              size: 20,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ColorButton extends StatelessWidget {
  final Color color;
  final String label;
  final VoidCallback onTap;

  const _ColorButton({
    required this.color,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Tooltip(
        message: label,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            child: Center(
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.15),
                      blurRadius: 4,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
