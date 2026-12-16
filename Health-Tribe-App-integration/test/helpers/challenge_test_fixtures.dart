import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/models/challenge_model.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';

/// Test-only [DiscoverChallengesNotifier] seeded with deterministic challenges.
class SeededDiscoverChallengesNotifier extends DiscoverChallengesNotifier {
  SeededDiscoverChallengesNotifier(List<DiscoverChallenge> challenges)
      : super(null) {
    state = DiscoverChallengesState(allChallenges: challenges);
  }

  @override
  Future<void> loadChallenges({bool forceRefresh = false}) async {}
}

/// Deterministic, test-only challenge fixtures aligned with the canonical
/// [UnifiedChallenge], [ChallengeEnrollment], and [DailyProgressRecord] models.
///
/// Never imported by production code (`lib/`).
class ChallengeTestFixtures {
  ChallengeTestFixtures._();

  static DateTime _dayStart(DateTime dt) => DateTime(dt.year, dt.month, dt.day);

  static UnifiedChallenge walking10k({
    String id = 'challenge_walking_10k',
    String title = '30-Day 10,000 Steps Challenge',
    int totalDays = 30,
    int dailyTargetSteps = 10000,
    int points = 100,
    int participantCount = 1200,
  }) =>
      UnifiedChallenge(
        id: id,
        title: title,
        description:
            'Walk 10,000 steps daily for 30 consecutive days to build lasting endurance.',
        category: 'Steps',
        tags: const ['steps', 'walking'],
        totalDays: totalDays,
        dailyTargetSteps: dailyTargetSteps,
        durationLabel: '$totalDays Days',
        targetLabel: '10,000 steps/day',
        difficulty: ChallengeDifficulty.beginner,
        points: points,
        participantCount: participantCount,
        strictMissedDayPolicy: true,
      );

  static UnifiedChallenge running7Day({
    String id = 'challenge_running_7day',
    String title = '7 Days Running',
    int totalDays = 7,
    int points = 100,
    int participantCount = 400,
  }) =>
      UnifiedChallenge(
        id: id,
        title: title,
        description: 'Run every day for 7 days and share your progress.',
        category: 'Running',
        tags: const ['running', 'cardio'],
        totalDays: totalDays,
        dailyTargetSteps: 0,
        durationLabel: '$totalDays Days',
        targetLabel: '5 km/day',
        difficulty: ChallengeDifficulty.beginner,
        points: points,
        participantCount: participantCount,
      );

  static UnifiedChallenge snapMeal({
    String id = 'challenge_snap_meal',
    String title = 'Snap your Meal',
    int totalDays = 30,
    int points = 120,
    int participantCount = 850,
  }) =>
      UnifiedChallenge(
        id: id,
        title: title,
        description: 'Log your daily meals with KLIK AI nutrition camera.',
        category: 'Nutrition',
        tags: const ['meal', 'klik', 'nutrition'],
        totalDays: totalDays,
        dailyTargetSteps: 0,
        durationLabel: '$totalDays Days',
        targetLabel: '1 Meal/day',
        difficulty: ChallengeDifficulty.beginner,
        points: points,
        participantCount: participantCount,
      );

  static UnifiedChallenge stairMaster({
    String id = 'challenge_stair_master',
    String title = 'Stair Master Challenge',
    int totalDays = 7,
    int points = 100,
    int participantCount = 423,
  }) =>
      UnifiedChallenge(
        id: id,
        title: title,
        description: 'Climb stairs daily for 7 days to build leg strength.',
        category: 'Challenge',
        tags: const ['stairs', 'strength'],
        totalDays: totalDays,
        dailyTargetSteps: 0,
        durationLabel: '$totalDays Days',
        targetLabel: '15 mins/day',
        difficulty: ChallengeDifficulty.advanced,
        points: points,
        participantCount: participantCount,
      );

  static UnifiedChallenge habit21Day({
    String id = 'mock-21-day-habit',
    String title = '21-Day Habit Builder',
    int totalDays = 21,
  }) =>
      UnifiedChallenge(
        id: id,
        title: title,
        description: 'Build a daily wellness habit over 21 days.',
        category: 'Wellness',
        totalDays: totalDays,
        dailyTargetSteps: 0,
        durationLabel: '$totalDays Days',
        targetLabel: 'Daily check-in',
        difficulty: ChallengeDifficulty.beginner,
      );

  static UnifiedChallenge sunriseWalk14Day({
    String id = 'challenge_morning_walk_14d',
    String title = '14-Day Sunrise Walk',
    int totalDays = 14,
  }) =>
      UnifiedChallenge(
        id: id,
        title: title,
        description: 'Start your morning with a refreshing 5,000-step walk.',
        category: 'Steps',
        totalDays: totalDays,
        dailyTargetSteps: 5000,
        durationLabel: '$totalDays Days',
        targetLabel: '5,000 steps/day',
        difficulty: ChallengeDifficulty.beginner,
      );

