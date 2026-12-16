import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/features/rewards/widgets/reward_coin_image.dart';

/// Shared SVG head + stick arms overlay for completed-and-posted challenge days.
const String kChallengeCompletedCharacterSvg = '''<svg width="32" height="63" viewBox="0 0 32 63" fill="none" xmlns="http://www.w3.org/2000/svg">
<path d="M29.7682 45.0469C25.3088 39.1879 18.8032 30.6404 16.5881 27.7302C16.1945 27.213 15.4267 27.2019 15.0196 27.7086C12.6982 30.5979 5.80836 39.1734 1.08936 45.0469" stroke="black" stroke-linecap="round"/>
<circle cx="15.4292" cy="14" r="14" fill="#14AE5C"/>
<ellipse cx="11.3752" cy="9.87185" rx="3.82366" ry="4.36989" fill="white"/>
<ellipse cx="11.9213" cy="10.4182" rx="2.18495" ry="2.73118" fill="black"/>
<ellipse cx="21.207" cy="9.87185" rx="3.82366" ry="4.36989" fill="white"/>
<ellipse cx="20.6608" cy="10.4182" rx="2.18495" ry="2.73118" fill="black"/>
<path d="M13.0139 19.6118C14.9761 21.0956 16.1849 21.0411 18.4763 19.6118" stroke="black" stroke-width="1.5" stroke-linecap="round"/>
</svg>''';

/// Reusable TP Points Badge with gold coin icon.
/// Used across ChallengeHubPage, DiscoverChallengeCard, and AppBar.
class TribePointsBadge extends StatelessWidget {
  final int points;
  final bool showBorder;
  final Color? backgroundColor;
  final Color? textColor;
  final double iconSize;
  final double fontSize;
  final EdgeInsetsGeometry padding;

  const TribePointsBadge({
    super.key,
    required this.points,
    this.showBorder = false,
    this.backgroundColor,
    this.textColor,
    this.iconSize = 16.0,
    this.fontSize = 12.0,
    this.padding = const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
  });

  @override
  Widget build(BuildContext context) {
    final displayPoints = points > 0 ? points : 150;

    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: backgroundColor ?? Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: showBorder ? Border.all(color: const Color(0xFFE2E8F0)) : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          RewardCoinImage.gold(
            width: iconSize,
            height: iconSize,
          ),
          const SizedBox(width: 5),
          Text(
            "+$displayPoints TP",
            style: GoogleFonts.dmSans(
              fontSize: fontSize,
              fontWeight: FontWeight.w700,
              color: textColor ?? const Color(0xFF1E293B),
            ),
          ),
        ],
      ),
    );
  }
}

/// Reusable Overlapping Participant Avatar Stack with user identity integration.
/// Displays community participant circles, and renders the current user's
/// real avatar/initial in the leading circle when joined.
class ParticipantAvatarStack extends StatelessWidget {
  final String? userAvatarUrl;
  final String? userDisplayName;
  final bool isUserJoined;
  final bool isDark;
  final double circleSize;
  final double overlapOffset;

  const ParticipantAvatarStack({
    super.key,
    this.userAvatarUrl,
    this.userDisplayName,
    this.isUserJoined = false,
    this.isDark = false,
    this.circleSize = 22.0,
    this.overlapOffset = 14.0,
  });

