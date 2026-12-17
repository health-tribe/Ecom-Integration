import 'package:health_tribe_app/core/models/buddy_model.dart';
import 'package:health_tribe_app/features/challenges/models/challenge_model.dart';
import 'package:health_tribe_app/features/series/models/series_program.dart';
import 'package:health_tribe_app/features/rewards/models/tribe_rewards_model.dart';

/// Isolated mock data provider and local session state for Phase 2 & 3.
/// Does NOT touch any backend, database, or network APIs.
class ChallengeMockService {
  ChallengeMockService._();

  static bool hasDismissedFirstTimePrompt = false;
  static bool hasAcceptedMockChallenge = false;
  static BuddyChallenge? currentMockChallenge;
  static final List<BuddyChallenge> _acceptedChallenges = [];

  static List<BuddyChallenge> get acceptedChallenges =>
      List.unmodifiable(_acceptedChallenges);

  /// Flagship 30-day, 10,000-steps-per-day challenge template
  static const ChallengeTemplate flagship30DayStepChallenge = ChallengeTemplate(
    id: 'flagship-30-day-10k-steps',
    title: '30-Day 10,000 Steps Challenge',
    description:
        'Walk 10,000 steps daily for 30 consecutive days. Build enduring cardiovascular endurance and mental clarity.',
    durationLabel: '30 Days',
    timeLabel: '10,000 steps/day',
    intensityLabel: 'LOW',
    icon: 'assets/images/walk.svg',
  );

  /// Challenge 1: Snap Meal with KLIK
  static const ChallengeTemplate klikMealChallenge = ChallengeTemplate(
    id: 'challenge_klik_meal_1',
    title: 'Snap Meal with KLIK',
    description:
        'Try KLIK AI camera and snap a photo of your meal. Log your breakfast, lunch, or dinner to earn rewards.',
    durationLabel: '1 Meal',
    timeLabel: '+50 TP',
    intensityLabel: 'LOW',
    icon: 'assets/images/drawer_klik.svg',
  );

  /// 7 Day Running Challenge matching Stories Challenge Tag (Images 3, 4 & 5)
  static const ChallengeTemplate running7DayChallenge = ChallengeTemplate(
    id: 'mock-7-day-running',
    title: '7 Day Running',
    description:
        'Join our 7 Day Running Challenge! Each day, you\'ll receive a new running goal to help you build endurance and improve your fitness.',
    durationLabel: '7 Days',
    timeLabel: 'Running',
    intensityLabel: 'MEDIUM',
    icon: 'assets/images/run.svg',
  );

  /// Additional curated mock templates for category and difficulty filters
  static const List<ChallengeTemplate> defaultMockTemplates = [
    flagship30DayStepChallenge,
    running7DayChallenge,
    klikMealChallenge,
    ChallengeTemplate(
      id: 'mock-7-day-kickstart',
      title: '7-Day Stride Kickstart',
      description:
          'Get moving with a gentle 7-day habit starter. Walk 6,000 steps each day and feel the difference.',
      durationLabel: '7 Days',
      timeLabel: '6,000 steps/day',
      intensityLabel: 'LOW',
      icon: 'assets/images/run.svg',
    ),
    ChallengeTemplate(
      id: 'mock-21-day-habit',
      title: '21-Day Habit Builder',
      description:
          'Science shows 21 days form a lasting routine. Complete 10,000 steps every day with daily tracking.',
      durationLabel: '21 Days',
      timeLabel: '10,000 steps/day',
      intensityLabel: 'MEDIUM',
      icon: 'assets/images/walk.svg',
    ),
    ChallengeTemplate(
      id: 'mock-30-day-power',
      title: '30-Day Power Walker',
      description:
          'Push your limits! 12,000 steps every day for 30 days. Perfect for seasoned athletes and dedicated walkers.',
      durationLabel: '30 Days',
      timeLabel: '12,000 steps/day',
      intensityLabel: 'HIGH',
      icon: 'assets/images/profile_challenges_start.svg',
    ),
    ChallengeTemplate(
      id: 'mock-14-day-morning-walk',
      title: '14-Day Sunrise Walk',
      description:
          'Start every morning with fresh air and brisk steps. Hit 8,000 daily steps before sunset.',
      durationLabel: '14 Days',
      timeLabel: '8,000 steps/day',
      intensityLabel: 'MEDIUM',
      icon: 'assets/images/walk.svg',
    ),
  ];

