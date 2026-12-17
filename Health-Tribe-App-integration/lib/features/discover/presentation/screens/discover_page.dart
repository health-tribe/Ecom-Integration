import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shimmer/shimmer.dart';
import 'package:health_tribe_app/app/scaffold/bottomnavigation.dart';
import 'package:health_tribe_app/core/config/feature_flags.dart';
import 'package:health_tribe_app/core/utils/perf_probe.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/features/challenges/domain/models/challenge_task_config.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/discover_challenge_card.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_experience.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/local_meal_challenge_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/run_challenge_page.dart';
import 'package:health_tribe_app/features/discover/domain/models/discovery_models.dart';
import 'package:health_tribe_app/features/discover/domain/trending_highlight_ranker.dart';
import 'package:health_tribe_app/features/discover/presentation/widgets/discovery_profile_strip.dart';
import 'package:health_tribe_app/features/discover/presentation/widgets/trending_highlights_strip.dart';
import 'package:health_tribe_app/features/discover/providers/discovery_provider.dart';
import 'package:health_tribe_app/features/series/models/series_program.dart';
import 'package:health_tribe_app/features/series/services/series_service.dart';
import 'package:health_tribe_app/features/series/widgets/series_program_card.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/story_viewer_page.dart';
import 'package:health_tribe_app/features/stories/presentation/widgets/story_card.dart';
import 'package:health_tribe_app/features/offers/presentation/screens/offer_detail_page.dart';
import 'package:health_tribe_app/features/offers/presentation/widgets/discover_offer_card.dart';
import 'package:health_tribe_app/features/offers/providers/offer_provider.dart';
import 'package:health_tribe_app/features/commerce/presentation/commerce_routes.dart';
import 'package:health_tribe_app/features/commerce/providers/commerce_provider.dart';
import 'package:health_tribe_app/features/profile/domain/membership_state.dart';
import 'package:health_tribe_app/features/profile/presentation/screens/health_tribe_club_page.dart';
import 'package:health_tribe_app/features/rewards/providers/wallet_provider.dart';
import 'package:health_tribe_app/features/rewards/widgets/reward_coin_image.dart';
import 'package:intl/intl.dart';
import 'package:zo_collection_animation/zo_collection_animation.dart';

class DiscoverPage extends ConsumerStatefulWidget {
  final bool showBackButton;

  const DiscoverPage({super.key, this.showBackButton = false});

  @override
  ConsumerState<DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends ConsumerState<DiscoverPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  static const Curve _entranceCurve = Curves.easeInOutSine;
  final TextEditingController _searchController = TextEditingController();
  final ValueNotifier<String> _searchQueryNotifier = ValueNotifier<String>('');
  final ScrollController _scrollController = ScrollController();
  List<SeriesProgram> _seriesPrograms = const [];
  bool _isLoadingSeries = false;
  Future<void>? _seriesLoad;
  bool _isOpeningProfileStory = false;
  bool _hasTriggeredLegacyStoryInit = false;
  final Set<String> _viewedHighlightStoryIds = <String>{};
  final GlobalKey _walletDestinationKey = GlobalKey();
  final GlobalKey _coinSourceKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    PerfProbe.markOnce('discover_mount');
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _controller.forward();
    _scrollController.addListener(_onScroll);
    if (ref.read(discoverSeriesProgramsEnabledProvider)) {
      final cachedSeries = SeriesService.getCachedActivePrograms();
      if (cachedSeries != null && cachedSeries.isNotEmpty) {
        _seriesPrograms = cachedSeries;
      } else {
        _isLoadingSeries = true;
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        if (ref.read(discoverSeriesProgramsEnabledProvider)) {
          _loadSeriesPrograms();
        }
        unawaited(ref.read(discoveryProvider.notifier).initIfNeeded());
        unawaited(_initFeatureFlagsAndEvaluateLegacyStories());
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _controller.value = 1.0;
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 300) {
      unawaited(ref.read(discoveryProvider.notifier).loadNextPage());
    }
  }

  bool _isLegacyTrendingStripRequired({
    required DiscoveryState discoveryState,
    required bool isTrendingEnabled,
    required String selectedCategory,
  }) {
    final isConfirmedEmpty = discoveryState.hasLoadedFilters &&
        !discoveryState.isLoadingFilters &&
        discoveryState.filtersError == null &&
        discoveryState.filters.isEmpty;
    if (!isConfirmedEmpty || !isTrendingEnabled) {
      return false;
    }
    final cat = selectedCategory.toLowerCase();
    return cat != 'series' && cat != 'nutrition';
  }

  Future<void> _initFeatureFlagsAndEvaluateLegacyStories() async {
    await ref.read(featureFlagsProvider.notifier).initIfNeeded();
    if (!mounted) return;
    _evaluateLegacyTrendingHighlightsInit();
  }

  void _evaluateLegacyTrendingHighlightsInit() {
    if (!mounted || _hasTriggeredLegacyStoryInit) return;
    final shouldInit = _isLegacyTrendingStripRequired(
      discoveryState: ref.read(discoveryProvider),
      isTrendingEnabled: ref.read(discoverTrendingPostsEnabledProvider),
      selectedCategory: ref.read(discoverChallengesProvider).selectedCategory,
    );
    if (!shouldInit) return;
    _hasTriggeredLegacyStoryInit = true;
    unawaited(ref.read(storyProvider.notifier).initIfNeeded());
  }

  Future<void> _loadSeriesPrograms({bool forceRefresh = false}) async {
    if (!ref.read(discoverSeriesProgramsEnabledProvider)) return;
    final pending = _seriesLoad;
    if (pending != null) {
      if (!forceRefresh) return pending;
      await pending;
      if (!mounted) return;
      return _loadSeriesPrograms(forceRefresh: true);
    }
    if (_seriesPrograms.isEmpty && !_isLoadingSeries) {
      setState(() => _isLoadingSeries = true);
    }
    final load = _fetchSeriesPrograms(forceRefresh: forceRefresh);
    _seriesLoad = load;
    try {
      await load;
    } finally {
      _seriesLoad = null;
    }
  }

