import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/core/theme/app_text_styles.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/full_camera_screen.dart';
import 'package:health_tribe_app/features/rewards/widgets/reward_coin_image.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Modal bottom sheet for Challenge 1: "Try KLIK & Earn Reward".
/// Uses the app's official design system tokens (AppColors, AppTextStyles).
class TryKlikRewardSheet extends StatelessWidget {
  final String title;
  final String subtitle;
  final int rewardPoints;
  final String? challengeId;
  final VoidCallback? onTryNowCompleted;

  const TryKlikRewardSheet({
    super.key,
    this.title = 'Try KLIK & Earn\nReward',
    this.subtitle = 'Snap meals with KLIK AI camera and earn rewards',
    this.rewardPoints = 120,
    this.challengeId,
    this.onTryNowCompleted,
  });

  static bool _hasPromptedToday = false;
  static const String _promptDatePrefsKey = 'klik_daily_meal_prompt_date';

  static String _todayDateKey() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  /// Resets in-memory and persisted daily prompt state (e.g. on logout/account switch).
  static Future<void> resetDailyPrompt() async {
    _hasPromptedToday = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_promptDatePrefsKey);
    } catch (_) {}
  }

  /// Shows the promo sheet as a modal bottom sheet with optional dynamic parameters
  static Future<bool?> show(
    BuildContext context, {
    String? title,
    String? subtitle,
    int? rewardPoints,
    String? challengeId,
    VoidCallback? onTryNowCompleted,
  }) async {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => MediaQuery.removePadding(
        context: ctx,
        removeTop: true,
        child: TryKlikRewardSheet(
          title: title ?? 'Try KLIK & Earn\nReward',
          subtitle: subtitle ?? 'Snap meals with KLIK AI camera and earn rewards',
          rewardPoints: rewardPoints ?? 120,
          challengeId: challengeId,
          onTryNowCompleted: onTryNowCompleted,
        ),
      ),
    );
  }

  /// Automatically presents the sheet once per calendar day across restarts.
  static Future<void> showDailyMealReminderIfNeeded(BuildContext context) async {
    if (_hasPromptedToday) return;
    _hasPromptedToday = true;

    final todayKey = _todayDateKey();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(_promptDatePrefsKey) == todayKey) {
        return;
      }
      await prefs.setString(_promptDatePrefsKey, todayKey);
    } catch (_) {}

    if (!context.mounted) return;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => MediaQuery.removePadding(
        context: ctx,
        removeTop: true,
        child: const TryKlikRewardSheet(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final maxHeight = mediaQuery.size.height * 0.90;

    return Container(
      constraints: BoxConstraints(maxHeight: maxHeight),
      decoration: const BoxDecoration(
        color: AppColors.neutral100,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        child: SingleChildScrollView(
          padding: EdgeInsets.zero,
          physics: const ClampingScrollPhysics(),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Top Meal Challenge Image with Overlay Controls
              _buildChallengeImage(context),

              // White Content Section
              Padding(
                padding: EdgeInsets.fromLTRB(
                  24,
                  18,
                  24,
                  mediaQuery.viewPadding.bottom + 16,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Heading matching user's design
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: GoogleFonts.dmSans(
                        fontWeight: FontWeight.w800,
                        color: AppColors.pblack500,
                        fontSize: 24,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 8),

                    // Subtitle
                    Text(
                      subtitle,
                      textAlign: TextAlign.center,
                      style: GoogleFonts.dmSans(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w400,
                        color: AppColors.neutral600,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 22),

                    // Button 1: "Try Now" (Green from AppColors.green200 / #008744)
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: ElevatedButton(
                        onPressed: () async {
                          final navigator = Navigator.of(context);
                          final hasChallenge =
                              challengeId != null && challengeId!.trim().isNotEmpty;
                          navigator.pop(true);
                          // Navigate to KLIK Camera in Food mode
                          await navigator.push(
                            MaterialPageRoute(
                              builder: (_) => FullCameraScreen(
                                initToHealth: false,
                                returnOnMealLogged: hasChallenge,
                                activeChallengeId: hasChallenge ? challengeId : null,
                              ),
                            ),
                          );
                          onTryNowCompleted?.call();
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.green200,
                          foregroundColor: AppColors.neutral100,
                          elevation: 0,
                          shadowColor: Colors.transparent,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(28),
                          ),
                        ),
                        child: Text(
                          'Try Now',
                          style: GoogleFonts.dmSans(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: AppColors.neutral100,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Button 2: "Remind me later" (Outlined using AppColors palette)
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: OutlinedButton(
                        onPressed: () {
                          Navigator.of(context).pop(false);
                        },
                        style: OutlinedButton.styleFrom(
                          backgroundColor: AppColors.neutral100,
                          foregroundColor: AppColors.pblack400,
                          elevation: 0,
                          shadowColor: Colors.transparent,
                          side: const BorderSide(
                            color: AppColors.linegrey300,
                            width: 1.5,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(28),
                          ),
                        ),
                        child: Text(
                          'Remind me later',
                          style: GoogleFonts.dmSans(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: AppColors.pblack400,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildChallengeImage(BuildContext context) {
    return Stack(
      children: [
        Image.asset(
          'assets/images/klik_challenge.png',
          width: double.infinity,
          fit: BoxFit.fitWidth,
          alignment: Alignment.topCenter,
          errorBuilder: (context, error, stackTrace) {
            return Container(
              height: 240,
              color: AppColors.neutral200,
              alignment: Alignment.center,
              child: const Icon(
                Icons.restaurant_rounded,
                size: 64,
                color: AppColors.neutral600,
              ),
            );
          },
        ),

        // Top-Right: 'X' Close Button overlaying the image
        Positioned(
          top: 14,
          right: 14,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => Navigator.of(context).pop(),
              borderRadius: BorderRadius.circular(20),
              child: Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.55),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white.withOpacity(0.35), width: 1),
                ),
                alignment: Alignment.center,
                child: const Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ),

          if (rewardPoints > 0)
            Positioned(
              top: 14,
              left: 14,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.75),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFFF59E0B), width: 1.2),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const RewardCoinImage.gold(
                      width: 16,
                      height: 16,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      '+$rewardPoints TP',
                      style: GoogleFonts.dmSans(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFFFBBF24),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
  }
}