  /// Mock friends for optional buddy invitations
  static const List<BuddyProfile> mockAvailableBuddies = [
    BuddyProfile(
      id: 'buddy-mock-1',
      name: 'Sarah Connor',
      subtitle: 'Daily walker • 8k avg',
      avatarUrl: null,
    ),
    BuddyProfile(
      id: 'buddy-mock-2',
      name: 'Alex Morgan',
      subtitle: 'Marathon trainee • 12k avg',
      avatarUrl: null,
    ),
    BuddyProfile(
      id: 'buddy-mock-3',
      name: 'Elena Rostova',
      subtitle: 'Tribe Champion • 10k avg',
      avatarUrl: null,
    ),
    BuddyProfile(
      id: 'buddy-mock-4',
      name: 'Marcus Chen',
      subtitle: 'Mind & Body Yogi',
      avatarUrl: null,
    ),
  ];

  /// Dismiss the first-time prompt bottom sheet for the active session
  static void dismissFirstTimePrompt() {
    hasDismissedFirstTimePrompt = true;
  }

  /// Reset session state (useful for widget tests and clean restarts)
  static void resetSession() {
    hasDismissedFirstTimePrompt = false;
    hasAcceptedMockChallenge = false;
    currentMockChallenge = null;
    _acceptedChallenges.clear();
  }

  /// Locally accept a challenge and generate a mock `BuddyChallenge` object.
  /// Prevents duplicate enrollments if the user has already accepted this challenge.
  static BuddyChallenge acceptChallenge({
    required ChallengeTemplate template,
    required bool isSolo,
    List<BuddyProfile>? invitedBuddies,
  }) {
    // If this challenge is already active in session, return it without duplicate enrollment
    final existingIndex = _acceptedChallenges.indexWhere((c) => c.title == template.title);
    if (existingIndex != -1) {
      currentMockChallenge = _acceptedChallenges[existingIndex];
      hasAcceptedMockChallenge = true;
      return currentMockChallenge!;
    }

    final participants = <ChallengeParticipant>[
      const ChallengeParticipant(
        id: 'me-mock-user',
        name: 'You',
        isCurrentUser: true,
        progress: 0.0,
        stepsLogged: 0,
        goalSteps: 10000,
      ),
    ];

    String? buddyName;
    if (!isSolo && invitedBuddies != null && invitedBuddies.isNotEmpty) {
      for (final buddy in invitedBuddies) {
        participants.add(
          ChallengeParticipant(
            id: buddy.id,
            name: buddy.name,
            avatarUrl: buddy.avatarUrl,
            isCurrentUser: false,
            progress: 0.0,
            stepsLogged: 0,
            goalSteps: 10000,
          ),
        );
      }
      buddyName = invitedBuddies.first.name;
    }

    final challenge = BuddyChallenge(
      id: 'mock-challenge-${DateTime.now().millisecondsSinceEpoch}',
      title: template.title,
      subtitle: template.description,
      durationLabel: template.durationLabel ?? '30 Days',
      timeLabel: template.timeLabel ?? '10,000 steps/day',
      intensityLabel: template.intensityLabel ?? 'LOW',
      progress: 0.0,
      isFinished: false,
      status: 'ACTIVE',
      buddyName: buddyName,
      updatedAt: DateTime.now(),
      participants: participants,
    );

    currentMockChallenge = challenge;
    hasAcceptedMockChallenge = true;
    _acceptedChallenges.add(challenge);
    return challenge;
  }

