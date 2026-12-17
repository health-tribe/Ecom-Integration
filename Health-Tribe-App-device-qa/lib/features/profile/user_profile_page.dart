import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/constants/api_endpoints.dart';
import 'package:health_tribe_app/core/models/follow_model.dart';
import 'package:health_tribe_app/core/models/tribe_model.dart'
    show SuggestedUser;
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/buddy_service.dart';
import 'package:health_tribe_app/core/services/follow_service.dart';
import 'package:health_tribe_app/features/community/presentation/screens/followers_following_page.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';
import 'package:health_tribe_app/features/profile/tabs/profile_challenges_tab.dart';
import 'package:health_tribe_app/features/profile/tabs/profile_posts_tab.dart';
import 'package:health_tribe_app/features/profile/tabs/profile_victory_tab.dart';
import 'package:health_tribe_app/features/stories/presentation/widgets/user_stories_matrix_grid.dart';
import 'package:health_tribe_app/features/profile/widgets/profile_header_section.dart';
import 'package:health_tribe_app/features/profile/widgets/profile_suggested_people_section.dart';
import 'package:health_tribe_app/app/widgets/home_action_drawer.dart';
import 'package:health_tribe_app/features/profile/presentation/widgets/share_profile_sheet.dart';
import 'package:health_tribe_app/core/services/compliance/content_report_service.dart';
import 'package:health_tribe_app/features/profile/presentation/widgets/report_content_dialog.dart';
import 'package:health_tribe_app/features/profile/presentation/widgets/block_user_dialog.dart';

class UserProfilePage extends ConsumerStatefulWidget {
  final String userId;
  final String userName;
  final String? avatarUrl;
  final String? bio;
  final String? location;
  final bool initialIsFollowing;
  @visibleForTesting
  final Future<ApiResponse> Function(String path)? authGetOverride;

  const UserProfilePage({
    super.key,
    required this.userId,
    required this.userName,
    this.avatarUrl,
    this.bio,
    this.location,
    this.initialIsFollowing = false,
    this.authGetOverride,
  });

  @override
  ConsumerState<UserProfilePage> createState() => _UserProfilePageState();
}

