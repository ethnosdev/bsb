import 'package:bsb/infrastructure/reading_plan_models.dart';
import 'package:bsb/infrastructure/reading_plan_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'annotation_service_test.dart';

class _ThrowingPlanDbHelper extends FakeAnnotationDbHelper {
  @override
  Future<UserPlanProgress?> getActivePlanProgress() async {
    throw StateError('corrupt reading plan row');
  }
}

void main() {
  group('ReadingPlanService', () {
    late FakeAnnotationDbHelper fakeDb;
    late ReadingPlanService service;

    setUp(() {
      fakeDb = FakeAnnotationDbHelper();
      service = ReadingPlanService(dbHelper: fakeDb);
    });

    test(
      'init sets activeProgressNotifier to null when no active plan',
      () async {
        await service.init();
        expect(service.activeProgressNotifier.value, isNull);
        expect(service.getActivePlan(), isNull);
      },
    );

    test('startOrResumePlan creates new progress and activates it', () async {
      await service.startOrResumePlan(
        PlanTrack.throughTheBible,
        PlanPace.finishInYear,
      );

      final active = service.activeProgressNotifier.value;
      expect(active, isNotNull);
      expect(active!.planId, 'through_the_bible_finish_in_year');
      expect(active.totalDays, 365);
      expect(active.isActive, isTrue);
      expect(active.completedDays, isEmpty);
      expect(active.completedReadingIds, isEmpty);

      final plan = service.getActivePlan();
      expect(plan, isNotNull);
      expect(plan!.days.length, 365);

      // Verify in DB
      final dbProgress = await fakeDb.getActivePlanProgress();
      expect(dbProgress, isNotNull);
      expect(dbProgress!.planId, active.planId);
    });

    test(
      'switchActivePlan switches active plan between existing progress records',
      () async {
        // Start Plan A (Through the Bible)
        await service.startOrResumePlan(
          PlanTrack.throughTheBible,
          PlanPace.finishInYear,
        );
        // Toggle day 1 in Plan A
        await service.toggleDayComplete(1);

        // Start Plan B (New Testament)
        await service.startOrResumePlan(
          PlanTrack.newTestament,
          PlanPace.finishIn90Days,
        );
        expect(
          service.activeProgressNotifier.value!.planId,
          'new_testament_finish_in_90_days',
        );
        expect(service.activeProgressNotifier.value!.completedDays, isEmpty);

        // Switch back to Plan A
        await service.switchActivePlan('through_the_bible_finish_in_year');
        expect(
          service.activeProgressNotifier.value!.planId,
          'through_the_bible_finish_in_year',
        );
        expect(
          service.activeProgressNotifier.value!.completedDays,
          contains(1),
        );

        // Check DB persistence
        final all = await fakeDb.getAllPlanProgress();
        expect(all.length, 2);
      },
    );

    test('toggleReadingComplete and toggleDayComplete correctly track sub-day and full-day', () async {
      // Start Through the Bible Finish in a Year (interleaves OT + NT)
      await service.startOrResumePlan(
        PlanTrack.throughTheBible,
        PlanPace.finishInYear,
      );
      final plan = service.getActivePlan()!;
      final day1 = plan.days[0];
      expect(day1.readings.length, greaterThanOrEqualTo(2));

      final firstReading = day1.readings[0];
      final secondReading = day1.readings[1];

      // Mark first reading complete
      await service.toggleReadingComplete(1, firstReading);
      var progress = service.activeProgressNotifier.value!;
      expect(progress.isReadingCompleted(1, firstReading), isTrue);
      expect(progress.isReadingCompleted(1, secondReading), isFalse);
      expect(progress.completedDays.contains(1), isFalse);

      // Mark all remaining readings in day 1 complete
      for (int i = 1; i < day1.readings.length; i++) {
        await service.toggleReadingComplete(1, day1.readings[i]);
      }
      progress = service.activeProgressNotifier.value!;
      for (final r in day1.readings) {
        expect(progress.isReadingCompleted(1, r), isTrue);
      }
      expect(progress.completedDays.contains(1), isTrue);

      // Unmark first reading
      await service.toggleReadingComplete(1, firstReading);
      progress = service.activeProgressNotifier.value!;
      expect(progress.isReadingCompleted(1, firstReading), isFalse);
      expect(progress.completedDays.contains(1), isFalse);

      // Toggle entire day on
      await service.toggleDayComplete(1);
      progress = service.activeProgressNotifier.value!;
      expect(progress.completedDays.contains(1), isTrue);
      expect(progress.isReadingCompleted(1, firstReading), isTrue);
      expect(progress.isReadingCompleted(1, secondReading), isTrue);

      // Toggle entire day off
      await service.toggleDayComplete(1);
      progress = service.activeProgressNotifier.value!;
      expect(progress.completedDays.contains(1), isFalse);
      expect(progress.isReadingCompleted(1, firstReading), isFalse);
      expect(progress.isReadingCompleted(1, secondReading), isFalse);
    });

    test(
      'resetPlan clears progress in place and keeps the plan active',
      () async {
        await service.startOrResumePlan(
          PlanTrack.newTestament,
          PlanPace.oneChapterADay,
        );
        await service.toggleDayComplete(1);
        expect(service.activeProgressNotifier.value!.completedDays, {1});

        await service.resetPlan('new_testament_one_chapter_a_day');
        final active = service.activeProgressNotifier.value;
        expect(active, isNotNull);
        expect(active!.planId, 'new_testament_one_chapter_a_day');
        expect(active.isActive, isTrue);
        expect(active.completedDays, isEmpty);
        expect(active.completedReadingIds, isEmpty);
        expect(active.lastReadAt, isNull);

        final dbRecord = await fakeDb.getPlanProgress(
          'new_testament_one_chapter_a_day',
        );
        expect(dbRecord, isNotNull);
        expect(dbRecord!.completedDays, isEmpty);
        expect(dbRecord.completedReadingIds, isEmpty);
        expect(dbRecord.isActive, isTrue);
      },
    );

    test('fromMap throws FormatException on corrupt JSON or invalid completed_days', () {
      expect(
        () => UserPlanProgress.fromMap({
          'plan_id': 'test_plan',
          'track_id': 'track',
          'pace_id': 'pace',
          'total_days': 30,
          'started_at': 1700000000000,
          'completed_days': '{bad json',
          'completed_readings': '[]',
          'is_active': 1,
        }),
        throwsFormatException,
      );
      expect(
        () => UserPlanProgress.fromMap({
          'plan_id': 'test_plan',
          'started_at': 1700000000000,
          'completed_days': '[0]',
          'completed_readings': '[]',
        }),
        throwsFormatException,
      );
      expect(
        () => UserPlanProgress.fromMap({
          'plan_id': 'test_plan',
          'started_at': 1700000000000,
          'completed_days': '[]',
          'completed_readings': 'not-a-list',
        }),
        throwsFormatException,
      );
    });

    test('fromMap accepts both JSON String and native List values', () {
      final fromString = UserPlanProgress.fromMap({
        'plan_id': 'plan_str',
        'started_at': 1700000000000,
        'completed_days': '[1, 2, 3]',
        'completed_readings': '["1_r1", "2_r1"]',
      });
      expect(fromString.completedDays, {1, 2, 3});
      expect(fromString.completedReadingIds, {'1_r1', '2_r1'});

      final fromList = UserPlanProgress.fromMap({
        'plan_id': 'plan_list',
        'started_at': 1700000000000,
        'completed_days': [1, 2],
        'completed_readings': ['1_r1'],
      });
      expect(fromList.completedDays, {1, 2});
      expect(fromList.completedReadingIds, {'1_r1'});
    });

    test('fromMap throws FormatException when plan_id is missing or blank', () {
      expect(
        () => UserPlanProgress.fromMap({'total_days': 10}),
        throwsFormatException,
      );
      expect(
        () => UserPlanProgress.fromMap({'plan_id': '   '}),
        throwsFormatException,
      );
    });

    test('init catches DB exceptions and resets activeProgressNotifier to null', () async {
      final throwingService = ReadingPlanService(
        dbHelper: _ThrowingPlanDbHelper(),
      );
      throwingService.activeProgressNotifier.value = UserPlanProgress(
        planId: 'old',
        trackId: 't',
        paceId: 'p',
        totalDays: 10,
        startedAt: DateTime.fromMillisecondsSinceEpoch(0),
        completedDays: {},
        completedReadingIds: {},
        isActive: true,
      );

      await throwingService.init();
      expect(throwingService.activeProgressNotifier.value, isNull);
    });

    test('init migrates legacy through_the_bible_finish_in_year_seq row', () async {
      await fakeDb.savePlanProgress(
        UserPlanProgress(
          planId: 'through_the_bible_finish_in_year_seq',
          trackId: 'through_the_bible',
          paceId: 'finish_in_year_seq',
          totalDays: 365,
          startedAt: DateTime(2026, 1, 1),
          completedDays: {1, 2},
          completedReadingIds: const {},
          isActive: true,
        ),
      );

      await service.init();

      final active = service.activeProgressNotifier.value;
      expect(active, isNotNull);
      expect(active!.planId, 'through_the_bible_finish_in_year');
      expect(active.completedDays, containsAll([1, 2]));
      expect(
        await fakeDb.getPlanProgress('through_the_bible_finish_in_year_seq'),
        isNull,
      );
      expect(
        await fakeDb.getPlanProgress('through_the_bible_finish_in_year'),
        isNotNull,
      );
    });

    test('toggleReadingComplete and toggleDayComplete ignore dayNumber < 1', () async {
      await service.startOrResumePlan(
        PlanTrack.throughTheBible,
        PlanPace.finishInYear,
      );
      final day1Reading = service.getActivePlan()!.days.first.readings.first;

      await service.toggleReadingComplete(0, day1Reading);
      await service.toggleDayComplete(0);

      final active = service.activeProgressNotifier.value!;
      expect(active.completedDays, isEmpty);
      expect(active.completedReadingIds, isEmpty);
    });

    test('resetPlan keeps same plan active even when another plan is saved', () async {
      await service.startOrResumePlan(
        PlanTrack.newTestament,
        PlanPace.finishIn90Days,
      );
      await service.toggleDayComplete(1);

      await service.startOrResumePlan(
        PlanTrack.throughTheBible,
        PlanPace.finishInYear,
      );
      await service.toggleDayComplete(1);

      await service.resetPlan('through_the_bible_finish_in_year');

      final active = service.activeProgressNotifier.value!;
      expect(active.planId, 'through_the_bible_finish_in_year');
      expect(active.isActive, isTrue);
      expect(active.completedDays, isEmpty);

      final nt = await fakeDb.getPlanProgress('new_testament_finish_in_90_days');
      expect(nt!.isActive, isFalse);
      expect(nt.completedDays, {1});
    });
  });
}