  // ---------------------------------------------------------------------------
  // Phase 3: 30-Day Ongoing Challenge Mock Progress & Scenarios
  // ---------------------------------------------------------------------------

  /// Active mock scenario for the ongoing challenge
  static ChallengeProgressScenario activeScenario = ChallengeProgressScenario.active;

  /// Generates deterministic 30-day progress for the given scenario
  static List<ChallengeDayProgress> get30DayProgress({
    ChallengeProgressScenario? scenario,
    DateTime? startDate,
  }) {
    final active = scenario ?? activeScenario;
    final start = startDate ?? DateTime.now().subtract(const Duration(days: 7));
    // Normalize start to midnight
    final baseStart = DateTime(start.year, start.month, start.day);

    final days = <ChallengeDayProgress>[];

    for (int day = 1; day <= 30; day++) {
      final date = baseStart.add(Duration(days: day - 1));

      switch (active) {
        case ChallengeProgressScenario.active:
          if (day < 8) {
            // Days 1-7 completed
            final stepsList = [10450, 11200, 10800, 12100, 10350, 10900, 11500];
            days.add(ChallengeDayProgress(
              dayNumber: day,
              date: date,
              status: ChallengeDayStatus.completed,
              steps: stepsList[day - 1],
              note: 'Daily target achieved!',
            ));
          } else if (day == 8) {
            // Day 8 in progress
            days.add(ChallengeDayProgress(
              dayNumber: day,
              date: date,
              status: ChallengeDayStatus.inProgress,
              steps: 6200,
              note: 'Today in progress.',
            ));
          } else {
            // Days 9-30 upcoming
            days.add(ChallengeDayProgress(
              dayNumber: day,
              date: date,
              status: ChallengeDayStatus.upcoming,
              steps: null,
            ));
          }
          break;

        case ChallengeProgressScenario.todayTargetMet:
          if (day < 8) {
            final stepsList = [10450, 11200, 10800, 12100, 10350, 10900, 11500];
            days.add(ChallengeDayProgress(
              dayNumber: day,
              date: date,
              status: ChallengeDayStatus.completed,
              steps: stepsList[day - 1],
            ));
          } else if (day == 8) {
            // Today target completed
            days.add(ChallengeDayProgress(
              dayNumber: day,
              date: date,
              status: ChallengeDayStatus.completed,
              steps: 10450,
              note: 'Today\'s 10,000 steps achieved!',
            ));
          } else {
            days.add(ChallengeDayProgress(
              dayNumber: day,
              date: date,
              status: ChallengeDayStatus.upcoming,
              steps: null,
            ));
          }
          break;

        case ChallengeProgressScenario.missedDay:
          if (day < 4) {
            days.add(ChallengeDayProgress(
              dayNumber: day,
              date: date,
              status: ChallengeDayStatus.completed,
              steps: 10500 + day * 200,
            ));
          } else if (day == 4) {
            // Explicitly missed day
            days.add(ChallengeDayProgress(
              dayNumber: day,
              date: date,
              status: ChallengeDayStatus.missed,
              steps: 7300,
              note: 'Target missed under strict 10k daily policy.',
            ));
          } else if (day < 8) {
            days.add(ChallengeDayProgress(
              dayNumber: day,
              date: date,
              status: ChallengeDayStatus.completed,
              steps: 10200 + day * 100,
            ));
          } else if (day == 8) {
            days.add(ChallengeDayProgress(
              dayNumber: day,
              date: date,
              status: ChallengeDayStatus.inProgress,
              steps: 4500,
            ));
          } else {
            days.add(ChallengeDayProgress(
              dayNumber: day,
              date: date,
              status: ChallengeDayStatus.upcoming,
              steps: null,
            ));
          }
          break;

        case ChallengeProgressScenario.completed30Days:
          // All 30 days completed!
          days.add(ChallengeDayProgress(
            dayNumber: day,
            date: date,
            status: ChallengeDayStatus.completed,
            steps: 10200 + (day * 73) % 2500,
            note: 'Target completed.',
          ));
          break;

        case ChallengeProgressScenario.unverifiedDay:
          if (day < 5) {
            days.add(ChallengeDayProgress(
              dayNumber: day,
              date: date,
              status: ChallengeDayStatus.completed,
              steps: 10800 + day * 150,
            ));
          } else if (day == 5) {
            // Day 5 unverified: no step count available, NEVER 0 steps, NOT missed
            days.add(ChallengeDayProgress(
              dayNumber: day,
              date: date,
              status: ChallengeDayStatus.unverified,
              steps: null,
              note: 'Data synchronization pending from health provider.',
            ));
          } else if (day < 8) {
            days.add(ChallengeDayProgress(
              dayNumber: day,
              date: date,
              status: ChallengeDayStatus.completed,
              steps: 10500,
            ));
          } else if (day == 8) {
            days.add(ChallengeDayProgress(
              dayNumber: day,
              date: date,
              status: ChallengeDayStatus.inProgress,
              steps: 6200,
            ));
          } else {
            days.add(ChallengeDayProgress(
              dayNumber: day,
              date: date,
              status: ChallengeDayStatus.upcoming,
              steps: null,
            ));
          }
          break;
      }
    }

    return days;
  }

