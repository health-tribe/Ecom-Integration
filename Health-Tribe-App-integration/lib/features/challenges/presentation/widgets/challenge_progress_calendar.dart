import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/features/challenges/models/challenge_model.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/challenge_shared_widgets.dart';
import 'package:health_tribe_app/features/challenges/services/challenge_mock_service.dart';

/// Reusable 30-Day Progress Calendar Widget
/// Displays all 30 days with 5 distinct states:
/// - completed
/// - inProgress
/// - missed
/// - upcoming
/// - unverified
class ChallengeProgressCalendar extends StatelessWidget {
  final List<ChallengeDayProgress> days;
  final int? selectedDayNumber;
  final ValueChanged<ChallengeDayProgress>? onDayTapped;
  final bool showLegend;

  const ChallengeProgressCalendar({
    super.key,
    required this.days,
    this.selectedDayNumber,
    this.onDayTapped,
    this.showLegend = true,
  });

  /// Static helper to display the day details in a modal bottom sheet
  static void showDayDetailsSheet(
    BuildContext context,
    ChallengeDayProgress day,
  ) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => ChallengeDayDetailsSheet(day: day),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.02),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Row
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: const Color(0xFFE8FDF0),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(
                        Icons.calendar_month_rounded,
                        size: 18,
                        color: Color(0xFF0FA958),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '30-Day Journey Grid',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.dmSans(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFF1E293B),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '30 Days Total',
                style: GoogleFonts.dmSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: const Color(0xFF64748B),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // 30-Day Grid (5 columns x 6 rows) matching Profile Challenges Tab
          GridView.builder(
            key: const Key('challenge_calendar_grid'),
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: days.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 5,
              crossAxisSpacing: 8,
              mainAxisSpacing: 14,
              childAspectRatio: 0.58,
            ),
            itemBuilder: (context, index) {
              final day = days[index];
              final isSelected = selectedDayNumber == day.dayNumber;

              return _CalendarDayCell(
                day: day,
                isSelected: isSelected,
                onTap: () {
                  if (onDayTapped != null) {
                    onDayTapped!(day);
                  } else {
                    showDayDetailsSheet(context, day);
                  }
                },
              );
            },
          ),

          if (showLegend) ...[
            const SizedBox(height: 16),
            const Divider(height: 1, color: Color(0xFFF1F5F9)),
            const SizedBox(height: 12),
            _buildAccessibleLegend(),
          ],
        ],
      ),
    );
  }

  Widget _buildAccessibleLegend() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'STATUS LEGEND',
          style: GoogleFonts.dmSans(
            fontSize: 10.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.6,
            color: const Color(0xFF94A3B8),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 16,
          runSpacing: 8,
          children: const [
            _LegendItem(
              icon: Icons.verified,
              color: Color(0xFF14AE5C),
              label: 'Completed',
            ),
            _LegendItem(
              icon: Icons.radio_button_checked_rounded,
              color: Color(0xFF202020),
              label: 'In Progress',
            ),
            _LegendItem(
              icon: Icons.cancel_outlined,
              color: Color(0xFFEF4444),
              label: 'Missed',
            ),
            _LegendItem(
              icon: Icons.schedule_rounded,
              color: Color(0xFF94A3B8),
              label: 'Upcoming',
            ),
            _LegendItem(
              icon: Icons.help_outline_rounded,
              color: Color(0xFFF59E0B),
              label: 'Unverified',
            ),
          ],
        ),
      ],
    );
  }
}

class _LegendItem extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;

  const _LegendItem({
    required this.icon,
    required this.color,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 4),
        Text(
          label,
          style: GoogleFonts.dmSans(
            fontSize: 11,
            fontWeight: FontWeight.w500,
            color: const Color(0xFF475569),
          ),
        ),
      ],
    );
  }
}

/// A single day cell in the 30-day grid rendering the Profile page character illustrations
class _CalendarDayCell extends StatelessWidget {
  final ChallengeDayProgress day;
  final bool isSelected;
  final VoidCallback onTap;

