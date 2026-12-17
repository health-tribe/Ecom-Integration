import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/services/nutrition_service.dart';
import 'package:health_tribe_app/features/challenges/providers/official_challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/services/official_challenges_service.dart';
import 'package:health_tribe_app/features/rewards/providers/tribe_rewards_provider.dart';
import 'package:health_tribe_app/features/rewards/providers/wallet_provider.dart';

/// Refreshes diary, official challenge progress/rewards, wallet, and XP
/// providers after a confirmed grouped meal or selfie-post mutation.
Future<void> refreshAfterConfirmedMealMutation(
  WidgetRef ref, {
  String? challengeId,
}) async {
  NutritionService.diaryRevision.value++;
  invalidateWalletAfterConversion(ref);
  try {
    unawaited(ref.read(tribeRewardsProvider.notifier).loadSummary(forceRefresh: true));
  } catch (_) {}

  final official = ref.read(officialChallengesProvider.notifier);
  try {
    await official.refreshAfterActivitySync(
      challengeId: challengeId != null && OfficialChallengesService.isValidUuid(challengeId)
          ? challengeId
          : null,
    );
    if (challengeId != null && OfficialChallengesService.isValidUuid(challengeId)) {
      unawaited(official.loadProgress(challengeId, forceRefresh: true));
      unawaited(official.loadRewards(challengeId, forceRefresh: true));
    }
  } catch (_) {}
}