  /// Computes summary metrics from a 30-day challenge list
  static ChallengeProgressSummary computeSummary(List<ChallengeDayProgress> days) {
    int completedCount = 0;
    int currentStreak = 0;
    int? currentDay;
    int todaySteps = 0;
    bool hasStrictFailure = false;
    ChallengeDayProgress? firstMissed;
    bool hasUnverified = false;

    for (final day in days) {
      if (day.status == ChallengeDayStatus.completed) {
        completedCount++;
      } else if (day.status == ChallengeDayStatus.missed) {
        hasStrictFailure = true;
        firstMissed ??= day;
      } else if (day.status == ChallengeDayStatus.unverified) {
        hasUnverified = true;
      }

      if (day.status == ChallengeDayStatus.inProgress) {
        currentDay = day.dayNumber;
        todaySteps = day.steps ?? 0;
      }
    }

    // Default current day if not explicitly in progress (e.g. if completed)
    currentDay ??= days.lastWhere(
      (d) => d.status == ChallengeDayStatus.completed,
      orElse: () => days.first,
    ).dayNumber;

    if (todaySteps == 0) {
      final todayRecord = days.firstWhere(
        (d) => d.dayNumber == currentDay,
        orElse: () => days.first,
      );
      todaySteps = todayRecord.steps ?? 0;
    }

    // Calculate streak: consecutive completed days ending at currentDay (or until broken)
    int streak = 0;
    for (int i = 0; i < days.length; i++) {
      final day = days[i];
      if (day.dayNumber > currentDay) break;
      if (day.status == ChallengeDayStatus.completed) {
        streak++;
      } else if (day.status == ChallengeDayStatus.missed) {
        streak = 0; // Missed day resets streak
      } else if (day.status == ChallengeDayStatus.inProgress) {
        // Today in progress doesn't break yesterday's streak
        break;
      }
    }
    currentStreak = streak;

    final overallProgress = (completedCount / days.length).clamp(0.0, 1.0);
    final todayProgress = (todaySteps / 10000).clamp(0.0, 1.0);
    final isTodayCompleted = todaySteps >= 10000;

    return ChallengeProgressSummary(
      totalDays: days.length,
      currentDayNumber: currentDay,
      completedDaysCount: completedCount,
      currentStreak: currentStreak,
      overallProgress: overallProgress,
      todaySteps: todaySteps,
      todayProgress: todayProgress,
      isTodayCompleted: isTodayCompleted,
      hasStrictFailure: hasStrictFailure,
      firstMissedDay: firstMissed,
      hasUnverifiedDays: hasUnverified,
      startDate: days.first.date,
      endDate: days.last.date,
    );
  }

