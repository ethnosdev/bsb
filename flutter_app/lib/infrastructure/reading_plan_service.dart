import 'package:bsb/infrastructure/annotation_database.dart';
import 'package:bsb/infrastructure/reading_plan_generator.dart';
import 'package:bsb/infrastructure/reading_plan_models.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:flutter/foundation.dart';

class ReadingPlanService {
  final AnnotationDatabaseHelper _dbHelper;
  final ValueNotifier<UserPlanProgress?> activeProgressNotifier =
      ValueNotifier<UserPlanProgress?>(null);

  final Map<String, ReadingPlan> _cachedPlans = {};

  ReadingPlanService({AnnotationDatabaseHelper? dbHelper})
    : _dbHelper = dbHelper ?? getIt<AnnotationDatabaseHelper>();

  static const Map<String, ({PlanTrack track, PlanPace pace})> _legacyPlanMap =
      {
        'through_the_bible_finish_in_year_seq': (
          track: PlanTrack.throughTheBible,
          pace: PlanPace.finishInYear,
        ),
        'through_the_bible_finish_in_year_ot_nt': (
          track: PlanTrack.throughTheBible,
          pace: PlanPace.finishInYear,
        ),
        'chronological_finish_in_year_seq': (
          track: PlanTrack.chronological,
          pace: PlanPace.finishInYear,
        ),
      };

  /// Maps legacy [planId] values to their current canonical plan ID, or returns
  /// [planId] unchanged if already canonical or unrecognized.
  static String canonicalizePlanId(String planId) {
    final legacy = _legacyPlanMap[planId];
    if (legacy != null) {
      return ReadingPlan.makePlanId(legacy.track, legacy.pace);
    }
    return planId;
  }

  /// Resolves a [ReadingPlan] for [planId] (handling legacy IDs).
  static ReadingPlan? resolvePlanDefinition(String planId) {
    final canonicalId = canonicalizePlanId(planId);
    for (final plan in ReadingPlanGenerator.allPlans()) {
      if (plan.id == canonicalId) return plan;
    }
    return null;
  }

  /// Reconciles [progress] against its canonical [ReadingPlan]:
  /// - Migrates legacy `planId`/`trackId`/`paceId`/`totalDays`.
  /// - Clamps `completedDays` to `1..totalDays`.
  /// - Marks any day whose readings are all in `completedReadingIds` as complete.
  static UserPlanProgress normalizeProgress(UserPlanProgress progress) {
    final plan = resolvePlanDefinition(progress.planId);
    if (plan == null) {
      final clamped = progress.totalDays > 0
          ? progress.completedDays
                .where((d) => d >= 1 && d <= progress.totalDays)
                .toSet()
          : <int>{};
      return progress.copyWith(completedDays: clamped);
    }

    final reconciledDays = progress.completedDays
        .where((d) => d >= 1 && d <= plan.totalDays)
        .toSet();
    for (final day in plan.days) {
      if (day.readings.isNotEmpty &&
          day.readings.every(
            (r) => progress.completedReadingIds.contains(
              '${day.dayNumber}_${r.id}',
            ),
          )) {
        reconciledDays.add(day.dayNumber);
      }
    }

    return progress.copyWith(
      planId: plan.id,
      trackId: plan.track.id,
      paceId: plan.pace.id,
      totalDays: plan.totalDays,
      completedDays: reconciledDays,
    );
  }

  static DateTime? _latestDate(DateTime? a, DateTime? b) {
    if (a == null) return b;
    if (b == null) return a;
    return b.isAfter(a) ? b : a;
  }

  Future<void> init() async {
    try {
      await _migrateLegacyPlansIfNeeded();
      final active = await _dbHelper.getActivePlanProgress();
      activeProgressNotifier.value = active != null
          ? normalizeProgress(active)
          : null;
    } catch (e, stack) {
      debugPrint('ReadingPlanService.init failed: $e\n$stack');
      activeProgressNotifier.value = null;
    }
  }

  Future<void> _migrateLegacyPlansIfNeeded() async {
    final all = await _dbHelper.getAllPlanProgress();
    final legacyRows = all
        .where((p) => canonicalizePlanId(p.planId) != p.planId)
        .toList();
    if (legacyRows.isEmpty) return;

    final byId = <String, UserPlanProgress>{
      for (final p in all) p.planId: p,
    };

    for (final legacy in legacyRows) {
      final normalized = normalizeProgress(legacy);
      final existingCanonical = byId[normalized.planId];
      final UserPlanProgress merged;
      if (existingCanonical != null) {
        final combined = existingCanonical.copyWith(
          completedDays: {
            ...existingCanonical.completedDays,
            ...normalized.completedDays,
          },
          completedReadingIds: {
            ...existingCanonical.completedReadingIds,
            ...normalized.completedReadingIds,
          },
          startedAt: legacy.startedAt.isBefore(existingCanonical.startedAt)
              ? legacy.startedAt
              : existingCanonical.startedAt,
          lastReadAt: _latestDate(
            existingCanonical.lastReadAt,
            normalized.lastReadAt,
          ),
          isActive: existingCanonical.isActive || normalized.isActive,
        );
        merged = normalizeProgress(combined);
      } else {
        merged = normalized;
      }
      await _dbHelper.savePlanProgress(merged);
      await _dbHelper.deletePlanProgress(legacy.planId);
      byId[merged.planId] = merged;
      if (merged.isActive) {
        await _dbHelper.setActivePlan(merged.planId);
      }
    }
  }

