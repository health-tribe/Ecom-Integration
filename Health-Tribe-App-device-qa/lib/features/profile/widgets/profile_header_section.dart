import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_svg/svg.dart';

import 'package:cached_network_image/cached_network_image.dart';

import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/network/authenticated_cached_image.dart';
import 'package:health_tribe_app/core/network/authenticated_media.dart';

import 'package:health_tribe_app/core/services/follow_service.dart';

import 'package:health_tribe_app/app/scaffold/bottomnavigation.dart';

import 'package:health_tribe_app/features/community/presentation/screens/followers_following_page.dart';

import 'package:health_tribe_app/features/settings/presentation/screens/settings_page.dart';

import 'package:health_tribe_app/app/widgets/home_action_drawer.dart';

import 'package:health_tribe_app/features/profile/presentation/screens/profile_edit_page.dart';

import 'package:health_tribe_app/features/profile/presentation/widgets/share_profile_sheet.dart';
import 'package:health_tribe_app/features/profile/domain/membership_state.dart';

class ProfileTopBar extends StatelessWidget {
  final VoidCallback? onClaimBadgePressed;
  final VoidCallback? onWalletPressed;
  final String badgeLabel;
  final MembershipStyle? style;
  final bool isClaiming;

  const ProfileTopBar({
    super.key,
    this.onClaimBadgePressed,
    this.onWalletPressed,
    this.badgeLabel = 'Claim Basic Membership',
    this.style,
    this.isClaiming = false,
  });

  @override
  Widget build(BuildContext context) {
    final resolvedStyle =
        style ?? MembershipStyle.forTier(ProfileMembershipTier.standard);
    final double statusBarHeight = MediaQuery.of(context).padding.top;
    final double topOffset = statusBarHeight > 0 ? statusBarHeight + 6 : 16.0;

    return Padding(
      padding: EdgeInsets.only(left: 16.0, right: 16.0, top: topOffset),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 48,
            height: 48,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () => openHomeActionDrawer(context),
                borderRadius: BorderRadius.circular(24),
                child: Center(
                  child: SvgPicture.string(
                    svgHeaderPlus,
                    width: 24,
                    height: 24,
                    colorFilter: const ColorFilter.mode(
                      Color(0xFF242424),
                      BlendMode.srcIn,
                    ),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: MembershipBadgeButton(
                label: badgeLabel,
                style: resolvedStyle,
                isLoading: isClaiming,
                onPressed:
                    onClaimBadgePressed ??
                    () {
                      ScaffoldMessenger.of(context)
                        ..hideCurrentSnackBar()
                        ..showSnackBar(
                          const SnackBar(
                            content: Text('Claim button tapped'),
                          ),
                        );
                    },
              ),
            ),
          ),
          if (onWalletPressed != null)
            _ProfileWalletButton(onPressed: onWalletPressed!),
          SizedBox(
            width: 48,
            height: 48,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () => _openSettings(context),
                borderRadius: BorderRadius.circular(24),
                child: Center(
                  child: SvgPicture.asset(
                    'assets/images/Menu.svg',
                    width: 24,
                    height: 24,
                    colorFilter: const ColorFilter.mode(
                      Color(0xFF242424),
                      BlendMode.srcIn,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _openSettings(BuildContext context) {
  return Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => const SettingsPage()),
  );
}

Future<void> _openQuickAvatarEdit(
  BuildContext context,
  WidgetRef ref, {
  required String displayName,
  required String avatarUrl,
}) async {
  final auth = ref.read(authProvider);
  final profile = auth.profile ?? const <String, dynamic>{};
  final didSave = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => ProfileEditPage(
        initialName: displayName,
        initialAvatarUrl: avatarUrl,
        initialBio: (profile['bio'] ?? profile['caption'] ?? '').toString(),
        avatarQuickEdit: true,
      ),
    ),
  );
  if (didSave == true && context.mounted) {
    clearAuthenticatedMediaCache();
    await ref.read(authProvider).refreshProfile();
  }
}

Future<void> _openProfileEdit(
  BuildContext context, {
  required String displayName,
  required String avatarUrl,
  required String bio,
}) {
  return Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => ProfileEditPage(
        initialName: displayName,
        initialAvatarUrl: avatarUrl,
        initialBio: bio,
      ),
    ),
  );
}

Future<void> _openShareProfile(
  BuildContext context, {
  required String displayName,
  required String avatarUrl,
}) {
  return showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => ShareProfileSheet(
      userName: displayName,
      avatarUrl: avatarUrl,
    ),
  );
}

