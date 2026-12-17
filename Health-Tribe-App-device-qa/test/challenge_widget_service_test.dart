import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/core/services/challenge_widget_service.dart';
import 'package:health_tribe_app/features/challenges/models/challenge_model.dart';

void main() {
  group('ChallengeWidgetService state machine', () {
    test('returns before_joining when user has not joined', () {
      final payload = ChallengeWidgetService.buildPayload(
        isJoined: false,
        durationDays: 7,
        currentDay: 1,
        stepsToday: 0,
        dailyStepTarget: 6000,
        isStepSyncPending: false,
        dayRecords: const [],
      );

      expect(payload.state, StepWidgetState.beforeJoining);
      expect(payload.headline, 'STEP CLUB');
      expect(payload.ctaLabel, 'Join challenge');
    });

    test('returns in_progress when joined and step goal not met', () {
      final payload = ChallengeWidgetService.buildPayload(
        isJoined: true,
        durationDays: 7,
        currentDay: 2,
        stepsToday: 4250,
        dailyStepTarget: 6000,
        isStepSyncPending: false,
        dayRecords: const [
          DayChallengeRecord(
            dayNumber: 1,
            stepsCompleted: true,
            photoPublished: true,
            publishedThumbnailUrl: 'https://example.com/d1.jpg',
          ),
          DayChallengeRecord(
            dayNumber: 2,
            stepsCompleted: false,
            photoPublished: false,
          ),
        ],
      );

      expect(payload.state, StepWidgetState.inProgress);
      expect(payload.headline, '4,250/6,000 steps');
      expect(payload.subtext, '1 of 7 days');
      expect(payload.progressPercent, 71);
    });

    test('returns photo_due when steps met but photo not published', () {
      final payload = ChallengeWidgetService.buildPayload(
        isJoined: true,
        durationDays: 7,
        currentDay: 2,
        stepsToday: 6200,
        dailyStepTarget: 6000,
        isStepSyncPending: false,
        dayRecords: const [
          DayChallengeRecord(
            dayNumber: 1,
            stepsCompleted: true,
            photoPublished: true,
          ),
          DayChallengeRecord(
            dayNumber: 2,
            stepsCompleted: true,
            photoPublished: false,
          ),
        ],
      );

      expect(payload.state, StepWidgetState.photoDue);
      expect(payload.headline, 'Goal reached!');
      expect(payload.ctaLabel, 'Post photo');
    });

    test('returns day_complete when both steps and photo are verified', () {
      final payload = ChallengeWidgetService.buildPayload(
        isJoined: true,
        durationDays: 7,
        currentDay: 3,
        stepsToday: 7000,
        dailyStepTarget: 6000,
        isStepSyncPending: false,
        dayRecords: const [
          DayChallengeRecord(
            dayNumber: 1,
            stepsCompleted: true,
            photoPublished: true,
          ),
          DayChallengeRecord(
            dayNumber: 2,
            stepsCompleted: false,
            photoPublished: false,
          ),
          DayChallengeRecord(
            dayNumber: 3,
            stepsCompleted: true,
            photoPublished: true,
          ),
        ],
      );

      expect(payload.state, StepWidgetState.dayComplete);
      expect(payload.headline, 'Day 3 complete');
      expect(payload.subtext, '2 of 7 days done');
      // Missed day 2 remains false in explicit per-day boolean array
      expect(payload.dayCompletionFlags, [
        true,
        false,
        true,
        false,
        false,
        false,
        false,
      ]);
    });

    test(
      'photo posted before step goal stays in_progress then jumps to day_complete',
      () {
        final beforeSteps = ChallengeWidgetService.buildPayload(
          isJoined: true,
          durationDays: 7,
          currentDay: 1,
          stepsToday: 2500,
          dailyStepTarget: 6000,
          isStepSyncPending: false,
          dayRecords: const [
            DayChallengeRecord(
              dayNumber: 1,
              stepsCompleted: false,
              photoPublished: true,
              publishedThumbnailUrl: 'https://example.com/d1.jpg',
            ),
          ],
        );
        expect(beforeSteps.state, StepWidgetState.inProgress);
        expect(beforeSteps.headline, '2,500/6,000 steps');

        final afterSteps = ChallengeWidgetService.buildPayload(
          isJoined: true,
          durationDays: 7,
          currentDay: 1,
          stepsToday: 6000,
          dailyStepTarget: 6000,
          isStepSyncPending: false,
          dayRecords: const [
            DayChallengeRecord(
              dayNumber: 1,
              stepsCompleted: false,
              photoPublished: true,
              publishedThumbnailUrl: 'https://example.com/d1.jpg',
            ),
          ],
        );
        expect(afterSteps.state, StepWidgetState.dayComplete);
      },
    );

    test(
      'Health Connect sync pending shows Waiting for step sync while preserving cached steps',
      () {
        final payload = ChallengeWidgetService.buildPayload(
          isJoined: true,
          durationDays: 7,
          currentDay: 1,
          stepsToday: 3100,
          dailyStepTarget: 6000,
          isStepSyncPending: true,
          dayRecords: const [
            DayChallengeRecord(
              dayNumber: 1,
              stepsCompleted: false,
              photoPublished: true,
            ),
          ],
        );

        expect(payload.state, StepWidgetState.inProgress);
        expect(payload.headline, '3,100/6,000 steps');
        expect(payload.subtext, 'Waiting for step sync');
      },
    );

    test('Remote config parses per-state overrides and interpolates templates', () {
      final configs = StepWidgetRemoteConfig.parseStateConfigs({
        'background_color': '#112233',
        'states': {
          'photo_due': {
            'headline_template': 'Day {current_day}: {steps_today} steps!',
            'cta_label': 'Snap Now',
            'cta_bg_color': '#FFCC00',
          },
        },
      });

      final payload = ChallengeWidgetService.buildPayload(
        isJoined: true,
        durationDays: 7,
        currentDay: 4,
        stepsToday: 6500,
        dailyStepTarget: 6000,
        isStepSyncPending: false,
        dayRecords: const [
          DayChallengeRecord(
            dayNumber: 4,
            stepsCompleted: true,
            photoPublished: false,
          ),
        ],
        stateConfigs: configs,
      );

      expect(payload.state, StepWidgetState.photoDue);
      expect(payload.headline, 'Day 4: 6,500 steps!');
      expect(payload.ctaLabel, 'Snap Now');
      expect(payload.config.backgroundColor, '#112233');
      expect(payload.config.ctaBgColor, '#FFCC00');
    });

    test('DailyProgressRecord tracks stepsCompleted, photoPublished, and isDayComplete', () {
      final record = DailyProgressRecord(
        dayNumber: 1,
        date: DateTime(2026, 12, 12),
        status: ChallengeDayStatus.inProgress,
        measuredSteps: 6500,
        targetSteps: 6000,
        publishedPostId: 'post_1',
        publishedThumbnailUrl: 'https://example.com/p1.jpg',
      );

      expect(record.stepsCompleted, isTrue);
      expect(record.photoPublished, isTrue);
      expect(record.isDayComplete, isTrue);
    });
  });
}