  ReadingPlan getPlan(PlanTrack track, PlanPace pace) {
    final planId = ReadingPlan.makePlanId(track, pace);
    if (_cachedPlans.containsKey(planId)) {
      return _cachedPlans[planId]!;
    }
    final plan = ReadingPlanGenerator.generatePlan(track, pace);
    _cachedPlans[planId] = plan;
    return plan;
  }

  ReadingPlan? getPlanById(String planId) {
    final canonicalId = canonicalizePlanId(planId);
    if (_cachedPlans.containsKey(canonicalId)) {
      return _cachedPlans[canonicalId];
    }
    for (final plan in ReadingPlanGenerator.allPlans()) {
      _cachedPlans[plan.id] = plan;
      if (plan.id == canonicalId) {
        return plan;
      }
    }
    return null;
  }

  ReadingPlan? getActivePlan() {
    final progress = activeProgressNotifier.value;
    if (progress == null) return null;
    return getPlanById(progress.planId);
  }

  Future<List<UserPlanProgress>> getAllProgress() async {
    return await _dbHelper.getAllPlanProgress();
  }

  Future<UserPlanProgress?> getProgress(String planId) async {
    return await _dbHelper.getPlanProgress(planId);
  }

  Future<void> startOrResumePlan(PlanTrack track, PlanPace pace) async {
    final plan = getPlan(track, pace);
    final existing = await _dbHelper.getPlanProgress(plan.id);

    UserPlanProgress progress;
    if (existing != null) {
      progress = existing.copyWith(isActive: true);
    } else {
      progress = UserPlanProgress(
        planId: plan.id,
        trackId: track.id,
        paceId: pace.id,
        totalDays: plan.totalDays,
        startedAt: DateTime.now(),
        isActive: true,
      );
    }

    await _dbHelper.savePlanProgress(progress);
    await _dbHelper.setActivePlan(plan.id);
    activeProgressNotifier.value = progress;
  }

  Future<void> switchActivePlan(String planId) async {
    final target = await _dbHelper.getPlanProgress(planId);
    if (target != null) {
      await _dbHelper.setActivePlan(planId);
      activeProgressNotifier.value = target.copyWith(isActive: true);
    }
  }

  Future<void> toggleReadingComplete(int dayNumber, PlanReading reading) async {
    final current = activeProgressNotifier.value;
    if (current == null || dayNumber < 1) return;

    final readingKey = '${dayNumber}_${reading.id}';
    final updatedReadings = Set<String>.from(current.completedReadingIds);
    final updatedDays = Set<int>.from(current.completedDays);

    if (updatedReadings.contains(readingKey)) {
      updatedReadings.remove(readingKey);
      updatedDays.remove(dayNumber);
    } else {
      updatedReadings.add(readingKey);
      final activePlan = getActivePlan();
      if (activePlan != null &&
          dayNumber >= 1 &&
          dayNumber <= activePlan.days.length) {
        final planDay = activePlan.days[dayNumber - 1];
        final allDone = planDay.readings.every(
          (r) => updatedReadings.contains('${dayNumber}_${r.id}'),
        );
        if (allDone) {
          updatedDays.add(dayNumber);
        }
      }
    }

    final updated = current.copyWith(
      completedDays: updatedDays,
      completedReadingIds: updatedReadings,
      lastReadAt: DateTime.now(),
    );

    await _dbHelper.savePlanProgress(updated);
    activeProgressNotifier.value = updated;
  }

  Future<void> toggleDayComplete(int dayNumber) async {
    final current = activeProgressNotifier.value;
    if (current == null) return;

    final activePlan = getActivePlan();
    if (activePlan == null ||
        dayNumber < 1 ||
        dayNumber > activePlan.days.length) {
      return;
    }

    final planDay = activePlan.days[dayNumber - 1];
    final updatedReadings = Set<String>.from(current.completedReadingIds);
    final updatedDays = Set<int>.from(current.completedDays);

    final isCurrentlyDone = updatedDays.contains(dayNumber);

    if (isCurrentlyDone) {
      updatedDays.remove(dayNumber);
      for (final r in planDay.readings) {
        updatedReadings.remove('${dayNumber}_${r.id}');
      }
    } else {
      updatedDays.add(dayNumber);
      for (final r in planDay.readings) {
        updatedReadings.add('${dayNumber}_${r.id}');
      }
    }

    final updated = current.copyWith(
      completedDays: updatedDays,
      completedReadingIds: updatedReadings,
      lastReadAt: DateTime.now(),
    );

    await _dbHelper.savePlanProgress(updated);
    activeProgressNotifier.value = updated;
  }

  Future<void> resetPlan(String planId) async {
    final canonicalId = canonicalizePlanId(planId);
    final existing =
        await _dbHelper.getPlanProgress(canonicalId) ??
        await _dbHelper.getPlanProgress(planId);
    final plan = getPlanById(canonicalId);
    if (existing == null && plan == null) return;

    final wasActive =
        existing?.isActive == true ||
        activeProgressNotifier.value?.planId == planId ||
        activeProgressNotifier.value?.planId == canonicalId;

    final resetProgress = UserPlanProgress(
      planId: plan?.id ?? canonicalId,
      trackId: plan?.track.id ?? existing!.trackId,
      paceId: plan?.pace.id ?? existing!.paceId,
      totalDays: plan?.totalDays ?? existing!.totalDays,
      startedAt: DateTime.now(),
      lastReadAt: null,
      completedDays: const {},
      completedReadingIds: const {},
      isActive: wasActive,
    );

    if (planId != resetProgress.planId) {
      await _dbHelper.deletePlanProgress(planId);
    }
    await _dbHelper.savePlanProgress(resetProgress);
    if (wasActive) {
      await _dbHelper.setActivePlan(resetProgress.planId);
      activeProgressNotifier.value = resetProgress;
    }
  }
}
