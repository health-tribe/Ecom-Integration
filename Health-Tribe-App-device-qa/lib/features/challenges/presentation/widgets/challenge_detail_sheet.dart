import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_experience.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/challenge_shared_widgets.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/ongoing_challenge_page.dart';

class ChallengeDetailSheet extends StatelessWidget {
  final DiscoverChallenge challenge;
  final bool isDark;
  final VoidCallback onToggleJoin;

  const ChallengeDetailSheet({
    super.key,
    required this.challenge,
    required this.isDark,
    required this.onToggleJoin,
  });

  static Future<void> show(
    BuildContext context, {
    required DiscoverChallenge challenge,
    required bool isDark,
    required VoidCallback onToggleJoin,
  }) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ChallengeDetailSheet(
        challenge: challenge,
        isDark: isDark,
        onToggleJoin: onToggleJoin,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bgColor = isDark ? const Color(0xFF1E1E1E) : AppColors.neutral100;
    final titleColor = isDark ? AppColors.neutral100 : AppColors.pblack500;
    final subtitleColor = isDark ? Colors.white70 : AppColors.grey400;

    return Container(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Drag handle
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: isDark ? Colors.white24 : AppColors.linegrey100,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Category Badge & Duration & Points
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.primary400,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  challenge.category.toUpperCase(),
                  style: GoogleFonts.dmSans(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF14AE5C),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                "• ${challenge.duration}",
                style: GoogleFonts.dmSans(
                  fontSize: 12,
                  color: subtitleColor,
                ),
              ),
              const Spacer(),
              TribePointsBadge(
                points: challenge.points,
                backgroundColor: isDark ? Colors.white.withOpacity(0.08) : Colors.white,
                textColor: isDark ? Colors.white : const Color(0xFF1E293B),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Challenge Title
          Text(
            challenge.title,
            style: GoogleFonts.dmSans(
              fontSize: 22,
              fontWeight: FontWeight.bold,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 6),

          // Challenge Description
          Text(
            challenge.description,
            style: GoogleFonts.dmSans(
              fontSize: 14,
              color: subtitleColor,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 18),

          // Participation Stats Box
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: isDark ? Colors.white.withOpacity(0.05) : AppColors.grey20100,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isDark ? Colors.white10 : AppColors.linegrey100,
              ),
            ),
            child: Row(
              children: [
                const Icon(Icons.group_rounded, color: Color(0xFF14AE5C), size: 24),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        challenge.displayJoinedCount,
                        style: GoogleFonts.dmSans(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          color: titleColor,
                        ),
                      ),
                      Text(
                        "Health Tribe members currently participating",
                        style: GoogleFonts.dmSans(
                          fontSize: 12,
                          color: subtitleColor,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // If Joined: Show Daily Progress Section matching Profile Page
          if (challenge.isJoined) ...[
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  "Your Progress",
                  style: GoogleFonts.dmSans(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: titleColor,
                  ),
                ),
                Text(
                  "${(challenge.progress * 100).toInt()}% Completed",
                  style: GoogleFonts.dmSans(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFF14AE5C),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            // Progress Bar
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: challenge.progress,
                minHeight: 8,
                backgroundColor: isDark ? Colors.white10 : AppColors.neutral200,
                valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF14AE5C)),
              ),
            ),
            const SizedBox(height: 16),

            // 4 Daily States Icons (Completed & Posted, Completed, Today, Upcoming)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
              decoration: BoxDecoration(
                color: isDark ? Colors.white.withOpacity(0.04) : AppColors.grey20100,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _buildDayMiniItem(
                    label: "Day 1",
                    status: "Done",
                    illustration: Stack(
                      alignment: Alignment.topCenter,
                      children: [
                        Positioned(
                          bottom: 2,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(3),
                            child: Image.network(
                              'https://images.unsplash.com/photo-1544947950-fa07a98d237f?q=80&w=400',
                              width: 24,
                              height: 20,
                              fit: BoxFit.cover,
                            ),
                          ),
                        ),
                        SvgPicture.string(kChallengeCompletedCharacterSvg, width: 24, height: 48),
                      ],
                    ),
                    isDone: true,
                  ),
                  _buildDayMiniItem(
                    label: "Day 2",
                    status: "Done",
                    illustration: SvgPicture.asset(
                      'assets/images/Challenge_done_icon.svg',
                      width: 24,
                      height: 48,
                    ),
                    isDone: true,
                  ),
                  _buildDayMiniItem(
                    label: "Day 3",
                    status: "Today",
                    illustration: SvgPicture.asset(
                      'assets/images/currentDay_challenge_icon.svg',
                      width: 32,
                      height: 44,
                    ),
                    isCurrent: true,
                  ),
                  _buildDayMiniItem(
                    label: "Day 4",
                    status: "Upcoming",
                    illustration: SvgPicture.asset(
                      'assets/images/challenge_missed.svg',
                      width: 32,
                      height: 46,
                    ),
                    isUpcoming: true,
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 24),

          // Primary Actions
          if (challenge.isJoined) ...[
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF14AE5C),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  elevation: 0,
                ),
                onPressed: () {
                  Navigator.of(context).pop();
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => buildChallengeExperience(
                        challenge: challenge,
                      ),
                    ),
                  );
                },
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      "Open Challenge Hub",
                      style: GoogleFonts.dmSans(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Icon(Icons.arrow_forward_rounded, size: 18),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            Center(
              child: TextButton(
                onPressed: () {
                  Navigator.of(context).pop();
                  onToggleJoin();
                },
                child: Text(
                  "Leave Challenge",
                  style: GoogleFonts.dmSans(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: Colors.red[400],
                  ),
                ),
              ),
            ),
          ] else ...[
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF14AE5C),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  elevation: 0,
                ),
                onPressed: () {
                  Navigator.of(context).pop();
                  onToggleJoin();
                },
                child: Text(
                  "Join Challenge",
                  style: GoogleFonts.dmSans(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDayMiniItem({
    required String label,
    required String status,
    required Widget illustration,
    bool isDone = false,
    bool isCurrent = false,
    bool isUpcoming = false,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 48,
          child: Center(child: illustration),
        ),
        const SizedBox(height: 4),
        if (isDone)
          const Icon(Icons.verified, size: 13, color: Color(0xFF14AE5C))
        else
          Text(
            label,
            style: GoogleFonts.dmSans(
              fontSize: 11,
              fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w500,
              color: isCurrent
                  ? (isDark ? Colors.white : AppColors.pblack500)
                  : AppColors.grey400,
            ),
          ),
      ],
    );
  }
}
