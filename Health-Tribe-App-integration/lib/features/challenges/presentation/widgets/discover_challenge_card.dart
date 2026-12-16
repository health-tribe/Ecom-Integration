import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/challenge_shared_widgets.dart';

class DiscoverChallengeCard extends StatelessWidget {
  final DiscoverChallenge challenge;
  final bool isDark;
  final VoidCallback? onTap;
  final VoidCallback? onJoinTap;
  final double? width;
  final double? height;
  final EdgeInsetsGeometry? margin;
  final Widget? trailingBadge;
  final bool showJoinedCount;

  const DiscoverChallengeCard({
    super.key,
    required this.challenge,
    required this.isDark,
    this.onTap,
    this.onJoinTap,
    this.width,
    this.height,
    this.margin,
    this.trailingBadge,
    this.showJoinedCount = true,
  });

  @override
  Widget build(BuildContext context) {
    if (width != null) {
      return _buildVerticalCard(context);
    }
    return _buildHorizontalCard();
  }

  String _formatRewardAmount(int points) {
    if (points >= 1000) {
      final k = (points / 1000).toStringAsFixed(1);
      final cleanK = k.endsWith('.0') ? k.substring(0, k.length - 2) : k;
      return '${cleanK}k';
    }
    return '$points';
  }

  Color _parseHexColor(String? hex, Color fallback) {
    if (hex == null) return fallback;
    var cleaned = hex.trim();
    if (cleaned.isEmpty) return fallback;
    if (cleaned.startsWith('#')) {
      cleaned = cleaned.substring(1);
    } else if (cleaned.startsWith('0x') || cleaned.startsWith('0X')) {
      cleaned = cleaned.substring(2);
    }
    if (cleaned.length == 6) {
      cleaned = 'FF$cleaned';
    }
    if (cleaned.length != 8) return fallback;
    final parsed = int.tryParse(cleaned, radix: 16);
    return parsed != null ? Color(parsed) : fallback;
  }