  // ---------------------------------------------------------------------------
  // Phase 5: Profile Challenges, History, Series & Rewards Mock Data
  // ---------------------------------------------------------------------------

  /// Provides deterministic challenge history records: Active, Completed, and Failed
  static List<HistoricalChallengeRecord> getMockChallengeHistory({
    bool includeEmpty = false,
  }) {
    if (includeEmpty) return const [];

    final now = DateTime.now();
    return [
      // 1. ACTIVE Challenge (In Progress)
      HistoricalChallengeRecord(
        id: 'flagship-30-day-10k-steps',
        title: '30-Day 10,000 Steps Challenge',
        description:
            'Walk 10,000 steps daily for 30 consecutive days. Build enduring cardiovascular endurance and mental clarity.',
        status: 'ACTIVE',
        startDate: now.subtract(const Duration(days: 7)),
        endDate: now.add(const Duration(days: 22)),
        dailyTargetSteps: 10000,
        totalDays: 30,
        completedDays: 7,
        currentStreak: 7,
        pointsEarned: 75,
        scenario: ChallengeProgressScenario.active,
      ),

      // 2. COMPLETED Challenge (100% finished with streak and badge)
      HistoricalChallengeRecord(
        id: 'mock-completed-30-day-power',
        title: '30-Day Power Walker',
        description:
            'Push your limits! 12,000 steps every day for 30 days. Perfect for seasoned athletes and dedicated walkers.',
        status: 'COMPLETED',
        startDate: now.subtract(const Duration(days: 45)),
        endDate: now.subtract(const Duration(days: 15)),
        dailyTargetSteps: 12000,
        totalDays: 30,
        completedDays: 30,
        currentStreak: 30,
        pointsEarned: 250,
        badgeEarned: 'Tribe Centurion',
        scenario: ChallengeProgressScenario.completed30Days,
      ),

      // 3. FAILED / MISSED Challenge (Strict missed day policy)
      HistoricalChallengeRecord(
        id: 'mock-failed-21-day-habit',
        title: '21-Day Habit Builder',
        description:
            'Science shows 21 days form a lasting routine. Complete 10,000 steps every day with daily tracking.',
        status: 'FAILED',
        startDate: now.subtract(const Duration(days: 70)),
        endDate: now.subtract(const Duration(days: 49)),
        dailyTargetSteps: 10000,
        totalDays: 21,
        completedDays: 3,
        currentStreak: 0,
        missedDayNumber: 4,
        missedDaySteps: 7300,
        pointsEarned: 25,
        scenario: ChallengeProgressScenario.missedDay,
      ),
    ];
  }

