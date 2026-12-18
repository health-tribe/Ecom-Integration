import 'package:health_tribe_app/core/services/step_challenge_widget.dart';
import 'dart:async';

import 'package:auto_size_text/auto_size_text.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/core/theme/app_text_styles.dart';
import 'package:health_tribe_app/core/database/nutrition_local_store.dart';
import 'package:health_tribe_app/core/models/dashboard_summary_model.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/auth_provider.dart';
import 'package:health_tribe_app/core/services/buddy_service.dart';
import 'package:health_tribe_app/core/services/dashboard_service.dart';
import 'package:health_tribe_app/core/services/nutrition_service.dart';
import 'package:health_tribe_app/app/scaffold/bottomnavigation.dart';
import 'package:health_tribe_app/app/widgets/home_action_drawer.dart';
import 'package:health_tribe_app/features/rewards/widgets/tribe_points_header_widget.dart';
import 'package:health_tribe_app/features/mind_mirror/mind_mirror_page.dart';
import 'package:health_tribe_app/features/community/presentation/screens/followers_following_page.dart';
import 'package:health_tribe_app/features/challenges/domain/models/challenge_task_config.dart';
import 'package:health_tribe_app/features/challenges/providers/challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';
import 'package:health_tribe_app/features/community/presentation/screens/tribe/tribes_list_page.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/nutritionpage.dart';
import 'package:health_tribe_app/features/wellness/reset/breakloopscreen.dart';
import 'package:health_tribe_app/features/wellness/reset/reset_page_route.dart';
import 'package:health_tribe_app/features/transformation/transformation_page.dart';
import 'package:health_tribe_app/features/wellness/widgets/resumecard.dart';
// import 'package:health_tribe_app/features/health_vitals/presentation/widgets/healthsummarypanel.dart';
// import 'package:health_tribe_app/features/nutrition/presentation/widgets/nutritionpanel.dart';
// import 'package:health_tribe_app/shared/widgets/sectionlabel.dart';
import 'package:health_tribe_app/core/models/follow_model.dart';
import 'package:health_tribe_app/core/providers/follow_provider.dart';
import 'package:health_tribe_app/core/services/follow_service.dart';
import 'package:health_tribe_app/features/profile/user_profile_page.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/full_camera_screen.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/create_story_page.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/search_meals_page.dart';
import 'package:health_tribe_app/features/community/presentation/screens/find_your_people_page.dart';
import 'package:health_tribe_app/notification/notification.dart';
import 'package:health_tribe_app/shared/widgets/invite_friend_dialog.dart';
import 'package:health_tribe_app/main.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/try_klik_reward_sheet.dart';
import 'package:health_tribe_app/core/models/tribe_model.dart'
    show SuggestedUser;

class Homepage extends ConsumerStatefulWidget {
  const Homepage({super.key});
  @override
  ConsumerState<Homepage> createState() => _HomepageState();
}

