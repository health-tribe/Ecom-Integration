import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/features/challenges/domain/models/challenge_widget_config.dart';

/// Reusable preview of the Challenge Streak home-screen widget.
/// Dynamically adapts mascot, metric headline, subtext, and day pills
/// for Running, Meal (KLIK), and Step challenges.
class ChallengeStreakWidgetPreview extends StatelessWidget {
  final ChallengeWidgetConfig config;
  final bool isPickerSquare;

  const ChallengeStreakWidgetPreview({
    super.key,
    required this.config,
    this.isPickerSquare = false,
  });

  @override
  Widget build(BuildContext context) {
    return isPickerSquare ? _buildPickerSquare() : _buildCompactBanner();
  }

  Widget _buildMascot(double fallbackSize) {
    if (config.mascotAsset.endsWith('.svg')) {
      return SvgPicture.asset(config.mascotAsset, fit: BoxFit.contain);
    }
    return Image.asset(
      config.mascotAsset,
      fit: BoxFit.contain,
      errorBuilder: (_, __, ___) => Icon(
        Icons.directions_run_rounded,
        color: Colors.white,
        size: fallbackSize,
      ),
    );
  }

  Widget _buildCompactBanner() {
    final days = config.visibleDayNumbers;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: config.cardColor,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: config.cardColor.withValues(alpha: 0.28),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 44,
            height: 52,
            child: _buildMascot(32),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  config.metricHeadline,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.dmSans(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    height: 1.15,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  config.subtext,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.dmSans(
                    color: Colors.white.withValues(alpha: 0.9),
                    fontSize: 8.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 5),
                _buildProgressBar(),
                const SizedBox(height: 4),
                _DayPillProgressBar(
                  days: days,
                  currentDay: config.currentDay,
                  accentYellow: config.accentYellow,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProgressBar() => ClipRRect(
    borderRadius: BorderRadius.circular(4),
    child: LinearProgressIndicator(
      value: config.progressRatio,
      minHeight: 5,
      backgroundColor: Colors.white.withValues(alpha: 0.3),
      valueColor: AlwaysStoppedAnimation<Color>(config.accentYellow),
    ),
  );

  Widget _buildPickerSquare() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: config.cardColor,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            config.metricHeadline,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.dmSans(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          _buildProgressBar(),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              SizedBox(
                width: 44,
                height: 48,
                  child: _buildMascot(30),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      config.pickerEncouragement,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.dmSans(
                        color: Colors.white,
                        fontSize: 7.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    const Icon(
                      Icons.local_fire_department_rounded,
                      color: Color(0xFFFF8A00),
                      size: 18,
                    ),
                    const SizedBox(height: 2),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '${config.currentDay}/${config.totalDays} days',
                        style: GoogleFonts.dmSans(
                          color: const Color(0xFF111827),
                          fontSize: 7,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DayPillProgressBar extends StatelessWidget {
  final List<int> days;
  final int currentDay;
  final Color accentYellow;

  const _DayPillProgressBar({
    required this.days,
    required this.currentDay,
    required this.accentYellow,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Container(
            height: 14,
            padding: const EdgeInsets.symmetric(horizontal: 3),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.25),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: days.map((day) {
                final bool isCurrent = day == currentDay;
                final bool isPast = day < currentDay;
                return Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Container(
                      width: 12,
                      height: 12,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: isCurrent
                            ? accentYellow
                            : isPast
                                ? accentYellow.withValues(alpha: 0.8)
                                : Colors.transparent,
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        '$day',
                        style: GoogleFonts.dmSans(
                          color: (isCurrent || isPast)
                              ? const Color(0xFF111827)
                              : Colors.white.withValues(alpha: 0.9),
                          fontSize: 6.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ),
        const SizedBox(width: 4),
        Container(
          width: 15,
          height: 15,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.92),
            shape: BoxShape.circle,
          ),
          child: const Icon(
            Icons.emoji_events_rounded,
            size: 10,
            color: Color(0xFFF59E0B),
          ),
        ),
      ],
    );
  }
}