  const _CalendarDayCell({
    required this.day,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    Widget illustration;
    Widget statusLabel;

    if (day.status == ChallengeDayStatus.completed) {
      if (day.dayNumber == 1) {
        // Completed & Posted (Green character head with stick arms and published thumbnail)
        illustration = SizedBox(
          width: 38,
          height: 65,
          child: Stack(
            alignment: Alignment.topCenter,
            clipBehavior: Clip.none,
            children: [
              Positioned(
                bottom: 2,
                child: Container(
                  width: 32,
                  height: 28,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x18000000),
                        blurRadius: 3,
                        offset: Offset(0, 1),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: Image.network(
                      'https://images.unsplash.com/photo-1544947950-fa07a98d237f?q=80&w=400',
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(
                        color: const Color(0xFFD4DCE8),
                        child: const Icon(Icons.image, size: 14, color: Colors.white70),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 0,
                child: SvgPicture.string(
                  kChallengeCompletedCharacterSvg,
                  width: 32,
                  height: 63,
                ),
              ),
            ],
          ),
        );
      } else {
        // Completed Not Posted (Green done character)
        illustration = SizedBox(
          width: 38,
          height: 65,
          child: SvgPicture.asset(
            'assets/images/Challenge_done_icon.svg',
            width: 32,
            height: 63,
          ),
        );
      }
      statusLabel = const Icon(
        Icons.verified,
        size: 13,
        color: Color(0xFF14AE5C),
      );
    } else if (day.status == ChallengeDayStatus.inProgress) {
      // Current Day / In Progress (Outlined circular mascot)
      illustration = SizedBox(
        width: 44,
        height: 65,
        child: SvgPicture.asset(
          'assets/images/currentDay_challenge_icon.svg',
          width: 44,
          height: 59,
        ),
      );
      statusLabel = Text(
        'Day ${day.dayNumber}',
        style: GoogleFonts.dmSans(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: const Color(0xFF202020),
        ),
      );
    } else {
      // Upcoming, Missed, or Unverified (Faint grey illustration)
      illustration = SizedBox(
        width: 44,
        height: 65,
        child: SvgPicture.asset(
          'assets/images/challenge_missed.svg',
          width: 44,
          height: 67,
        ),
      );
      statusLabel = Text(
        'Day ${day.dayNumber}',
        style: GoogleFonts.dmSans(
          fontSize: 11,
          fontWeight: FontWeight.w500,
          color: const Color(0xFFBEBEBE),
        ),
      );
    }

    return GestureDetector(
      key: Key('calendar_day_${day.dayNumber}'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        decoration: isSelected
            ? BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFF14AE5C), width: 1.5),
              )
            : null,
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Center(child: illustration),
            ),
            const SizedBox(height: 2),
            SizedBox(
              height: 16,
              child: Center(child: statusLabel),
            ),
          ],
        ),
      ),
    );
  }
}

/// Polished modal bottom sheet detailing a tapped challenge day
class ChallengeDayDetailsSheet extends StatelessWidget {
  final ChallengeDayProgress day;

  const ChallengeDayDetailsSheet({super.key, required this.day});

