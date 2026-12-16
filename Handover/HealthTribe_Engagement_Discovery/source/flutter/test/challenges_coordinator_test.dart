import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/features/challenges/models/challenge_model.dart';
import 'package:health_tribe_app/features/challenges/services/challenges_coordinator.dart';
import 'package:health_tribe_app/features/challenges/services/challenges_repository.dart';
import 'package:health_tribe_app/features/challenges/services/challenge_mock_service.dart';
import 'helpers/challenge_test_fixtures.dart';
import 'helpers/seeded_challenges_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('hive_challenges_test_');
    Hive.init(tempDir.path);
  });

  tearDownAll(() async {
    await Hive.close();
    try {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  group('Unified ChallengesCoordinator Tests', () {
    late SeededChallengesRepository repository;
    late ChallengesCoordinator coordinator;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final walking14 = ChallengeTestFixtures.walking10k(totalDays: 14);
      repository = SeededChallengesRepository(
        catalog: [
          walking14,
          ChallengeTestFixtures.running7Day(),
          ChallengeTestFixtures.snapMeal(),
          ChallengeTestFixtures.stairMaster(),
          ChallengeTestFixtures.habit21Day(),
          ChallengeTestFixtures.sunriseWalk14Day(),
        ],
        initialEnrollments: [
          ChallengeTestFixtures.enrollment(
            challengeId: 'challenge_walking_10k',
            challenge: walking14,
            completedDays: 7,
            currentDay: 8,
          ),
        ],
      );
      coordinator = ChallengesCoordinator(repository: repository);
      await coordinator.ensureInitialized();
    });

    test('Initializes catalog and default active enrollment', () async {
      expect(coordinator.catalog.isNotEmpty, isTrue);
      expect(coordinator.isEnrolled('challenge_walking_10k'), isTrue);
      expect(coordinator.primaryActiveEnrollment, isNotNull);
      expect(coordinator.primaryActiveEnrollment?.challengeId, 'challenge_walking_10k');
    });

    test('Enrollment in another challenge succeeds and is idempotent', () async {
      final enrollment1 = await coordinator.enrollInChallenge(
        challengeId: 'challenge_running_7day',
      );
      expect(enrollment1, isNotNull);
      expect(coordinator.isEnrolled('challenge_running_7day'), isTrue);

      // Idempotent enroll: returns existing enrollment without duplicate
      final enrollment2 = await coordinator.enrollInChallenge(
        challengeId: 'challenge_running_7day',
      );
      expect(enrollment2?.id, enrollment1?.id);
    });

    test('Recording daily steps marks in-progress day completed when target met', () async {
      final before = coordinator.getEnrollment('challenge_walking_10k');
      final completedBefore = before?.completedDaysCount ?? 0;

      // Day 8 target is 10,000 steps; log 10,500 steps
      await coordinator.recordDailySteps(
        challengeId: 'challenge_walking_10k',
        steps: 10500,
      );

      final after = coordinator.getEnrollment('challenge_walking_10k');
      expect(after?.completedDaysCount, completedBefore + 1);
      expect(after?.dailyRecords[7].status, ChallengeDayStatus.completed);
    });

    test('Leaving a challenge removes enrollment correctly', () async {
      expect(coordinator.isEnrolled('challenge_walking_10k'), isTrue);

      await coordinator.leaveChallenge('challenge_walking_10k');
      expect(coordinator.isEnrolled('challenge_walking_10k'), isFalse);
    });

    test('Guarantee 1 & 2: Solo and buddy enrollment retain mode and buddy names', () async {
      final buddyEnrollment = await coordinator.enrollInChallenge(
        challengeId: 'mock-21-day-habit',
        mode: ChallengeParticipationMode.buddy,
        invitedBuddyNames: ['Alex Morgan', 'Sarah Connor'],
      );

      expect(buddyEnrollment, isNotNull);
      expect(buddyEnrollment?.mode, ChallengeParticipationMode.buddy);
      expect(buddyEnrollment?.invitedBuddyNames, ['Alex Morgan', 'Sarah Connor']);

      final saved = coordinator.getEnrollment('mock-21-day-habit');
      expect(saved?.mode, ChallengeParticipationMode.buddy);
      expect(saved?.invitedBuddyNames.length, 2);
    });

    test('Guarantee 3: Progress survives app restarts via repository persistence', () async {
      // Record steps on active challenge
      await coordinator.recordDailySteps(
        challengeId: 'challenge_walking_10k',
        steps: 12000,
      );

      final current = coordinator.getEnrollment('challenge_walking_10k');
      expect(current?.completedDaysCount, 8);

      // Simulate app restart by re-instantiating repository
      final newRepository = SeededChallengesRepository();
      final newCoordinator = ChallengesCoordinator(repository: newRepository);
      await newCoordinator.ensureInitialized();

      final reloaded = newCoordinator.getEnrollment('challenge_walking_10k');
      expect(reloaded, isNotNull);
      expect(reloaded?.challengeId, 'challenge_walking_10k');
      expect(reloaded?.isActive, isTrue);
      expect(reloaded?.completedDaysCount, 8);
    });

    test('Guarantee 4: Tribe Points cannot be awarded twice for same event (Idempotency)', () async {
      // First enrollment creates key
      await coordinator.enrollInChallenge(challengeId: 'challenge_running_7day');
      expect(coordinator.awardedTransactionKeys.contains('enrollment_challenge_running_7day'), isTrue);
      final countBefore = coordinator.awardedTransactionKeys.length;

      // Duplicate enrollment does not re-add key or re-award points
      await coordinator.enrollInChallenge(challengeId: 'challenge_running_7day');
      expect(coordinator.awardedTransactionKeys.length, countBefore);
    });

    test('Guarantee 5: Legacy mock service cannot overwrite newer coordinator state', () async {
      expect(ChallengeMockService.hasAcceptedMockChallenge, isTrue);
      expect(ChallengeMockService.currentMockChallenge?.id, 'challenge_walking_10k');

      // Coordinator leaves challenge -> Legacy mock service is authoritatively cleared
      await coordinator.leaveChallenge('challenge_walking_10k');
      expect(coordinator.isEnrolled('challenge_walking_10k'), isFalse);
      expect(ChallengeMockService.hasAcceptedMockChallenge, isFalse);
      expect(ChallengeMockService.currentMockChallenge, isNull);
    });

    group('Phase 3 Acceptance Tests — Progress & Profile Integration', () {
      test('Scenario 1: Steps reach daily target -> Progress and streaks update consistently', () async {
        final initial = coordinator.getEnrollment('challenge_walking_10k')!;
        expect(initial.completedDaysCount, 7);
        expect(initial.currentStreak, 7);

        // Record steps reaching target (10,000 steps)
        await coordinator.recordDailySteps(
          challengeId: 'challenge_walking_10k',
          steps: 11000,
        );

        final updated = coordinator.getEnrollment('challenge_walking_10k')!;
        expect(updated.completedDaysCount, 8);
        expect(updated.currentStreak, 8);
        expect(updated.dailyRecords[7].status, ChallengeDayStatus.completed);
        expect(updated.dailyRecords[7].measuredSteps, 11000);
      });

      test('Scenario 2: User publishes challenge evidence -> Correct day links to published story', () async {
        await coordinator.linkPublishedStory(
          challengeId: 'challenge_walking_10k',
          dayNumber: 2,
          postId: 'story_post_test_2',
          thumbnailUrl: 'https://images.unsplash.com/test_post_2.jpg',
        );

        final enrollment = coordinator.getEnrollment('challenge_walking_10k')!;
        final day2 = enrollment.dailyRecords.firstWhere((d) => d.dayNumber == 2);
        expect(day2.publishedPostId, 'story_post_test_2');
        expect(day2.publishedThumbnailUrl, 'https://images.unsplash.com/test_post_2.jpg');
        expect(day2.isPosted, isTrue);
      });

      test('Scenario 3: Evidence awaiting review remains unverified until rule satisfied', () async {
        // Submit evidence under pending review
        await coordinator.submitChallengeEvidence(
          challengeId: 'challenge_walking_10k',
          dayNumber: 9,
          mediaUrl: 'https://images.unsplash.com/evidence_day_9.jpg',
          initialStatus: EvidenceReviewStatus.pending,
        );

        var enrollment = coordinator.getEnrollment('challenge_walking_10k')!;
        var day9 = enrollment.dailyRecords.firstWhere((d) => d.dayNumber == 9);
        expect(day9.status, ChallengeDayStatus.unverified);
        expect(day9.publishedThumbnailUrl, 'https://images.unsplash.com/evidence_day_9.jpg');

        // Review approved -> Day becomes completed
        await coordinator.reviewEvidence(
          challengeId: 'challenge_walking_10k',
          dayNumber: 9,
          approved: true,
        );

        enrollment = coordinator.getEnrollment('challenge_walking_10k')!;
        day9 = enrollment.dailyRecords.firstWhere((d) => d.dayNumber == 9);
        expect(day9.status, ChallengeDayStatus.completed);
      });

      test('Scenario 4: User leaves or completes challenge -> Status updates across screens', () async {
        expect(coordinator.isEnrolled('challenge_walking_10k'), isTrue);

        await coordinator.leaveChallenge('challenge_walking_10k');
        expect(coordinator.isEnrolled('challenge_walking_10k'), isFalse);
        expect(coordinator.enrollments.values.where((e) => e.isActive).isEmpty, isTrue);

        // Re-enrolling creates an active enrollment again
        await coordinator.enrollInChallenge(challengeId: 'challenge_walking_10k');
        expect(coordinator.isEnrolled('challenge_walking_10k'), isTrue);
      });

      test('Scenario 5: Duplicate action does not award duplicate Tribe Points', () async {
        const key = 'story_view_reward_test_1';
        expect(coordinator.awardedTransactionKeys.contains(key), isFalse);

        // First action
        coordinator.awardedTransactionKeys; // getter is unmodifiable
        await coordinator.enrollInChallenge(challengeId: 'challenge_running_7day');
        final firstCount = coordinator.awardedTransactionKeys.length;

        // Duplicate action
        await coordinator.enrollInChallenge(challengeId: 'challenge_running_7day');
        expect(coordinator.awardedTransactionKeys.length, firstCount);
      });

      test('Scenario 6: Multiple active challenges retain independent progress and calendar', () async {
        // Currently enrolled in challenge_walking_10k
        expect(coordinator.isEnrolled('challenge_walking_10k'), isTrue);

        // Enroll in second challenge: challenge_running_7day
        await coordinator.enrollInChallenge(challengeId: 'challenge_running_7day');
        expect(coordinator.isEnrolled('challenge_running_7day'), isTrue);

        // Active enrollments now contains both
        final active = coordinator.enrollments.values.where((e) => e.isActive).toList();
        expect(active.length, 2);

        // Progress on running challenge is independent of walking challenge
        final walking = coordinator.getEnrollment('challenge_walking_10k')!;
        final running = coordinator.getEnrollment('challenge_running_7day')!;

        expect(walking.challengeId, 'challenge_walking_10k');
        expect(running.challengeId, 'challenge_running_7day');
        expect(walking.challenge.totalDays, 14);
        expect(running.challenge.totalDays, 7);
        expect(walking.completedDaysCount, isNot(running.completedDaysCount));
      });
    });

    group('Phase 4 Business Rules & Production Guarantees', () {
      test('Strict Missed-Day Policy: Past days with insufficient steps are marked missed and break streak', () async {
        final enrollment = coordinator.getEnrollment('challenge_walking_10k')!;
        expect(enrollment.currentStreak, 7);

        // Simulate evaluation 2 days in the future (day 8 had only 6400 steps)
        final futureDate = DateTime.now().add(const Duration(days: 2));
        await coordinator.evaluateMissedDays(referenceTime: futureDate);

        final evaluated = coordinator.getEnrollment('challenge_walking_10k')!;
        final day8 = evaluated.dailyRecords.firstWhere((d) => d.dayNumber == 8);
        expect(day8.status, ChallengeDayStatus.missed);
        expect(evaluated.currentStreak, 0); // Strict policy resets streak on missed day
      });

      test('Strict Missed-Day Policy: Days with pending unverified evidence are NOT marked missed', () async {
        // Day 9 has pending evidence
        await coordinator.submitChallengeEvidence(
          challengeId: 'challenge_walking_10k',
          dayNumber: 9,
          mediaUrl: 'https://images.unsplash.com/evidence_test_9.jpg',
          initialStatus: EvidenceReviewStatus.pending,
        );

        final futureDate = DateTime.now().add(const Duration(days: 3));
        await coordinator.evaluateMissedDays(referenceTime: futureDate);

        final evaluated = coordinator.getEnrollment('challenge_walking_10k')!;
        final day9 = evaluated.dailyRecords.firstWhere((d) => d.dayNumber == 9);
        expect(day9.status, ChallengeDayStatus.unverified); // Protected from premature failure
      });

      test('Evidence Verification: Rejection allows resubmission and preserves audit history', () async {
        final submitted = await coordinator.submitChallengeEvidence(
          challengeId: 'challenge_walking_10k',
          dayNumber: 10,
          mediaUrl: 'https://images.unsplash.com/evidence_blur.jpg',
          initialStatus: EvidenceReviewStatus.pending,
        );
        expect(submitted, isNotNull);

        // Review rejects evidence
        await coordinator.reviewEvidence(
          challengeId: 'challenge_walking_10k',
          dayNumber: 10,
          approved: false,
          rejectionReason: 'Image is blurry — please resubmit a clear photo',
        );

        var enrollment = coordinator.getEnrollment('challenge_walking_10k')!;
        var day10 = enrollment.dailyRecords.firstWhere((d) => d.dayNumber == 10);
        expect(day10.status, ChallengeDayStatus.unverified);
        expect(day10.note, 'Image is blurry — please resubmit a clear photo');

        // User resubmits with clear photo
        await coordinator.submitChallengeEvidence(
          challengeId: 'challenge_walking_10k',
          dayNumber: 10,
          mediaUrl: 'https://images.unsplash.com/evidence_clear.jpg',
          initialStatus: EvidenceReviewStatus.pending,
        );

        // Review approves resubmission
        await coordinator.reviewEvidence(
          challengeId: 'challenge_walking_10k',
          dayNumber: 10,
          approved: true,
        );

        enrollment = coordinator.getEnrollment('challenge_walking_10k')!;
        day10 = enrollment.dailyRecords.firstWhere((d) => d.dayNumber == 10);
        expect(day10.status, ChallengeDayStatus.completed);
        expect(day10.note, 'Evidence approved and verified!');
      });

      test('Tribe Points Ledger: Idempotent awards and auditable reversals', () async {
        // Award points
        final firstAward = await coordinator.awardTribePointsLedger(
          challengeId: 'challenge_walking_10k',
          eventType: 'daily_completion',
          dayNumber: 11,
          points: 20,
        );
        expect(firstAward, isTrue);

        // Duplicate award is blocked
        final duplicateAward = await coordinator.awardTribePointsLedger(
          challengeId: 'challenge_walking_10k',
          eventType: 'daily_completion',
          dayNumber: 11,
          points: 20,
        );
        expect(duplicateAward, isFalse);

        // Reversal removes idempotency key and allows re-award if needed
        await coordinator.reverseRewardTransaction('daily_completion_challenge_walking_10k_day_11');
        expect(coordinator.awardedTransactionKeys.contains('daily_completion_challenge_walking_10k_day_11'), isFalse);
      });

      test('RemoteChallengesRepository: Seamless fallback to local repository when offline', () async {
        final remoteRepo = RemoteChallengesRepository(localFallback: repository);
        final catalog = await remoteRepo.getCatalog();
        expect(catalog.isNotEmpty, isTrue);
        expect(catalog.any((c) => c.id == 'challenge_walking_10k'), isTrue);

        final enrollments = await remoteRepo.getEnrollments();
        expect(enrollments.isNotEmpty, isTrue);
      });
    });
  });
}

