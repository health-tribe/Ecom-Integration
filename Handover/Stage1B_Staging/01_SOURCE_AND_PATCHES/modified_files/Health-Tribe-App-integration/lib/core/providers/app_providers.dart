import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:healthtribe_care_intelligence/healthtribe_care_intelligence.dart';
import 'package:health_tribe_app/core/config/env.dart';
import 'package:health_tribe_app/core/orchestration/auth_flow_orchestrator.dart';
import 'package:health_tribe_app/core/orchestration/home_orchestrator.dart';
import 'package:health_tribe_app/core/services/auth_provider.dart';
import 'package:health_tribe_app/core/services/health_provider.dart';
import 'package:health_tribe_app/core/services/health_sync_service.dart';
import 'package:health_tribe_app/core/services/ml/host_speech_to_text_adapter.dart';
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

/// Production-safe master feature flags for Customer Care Intelligence ONLY.
/// Defaults to disabled (`masterEnabled: false`) until host rollout approval.
/// Shared ML recognition consumers (Nutrition, Voice, Health Docs) are governed
/// independently by `SharedRuntimeFlags` so disabling Care never blocks them.
const bool _qaEnableCareIntelligence = bool.fromEnvironment(
  'ENABLE_CARE_INTELLIGENCE',
  defaultValue: false,
);

final careIntelligenceFeatureFlagsProvider =
    Provider<CareIntelligenceFeatureFlags>(
      (ref) => !Env.isProd && _qaEnableCareIntelligence
          ? CareIntelligenceFeatureFlags.allEnabled
          : CareIntelligenceFeatureFlags.productionDisabled,
    );

/// Single app-root shared on-device ML runtime consumed across features.
final sharedMlServiceProvider = Provider<SharedMlService>((ref) {
  final service = SharedMlService(
    sharedFlags: SharedRuntimeFlags.allEnabled,
    languageAdapter: MlKitLanguageIdAdapter(),
    ocrAdapter: MlKitTextRecognitionAdapter(),
    barcodeAdapter: MlKitBarcodeScannerAdapter(),
    speechToTextAdapter: HostSpeechToTextAdapter(),
  );
  ref.onDispose(() {
    service.dispose();
  });
  return service;
});