  /// Deterministic mock series programs showing Not Started, In Progress, and Completed states
  static List<SeriesProgram> get defaultMockSeriesPrograms => [
        // 1. IN PROGRESS Program
        SeriesProgram(
          id: 'series-mock-mobility',
          title: '30-Day Mobility & Stride Foundation',
          difficulty: 'Beginner',
          totalWeeks: 4,
          description:
              'Gradual progressive mobility routines to strengthen knees, improve stride cadence, and support joint resilience.',
          iconUrl: 'assets/images/walk.svg',
          isActive: true,
          enrollment: SeriesEnrollment(
            currentWeek: 2,
            currentDay: 3,
            isCompleted: false,
          ),
          completedDayIds: {
            'd_1', 'd_2', 'd_3', 'd_4', 'd_5', 'd_6', 'd_7', 'd_8', 'd_9',
          },
          weeks: [
            SeriesWeek(
              id: 'w1',
              weekNumber: 1,
              difficulty: 'Beginner',
              daysCount: 7,
              days: [
                SeriesDay(id: 'd_1', dayNumber: 1),
                SeriesDay(id: 'd_2', dayNumber: 2),
                SeriesDay(id: 'd_3', dayNumber: 3),
                SeriesDay(id: 'd_4', dayNumber: 4),
                SeriesDay(id: 'd_5', dayNumber: 5),
                SeriesDay(id: 'd_6', dayNumber: 6),
                SeriesDay(id: 'd_7', dayNumber: 7),
              ],
            ),
            SeriesWeek(
              id: 'w2',
              weekNumber: 2,
              difficulty: 'Beginner',
              daysCount: 7,
              days: [
                SeriesDay(id: 'd_8', dayNumber: 1),
                SeriesDay(id: 'd_9', dayNumber: 2),
                SeriesDay(id: 'd_10', dayNumber: 3),
                SeriesDay(id: 'd_11', dayNumber: 4),
                SeriesDay(id: 'd_12', dayNumber: 5),
                SeriesDay(id: 'd_13', dayNumber: 6),
                SeriesDay(id: 'd_14', dayNumber: 7),
              ],
            ),
            SeriesWeek(id: 'w3', weekNumber: 3, difficulty: 'Beginner', daysCount: 7),
            SeriesWeek(id: 'w4', weekNumber: 4, difficulty: 'Beginner', daysCount: 7),
          ],
        ),

        // 2. NOT STARTED Program
        SeriesProgram(
          id: 'series-mock-core',
          title: 'Core & Posture Ignition',
          difficulty: 'Beginner',
          totalWeeks: 3,
          description:
              'Stabilize spinal alignment and activate deep core postural stabilizers for effortless daily locomotion.',
          iconUrl: 'assets/images/run.svg',
          isActive: true,
          enrollment: null,
          completedDayIds: const {},
          weeks: [
            SeriesWeek(id: 'cw1', weekNumber: 1, difficulty: 'Beginner', daysCount: 5),
            SeriesWeek(id: 'cw2', weekNumber: 2, difficulty: 'Beginner', daysCount: 5),
            SeriesWeek(id: 'cw3', weekNumber: 3, difficulty: 'Beginner', daysCount: 5),
          ],
        ),

        // 3. COMPLETED Program
        SeriesProgram(
          id: 'series-mock-hiit',
          title: 'HIIT & Functional Cardio Master',
          difficulty: 'Advanced',
          totalWeeks: 4,
          description:
              'High-intensity interval routines designed to elevate cardiovascular VO2 max and burn stubborn calories.',
          iconUrl: 'assets/images/profile_challenges_start.svg',
          isActive: true,
          enrollment: SeriesEnrollment(
            currentWeek: 4,
            currentDay: 5,
            isCompleted: true,
          ),
          completedDayIds: {
            'h_1', 'h_2', 'h_3', 'h_4', 'h_5', 'h_6', 'h_7', 'h_8', 'h_9', 'h_10',
            'h_11', 'h_12', 'h_13', 'h_14', 'h_15', 'h_16', 'h_17', 'h_18', 'h_19', 'h_20',
          },
          weeks: [
            SeriesWeek(id: 'hw1', weekNumber: 1, difficulty: 'Advanced', daysCount: 5),
            SeriesWeek(id: 'hw2', weekNumber: 2, difficulty: 'Advanced', daysCount: 5),
            SeriesWeek(id: 'hw3', weekNumber: 3, difficulty: 'Advanced', daysCount: 5),
            SeriesWeek(id: 'hw4', weekNumber: 4, difficulty: 'Advanced', daysCount: 5),
          ],
        ),
      ];