/// Profile avatar with the quick-edit `+` action badge, reusable across
/// pre-claim and membership profile headers.
class ProfileQuickEditAvatar extends ConsumerWidget {
  final String displayName;
  final String avatarUrl;
  final double size;
  final bool circular;
  final double borderWidth;
  final bool centered;

  const ProfileQuickEditAvatar({
    super.key,
    required this.displayName,
    required this.avatarUrl,
    this.size = 88.0,
    this.circular = false,
    this.borderWidth = 0.0,
    this.centered = true,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final totalSize = size + (borderWidth * 2);
    final avatar = ProfileAvatar(
      name: displayName,
      avatarUrl: avatarUrl,
      size: size,
      circularClip: circular,
    );

    final framedAvatar = circular
        ? SizedBox(
            width: totalSize,
            height: totalSize,
            child: ClipPath(
              clipper: const _WavyCircleClipper(),
              child: ColoredBox(
                color: Colors.white,
                child: Padding(
                  padding: EdgeInsets.all(borderWidth > 0 ? borderWidth : 2.0),
                  child: ClipPath(
                    clipper: const _WavyCircleClipper(),
                    child: avatar,
                  ),
                ),
              ),
            ),
          )
        : borderWidth > 0
            ? Container(
                width: totalSize,
                height: totalSize,
                padding: EdgeInsets.all(borderWidth),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: avatar,
              )
            : avatar;

    final stack = SizedBox(
      width: totalSize,
      height: totalSize,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          GestureDetector(
            onTap: () => _openQuickAvatarEdit(
              context,
              ref,
              displayName: displayName,
              avatarUrl: avatarUrl,
            ),
            child: framedAvatar,
          ),
          Positioned(
            right: circular ? -2 : -8.5,
            bottom: circular ? -2 : -8.5,
            child: _QuickEditPlusBadge(
              onTap: () => _openQuickAvatarEdit(
                context,
                ref,
                displayName: displayName,
                avatarUrl: avatarUrl,
              ),
            ),
          ),
        ],
      ),
    );

    return centered ? Center(child: stack) : stack;
  }
}

class _QuickEditPlusBadge extends StatelessWidget {
  const _QuickEditPlusBadge({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF14AE5C),
      shape: const CircleBorder(
        side: BorderSide(color: Colors.white, width: 2.5),
      ),
      elevation: 2,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: const SizedBox(
          width: 30,
          height: 30,
          child: Icon(Icons.add, size: 20, color: Colors.white),
        ),
      ),
    );
  }
}

/// Unified stadium-shaped membership badge button styled by [MembershipStyle].
class MembershipBadgeButton extends StatelessWidget {
  const MembershipBadgeButton({
    super.key,
    required this.label,
    required this.style,
    this.onPressed,
    this.isLoading = false,
  });

  final String label;
  final MembershipStyle style;
  final VoidCallback? onPressed;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    const shape = StadiumBorder();
    final borderSide = style.badgeBorderColor != null
        ? BorderSide(color: style.badgeBorderColor!, width: 0.75)
        : BorderSide.none;

