import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/features/rewards/widgets/reward_coin_image.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/post_video_page.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/story_editor_page.dart';

/// Celebratory bottom sheet displayed after logging a meal.
/// Implements "Yu-hoo! Logged!", "Post & Earn Rewards", friend social proof,
/// and sharing sheet ("Post on wall", "Challenge Board", "Post as Story", "Copy link").
class MealLoggedRewardSheet extends StatefulWidget {
  final File? imageFile;
  final String? mealName;
  final int calories;
  final int protein;
  final int carbs;
  final int fat;
  final int fiber;
  final int coinsEarned;
  final String? challengeId;
  final String? challengeTitle;

  const MealLoggedRewardSheet({
    super.key,
    this.imageFile,
    this.mealName,
    this.calories = 342,
    this.protein = 12,
    this.carbs = 28,
    this.fat = 21,
    this.fiber = 10,
    this.coinsEarned = 0,
    this.challengeId = 'challenge_snap_meal',
    this.challengeTitle = 'Snap Meal with KLIK',
  });

  /// Presents the sheet as a modal bottom sheet
  static Future<String?> show(
    BuildContext context, {
    File? imageFile,
    String? mealName,
    int calories = 342,
    int protein = 12,
    int carbs = 28,
    int fat = 21,
    int fiber = 10,
    int coinsEarned = 0,
    String? challengeId,
    String? challengeTitle,
  }) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withOpacity(0.5),
      builder: (_) => MealLoggedRewardSheet(
        imageFile: imageFile,
        mealName: mealName,
        calories: calories,
        protein: protein,
        carbs: carbs,
        fat: fat,
        fiber: fiber,
        coinsEarned: coinsEarned,
        challengeId: challengeId,
        challengeTitle: challengeTitle,
      ),
    );
  }

  @override
  State<MealLoggedRewardSheet> createState() => _MealLoggedRewardSheetState();
}

class _MealLoggedRewardSheetState extends State<MealLoggedRewardSheet> {
  bool _isShareView = false;
  bool _isCopied = false;

