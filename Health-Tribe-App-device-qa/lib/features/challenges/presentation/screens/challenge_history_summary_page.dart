import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/app/scaffold/bottomnavigation.dart';
import 'package:health_tribe_app/features/challenges/services/challenge_mock_service.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/ongoing_challenge_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/challenge_progress_calendar.dart';
import 'package:health_tribe_app/features/rewards/screens/tribe_rewards_screen.dart';

/// Screen displaying the completion, failure, or detailed historical summary
/// of a past or active challenge, including the full progress calendar.
class ChallengeHistorySummaryPage extends StatelessWidget {
  final HistoricalChallengeRecord challenge;

  const ChallengeHistorySummaryPage({
    super.key,
    required this.challenge,
  });

  @override
  Widget build(BuildContext context) {
    final days = ChallengeMockService.get30DayProgress(
      scenario: challenge.scenario,
      startDate: challenge.startDate,
    );

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          key: const Key('history_summary_back_button'),
          icon: const Icon(Icons.arrow_back_ios_new_rounded,
              color: Color(0xFF1E293B), size: 20),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          'Challenge Summary',
          style: GoogleFonts.dmSans(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF1E293B),
          ),
        ),
        centerTitle: true,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 36),
        children: [
          // 1. Header Card with status pill and date range
          _buildHeaderCard(context),
          const SizedBox(height: 16),

          // 2. Metrics 4-Box Grid
          _buildMetricsGrid(),
          const SizedBox(height: 16),

          // 3. Outcome Narrative / Policy Breakdown
          _buildOutcomeCard(context),
          const SizedBox(height: 20),

          // 4. Historical 30-Day Calendar View
          _buildCalendarSection(context, days),
          const SizedBox(height: 20),

          // 5. Integrity & Verification Notice
          _buildIntegrityNotice(),
          const SizedBox(height: 24),

          // 6. Action Buttons
          _buildActionButtons(context),
        ],
      ),
    );
  }

  Widget _buildHeaderCard(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x06000000),
            blurRadius: 10,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _buildStatusPill(),
              const Spacer(),
              Flexible(
                child: Text(
                  challenge.dateRangeLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.dmSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: const Color(0xFF64748B),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            challenge.title,
            style: GoogleFonts.dmSans(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: const Color(0xFF1E293B),
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            challenge.description,
            style: GoogleFonts.dmSans(
              fontSize: 13,
              height: 1.4,
              color: const Color(0xFF64748B),
            ),
          ),
          const SizedBox(height: 16),
          // Progress bar
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: challenge.progress,
              minHeight: 8,
              backgroundColor: const Color(0xFFF1F5F9),
              valueColor: AlwaysStoppedAnimation<Color>(_statusColor),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  '${challenge.completedDays} of ${challenge.totalDays} Days Completed',
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.dmSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFF334155),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${challenge.progressPercent}%',
                style: GoogleFonts.dmSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: _statusColor,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStatusPill() {
    final (label, icon, color, bgColor) = switch (challenge.status) {
      'COMPLETED' => (
          'COMPLETED',
          Icons.check_circle_rounded,
          const Color(0xFF0FA958),
          const Color(0xFFE8F5E9)
        ),
      'FAILED' => (
          'MISSED',
          Icons.cancel_rounded,
          const Color(0xFFE11D48),
          const Color(0xFFFFE4E6)
        ),
      _ => (
          'ACTIVE',
          Icons.play_circle_fill_rounded,
          const Color(0xFF0284C7),
          const Color(0xFFE0F2FE)
        ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            style: GoogleFonts.dmSans(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: color,
              letterSpacing: 0.4,
            ),
          ),
        ],
      ),
    );
  }

  Color get _statusColor => switch (challenge.status) {
        'COMPLETED' => const Color(0xFF0FA958),
        'FAILED' => const Color(0xFFE11D48),
        _ => const Color(0xFF0284C7),
      };

  Widget _buildMetricsGrid() {
    return Row(
      children: [
        Expanded(
          child: _buildMetricTile(
            title: 'Completed',
            value: '${challenge.completedDays} / ${challenge.totalDays}',
            subtitle: 'Target days met',
            icon: Icons.calendar_today_rounded,
            color: const Color(0xFF0FA958),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _buildMetricTile(
            title: 'Final Streak',
            value: '${challenge.currentStreak} Days',
            subtitle: challenge.isCompleted ? 'Perfect streak!' : 'Consecutive',
            icon: Icons.local_fire_department_rounded,
            color: const Color(0xFFF97316),
          ),
        ),
      ],
    );
  }

  Widget _buildMetricTile({
    required String title,
    required String value,
    required String subtitle,
    required IconData icon,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  title,
                  style: GoogleFonts.dmSans(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFF64748B),
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: GoogleFonts.dmSans(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: const Color(0xFF1E293B),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: GoogleFonts.dmSans(
              fontSize: 11,
              fontWeight: FontWeight.w400,
              color: const Color(0xFF94A3B8),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOutcomeCard(BuildContext context) {
    if (challenge.isCompleted) {
      return Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: const Color(0xFFF0FDF4),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFBBF7D0)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.emoji_events_rounded,
                    size: 24, color: Color(0xFF15803D)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Goal Conquered! +${challenge.pointsEarned} TP Earned',
                    style: GoogleFonts.dmSans(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: const Color(0xFF15803D),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Outstanding commitment! You successfully logged 10,000+ verified steps every single day for the entire 30-day challenge.',
              style: GoogleFonts.dmSans(
                fontSize: 12.5,
                height: 1.4,
                color: const Color(0xFF166534),
              ),
            ),
            if (challenge.badgeEarned != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFF86EFAC)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.verified_rounded,
                        size: 16, color: Color(0xFF0FA958)),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Badge: ${challenge.badgeEarned!}',
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.dmSans(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFF15803D),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      );
    } else if (challenge.isFailed) {
      return Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: const Color(0xFFFFF1F2),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFFECDD3)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.info_outline_rounded,
                    size: 22, color: Color(0xFFBE123C)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Daily Policy Missed on Day ${challenge.missedDayNumber ?? 4}',
                    style: GoogleFonts.dmSans(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: const Color(0xFFBE123C),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Under the strict 10k daily policy, missing a day resets your streak. On Day ${challenge.missedDayNumber ?? 4}, only ${_formatNumber(challenge.missedDaySteps ?? 7300)} steps were logged. Partial effort was rewarded (+${challenge.pointsEarned} TP).',
              style: GoogleFonts.dmSans(
                fontSize: 12.5,
                height: 1.4,
                color: const Color(0xFF9F1239),
              ),
            ),
          ],
        ),
      );
    } else {
      return Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: const Color(0xFFF0F9FF),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFBAE6FD)),
        ),
        child: Row(
          children: [
            const Icon(Icons.directions_walk_rounded,
                size: 24, color: Color(0xFF0284C7)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'This challenge is currently in progress. Tap below to view live daily tracking.',
                style: GoogleFonts.dmSans(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: const Color(0xFF0369A1),
                ),
              ),
            ),
          ],
        ),
      );
    }
  }

  Widget _buildCalendarSection(
    BuildContext context,
    List<ChallengeDayProgress> days,
  ) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.grid_view_rounded,
                  size: 18, color: Color(0xFF0FA958)),
              const SizedBox(width: 8),
              Text(
                '30-Day Progress Grid',
                style: GoogleFonts.dmSans(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF1E293B),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ChallengeProgressCalendar(
            days: days,
            onDayTapped: (day) =>
                ChallengeProgressCalendar.showDayDetailsSheet(context, day),
          ),
        ],
      ),
    );
  }

  Widget _buildIntegrityNotice() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        children: [
          const Icon(Icons.shield_outlined, size: 16, color: Color(0xFF64748B)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Historical challenge log • Step counts verified via mock session data. Video submissions do not mark days completed.',
              style: GoogleFonts.dmSans(
                fontSize: 11,
                color: const Color(0xFF64748B),
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionButtons(BuildContext context) {
    if (challenge.isActive) {
      return ElevatedButton(
        key: const Key('open_active_tracker_button'),
        onPressed: () {
          Navigator.of(context).push(
            MaterialPageRoute(
              settings: const RouteSettings(name: '/ongoing_challenge'),
              builder: (_) => OngoingChallengePage(
                challengeId: challenge.id,
              ),
            ),
          );
        },
        style: ElevatedButton.styleFrom(
          backgroundColor: const Color(0xFF0FA958),
          foregroundColor: Colors.white,
          minimumSize: const Size(double.infinity, 50),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          elevation: 0,
        ),
        child: Text(
          'Open Live Tracker Dashboard',
          style: GoogleFonts.dmSans(fontSize: 15, fontWeight: FontWeight.w700),
        ),
      );
    }

    return Column(
      children: [
        ElevatedButton(
          key: const Key('history_explore_challenges_button'),
          onPressed: () {
            Navigator.of(context).pop();
            navigateToBottomNavTab(
              context,
              currentIndex: VisibleTabIndex.profile,
              targetIndex: VisibleTabIndex.discover,
            );
          },
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF0FA958),
            foregroundColor: Colors.white,
            minimumSize: const Size(double.infinity, 50),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            elevation: 0,
          ),
          child: Text(
            challenge.isFailed ? 'Explore Other Challenges' : 'Explore More Challenges',
            style: GoogleFonts.dmSans(fontSize: 15, fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(height: 10),
        OutlinedButton(
          key: const Key('history_view_rewards_button'),
          onPressed: () {
            Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const TribeRewardsScreen()),
            );
          },
          style: OutlinedButton.styleFrom(
            foregroundColor: const Color(0xFF334155),
            side: const BorderSide(color: Color(0xFFCBD5E1)),
            minimumSize: const Size(double.infinity, 48),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          child: Text(
            'View Rewards & Badges',
            style: GoogleFonts.dmSans(fontSize: 14, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }

  static String _formatNumber(int number) {
    return number.toString().replaceAllMapped(
          RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
          (Match m) => '${m[1]},',
        );
  }
}