    return OutlinedButton(
      onPressed: isLoading ? null : onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: style.foregroundColor,
        disabledForegroundColor: style.foregroundColor,
        padding: EdgeInsets.zero,
        minimumSize: const Size(0, 48),
        shape: shape,
        side: BorderSide.none,
      ),
      child: Center(
        widthFactor: 1,
        heightFactor: 1,
        child: Ink(
          width: 150,
          decoration: ShapeDecoration(
            shape: StadiumBorder(side: borderSide),
            gradient: style.badgeGradient,
            shadows: style.badgeShadows,
          ),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: style.useBadgeHighlight
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    gradient: const RadialGradient(
                      center: Alignment(0, -0.95),
                      radius: 1.25,
                      colors: [Color(0xF2FFFFFF), Color(0x00FFFFFF)],
                    ),
                  )
                : null,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 32),
              child: Center(
                heightFactor: 1,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: isLoading
                      ? SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: style.foregroundColor,
                          ),
                        )
                      : Text(
                          label,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: style.foregroundColor,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Convenience wrapper for the default pre-claim Silver CTA button.
class SilverBadgeButton extends StatelessWidget {
  const SilverBadgeButton({
    super.key,
    required this.onPressed,
    this.label = 'Claim Basic Membership',
  });

  final VoidCallback onPressed;
  final String label;

  @override
  Widget build(BuildContext context) {
    return MembershipBadgeButton(
      label: label,
      style: MembershipStyle.forTier(ProfileMembershipTier.standard),
      onPressed: onPressed,
    );
  }
}

class ProfileAvatar extends StatefulWidget {
  final String name;
  final String avatarUrl;
  final double size;
  final VoidCallback? onTap;
  final bool circularClip;

  const ProfileAvatar({
    super.key,
    required this.name,
    required this.avatarUrl,
    this.size = 88.0,
    this.onTap,
    this.circularClip = false,
  });

  @override
  State<ProfileAvatar> createState() => _ProfileAvatarState();
}

class _ProfileAvatarState extends State<ProfileAvatar> {
  @override
  Widget build(BuildContext context) {
    final initials = widget.name.trim().isEmpty
        ? 'U'
        : widget.name
              .trim()
              .split(RegExp(r'\s+'))
              .where((part) => part.isNotEmpty)
              .take(2)
              .map((part) => part[0].toUpperCase())
              .join();

    final fallback = _AvatarFallback(initials: initials);
    final url = widget.avatarUrl.trim();
    return GestureDetector(
      onTap: widget.onTap,
      child: Container(
        width: widget.size,
        height: widget.size,
        decoration: BoxDecoration(
          color: const Color(0xFFF2F2F2),
          shape: widget.circularClip ? BoxShape.circle : BoxShape.rectangle,
          borderRadius: widget.circularClip ? null : BorderRadius.circular(22),
        ),
        clipBehavior: Clip.antiAlias,
        child: url.isEmpty
            ? fallback
            : AuthenticatedCachedImage(
                imageUrl: url,
                fit: BoxFit.cover,
                width: double.infinity,
                height: double.infinity,
                memCacheWidth: (widget.size * 2.5).round(),
                memCacheHeight: (widget.size * 2.5).round(),
                placeholder: (_, __) => fallback,
                errorWidget: (_, __, error) {
                  debugPrint(
                    '[ProfileAvatar] Failed to load image: $error',
                  );
                  return fallback;
                },
              ),
      ),
    );
  }
}

class _AvatarFallback extends StatelessWidget {
  final String initials;

  const _AvatarFallback({required this.initials});

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFFF0F0F0),

      alignment: Alignment.center,

      child: Text(
        initials,

        style: const TextStyle(
          fontSize: 20,

          fontWeight: FontWeight.w700,

          color: Color(0xFF555555),
        ),
      ),
    );
  }
}

class ProfileStatItem extends StatelessWidget {
  final String label;

  final String value;

  const ProfileStatItem({super.key, required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,

      children: [
        Text(
          label,

          style: const TextStyle(
            fontSize: 14,

            fontWeight: FontWeight.w500,

            color: Color(0xFF9A9A9A),
          ),
        ),

        const SizedBox(height: 6),

        Text(
          value,

          style: const TextStyle(
            fontSize: 22,

            fontWeight: FontWeight.w800,

            color: Color(0xFF242424),
          ),
        ),
      ],
    );
  }
}

class ProfileStatsSection extends ConsumerWidget {
  final Map<String, dynamic> profile;

  final String displayName;

  final int userStoriesCount;

  const ProfileStatsSection({
    super.key,

    required this.profile,

    required this.displayName,

    this.userStoriesCount = 0,
  });

