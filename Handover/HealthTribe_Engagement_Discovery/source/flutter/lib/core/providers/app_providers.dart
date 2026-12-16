import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/orchestration/auth_flow_orchestrator.dart';
import 'package:health_tribe_app/core/orchestration/home_orchestrator.dart';
import 'package:health_tribe_app/core/services/auth_provider.dart';
import 'package:health_tribe_app/core/services/health_provider.dart';
import 'package:health_tribe_app/core/services/health_sync_service.dart';
import 'package:health_tribe_app/core/providers/follow_provider.dart';
import 'package:health_tribe_app/core/services/compliance/compliance_providers.dart';
import 'package:health_tribe_app/features/stories/providers/story_provider.dart';

export 'package:health_tribe_app/core/providers/follow_provider.dart';

// Riverpod bridge for the existing ChangeNotifier-based app state.
// This lets the app migrate screen by screen without rewriting state classes.
final authFlowOrchestratorProvider = Provider<AuthFlowOrchestrator>(
  (ref) => const AuthFlowOrchestrator(),
);

final authProvider = ChangeNotifierProvider<AuthProvider>(
  (ref) {
    final provider = AuthProvider();
    provider.init(ref);
    return provider;
  },
);

final healthProvider = ChangeNotifierProvider<HealthProvider>(
  (ref) => HealthProvider(),
);

final homeOrchestratorProvider = ChangeNotifierProvider<HomeOrchestrator>(
  (ref) => HomeOrchestrator(),
);

final storyProvider = ChangeNotifierProvider<StoryProvider>(
  (ref) {
    final account = ref.watch(moderationAccountProvider);
    final blockService = ref.watch(userBlockServiceProvider);
    final muteService = ref.watch(userMuteServiceProvider);
    return StoryProvider(
      accountId: account,
      loadBlockedIds: () async =>
          (await blockService.getBlockedUsers()).map((u) => u.userId).toSet(),
      loadMutedIds: () async => await muteService.getMutedUserIds(),
    );
  },
);

final healthSyncServiceProvider = Provider<HealthSyncService>(
  (ref) => HealthSyncService.instance,
);