  @override
  Widget build(BuildContext context) {
    final effectiveName = (userDisplayName != null && userDisplayName!.trim().isNotEmpty)
        ? userDisplayName!.trim()
        : 'User';
    final hasUserPhoto = userAvatarUrl != null && userAvatarUrl!.trim().isNotEmpty;

    return SizedBox(
      width: circleSize + (overlapOffset * 3),
      height: circleSize,
      child: Stack(
        children: [
          // Circle 1: User's real identity (if joined) or subtle avatar
          Positioned(
            left: 0,
            child: Container(
              width: circleSize,
              height: circleSize,
              decoration: BoxDecoration(
                color: isUserJoined
                    ? const Color(0xFF14AE5C)
                    : const Color(0xFFCBD5E1),
                shape: BoxShape.circle,
                border: Border.all(
                  color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
                  width: 2,
                ),
              ),
              child: ClipOval(
                child: (isUserJoined && hasUserPhoto)
                    ? Image.network(
                        userAvatarUrl!,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const Icon(
                          Icons.person,
                          size: 12,
                          color: Colors.white,
                        ),
                      )
                    : (isUserJoined && effectiveName != 'User')
                        ? Center(
                            child: Text(
                              effectiveName[0].toUpperCase(),
                              style: GoogleFonts.dmSans(
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          )
                        : const Icon(
                            Icons.person,
                            size: 12,
                            color: Colors.white,
                          ),
              ),
            ),
          ),
          // Circle 2: Community participant
          Positioned(
            left: overlapOffset,
            child: Container(
              width: circleSize,
              height: circleSize,
              decoration: BoxDecoration(
                color: const Color(0xFF94A3B8),
                shape: BoxShape.circle,
                border: Border.all(
                  color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
                  width: 2,
                ),
              ),
              child: const Icon(Icons.person, size: 12, color: Colors.white),
            ),
          ),
          // Circle 3: Community participant
          Positioned(
            left: overlapOffset * 2,
            child: Container(
              width: circleSize,
              height: circleSize,
              decoration: BoxDecoration(
                color: const Color(0xFF64748B),
                shape: BoxShape.circle,
                border: Border.all(
                  color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
                  width: 2,
                ),
              ),
              child: const Icon(Icons.person, size: 12, color: Colors.white),
            ),
          ),
          // Circle 4: '+5' more indicator
          Positioned(
            left: overlapOffset * 3,
            child: Container(
              width: circleSize,
              height: circleSize,
              decoration: BoxDecoration(
                color: const Color(0xFF2C2C2E),
                shape: BoxShape.circle,
                border: Border.all(
                  color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
                  width: 2,
                ),
              ),
              alignment: Alignment.center,
              child: Text(
                '+5',
                style: GoogleFonts.dmSans(
                  fontSize: 9,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Reusable Challenge Join / Joined toggle button.
/// Renders standard green pill or light green confirmed state with check icon.
class ChallengeJoinButton extends StatelessWidget {
  final bool isJoined;
  final VoidCallback onTap;
  final Key? buttonKey;
  final EdgeInsetsGeometry padding;

  const ChallengeJoinButton({
    super.key,
    required this.isJoined,
    required this.onTap,
    this.buttonKey,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      key: buttonKey,
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          color: isJoined
              ? const Color(0xFFE8FDF0)
              : const Color(0xFF14AE5C),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isJoined) ...[
              Text(
                "Joined",
                style: GoogleFonts.dmSans(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF14AE5C),
                ),
              ),
              const SizedBox(width: 4),
              const Icon(
                Icons.check_rounded,
                size: 16,
                color: Color(0xFF14AE5C),
              ),
            ] else ...[
              Text(
                "Join",
                style: GoogleFonts.dmSans(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class LocalChallengeHero extends StatelessWidget {
  const LocalChallengeHero({
    super.key,
    required this.artworkPath,
    required this.title,
    required this.description,
    required this.duration,
    required this.goal,
    required this.backgroundColor,
    required this.badgeColor,
  });

  final String artworkPath;
  final String title;
  final String description;
  final String duration;
  final String goal;
  final Color backgroundColor;
  final Color badgeColor;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final scale = (width / 393).clamp(0.0, 1.0).toDouble();
      final stackContent =
          width < 320 || MediaQuery.textScalerOf(context).scale(22) > 30;
      final artwork = artworkPath.toLowerCase().endsWith('.svg')
          ? SvgPicture.asset(
              artworkPath,
              width: 153 * scale,
              height: 194 * scale,
              fit: BoxFit.contain,
              excludeFromSemantics: true,
            )
          : Image.asset(
              artworkPath,
              width: 153 * scale,
              height: 194 * scale,
              fit: BoxFit.contain,
              excludeFromSemantics: true,
            );
      final titleText = Text(
        title,
        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
      );
      final descriptionText = Text(
        description,
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
      );
      final badges = Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          _LocalChallengeHeroBadge(duration, badgeColor),
          const SizedBox(height: 8),
          _LocalChallengeHeroBadge(goal, badgeColor),
        ],
      );

      return ColoredBox(
        color: backgroundColor,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 393),
            child: Padding(
              padding: EdgeInsets.fromLTRB(30 * scale, 26, 8, 16),
              child: stackContent
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        titleText,
                        const SizedBox(height: 12),
                        descriptionText,
                        Center(child: artwork),
                        badges,
                      ],
                    )
                  : ConstrainedBox(
                      constraints: BoxConstraints(minHeight: 300 * scale - 42),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: EdgeInsets.only(top: 40 * scale),
                            child: artwork,
                          ),
                          SizedBox(width: 24 * scale),
                          Expanded(
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                minHeight: 300 * scale - 42,
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      titleText,
                                      const SizedBox(height: 18),
                                      descriptionText,
                                    ],
                                  ),
                                  const SizedBox(height: 14),
                                  badges,
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
          ),
        ),
      );
    },
  );
}

class _LocalChallengeHeroBadge extends StatelessWidget {
  const _LocalChallengeHeroBadge(this.text, this.color);

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 18,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
  );
}
