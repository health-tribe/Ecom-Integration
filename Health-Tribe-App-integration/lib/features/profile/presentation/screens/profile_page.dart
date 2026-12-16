import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/garden_stats_service.dart';
import 'package:health_tribe_app/core/services/buddy_service.dart';
import 'package:health_tribe_app/core/services/follow_service.dart';
import 'package:health_tribe_app/core/models/tribe_model.dart'
    show SuggestedUser;
import 'package:health_tribe_app/app/scaffold/bottomnavigation.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';
import 'package:health_tribe_app/features/profile/tabs/profile_challenges_tab.dart';
import 'package:health_tribe_app/features/profile/tabs/profile_health_tab.dart';
import 'package:health_tribe_app/features/profile/tabs/profile_posts_tab.dart';
import 'package:health_tribe_app/features/profile/tabs/profile_victory_tab.dart';
import 'package:health_tribe_app/features/stories/presentation/widgets/user_stories_matrix_grid.dart';
import 'package:health_tribe_app/features/profile/domain/membership_state.dart';
import 'package:health_tribe_app/features/profile/presentation/screens/health_tribe_club_page.dart';
import 'package:health_tribe_app/features/profile/presentation/screens/health_tribe_club_perks_page.dart';
import 'package:health_tribe_app/features/profile/presentation/screens/profile_edit_page.dart';
import 'package:health_tribe_app/features/profile/presentation/widgets/basic_membership_claim_sheet.dart';
import 'package:health_tribe_app/features/profile/providers/membership_provider.dart';
import 'package:health_tribe_app/features/rewards/providers/silver_club_rewards_provider.dart';
import 'package:health_tribe_app/features/rewards/providers/wallet_provider.dart';
import 'package:health_tribe_app/features/profile/widgets/profile_header_section.dart';
import 'package:health_tribe_app/features/profile/widgets/profile_suggested_people_section.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_experience.dart';
import 'package:health_tribe_app/features/challenges/providers/challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/services/challenges_coordinator.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/services/challenge_mock_service.dart';

class ProfilePage extends ConsumerStatefulWidget {
  const ProfilePage({super.key, this.isActive = true});

  final bool isActive;

