import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/features/challenges/models/challenge_model.dart';
import 'package:health_tribe_app/features/challenges/services/challenges_coordinator.dart';

import 'package:health_tribe_app/features/challenges/services/challenges_repository.dart';

/// Riverpod provider for the ChallengesRepository (interchangeable Local / Remote).
final challengesRepositoryProvider = Provider<ChallengesRepository>((ref) {
  return RemoteChallengesRepository(
    localFallback: LocalChallengesRepository(initialAccountId: null),
  );
});

/// Riverpod provider for the central ChallengesCoordinator.
final challengesCoordinatorProvider = ChangeNotifierProvider<ChallengesCoordinator>(
  (ref) {
    final repo = ref.watch(challengesRepositoryProvider);
    return ChallengesCoordinator(
      repository: repo,
      initialAuthenticated: false,
      initialAccountId: null,
    );
  },
);

/// Exposes the live challenge catalog.
final unifiedCatalogProvider = Provider<List<UnifiedChallenge>>((ref) {
  final coordinator = ref.watch(challengesCoordinatorProvider);
  return coordinator.catalog;
});

/// Exposes all user enrollments mapped by challengeId.
final allEnrollmentsProvider = Provider<Map<String, ChallengeEnrollment>>((ref) {
  final coordinator = ref.watch(challengesCoordinatorProvider);
  return coordinator.enrollments;
});

/// Exposes the primary active enrollment for MyBoard / Profile.
final primaryActiveEnrollmentProvider = Provider<ChallengeEnrollment?>((ref) {
  final coordinator = ref.watch(challengesCoordinatorProvider);
  return coordinator.primaryActiveEnrollment;
});

/// Family provider checking if a specific challenge is enrolled.
final isChallengeEnrolledProvider = Provider.family<bool, String>((ref, challengeId) {
  final coordinator = ref.watch(challengesCoordinatorProvider);
  return coordinator.isEnrolled(challengeId);
});

/// Family provider fetching enrollment for a specific challenge.
final challengeEnrollmentProvider =
    Provider.family<ChallengeEnrollment?, String>((ref, challengeId) {
  final coordinator = ref.watch(challengesCoordinatorProvider);
  return coordinator.getEnrollment(challengeId);
});

/// Exposes all currently active enrollments (for multi-challenge support in Profile).
final activeEnrollmentsListProvider = Provider<List<ChallengeEnrollment>>((ref) {
  final coordinator = ref.watch(challengesCoordinatorProvider);
  return coordinator.enrollments.values.where((e) => e.isActive).toList();
});
