import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/features/challenges/models/challenge_model.dart';
import 'package:health_tribe_app/features/challenges/services/challenges_coordinator.dart';
import 'package:health_tribe_app/features/challenges/services/challenge_mock_service.dart';
import 'helpers/seeded_challenges_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('hive_klik_test_');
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

  group('Klik Challenge Integration - Account Isolation & Durability', () {
    late SeededChallengesRepository repository;
    late ChallengesCoordinator coordinator;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      repository = SeededChallengesRepository(initialAccountId: 'user_alpha');
      coordinator = ChallengesCoordinator(repository: repository);
      await coordinator.ensureInitialized();
      await coordinator.setAuthState(isAuthenticated: true, accountId: 'user_alpha');
    });

    test('1. Account Isolation: Persists progress per-account and wipes memory on logout', () async {
      // Enroll in challenge_snap_meal for user_alpha
      final enrollment = await coordinator.enrollInChallenge(challengeId: 'challenge_snap_meal');
      expect(enrollment, isNotNull);
      expect(coordinator.isEnrolled('challenge_snap_meal'), isTrue);

      // Verify today record before save
      final today = DateTime.now();
      final success = await coordinator.recordConfirmedMealSave(
        originatingAccountId: 'user_alpha',
        challengeId: 'challenge_snap_meal',
        enrollmentId: enrollment!.id,
        mealDate: today,
        source: 'ai_scan',
        saveGroupId: 'grp_test_1',
        diaryEntryIds: ['grp_test_1_item_0'],
      );
      expect(success, isTrue);

      final current = coordinator.getEnrollment('challenge_snap_meal');
      expect(current?.completedDaysCount, 1);
      expect(current?.currentStreak, 1);

      // Logout user_alpha
      await coordinator.setAuthState(isAuthenticated: false);

      // In-memory state must be empty and mock service reset
      expect(coordinator.isAuthenticated, isFalse);
      expect(coordinator.currentAccountId, isNull);
      expect(coordinator.enrollments.isEmpty, isTrue);
      expect(coordinator.primaryActiveEnrollment, isNull);
      expect(ChallengeMockService.hasAcceptedMockChallenge, isFalse);
      expect(ChallengeMockService.currentMockChallenge, isNull);

      // Writes while unauthenticated must throw StateError
      expect(
        () => repository.saveEnrollment(current!),
        throwsStateError,
      );

      // Re-login user_alpha: progress must be fully restored from scoped store
      await coordinator.setAuthState(isAuthenticated: true, accountId: 'user_alpha');
      expect(coordinator.isAuthenticated, isTrue);
      expect(coordinator.isEnrolled('challenge_snap_meal'), isTrue);
      final restored = coordinator.getEnrollment('challenge_snap_meal');
      expect(restored?.completedDaysCount, 1);

      // Login user_beta: must NOT see user_alpha's enrollment
      await coordinator.setAuthState(isAuthenticated: true, accountId: 'user_beta');
      expect(coordinator.currentAccountId, 'user_beta');
      expect(coordinator.isEnrolled('challenge_snap_meal'), isFalse);
    });

    test('2. In-flight Account Guard: Rejects save when account changes before commit', () async {
      final alphaEnrollment = await coordinator.enrollInChallenge(challengeId: 'challenge_snap_meal');
      expect(alphaEnrollment, isNotNull);

      // Meal capture started under user_alpha, but user switches to user_beta mid-flight
      final capturedAccountId = 'user_alpha';
      final capturedEnrollmentId = alphaEnrollment!.id;
      await coordinator.setAuthState(isAuthenticated: true, accountId: 'user_beta');

      final success = await coordinator.recordConfirmedMealSave(
        originatingAccountId: capturedAccountId,
        challengeId: 'challenge_snap_meal',
        enrollmentId: capturedEnrollmentId,
        mealDate: DateTime.now(),
        source: 'ai_scan',
        saveGroupId: 'grp_switch_1',
        diaryEntryIds: ['grp_switch_1_item_0'],
      );

      expect(success, isFalse, reason: 'In-flight save for user_alpha must be rejected under user_beta session');
    });

    test('3. Idempotency: Duplicate save on same calendar date prevents double credit', () async {
      await coordinator.enrollInChallenge(challengeId: 'challenge_snap_meal');

      final mealDate = DateTime.now();

      final enrollment = coordinator.getEnrollment('challenge_snap_meal')!;

      // First meal save of the day
      final firstSave = await coordinator.recordConfirmedMealSave(
        originatingAccountId: 'user_alpha',
        challengeId: 'challenge_snap_meal',
        enrollmentId: enrollment.id,
        mealDate: mealDate,
        source: 'ai_scan',
        saveGroupId: 'grp_lunch',
        diaryEntryIds: ['grp_lunch_item_0', 'grp_lunch_item_1'],
      );
      expect(firstSave, isTrue);
      expect(coordinator.getEnrollment('challenge_snap_meal')?.completedDaysCount, 1);

      // Second meal save on the exact same calendar day (e.g. Dinner)
      final secondSave = await coordinator.recordConfirmedMealSave(
        originatingAccountId: 'user_alpha',
        challengeId: 'challenge_snap_meal',
        enrollmentId: enrollment.id,
        mealDate: mealDate,
        source: 'ai_scan',
        saveGroupId: 'grp_dinner',
        diaryEntryIds: ['grp_dinner_item_0'],
      );
      expect(secondSave, isFalse, reason: 'Same calendar day must not award duplicate credit');
      expect(coordinator.getEnrollment('challenge_snap_meal')?.completedDaysCount, 1);
    });

    test('4. Strict Filters: Non-snap challenges and non-AI sources are ignored', () async {
      await coordinator.enrollInChallenge(challengeId: 'challenge_snap_meal');

      final enrollment = coordinator.getEnrollment('challenge_snap_meal')!;

      // Attempt to credit with non-ai source (e.g. manual text log)
      final manualSave = await coordinator.recordConfirmedMealSave(
        originatingAccountId: 'user_alpha',
        challengeId: 'challenge_snap_meal',
        enrollmentId: enrollment.id,
        mealDate: DateTime.now(),
        source: 'manual',
        saveGroupId: 'grp_manual',
        diaryEntryIds: ['item_1'],
      );
      expect(manualSave, isFalse);

      // Attempt to credit a different challenge ID through confirmed meal path
      final wrongChallengeSave = await coordinator.recordConfirmedMealSave(
        originatingAccountId: 'user_alpha',
        challengeId: 'challenge_walking_10k',
        enrollmentId: enrollment.id,
        mealDate: DateTime.now(),
        source: 'ai_scan',
        saveGroupId: 'grp_walk',
        diaryEntryIds: ['item_1'],
      );
      expect(wrongChallengeSave, isFalse);

      expect(coordinator.getEnrollment('challenge_snap_meal')?.completedDaysCount, 0);
    });

    test('5. Multi-Day Completion & 120 TP Grand Bonus on 100%', () async {
      await coordinator.enrollInChallenge(challengeId: 'challenge_snap_meal');
      final enrollment = coordinator.getEnrollment('challenge_snap_meal')!;

      // Complete all 7 days of the challenge
      for (int i = 0; i < enrollment.challenge.totalDays; i++) {
        final recordDate = enrollment.dailyRecords[i].date;
        final res = await coordinator.recordConfirmedMealSave(
          originatingAccountId: 'user_alpha',
          challengeId: 'challenge_snap_meal',
          enrollmentId: enrollment.id,
          mealDate: recordDate,
          source: 'ai_scan',
          saveGroupId: 'grp_day_$i',
          diaryEntryIds: ['item_$i'],
        );
        expect(res, isTrue);
      }

      final completedEnrollment = coordinator.getEnrollment('challenge_snap_meal')!;
      expect(completedEnrollment.completedDaysCount, enrollment.challenge.totalDays);
      expect(completedEnrollment.progressRatio, 1.0);
      expect(completedEnrollment.isCompleted, isTrue);

      // Verify the 120 TP grand bonus was recorded in the ledger
      final completionKey = 'challenge_completion_challenge_snap_meal';
      expect(coordinator.awardedTransactionKeys.contains(completionKey), isTrue);
    });

    test('6. Unscoped Legacy Key Exclusion', () async {
      // Simulate legacy unscoped key existing in SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('healthtribe_challenge_enrollments', '{"legacy": true}');

      // Authenticate as a new account
      await coordinator.setAuthState(isAuthenticated: true, accountId: 'user_gamma');

      // Legacy key must not be read as user_gamma enrollments
      expect(coordinator.isEnrolled('legacy'), isFalse);

      // Legacy key in SharedPreferences must remain untouched
      expect(prefs.getString('healthtribe_challenge_enrollments'), '{"legacy": true}');
    });

    test('7. Un-enrolled Saves: Saves without active matching enrollment never credit challenge', () async {
      final enrollment = await coordinator.enrollInChallenge(challengeId: 'challenge_snap_meal');
      expect(enrollment, isNotNull);

      // Attempt to credit with mismatched enrollmentId
      final mismatchedSave = await coordinator.recordConfirmedMealSave(
        originatingAccountId: 'user_alpha',
        challengeId: 'challenge_snap_meal',
        enrollmentId: 'wrong_enrollment_id',
        mealDate: DateTime.now(),
        source: 'ai_scan',
        saveGroupId: 'grp_mismatch',
        diaryEntryIds: ['item_mismatch'],
      );
      expect(mismatchedSave, isFalse);
      expect(coordinator.getEnrollment('challenge_snap_meal')?.completedDaysCount, 0);
    });
  });
}