class _HomepageState extends ConsumerState<Homepage>
    with RouteAware, WidgetsBindingObserver {
  final ScrollController _scrollCtrl = ScrollController();
  AuthProvider? _authProvider;
  bool? _lastKnownIsLoggedIn;

  // Signal for the StatusDot on the Transform card: any workout session
  // for today that's still ACTIVE or PAUSED → user has a session to resume.
  bool _hasInProgressSession = false;
  bool _isLoadingSuggestedPeople = true;
  List<SuggestedUser> _suggestedPeople = const [];
  final Set<String> _followedUserIds = <String>{};

  Timer? _mealReminderTimer;
  DateTime? _lastHomeLoadTime;
  int _lastObservedGoalsRevision = NutritionService.goalsRevision.value;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NutritionService.goalsRevision.addListener(_handleGoalsRevisionChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _authProvider = ref.read(authProvider);
      _lastKnownIsLoggedIn = _authProvider?.isLoggedIn;
      _authProvider?.addListener(_handleAuthStateChange);
      unawaited(_loadHomeSections(forceHealthReload: true));
      unawaited(_refreshTransformSignal());
      unawaited(_loadSuggestedPeople());
      _mealReminderTimer?.cancel();
      _mealReminderTimer = Timer(const Duration(milliseconds: 800), () async {
        if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
        try {
          final coordinator = ref.read(challengesCoordinatorProvider);
          final discoverChallenges = ref.read(discoverChallengesProvider).allChallenges;
          final alreadyJoinedMeal = coordinator.enrollments.values.any(
                (e) =>
                    e.isActive &&
                    (e.challenge.id.toLowerCase().contains('meal') ||
                        e.challenge.id.toLowerCase().contains('snap') ||
                        e.challenge.title.toLowerCase().contains('meal') ||
                        e.challenge.title.toLowerCase().contains('klik')),
              ) ||
              discoverChallenges.any(
                (c) => c.isJoined && ChallengeTaskConfig.isMealChallenge(c),
              );
          if (alreadyJoinedMeal) return;

          final diary = await NutritionLocalStore.getDiary(DateTime.now());
          final hasLoggedMealToday = diary.values.any((list) => list.isNotEmpty);
          if (hasLoggedMealToday || !mounted || ModalRoute.of(context)?.isCurrent != true) {
            return;
          }
        } catch (_) {
          // If local check fails, avoid throwing on startup.
        }
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          TryKlikRewardSheet.showDailyMealReminderIfNeeded(context);
        }
      });
    });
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

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    routeObserver.subscribe(this, ModalRoute.of(context)!);
  }

  @override
  void didPushNext() {}

  @override
  void didPopNext() {
    final now = DateTime.now();
    final goalsChanged =
        NutritionService.goalsRevision.value != _lastObservedGoalsRevision;
    // Reload when nutrition goals changed or more than 3 minutes passed since last load.
    if (goalsChanged ||
        _lastHomeLoadTime == null ||
        now.difference(_lastHomeLoadTime!) > const Duration(minutes: 3)) {
      _lastObservedGoalsRevision = NutritionService.goalsRevision.value;
      unawaited(_loadHomeSections(forceHealthReload: false));
      unawaited(_refreshTransformSignal());
      unawaited(_loadSuggestedPeople());
    }
  }

  Future<void> _refreshTransformSignal() async {
    // Best-effort. Silent on failure (logged-out, network error, missing
    // session table). Drives StatusDot on the Transform card only.
    try {
      final summary = await DashboardService.getSummary();
      if (!mounted) return;
      final hasActive = summary.recentSessions.any(
        (DashboardRecentSession s) =>
            s.status == 'ACTIVE' || s.status == 'PAUSED',
      );
      if (hasActive != _hasInProgressSession) {
        setState(() => _hasInProgressSession = hasActive);
      }
    } catch (_) {
      // ignore — dot just doesn't show
    }
  }

  @override
  void dispose() {
    _mealReminderTimer?.cancel();
    NutritionService.goalsRevision.removeListener(_handleGoalsRevisionChanged);
    WidgetsBinding.instance.removeObserver(this);
    routeObserver.unsubscribe(this);
    _authProvider?.removeListener(_handleAuthStateChange);
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _handleGoalsRevisionChanged() {
    if (!mounted) return;
    final rev = NutritionService.goalsRevision.value;
    if (rev == _lastObservedGoalsRevision) return;
    _lastObservedGoalsRevision = rev;
    if (ref.read(authProvider).isLoggedIn) {
      unawaited(_loadHomeSections(forceHealthReload: false));
    }
  }

  void _handleAuthStateChange() {
    final provider = _authProvider;
    if (!mounted || provider == null) return;

    final isLoggedIn = provider.isLoggedIn;
    if (_lastKnownIsLoggedIn == isLoggedIn) return;

    _lastKnownIsLoggedIn = isLoggedIn;
    unawaited(_loadHomeSections(forceHealthReload: true));
    unawaited(_loadSuggestedPeople());
  }

  Future<void> _refreshPage() async {
    await ref
        .read(homeOrchestratorProvider)
        .loadHomeSections(
          isLoggedIn: ref.read(authProvider).isLoggedIn,
          healthProvider: ref.read(healthProvider),
          forceHealthReload: true,
        );
    await _refreshTransformSignal();
  }

  Future<void> _loadHomeSections({bool forceHealthReload = false}) async {
    _lastHomeLoadTime = DateTime.now();
    final isLoggedIn = ref.read(authProvider).isLoggedIn;
    final orchestrator = ref.read(homeOrchestratorProvider);
    await orchestrator.loadHomeSections(
      isLoggedIn: isLoggedIn,
      healthProvider: ref.read(healthProvider),
      forceHealthReload: forceHealthReload,
    );
    if (isLoggedIn &&
        !(orchestrator.nutritionSummary?.goals.hasAnyTarget ?? false)) {
      unawaited(NutritionService.ensureGoalsSeededFromProfile());
    }
  }

  Future<void> _openTransformationPage() async {
    if (!mounted) return;

    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const TransformationPage()),
    );
    await _refreshTransformSignal();
  }

  List<Widget> _buildDashboardSections(BuildContext context) {
    final home = ref.watch(homeOrchestratorProvider);

    return [
      const SizedBox(height: 22),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: _ResetHomeCard(
          onTap: () {
            Navigator.push(
              context,
              buildResetSlideRoute(const Breakloopscreen()),
            );
          },
        ),
      ),
      const SizedBox(height: 14),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _HomeNutritionCard(
                summary: home.nutritionSummary,
                isLoading: home.isLoading,
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const NutritionScannerScreen(
                        initialView: AppView.diary,
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _FeatureTile(
                    title: 'Mind Mirror',
                    backgroundColor: const Color(0x1A3A86FF),
                    imageAsset: 'assets/images/Mindfull _Character.svg',
                    illustrationWidth: 125,
                    illustrationHeight: 83,
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          settings: const RouteSettings(name: 'MindMirrorPage'),
                          builder: (_) => const MindMirrorPage(),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 16),
                  _FeatureTile(
                    title: 'Transform',
                    backgroundColor: const Color(0xFFFFFAD9),
                    imageAsset: 'assets/images/Workout_Character.svg',
                    illustrationWidth: 125,
                    illustrationHeight: 83,
                    onTap: _openTransformationPage,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      if (_hasInProgressSession) ...[
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: ResumeCard(
            enabled: true,
            hasInProgressSession: _hasInProgressSession,
          ),
        ),
      ],
      _buildFindYourPeopleSection(context),
      _buildSpreadWellnessSection(context),
    ];
  }

  Widget _buildFindYourPeopleSection(BuildContext context) {
    final followState = ref.watch(followProvider);

    if (_isLoadingSuggestedPeople && _suggestedPeople.isEmpty) {
      return _buildSuggestedPeopleSkeleton();
    }

    if (_suggestedPeople.isEmpty) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(
            top: 24,
            bottom: 12,
            left: 16,
            right: 16,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Find your people',
                style: GoogleFonts.dmSans(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  color: Colors.black,
                ),
              ),
              GestureDetector(
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const FindYourPeoplePage(),
                    ),
                  );
                },
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'See All',
                      style: GoogleFonts.dmSans(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: const Color(0xFF1CB162),
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Icon(
                      Icons.chevron_right_rounded,
                      size: 16,
                      color: Color(0xFF1CB162),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 152,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            clipBehavior: Clip.none,
            itemCount: _suggestedPeople.length,
            itemBuilder: (context, index) {
              final person = _suggestedPeople[index];
              final hasAvatar =
                  person.avatarUrl != null && person.avatarUrl!.isNotEmpty;
              final buttonState = followState.getButtonState(person.id);
              final isFollowing = buttonState == FollowButtonState.following;
              final isRequested = buttonState == FollowButtonState.requested;

              final label = isRequested
                  ? 'Requested'
                  : (isFollowing ? 'Following' : 'Follow');
              final bgColor = isFollowing
                  ? const Color(0xFFE9ECEF)
                  : (isRequested
                        ? const Color(0xFFF1F3F5)
                        : const Color(0xFF1CB162));
              final textColor = isFollowing
                  ? const Color(0xFF495057)
                  : (isRequested ? const Color(0xFF6C757D) : Colors.white);

              return Container(
                width: 104,
                margin: EdgeInsets.only(
                  right: index == _suggestedPeople.length - 1 ? 0 : 12,
                ),
                padding: const EdgeInsets.fromLTRB(11, 8, 10, 8),
                decoration: BoxDecoration(
                  color: const Color(0xFFF7F8FA),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    InkWell(
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => UserProfilePage(
                              userId: person.id,
                              userName: person.name,
                              avatarUrl: person.avatarUrl,
                              initialIsFollowing: isFollowing,
                            ),
                          ),
                        );
                      },
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircleAvatar(
                            radius: 30,
                            backgroundImage: hasAvatar
                                ? CachedNetworkImageProvider(person.avatarUrl!)
                                : null,
                            backgroundColor: const Color(
                              0xFF1CB162,
                            ).withValues(alpha: 0.1),
                            child: !hasAvatar
                                ? Text(
                                    person.name.isNotEmpty
                                        ? person.name[0].toUpperCase()
                                        : '',
                                    style: const TextStyle(
                                      color: Color(0xFF1CB162),
                                      fontWeight: FontWeight.bold,
                                      fontSize: 20,
                                    ),
                                  )
                                : null,
                          ),
                          const SizedBox(height: 5),
                          Text(
                            person.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: GoogleFonts.dmSans(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: const Color(0xFF2D3142),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    GestureDetector(
                      onTap: () async {
                        try {
                          await ref
                              .read(followProvider.notifier)
                              .toggleFollow(person.id);
                        } catch (e) {
                          debugPrint('Follow error: $e');
                        }
                      },
                      child: Container(
                        width: 83,
                        height: 28,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        decoration: BoxDecoration(
                          color: bgColor,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          label,
                          style: GoogleFonts.dmSans(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: textColor,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildSuggestedPeopleSkeleton() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(
            top: 24,
            bottom: 12,
            left: 16,
            right: 16,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Find your people',
                style: GoogleFonts.dmSans(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  color: Colors.black,
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 152,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: 4,
            itemBuilder: (context, index) {
              return Container(
                width: 104,
                margin: const EdgeInsets.only(right: 12),
                padding: const EdgeInsets.fromLTRB(11, 8, 10, 8),
                decoration: BoxDecoration(
                  color: const Color(0xFFF7F8FA),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircleAvatar(
                      radius: 30,
                      backgroundColor: Colors.grey.shade200,
                    ),
                    const SizedBox(height: 8),
                    Container(
                      width: 60,
                      height: 10,
                      decoration: BoxDecoration(
                        color: Colors.grey.shade200,
                        borderRadius: BorderRadius.circular(5),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      width: 83,
                      height: 28,
                      decoration: BoxDecoration(
                        color: Colors.grey.shade200,
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildSpreadWellnessSection(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(
            top: 24,
            bottom: 12,
            left: 16,
            right: 16,
          ),
          child: Text(
            'Spread Wellness',
            style: GoogleFonts.dmSans(
              fontSize: 24,
              fontWeight: FontWeight.w700,
              color: Colors.black,
              height: 1.0,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _InviteFriendBanner(
            onTap: () => InviteFriendDialog.show(context),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(stepWidgetBindingProvider);
    return Scaffold(
      extendBody: true,
      backgroundColor: const Color(0xFFFAFAFA),
      body: BottomNavSwipeContainer(
        activeIndex: 0,
        child: BottomNavSafeBody(
          extend: true,
          padding: EdgeInsets.zero,
          child: RefreshIndicator(
            onRefresh: _refreshPage,
            child: ListView(
              controller: _scrollCtrl,
              padding: EdgeInsets.fromLTRB(
                0,
                10,
                0,
                8 + Bottomnavigation.recommendedBodyBottomPadding(context),
              ),
              physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              children: [
                _buildHeader(context),
                ..._buildDashboardSections(context),
                const SizedBox(height: 30),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 10, left: 16, right: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Consumer(
              builder: (context, ref, _) {
                final auth = ref.watch(authProvider);
                final rawName =
                    auth.profile?['name']?.toString().trim() ??
                    auth.profile?['full_name']?.toString().trim() ??
                    auth.user?['user_metadata']?['name']?.toString().trim() ??
                    auth.user?['user_metadata']?['full_name']
                        ?.toString()
                        .trim();
                final name = rawName != null && rawName.isNotEmpty
                    ? rawName
                    : 'You';
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Hey $name.',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.size24.copyWith(
                        color: AppColors.pblack500,
                        fontWeight: FontWeight.w700,
                        fontSize: 30,
                      ),
                    ),
                    // const SizedBox(height: 2),
                    // Text(
                    //   'Ready to reset?',
                    //   style: AppTextStyles.caption1.copyWith(
                    //     color: AppColors.neutral600,
                    //     fontWeight: FontWeight.w500,
                    //     fontSize: 15,
                    //   ),
                    // ),
                  ],
                );
              },
            ),
          ),
          const SizedBox(width: 12),
          Row(
            children: [
              const TribePointsHeaderWidget(showCounter: false),
              const SizedBox(width: 8),
              _HeaderActionButton(
                onTap: () => openHomeActionDrawer(context),
                child: SvgPicture.string(
                  svgHeaderPlus,
                  width: 22,
                  height: 22,
                  colorFilter: const ColorFilter.mode(
                    Colors.black87,
                    BlendMode.srcIn,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _HeaderActionButton(
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const NotificationPage()),
                  );
                },
                child: SvgPicture.asset(
                  'assets/images/Notification Icon.svg',
                  width: 22,
                  height: 22,
                  colorFilter: const ColorFilter.mode(
                    Colors.black87,
                    BlendMode.srcIn,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _HeaderActionButton extends StatelessWidget {
  final Widget child;
  final VoidCallback onTap;

  const _HeaderActionButton({required this.child, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: SizedBox(width: 34, height: 34, child: Center(child: child)),
    );
  }
}

class _ResetSubtitle extends StatelessWidget {
  const _ResetSubtitle();

  @override
  Widget build(BuildContext context) {
    final textStyle = AppTextStyles.subtitle2.copyWith(
      color: const Color(0xFF5B5B5B),
      fontWeight: FontWeight.w600,
      fontSize: 16,
    );

    return Column(
      mainAxisAlignment: MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 30,
          child: _VerticalTextRotator(
            phrases: const [
              'Restructure your thoughts',
              'Reconstruct your habit',
            ],
            textStyle: textStyle,
          ),
        ),
      ],
    );
  }
}

class _ResetHomeCard extends StatelessWidget {
  final VoidCallback onTap;

  const _ResetHomeCard({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(24),
      child: Container(
        height: 194,
        width: double.infinity,
        decoration: BoxDecoration(
          color: const Color(
            0xFFE3F2EA,
          ), // Light mint green background matching the SVG's style
          borderRadius: BorderRadius.circular(24),
        ),
        clipBehavior: Clip.hardEdge,
        child: Stack(
          children: [
            // Background SVG character and line
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 172,
              child: SvgPicture.asset(
                'assets/images/Reset_Character.svg',
                fit: BoxFit.fitWidth,
              ),
            ),
            // Text Content Layer
            Positioned(
              left: 120, // Start after the green character on the left
              right: 16,
              top: 0,
              bottom: 0,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Upper Half: 'Reset' title
                  Expanded(
                    child: Align(
                      alignment: Alignment.bottomLeft,
                      child: Padding(
                        padding: const EdgeInsets.only(
                          bottom: 6,
                        ), // small gap above the line
                        child: Text(
                          'Reset',
                          style: AppTextStyles.h3.copyWith(
                            color: const Color(
                              0xFF202020,
                            ), // AppColors.pblack500
                            fontWeight: FontWeight.w700,
                            fontSize: 36,
                          ),
                        ),
                      ),
                    ),
                  ),
                  // Lower Half: Subtitle / Rotator
                  Expanded(
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: Padding(
                        padding: const EdgeInsets.only(
                          top: 8,
                        ), // small gap below the line
                        child: const _ResetSubtitle(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HomeNutritionCard extends StatelessWidget {
  final NutritionSummary? summary;
  final bool isLoading;
  final VoidCallback onTap;

  const _HomeNutritionCard({
    required this.summary,
    required this.isLoading,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final consumedCalories = summary?.totalCalories ?? 0.0;
    final calorieGoal = summary?.goals.dailyCalories;

    final protein = summary?.totalProtein ?? 0.0;
    final proteinGoal =
        summary?.goals.dailyProtein ??
        (calorieGoal != null && calorieGoal > 0
            ? (calorieGoal * 0.25 / 4)
            : 100.0);
    final proteinPercent = proteinGoal > 0
        ? (protein / proteinGoal * 100).round()
        : 0;
    final proteinProgress = proteinGoal > 0 ? (protein / proteinGoal) : 0.0;

    final carbs = summary?.totalCarbs ?? 0.0;
    final carbsGoal =
        summary?.goals.dailyCarbs ??
        (calorieGoal != null && calorieGoal > 0
            ? (calorieGoal * 0.50 / 4)
            : 250.0);
    final carbsPercent = carbsGoal > 0 ? (carbs / carbsGoal * 100).round() : 0;
    final carbsProgress = carbsGoal > 0 ? (carbs / carbsGoal) : 0.0;

    final fat = summary?.totalFat ?? 0.0;
    final fatGoal =
        summary?.goals.dailyFat ??
        (calorieGoal != null && calorieGoal > 0
            ? (calorieGoal * 0.25 / 9)
            : 65.0);
    final fatPercent = fatGoal > 0 ? (fat / fatGoal * 100).round() : 0;
    final fatProgress = fatGoal > 0 ? (fat / fatGoal) : 0.0;

    final consumedCalText = isLoading
        ? '---'
        : consumedCalories.round().toString();
    final goalCalText = isLoading
        ? 'Goal --- kcal'
        : 'Goal ${calorieGoal != null && calorieGoal > 0 ? calorieGoal.round() : 2500} kcal';

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(24),
      child: Container(
        height: 332,
        decoration: BoxDecoration(
          color: const Color(0xFFF7F1E8), // Warm beige/cream background
          borderRadius: BorderRadius.circular(24),
        ),
        clipBehavior: Clip.hardEdge,
        child: Stack(
          children: [
            // Character illustration at bottom-left
            Positioned(
              left: 0,
              bottom: 0,
              width: 125,
              height: 105,
              child: IgnorePointer(
                child: SvgPicture.asset(
                  'assets/images/new_nutrition_character.svg',
                  fit: BoxFit.contain,
                  alignment: Alignment.bottomLeft,
                ),
              ),
            ),
            // Card content
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 16, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Title
                  Text(
                    'Nutrition',
                    style: GoogleFonts.dmSans(
                      color: const Color(0xFF1E1E1E),
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 12),
                  // Calories
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Flexible(
                        child: Text(
                          consumedCalText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.dmSans(
                            color: const Color(0xFF1E1E1E),
                            fontSize: 28,
                            fontWeight: FontWeight.w700,
                            height: 1.0,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'kcal',
                        style: GoogleFonts.dmSans(
                          color: const Color(0xFF8A8A8E),
                          fontSize: 12,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    goalCalText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.dmSans(
                      color: const Color(0xFF8A8A8E),
                      fontSize: 12,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                  const SizedBox(height: 16),
                  // Macro indicators: Protein, Carbs, Fats (adaptive with Expanded)
                  Row(
                    children: [
                      Expanded(
                        child: _MacroCircularGauge(
                          label: 'Protein',
                          percent: proteinPercent,
                          progress: proteinProgress,
                          color: const Color(0xFFFE7900),
                          isLoading: isLoading,
                        ),
                      ),
                      Expanded(
                        child: _MacroCircularGauge(
                          label: 'Carbs',
                          percent: carbsPercent,
                          progress: carbsProgress,
                          color: const Color(0xFF1CB162),
                          isLoading: isLoading,
                        ),
                      ),
                      Expanded(
                        child: _MacroCircularGauge(
                          label: 'Fats',
                          percent: fatPercent,
                          progress: fatProgress,
                          color: const Color(0xFFE53535),
                          isLoading: isLoading,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MacroCircularGauge extends StatelessWidget {
  final String label;
  final int percent;
  final double progress;
  final Color color;
  final bool isLoading;

  const _MacroCircularGauge({
    required this.label,
    required this.percent,
    required this.progress,
    required this.color,
    required this.isLoading,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
          SizedBox(
            width: 36,
            height: 36,
            child: Stack(
              alignment: Alignment.center,
              children: [
                CustomPaint(
                  size: const Size(36, 36),
                  painter: _CircularGaugePainter(
                    progress: isLoading ? 0.0 : progress.clamp(0.0, 1.0),
                    color: color,
                    trackColor: Colors.white,
                    strokeWidth: 3.5,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(2.0),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      isLoading ? '-%' : '$percent%',
                      style: GoogleFonts.dmSans(
                        color: const Color(0xFF1E1E1E),
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        height: 1.0,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: GoogleFonts.dmSans(
              color: const Color(0xFF1E1E1E),
              fontSize: 10,
              fontWeight: FontWeight.w400,
              height: 1.0,
            ),
          ),
        ],
      );
  }
}

class _CircularGaugePainter extends CustomPainter {
  final double progress;
  final Color color;
  final Color trackColor;
  final double strokeWidth;

  const _CircularGaugePainter({
    required this.progress,
    required this.color,
    required this.trackColor,
    required this.strokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width - strokeWidth) / 2;

    // Background track ring
    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(center, radius, trackPaint);

    // Progress arc (starts at 9 o'clock / -pi so 50% occupies the top semicircle)
    if (progress > 0) {
      final progressPaint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round;

      const startAngle = -3.141592653589793;
      final sweepAngle = 2 * 3.141592653589793 * progress.clamp(0.0, 1.0);
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        startAngle,
        sweepAngle,
        false,
        progressPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CircularGaugePainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.color != color ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.strokeWidth != strokeWidth;
  }
}

class _VerticalTextRotator extends StatefulWidget {
  final List<String> phrases;
  final TextStyle? textStyle;

  static const Duration switchInterval = Duration(seconds: 2);
  static const Duration transitionDuration = Duration(milliseconds: 500);

  const _VerticalTextRotator({required this.phrases, this.textStyle});

  @override
  State<_VerticalTextRotator> createState() => _VerticalTextRotatorState();
}

class _VerticalTextRotatorState extends State<_VerticalTextRotator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  Timer? _timer;
  int _currentIndex = 0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: _VerticalTextRotator.transitionDuration,
    )..addStatusListener(_handleAnimationStatus);
    _queueNextScroll();
  }

  @override
  void didUpdateWidget(covariant _VerticalTextRotator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.phrases != widget.phrases) {
      _currentIndex = 0;
      _controller.duration = _VerticalTextRotator.transitionDuration;
      _controller.reset();
      _queueNextScroll();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller
      ..removeStatusListener(_handleAnimationStatus)
      ..dispose();
    super.dispose();
  }

  void _queueNextScroll() {
    _timer?.cancel();
    if (widget.phrases.length <= 1) return;

    _timer = Timer(_VerticalTextRotator.switchInterval, () {
      if (mounted) _controller.forward(from: 0);
    });
  }

  void _handleAnimationStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || !mounted) return;

    setState(() {
      _currentIndex = (_currentIndex + 1) % widget.phrases.length;
    });
    _controller.reset();
    _queueNextScroll();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.phrases.isEmpty) return const SizedBox.shrink();

    final currentPhrase = widget.phrases[_currentIndex];
    final nextPhrase =
        widget.phrases[(_currentIndex + 1) % widget.phrases.length];
    final animation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeInOutCubic,
    );
    final textStyle = widget.textStyle ?? DefaultTextStyle.of(context).style;

    Widget buildLine(String text) {
      return Align(
        alignment: Alignment.centerLeft,
        child: AutoSizeText(
          text,
          maxLines: 1,
          minFontSize: 10,
          stepGranularity: 0.5,
          overflow: TextOverflow.ellipsis,
          style: textStyle,
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final lineHeight = constraints.maxHeight;

        return ClipRect(
          child: AnimatedBuilder(
            animation: animation,
            builder: (context, child) {
              final progress = animation.value;
              return Stack(
                children: [
                  Transform.translate(
                    offset: Offset(0, -lineHeight * progress),
                    child: SizedBox(
                      height: lineHeight,
                      width: double.infinity,
                      child: buildLine(currentPhrase),
                    ),
                  ),
                  Transform.translate(
                    offset: Offset(0, lineHeight * (1 - progress)),
                    child: SizedBox(
                      height: lineHeight,
                      width: double.infinity,
                      child: buildLine(nextPhrase),
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

class _FeatureTile extends StatelessWidget {
  final String title;
  final Color backgroundColor;
  final String imageAsset;
  final VoidCallback onTap;
  final double? illustrationWidth;
  final double? illustrationHeight;

  const _FeatureTile({
    required this.title,
    required this.backgroundColor,
    required this.imageAsset,
    required this.onTap,
    this.illustrationWidth,
    this.illustrationHeight,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(24),
      child: Container(
        height: 158,
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: BorderRadius.circular(24),
        ),
        clipBehavior: Clip.hardEdge,
        child: Stack(
          children: [
            // Illustration at the bottom
            Positioned(
              left: 0,
              bottom: 0,
              width: illustrationWidth,
              height: illustrationHeight ?? 100, // height of illustration area
              child: SvgPicture.asset(
                imageAsset,
                fit: BoxFit.contain,
                alignment: Alignment.bottomLeft,
              ),
            ),
            // Title text
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.h6.copyWith(
                  color: const Color(0xFF202020), // AppColors.pblack500
                  fontSize: 20,
                  fontWeight: FontWeight.w700, // Make it bold to match Figma
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  final String title;

  const _SectionHeading(this.title);

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: AppTextStyles.h4.copyWith(
        color: AppColors.pblack500,
        fontSize: 24,
        fontWeight: FontWeight.w700,
      ),
    );
  }
}

class _SocialTile extends StatelessWidget {
  final String title;
  final String imageAsset;
  final VoidCallback onTap;

  const _SocialTile({
    required this.title,
    required this.imageAsset,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(24),
      child: Container(
        height: 192,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: const Color(0xFFF5F5F5),
          borderRadius: BorderRadius.circular(24),
        ),
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
              child: Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.dmSans(
                  color: AppColors.pblack500,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                  letterSpacing: 0,
                ),
              ),
            ),
            Positioned(
              right: 0,
              bottom: 0,
              width: 125,
              height: 90,
              child: SvgPicture.asset(
                imageAsset,
                fit: BoxFit.contain,
                alignment: Alignment.bottomRight,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InviteFriendBanner extends StatelessWidget {
  final VoidCallback onTap;

  const _InviteFriendBanner({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 168,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: const Color(0xFFF5F5F5),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 150, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Invite a friend',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.h4.copyWith(
                    color: AppColors.pblack500,
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Get a special reward for you or your friend',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.size16.copyWith(
                    color: AppColors.pblack500,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                SizedBox(
                  height: 34,
                  width: 140,
                  child: ElevatedButton.icon(
                    onPressed: onTap,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF18B35E),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                      ),
                    ),
                    icon: const Icon(Icons.add, size: 20),
                    label: const Text(
                      'Invite',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            right: 0,
            bottom: 20,
            width: 150,
            height: 110,
            child: SvgPicture.asset(
              'assets/images/invitefrnd.svg',
              fit: BoxFit.contain,
            ),
          ),
        ],
      ),
    );
  }
}

///  CARD WIDGET

class HomeCard extends StatelessWidget {
  final String title;
  final Widget subtitle;
  final Color color;
  final Widget image;
  final double? imageHeight;
  final double? imageWidth;
  final Offset? imageOffset;
  final double? cardHeight;
  final TextStyle? titleStyle;
  final TextStyle? subtitleStyle;
  final double borderRadius;
  final double horizontalPadding;
  final double subtitleSpacing;
  final double subtitleHeightFactor;
  final VoidCallback onTap;

  const HomeCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.color,
    required this.image,
    required this.imageHeight,
    this.imageWidth,
    required this.imageOffset,
    required this.cardHeight,
    this.titleStyle,
    this.subtitleStyle,
    this.borderRadius = 32,
    this.horizontalPadding = 24,
    this.subtitleSpacing = 8,
    this.subtitleHeightFactor = 0.32,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final resolvedCardHeight = cardHeight ?? 100.0;
    final resolvedSubtitleStyle = (subtitleStyle ?? AppTextStyles.size20)
        .copyWith(color: AppColors.neutral900);
    final scaledSubtitleFontSize = MediaQuery.textScalerOf(
      context,
    ).scale(resolvedSubtitleStyle.fontSize ?? TextStyles.subtitle1);
    final subtitleLineHeight =
        scaledSubtitleFontSize * (resolvedSubtitleStyle.height ?? 1.25);
    final maxSubtitleHeight =
        (cardHeight ?? subtitleLineHeight) * subtitleHeightFactor;
    final subtitleHeight = subtitleLineHeight
        .clamp(22.0, maxSubtitleHeight)
        .toDouble();
    final resolvedImageHeight = (imageHeight ?? resolvedCardHeight * 0.85)
        .clamp(48.0, resolvedCardHeight * 1.25)
        .toDouble();
    final resolvedImageSlotWidth = (imageWidth ?? resolvedCardHeight * 0.62)
        .clamp(56.0, resolvedCardHeight)
        .toDouble();

    return InkWell(
      onTap: onTap,
      child: Container(
        height: resolvedCardHeight,
        width: double.infinity,
        padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(borderRadius),
        ),
        clipBehavior: Clip.hardEdge,
        child: Row(
          children: [
            /// TEXT
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      title,
                      style: titleStyle ?? AppTextStyles.size24,
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                    ),
                  ),
                  SizedBox(height: subtitleSpacing),
                  SizedBox(
                    height: subtitleHeight,
                    child: DefaultTextStyle(
                      style: resolvedSubtitleStyle,
                      child: subtitle,
                    ),
                  ),
                ],
              ),
            ),

            /// IMAGE
            Transform.translate(
              offset: imageOffset ?? const Offset(20, 5),
              child: SizedBox(
                width: resolvedImageSlotWidth,
                height: resolvedCardHeight,
                child: SizedOverflowBox(
                  size: Size(resolvedImageSlotWidth, resolvedCardHeight),
                  alignment: Alignment.center,
                  child: SizedBox(
                    height: resolvedImageHeight,
                    child: FittedBox(
                      fit: BoxFit.fitHeight,
                      alignment: Alignment.center,
                      child: image,
                    ),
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