  Future<void> _fetchSeriesPrograms({required bool forceRefresh}) async {
    try {
      final programs = await SeriesService.getActivePrograms(
        forceRefresh: forceRefresh,
        onRevalidated: (fresh) {
          if (mounted) {
            setState(() {
              _seriesPrograms = fresh;
              _isLoadingSeries = false;
            });
          }
        },
      );
      if (mounted) {
        setState(() {
          _seriesPrograms = programs;
          _isLoadingSeries = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _isLoadingSeries = false);
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _searchController.dispose();
    _searchQueryNotifier.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Animation<double> _buildCardAnimation(double start, double end) {
    return CurvedAnimation(
      parent: _controller,
      curve: Interval(start, end, curve: _entranceCurve),
    );
  }

  Future<void> _openChallengeHub(DiscoverChallenge challenge) async {
    if (challenge.localPromotion != null && ref.read(walletAccountProvider) == null) return;
    final claimedCoins = await Navigator.of(context).push<int>(
      MaterialPageRoute<int>(
        settings: challenge.localPromotion == LocalChallengePromotion.meal
            ? RouteSettings(name: challenge.id)
            : null,
        builder: (_) => buildChallengeExperience(challenge: challenge),
      ),
    );
    if (!mounted) return;
    if (claimedCoins != null && claimedCoins > 0) {
      ref.invalidate(walletBalanceProvider);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _emitCoinCollectionAnimation();
      });
    }
  }

  Future<void> _openWallet() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => const HealthTribeClubPage(),
      ),
    );
    if (mounted) {
      ref.invalidate(walletBalanceProvider);
    }
  }

  void _emitCoinCollectionAnimation() {
    final destCtx = _walletDestinationKey.currentContext;
    final sourceCtx = _coinSourceKey.currentContext;
    if (destCtx == null || sourceCtx == null || !mounted) return;
    final destBox = destCtx.findRenderObject() as RenderBox?;
    if (destBox == null || !destBox.hasSize) return;

    ZoCollectionSource(
      destinationKey: _walletDestinationKey,
      count: 8,
      collectionWidget: const RewardCoinImage.silver(width: 28, height: 28),
      onAnimationComplete: () {},
      child: const SizedBox.shrink(),
    ).startAnimation(sourceCtx);
  }

  Future<void> _openTrendingHighlightGroup(TrendingAuthorGroup group) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StoryViewerPage(
          stories: group.stories,
          initialIndex: 0,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {
      _viewedHighlightStoryIds.addAll(group.stories.map((s) => s.id));
    });
  }

  Future<void> _openDiscoveryProfileStory(DiscoveryProfileItem profile) async {
    if (_isOpeningProfileStory) return;
    setState(() => _isOpeningProfileStory = true);
    try {
      final result = await ref
          .read(discoveryProvider.notifier)
          .fetchLatestProfileStory(profile.id);
      if (!mounted) return;

      if (result.hasStory && result.story != null) {
        final story = result.story!;
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => StoryViewerPage(
              stories: [story],
              initialIndex: 0,
            ),
          ),
        );
        if (!mounted) return;
        ref.read(discoveryProvider.notifier).markStoriesViewed([story.id]);
        return;
      }

      _showNotice('No active story available for ${profile.fullName}');
    } on DiscoveryException catch (e) {
      if (!mounted) return;
      if (e.isProfileForbidden) {
        _showNotice("This profile's stories are private or unavailable");
      } else if (e.isNotFound) {
        _showNotice('This profile is no longer available');
      } else if (!e.isAccountRestricted) {
        _showNotice(e.message);
      }
    } catch (_) {
      if (!mounted) return;
      _showNotice('Unable to load story right now');
    } finally {
      if (mounted) setState(() => _isOpeningProfileStory = false);
    }
  }

  void _showNotice(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<DiscoveryState>(discoveryProvider, (_, next) {
      if (next.hasLoadedFilters && !next.isLoadingFilters) {
        PerfProbe.markOnce('discovery_filters_ready', 'count=${next.filters.length}');
      }
      final hasTabItems = next.tabContents.values.any((t) =>
          t.profiles.isNotEmpty || t.stories.isNotEmpty || t.challenges.isNotEmpty);
      if (hasTabItems) {
        PerfProbe.markOnce('discover_first_useful_content', 'source=discovery');
        WidgetsBinding.instance.addPostFrameCallback((_) {
          PerfProbe.markOnce('discover_interactive');
        });
      }
      if (next.filters.isNotEmpty) {
        _hasTriggeredLegacyStoryInit = false;
      }
      _evaluateLegacyTrendingHighlightsInit();
    });
    ref.listen<bool>(discoverSeriesProgramsEnabledProvider, (prev, next) {
      if (prev == false && next) unawaited(_loadSeriesPrograms());
    });
    ref.listen<bool>(discoverTrendingPostsEnabledProvider, (prev, next) {
      if (prev == true && next == false) {
        _hasTriggeredLegacyStoryInit = false;
      }
      _evaluateLegacyTrendingHighlightsInit();
    });
    ref.listen<String>(
      discoverChallengesProvider.select((s) => s.selectedCategory),
      (_, __) => _evaluateLegacyTrendingHighlightsInit(),
    );

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final headerAnimation = _buildCardAnimation(0.0, 0.35);
    final listAnimation = _buildCardAnimation(0.3, 0.8);

    final hasDynamicFilters =
        ref.watch(discoveryProvider.select((s) => s.filters.isNotEmpty));
    final activeDynamicFilter =
        ref.watch(discoveryProvider.select((s) => s.selectedFilter));
    final selectedCategory =
        ref.watch(discoverChallengesProvider.select((s) => s.selectedCategory));
    final isSeriesProgramsEnabled = ref.watch(
      featureFlagsProvider.select((s) => s.discoverSeriesProgramsEnabled),
    );
    final isTrendingStripEnabled = ref.watch(
      featureFlagsProvider.select((s) => s.discoverTrendingPostsEnabled),
    );
    final isDynamicFiltersConfirmedEmpty = ref.watch(
      discoveryProvider.select(
        (s) =>
            s.hasLoadedFilters &&
            !s.isLoadingFilters &&
            s.filtersError == null &&
            s.filters.isEmpty,
      ),
    );

    final isSeriesSelected = isSeriesProgramsEnabled &&
        !hasDynamicFilters &&
        selectedCategory.toLowerCase() == 'series';
    final showSeriesSection = isSeriesProgramsEnabled &&
        (!hasDynamicFilters &&
                (isSeriesSelected || selectedCategory.toLowerCase() == 'for you') ||
            (hasDynamicFilters &&
                activeDynamicFilter?.contentType == DiscoveryContentType.profile));
    final showLegacyTrendingStrip = isDynamicFiltersConfirmedEmpty &&
        isTrendingStripEnabled &&
        !isSeriesSelected &&
        selectedCategory.toLowerCase() != 'nutrition';

    return Scaffold(
      extendBody: true,
      backgroundColor: isDark ? const Color(0xFF121212) : Colors.white,
      body: BottomNavSwipeContainer(
        activeIndex: 3,
        child: BottomNavSafeBody(
          extend: true,
          padding: EdgeInsets.zero,
          child: Stack(
            children: [
              RefreshIndicator(
            onRefresh: () async {
              await Future.wait([
                ref.read(discoveryProvider.notifier).refresh(),
                ref
                    .read(discoverChallengesProvider.notifier)
                    .loadChallenges(forceRefresh: true),
                ref
                    .read(offerProvider.notifier)
                    .loadOffer(forceRefresh: true),
                if (ref.read(discoverSeriesProgramsEnabledProvider))
                  _loadSeriesPrograms(forceRefresh: true),
                ref
                    .read(featureFlagsProvider.notifier)
                    .refreshRemoteFlags(),
              ]);
              if (!mounted) return;
              final refreshLegacy = _isLegacyTrendingStripRequired(
                discoveryState: ref.read(discoveryProvider),
                isTrendingEnabled: ref.read(discoverTrendingPostsEnabledProvider),
                selectedCategory:
                    ref.read(discoverChallengesProvider).selectedCategory,
              );
              if (refreshLegacy) {
                _hasTriggeredLegacyStoryInit = true;
                await ref.read(storyProvider.notifier).init();
              }
            },
            color: const Color(0xFF14AE5C),
            child: CustomScrollView(
              controller: _scrollController,
              physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
                    child: Row(
                      children: [
                        if (widget.showBackButton)
                          IconButton(
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                            icon: Icon(
                              Icons.arrow_back_ios_new_rounded,
                              size: 20,
                              color: isDark
                                  ? Colors.white
                                  : const Color(0xFF18181B),
                            ),
                            onPressed: () => Navigator.maybePop(context),
                          ),
                        const Spacer(),
                        ZoCollectionDestination(
                          key: _walletDestinationKey,
                          child: _DiscoverWalletPill(
                            isDark: isDark,
                            onPressed: _openWallet,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // Posts / Profiles Strip at the top (pushed slightly below the wallet header)
                if (hasDynamicFilters &&
                    activeDynamicFilter != null &&
                    activeDynamicFilter.contentType ==
                        DiscoveryContentType.profile)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: _DynamicProfileStripSection(
                        isDark: isDark,
                        filter: activeDynamicFilter,
                        searchQueryNotifier: _searchQueryNotifier,
                        onTapProfile: _openDiscoveryProfileStory,
                        tapsEnabled: !_isOpeningProfileStory,
                      ),
                    ),
                  )
                else if (!hasDynamicFilters && showLegacyTrendingStrip)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: _LegacyTrendingSection(
                        searchQueryNotifier: _searchQueryNotifier,
                        viewedHighlightStoryIds: _viewedHighlightStoryIds,
                        onTapGroup: _openTrendingHighlightGroup,
                      ),
                    ),
                  ),

                // Search Bar & Filter Chips Section
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      (hasDynamicFilters &&
                                  activeDynamicFilter?.contentType ==
                                      DiscoveryContentType.profile) ||
                              (!hasDynamicFilters && showLegacyTrendingStrip) ||
                              widget.showBackButton
                          ? 0
                          : 8,
                      16,
                      0,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Stadium-shaped Search Bar
                        _SlideFadeTransition(
                          animation: headerAnimation,
                          beginOffset: const Offset(0, -0.04),
                          child: Container(
                            height: 34,
                            decoration: BoxDecoration(
                              color: isDark
                                  ? Colors.white.withOpacity(0.08)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(17),
                              border: Border.all(
                                color: isDark
                                    ? Colors.white24
                                    : const Color(0xFFE5E7EB),
                                width: 1.0,
                              ),
                            ),
                            child: TextField(
                              controller: _searchController,
                              textAlignVertical: TextAlignVertical.center,
                              onChanged: (value) {
                                ref
                                    .read(discoverChallengesProvider.notifier)
                                    .updateSearch(value);
                                _searchQueryNotifier.value =
                                    value.trim().toLowerCase();
                              },
                              style: GoogleFonts.dmSans(
                                color: isDark ? Colors.white : Colors.black,
                                fontSize: 12,
                              ),
                              decoration: InputDecoration(
                                isDense: true,
                                hintText: "Search",
                                hintStyle: GoogleFonts.dmSans(
                                  color: isDark
                                      ? Colors.white60
                                      : const Color(0xFF6B7280),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w400,
                                ),
                                prefixIcon: Icon(
                                  Icons.search_rounded,
                                  color: isDark
                                      ? Colors.white70
                                      : const Color(0xFF4B5563),
                                  size: 14,
                                ),
                                prefixIconConstraints: const BoxConstraints(
                                  minWidth: 30,
                                  minHeight: 24,
                                  maxHeight: 24,
                                ),
                                contentPadding: EdgeInsets.zero,
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),

                        // Dynamic Filter Chips Row (isolated Consumer)
                        _DiscoverFilterBar(
                          isDark: isDark,
                          headerAnimation: headerAnimation,
                        ),
                        const SizedBox(height: 14),
                      ],
                    ),
                  ),
                ),

                if (hasDynamicFilters && activeDynamicFilter != null)
                  ..._buildDynamicFilterSlivers(
                    isDark: isDark,
                    filter: activeDynamicFilter,
                    listAnimation: listAnimation,
                    showSeriesSection: showSeriesSection,
                  )
                else
                  ..._buildFeaturedAndCatalogSlivers(
                    isDark: isDark,
                    listAnimation: listAnimation,
                    isSeriesSelected: isSeriesSelected,
                    showSeriesSection: showSeriesSection,
                  ),

                // Bottom padding for navigation clearance
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: Bottomnavigation.recommendedBodyBottomPadding(context) +
                        24,
                  ),
                ),
              ],
            ),
          ),
              Center(
                child: IgnorePointer(
                  child: SizedBox(
                    key: _coinSourceKey,
                    width: 28,
                    height: 28,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      floatingActionButton: _buildFloatingCartButton(context, isDark),
    );
  }

  Widget _buildFloatingCartButton(BuildContext context, bool isDark) {
    final isKeyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
    final bottomNavClearance = (!widget.showBackButton && !isKeyboardVisible)
        ? (Bottomnavigation.overlayHeight(context) -
                MediaQuery.viewPaddingOf(context).bottom)
            .clamp(0.0, double.infinity)
        : 0.0;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomNavClearance),
      child: Consumer(
        builder: (context, ref, _) {
          final itemCount = ref.watch(
            commerceControllerProvider.select((c) => c.quote?.itemCount ?? 0),
          );
          return FloatingActionButton(
            heroTag: 'discover_cart_fab',
            tooltip: 'Your cart',
            onPressed: () => openCommerceCart(context, ref),
            backgroundColor: const Color(0xFF0D6B3E),
            foregroundColor: Colors.white,
            elevation: 4,
            shape: const CircleBorder(),
            child: Badge(
              isLabelVisible: itemCount > 0,
              label: Text('$itemCount'),
              backgroundColor:
                  isDark ? const Color(0xFF14AE5C) : const Color(0xFF18181B),
              textColor: Colors.white,
              child: const Icon(
                Icons.shopping_cart_outlined,
                size: 24,
              ),
            ),
          );
        },
      ),
    );
  }

  List<Widget> _buildDynamicFilterSlivers({
    required bool isDark,
    required DiscoveryFilter filter,
    required Animation<double> listAnimation,
    required bool showSeriesSection,
  }) {
    switch (filter.contentType) {
      case DiscoveryContentType.profile:
        return _buildFeaturedAndCatalogSlivers(
          isDark: isDark,
          listAnimation: listAnimation,
          isSeriesSelected: false,
          showSeriesSection: showSeriesSection,
        );

      case DiscoveryContentType.story:
        return [
          _DynamicStorySliverSection(
            isDark: isDark,
            filter: filter,
            searchQueryNotifier: _searchQueryNotifier,
            loadingBuilder: _buildLoadingState,
            errorBuilder: _buildDynamicErrorCard,
            emptyBuilder: _buildDynamicEmptyCard,
          ),
        ];

      case DiscoveryContentType.challenge:
        return [
          _DynamicChallengeSliverSection(
            isDark: isDark,
            filter: filter,
            searchQueryNotifier: _searchQueryNotifier,
            loadingBuilder: _buildLoadingState,
            errorBuilder: _buildDynamicErrorCard,
            emptyBuilder: _buildEmptyState,
            onOpenChallenge: _openChallengeHub,
          ),
        ];

      case DiscoveryContentType.product:
        return [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 16),
              child: Material(
                color: isDark ? const Color(0xFF1E2228) : Colors.white,
                borderRadius: BorderRadius.circular(16),
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => openCommerceShop(context),
                  child: Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: const Color(0xFF14AE5C).withValues(alpha: 0.35),
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: const Color(0x1A14AE5C),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(
                            Icons.shopping_bag_outlined,
                            color: Color(0xFF0B6234),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Health Tribe Products',
                                style: GoogleFonts.dmSans(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: isDark
                                      ? Colors.white
                                      : const Color(0xFF202020),
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                'Browse curated wellness gear, nutrition & categories',
                                style: GoogleFonts.dmSans(
                                  fontSize: 12.5,
                                  color: isDark
                                      ? Colors.white70
                                      : const Color(0xFF606060),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Icon(
                          Icons.arrow_forward_ios_rounded,
                          size: 16,
                          color: Color(0xFF0B6234),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ];

      case DiscoveryContentType.unknown:
        return [
          SliverToBoxAdapter(
            child: _buildDynamicEmptyCard(
              isDark: isDark,
              icon: Icons.explore_outlined,
              message: 'Nothing to show in this tab yet',
            ),
          ),
        ];
    }
  }

  List<Widget> _buildFeaturedAndCatalogSlivers({
    required bool isDark,
    required Animation<double> listAnimation,
    required bool isSeriesSelected,
    required bool showSeriesSection,
  }) {
    return [
      SliverToBoxAdapter(
        child: _OfferSection(listAnimation: listAnimation),
      ),
      if (!isSeriesSelected)
        _ChallengesCatalogSliver(
          isDark: isDark,
          listAnimation: listAnimation,
          loadingBuilder: _buildLoadingState,
          emptyBuilder: _buildEmptyState,
          onOpenChallenge: _openChallengeHub,
        ),
      if (showSeriesSection)
        SliverToBoxAdapter(
          child: ValueListenableBuilder<String>(
            valueListenable: _searchQueryNotifier,
            builder: (context, query, _) {
              final filteredSeries = query.isEmpty
                  ? _seriesPrograms
                  : _seriesPrograms
                      .where((p) =>
                          p.title.toLowerCase().contains(query) ||
                          p.description.toLowerCase().contains(query) ||
                          p.difficulty.toLowerCase().contains(query))
                      .toList(growable: false);
              if (!isSeriesSelected &&
                  !_isLoadingSeries &&
                  filteredSeries.isEmpty) {
                return const SizedBox.shrink();
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!isSeriesSelected) const SizedBox(height: 22),
                  _SlideFadeTransition(
                    animation: listAnimation,
                    beginOffset: const Offset(0, 0.05),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      child: Text(
                        "Series Programs",
                        style: GoogleFonts.dmSans(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: isDark ? Colors.white : const Color(0xFF18181B),
                          letterSpacing: -0.3,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (_isLoadingSeries && filteredSeries.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Center(
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Color(0xFF14AE5C),
                        ),
                      ),
                    )
                  else if (filteredSeries.isEmpty)
                    _buildEmptySeriesState(isDark)
                  else
                    Padding(
                      padding: const EdgeInsets.only(left: 18, right: 15),
                      child: ListView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        padding: EdgeInsets.zero,
                        itemCount: filteredSeries.length,
                        itemBuilder: (context, index) {
                          return SeriesProgramCard(
                            program: filteredSeries[index],
                            onRefresh: () =>
                                _loadSeriesPrograms(forceRefresh: true),
                          );
                        },
                      ),
                    ),
                ],
              );
            },
          ),
        ),
    ];
  }

  Widget _buildDynamicEmptyCard({
    required bool isDark,
    required IconData icon,
    required String message,
  }) {
    return Container(
      height: 140,
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withOpacity(0.04) : const Color(0xFFF5F6F8),
        borderRadius: BorderRadius.circular(16),
      ),
      alignment: Alignment.center,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            icon,
            size: 32,
            color: isDark ? Colors.white54 : Colors.grey[500],
          ),
          const SizedBox(height: 8),
          Text(
            message,
            style: GoogleFonts.dmSans(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: isDark ? Colors.white70 : Colors.grey[600],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDynamicErrorCard({
    required bool isDark,
    required String message,
    required VoidCallback onRetry,
  }) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withOpacity(0.04) : const Color(0xFFF5F6F8),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.wifi_off_rounded,
            size: 30,
            color: isDark ? Colors.white54 : Colors.grey[600],
          ),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: GoogleFonts.dmSans(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: isDark ? Colors.white70 : Colors.grey[700],
            ),
          ),
          const SizedBox(height: 10),
          TextButton(
            onPressed: onRetry,
            child: const Text(
              'Retry',
              style: TextStyle(color: Color(0xFF14AE5C)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLoadingState(bool isDark) {
    final baseColor = isDark ? const Color(0xFF2A2A2E) : const Color(0xFFEAEDF1);
    final highlightColor = isDark ? const Color(0xFF3A3A40) : const Color(0xFFF6F7F9);
    final cardBg = isDark ? const Color(0xFF1E1E1E) : Colors.white;
    final borderColor = isDark ? Colors.white12 : const Color(0xFFE5E7EB);

    return Column(
      children: List.generate(3, (index) {
        return Container(
          margin: const EdgeInsets.only(left: 18, right: 15, bottom: 12),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: borderColor, width: 1.0),
          ),
          child: Shimmer.fromColors(
            baseColor: baseColor,
            highlightColor: highlightColor,
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 150,
                        height: 16,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        width: double.infinity,
                        height: 12,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Container(
                        width: 120,
                        height: 12,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Container(
                        width: 90,
                        height: 18,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(9),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Container(
                  width: 84,
                  height: 84,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ],
            ),
          ),
        );
      }),
    );
  }

  Widget _buildEmptyState(bool isDark) {
    return Container(
      height: 140,
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color:
            isDark ? Colors.white.withOpacity(0.04) : const Color(0xFFF5F6F8),
        borderRadius: BorderRadius.circular(16),
      ),
      alignment: Alignment.center,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.search_off_rounded,
            size: 32,
            color: isDark ? Colors.white54 : Colors.grey[500],
          ),
          const SizedBox(height: 8),
          Text(
            "No challenges found",
            style: GoogleFonts.dmSans(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: isDark ? Colors.white70 : Colors.grey[600],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptySeriesState(bool isDark) {
    return Container(
      height: 140,
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color:
            isDark ? Colors.white.withOpacity(0.04) : const Color(0xFFF5F6F8),
        borderRadius: BorderRadius.circular(16),
      ),
      alignment: Alignment.center,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.fitness_center_rounded,
            size: 32,
            color: isDark ? Colors.white54 : Colors.grey[500],
          ),
          const SizedBox(height: 8),
          Text(
            "No series programs found",
            style: GoogleFonts.dmSans(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: isDark ? Colors.white70 : Colors.grey[600],
            ),
          ),
        ],
      ),
    );
  }
}

class _SlideFadeTransition extends StatelessWidget {
  final Animation<double> animation;
  final Offset beginOffset;
  final Widget child;

  const _SlideFadeTransition({
    required this.animation,
    required this.beginOffset,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: animation,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: beginOffset,
          end: Offset.zero,
        ).animate(animation),
        child: child,
      ),
    );
  }
}

class _DiscoverFilterBar extends ConsumerWidget {
  final bool isDark;
  final Animation<double> headerAnimation;

  const _DiscoverFilterBar({
    required this.isDark,
    required this.headerAnimation,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filters = ref.watch(discoveryProvider.select((s) => s.filters));
    final selectedFilterId =
        ref.watch(discoveryProvider.select((s) => s.selectedFilterId));
    final isLoadingFilters =
        ref.watch(discoveryProvider.select((s) => s.isLoadingFilters));
    final filtersError =
        ref.watch(discoveryProvider.select((s) => s.filtersError));
    final isProductsFeatureEnabled = ref.watch(discoverProductsEnabledProvider);

    if (filters.isNotEmpty) {
      final activeId = selectedFilterId ?? filters.first.id;
      final hasBackendProductTab = filters.any(
        (f) => f.contentType == DiscoveryContentType.product,
      );
      return _SlideFadeTransition(
        animation: headerAnimation,
        beginOffset: const Offset(0, -0.02),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          child: Row(
            children: [
              ...filters.map((filter) {
                final isSelected = activeId == filter.id;
                return Padding(
                  key: ValueKey('filter_chip_${filter.id}'),
                  padding: const EdgeInsets.only(right: 8),
                  child: GestureDetector(
                    onTap: () {
                      if (filter.contentType == DiscoveryContentType.product) {
                        openCommerceShop(context);
                        return;
                      }
                      ref.read(discoveryProvider.notifier).selectFilter(filter.id);
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      height: 24,
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? (isDark
                                ? const Color(0xFF0F5132)
                                : const Color(0xFFDDF4E8))
                            : (isDark
                                ? Colors.white.withOpacity(0.06)
                                : const Color(0xFFF4F5F7)),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        filter.name,
                        style: GoogleFonts.dmSans(
                          fontSize: 12,
                          height: 1.0,
                          fontWeight:
                              isSelected ? FontWeight.w600 : FontWeight.w500,
                          color: isSelected
                              ? (isDark
                                  ? const Color(0xFF75B798)
                                  : const Color(0xFF14AE5C))
                              : (isDark
                                  ? Colors.white70
                                  : const Color(0xFF18181B)),
                        ),
                      ),
                    ),
                  ),
                );
              }),
              if (!hasBackendProductTab && isProductsFeatureEnabled)
                _buildProductsEntryChip(context, isDark),
            ],
          ),
        ),
      );
    }

    if (isLoadingFilters) {
      return SizedBox(
        height: 24,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: 3,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (_, __) => Container(
            width: 72,
            height: 24,
            decoration: BoxDecoration(
              color: isDark
                  ? Colors.white.withOpacity(0.06)
                  : const Color(0xFFF4F5F7),
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
      );
    }

    if (filtersError != null) {
      return Row(
        children: [
          Expanded(
            child: Text(
              filtersError,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.dmSans(
                fontSize: 12,
                color: isDark ? Colors.white60 : const Color(0xFF6B7280),
              ),
            ),
          ),
          TextButton(
            onPressed: () => ref.read(discoveryProvider.notifier).refresh(),
            child: const Text(
              'Retry',
              style: TextStyle(color: Color(0xFF14AE5C)),
            ),
          ),
        ],
      );
    }

    if (!isProductsFeatureEnabled) {
      return const SizedBox.shrink();
    }
    return Row(
      children: [_buildProductsEntryChip(context, isDark)],
    );
  }

  Widget _buildProductsEntryChip(BuildContext context, bool isDark) {
    return Padding(
      key: const ValueKey('filter_chip_products_entry'),
      padding: const EdgeInsets.only(right: 8),
      child: GestureDetector(
        onTap: () => openCommerceShop(context),
        child: Container(
          height: 24,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: isDark
                ? Colors.white.withOpacity(0.06)
                : const Color(0xFFF4F5F7),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            'Products',
            style: GoogleFonts.dmSans(
              fontSize: 12,
              height: 1.0,
              fontWeight: FontWeight.w500,
              color: isDark ? Colors.white70 : const Color(0xFF18181B),
            ),
          ),
        ),
      ),
    );
  }
}

class _OfferSection extends ConsumerWidget {
  final Animation<double> listAnimation;

  const _OfferSection({required this.listAnimation});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasActiveOffer =
        ref.watch(offerProvider.select((s) => s.hasActiveAdminOffer));
    if (!hasActiveOffer) return const SizedBox.shrink();

    final offers = ref.watch(offerProvider.select((s) => s.offers));

    return _SlideFadeTransition(
      animation: listAnimation,
      beginOffset: const Offset(0, 0.04),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 22),
        child: DiscoverOfferCarousel(
          offers: offers,
          onOfferTap: (offer) {
            if (offer.targetType == 'product' && offer.targetProductId != null) {
              openCommerceProduct(context, ref, offer.targetProductId!);
              return;
            }
            if (offer.targetType == 'collection' && offer.eligibleProducts.isNotEmpty) {
              openCommerceShop(
                context,
                title: offer.title,
                productIds: offer.eligibleProducts.map((p) => p.id).toList(),
              );
              return;
            }
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => OfferDetailPage(offer: offer),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _LegacyTrendingSection extends ConsumerWidget {
  final ValueListenable<String> searchQueryNotifier;
  final Set<String> viewedHighlightStoryIds;
  final Future<void> Function(TrendingAuthorGroup) onTapGroup;

  const _LegacyTrendingSection({
    required this.searchQueryNotifier,
    required this.viewedHighlightStoryIds,
    required this.onTapGroup,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final title = ref.watch(
      featureFlagsProvider.select((s) => s.discoverTrendingPostsTitle),
    );
    final selectedCategory =
        ref.watch(discoverChallengesProvider.select((s) => s.selectedCategory));
    final isLoading = ref.watch(storyProvider.select((s) => s.isLoading));
    final friendsPosts = ref.watch(storyProvider.select((s) => s.friendsPosts));
    final discoverPosts =
        ref.watch(storyProvider.select((s) => s.discoverPosts));
    final challengesPosts =
        ref.watch(storyProvider.select((s) => s.challengesPosts));

    final ranked = TrendingHighlightRanker.rank(
      friendsStories: friendsPosts,
      discoverStories: discoverPosts,
      challengeStories: challengesPosts,
      selectedCategory: selectedCategory,
      viewedStoryIds: viewedHighlightStoryIds,
    );

    return ValueListenableBuilder<String>(
      valueListenable: searchQueryNotifier,
      builder: (context, query, _) {
        final groups = query.isEmpty
            ? ranked
            : ranked
                .where((g) => g.displayName.toLowerCase().contains(query))
                .toList(growable: false);
        return TrendingHighlightsStrip(
          title: title,
          groups: groups,
          isLoading: isLoading,
          onTapGroup: onTapGroup,
        );
      },
    );
  }
}

class _DynamicProfileStripSection extends ConsumerWidget {
  final bool isDark;
  final DiscoveryFilter filter;
  final ValueListenable<String> searchQueryNotifier;
  final ValueChanged<DiscoveryProfileItem> onTapProfile;
  final bool tapsEnabled;

  const _DynamicProfileStripSection({
    required this.isDark,
    required this.filter,
    required this.searchQueryNotifier,
    required this.onTapProfile,
    required this.tapsEnabled,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tabContent =
        ref.watch(discoveryProvider.select((s) => s.tabContents[filter.id]));
    final openingUserId =
        ref.watch(discoveryProvider.select((s) => s.openingProfileUserId));
    final isLoading =
        tabContent == null || (tabContent.isLoading && tabContent.isEmpty);
    final error = tabContent?.errorMessage;
    final profiles = tabContent?.profiles ?? const [];

    return ValueListenableBuilder<String>(
      valueListenable: searchQueryNotifier,
      builder: (context, query, _) {
        final filteredProfiles = query.isEmpty
            ? profiles
            : profiles
                .where((p) => p.fullName.toLowerCase().contains(query))
                .toList(growable: false);

        if (error != null && filteredProfiles.isEmpty) {
          return Container(
            height: 140,
            margin: const EdgeInsets.symmetric(horizontal: 16),
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: isDark
                  ? Colors.white.withOpacity(0.04)
                  : const Color(0xFFF5F6F8),
              borderRadius: BorderRadius.circular(16),
            ),
            alignment: Alignment.center,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  error,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.dmSans(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: isDark ? Colors.white70 : Colors.grey[700],
                  ),
                ),
                const SizedBox(height: 10),
                TextButton(
                  onPressed: () =>
                      ref.read(discoveryProvider.notifier).refresh(),
                  child: const Text(
                    'Retry',
                    style: TextStyle(color: Color(0xFF14AE5C)),
                  ),
                ),
              ],
            ),
          );
        }

        return Column(
          children: [
            DiscoveryProfileStrip(
              title: filter.name,
              profiles: filteredProfiles,
              isLoading: isLoading,
              loadingUserId: openingUserId,
              onTapProfile: onTapProfile,
              tapsEnabled: tapsEnabled,
            ),
            if (tabContent?.paginationError case final String message)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  children: [
                    Text(message),
                    TextButton(
                      onPressed: () => ref
                          .read(discoveryProvider.notifier)
                          .loadNextPage(retry: true),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

class _DynamicStorySliverSection extends ConsumerWidget {
  final bool isDark;
  final DiscoveryFilter filter;
  final ValueListenable<String> searchQueryNotifier;
  final Widget Function(bool isDark) loadingBuilder;
  final Widget Function({
    required bool isDark,
    required String message,
    required VoidCallback onRetry,
  }) errorBuilder;
  final Widget Function({
    required bool isDark,
    required IconData icon,
    required String message,
  }) emptyBuilder;

  const _DynamicStorySliverSection({
    required this.isDark,
    required this.filter,
    required this.searchQueryNotifier,
    required this.loadingBuilder,
    required this.errorBuilder,
    required this.emptyBuilder,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tabContent =
        ref.watch(discoveryProvider.select((s) => s.tabContents[filter.id]));
    final isLoading =
        tabContent == null || (tabContent.isLoading && tabContent.isEmpty);
    final error = tabContent?.errorMessage;
    final stories = tabContent?.stories ?? const [];

    return ValueListenableBuilder<String>(
      valueListenable: searchQueryNotifier,
      builder: (context, query, _) {
        final filteredStories = query.isEmpty
            ? stories
            : stories
                .where(
                  (s) =>
                      s.authorName.toLowerCase().contains(query) ||
                      s.caption.toLowerCase().contains(query),
                )
                .toList(growable: false);

        return SliverMainAxisGroup(
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    child: Text(
                      filter.name,
                      style: GoogleFonts.dmSans(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.white : const Color(0xFF18181B),
                        letterSpacing: -0.3,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                ],
              ),
            ),
            if (isLoading)
              SliverToBoxAdapter(child: loadingBuilder(isDark))
            else if (error != null && filteredStories.isEmpty)
              SliverToBoxAdapter(
                child: errorBuilder(
                  isDark: isDark,
                  message: error,
                  onRetry: () => ref.read(discoveryProvider.notifier).refresh(),
                ),
              )
            else if (filteredStories.isEmpty)
              SliverToBoxAdapter(
                child: emptyBuilder(
                  isDark: isDark,
                  icon: Icons.auto_stories_rounded,
                  message: 'No stories available',
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverList.builder(
                  itemCount: filteredStories.length,
                  itemBuilder: (context, index) {
                    final story = filteredStories[index];
                    return StoryCard(
                      key: ValueKey('dyn_story_${story.id}'),
                      post: story,
                      onTapLike: () => ref
                          .read(discoveryProvider.notifier)
                          .toggleStoryLike(story.id),
                      onTapMedia: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => StoryViewerPage(
                              stories: filteredStories,
                              initialIndex: index,
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            if (tabContent?.paginationError case final String message)
              SliverToBoxAdapter(
                child: errorBuilder(
                  isDark: isDark,
                  message: message,
                  onRetry: () => ref
                      .read(discoveryProvider.notifier)
                      .loadNextPage(retry: true),
                ),
              ),
            if (tabContent?.isLoadingMore == true)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Center(
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: Color(0xFF14AE5C),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

const _showLocalMealChallenge = bool.fromEnvironment(
  'SHOW_LOCAL_MEAL_CHALLENGE',
  defaultValue: !kReleaseMode,
);

const _showLocalRunChallenge = bool.fromEnvironment(
  'SHOW_LOCAL_RUN_CHALLENGE',
  defaultValue: !kReleaseMode,
);

List<DiscoverChallenge> _localDiscoverChallenges(String query) {
  final search = query.trim().toLowerCase();
  return [
    if (_showLocalMealChallenge) localMealChallengeCard,
    if (_showLocalRunChallenge) localRunChallengeCard,
  ].where((challenge) =>
      challenge.title.toLowerCase().contains(search) ||
      challenge.description.toLowerCase().contains(search) ||
      challenge.tags.any((tag) => tag.toLowerCase().contains(search))).toList();
}

Widget _localChallengeSliver(
  DiscoverChallenge challenge,
  bool isDark,
  ValueChanged<DiscoverChallenge> onOpenChallenge,
) => SliverToBoxAdapter(
  child: DiscoverChallengeCard(
    key: ValueKey(challenge.id),
    challenge: challenge,
    isDark: isDark,
    showJoinedCount: false,
    margin: const EdgeInsets.only(left: 18, right: 15, bottom: 12),
    onTap: () => onOpenChallenge(challenge),
  ),
);

class _DynamicChallengeSliverSection extends ConsumerWidget {
  final bool isDark;
  final DiscoveryFilter filter;
  final ValueListenable<String> searchQueryNotifier;
  final Widget Function(bool isDark) loadingBuilder;
  final Widget Function({
    required bool isDark,
    required String message,
    required VoidCallback onRetry,
  }) errorBuilder;
  final Widget Function(bool isDark) emptyBuilder;
  final ValueChanged<DiscoverChallenge> onOpenChallenge;

  const _DynamicChallengeSliverSection({
    required this.isDark,
    required this.filter,
    required this.searchQueryNotifier,
    required this.loadingBuilder,
    required this.errorBuilder,
    required this.emptyBuilder,
    required this.onOpenChallenge,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tabContent =
        ref.watch(discoveryProvider.select((s) => s.tabContents[filter.id]));
    final isLoading =
        tabContent == null || (tabContent.isLoading && tabContent.isEmpty);
    final error = tabContent?.errorMessage;
    final challenges = tabContent?.challenges ?? const [];
    final signedIn = ref.watch(walletAccountProvider) != null;

    return ValueListenableBuilder<String>(
      valueListenable: searchQueryNotifier,
      builder: (context, query, _) {
        final local = signedIn ? _localDiscoverChallenges(query) : <DiscoverChallenge>[];
        final filteredChallenges = query.isEmpty
            ? challenges
            : challenges
                .where(
                  (c) =>
                      c.title.toLowerCase().contains(query) ||
                      c.description.toLowerCase().contains(query) ||
                      c.tags.any((t) => t.toLowerCase().contains(query)),
                )
                .toList(growable: false);

        return SliverMainAxisGroup(
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    child: Text(
                      filter.name,
                      style: GoogleFonts.dmSans(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.white : const Color(0xFF18181B),
                        letterSpacing: -0.3,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                ],
              ),
            ),
            for (final challenge in local) _localChallengeSliver(challenge, isDark, onOpenChallenge),
            if (isLoading)
              SliverToBoxAdapter(child: loadingBuilder(isDark))
            else if (error != null && filteredChallenges.isEmpty)
              SliverToBoxAdapter(
                child: errorBuilder(
                  isDark: isDark,
                  message: error,
                  onRetry: () => ref.read(discoveryProvider.notifier).refresh(),
                ),
              )
            else if (filteredChallenges.isNotEmpty)
              SliverList.builder(
                itemCount: filteredChallenges.length,
                itemBuilder: (context, index) {
                  final challenge = filteredChallenges[index];
                  return DiscoverChallengeCard(
                    key: ValueKey('dyn_challenge_${challenge.id}'),
                    challenge: challenge,
                    isDark: isDark,
                    margin: const EdgeInsets.only(
                      left: 18,
                      right: 15,
                      bottom: 12,
                    ),
                    onTap: () => onOpenChallenge(challenge),
                  );
                },
              ),
            if (local.isEmpty && !isLoading && error == null && filteredChallenges.isEmpty)
              SliverToBoxAdapter(child: emptyBuilder(isDark)),
            if (tabContent?.paginationError case final String message)
              SliverToBoxAdapter(
                child: errorBuilder(
                  isDark: isDark,
                  message: message,
                  onRetry: () => ref
                      .read(discoveryProvider.notifier)
                      .loadNextPage(retry: true),
                ),
              ),
            if (tabContent?.isLoadingMore == true)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Center(
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: Color(0xFF14AE5C),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _ChallengesCatalogSliver extends ConsumerWidget {
  final bool isDark;
  final Animation<double> listAnimation;
  final Widget Function(bool isDark) loadingBuilder;
  final Widget Function(bool isDark) emptyBuilder;
  final ValueChanged<DiscoverChallenge> onOpenChallenge;

  const _ChallengesCatalogSliver({
    required this.isDark,
    required this.listAnimation,
    required this.loadingBuilder,
    required this.emptyBuilder,
    required this.onOpenChallenge,
  });

  static List<DiscoverChallenge> _orderForDisplay(
    List<DiscoverChallenge> challenges,
  ) {
    final allDisplayChallenges = [...challenges];
    final snapIdx = allDisplayChallenges.indexWhere(
      (c) => ChallengeTaskConfig.isMealChallenge(c),
    );
    if (snapIdx > 0) {
      final snap = allDisplayChallenges.removeAt(snapIdx);
      allDisplayChallenges.insert(0, snap);
    }
    return allDisplayChallenges;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isLoading =
        ref.watch(discoverChallengesProvider.select((s) => s.isLoading));
    final filteredChallenges = ref.watch(
      discoverChallengesProvider.select((s) => s.filteredChallenges),
    );
    final allDisplayChallenges = _orderForDisplay(filteredChallenges);
    final query = ref.watch(discoverChallengesProvider.select((state) => state.searchQuery));
    final local = ref.watch(walletAccountProvider) != null
        ? _localDiscoverChallenges(query) : <DiscoverChallenge>[];
    final hasLoadError =
        ref.watch(discoverChallengesProvider.select((s) => s.hasLoadError));
    final hasCachedChallenges = ref.watch(
      discoverChallengesProvider.select((s) => s.allChallenges.isNotEmpty),
    );

    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _SlideFadeTransition(
                animation: listAnimation,
                beginOffset: const Offset(0, 0.05),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Text(
                    "Challenges For you",
                    style: GoogleFonts.dmSans(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : const Color(0xFF18181B),
                      letterSpacing: -0.3,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
            ],
          ),
        ),
        for (final challenge in local) _localChallengeSliver(challenge, isDark, onOpenChallenge),
        if (hasLoadError)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    hasCachedChallenges
                        ? 'Couldn’t refresh challenges'
                        : 'Couldn’t load challenges',
                  ),
                  TextButton(
                    onPressed: () => ref
                        .read(discoverChallengesProvider.notifier)
                        .loadChallenges(forceRefresh: true),
                    child: const Text('Retry'),
                  ),
                ],
              ),
            ),
          ),
        if (isLoading && allDisplayChallenges.isEmpty)
          SliverToBoxAdapter(
            child: _SlideFadeTransition(
              animation: listAnimation,
              beginOffset: const Offset(0, 0.08),
              child: loadingBuilder(isDark),
            ),
          )
        else if (local.isEmpty && !hasLoadError && allDisplayChallenges.isEmpty)
          SliverToBoxAdapter(
            child: _SlideFadeTransition(
              animation: listAnimation,
              beginOffset: const Offset(0, 0.08),
              child: emptyBuilder(isDark),
            ),
          )
        else if (allDisplayChallenges.isNotEmpty)
          SliverList.builder(
            itemCount: allDisplayChallenges.length,
            itemBuilder: (context, index) {
              final challenge = allDisplayChallenges[index];
              return DiscoverChallengeCard(
                key: ValueKey('catalog_challenge_${challenge.id}'),
                challenge: challenge,
                isDark: isDark,
                margin: const EdgeInsets.only(
                  left: 18,
                  right: 15,
                  bottom: 12,
                ),
                onTap: () => onOpenChallenge(challenge),
              );
            },
          ),
      ],
    );
  }
}

class _DiscoverWalletPill extends ConsumerWidget {
  const _DiscoverWalletPill({
    required this.isDark,
    required this.onPressed,
  });

  final bool isDark;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final walletAsync = ref.watch(walletBalanceProvider);
    final silverCount = walletAsync.asData?.value?.silver;
    final formattedCount = silverCount != null
        ? NumberFormat.decimalPattern('en_IN').format(silverCount)
        : null;

    return Tooltip(
      message: 'Wallet',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(20),
          child: Ink(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              gradient: MembershipStyle.silverCardGradient,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.28)
                    : const Color(0xFFD1D5DB),
                width: 1,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.08),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const RewardCoinImage.silver(width: 20, height: 20),
                if (formattedCount != null) ...[
                  const SizedBox(width: 6),
                  Text(
                    formattedCount,
                    style: GoogleFonts.dmSans(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF1F2937),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
