import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/features/challenges/domain/models/challenge_widget_config.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/widget_setup/challenge_streak_widget_preview.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/widget_setup/phone_preview_stage.dart';
import 'package:health_tribe_app/features/challenges/providers/widget_setup_provider.dart';

/// Reusable, state-managed Widget Setup flow for both iOS (3-step guide)
/// and Android (1-tap pin + confirmation).
class WidgetSetupScreen extends ConsumerWidget {
  final WidgetSetupArgs args;

  const WidgetSetupScreen({super.key, required this.args});

  static Future<void> open(
    BuildContext context, {
    required DiscoverChallenge challenge,
    double? currentValue,
    double? targetValue,
    int currentDay = 1,
    String? rewardText,
    TargetPlatform? platformOverride,
  }) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => WidgetSetupScreen(
          args: WidgetSetupArgs(
            challenge: challenge,
            currentValue: currentValue,
            targetValue: targetValue,
            currentDay: currentDay,
            rewardText: rewardText,
            platformOverride: platformOverride,
          ),
        ),
      ),
    );
  }

  static const Color _androidButtonGreen = Color(0xFF0B5E2E);
  static const Color _iosButtonGreen = Color(0xFF0FB157);
  static const Color _segmentActive = Color(0xFF0B5E2E);
  static const Color _segmentInactive = Color(0xFFE5E7EB);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(widgetSetupProvider(args));
    final notifier = ref.read(widgetSetupProvider(args).notifier);

    final _StepCopy copy = _copyForState(state);
    final Color ctaColor =
        state.isIos ? _iosButtonGreen : _androidButtonGreen;

    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            children: [
              const SizedBox(height: 8),
              _buildTopBar(context, state, notifier),
              if (state.isIos && !state.isAdded) ...[
                const SizedBox(height: 10),
                _buildSegmentedIndicator(state.currentStep, state.totalSteps),
              ],
              const SizedBox(height: 16),
              Text(
                copy.headline,
                textAlign: TextAlign.center,
                style: GoogleFonts.dmSans(
                  color: const Color(0xFF111827),
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                copy.subtitle,
                textAlign: TextAlign.center,
                style: GoogleFonts.dmSans(
                  color: const Color(0xFF6B7280),
                  fontSize: 13.5,
                  fontWeight: FontWeight.w400,
                ),
              ),
              const SizedBox(height: 20),
              Expanded(
                child: PhonePreviewStage(
                  config: state.config,
                  isIos: state.isIos,
                  iosStep: state.currentStep,
                  isAdded: state.isAdded,
                  caption: copy.stageCaption,
                ),
              ),
              if (state.errorMessage != null) ...[
                const SizedBox(height: 8),
                Text(
                  state.errorMessage!,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.dmSans(
                    color: const Color(0xFFB91C1C),
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton(
                  onPressed: state.isPinning
                      ? null
                      : () {
                          if (state.isAdded) {
                            Navigator.of(context).pop();
                          } else {
                            notifier.requestAddWidget();
                          }
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: ctaColor,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: state.isPinning
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: Colors.white,
                          ),
                        )
                      : Text(
                          copy.ctaLabel,
                          style: GoogleFonts.dmSans(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(
    BuildContext context,
    WidgetSetupState state,
    WidgetSetupNotifier notifier,
  ) {
    final bool showBack =
        state.isIos && state.currentStep > 0 && !state.isAdded;
    return Row(
      children: [
        GestureDetector(
          onTap: () {
            if (showBack) {
              notifier.previousStep();
            } else {
              Navigator.of(context).pop();
            }
          },
          child: Container(
            width: 36,
            height: 36,
            decoration: const BoxDecoration(
              color: Color(0xFFF3F4F6),
              shape: BoxShape.circle,
            ),
            child: Icon(
              showBack ? Icons.arrow_back_rounded : Icons.close_rounded,
              size: 18,
              color: const Color(0xFF111827),
            ),
          ),
        ),
        Expanded(
          child: Text(
            'Widget setup',
            textAlign: TextAlign.center,
            style: GoogleFonts.dmSans(
              color: const Color(0xFF111827),
              fontSize: 15.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: 36),
      ],
    );
  }

  Widget _buildSegmentedIndicator(int currentStep, int totalSteps) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List.generate(totalSteps, (index) {
        final bool active = index <= currentStep;
        return Container(
          width: 26,
          height: 4,
          margin: EdgeInsets.only(right: index < totalSteps - 1 ? 6 : 0),
          decoration: BoxDecoration(
            color: active ? _segmentActive : _segmentInactive,
            borderRadius: BorderRadius.circular(2),
          ),
        );
      }),
    );
  }

  _StepCopy _copyForState(WidgetSetupState state) {
    if (state.isAdded) {
      return _StepCopy(
        headline: state.pinNotSupported ? 'Add widget manually' : 'Widget added',
        subtitle: state.pinNotSupported
            ? 'Long-press your Home Screen to place ${state.config.widgetDisplayName}.'
            : 'Find ${state.config.widgetDisplayName} on your Home Screen.',
        stageCaption: '${state.config.widgetDisplayName} on Home Screen',
        ctaLabel: 'Done',
      );
    }
    if (!state.isIos) {
      return const _StepCopy(
        headline: 'Add your widget in one tap',
        subtitle: 'Tap Add widget. Confirm if prompted.',
        stageCaption: 'Home Screen preview',
        ctaLabel: 'Add widget',
      );
    }
    switch (state.currentStep) {
      case 0:
        return const _StepCopy(
          headline: 'Press and hold',
          subtitle: 'On Home Screen, hold an empty spot.',
          stageCaption: 'Home Screen',
          ctaLabel: 'Next',
        );
      case 1:
        return const _StepCopy(
          headline: 'Open the widget picker',
          subtitle: 'Tap Edit, then Add Widget.',
          stageCaption: 'Edit menu',
          ctaLabel: 'Next',
        );
      default:
        return _StepCopy(
          headline: 'Add ${state.config.widgetDisplayName}',
          subtitle: 'Select it, then tap Add Widget.',
          stageCaption: 'Widget picker',
          ctaLabel: 'Done',
        );
    }
  }
}

class _StepCopy {
  final String headline;
  final String subtitle;
  final String stageCaption;
  final String ctaLabel;

  const _StepCopy({
    required this.headline,
    required this.subtitle,
    required this.stageCaption,
    required this.ctaLabel,
  });
}

/// Post-join popup prompting the user to add the challenge-specific widget
/// right after they join a challenge.
class AddChallengeWidgetPopup extends StatelessWidget {
  final ChallengeWidgetConfig config;
  final VoidCallback onAddWidget;
  final VoidCallback onSkip;

  const AddChallengeWidgetPopup({
    super.key,
    required this.config,
    required this.onAddWidget,
    required this.onSkip,
  });

  static Future<void> showAfterLocalJoin(
    BuildContext context, {
    required String accountId,
    required DiscoverChallenge challenge,
    required bool Function() isActive,
    required double currentValue,
    int currentDay = 1,
    String? promptId,
    String? statusText,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;

    try {
      final id = promptId ?? challenge.id;
      final prompted = await WidgetSetupPromptStore.hasPrompted(accountId, id);
      if (prompted || !context.mounted || !isActive()) return;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      await WidgetSetupPromptStore.markPrompted(accountId, id);
      if (!context.mounted || !isActive()) return;
      await show(
        context,
        challenge: challenge,
        currentValue: currentValue,
        currentDay: currentDay,
        rewardText: statusText,
      );
    } catch (error) {
      debugPrint('Could not open challenge widget setup: $error');
    }
  }

  static Future<void> show(
    BuildContext context, {
    required DiscoverChallenge challenge,
    double? currentValue,
    double? targetValue,
    int currentDay = 1,
    String? rewardText,
  }) async {
    final config = ChallengeWidgetConfig.fromChallenge(
      challenge,
      currentValue: currentValue,
      targetValue: targetValue,
      currentDay: currentDay,
      rewardText: rewardText,
    );

    final bool? shouldOpenSetup = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (dialogCtx) => AddChallengeWidgetPopup(
        config: config,
        onAddWidget: () => Navigator.of(dialogCtx).pop(true),
        onSkip: () => Navigator.of(dialogCtx).pop(false),
      ),
    );

    if (shouldOpenSetup == true && context.mounted) {
      await WidgetSetupScreen.open(
        context,
        challenge: challenge,
        currentValue: currentValue,
        targetValue: targetValue,
        currentDay: currentDay,
        rewardText: rewardText,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Add to Home screen',
              textAlign: TextAlign.center,
              style: GoogleFonts.dmSans(
                color: const Color(0xFF111827),
                fontSize: 19,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Track ${config.challengeTitle} right from your Home Screen.',
              textAlign: TextAlign.center,
              style: GoogleFonts.dmSans(
                color: const Color(0xFF6B7280),
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFEEF7F1),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                children: [
                  ChallengeStreakWidgetPreview(config: config),
                  const SizedBox(height: 8),
                  Text(
                    config.widgetDisplayName,
                    style: GoogleFonts.dmSans(
                      color: const Color(0xFF111827),
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: onSkip,
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xFF0E6B38),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                    ),
                    child: Text(
                      'Not now',
                      style: GoogleFonts.dmSans(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: ElevatedButton(
                    onPressed: onAddWidget,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF0B5E2E),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                    ),
                    child: Text(
                      'Add widget',
                      style: GoogleFonts.dmSans(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
