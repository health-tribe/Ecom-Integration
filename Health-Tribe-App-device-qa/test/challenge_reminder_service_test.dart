import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/models/reminder_preferences.dart';
import 'package:health_tribe_app/core/services/challenge_reminder_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ChallengeReminderService.scheduleOverride = null;
    ChallengeReminderService.cancelOverride = null;
    await ChallengeReminderService.instance.cancelAll();
  });

  tearDown(() {
    ChallengeReminderService.scheduleOverride = null;
    ChallengeReminderService.cancelOverride = null;
  });

  test('schedules daily, photo-due, deadline, and inactivity challenge reminders', () async {
    final scheduled = <int, (String title, String body, DateTime when, Map<String, dynamic> payload)>{};
    final cancelled = <int>[];

    ChallengeReminderService.scheduleOverride = (id, title, body, when, payload) async {
      scheduled[id] = (title, body, when, jsonDecode(payload) as Map<String, dynamic>);
    };
    ChallengeReminderService.cancelOverride = (id) async {
      cancelled.add(id);
      scheduled.remove(id);
    };

    const prefs = ReminderPreferences(
      dailyReminderEnabled: true,
      dailyReminderTime: '09:30',
      inactivityNudgeEnabled: true,
      inactivityNudgeDays: 2,
      milestoneReminderEnabled: true,
      deadlineReminderEnabled: true,
      timezone: 'Asia/Kolkata',
    );

    final now = DateTime(2026, 12, 15, 8, 0);
    await ChallengeReminderService.instance.syncChallenges(
      const [
        ChallengeReminderTarget(
          accountId: 'user-1',
          challengeId: 'step-club-7',
          title: 'Step Club',
          currentDay: 7,
          durationDays: 7,
          isJoined: true,
          isTodayCompleted: false,
          isPhotoDue: true,
          activityUnit: 'steps',
        ),
      ],
      preferencesOverride: prefs,
      nowOverride: now,
    );

    // Expect:
    // 1) Daily reminder at 09:30 today
    // 2) Photo-due reminder at 19:30 today
    // 3) Final-day deadline reminder at 18:00 today
    // 4) Inactivity nudge 2 days later at 09:30
    expect(scheduled.length, 4);
    final times = scheduled.values.map((e) => e.$3).toList()..sort();
    expect(times, [
      DateTime(2026, 12, 15, 9, 30),
      DateTime(2026, 12, 15, 18, 0),
      DateTime(2026, 12, 15, 19, 30),
      DateTime(2026, 12, 17, 9, 30),
    ]);

    // Deduplication: syncing the exact same state again does not reschedule
    var rescheduleCalls = 0;
    ChallengeReminderService.scheduleOverride = (id, title, body, when, payload) async {
      rescheduleCalls++;
    };
    await ChallengeReminderService.instance.syncChallenges(
      const [
        ChallengeReminderTarget(
          accountId: 'user-1',
          challengeId: 'step-club-7',
          title: 'Step Club',
          currentDay: 7,
          durationDays: 7,
          isJoined: true,
          isTodayCompleted: false,
          isPhotoDue: true,
          activityUnit: 'steps',
        ),
      ],
      preferencesOverride: prefs,
      nowOverride: now,
    );
    expect(rescheduleCalls, 0);

    // Completing today cancels today's daily, photo-due, and deadline reminders
    await ChallengeReminderService.instance.syncChallenges(
      const [
        ChallengeReminderTarget(
          accountId: 'user-1',
          challengeId: 'step-club-7',
          title: 'Step Club',
          currentDay: 7,
          durationDays: 7,
          isJoined: true,
          isTodayCompleted: true,
          isPhotoDue: false,
          activityUnit: 'steps',
        ),
      ],
      preferencesOverride: prefs,
      nowOverride: now,
    );
    expect(cancelled.length, 3);
    expect(scheduled.length, 1);
  });
}