  Future<void> _refreshCounts(WidgetRef ref, String userId) async {
    try {
      final counts = await FollowService.getFollowCounts(userId);

      ref
          .read(followProvider.notifier)
          .updateUserCounts(
            userId,

            followersCount: counts['followers_count'],

            followingCount: counts['following_count'],
          );

      ref.read(followProvider.notifier).refreshFollowing(userId);
    } catch (error) {
      debugPrint('[ProfileStatsSection] Failed to refresh counts: $error');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final followState = ref.watch(followProvider);

    final userId = profile['id']?.toString() ?? '';

    final storiesCount = userStoriesCount > 0
        ? userStoriesCount.toString()
        : (profile['stories_count']?.toString() ?? '0');

    final rawFollowers =
        int.tryParse(profile['followers_count']?.toString() ?? '0') ?? 0;

    final rawFollowing =
        int.tryParse(profile['following_count']?.toString() ?? '0') ?? 0;

    final displayFollowersCount = userId.isNotEmpty
        ? followState.getFollowersCount(userId, rawFollowers)
        : rawFollowers;

    // Follow counts can decrease after Unfollow; never retain the old maximum.

    final displayFollowingCount = userId.isNotEmpty
        ? followState.getFollowingCount(userId, rawFollowing)
        : rawFollowing;

    return Container(
      height: 72,

      padding: const EdgeInsets.symmetric(horizontal: 16.0),

      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,

        children: [
          Expanded(
            child: ProfileStatItem(label: 'Stories', value: storiesCount),
          ),

          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,

              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => FollowersFollowingPage(
                      userId: userId.isNotEmpty ? userId : null,

                      initialTab: FollowersFollowingTab.followers,

                      userName: displayName,

                      initialFollowersCount: displayFollowersCount,

                      initialFollowingCount: displayFollowingCount,
                    ),
                  ),
                );

                if (context.mounted && userId.isNotEmpty) {
                  await _refreshCounts(ref, userId);
                }
              },

              child: ProfileStatItem(
                label: 'Followers',

                value: displayFollowersCount.toString(),
              ),
            ),
          ),

          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,

              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => FollowersFollowingPage(
                      userId: userId.isNotEmpty ? userId : null,

                      initialTab: FollowersFollowingTab.following,

                      userName: displayName,

                      initialFollowersCount: displayFollowersCount,

                      initialFollowingCount: displayFollowingCount,
                    ),
                  ),
                );

                if (context.mounted && userId.isNotEmpty) {
                  await _refreshCounts(ref, userId);
                }
              },

              child: ProfileStatItem(
                label: 'Following',

                value: displayFollowingCount.toString(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class ProfileActionButtons extends StatelessWidget {
  final String displayName;

  final String avatarUrl;

  final String bio;
  final VoidCallback? onFindFriends;
  final bool findFriendsExpanded;

  const ProfileActionButtons({
    super.key,

    required this.displayName,

    required this.avatarUrl,

    required this.bio,
    this.onFindFriends,
    this.findFriendsExpanded = false,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),

      child: Row(
        children: [
          Expanded(
            child: Container(
              height: 42,

              decoration: BoxDecoration(
                color: Colors.white,

                borderRadius: BorderRadius.circular(12),
              ),

              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),

                child: Material(
                  color: Colors.transparent,

                  child: InkWell(
                    onTap: () => _openProfileEdit(
                      context,
                      displayName: displayName,
                      avatarUrl: avatarUrl,
                      bio: bio,
                    ),

                    child: const Center(
                      child: Text(
                        'Edit Profile',

                        style: TextStyle(
                          fontSize: 15,

                          fontWeight: FontWeight.w600,

                          color: Color(0xFF242424),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),

          const SizedBox(width: 12),

          Expanded(
            child: Container(
              height: 42,

              decoration: BoxDecoration(
                color: Colors.white,

                borderRadius: BorderRadius.circular(12),
              ),

              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),

                child: Material(
                  color: Colors.transparent,

                  child: InkWell(
                    onTap: () => _openShareProfile(
                      context,
                      displayName: displayName,
                      avatarUrl: avatarUrl,
                    ),

                    child: const Center(
                      child: Text(
                        'Share Profile',

                        style: TextStyle(
                          fontSize: 15,

                          fontWeight: FontWeight.w600,

                          color: Color(0xFF242424),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),

          if (onFindFriends != null) ...[
            const SizedBox(width: 10),
            _FindFriendsButton(
              onTap: onFindFriends!,
              isExpanded: findFriendsExpanded,
            ),
          ],
        ],
      ),
    );
  }
}

class _FindFriendsButton extends StatelessWidget {
  const _FindFriendsButton({
    required this.onTap,
    required this.isExpanded,
    this.height = 42,
  });

  final VoidCallback onTap;
  final bool isExpanded;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: isExpanded ? 'Close find friends' : 'Find friends',
      child: Material(
        color: isExpanded ? const Color(0xFFE8F7EF) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            width: 44,
            height: height,
            child: Icon(
              isExpanded
                  ? Icons.person_search_rounded
                  : Icons.person_search_outlined,
              color: const Color(0xFF242424),
              size: 23,
            ),
          ),
        ),
      ),
    );
  }
}

class _ProfileWalletButton extends StatelessWidget {
  const _ProfileWalletButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: IconButton(
        tooltip: 'Wallet',
        onPressed: onPressed,
        padding: const EdgeInsets.all(6),
        icon: Ink(
          width: 36,
          height: 36,
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            gradient: MembershipStyle.silverCardGradient,
          ),
          child: const Icon(
            Icons.account_balance_wallet_outlined,
            size: 20,
            color: Color(0xFF24262D),
          ),
        ),
      ),
    );
  }
}

/// Claimed membership profile header card driven by [MembershipStyle].
class MembershipProfileHeader extends StatelessWidget {
  const MembershipProfileHeader({
    super.key,
    required this.profile,
    required this.displayName,
    required this.avatarUrl,
    required this.bio,
    required this.style,
    required this.badgeLabel,
    this.userStoriesCount = 0,
    this.onBadgePressed,
    this.onWalletPressed,
    this.onFindFriends,
    this.findFriendsExpanded = false,
  });

  final Map<String, dynamic> profile;
  final String displayName;
  final String avatarUrl;
  final String bio;
  final MembershipStyle style;
  final String badgeLabel;
  final int userStoriesCount;
  final VoidCallback? onBadgePressed;
  final VoidCallback? onWalletPressed;
  final VoidCallback? onFindFriends;
  final bool findFriendsExpanded;

  @override
  Widget build(BuildContext context) {
    final double statusBarHeight = MediaQuery.of(context).padding.top;
    final double topOffset = statusBarHeight > 0 ? statusBarHeight + 6 : 8.0;

    return Container(
      margin: EdgeInsets.fromLTRB(4, topOffset, 4, 0),
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        gradient: style.outerRimGradient,
        borderRadius: const BorderRadius.all(Radius.circular(34)),
      ),
      child: ClipRRect(
        borderRadius: const BorderRadius.all(Radius.circular(32)),
        child: DecoratedBox(
          decoration: BoxDecoration(gradient: style.headerGradient),
          child: CustomPaint(
            painter: style.useBrushedGoldPainter
                ? const BrushedGoldPainter()
                : null,
            child: Container(
              margin: const EdgeInsets.all(5),
              padding: const EdgeInsets.fromLTRB(8, 11, 8, 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(27),
                border: style.useBrushedGoldPainter
                    ? null
                    : Border.all(color: Colors.white, width: 0.75),
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      IconButton(
                        onPressed: () => openHomeActionDrawer(context),
                        icon: SvgPicture.string(
                          svgHeaderPlus,
                          width: 24,
                          height: 24,
                          colorFilter: ColorFilter.mode(
                            style.foregroundColor,
                            BlendMode.srcIn,
                          ),
                        ),
                        tooltip: 'Create',
                      ),
                      Expanded(
                        child: Center(
                          child: MembershipBadgeButton(
                            label: badgeLabel,
                            style: style,
                            onPressed: onBadgePressed,
                          ),
                        ),
                      ),
                      if (onWalletPressed != null)
                        _ProfileWalletButton(onPressed: onWalletPressed!),
                      IconButton(
                        onPressed: () => _openSettings(context),
                        icon: SvgPicture.asset(
                          'assets/images/Menu.svg',
                          width: 24,
                          height: 24,
                          colorFilter: ColorFilter.mode(
                            style.foregroundColor,
                            BlendMode.srcIn,
                          ),
                        ),
                        tooltip: 'Menu',
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      ProfileQuickEditAvatar(
                        displayName: displayName,
                        avatarUrl: avatarUrl,
                        size: 74,
                        circular: true,
                        borderWidth: 3.0,
                        centered: false,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: style.foregroundColor,
                                fontSize: 25,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              bio.trim().isEmpty ? 'Bio/Caption' : bio,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Color(0xFF555555)),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  ProfileStatsSection(
                    profile: profile,
                    displayName: displayName,
                    userStoriesCount: userStoriesCount,
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton(
                          onPressed: () => _openProfileEdit(
                            context,
                            displayName: displayName,
                            avatarUrl: avatarUrl,
                            bio: bio,
                          ),
                          style: FilledButton.styleFrom(
                            backgroundColor: style.foregroundColor,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            minimumSize: const Size(0, 36),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 6,
                            ),
                          ),
                          child: const Text(
                            'Edit Profile',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => _openShareProfile(
                            context,
                            displayName: displayName,
                            avatarUrl: avatarUrl,
                          ),
                          style: OutlinedButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: style.foregroundColor,
                            side: BorderSide(color: style.foregroundColor),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            minimumSize: const Size(0, 36),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 6,
                            ),
                          ),
                          child: const Text(
                            'Share Profile',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                      if (onFindFriends != null) ...[
                        const SizedBox(width: 10),
                        _FindFriendsButton(
                          onTap: onFindFriends!,
                          isExpanded: findFriendsExpanded,
                          height: 36,
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Brushed metallic gold grain and inset border painter for Gold tier.
class BrushedGoldPainter extends CustomPainter {
  const BrushedGoldPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final inset = (Offset.zero & size).deflate(5);
    if (inset.isEmpty) return;
    canvas.drawRRect(
      RRect.fromRectAndRadius(inset, const Radius.circular(27)),
      Paint()
        ..shader = MembershipStyle.goldInsetGradient.createShader(inset)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(BrushedGoldPainter oldDelegate) => false;
}

/// Horizontal reward onboarding card shown in Silver and Gold profile states.
class RewardTaskCard extends StatelessWidget {
  const RewardTaskCard({
    super.key,
    required this.title,
    required this.reward,
    required this.action,
    required this.icon,
    required this.onPressed,
    this.dark = false,
    this.isCompleted = false,
  });

  final String title;
  final String reward;
  final String action;
  final IconData icon;
  final bool dark;
  final bool isCompleted;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final foreground = dark ? Colors.white : MembershipStyle.charcoal;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF45474C) : const Color(0xFFB4BAB5),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Icon(icon, color: foreground),
                if (isCompleted)
                  Icon(
                    Icons.check_circle_rounded,
                    color: foreground,
                    size: 18,
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              title,
              style: TextStyle(
                color: foreground,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              reward,
              style: TextStyle(color: foreground),
            ),
            const SizedBox(height: 6),
            FilledButton(
              onPressed: isCompleted ? null : onPressed,
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: MembershipStyle.charcoal,
                disabledBackgroundColor: Colors.white70,
                disabledForegroundColor: MembershipStyle.charcoal,
              ),
              child: Text(action),
            ),
          ],
        ),
      ),
    );
  }
}

Path _buildWavyCirclePath(Size size, {double inset = 0}) {
  final center = Offset(size.width / 2, size.height / 2);
  final baseRadius = math.max(0.0, (math.min(size.width, size.height) / 2) - inset);
  final amp1 = baseRadius * 0.026;
  final amp2 = baseRadius * 0.014;
  final rMax = baseRadius - amp1 - amp2;
  const steps = 180;

  final path = Path();
  for (var i = 0; i <= steps; i++) {
    final theta = (i / steps) * 2 * math.pi;
    final r = rMax + amp1 * math.sin(24 * theta) + amp2 * math.cos(13 * theta);
    final x = center.dx + r * math.cos(theta);
    final y = center.dy + r * math.sin(theta);
    if (i == 0) {
      path.moveTo(x, y);
    } else {
      path.lineTo(x, y);
    }
  }
  path.close();
  return path;
}

class _WavyCircleClipper extends CustomClipper<Path> {
  const _WavyCircleClipper();

  @override
  Path getClip(Size size) => _buildWavyCirclePath(size);

  @override
  bool shouldReclip(covariant _WavyCircleClipper oldClipper) => false;
}