  void _onCopyLink() {
    final shareUrl = 'https://healthtribe.app/challenges/${widget.challengeId ?? "challenge_snap_meal"}';
    Clipboard.setData(ClipboardData(text: shareUrl));
    HapticFeedback.lightImpact();
    setState(() => _isCopied = true);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Link copied to clipboard! 🔗'),
        backgroundColor: Color(0xFF14AE5C),
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: 2),
      ),
    );
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _isCopied = false);
    });
  }

  void _onPostOnWall() {
    Navigator.of(context).pop('post_on_wall');
    if (widget.imageFile != null) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PostVideoPage(
            mediaFiles: [widget.imageFile!],
            initialCaption: 'Logged ${widget.mealName ?? "Meal"}! 🥗',
            initialChallengeId: widget.challengeId,
            initialChallengeTitle: widget.challengeTitle,
          ),
        ),
      );
    }
  }

  void _onPostAsStory() {
    Navigator.of(context).pop('post_as_story');
    if (widget.imageFile != null) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => StoryEditorPage(
            mediaFiles: [widget.imageFile!],
            initialCaption: 'Logged ${widget.mealName ?? "Meal"}! 🥗',
            initialChallengeId: widget.challengeId,
            initialChallengeTitle: widget.challengeTitle,
          ),
        ),
      );
    }
  }

  void _onChallengeBoard() {
    Navigator.of(context).pop('go_to_challenge_board');
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    return Container(
      constraints: BoxConstraints(maxHeight: mediaQuery.size.height * 0.90),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            mediaQuery.viewInsets.bottom + 16,
          ),
          child: AnimatedCrossFade(
            duration: const Duration(milliseconds: 220),
            crossFadeState: _isShareView
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            firstChild: _buildCelebrationView(),
            secondChild: _buildShareView(),
          ),
        ),
      ),
    );
  }

  // --- Screen 1: Celebration & Reward View ---
  Widget _buildCelebrationView() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Top handle indicator
        _buildHandle(),
        const SizedBox(height: 12),

        // Celebration graphic / badge
        _buildCelebrationGraphic(),
        const SizedBox(height: 12),

        // "Yu-hoo! Logged!" heading
        Text(
          'Yu-hoo! Logged!',
          textAlign: TextAlign.center,
          style: GoogleFonts.dmSans(
            fontSize: 24,
            fontWeight: FontWeight.w800,
            color: const Color(0xFF0F172A),
          ),
        ),
        const SizedBox(height: 16),

        // Meal Nutrition summary card (342 kcal, PRO 12g, CARB 28g, FAT 21g, FIBR 10g)
        _buildNutritionCard(),
        const SizedBox(height: 20),

        // "Post & Earn Rewards" title
        Align(
          alignment: Alignment.centerLeft,
          child: Text(
            'Post & Earn Rewards',
            style: GoogleFonts.dmSans(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF0F172A),
            ),
          ),
        ),
        const SizedBox(height: 10),

        // Social proof row: friend avatars + "+4" + text
        _buildSocialProofRow(),
        const SizedBox(height: 14),

        // Coins earned badge (only shown for confirmed rewards)
        if (widget.coinsEarned > 0) ...[
          _buildCoinsEarnedBadge(),
          const SizedBox(height: 22),
        ] else
          const SizedBox(height: 16),

        // Primary Button: "Share now"
        SizedBox(
          width: double.infinity,
          height: 50,
          child: ElevatedButton(
            onPressed: () {
              HapticFeedback.selectionClick();
              setState(() => _isShareView = true);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF14AE5C),
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(25),
              ),
            ),
            child: Text(
              'Share now',
              style: GoogleFonts.dmSans(
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),

        // Secondary Button: "Continue"
        SizedBox(
          width: double.infinity,
          height: 48,
          child: OutlinedButton(
            onPressed: () => Navigator.of(context).pop('continue'),
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFF475569),
              side: const BorderSide(color: Color(0xFFE2E8F0)),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(25),
              ),
            ),
            child: Text(
              'Continue',
              style: GoogleFonts.dmSans(
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ],
    );
  }

  // --- Screen 2: Share Sheet View ---
  Widget _buildShareView() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Top handle indicator
        _buildHandle(),
        const SizedBox(height: 8),

        // Header with Back button and Title
        Row(
          children: [
            IconButton(
              icon: const Icon(Icons.arrow_back_rounded, color: Color(0xFF0F172A)),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              onPressed: () => setState(() => _isShareView = false),
            ),
            const SizedBox(width: 8),
            Text(
              'Share now',
              style: GoogleFonts.dmSans(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: const Color(0xFF0F172A),
              ),
            ),
            const Spacer(),
            IconButton(
              icon: const Icon(Icons.close_rounded, color: Color(0xFF64748B)),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              onPressed: () => Navigator.of(context).pop('close'),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Shared meal nutrition summary preview
        _buildNutritionCard(),
        const SizedBox(height: 16),

        // 4 Sharing Action Options
        _buildShareOptionTile(
          icon: Icons.dynamic_feed_rounded,
          iconColor: const Color(0xFF14AE5C),
          iconBg: const Color(0xFFE8F8EE),
          title: 'Post on wall',
          onTap: _onPostOnWall,
        ),
        const SizedBox(height: 10),

        _buildShareOptionTile(
          icon: Icons.emoji_events_rounded,
          iconColor: const Color(0xFFF59E0B),
          iconBg: const Color(0xFFFEF3C7),
          title: 'Challenge Board',
          onTap: _onChallengeBoard,
        ),
        const SizedBox(height: 10),

        _buildShareOptionTile(
          icon: Icons.auto_stories_rounded,
          iconColor: const Color(0xFF8B5CF6),
          iconBg: const Color(0xFFEDE9FE),
          title: 'Post as Story',
          onTap: _onPostAsStory,
        ),
        const SizedBox(height: 10),

        _buildShareOptionTile(
          icon: Icons.link_rounded,
          iconColor: const Color(0xFF3B82F6),
          iconBg: const Color(0xFFDBEAFE),
          title: 'Copy link',
          trailing: _isCopied
              ? Text(
                  'Copied!',
                  style: GoogleFonts.dmSans(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF14AE5C),
                  ),
                )
              : const Icon(Icons.copy_rounded, size: 18, color: Color(0xFF94A3B8)),
          onTap: _onCopyLink,
        ),
        const SizedBox(height: 16),
      ],
    );
  }

  // --- Shared Reusable UI Components ---

  Widget _buildHandle() {
    return Center(
      child: Container(
        width: 40,
        height: 4,
        decoration: BoxDecoration(
          color: const Color(0xFFE2E8F0),
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }

  Widget _buildCelebrationGraphic() {
    return SizedBox(
      height: 72,
      child: SvgPicture.asset(
        'assets/images/coins_earned.svg',
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => Container(
          width: 60,
          height: 60,
          decoration: const BoxDecoration(
            color: Color(0xFFFEF3C7),
            shape: BoxShape.circle,
          ),
          child: const Icon(
            Icons.celebration_rounded,
            color: Color(0xFFF59E0B),
            size: 32,
          ),
        ),
      ),
    );
  }

  Widget _buildNutritionCard() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0), width: 1),
      ),
      child: Column(
        children: [
          // Calories Header
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SvgPicture.asset(
                'assets/images/kcal_icon.svg',
                width: 14,
                height: 18,
                errorBuilder: (_, __, ___) => const Icon(
                  Icons.local_fire_department_rounded,
                  color: Color(0xFFF97316),
                  size: 18,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '${widget.calories} kcal',
                style: GoogleFonts.dmSans(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: const Color(0xFF0F172A),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Divider(height: 1, color: Color(0xFFE2E8F0)),
          const SizedBox(height: 12),

          // 4 Macro Badges: PRO, CARB, FAT, FIBR
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _buildMacroItem('PRO', '${widget.protein}g', const Color(0xFFFE7900)),
              _buildMacroItem('CARB', '${widget.carbs}g', const Color(0xFF14AE5C)),
              _buildMacroItem('FAT', '${widget.fat}g', const Color(0xFF9B5DE5)),
              _buildMacroItem('FIBR', '${widget.fiber}g', const Color(0xFF2C79F9)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMacroItem(String label, String value, Color color) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: GoogleFonts.dmSans(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.5,
            color: color,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: GoogleFonts.dmSans(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF1E293B),
          ),
        ),
      ],
    );
  }

  Widget _buildSocialProofRow() {
    const avatarUrls = [
      'https://images.unsplash.com/photo-1534528741775-53994a69daeb?w=100&q=80',
      'https://images.unsplash.com/photo-1507003211169-0a1dd7228f2d?w=100&q=80',
      'https://images.unsplash.com/photo-1494790108377-be9c29b29330?w=100&q=80',
    ];

    return Row(
      children: [
        // Stacked Avatars + "+4"
        SizedBox(
          width: 80,
          height: 26,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              for (int i = 0; i < avatarUrls.length; i++)
                Positioned(
                  left: i * 16.0,
                  child: Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 2),
                    ),
                    child: ClipOval(
                      child: CachedNetworkImage(
                        imageUrl: avatarUrls[i],
                        width: 24,
                        height: 24,
                        fit: BoxFit.cover,
                        errorWidget: (_, __, ___) => Container(
                          width: 24,
                          height: 24,
                          color: const Color(0xFFE2E8F0),
                          child: const Icon(Icons.person, size: 12, color: Color(0xFF64748B)),
                        ),
                      ),
                    ),
                  ),
                ),
              Positioned(
                left: avatarUrls.length * 16.0,
                child: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: const Color(0xFFE2E8F0),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 2),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    '+4',
                    style: GoogleFonts.dmSans(
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF475569),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),

        // Text: "Your friends are already using this feature"
        Expanded(
          child: Text(
            'Your friends are already using this feature',
            style: GoogleFonts.dmSans(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: const Color(0xFF64748B),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCoinsEarnedBadge() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFDE68A), width: 1),
      ),
      child: Row(
        children: [
          const RewardCoinImage.gold(
            width: 20,
            height: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'You have earned ${widget.coinsEarned} coins by joining this challenge',
              style: GoogleFonts.dmSans(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: const Color(0xFF92400E),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildShareOptionTile({
    required IconData icon,
    required Color iconColor,
    required Color iconBg,
    required String title,
    Widget? trailing,
    required VoidCallback onTap,
  }) {
    return Material(
      color: const Color(0xFFF8FAFC),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFE2E8F0), width: 1),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: iconBg,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: iconColor, size: 20),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  title,
                  style: GoogleFonts.dmSans(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF0F172A),
                  ),
                ),
              ),
              trailing ??
                  const Icon(
                    Icons.chevron_right_rounded,
                    color: Color(0xFF94A3B8),
                    size: 20,
                  ),
            ],
          ),
        ),
      ),
    );
  }
}