class _UserProfilePageState extends ConsumerState<UserProfilePage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  late bool _isFollowing;
  int _followersCount = 0;
  int _followingCount = 0;
  bool _isLoadingStats = true;
  bool _isLoadingProfile = true;
  bool _profileLoadFailed = false;
  bool _isSuggestedExpanded = false;
  bool _isLoadingSuggested = true;
  bool _isPrivate = false;
  List<SuggestedUser> _suggestedPeople = const [];

  late String _resolvedName;
  String? _resolvedAvatar;
  String? _resolvedBio;

  List<StoryPost> _userLoadedPosts = const [];
  int _postsRequestGeneration = 0;
  bool _isSyncingProfileStats = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    _tabController.addListener(() {
      if (mounted) setState(() {});
    });
    _isFollowing = widget.initialIsFollowing;
    _resolvedName =
        (widget.userName.trim().isNotEmpty &&
            widget.userName.trim().toLowerCase() != 'user')
        ? widget.userName.trim()
        : '';
    _resolvedAvatar = widget.avatarUrl;
    _resolvedBio = widget.bio;

    _loadUserProfileDetails();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(storyProvider.notifier).initIfNeeded();
      }
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadUserPosts() async {
    final cleanId = widget.userId.trim();
    if (cleanId.isEmpty) return;

    final currentAuth = ref.read(authProvider);
    final currentUserId =
        currentAuth.user?['id']?.toString() ??
        currentAuth.profile?['id']?.toString() ??
        '';

    final isOwn = currentUserId.isNotEmpty && cleanId == currentUserId;

    final buttonState = ref.read(followProvider).getButtonState(cleanId);
    final isAcceptedFollower = buttonState == FollowButtonState.following;

    if (!isOwn &&
        (_isLoadingProfile ||
            _profileLoadFailed ||
            (_isPrivate && !isAcceptedFollower))) {
      _postsRequestGeneration++;
      if (mounted) {
        setState(() => _userLoadedPosts = const []);
      }
      return;
    }

    final requestGen = ++_postsRequestGeneration;

    try {
      final path = 'api/stories/user/$cleanId';
      final response = widget.authGetOverride != null
          ? await widget.authGetOverride!(path)
          : await ApiService.authGet(
              path,
              baseUrl: ApiConstants.tribeBaseUrl,
            );

      if (!mounted || requestGen != _postsRequestGeneration) return;

      final latestButtonState = ref.read(followProvider).getButtonState(cleanId);
      final stillAcceptedFollower =
          latestButtonState == FollowButtonState.following;
      if (!isOwn &&
          (_isLoadingProfile ||
              _profileLoadFailed ||
              (_isPrivate && !stillAcceptedFollower))) {
        setState(() => _userLoadedPosts = const []);
        return;
      }

      if (!response.success) {
        throw response.error ?? 'Failed to load user stories';
      }

      final raw = response.data;
      final List<dynamic> items;

      if (raw is List<dynamic>) {
        items = raw;
      } else if (raw is Map && raw['stories'] is List<dynamic>) {
        items = raw['stories'] as List<dynamic>;
      } else if (raw is Map && raw['data'] is List<dynamic>) {
        items = raw['data'] as List<dynamic>;
      } else {
        items = const [];
      }

      final list = items
          .whereType<Map>()
          .map((item) => StoryPost.fromJson(Map<String, dynamic>.from(item)))
          .toList();

      if (mounted && requestGen == _postsRequestGeneration) {
        setState(() => _userLoadedPosts = list);
      }
    } catch (e) {
      debugPrint('[UserProfilePage] Error loading user stories: $e');

      if (mounted && requestGen == _postsRequestGeneration) {
        setState(() => _userLoadedPosts = const []);
      }
    }
  }

  Future<void> _loadUserProfileDetails() async {
    final cleanId = widget.userId.trim();
    if (cleanId.isEmpty) {
      if (mounted) {
        setState(() {
          _isLoadingStats = false;
          _isLoadingProfile = false;
          _profileLoadFailed = true;
          _userLoadedPosts = const [];
        });
      }
      return;
    }

    if (mounted) {
      setState(() {
        _isLoadingProfile = true;
        _profileLoadFailed = false;
      });
    }

    try {
      final path = 'api/users/$cleanId';
      final res = widget.authGetOverride != null
          ? await widget.authGetOverride!(path)
          : await ApiService.authGet(
              path,
              baseUrl: ApiConstants.tribeBaseUrl,
            );

      if (res.success && res.data is Map) {
        final data = Map<String, dynamic>.from(res.data as Map);

        final name = (data['full_name'] ?? data['name'] ?? data['username'])
            ?.toString()
            .trim();

        final avatar = data['avatar_url']?.toString().trim();

        final bio = data['bio']?.toString().trim();

        final followersCount =
            int.tryParse(data['followers_count']?.toString() ?? '0') ?? 0;

        final followingCount =
            int.tryParse(data['following_count']?.toString() ?? '0') ?? 0;

        final isFollowing = data['is_following'] == true;

        final followStatus = data['follow_status']?.toString() ?? '';
        final parsedStatus = FollowStatus.fromString(followStatus);
        final effectiveStatus = parsedStatus != FollowStatus.none
            ? parsedStatus
            : (isFollowing ? FollowStatus.accepted : FollowStatus.none);
        final isAcceptedFollower = effectiveStatus == FollowStatus.accepted;

        final isPrivate = data['is_private'] == true;

        if (!mounted) return;

        setState(() {
          if (name != null && name.isNotEmpty) {
            _resolvedName = name;
          }

          if (avatar != null && avatar.isNotEmpty) {
            _resolvedAvatar = avatar;
          }

          if (bio != null && bio.isNotEmpty) {
            _resolvedBio = bio;
          }

          _followersCount = followersCount;
          _followingCount = followingCount;
          _isFollowing = isAcceptedFollower;
          _isPrivate = isPrivate;
          _isLoadingStats = false;
          _isLoadingProfile = false;
          _profileLoadFailed = false;
        });

        _isSyncingProfileStats = true;
        ref
            .read(followProvider.notifier)
            .setInitialUserStats(
              targetUserId: cleanId,
              followersCount: followersCount,
              followingCount: followingCount,
              isFollowing: isAcceptedFollower,
              status: effectiveStatus,
            );
        _isSyncingProfileStats = false;

        final currentAuth = ref.read(authProvider);
        final currentUserId =
            currentAuth.user?['id']?.toString() ??
            currentAuth.profile?['id']?.toString() ??
            '';
        final isOwn = currentUserId.isNotEmpty && cleanId == currentUserId;

        if (isOwn || !isPrivate || isAcceptedFollower) {
          _loadUserPosts();
        } else {
          setState(() => _userLoadedPosts = const []);
        }

        return;
      }

      debugPrint('[UserProfilePage] Profile API error: ${res.error}');
    } catch (e) {
      debugPrint('[UserProfilePage] Profile API error: $e');
    }

    if (mounted) {
      setState(() {
        _isLoadingStats = false;
        _isLoadingProfile = false;
        _profileLoadFailed = true;
        _userLoadedPosts = const [];
      });
    }
  }

  Future<void> _loadSuggestedPeople() async {
    try {
      final list = await BuddyService.getSuggestedUsers();
      if (!mounted) return;
      setState(() {
        _suggestedPeople = list.where((u) => u.id != widget.userId).toList();
        _isLoadingSuggested = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _suggestedPeople = const [];
        _isLoadingSuggested = false;
      });
    }
  }

  /// Reactive follow/unfollow toggle with instant optimistic update
  void _toggleFollow() async {
    final followState = ref.read(followProvider);
    final buttonState = followState.getButtonState(widget.userId);
    final isCurrentlyFollowing = buttonState == FollowButtonState.following;
    final isCurrentlyPending = buttonState == FollowButtonState.requested;

    final oldFollowersCount = _followersCount;
    final oldIsFollowing = _isFollowing;

    // 1. Instant local state update (< 1ms)
    setState(() {
      if (isCurrentlyFollowing) {
        _followersCount = (_followersCount > 0 ? _followersCount - 1 : 0);
        _isFollowing = false;
        if (_isPrivate) {
          _postsRequestGeneration++;
          _userLoadedPosts = const [];
        }
      } else if (isCurrentlyPending) {
        _isFollowing = false;
        if (_isPrivate) {
          _postsRequestGeneration++;
          _userLoadedPosts = const [];
        }
      } else if (!_isPrivate) {
        _followersCount = _followersCount + 1;
        _isFollowing = true;
      }
    });

    // 2. Dispatch Riverpod state notifier + background network sync
    try {
      final currentAuth = ref.read(authProvider);
      final currentUserId =
          currentAuth.user?['id']?.toString() ??
          currentAuth.profile?['id']?.toString();

      await ref
          .read(followProvider.notifier)
          .toggleFollow(
            widget.userId,
            currentUserId: currentUserId,
            isPrivate: _isPrivate,
          );

      if (!mounted) return;
      final newState = ref.read(followProvider).getButtonState(widget.userId);
      if (newState == FollowButtonState.following && _userLoadedPosts.isEmpty) {
        _loadUserPosts();
      } else if (newState != FollowButtonState.following && _isPrivate) {
        setState(() => _userLoadedPosts = const []);
      }
    } catch (e) {
      debugPrint('Error toggling follow: $e');
      if (mounted) {
        // Rollback local state on network failure
        setState(() {
          _followersCount = oldFollowersCount;
          _isFollowing = oldIsFollowing;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Failed to update follow status. Please try again.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  void _showMoreOptions(BuildContext context, String avatarUrl) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE0E0E0),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                ListTile(
                  leading: const Icon(
                    Icons.share_outlined,
                    color: Color(0xFF242424),
                  ),
                  title: const Text(
                    'Share Profile',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    showModalBottomSheet(
                      context: context,
                      backgroundColor: Colors.transparent,
                      isScrollControlled: true,
                      builder: (_) => ShareProfileSheet(
                        userName: widget.userName,
                        avatarUrl: avatarUrl,
                      ),
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(
                    Icons.link_rounded,
                    color: Color(0xFF242424),
                  ),
                  title: const Text(
                    'Copy Profile URL',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    Clipboard.setData(
                      ClipboardData(
                        text: 'https://healthtribe.app/user/${widget.userId}',
                      ),
                    );
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Profile link copied to clipboard'),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(
                    Icons.flag_outlined,
                    color: Colors.redAccent,
                  ),
                  title: const Text(
                    'Report User',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 15,
                      color: Colors.redAccent,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    ReportContentDialog.show(
                      context,
                      reportedUserId: widget.userId,
                      contentType: ContentReportType.userProfile,
                      targetTitle: widget.userName,
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(
                    Icons.block_rounded,
                    color: Colors.redAccent,
                  ),
                  title: const Text(
                    'Block User',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 15,
                      color: Colors.redAccent,
                    ),
                  ),
                  onTap: () async {
                    Navigator.pop(ctx);
                    final blocked = await BlockUserDialog.show(
                      context,
                      userId: widget.userId,
                      userName: widget.userName,
                      avatarUrl: avatarUrl,
                    );
                    if (blocked == true && mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            '${widget.userName} has been blocked and their content hidden.',
                          ),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                      Navigator.of(context).pop();
                    }
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<FollowState>(followProvider, (prev, next) {
      if (_isSyncingProfileStats) return;
      final prevState = prev?.getButtonState(widget.userId);
      final nextState = next.getButtonState(widget.userId);
      if (prevState != nextState) {
        if (nextState == FollowButtonState.following &&
            !_isLoadingProfile &&
            !_profileLoadFailed &&
            _userLoadedPosts.isEmpty) {
          _loadUserPosts();
        } else if (nextState != FollowButtonState.following && _isPrivate) {
          _postsRequestGeneration++;
          if (mounted && _userLoadedPosts.isNotEmpty) {
            setState(() => _userLoadedPosts = const []);
          }
        }
      }
    });

    final auth = ref.watch(authProvider);

    final currentUserId =
        auth.user?['id']?.toString() ?? auth.profile?['id']?.toString() ?? '';

    final isOwnProfile =
        currentUserId.isNotEmpty && widget.userId.trim() == currentUserId;

    final followState = ref.watch(followProvider);
    final buttonState = followState.getButtonState(widget.userId);
    final isAcceptedFollower = buttonState == FollowButtonState.following;
    final isLocked =
        !isOwnProfile &&
        (_isLoadingProfile ||
            _profileLoadFailed ||
            (_isPrivate && !isAcceptedFollower));

    final userPosts = isLocked ? const <StoryPost>[] : _userLoadedPosts;

    final displayName = _resolvedName.isNotEmpty
        ? _resolvedName
        : (widget.userName.trim().isNotEmpty &&
                  widget.userName.trim().toLowerCase() != 'user'
              ? widget.userName.trim()
              : 'User');

    final displayAvatar = isOwnProfile
        ? (auth.profile?['avatar_url']?.toString() ??
              _resolvedAvatar ??
              widget.avatarUrl ??
              '')
        : (_resolvedAvatar ?? widget.avatarUrl ?? '');
    final rawBio = isOwnProfile
        ? (auth.profile?['bio']?.toString() ??
              auth.profile?['caption']?.toString() ??
              _resolvedBio ??
              widget.bio)
        : (_resolvedBio ?? widget.bio);
    final displayBio = (rawBio ?? '').trim();

    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, result) {
        // Can also communicate via result if needed
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFF9F9F9),
        body: NestedScrollView(
          headerSliverBuilder: (context, innerBoxIsScrolled) {
            return [
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildTopBar(
                      context,
                      displayAvatar,
                      isOwnProfile: isOwnProfile,
                    ),
                    const SizedBox(height: 6),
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
                    if (displayBio.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24.0),
                          child: Text(
                            displayBio,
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
                      ),
                    ],
                    const SizedBox(height: 17),
                    _buildStatsRow(userPosts.length, isLocked: isLocked),
                    const SizedBox(height: 12),
                    _buildFollowButton(),
                    const SizedBox(height: 12),
                    _buildSuggestedToggle(),
                    if (_isSuggestedExpanded)
                      ProfileSuggestedPeopleSection(
                        isLoading: _isLoadingSuggested,
                        suggestedPeople: _suggestedPeople,
                      ),
                    const SizedBox(height: 12),
                  ],
                ),
              ),
              if (!isLocked)
                SliverPersistentHeader(
                  pinned: true,
                  delegate: _SliverTabBarDelegate(_buildTabBar()),
                ),
            ];
          },
          body: (!isOwnProfile && _isLoadingProfile)
              ? const Center(
                  child: CircularProgressIndicator(color: Color(0xFF1CB162)),
                )
              : (!isOwnProfile && _profileLoadFailed)
              ? _buildProfileLoadErrorState()
              : isLocked
              ? _buildPrivateAccountGate()
              : TabBarView(
                  controller: _tabController,
                  children: [
                    ProfilePostsTab(userPosts: userPosts, isOwner: false),
                    UserStoriesMatrixGrid(
                      userId: widget.userId,
                      userName: widget.userName,
                      profilePosts: userPosts,
                      shrinkWrap: false,
                      physics: const AlwaysScrollableScrollPhysics(),
                    ),
                    ProfileChallengesTab(
                      isOwner: false,
                      ownerUserId: widget.userId,
                    ),
                    const ProfileVictoryTab(isOwner: false),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _buildProfileLoadErrorState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 36.0, vertical: 48.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.error_outline_rounded,
              size: 40,
              color: Color(0xFF757575),
            ),
            const SizedBox(height: 12),
            const Text(
              'Unable to load profile',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: Color(0xFF242424),
              ),
            ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: _loadUserProfileDetails,
              child: const Text(
                'Retry',
                style: TextStyle(
                  color: Color(0xFF1CB162),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPrivateAccountGate() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 36.0, vertical: 48.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFF242424), width: 2),
              ),
              child: const Center(
                child: Icon(
                  Icons.lock_outline_rounded,
                  size: 40,
                  color: Color(0xFF242424),
                ),
              ),
            ),
            const SizedBox(height: 18),
            const Text(
              'This Account is Private',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: Color(0xFF242424),
                letterSpacing: -0.2,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Follow this account to see their photos and stories.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w400,
                color: Color(0xFF757575),
                height: 1.4,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar(
    BuildContext context,
    String avatarUrl, {
    bool isOwnProfile = false,
  }) {
    final double statusBarHeight = MediaQuery.of(context).padding.top;
    final double topOffset = statusBarHeight > 0 ? statusBarHeight + 8 : 44.0;

    return Padding(
      padding: EdgeInsets.only(
        left: 16.0,
        right: 16.0,
        top: topOffset,
        bottom: 8,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 36,
            height: 36,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () {
                  if (isOwnProfile) {
                    openHomeActionDrawer(context);
                  } else {
                    Navigator.pop(context, _isFollowing);
                  }
                },
                borderRadius: BorderRadius.circular(18),
                child: Center(
                  child: isOwnProfile
                      ? SvgPicture.string(
                          svgHeaderPlus,
                          width: 24,
                          height: 24,
                          colorFilter: const ColorFilter.mode(
                            Color(0xFF242424),
                            BlendMode.srcIn,
                          ),
                        )
                      : const Icon(
                          Icons.arrow_back_ios_new_rounded,
                          color: Color(0xFF242424),
                          size: 20,
                        ),
                ),
              ),
            ),
          ),
          const Spacer(),
          ProfileAvatar(
            name: widget.userName,
            avatarUrl: avatarUrl,
            size: 88.0,
          ),
          const Spacer(),
          SizedBox(
            width: 36,
            height: 36,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () => _showMoreOptions(context, avatarUrl),
                borderRadius: BorderRadius.circular(18),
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

  Widget _buildStatsRow(int storiesCount, {bool isLocked = false}) {
    final followState = ref.watch(followProvider);
    final displayFollowers = followState.getFollowersCount(
      widget.userId,
      _followersCount,
    );
    final displayFollowing = followState.getFollowingCount(
      widget.userId,
      _followingCount,
    );

    return Container(
      height: 72,
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          Expanded(
            child: ProfileStatItem(
              label: 'Stories',
              value: storiesCount.toString(),
            ),
          ),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: isLocked
                  ? null
                  : () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => FollowersFollowingPage(
                            userId: widget.userId,
                            initialTab: FollowersFollowingTab.followers,
                            userName: widget.userName,
                            initialFollowersCount: displayFollowers,
                            initialFollowingCount: displayFollowing,
                          ),
                        ),
                      );
                    },
              child: ProfileStatItem(
                label: 'Followers',
                value: _isLoadingStats ? '...' : displayFollowers.toString(),
              ),
            ),
          ),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: isLocked
                  ? null
                  : () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => FollowersFollowingPage(
                            userId: widget.userId,
                            initialTab: FollowersFollowingTab.following,
                            userName: widget.userName,
                            initialFollowersCount: displayFollowers,
                            initialFollowingCount: displayFollowing,
                          ),
                        ),
                      );
                    },
              child: ProfileStatItem(
                label: 'Following',
                value: _isLoadingStats ? '...' : displayFollowing.toString(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFollowButton() {
    final followState = ref.watch(followProvider);
    final buttonState = followState.getButtonState(widget.userId);

    final isFollowing = buttonState == FollowButtonState.following;
    final isRequested = buttonState == FollowButtonState.requested;

    final String buttonLabel = isRequested
        ? 'Requested'
        : (isFollowing ? 'Following' : 'Follow');

    final Color bgColor = isFollowing
        ? const Color(0xFFE9ECEF)
        : (isRequested ? const Color(0xFFF1F3F5) : const Color(0xFF1CB162));

    final Color textColor = isFollowing
        ? const Color(0xFF495057)
        : (isRequested ? const Color(0xFF6C757D) : Colors.white);

    final Border? border = isFollowing || isRequested
        ? Border.all(color: const Color(0xFFDEE2E6))
        : null;

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24.0),
        child: SizedBox(
          width: double.infinity,
          height: 42,
          child: Container(
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(21),
              border: border,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(21),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: _toggleFollow,
                  child: Center(
                    child: Text(
                      buttonLabel,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: textColor,
                      ),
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

  Widget _buildSuggestedToggle() {
    return Center(
      child: GestureDetector(
        onTap: () {
          final nextExpanded = !_isSuggestedExpanded;
          setState(() {
            _isSuggestedExpanded = nextExpanded;
          });
          if (nextExpanded &&
              _suggestedPeople.isEmpty &&
              _isLoadingSuggested) {
            _loadSuggestedPeople();
          }
        },
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 4.0),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _isSuggestedExpanded ? 'View Less' : 'View More',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF585858),
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                _isSuggestedExpanded
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.keyboard_arrow_down_rounded,
                color: const Color(0xFF585858),
                size: 18,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTabBar() {
    return Container(
      color: const Color(0xFFF9F9F9),
      child: TabBar(
        controller: _tabController,
        indicatorColor: const Color(0xFF242424),
        indicatorSize: TabBarIndicatorSize.label,
        dividerColor: const Color(0xFFECECEC),
        tabs: [
          Tab(
            icon: SvgPicture.asset(
              _tabController.index == 0
                  ? 'assets/images/posts_filled.svg'
                  : 'assets/images/posts.svg',
              width: 24,
              height: 24,
            ),
          ),
          Tab(
            icon: SvgPicture.asset(
              _tabController.index == 1
                  ? 'assets/images/stories_filled.svg'
                  : 'assets/images/stories_icon.svg',
              width: 24,
              height: 24,
            ),
          ),
          Tab(
            icon: SvgPicture.asset(
              _tabController.index == 2
                  ? 'assets/images/challenge_filled.svg'
                  : 'assets/images/challenge.svg',
              width: 24,
              height: 24,
            ),
          ),
          Tab(
            icon: SvgPicture.asset(
              _tabController.index == 3
                  ? 'assets/images/victory_filled.svg'
                  : 'assets/images/profile_victory.svg',
              width: 24,
              height: 24,
            ),
          ),
        ],
      ),
    );
  }
}

/// Helper Sliver Header for Sticky Profile TabBar
class _SliverTabBarDelegate extends SliverPersistentHeaderDelegate {
  final Widget _tabBar;

  _SliverTabBarDelegate(this._tabBar);

  @override
  double get minExtent => 48.0;

  @override
  double get maxExtent => 48.0;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return _tabBar;
  }

  @override
  bool shouldRebuild(_SliverTabBarDelegate oldDelegate) {
    return true;
  }
}
