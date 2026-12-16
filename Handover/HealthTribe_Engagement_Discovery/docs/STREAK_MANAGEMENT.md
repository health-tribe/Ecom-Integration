# Streak Management

- **Official UCGE Ownership:** **Backend-authoritative.** `currentStreak`, `longestStreak`, `currentDay`, `timezone`, and day statuses (`COMPLETED`/`MISSED`/`CURRENT`/`UPCOMING`) are returned by `GET /api/challenges-v2/official/{id}/progress`.
- **Legacy Local Coordinator:** `ChallengesCoordinator.evaluateMissedDays` (`lib/features/challenges/services/challenges_coordinator.dart:675-756`) resets local `currentStreak = 0` on missed days under `strictMissedDayPolicy == true`.
- **Streak Freeze & Repair:** **NOT IMPLEMENTED** anywhere in the Flutter codebase.
- **At-Risk Detection:** Can be derived from `OfficialChallengeProgress` (`currentDayProgress.isCompleted == false` and `currentStreak > 0` before midnight in `progress.timezone`), though authoritative streak state requires `/progress` refresh.