  @override
  ConsumerState<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends ConsumerState<ProfilePage> {
  String _mindScoreValue = '---';
  bool _isExpanded = false;
  int _activeTab = 0;
  bool _isLoadingSuggestedPeople = true;
  bool _inviteScheduled = false;
  bool _claimInProgress = false;
  List<SuggestedUser> _suggestedPeople = const [];
  late final PageController _pageController;

  @override
  void initState() {
    super.initState();
    _pageController = PageController(initialPage: _activeTab);
    ref.read(authProvider).refreshProfile(notify: false);
    _loadMindScore();
    _loadSuggestedPeople();
    _loadFollowStats();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(storyProvider.notifier).initIfNeeded();
      }
    });
  }

  Future<void> _loadFollowStats() async {
    try {
      final auth = ref.read(authProvider);
      final userId =
          auth.user?['id']?.toString() ?? auth.profile?['id']?.toString() ?? '';
      if (userId.isEmpty) return;

      final counts = await FollowService.getFollowCounts(userId);
      if (!mounted) return;

      ref
          .read(followProvider.notifier)
          .updateUserCounts(
            userId,
            followersCount: counts['followers_count'],
            followingCount: counts['following_count'],
          );
      ref.read(followProvider.notifier).refreshFollowing(userId);
    } catch (_) {}
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _loadSuggestedPeople() async {
    try {
      final list = await BuddyService.getSuggestedUsers();
      if (!mounted) return;
      setState(() {
        _suggestedPeople = list;
        _isLoadingSuggestedPeople = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _suggestedPeople = const [];
        _isLoadingSuggestedPeople = false;
      });
    }
  }

  Future<void> _loadMindScore() async {
    final thoughtCount = await GardenStatsService.loadThoughtCount();
    if (!mounted) return;

    setState(() {
      _mindScoreValue = thoughtCount > 0 ? thoughtCount.toString() : '---';
    });
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final storyState = ref.watch(storyProvider);
    final isLoggedIn = auth.isLoggedIn;
    final profile = auth.profile ?? const <String, dynamic>{};
    final displayName = auth.displayName.trim().isEmpty
        ? (isLoggedIn ? 'User' : 'Guest')
        : auth.displayName;
    final avatarUrl = profile['avatar_url']?.toString() ?? '';
    final location = _profileLocation(profile);

    final currentUserId =
        auth.user?['id']?.toString() ??
        auth.profile?['id']?.toString() ??
        auth.profile?['user_id']?.toString();

    // Filter user's posts strictly by authenticated user ID
    final userPosts = (currentUserId != null && currentUserId.isNotEmpty)
        ? storyState.posts
              .where((p) => p.userId != null && p.userId == currentUserId)
              .toList()
        : <StoryPost>[];

    final userStories = ref
        .read(storyProvider.notifier)
        .storiesForUser(
          currentUserId ?? '',
          fallbackAuthorName: displayName,
          profilePosts: currentUserId == null || currentUserId.isEmpty
              ? const []
              : ref.watch(profileStoryHistoryProvider(currentUserId)).asData?.value ?? const [],
        );

    final bio =
        profile['bio']?.toString() ?? profile['caption']?.toString() ?? '';
    final membership = ref.watch(profileMembershipProvider);
    final style = MembershipStyle.forTier(membership.tier);
    _scheduleBasicMembershipInvite(membership);

    return Scaffold(
      extendBody: true,
      backgroundColor: style.scaffoldBackground,
      body: BottomNavSwipeContainer(
        activeIndex: 4,
        child: BottomNavSafeBody(
          top: false,
          extend: true,
          padding: EdgeInsets.zero,
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            padding: EdgeInsets.only(
              bottom: Bottomnavigation.recommendedBodyBottomPadding(context),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (membership.isClaimed) ...[
                  MembershipProfileHeader(
                    profile: profile,
                    displayName: displayName,
                    avatarUrl: avatarUrl,
                    bio: bio,
                    style: style,
                    badgeLabel: membership.badgeLabel,
                    userStoriesCount: userPosts.length,
                    onBadgePressed: () => _openMembershipDetails(membership),
                    onFindFriends: () =>
                        setState(() => _isExpanded = !_isExpanded),
                    findFriendsExpanded: _isExpanded,
                  ),
                  if (_isExpanded)
                    ProfileSuggestedPeopleSection(
                      isLoading: _isLoadingSuggestedPeople,
                      suggestedPeople: _suggestedPeople,
                      onClose: () => setState(() => _isExpanded = false),
                    ),
                  const SizedBox(height: 14),
                  _buildRewardTasksStrip(
                    context,
                    tasks: membership.tasks,
                    displayName: displayName,
                    avatarUrl: avatarUrl,
                    bio: bio,
                  ),
                ] else ...[
                  ProfileTopBar(
                    style: style,
                    badgeLabel: membership.badgeLabel,
                    isClaiming: membership.isClaiming,
                    onClaimBadgePressed: _openBasicMembershipClaimDrawer,
                  ),
                  const SizedBox(height: 8),
                  ProfileQuickEditAvatar(
                    displayName: displayName,
                    avatarUrl: avatarUrl,
                  ),
                  const SizedBox(height: 12),
                  Center(
                    child: Text(
                      displayName,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.dmSans(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        height: 1.2,
                        letterSpacing: 0.22,
                        color: const Color(0xFF242424),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Center(
                    child: Text(
                      bio.isEmpty ? 'Bio/Caption' : bio,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: Color(0xFF9A9A9A),
                      ),
                    ),
                  ),
                  const SizedBox(height: 17),
                  ProfileStatsSection(
                    profile: profile,
                    displayName: displayName,
                    userStoriesCount: userPosts.length,
                  ),
                  const SizedBox(height: 16),
                  ProfileActionButtons(
                    displayName: displayName,
                    avatarUrl: avatarUrl,
                    bio: bio,
                    onFindFriends: () =>
                        setState(() => _isExpanded = !_isExpanded),
                    findFriendsExpanded: _isExpanded,
                  ),
                  if (_isExpanded)
                    ProfileSuggestedPeopleSection(
                      isLoading: _isLoadingSuggestedPeople,
                      suggestedPeople: _suggestedPeople,
                      onClose: () => setState(() => _isExpanded = false),
                    ),
                ],
                const SizedBox(height: 24),
                ColoredBox(
                  color: style.tabBarBackground,
                  child: _buildTabBar(),
                ),
                _buildTabContent(
                  userPosts: userPosts,
                  currentUserId: currentUserId ?? '',
                  displayName: displayName,
                  userStoriesCount: userStories.length,
                ),
                const SizedBox(height: 100),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _scheduleBasicMembershipInvite(ProfileMembershipState membership) {
    if (!widget.isActive ||
        _inviteScheduled ||
        !membership.isLoaded ||
        membership.isClaimed ||
        membership.hasSeenSilverInvite) {
      return;
    }
    _inviteScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted ||
          !widget.isActive ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      final current = ref.read(profileMembershipProvider);
      if (current.isClaimed || current.hasSeenSilverInvite) {
        return;
      }
      unawaited(
        ref.read(profileMembershipProvider.notifier).markSilverInviteSeen(),
      );
      await _openBasicMembershipClaimDrawer();
    });
  }

  Future<void> _openBasicMembershipClaimDrawer() async {
    if (_claimInProgress ||
        !ref.read(profileMembershipProvider).canClaimSilver) {
      return;
    }
    final start = await showBasicMembershipClaimSheet(context);
    if (!mounted || !start) return;
    await _handleBasicMembershipClaim();
  }

  Future<void> _handleBasicMembershipClaim() async {
    if (_claimInProgress ||
        !ref.read(profileMembershipProvider).canClaimSilver) {
      return;
    }
    _claimInProgress = true;
    try {
      await claimBasicMembership(
        context: context,
        ref: ref,
        onClaimed: () {
          ref.invalidate(silverClubMilestonesProvider);
          ref.invalidate(walletBalanceProvider);
        },
      );
    } finally {
      _claimInProgress = false;
    }
  }

  void _openMembershipDetails(ProfileMembershipState membership) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => HealthTribeClubPerksPage(
          onSelectProfileTab: _onTabTapped,
        ),
      ),
    );
  }

  Widget _buildRewardTasksStrip(
    BuildContext context, {
    required List<MembershipRewardTask> tasks,
    required String displayName,
    required String avatarUrl,
    required String bio,
  }) {
    return LayoutBuilder(
      builder: (context, viewport) {
        final cardWidth = (viewport.maxWidth * 0.67)
            .clamp(150.0, 245.0)
            .toDouble();
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              for (final (index, task) in tasks.indexed)
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: SizedBox(
                    width: cardWidth,
                    child: RewardTaskCard(
                      dark: index.isOdd,
                      title: task.title,
                      reward: task.rewardLabel,
                      action: task.actionLabel,
                      icon: task.icon,
                      isCompleted: task.isCompleted,
                      onPressed: () => _handleRewardTask(
                        task,
                        displayName: displayName,
                        avatarUrl: avatarUrl,
                        bio: bio,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _handleRewardTask(
    MembershipRewardTask task, {
    required String displayName,
    required String avatarUrl,
    required String bio,
  }) async {
    switch (task.destination) {
      case MembershipTaskDestination.editProfile:
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ProfileEditPage(
              initialName: displayName,
              initialAvatarUrl: avatarUrl,
              initialBio: bio,
            ),
          ),
        );
        if (!mounted) return;
        final auth = ref.read(authProvider);
        ref.read(profileMembershipProvider.notifier).syncContext(
          hasCompletedProfile: auth.hasProfileName ? true : null,
        );
        await _syncSilverClubAfterTask();
      case MembershipTaskDestination.logMeal:
        navigateToBottomNavTab(
          context,
          currentIndex: VisibleTabIndex.profile,
          targetIndex: VisibleTabIndex.klik,
        );
      case MembershipTaskDestination.connectHealth:
        _onTabTapped(3);
      case MembershipTaskDestination.challenge:
        final challenges = ref.read(discoverChallengesProvider).allChallenges;
        DiscoverChallenge? match;
        for (final c in challenges) {
          if (task.challengeId != null && c.id == task.challengeId) {
            match = c;
            break;
          }
          final titleLower = c.title.toLowerCase();
          if (titleLower.contains('meal') || titleLower.contains('7-day')) {
            match ??= c;
          }
        }
        if (match != null) {
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => buildChallengeExperience(challenge: match!),
            ),
          );
          if (!mounted) return;
          await _syncSilverClubAfterTask();
        } else {
          _onTabTapped(2);
        }
    }
  }

  Future<void> _syncSilverClubAfterTask() async {
    final membership = ref.read(profileMembershipProvider);
    if (!membership.isLoaded || !membership.isClaimed) return;
    ref.invalidate(silverClubMilestonesProvider);
    ref.invalidate(walletBalanceProvider);
  }

  void _onTabTapped(int index) {
    if (_activeTab == index) return;
    setState(() {
      _activeTab = index;
    });
    _pageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
    );
  }

  Widget _buildTabBar() {
    return Container(
      height: 28,
      decoration: const BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Color(0xFFECECEC), width: 1.0),
        ),
      ),
      child: Row(
        children: [
          _buildTabItem(
            0,
            _activeTab == 0
                ? 'assets/images/posts_filled.svg'
                : 'assets/images/posts.svg',
          ),
          _buildTabItem(
            1,
            _activeTab == 1
                ? 'assets/images/stories_filled.svg'
                : 'assets/images/stories_icon.svg',
          ),
          _buildTabItem(
            2,
            _activeTab == 2
                ? 'assets/images/challenge_filled.svg'
                : 'assets/images/challenge.svg',
          ),
          _buildTabItem(
            3,
            _activeTab == 3
                ? 'assets/images/health_filled.svg'
                : 'assets/images/health.svg',
          ),
          _buildTabItem(
            4,
            _activeTab == 4
                ? 'assets/images/victory_filled.svg'
                : 'assets/images/profile_victory.svg',
          ),
        ],
      ),
    );
  }

  Widget _buildTabItem(int index, String assetPath) {
    final isSelected = _activeTab == index;
    return Expanded(
      child: GestureDetector(
        onTap: () => _onTabTapped(index),
        behavior: HitTestBehavior.opaque,
        child: Column(
          children: [
            const Spacer(),
            SvgPicture.asset(
              assetPath,
              width: 24,
              height: 24,
              colorFilter: ColorFilter.mode(
                isSelected ? const Color(0xFF242424) : const Color(0xFF9A9A9A),
                BlendMode.srcIn,
              ),
            ),
            const Spacer(),
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              height: 2.0,
              width: 32.0,
              color: isSelected ? const Color(0xFF242424) : Colors.transparent,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTabContent({
    required List<StoryPost> userPosts,
    required String currentUserId,
    required String displayName,
    required int userStoriesCount,
  }) {
    final double screenWidth = MediaQuery.of(context).size.width;
    final double itemSize = (screenWidth - 3.0) / 3.0;
    final double itemHeight = itemSize * (188.0 / 130.33);
    final double storyItemHeight = ((screenWidth - 8.0) / 3.0) * (16.0 / 9.0);

    final activeEnrollments = ref.watch(activeEnrollmentsListProvider);

    double calculatedHeight = 380.0;
    if (_activeTab == 0 && userPosts.isNotEmpty) {
      final rows = (userPosts.length / 3).ceil();
      calculatedHeight = math.max(380.0, rows * (itemHeight + 1.5) + 30.0);
    } else if (_activeTab == 1 && userStoriesCount > 0) {
      final rows = (userStoriesCount / 3).ceil();
      calculatedHeight = math.max(380.0, rows * (storyItemHeight + 2.0) + 16.0);
    } else if (_activeTab == 2) {
      final discoverChallenges = ref.watch(discoverChallengesProvider);
      final coordinator = ref.watch(challengesCoordinatorProvider);
      final joinedCount = discoverChallenges.allChallenges
          .where((c) => c.isJoined || coordinator.isEnrolled(c.id))
          .length;
      final count = math.max(1, math.max(joinedCount, activeEnrollments.length));
      final double totalHeight = 16.0 + (count * 152.0) + 48.0;
      calculatedHeight = math.max(380.0, totalHeight);
    }

    return SizedBox(
      height: calculatedHeight,
      child: PageView(
        controller: _pageController,
        physics: const BouncingScrollPhysics(),
        onPageChanged: (index) {
          setState(() {
            _activeTab = index;
          });
        },
        children: [
          ProfilePostsTab(userPosts: userPosts),
          UserStoriesMatrixGrid(
            userId: currentUserId,
            userName: displayName,
          ),
          ProfileChallengesTab(
            ownerUserId: currentUserId.isNotEmpty ? currentUserId : null,
            physics: const NeverScrollableScrollPhysics(),
            shrinkWrap: true,
          ),
          ProfileHealthTab(mindScoreValue: _mindScoreValue),
          const ProfileVictoryTab(),
        ],
      ),
    );
  }
}

String _profileLocation(Map<String, dynamic> profile) {
  final directLocation = _firstNonEmptyProfileValue(profile, [
    'location',
    'live_location',
    'current_location',
    'address',
  ]);
  if (directLocation != null) return directLocation;

  final parts = [
    _firstNonEmptyProfileValue(profile, ['city', 'district']),
    _firstNonEmptyProfileValue(profile, ['state', 'region']),
    _firstNonEmptyProfileValue(profile, ['country']),
  ].whereType<String>().toList();

  if (parts.isEmpty) return 'Location not added';
  if (parts.length == 3) return '${parts[0]}, ${parts[1]} ${parts[2]}';
  return parts.join(', ');
}

String? _firstNonEmptyProfileValue(
  Map<String, dynamic> profile,
  List<String> keys,
) {
  for (final key in keys) {
    final value = profile[key]?.toString().trim();
    if (value != null && value.isNotEmpty) return value;
  }
  return null;
}
