import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/features/rewards/providers/tribe_rewards_provider.dart';
import 'package:health_tribe_app/features/rewards/services/tribe_rewards_service.dart';

/// Central coordinator for claiming verified activity rewards across the application.
class TribeRewardsCoordinator {
  TribeRewardsCoordinator._();

  /// Claims an authoritative reward after an activity has completed successfully.
  /// If [context] is provided and mounted, dispatches through Riverpod so the Home
  /// screen animated coin balance triggers on return.
  static Future<void> claimReward({
    BuildContext? context,
    WidgetRef? ref,
    required String activityType, // 'challenge', 'mindscore', 'reset', 'transform', 'series'
    required String activityId,
    required int points,
    String? title,
  }) async {
    // 1. Try WidgetRef if available
    if (ref != null) {
      try {
        await ref.read(tribeRewardsProvider.notifier).recordActivityCompletion(
              activityType: activityType,
              activityId: activityId,
              points: points,
              title: title,
            );
        return;
      } catch (e) {
        debugPrint('[TribeRewardsCoordinator] WidgetRef claim failed: $e');
      }
    }

    // 2. Try ProviderContainer from BuildContext if mounted
    if (context != null && context.mounted) {
      try {
        final container = ProviderScope.containerOf(context, listen: false);
        await container.read(tribeRewardsProvider.notifier).recordActivityCompletion(
              activityType: activityType,
              activityId: activityId,
              points: points,
              title: title,
            );
        return;
      } catch (e) {
        debugPrint('[TribeRewardsCoordinator] ProviderContainer claim failed: $e');
      }
    }

    // 3. Fallback to direct service invocation
    try {
      await TribeRewardsService.claimActivityReward(
        activityType: activityType,
        activityId: activityId,
        points: points,
        title: title,
      );
    } catch (e) {
      debugPrint('[TribeRewardsCoordinator] Direct service claim failed: $e');
    }
  }
}
