import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/post_video_page.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/story_editor_page.dart';

/// Modal bottom sheet for Screen 2: "Post & Earn Rewards".
/// Lets the user publish logged meal across 4 destinations:
/// Wall, Challenge Board, Story, or Copy Link.
class MealShareSheet extends ConsumerWidget {
  final File imageFile;
  final File? cleanImageFile;
  final String foodName;
  final int calories;
  final int protein;
  final int carbs;
  final int fat;
  final int fiber;
  final String? mealId;

  const MealShareSheet({
    super.key,
    required this.imageFile,
    this.cleanImageFile,
    required this.foodName,
    required this.calories,
    required this.protein,
    required this.carbs,
    required this.fat,
    required this.fiber,
    this.mealId,
  });

  static Future<T?> show<T>(
    BuildContext context, {
    required File imageFile,
    File? cleanImageFile,
    required String foodName,
    required int calories,
    required int protein,
    required int carbs,
    required int fat,
    required int fiber,
    String? mealId,
  }) {
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => MealShareSheet(
        imageFile: imageFile,
        cleanImageFile: cleanImageFile,
        foodName: foodName,
        calories: calories,
        protein: protein,
        carbs: carbs,
        fat: fat,
        fiber: fiber,
        mealId: mealId,
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mediaQuery = MediaQuery.of(context);

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            24,
            12,
            24,
            mediaQuery.viewPadding.bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Drag Handle
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 18),

              // Title: "Post & Earn Rewards"
              Text(
                'Post & Earn Rewards',
                textAlign: TextAlign.center,
                style: GoogleFonts.dmSans(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  color: const Color(0xFF1F2937),
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 10),

              // Social Proof Row
              Center(child: _buildSocialProofRow()),
              const SizedBox(height: 6),
              Text(
                'Your friends are already using this feature',
                textAlign: TextAlign.center,
                style: GoogleFonts.dmSans(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w400,
                  color: Colors.grey.shade600,
                ),
              ),
              const SizedBox(height: 24),

              // Section Label: "Share now"
              Text(
                'Share now',
                style: GoogleFonts.dmSans(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF1F2937),
                ),
              ),
              const SizedBox(height: 16),

              // 4 Share Destination Options using uploaded assets
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildOption(
                    context: context,
                    svgAsset: 'assets/images/klik_post_on_wall.svg',
                    label: 'Post on wall',
                    isPrimary: true,
                    onTap: () => _handlePostOnWall(context),
                  ),
                  _buildOption(
                    context: context,
                    svgAsset: 'assets/images/klik_challenge_board.svg',
                    label: 'Challenge Board',
                    isPrimary: false,
                    onTap: () => _handleChallengeBoard(context, ref),
                  ),
                  _buildOption(
                    context: context,
                    svgAsset: 'assets/images/klik_post_a _story.svg',
                    label: 'Post as Story',
                    isPrimary: false,
                    onTap: () => _handlePostAsStory(context),
                  ),
                  _buildOption(
                    context: context,
                    svgAsset: 'assets/images/klikl_copy_link.svg',
                    label: 'Copy link',
                    isPrimary: false,
                    onTap: () => _handleCopyLink(context),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildOption({
    required BuildContext context,
    required String svgAsset,
    required String label,
    required bool isPrimary,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.lightImpact();
        onTap();
      },
      child: SizedBox(
        width: 76,
        child: Column(
          children: [
            Container(
              width: 58,
              height: 58,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isPrimary ? const Color(0xFF14AE5C) : const Color(0xFFF3F5F7),
              ),
              child: SvgPicture.asset(
                svgAsset,
                width: 24,
                height: 24,
                fit: BoxFit.contain,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              style: GoogleFonts.dmSans(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: const Color(0xFF374151),
                height: 1.2,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSocialProofRow() {
    const figureAssets = [
      'assets/images/klik_figure_220.svg',
      'assets/images/klik_figure_224.svg',
      'assets/images/klik_figure_225.svg',
    ];

    return SizedBox(
      width: 86,
      height: 28,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (int i = 0; i < figureAssets.length; i++)
            Positioned(
              left: i * 18.0,
              top: 0,
              child: Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                ),
                child: ClipOval(
                  child: SvgPicture.asset(
                    figureAssets[i],
                    width: 26,
                    height: 26,
                    fit: BoxFit.cover,
                  ),
                ),
              ),
            ),
          Positioned(
            left: figureAssets.length * 18.0,
            top: 0,
            child: Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                color: const Color(0xFFE5E7EB),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2),
              ),
              alignment: Alignment.center,
              child: Text(
                '+4',
                style: GoogleFonts.dmSans(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF4B5563),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _handlePostOnWall(BuildContext context) {
    Navigator.of(context).pop();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PostVideoPage(
          mediaFiles: [imageFile],
          initialCaption: 'Logged $foodName! 🥗',
        ),
      ),
    );
  }

  Future<void> _handleChallengeBoard(BuildContext context, WidgetRef ref) async {
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('Submitted to Challenge Board!'),
        backgroundColor: const Color(0xFF14AE5C),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  void _handlePostAsStory(BuildContext context) {
    Navigator.of(context).pop();

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => StoryEditorPage(
          mediaFiles: [cleanImageFile ?? imageFile],
          initialCaption: 'Logged $foodName! 🥗',
          initialMacroData: {
            'calories': calories,
            'protein': protein,
            'carbs': carbs,
            'fat': fat,
            'fiber': fiber,
          },
        ),
      ),
    );
  }

  Future<void> _handleCopyLink(BuildContext context) async {
    // shortcut: mock share link until dynamic deep link service is configured
    final shareUrl = 'https://healthtribe.app/meals/${mealId ?? "shared"}';
    await Clipboard.setData(ClipboardData(text: shareUrl));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Row(
          children: [
            Icon(Icons.link_rounded, color: Colors.white, size: 20),
            SizedBox(width: 10),
            Text('Link copied to clipboard!'),
          ],
        ),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }
}