  /// Shared mock rewards summary consistent with challenge milestones
  static TribePointsSummary getMockRewardsSummary({bool isEmpty = false}) {
    if (isEmpty) {
      return const TribePointsSummary(
        availableBalance: 0,
        lifetimePoints: 0,
        currentLevel: TribeLevel.beginner,
        activeStreakDays: 0,
        recentTransactions: [],
        achievements: [],
      );
    }

    final now = DateTime.now();
    return TribePointsSummary(
      availableBalance: 425,
      lifetimePoints: 425,
      currentLevel: TribeLevel.consistent,
      activeStreakDays: 7,
      recentTransactions: [
        PointTransaction(
          id: 'tx_1',
          title: '30-Day Power Walker Completion',
          points: 250,
          activityType: 'challenge',
          createdAt: now.subtract(const Duration(days: 3)),
        ),
        PointTransaction(
          id: 'tx_2',
          title: '7-Day Active Stride Streak',
          points: 75,
          activityType: 'streak',
          createdAt: now.subtract(const Duration(days: 1)),
        ),
        PointTransaction(
          id: 'tx_3',
          title: 'Core Mobility Routine Completed',
          points: 50,
          activityType: 'series',
          createdAt: now.subtract(const Duration(days: 2)),
        ),
        PointTransaction(
          id: 'tx_4',
          title: 'First 10k Steps Milestone',
          points: 25,
          activityType: 'challenge',
          createdAt: now.subtract(const Duration(days: 6)),
        ),
        PointTransaction(
          id: 'tx_5',
          title: '21-Day Habit Starter (Partial)',
          points: 25,
          activityType: 'challenge',
          createdAt: now.subtract(const Duration(days: 14)),
        ),
      ],
      achievements: [
        RewardAchievement(
          id: 'ach_1',
          title: 'First Steps',
          description: 'Earn your first 25 Tribe Points.',
          rewardPoints: 25,
          isUnlocked: true,
          unlockedAt: now.subtract(const Duration(days: 14)),
          icon: 'star',
        ),
        RewardAchievement(
          id: 'ach_2',
          title: 'Consistent Explorer',
          description: 'Reach 200 lifetime Tribe Points and unlock Consistent tier.',
          rewardPoints: 50,
          isUnlocked: true,
          unlockedAt: now.subtract(const Duration(days: 3)),
          icon: 'shield',
        ),
        RewardAchievement(
          id: 'ach_3',
          title: '7-Day Stride Streak',
          description: 'Log verified 10,000 steps for 7 consecutive days.',
          rewardPoints: 75,
          isUnlocked: true,
          unlockedAt: now.subtract(const Duration(days: 1)),
          icon: 'medal',
        ),
        RewardAchievement(
          id: 'ach_4',
          title: '30-Day Centurion',
          description: 'Complete a full 30-day verified challenge without missing a single day.',
          rewardPoints: 250,
          isUnlocked: false,
          icon: 'trophy',
        ),
        RewardAchievement(
          id: 'ach_5',
          title: 'Tribe Champion',
          description: 'Amass 1,500 lifetime Tribe Points.',
          rewardPoints: 200,
          isUnlocked: false,
          icon: 'crown',
        ),
      ],
    );
  }
}

/// A historical or active challenge record displayed on the Profile and History screens
class HistoricalChallengeRecord {
  final String id;
  final String title;
  final String description;
  final String status; // 'ACTIVE', 'COMPLETED', 'FAILED'
  final DateTime startDate;
  final DateTime endDate;
  final int dailyTargetSteps;
  final int totalDays;
  final int completedDays;
  final int currentStreak;
  final int? missedDayNumber;
  final int? missedDaySteps;
  final int pointsEarned;
  final String? badgeEarned;
  final ChallengeProgressScenario scenario;

  const HistoricalChallengeRecord({
    required this.id,
    required this.title,
    required this.description,
    required this.status,
    required this.startDate,
    required this.endDate,
    required this.dailyTargetSteps,
    required this.totalDays,
    required this.completedDays,
    required this.currentStreak,
    this.missedDayNumber,
    this.missedDaySteps,
    this.pointsEarned = 0,
    this.badgeEarned,
    required this.scenario,
  });