  @override
  Widget build(BuildContext context) {
    final dateFormat = DateFormat('EEEE, MMM d, yyyy');
    final formattedDate = dateFormat.format(day.date);

    final (Color badgeBg, Color badgeFg, IconData badgeIcon) =
        switch (day.status) {
      ChallengeDayStatus.completed => (
          const Color(0xFFE8FDF0),
          const Color(0xFF0FA958),
          Icons.check_circle_rounded,
        ),
      ChallengeDayStatus.inProgress => (
          const Color(0xFFEFF6FF),
          const Color(0xFF3B82F6),
          Icons.run_circle_rounded,
        ),
      ChallengeDayStatus.missed => (
          const Color(0xFFFFF1F2),
          const Color(0xFFE11D48),
          Icons.cancel_rounded,
        ),
      ChallengeDayStatus.upcoming => (
          const Color(0xFFF8FAFC),
          const Color(0xFF64748B),
          Icons.schedule_rounded,
        ),
      ChallengeDayStatus.unverified => (
          const Color(0xFFFFFBEB),
          const Color(0xFFD97706),
          Icons.help_rounded,
        ),
    };

    final progressRatio = day.steps != null && day.targetSteps > 0
        ? (day.steps! / day.targetSteps).clamp(0.0, 1.0)
        : 0.0;

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Drag Handle
            Center(
              child: Container(
                width: 44,
                height: 5,
                decoration: BoxDecoration(
                  color: const Color(0xFFCBD5E1),
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Day Number & Status Row
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Day ${day.dayNumber} of 30',
                        style: GoogleFonts.dmSans(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFF1E293B),
                          letterSpacing: -0.3,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        formattedDate,
                        style: GoogleFonts.dmSans(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: const Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: badgeBg,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(badgeIcon, size: 14, color: badgeFg),
                      const SizedBox(width: 5),
                      Text(
                        day.statusLabel,
                        style: GoogleFonts.dmSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: badgeFg,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),

            // Step Progress Card (Never display 0 steps if data is missing!)
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          'Step Progress',
                          style: GoogleFonts.dmSans(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: const Color(0xFF475569),
                          ),
                        ),
                      ),
                      Text(
                        'Target: ${day.formattedTarget} steps',
                        style: GoogleFonts.dmSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF0FA958),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (day.steps != null) ...[
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          day.formattedSteps,
                          style: GoogleFonts.dmSans(
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                            color: const Color(0xFF1E293B),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '/ ${day.formattedTarget} steps',
                          style: GoogleFonts.dmSans(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: const Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: LinearProgressIndicator(
                        value: progressRatio,
                        minHeight: 8,
                        backgroundColor: const Color(0xFFE2E8F0),
                        valueColor: AlwaysStoppedAnimation<Color>(
                          day.isCompleted
                              ? const Color(0xFF0FA958)
                              : day.isMissed
                                  ? const Color(0xFFE11D48)
                                  : const Color(0xFF3B82F6),
                        ),
                      ),
                    ),
                  ] else ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                          vertical: 10, horizontal: 12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            day.isUpcoming
                                ? Icons.timer_outlined
                                : Icons.sync_problem_rounded,
                            size: 16,
                            color: const Color(0xFF94A3B8),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              day.isUpcoming
                                  ? 'Challenge day not started yet.'
                                  : 'No step record available yet (Unverified).',
                              style: GoogleFonts.dmSans(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                color: const Color(0xFF64748B),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Status Explanation
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: badgeBg.withOpacity(0.5),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: badgeFg.withOpacity(0.2)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(badgeIcon, size: 18, color: badgeFg),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          day.explanation,
                          style: GoogleFonts.dmSans(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: const Color(0xFF1E293B),
                          ),
                        ),
                        if (day.note != null) ...[
                          const SizedBox(height: 4),
                          Text(
                            day.note!,
                            style: GoogleFonts.dmSans(
                              fontSize: 11.5,
                              color: const Color(0xFF64748B),
                            ),
                          ),
                        ],
                        if (day.isMissed) ...[
                          const SizedBox(height: 4),
                          Text(
                            'Strict Missed-Day Policy: Missed days break your streak and fail the challenge.',
                            style: GoogleFonts.dmSans(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              color: const Color(0xFFE11D48),
                            ),
                          ),
                        ],
                        if (day.isUnverified) ...[
                          const SizedBox(height: 4),
                          Text(
                            'Important: Unavailable data is treated as unverified, NOT as a missed day.',
                            style: GoogleFonts.dmSans(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              color: const Color(0xFFB45309),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),

            // Close Button
            SizedBox(
              width: double.infinity,
              height: 46,
              child: OutlinedButton(
                onPressed: () => Navigator.pop(context),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF1E293B),
                  side: const BorderSide(color: Color(0xFFCBD5E1)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(
                  'Dismiss',
                  style: GoogleFonts.dmSans(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