  Widget _buildHorizontalCard() {
    final cardBg = isDark
        ? _parseHexColor(challenge.cardBgColorDark, const Color(0xFF17261E))
        : _parseHexColor(challenge.cardBgColor, Colors.white);
    final imageBg = _parseHexColor(
      challenge.cardImageBgColor,
      isDark ? const Color(0xFF24372B) : const Color(0xFFFFFBDE),
    );
    final border = _parseHexColor(
      challenge.cardBorderColor,
      isDark ? Colors.white24 : const Color(0xFFDADADA),
    );
    final badgeBg = _parseHexColor(
      challenge.badgeBgColor,
      const Color(0xFF14AE5C),
    );
    final badgeText = _parseHexColor(challenge.badgeTextColor, Colors.white);
    final titleColor = _parseHexColor(
      challenge.titleTextColor,
      isDark ? Colors.white : const Color(0xFF333333),
    );
    final subtitleColor = _parseHexColor(
      challenge.subtitleTextColor,
      isDark ? Colors.white70 : const Color(0xFF5D5D5D),
    );
    final metaColor = _parseHexColor(
      challenge.metaTextColor,
      isDark ? Colors.white70 : const Color(0xFF343434),
    );
    final duration = challenge.duration.trim().toLowerCase();
    final metric = _buildCardMetric(metaColor);

    return Padding(
      padding: margin ?? const EdgeInsets.only(left: 16, right: 16, bottom: 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final imageWidth = (constraints.maxWidth * 126 / 360)
              .clamp(0.0, 126.0)
              .toDouble();
          return Material(
            color: cardBg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: border),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: Stack(
                children: [
                  Positioned(
                    left: 10,
                    top: 8,
                    width: imageWidth,
                    height: imageWidth * 136 / 126,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: ColoredBox(
                        color: imageBg,
                        child: _buildRightMedia(),
                      ),
                    ),
                  ),
                  ConstrainedBox(
                    constraints: BoxConstraints(minHeight: height ?? 153),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(imageWidth + 18, 18, 6, 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: EdgeInsets.only(
                                  right: duration.isEmpty ? 0 : 70,
                                ),
                                child: Text(
                                  challenge.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.dmSans(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                    color: titleColor,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                challenge.description,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.dmSans(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: subtitleColor,
                                ),
                              ),
                              if (trailingBadge != null) trailingBadge!,
                            ],
                          ),
                          if (metric != null)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: metric,
                            ),
                          if (showJoinedCount)
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                Flexible(
                                  child: Text(
                                    challenge.displayJoinedCount,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.dmSans(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w500,
                                      color: metaColor,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 5),
                                _buildJoinedCircles(),
                              ],
                            )
                          else
                            const SizedBox(height: 12),
                        ],
                      ),
                    ),
                  ),
                  if (duration.isNotEmpty)
                    Positioned(
                      top: 0,
                      right: 0,
                      width: 71,
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 24),
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        decoration: BoxDecoration(
                          color: badgeBg,
                          borderRadius: const BorderRadius.horizontal(
                            left: Radius.circular(12),
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          duration,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.dmSans(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: badgeText,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget? _buildCardMetric(Color metaColor) {
    final goalValue = challenge.goalValue?.trim();
    final hasGoal = goalValue != null && goalValue.isNotEmpty;
    final fallbackColor = const Color(0xFFAD9C2E);
    final highlightColor = _parseHexColor(
      hasGoal ? challenge.goalTextColor : challenge.rewardTextColor,
      fallbackColor,
    );
    final labelStyle = GoogleFonts.dmSans(
      fontSize: 10,
      fontWeight: FontWeight.w500,
      color: metaColor,
    );
    if (!hasGoal && challenge.points <= 0) {
      return challenge.isRewardEnabled == true
          ? Text(
              'Earn Rewards',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: labelStyle.copyWith(color: highlightColor, fontSize: 12),
            )
          : null;
    }

    final goalUnit = challenge.goalUnit?.trim();
    final value = hasGoal
        ? (goalUnit == null || goalUnit.isEmpty
              ? goalValue
              : '$goalValue $goalUnit')
        : 'C ${_formatRewardAmount(challenge.points)}';
    final prefix = hasGoal ? challenge.goalPrefix : challenge.rewardPrefix;
    final suffix = hasGoal ? challenge.goalSuffix : challenge.rewardSuffix;
    return Text.rich(
      TextSpan(
        style: labelStyle,
        children: [
          if (prefix != null && prefix.trim().isNotEmpty)
            TextSpan(text: '${prefix.trim()}   '),
          TextSpan(
            text: value,
            style: labelStyle.copyWith(
              fontSize: 20,
              fontWeight: FontWeight.w600,
              color: highlightColor,
            ),
          ),
          if (suffix != null && suffix.trim().isNotEmpty)
            TextSpan(text: '    ${suffix.trim()}'),
        ],
      ),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }

  Widget _buildJoinedCircles() {
    final circleColors = isDark
        ? const [Color(0xFF4B5563), Color(0xFF6B7280), Color(0xFF9CA3AF)]
        : const [Color(0xFFE2E2E2), Color(0xFFD4D4D4), Color(0xFFC4C4C4)];
    return SizedBox(
      width: 28,
      height: 12,
      child: Stack(
        children: List.generate(3, (index) {
          return Positioned(
            left: index * 8.0,
            child: Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                color: circleColors[index],
                shape: BoxShape.circle,
              ),
            ),
          );
        }),
      ),
    );
  }

  Widget _buildRightMedia() {
    if (challenge.isSvg && challenge.assetPath != null) {
      return SvgPicture.asset(
        challenge.assetPath!,
        fit: BoxFit.contain,
      );
    }
    if (challenge.assetPath != null) {
      return Image.asset(
        challenge.assetPath!,
        fit: BoxFit.contain,
        cacheWidth: 320,
      );
    }
    if (challenge.imageUrl != null && challenge.imageUrl!.isNotEmpty) {
      if (challenge.isSvg || challenge.imageUrl!.toLowerCase().contains('.svg')) {
        return SvgPicture.network(
          challenge.imageUrl!,
          fit: BoxFit.contain,
          placeholderBuilder: (_) => const Center(
            child: SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
          errorBuilder: (_, error, __) {
            if (kDebugMode) {
              debugPrint(
                '[DiscoverChallengeCard] SVG load failed for ${challenge.imageUrl}: $error',
              );
            }
            return _buildDefaultMediaFallback();
          },
        );
      }
      return ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: CachedNetworkImage(
          imageUrl: challenge.imageUrl!,
          fit: BoxFit.contain,
          memCacheWidth: 320,
          memCacheHeight: 320,
          placeholder: (_, __) => Container(
            color: isDark ? Colors.white10 : const Color(0xFFF0F1F3),
            child: const Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          ),
          errorWidget: (_, url, error) {
            if (kDebugMode) {
              debugPrint('[DiscoverChallengeCard] Image load failed for $url: $error');
            }
            return _buildDefaultMediaFallback();
          },
        ),
      );
    }
    return _buildDefaultMediaFallback();
  }

  Widget _buildDefaultMediaFallback() {
    return SvgPicture.asset(
      'assets/images/profile_challenges_start.svg',
      fit: BoxFit.contain,
      errorBuilder: (_, __, ___) => Center(
        child: Icon(
          Icons.fitness_center_rounded,
          color: isDark ? Colors.white38 : const Color(0xFF9CA3AF),
          size: 32,
        ),
      ),
    );
  }

  /// Legacy vertical card for fixed-width containers
  Widget _buildVerticalCard(BuildContext context) {
    final cardBg = isDark
        ? _parseHexColor(challenge.cardBgColorDark, const Color(0xFF1E1E1E))
        : _parseHexColor(challenge.cardBgColor, AppColors.grey20100);
    final titleColor = isDark ? AppColors.neutral100 : AppColors.pblack500;
    final subtitleColor = isDark ? Colors.white70 : AppColors.grey400;

    return Container(
      width: width,
      height: height ?? double.infinity,
      margin: margin ?? const EdgeInsets.only(right: 14),
      child: Material(
        color: cardBg,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
            onTap: onTap,
            child: Stack(
              fit: StackFit.expand,
              children: [
                // 1. Top Content (Title, Description, Joined metrics)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 14, 14, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Challenge Title
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              challenge.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.dmSans(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: titleColor,
                                height: 1.2,
                                letterSpacing: -0.2,
                              ),
                            ),
                          ),
                          if (trailingBadge != null || challenge.isJoined) ...[
                            const SizedBox(width: 6),
                            if (trailingBadge != null)
                              trailingBadge!
                            else if (challenge.isJoined)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.primary400,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  "Joined",
                                  style: GoogleFonts.dmSans(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                    color: const Color(0xFF14AE5C),
                                  ),
                                ),
                              ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 6),

                      // Description (Strengthen your core...)
                      Text(
                        challenge.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.dmSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w400,
                          color: subtitleColor,
                          height: 1.35,
                        ),
                      ),
                      const SizedBox(height: 10),

                      // Joined count + Overlapping avatar circles
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              challenge.displayJoinedCount,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.dmSans(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: titleColor,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          ParticipantAvatarStack(
                            isDark: isDark,
                            isUserJoined: challenge.isJoined,
                            circleSize: 18,
                            overlapOffset: 12,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                // 2. Bottom Image / Illustration
                // User requirement:
                // "the bootom image height need to as per the image but nt the width , had uploaded the assets called walking 10k."
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: _buildBottomMedia(),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
  }
  Widget _buildBottomMedia() {
    // 1. If SVG Asset (like Walking 10k.svg)
    if (challenge.isSvg && challenge.assetPath != null) {
      return SizedBox(
        height: challenge.bottomImageHeight,
        child: SvgPicture.asset(
          challenge.assetPath!,
          height: challenge.bottomImageHeight,
          fit: BoxFit.fitHeight,
        ),
      );
    }

    // 2. If standard Asset
    if (challenge.assetPath != null) {
      return Image.asset(
        challenge.assetPath!,
        height: challenge.bottomImageHeight,
        fit: BoxFit.fitHeight,
        cacheWidth: 320,
      );
    }

    // 3. If Network Image
    if (challenge.imageUrl != null) {
      if (challenge.isSvg || challenge.imageUrl!.toLowerCase().contains('.svg')) {
        return SizedBox(
          height: challenge.bottomImageHeight,
          child: SvgPicture.network(
            challenge.imageUrl!,
            height: challenge.bottomImageHeight,
            fit: BoxFit.contain,
          ),
        );
      }
      return ClipRRect(
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(16),
          topRight: Radius.circular(16),
        ),
        child: Image.network(
          challenge.imageUrl!,
          height: challenge.bottomImageHeight,
          width: 140,
          fit: BoxFit.cover,
          cacheWidth: 320,
          errorBuilder: (context, error, stackTrace) => Container(
            height: challenge.bottomImageHeight,
            width: 140,
            color: isDark ? Colors.white10 : Colors.grey[200],
            child: const Icon(Icons.fitness_center, color: Colors.grey),
          ),
        ),
      );
    }

    return const SizedBox.shrink();
  }
}