  double get progress => (completedDays / totalDays).clamp(0.0, 1.0);
  int get progressPercent => (progress * 100).round();
  bool get isActive => status == 'ACTIVE';
  bool get isCompleted => status == 'COMPLETED';
  bool get isFailed => status == 'FAILED';

  String get dateRangeLabel {
    final startStr = '${_monthName(startDate.month)} ${startDate.day}';
    final endStr = '${_monthName(endDate.month)} ${endDate.day}, ${endDate.year}';
    return '$startStr – $endStr';
  }

  static String _monthName(int month) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    if (month >= 1 && month <= 12) return months[month - 1];
    return '';
  }
}

/// Deterministic mock scenarios for testing and demonstration
enum ChallengeProgressScenario {
  active,
  todayTargetMet,
  missedDay,
  completed30Days,
  unverifiedDay,
}

/// Represents the status and metrics of a single challenge day
class ChallengeDayProgress {
  final int dayNumber;
  final DateTime date;
  final ChallengeDayStatus status;
  final int? steps;
  final int targetSteps;
  final String? note;

  const ChallengeDayProgress({
    required this.dayNumber,
    required this.date,
    required this.status,
    this.steps,
    this.targetSteps = 10000,
    this.note,
  });

  bool get isCompleted => status == ChallengeDayStatus.completed;
  bool get isInProgress => status == ChallengeDayStatus.inProgress;
  bool get isMissed => status == ChallengeDayStatus.missed;
  bool get isUpcoming => status == ChallengeDayStatus.upcoming;
  bool get isUnverified => status == ChallengeDayStatus.unverified;

  String get formattedSteps {
    if (steps == null) return 'No data';
    return steps!.toString().replaceAllMapped(
          RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
          (Match m) => '${m[1]},',
        );
  }

  String get formattedTarget {
    return targetSteps.toString().replaceAllMapped(
          RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
          (Match m) => '${m[1]},',
        );
  }

  String get statusLabel => switch (status) {
        ChallengeDayStatus.completed => 'Completed',
        ChallengeDayStatus.inProgress => 'In Progress',
        ChallengeDayStatus.missed => 'Missed',
        ChallengeDayStatus.upcoming => 'Upcoming',
        ChallengeDayStatus.unverified => 'Unverified',
      };

  String get explanation => switch (status) {
        ChallengeDayStatus.completed =>
          'Target achieved — $formattedSteps / $formattedTarget steps',
        ChallengeDayStatus.inProgress =>
          'Today\'s progress — $formattedSteps / $formattedTarget steps',
        ChallengeDayStatus.missed =>
          'Daily target missed — $formattedSteps / $formattedTarget steps',
        ChallengeDayStatus.upcoming =>
          'This challenge day has not started yet.',
        ChallengeDayStatus.unverified =>
          'Progress is unavailable. This day has not been verified.',
      };
}

/// Summary metrics computed from a list of challenge day records
class ChallengeProgressSummary {
  final int totalDays;
  final int currentDayNumber;
  final int completedDaysCount;
  final int currentStreak;
  final double overallProgress;
  final int todaySteps;
  final double todayProgress;
  final bool isTodayCompleted;
  final bool hasStrictFailure;
  final ChallengeDayProgress? firstMissedDay;
  final bool hasUnverifiedDays;
  final DateTime startDate;
  final DateTime endDate;

  const ChallengeProgressSummary({
    required this.totalDays,
    required this.currentDayNumber,
    required this.completedDaysCount,
    required this.currentStreak,
    required this.overallProgress,
    required this.todaySteps,
    required this.todayProgress,
    required this.isTodayCompleted,
    required this.hasStrictFailure,
    this.firstMissedDay,
    required this.hasUnverifiedDays,
    required this.startDate,
    required this.endDate,
  });
}
