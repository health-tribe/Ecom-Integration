import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:home_widget/home_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/features/challenges/domain/models/challenge_widget_config.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';

/// Arguments to initialize [widgetSetupProvider].
@immutable
class WidgetSetupArgs {
  final DiscoverChallenge challenge;
  final double? currentValue;
  final double? targetValue;
  final int currentDay;
  final String? rewardText;
  final TargetPlatform? platformOverride;

  const WidgetSetupArgs({
    required this.challenge,
    this.currentValue,
    this.targetValue,
    this.currentDay = 1,
    this.rewardText,
    this.platformOverride,
  });

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is WidgetSetupArgs &&
        other.challenge.id == challenge.id &&
        other.currentValue == currentValue &&
        other.targetValue == targetValue &&
        other.currentDay == currentDay &&
        other.rewardText == rewardText &&
        other.platformOverride == platformOverride;
  }

  @override
  int get hashCode => Object.hash(
        challenge.id,
        currentValue,
        targetValue,
        currentDay,
        rewardText,
        platformOverride,
      );
}

@immutable
class WidgetSetupState {
  final ChallengeWidgetConfig config;
  final TargetPlatform platform;
  final int currentStep;
  final bool isPinning;
  final bool isAdded;
  final bool pinNotSupported;
  final String? errorMessage;

  const WidgetSetupState({
    required this.config,
    required this.platform,
    this.currentStep = 0,
    this.isPinning = false,
    this.isAdded = false,
    this.pinNotSupported = false,
    this.errorMessage,
  });

  bool get isIos => platform == TargetPlatform.iOS;
  int get totalSteps => isIos ? 3 : 1;
  bool get isLastStep => currentStep >= totalSteps - 1;

  WidgetSetupState copyWith({
    ChallengeWidgetConfig? config,
    TargetPlatform? platform,
    int? currentStep,
    bool? isPinning,
    bool? isAdded,
    bool? pinNotSupported,
    String? errorMessage,
    bool clearError = false,
  }) {
    return WidgetSetupState(
      config: config ?? this.config,
      platform: platform ?? this.platform,
      currentStep: currentStep ?? this.currentStep,
      isPinning: isPinning ?? this.isPinning,
      isAdded: isAdded ?? this.isAdded,
      pinNotSupported: pinNotSupported ?? this.pinNotSupported,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class WidgetSetupNotifier extends StateNotifier<WidgetSetupState> {
  WidgetSetupNotifier(WidgetSetupArgs args)
      : super(
          WidgetSetupState(
            config: ChallengeWidgetConfig.fromChallenge(
              args.challenge,
              currentValue: args.currentValue,
              targetValue: args.targetValue,
              currentDay: args.currentDay,
              rewardText: args.rewardText,
            ),
            platform: args.platformOverride ?? defaultTargetPlatform,
          ),
        );

  void nextStep() {
    if (state.isAdded) return;
    if (state.isIos && !state.isLastStep) {
      state = state.copyWith(
        currentStep: state.currentStep + 1,
        clearError: true,
      );
    } else {
      state = state.copyWith(isAdded: true, clearError: true);
    }
  }

  void previousStep() {
    if (state.currentStep > 0 && !state.isAdded) {
      state = state.copyWith(
        currentStep: state.currentStep - 1,
        clearError: true,
      );
    }
  }

  /// Triggers native Android widget pinning (`Add to Home screen`) or
  /// advances/completes the iOS guided flow.
  Future<void> requestAddWidget() async {
    if (state.isPinning || state.isAdded) return;
    if (state.isIos) {
      nextStep();
      return;
    }

    state = state.copyWith(isPinning: true, clearError: true);
    try {
      final supported = await HomeWidget.isRequestPinWidgetSupported() ?? false;
      if (!mounted) return;
      if (!supported) {
        state = state.copyWith(
          isPinning: false,
          pinNotSupported: true,
          isAdded: true,
        );
        return;
      }
      final provider = state.config.androidProviderName;
      Future<bool> isInstalled() async =>
          (await HomeWidget.getInstalledWidgets()).any((widget) {
            final className = widget.androidClassName;
            return className == provider ||
                className?.split('.').last == provider.split('.').last;
          });

      if (await isInstalled()) {
        if (mounted) markAdded();
        return;
      }
      if (!mounted) return;
      await HomeWidget.requestPinWidget(qualifiedAndroidName: provider);
      final deadline = DateTime.now().add(const Duration(seconds: 20));
      while (mounted && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (!mounted) return;
        if (await isInstalled()) {
          if (mounted) markAdded();
          return;
        }
      }
      if (!mounted) return;
      state = state.copyWith(
        isPinning: false,
        errorMessage: 'Confirm placement in your launcher, or add the widget from your Home Screen.',
      );
    } catch (e) {
      if (!mounted) return;
      debugPrint('[WidgetSetupNotifier] requestPinWidget error: $e');
      state = state.copyWith(
        isPinning: false,
        errorMessage: 'Could not open widget pin prompt. Please add it from your Home Screen.',
      );
    }
  }

  void markAdded() {
    state = state.copyWith(isAdded: true, isPinning: false, clearError: true);
  }
}

final widgetSetupProvider = StateNotifierProvider.autoDispose
    .family<WidgetSetupNotifier, WidgetSetupState, WidgetSetupArgs>(
  (ref, args) => WidgetSetupNotifier(args),
);

/// Tracks whether the post-join "Add widget" popup has already been shown
/// for a specific account + challenge so it appears once on join.
class WidgetSetupPromptStore {
  static String _key(String accountId, String challengeId) =>
      'widget_setup_prompted_v1_${accountId}_$challengeId';

  static Future<bool> hasPrompted(String accountId, String challengeId) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_key(accountId, challengeId)) ?? false;
  }

  static Future<void> markPrompted(String accountId, String challengeId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key(accountId, challengeId), true);
  }
}
