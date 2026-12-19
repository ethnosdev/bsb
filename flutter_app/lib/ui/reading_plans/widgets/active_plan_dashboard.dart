import 'package:bsb/infrastructure/reading_plan_models.dart';
import 'package:bsb/ui/reading_plans/widgets/plan_day_tile.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

class ActivePlanDashboard extends StatefulWidget {
  final ReadingPlan plan;
  final UserPlanProgress progress;
  final VoidCallback onBrowsePlans;

  const ActivePlanDashboard({
    super.key,
    required this.plan,
    required this.progress,
    required this.onBrowsePlans,
  });

  @override
  State<ActivePlanDashboard> createState() => _ActivePlanDashboardState();
}

class _ActivePlanDashboardState extends State<ActivePlanDashboard> {
  final ItemScrollController _itemScrollController = ItemScrollController();

  void _jumpToCurrentDay() {
    final nextDayNum = widget.progress.nextUncompletedDayNumber;
    if (nextDayNum <= 0 || nextDayNum > widget.plan.days.length) return;

    // index 0: Summary header card, index 1: Next Up card / All Days header
    final targetIndex = nextDayNum + 1;
    if (_itemScrollController.isAttached) {
      _itemScrollController.scrollTo(
        index: targetIndex,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOutCubic,
        alignment: 0.0,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isFinished = widget.progress.isPlanFinished;
    final nextDayNum = widget.progress.nextUncompletedDayNumber;
    final nextDay = (nextDayNum > 0 && nextDayNum <= widget.plan.days.length)
        ? widget.plan.days[nextDayNum - 1]
        : null;

    final completedCount = widget.progress.completedDays.length;
    final remainingCount = (widget.progress.totalDays - completedCount).clamp(
      0,
      widget.progress.totalDays,
    );

    return SafeArea(
      top: false,
      child: ScrollablePositionedList.builder(
        itemScrollController: _itemScrollController,
        padding: const EdgeInsets.only(top: 12, bottom: 32),
        itemCount:
            widget.plan.days.length +
            2, // header card + next up card + all days
        itemBuilder: (context, index) {
          if (index == 0) {
            // Header summary card
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Card(
                elevation: 0,
                color: theme.colorScheme.surfaceContainerHighest,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.plan.track.title,
                                  style: theme.textTheme.titleLarge?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            icon: const Icon(Icons.swap_horiz, size: 18),
                            label: const Text('Switch'),
                            onPressed: widget.onBrowsePlans,
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: LinearProgressIndicator(
                          value: widget.progress.progressPercentage,
                          minHeight: 10,
                          backgroundColor:
                              theme.colorScheme.surfaceContainerLowest,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: Text(
                              '$completedCount of ${widget.progress.totalDays} days completed',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w500,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${(widget.progress.progressPercentage * 100).toStringAsFixed(1)}%',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        isFinished
                            ? 'Plan Completed!'
                            : remainingCount == 1
                            ? '1 day remaining'
                            : '$remainingCount days remaining',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.textTheme.bodySmall?.color?.withValues(
                            alpha: 0.6,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }

          if (index == 1) {
            // Next up / completion card
            if (isFinished) {
              return Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Card(
                      color: theme.colorScheme.primaryContainer.withValues(
                        alpha: 0.3,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          children: [
                            Icon(
                              Icons.celebration_outlined,
                              size: 48,
                              color: theme.colorScheme.primary,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Congratulations!',
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'You have completed the entire reading plan.',
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodyMedium,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text(
                        'All Days',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }

            if (nextDay == null) return const SizedBox.shrink();

            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Next Up',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 12),
                  PlanDayTile(
                    day: nextDay,
                    progress: widget.progress,
                    plan: widget.plan,
                    isHighlighted: true,
                    isNextUpCard: true,
                  ),
                  const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'All Days',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: _jumpToCurrentDay,
                          icon: const Icon(Icons.my_location, size: 16),
                          label: const Text('Jump to current'),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }

          // Days list (index >= 2)
          final dayIndex = index - 2;
          final day = widget.plan.days[dayIndex];
          final isNextUp = day.dayNumber == nextDayNum && !isFinished;

          return PlanDayTile(
            key: ValueKey('day_${day.dayNumber}'),
            day: day,
            progress: widget.progress,
            plan: widget.plan,
            isHighlighted: isNextUp,
          );
        },
      ),
    );
  }
}