  static List<UnifiedChallenge> defaultCatalog() => [
        walking10k(),
        running7Day(),
        snapMeal(),
        stairMaster(),
        habit21Day(),
        sunriseWalk14Day(),
      ];

  static List<DiscoverChallenge> defaultDiscoverChallenges({
    bool allJoined = false,
  }) =>
      [
        DiscoverChallenge(
          id: 'challenge_snap_meal',
          title: 'Snap Meal (KLIK)',
          description: 'Log your daily meals with KLIK AI nutrition camera.',
          category: 'Nutrition',
          tags: const ['meal', 'klik', 'nutrition'],
          duration: '30 Days',
          points: 120,
          participantCount: 850,
          isJoined: allJoined,
        ),
        DiscoverChallenge(
          id: 'challenge_walking_10k',
          title: '10k Steps',
          description: 'Walk 10,000 steps daily.',
          category: 'Steps',
          tags: const ['steps', 'walking'],
          duration: '30 Days',
          points: 100,
          participantCount: 1200,
          isJoined: allJoined,
        ),
        DiscoverChallenge(
          id: 'challenge_stair_master',
          title: 'Stair Master Challenge',
          description: 'Climb stairs daily for 7 days.',
          category: 'Challenge',
          tags: const ['stairs', 'strength'],
          duration: '7 Days',
          points: 100,
          participantCount: 423,
          progress: 3 / 7,
          isJoined: allJoined,
        ),
        DiscoverChallenge(
          id: 'challenge_running_7day',
          title: '7 Days Running Challenge',
          description: 'Run every day for 7 days.',
          category: 'Running',
          tags: const ['running', 'cardio'],
          duration: '7 Days',
          points: 100,
          participantCount: 400,
          isJoined: allJoined,
        ),
      ];

  /// Builds a deterministic [ChallengeEnrollment] anchored to [referenceToday]
  /// (defaulting to current calendar day so `evaluateMissedDays` aligns with
  /// [currentDay]).
  static ChallengeEnrollment enrollment({
    String id = 'enroll_test_1',
    String challengeId = 'challenge_walking_10k',
    UnifiedChallenge? challenge,
    int totalDays = 30,
    int dailyTargetSteps = 10000,
    int completedDays = 7,
    int currentDay = 8,
    int? currentDaySteps,
    Set<int> missedDays = const {},
    Set<int> unverifiedDays = const {},
    Map<int, String> publishedPostIds = const {},
    ChallengeParticipationMode mode = ChallengeParticipationMode.solo,
    List<String> invitedBuddyNames = const [],
    ChallengeEnrollmentStatus status = ChallengeEnrollmentStatus.active,
    DateTime? referenceToday,
  }) {
    final resolvedChallenge = challenge ??
        defaultCatalog().firstWhere(
          (c) => c.id == challengeId,
          orElse: () => walking10k(
            id: challengeId,
            totalDays: totalDays,
            dailyTargetSteps: dailyTargetSteps,
          ),
        );
    final effectiveDays = resolvedChallenge.totalDays;
    final effectiveTarget = resolvedChallenge.dailyTargetSteps;
    final today = _dayStart(referenceToday ?? DateTime.now());
    final startDate = today.subtract(Duration(days: currentDay - 1));
    final endDate = startDate.add(Duration(days: effectiveDays - 1));
    final records = <DailyProgressRecord>[];

    for (var day = 1; day <= effectiveDays; day++) {
      final date = startDate.add(Duration(days: day - 1));
      final ChallengeDayStatus dayStatus;
      int steps = 0;

      if (missedDays.contains(day)) {
        dayStatus = ChallengeDayStatus.missed;
      } else if (unverifiedDays.contains(day)) {
        dayStatus = ChallengeDayStatus.unverified;
      } else if (day <= completedDays) {
        dayStatus = ChallengeDayStatus.completed;
        steps = effectiveTarget > 0 ? effectiveTarget + 500 : 1;
      } else if (day == currentDay &&
          status == ChallengeEnrollmentStatus.active) {
        dayStatus = ChallengeDayStatus.inProgress;
        steps = currentDaySteps ?? 0;
      } else {
        dayStatus = ChallengeDayStatus.upcoming;
      }

      records.add(
        DailyProgressRecord(
          dayNumber: day,
          date: date,
          status: dayStatus,
          measuredSteps: steps,
          targetSteps: effectiveTarget,
          publishedPostId: publishedPostIds[day],
        ),
      );
    }

    final completedCount =
        records.where((r) => r.status == ChallengeDayStatus.completed).length;

    return ChallengeEnrollment(
      id: id,
      challengeId: challengeId,
      challenge: resolvedChallenge,
      mode: mode,
      invitedBuddyNames: invitedBuddyNames,
      startDate: startDate,
      endDate: endDate,
      status: status,
      dailyRecords: records,
      completedDaysCount: completedCount,
      currentStreak: missedDays.isEmpty ? completedCount : 0,
      progressRatio: effectiveDays > 0 ? completedCount / effectiveDays : 0.0,
    );
  }
}
