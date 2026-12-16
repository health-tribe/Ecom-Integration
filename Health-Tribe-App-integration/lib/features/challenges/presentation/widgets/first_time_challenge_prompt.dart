import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/features/challenges/services/challenge_mock_service.dart';

/// Polished First-Time Challenges Prompt bottom sheet.
/// Explains the value of joining a challenge with clear actions:
/// "Explore Challenges" and "Remind Me Later".
/// Only displays once per active UI session.
class FirstTimeChallengePrompt extends StatelessWidget {
  const FirstTimeChallengePrompt({super.key});

  /// Displays the first-time prompt bottom sheet if it hasn't been dismissed
  /// in the current active UI session.
  static Future<void> showIfNeeded(BuildContext context) async {
    if (ChallengeMockService.hasDismissedFirstTimePrompt) return;

    // Mark as dismissed for the session immediately so it doesn't trigger twice
    ChallengeMockService.dismissFirstTimePrompt();

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => const FirstTimeChallengePrompt(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.9,
      ),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: EdgeInsets.fromLTRB(
        20,
        10,
        20,
        MediaQuery.of(context).viewPadding.bottom + 10,
      ),
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Drag handle
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: const Color(0xFFCBD5E1),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 10),

            // Mascot / Badge Icon
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFFE8FDF0), Color(0xFFD1FAE5)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF10B981).withOpacity(0.15),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: const Icon(
                Icons.emoji_events_rounded,
                color: Color(0xFF0FA958),
                size: 26,
              ),
            ),
            const SizedBox(height: 8),

            // Headline
            Text(
              'Unlock Your Potential with\nHealth Tribe Challenges',
              textAlign: TextAlign.center,
              style: GoogleFonts.dmSans(
                fontSize: 16.5,
                fontWeight: FontWeight.w700,
                color: const Color(0xFF1E293B),
                height: 1.25,
                letterSpacing: -0.2,
              ),
            ),
            const SizedBox(height: 6),

            // Subtitle
            Text(
              'Build lifelong habits through guided challenges. Stay consistent, protect your streak, and reach new milestones.',
              textAlign: TextAlign.center,
              style: GoogleFonts.dmSans(
                fontSize: 11.5,
                fontWeight: FontWeight.w400,
                color: const Color(0xFF64748B),
                height: 1.3,
              ),
            ),
            const SizedBox(height: 12),

            // Value props
            _buildValueItem(
              icon: Icons.directions_walk_rounded,
              title: '10,000 Steps Daily Target',
              subtitle: 'Walk daily to achieve sustainable cardiovascular health.',
            ),
            const SizedBox(height: 8),
            _buildValueItem(
              icon: Icons.local_fire_department_rounded,
              title: 'Strict Streak Protection',
              subtitle: 'Stay accountable every day to maintain your streak.',
            ),
            const SizedBox(height: 8),
            _buildValueItem(
              icon: Icons.people_alt_rounded,
              title: 'Solo or With Friends',
              subtitle: 'Conquer challenges at your own pace or with a buddy.',
            ),
            const SizedBox(height: 14),

            // Primary Action: Explore Challenges
            SizedBox(
              width: double.infinity,
              height: 44,
              child: ElevatedButton(
                key: const Key('first_time_prompt_explore_btn'),
                onPressed: () {
                  ChallengeMockService.dismissFirstTimePrompt();
                  Navigator.of(context).pop();
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0FA958),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(
                  'Explore Challenges',
                  style: GoogleFonts.dmSans(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),

            // Secondary Action: Remind Me Later
            SizedBox(
              width: double.infinity,
              child: TextButton(
                key: const Key('first_time_prompt_remind_btn'),
                onPressed: () {
                  ChallengeMockService.dismissFirstTimePrompt();
                  Navigator.of(context).pop();
                },
                child: Text(
                  'Remind Me Later',
                  style: GoogleFonts.dmSans(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFF64748B),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildValueItem({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFF1F5F9)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: const Color(0xFFE8FDF0),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, color: const Color(0xFF0FA958), size: 16),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.dmSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFF1E293B),
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  subtitle,
                  style: GoogleFonts.dmSans(
                    fontSize: 10.5,
                    color: const Color(0xFF64748B),
                    height: 1.2,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
