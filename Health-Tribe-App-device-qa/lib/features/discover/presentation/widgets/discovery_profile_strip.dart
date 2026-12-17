import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shimmer/shimmer.dart';

import 'package:health_tribe_app/core/network/authenticated_cached_image.dart';
import 'package:health_tribe_app/features/discover/domain/models/discovery_models.dart';

/// Horizontal profile discovery strip driven by `content_type == "PROFILE"`.
///
/// Uses the Figma 76x76 story-ring spec with initials fallback and displays an
/// inline loading indicator on the tapped avatar while story access is
/// revalidated via `GET /api/discovery/profiles/{user_id}/stories/latest`.
class DiscoveryProfileStrip extends StatelessWidget {
  final String title;
  final List<DiscoveryProfileItem> profiles;
  final bool isLoading;
  final String? loadingUserId;
  final bool tapsEnabled;
  final ValueChanged<DiscoveryProfileItem> onTapProfile;

  const DiscoveryProfileStrip({
    super.key,
    required this.title,
    required this.profiles,
    required this.onTapProfile,
    this.isLoading = false,
    this.loadingUserId,
    this.tapsEnabled = true,
  });

  static const double outerRingSize = 76.0;
  static const double innerAvatarSize = 68.0;
  static const double itemSpacing = 12.0;

  @override
  Widget build(BuildContext context) {
    if (!isLoading && profiles.isEmpty) {
      return const SizedBox.shrink();
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 100,
          child: isLoading && profiles.isEmpty
              ? _buildShimmerList(isDark)
              : ListView.separated(
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: profiles.length,
                  separatorBuilder: (_, __) => const SizedBox(width: itemSpacing),
                  itemBuilder: (context, index) {
                    final profile = profiles[index];
                    return _DiscoveryProfileRingItem(
                      profile: profile,
                      isDark: isDark,
                      isBusy: loadingUserId == profile.id,
                      onTap: tapsEnabled ? () => onTapProfile(profile) : null,
                    );
                  },
                ),
        ),
        const SizedBox(height: 18),
      ],
    );
  }

  Widget _buildShimmerList(bool isDark) {
    final baseColor = isDark ? Colors.white12 : const Color(0xFFE5E7EB);
    final highlightColor = isDark ? Colors.white24 : const Color(0xFFF3F4F6);

    return ListView.separated(
      scrollDirection: Axis.horizontal,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      itemCount: 5,
      separatorBuilder: (_, __) => const SizedBox(width: itemSpacing),
      itemBuilder: (_, __) => Shimmer.fromColors(
        baseColor: baseColor,
        highlightColor: highlightColor,
        child: SizedBox(
          width: outerRingSize,
          child: Column(
            children: [
              Container(
                width: outerRingSize,
                height: outerRingSize,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 6),
              Container(
                width: 58,
                height: 12,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DiscoveryProfileRingItem extends StatelessWidget {
  final DiscoveryProfileItem profile;
  final bool isDark;
  final bool isBusy;
  final VoidCallback? onTap;

  const _DiscoveryProfileRingItem({
    required this.profile,
    required this.isDark,
    required this.isBusy,
    required this.onTap,
  });

  static const SweepGradient _activeRingGradient = SweepGradient(
    colors: [
      Color(0xFF22C55E),
      Color(0xFF06B6D4),
      Color(0xFF2563EB),
      Color(0xFF7C3AED),
      Color(0xFFEC4899),
      Color(0xFFF97316),
      Color(0xFFEAB308),
      Color(0xFF22C55E),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final surfaceColor = isDark ? const Color(0xFF121212) : Colors.white;
    const labelColor = Color(0xFF9CA3AF);

    return GestureDetector(
      onTap: isBusy ? null : onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: DiscoveryProfileStrip.outerRingSize,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: DiscoveryProfileStrip.outerRingSize,
              height: DiscoveryProfileStrip.outerRingSize,
              padding: const EdgeInsets.all(2.5),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: profile.hasActiveStory ? _activeRingGradient : null,
                color: profile.hasActiveStory
                    ? null
                    : (isDark ? Colors.white24 : const Color(0xFFD1D5DB)),
              ),
              child: Container(
                padding: const EdgeInsets.all(1.5),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: surfaceColor,
                ),
                child: ClipOval(
                  child: SizedBox(
                    width: DiscoveryProfileStrip.innerAvatarSize,
                    height: DiscoveryProfileStrip.innerAvatarSize,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _buildAvatar(),
                        if (isBusy)
                          Container(
                            color: Colors.black38,
                            alignment: Alignment.center,
                            child: const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            SizedBox(
              width: DiscoveryProfileStrip.outerRingSize,
              height: 17,
              child: Text(
                profile.fullName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: GoogleFonts.dmSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w400,
                  height: 1.3,
                  color: labelColor,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAvatar() {
    final url = profile.avatarUrl;
    if (url == null || url.isEmpty) {
      return _buildInitialsFallback();
    }

    return AuthenticatedCachedImage(
      imageUrl: url,
      fit: BoxFit.cover,
      width: DiscoveryProfileStrip.innerAvatarSize,
      height: DiscoveryProfileStrip.innerAvatarSize,
      memCacheWidth: 160,
      memCacheHeight: 160,
      placeholder: (_, __) => _buildInitialsFallback(),
      errorWidget: (_, __, ___) => _buildInitialsFallback(),
    );
  }

  Widget _buildInitialsFallback() {
    final initial = profile.fullName.isNotEmpty
        ? profile.fullName[0].toUpperCase()
        : 'T';
    return Container(
      color: isDark ? const Color(0xFF1F2937) : const Color(0xFFE5E7EB),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: GoogleFonts.dmSans(
          fontSize: 22,
          fontWeight: FontWeight.w600,
          color: isDark ? Colors.white70 : const Color(0xFF4B5563),
        ),
      ),
    );
  }
}
