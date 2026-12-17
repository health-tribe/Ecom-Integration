import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:image_picker/image_picker.dart';

import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/network/authenticated_cached_image.dart';
import 'package:health_tribe_app/core/services/app_permission_service.dart';
import 'package:health_tribe_app/core/services/nutrition_service.dart';
import 'package:health_tribe_app/features/challenges/domain/models/challenge_task_config.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/domain/models/official_challenge_models.dart';
import 'package:health_tribe_app/features/challenges/domain/models/official_challenge_overview.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/challenge_hold_to_join.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/challenge_offer_summary_card.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/challenge_shared_widgets.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/providers/official_challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/services/official_challenges_service.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/full_camera_screen.dart';
import 'package:health_tribe_app/features/nutrition/presentation/utils/meal_mutation_refresh.dart';
import 'package:health_tribe_app/features/rewards/providers/wallet_provider.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';

import '../../services/klik_meal_widget.dart';
import 'widget_setup_screen.dart';

const localMealChallengeCard = DiscoverChallenge(
  localPromotion: LocalChallengePromotion.meal,
  id: 'local_klik_your_meal',
  title: 'KliK Your Meal',
  description: 'Log your daily meals with KliK.',
  category: 'Nutrition',
  tags: ['Meal', 'KliK', 'Nutrition'],
  duration: '30 days',
  goalValue: '1',
  goalUnit: 'meal',
  goalSuffix: 'per day',
  participantCount: 0,
  assetPath: _mealArtwork,
  cardImageBgColor: '#FFFADF',
);

const _mealArtwork = 'assets/images/klik_challenge.png';
const _mint = Color(0xFFEFFCED);
const _cream = Color(0xFFFFFADF);
const _green = Color(0xFF10AD58);
const _ink = Color(0xFF172820);

class LocalMealChallengePage extends ConsumerStatefulWidget {
  const LocalMealChallengePage({
    super.key,
    required this.accountId,
    this.challengeId,
  });

  final String accountId;
  final String? challengeId;

  @override
  ConsumerState<LocalMealChallengePage> createState() =>
      _LocalMealChallengePageState();
}

class _LocalMealChallengePageState extends ConsumerState<LocalMealChallengePage>
    with WidgetsBindingObserver {
  bool _loadFailed = false;
  bool _loading = true;
  bool _working = false;
  bool _expanded = false;
  bool _hasPendingSync = false;
  String? _resolvedChallengeId;

  // Feeds state: 0 = Following, 1 = Your Activity
  int _feedTab = 1;
  List<StoryPost> _followingPosts = const [];
  int _followingPage = 1;
  bool _followingHasMore = false;
  bool _followingLoading = false;
  String? _followingError;

  List<NutritionMealReceipt> _yourMeals = const [];
  int _yourPage = 1;
  bool _yourHasMore = false;
  bool _yourLoading = false;
  String? _yourError;

  Timer? _midnight;
  int _loadVersion = 0;

  bool get _active =>
      mounted && ref.read(walletAccountProvider) == widget.accountId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scheduleMidnight();
    unawaited(_load(refresh: false));
  }

  @override
  void dispose() {
    _midnight?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _active && !_working) {
      _scheduleMidnight();
      unawaited(_load(refresh: true));
    }
  }

  void _scheduleMidnight() {
    _midnight?.cancel();
    final now = DateTime.now();
    _midnight = Timer(DateTime(now.year, now.month, now.day + 1).difference(now), () {
      if (!_active) return;
      _scheduleMidnight();
      if (!_working) unawaited(_load(refresh: true));
    });
  }

  String? _resolveOfficialChallengeId() {
    final explicit = widget.challengeId?.trim();
    if (explicit != null && OfficialChallengesService.isValidUuid(explicit)) {
      return explicit;
    }

    final officialState = ref.read(officialChallengesProvider);
    for (final enrollment in officialState.enrollments) {
      if (enrollment.isActive &&
          OfficialChallengesService.isValidUuid(enrollment.challengeId) &&
          (enrollment.activitySourceTypes.contains('NUTRITION_DIARY') ||
              ChallengeTaskConfig.isMealText(
                enrollment.challengeId,
                title: enrollment.title,
              ))) {
        return enrollment.challengeId;
      }
    }

    final discoverState = ref.read(discoverChallengesProvider);
    for (final c in discoverState.allChallenges) {
      if (c.localPromotion == null &&
          OfficialChallengesService.isValidUuid(c.id) &&
          ChallengeTaskConfig.isMealChallenge(c)) {
        return c.id;
      }
    }
    return null;
  }

  Future<void> _load({bool refresh = false}) async {
    final version = ++_loadVersion;
    if (!refresh && mounted) {
      setState(() {
        _loading = true;
        _loadFailed = false;
      });
    }
    try {
      var pending = false;
      try {
        await NutritionService.syncPendingDiaryOperations(accountId: widget.accountId);
        pending = await NutritionService.hasPendingGroupedMeals(
          accountId: widget.accountId,
        );
      } catch (_) {}

      final official = ref.read(officialChallengesProvider.notifier);
      await official.loadEnrollments(forceRefresh: refresh);
      if (!_active || version != _loadVersion) return;

      var challengeId = _resolveOfficialChallengeId();
      if (challengeId == null) {
        await ref.read(discoverChallengesProvider.notifier).loadChallenges();
        if (!_active || version != _loadVersion) return;
        challengeId = _resolveOfficialChallengeId();
      }

      if (challengeId != null) {
        await official.loadOverview(challengeId, forceRefresh: refresh);
        if (!_active || version != _loadVersion) return;
        final isJoined = ref.read(officialChallengesProvider).isJoined(challengeId);
        if (isJoined) {
          await Future.wait([
            official.loadProgress(challengeId, forceRefresh: refresh),
            official.loadRewards(challengeId, forceRefresh: refresh),
          ]);
        }
      }

      if (!_active || version != _loadVersion) return;
      final progress = challengeId != null
          ? ref.read(officialChallengesProvider).progressFor(challengeId)
          : null;
      if (progress != null) {
        unawaited(KlikMealWidget.updateFromOfficialProgress(widget.accountId, progress));
      }

      setState(() {
        _resolvedChallengeId = challengeId;
        _hasPendingSync = pending;
        _loading = false;
        _loadFailed = false;
      });

      unawaited(_loadYourActivity(reset: true));
      unawaited(_loadFollowing(reset: true));
    } catch (_) {
      if (!_active || version != _loadVersion) return;
      setState(() {
        _loading = false;
        _loadFailed = _resolvedChallengeId == null;
      });
      if (_resolvedChallengeId != null) {
        _message('Could not refresh your meal challenge.');
      }
    }
  }

  Future<void> _loadYourActivity({bool reset = false}) async {
    if (_yourLoading || !_active) return;
    final nextPage = reset ? 1 : _yourPage + 1;
    setState(() {
      _yourLoading = true;
      if (reset) _yourError = null;
    });
    try {
      final result = await NutritionService.getYourMealActivity(page: nextPage);
      if (!_active) return;
      setState(() {
        _yourMeals = reset ? result.meals : [..._yourMeals, ...result.meals];
        _yourPage = result.page;
        _yourHasMore = result.hasMore;
        _yourLoading = false;
      });
    } catch (_) {
      if (!_active) return;
      setState(() {
        _yourLoading = false;
        _yourError = 'Could not load your meal activity.';
      });
    }
  }

  Future<void> _loadFollowing({bool reset = false}) async {
    if (_followingLoading || !_active) return;
    final nextPage = reset ? 1 : _followingPage + 1;
    setState(() {
      _followingLoading = true;
      if (reset) _followingError = null;
    });
    try {
      final result = await NutritionService.getFollowingMealActivity(page: nextPage);
      if (!_active) return;
      setState(() {
        _followingPosts =
            reset ? result.posts : [..._followingPosts, ...result.posts];
        _followingPage = result.page;
        _followingHasMore = result.hasMore;
        _followingLoading = false;
      });
    } catch (_) {
      if (!_active) return;
      setState(() {
        _followingLoading = false;
        _followingError = 'Could not load following meal posts.';
      });
    }
  }

  Future<void> _retryPendingSync() async {
    if (_working || !_active) return;
    setState(() => _working = true);
    try {
      await NutritionService.syncPendingDiaryOperations(accountId: widget.accountId);
      await refreshAfterConfirmedMealMutation(ref, challengeId: _resolvedChallengeId);
      await _load(refresh: true);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _offerWidget(OfficialChallengeProgress progress) =>
      AddChallengeWidgetPopup.showAfterLocalJoin(
        context,
        accountId: widget.accountId,
        challenge: localMealChallengeCard,
        isActive: () => _active,
        currentValue: progress.completedDays.toDouble(),
        currentDay: progress.currentDay,
        promptId: 'klik_meal_android_widget_v1',
        statusText: progress.isCompleted
            ? 'Challenge complete'
            : _isTodayLogged(progress)
            ? 'Today’s meal logged'
            : 'Log a meal today',
      );

  bool _isTodayLogged(OfficialChallengeProgress? progress) {
    if (progress == null) return false;
    final today = progress.days.where((d) => d.isCurrent).firstOrNull;
    if (today == null) return false;
    if (today.isCompleted) return true;
    final mealSlots = today.activities
        .where((a) => a.sourceType == 'NUTRITION_DIARY')
        .toList();
    if (mealSlots.isNotEmpty) {
      return mealSlots.every((a) => a.isCompleted);
    }
    return today.meals.isNotEmpty;
  }

  NutritionMealType? _nextPendingMealSlot(OfficialChallengeProgress? progress) {
    final today = progress?.days.where((d) => d.isCurrent).firstOrNull;
    if (today == null) return null;
    for (final act in today.activities) {
      if (act.sourceType == 'NUTRITION_DIARY' &&
          !act.isCompleted &&
          act.mealSlot != null &&
          act.mealSlot!.trim().isNotEmpty) {
        return nutritionMealTypeFromValue(act.mealSlot);
      }
    }
    return null;
  }

  void _message(String text) {
    if (_active) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _join() async {
    final challengeId = _resolvedChallengeId;
    if (_working || !_active || challengeId == null) return;
    _loadVersion++;
    setState(() => _working = true);
    var joined = false;
    try {
      await showChallengeSealedFlow(
        context: context,
        onJoin: () async {
          try {
            final res = await ref
                .read(officialChallengesProvider.notifier)
                .joinChallenge(challengeId);
            if (!_active) return false;
            if (res.success || res.alreadyJoined) {
              joined = true;
              await _load(refresh: true);
              return true;
            }
            _message(res.errorMessage ?? 'Could not start the challenge.');
            return false;
          } catch (_) {
            _message('Could not start the challenge. Please try again.');
            return false;
          }
        },
      );
    } finally {
      if (mounted) setState(() => _working = false);
    }
    if (!joined || !_active) return;
    final openCamera = await _sheet<bool>(context, [
      _GreenCard(
        'MEAL CHALLENGE',
        ref.read(officialChallengesProvider).overviewFor(challengeId)?.title ??
            'KliK Your Meal',
        'Challenge joined',
      ),
      const SizedBox(height: 20),
      _heading('Start your first meal'),
      const Text(
        'Take a meal photo and review the AI estimate. After saving, you can add an optional selfie.',
      ),
      const SizedBox(height: 20),
      Builder(
        builder: (sheet) =>
            _button('Open KliK camera', () => Navigator.pop(sheet, true)),
      ),
      Builder(
        builder: (sheet) => TextButton(
          onPressed: () => Navigator.pop(sheet),
          child: const Text('Not now'),
        ),
      ),
    ]);
    if (_active && openCamera == true) await _openMeal();
  }

  Future<void> _openMeal() async {
    final challengeId = _resolvedChallengeId;
    if (_working || !_active || challengeId == null) return;
    final official = ref.read(officialChallengesProvider);
    if (!official.isJoined(challengeId)) return;
    final progress = official.progressFor(challengeId);
    if (progress != null && progress.isCompleted) return;

    NutritionMealReceipt? savedReceipt;
    setState(() => _working = true);
    try {
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => FullCameraScreen(
            returnOnMealLogged: true,
            activeChallengeId: challengeId,
            initialMealType: _nextPendingMealSlot(progress),
            onMealSaved: (receipt) => savedReceipt = receipt,
          ),
        ),
      );
      if (!_active) return;
      await _load(refresh: true);
      final confirmed = savedReceipt;
      if (!_active || confirmed == null || confirmed.isPendingSync) return;

      final rewardText = formatKlikReward(
        totalSilver: confirmed.netSilverAwarded,
        xp: confirmed.netXpAwarded,
      );
      final updatedProgress =
          ref.read(officialChallengesProvider).progressFor(challengeId);
      final takeSelfie = await _sheet<bool>(context, [
        SvgPicture.asset('assets/images/coins_earned.svg', height: 140),
        const SizedBox(height: 16),
        _heading(rewardText.isNotEmpty ? 'Earned: $rewardText' : 'Meal logged!'),
        if (updatedProgress != null)
          Text(
            'Day ${updatedProgress.currentDay} of ${updatedProgress.durationDays}',
          ),
        const SizedBox(height: 20),
        Builder(
          builder: (sheet) =>
              _button('Take a selfie', () => Navigator.pop(sheet, true)),
        ),
        Builder(
          builder: (sheet) => TextButton(
            onPressed: () => Navigator.pop(sheet),
            child: const Text('Skip selfie'),
          ),
        ),
      ]);
      if (!_active) return;
      if (takeSelfie == true) {
        await _openSelfieForMeal(confirmed);
      }
      if (!_active) return;
      if (updatedProgress != null && updatedProgress.completedDays <= 1) {
        await _offerWidget(updatedProgress);
      }
      if (_active && updatedProgress != null && updatedProgress.isCompleted) {
        await _openCompletion(updatedProgress);
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<NutritionMealReceipt?> _openSelfieForMeal(NutritionMealReceipt meal) async {
    if (!_active || meal.isPendingSync) return null;
    final updated = await Navigator.of(context).push<NutritionMealReceipt>(
      MaterialPageRoute(
        builder: (_) => _SelfiePage(
          meal: meal,
          onUpload: (photo) => NutritionService.uploadMealSelfie(
            mealId: meal.mealId,
            imageFile: photo,
          ),
        ),
      ),
    );
    if (updated != null && _active) {
      await _load(refresh: true);
      _message('Selfie saved.');
    }
    return updated;
  }

  Future<void> _openDay(OfficialChallengeDayProgress day) async {
    final challengeId = _resolvedChallengeId;
    if (challengeId == null || day.meals.isEmpty) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _MealDayPage(
          challengeId: challengeId,
          title: 'Day ${day.day}',
          initialMeals: day.meals,
          origin: ModalRoute.of(context),
          onMutated: () => _load(refresh: true),
        ),
      ),
    );
  }

  Future<void> _openMealReceipt(NutritionMealReceipt meal) async {
    final challengeId = _resolvedChallengeId;
    if (challengeId == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _MealDayPage(
          challengeId: challengeId,
          title: meal.date,
          initialMeals: [meal],
          origin: ModalRoute.of(context),
          onMutated: () => _load(refresh: true),
        ),
      ),
    );
  }

  Future<void> _openCompletion(OfficialChallengeProgress progress) {
    final rewards = _resolvedChallengeId != null
        ? ref.read(officialChallengesProvider).rewardsFor(_resolvedChallengeId!)
        : null;
    return Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _RewardsPage(
          progress: progress,
          rewards: rewards,
          origin: ModalRoute.of(context)!,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = ref.watch(walletAccountProvider) == widget.accountId;
    final officialState = ref.watch(officialChallengesProvider);
    final challengeId = _resolvedChallengeId;
    final overview =
        challengeId != null ? officialState.overviewFor(challengeId) : null;
    final progress =
        challengeId != null ? officialState.progressFor(challengeId) : null;
    final rewards =
        challengeId != null ? officialState.rewardsFor(challengeId) : null;

    if (!signedIn || _loading) {
      return _page(
        'Challenge of you',
        headerColor: _cream,
        Center(
          child: !signedIn
              ? const Text('Sign in to view your challenge.')
              : const CircularProgressIndicator(),
        ),
      );
    }

    if (_loadFailed || challengeId == null) {
      return _page(
        'Challenge of you',
        headerColor: _cream,
        Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _loadFailed
                      ? 'Could not load KliK Your Meal.'
                      : 'No active KliK Your Meal challenge is published right now.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                TextButton(
                  onPressed: () => _load(refresh: true),
                  child: const Text('Try again'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final joined = officialState.isJoined(challengeId);
    final durationDays =
        progress?.durationDays ?? overview?.durationDays ?? 30;
    final days = progress?.days ?? const <OfficialChallengeDayProgress>[];
    final todayDone = _isTodayLogged(progress);
    final currentDay = (progress?.currentDay ?? 1).clamp(1, durationDays);
    final firstVisibleDay = 1 + ((currentDay - 1) ~/ 5) * 5;
    final visibleCount = _expanded
        ? durationDays
        : (durationDays - firstVisibleDay + 1).clamp(1, 5);
    final shown = _expanded
        ? List.generate(durationDays, (i) => i + 1)
        : List.generate(visibleCount, (i) => firstVisibleDay + i);

    final slotSummary = _buildSlotSummary(overview, progress);
    final earnedText = rewards != null
        ? formatKlikReward(
            totalSilver: rewards.totalEarnedSilver,
            xp: rewards.totalEarnedXp,
          )
        : '';
    final rewardBadge = earnedText.isNotEmpty ? earnedText : 'Earn HT Rewards';
    final rewardSummary = earnedText.isNotEmpty
        ? earnedText
        : (rewards?.upcomingRewards.isNotEmpty == true
            ? formatKlikReward(
                totalSilver: rewards!.upcomingRewards.first.coinsSilver,
                xp: rewards.upcomingRewards.first.xpAmount,
              )
            : 'Server configured');

    return _page(
      'Challenge of you',
      headerColor: _cream,
      SafeArea(
        top: false,
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            LocalChallengeHero(
              artworkPath: _mealArtwork,
              title: overview?.title ?? progress?.title ?? 'KliK Your Meal',
              description: overview?.description ??
                  progress?.description ??
                  'Log your daily meals with KliK.',
              duration: '$durationDays ${durationDays == 1 ? 'day' : 'days'}',
              goal: slotSummary,
              backgroundColor: _cream,
              badgeColor: _green,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_hasPendingSync) ...[
                    const SizedBox(height: 12),
                    _panel(
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Meal saved on device · Pending sync',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                          TextButton(
                            onPressed: _working ? null : _retryPendingSync,
                            child: const Text('Retry sync'),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  ChallengeOfferSummaryCard(
                    toggleButtonKey: const ValueKey('meal_offer_toggle_button'),
                    expandedPanelKey: const ValueKey('meal_offer_expanded_panel'),
                    ctaButtonKey: const ValueKey('meal_offer_cta_button'),
                    data: ChallengeOfferSummaryData.klikMealOfficial(
                      durationDays: durationDays,
                      slotSummary: slotSummary,
                      rewardBadge: rewardBadge,
                      rewardSummary: rewardSummary,
                      rewardDetail: earnedText.isNotEmpty
                          ? 'Confirmed rewards earned so far: $earnedText'
                          : 'Rewards are awarded by the server upon confirmed meal saves and posts.',
                      ctaLabel: progress?.isCompleted == true
                          ? 'Challenge complete'
                          : !joined
                          ? 'Start challenge'
                          : (progress?.completedDays ?? 0) == 0
                          ? 'Log first meal'
                          : todayDone
                          ? 'Today’s meal logged'
                          : 'Log today’s meal',
                    ),
                    onCtaPressed: _working
                        ? null
                        : !joined
                        ? _join
                        : (progress?.isCompleted == true || todayDone)
                        ? null
                        : _openMeal,
                  ),
                  const SizedBox(height: 22),
                  _heading('Your meal timeline'),
                  const SizedBox(height: 6),
                  Text(
                    days.every((d) => d.meals.isEmpty)
                        ? 'Your logged meals appear here.'
                        : 'Tap a meal photo to view details, retake selfie, or post.',
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF7F8FA),
                      borderRadius: BorderRadius.circular(28),
                    ),
                    child: Column(
                      children: [
                        for (var start = 0; start < shown.length; start += 5)
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (final number in shown.skip(start).take(5))
                                Expanded(
                                  child: _DayCell(
                                    number: number,
                                    day: number <= days.length ? days[number - 1] : null,
                                    current: number == currentDay,
                                    onTap: () {
                                      final day = number <= days.length
                                          ? days[number - 1]
                                          : null;
                                      if (day != null && day.meals.isNotEmpty) {
                                        _openDay(day);
                                      } else if (!joined) {
                                        _message('Hold the button below to join first.');
                                      } else if (number == currentDay && !_working && !todayDone) {
                                        _openMeal();
                                      }
                                    },
                                  ),
                                ),
                              for (var pad = shown.skip(start).take(5).length; pad < 5; pad++)
                                const Expanded(child: SizedBox.shrink()),
                            ],
                          ),
                        if (durationDays > 5)
                          Align(
                            alignment: Alignment.centerRight,
                            child: IconButton(
                              tooltip: _expanded
                                  ? 'Collapse timeline'
                                  : 'Expand timeline',
                              onPressed: () => setState(() => _expanded = !_expanded),
                              icon: Icon(
                                _expanded ? Icons.expand_less : Icons.expand_more,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (joined && progress != null) ...[
                    const SizedBox(height: 16),
                    _GreenCard(
                      'CHALLENGE STATUS',
                      '${progress.completedDays} / $durationDays ${durationDays == 1 ? 'day' : 'days'}',
                      earnedText.isNotEmpty
                          ? earnedText
                          : 'Streak: ${progress.currentStreak} ${progress.currentStreak == 1 ? 'day' : 'days'}',
                    ),
                  ],
                  const SizedBox(height: 22),
                  _buildFeedsSection(),
                ],
              ),
            ),
          ],
        ),
      ),
      bottom: !joined
          ? ChallengeHoldToJoinButton(
              buttonKey: const ValueKey('local_meal_hold'),
              onHoldComplete: _working ? null : _join,
              label: 'Hold to start challenge',
            )
          : todayDone && progress?.isCompleted != true
          ? null
          : Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
              child: _button(
                progress?.isCompleted == true
                    ? 'View challenge results'
                    : (progress?.completedDays ?? 0) == 0
                    ? 'Log First Meal'
                    : 'Log Next Meal',
                _working
                    ? null
                    : progress?.isCompleted == true
                    ? () => _openCompletion(progress!)
                    : _openMeal,
              ),
            ),
    );
  }

  String _buildSlotSummary(
    OfficialChallengeOverview? overview,
    OfficialChallengeProgress? progress,
  ) {
    final today = progress?.days.where((d) => d.isCurrent).firstOrNull ??
        progress?.days.firstOrNull;
    if (today != null) {
      final slots = today.activities
          .where((a) => a.sourceType == 'NUTRITION_DIARY')
          .map((a) => a.mealSlot?.trim())
          .whereType<String>()
          .where((s) => s.isNotEmpty)
          .toList();
      if (slots.isNotEmpty) {
        return slots.map((s) => nutritionMealTypeFromValue(s).label).join(' · ');
      }
      final count = today.activities
          .where((a) => a.sourceType == 'NUTRITION_DIARY')
          .length;
      if (count > 0) {
        return '$count ${count == 1 ? 'meal' : 'meals'} per day';
      }
    }
    if (overview?.goalValue != null && overview?.goalUnit != null) {
      return '${overview!.goalValue} ${overview.goalUnit} per day';
    }
    return '1 meal per day';
  }

  Widget _buildFeedsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: _button(
                'Following',
                () => setState(() => _feedTab = 0),
                outline: _feedTab != 0,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _button(
                'Your Activity',
                () => setState(() => _feedTab = 1),
                outline: _feedTab != 1,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (_feedTab == 0) _buildFollowingFeed() else _buildYourActivityFeed(),
      ],
    );
  }

  Widget _buildFollowingFeed() {
    if (_followingLoading && _followingPosts.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(20),
          child: CircularProgressIndicator(),
        ),
      );
    }
    if (_followingError != null && _followingPosts.isEmpty) {
      return _panel(
        Column(
          children: [
            Text(_followingError!),
            TextButton(
              onPressed: () => _loadFollowing(reset: true),
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }
    if (_followingPosts.isEmpty) {
      return _panel(
        const Text('No KliK meal posts from people you follow yet.'),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final post in _followingPosts) ...[
          _panel(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  post.authorName,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                if (post.caption.trim().isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(post.caption.trim()),
                ],
                if (post.imageUrls.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: AuthenticatedCachedImage(
                      imageUrl: post.imageUrls.first,
                      height: 180,
                      width: double.infinity,
                      fit: BoxFit.cover,
                      errorWidget: (_, __, ___) => const SizedBox(
                        height: 120,
                        child: Center(child: Icon(Icons.image_outlined)),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (_followingHasMore)
          TextButton(
            onPressed: _followingLoading ? null : () => _loadFollowing(),
            child: Text(_followingLoading ? 'Loading...' : 'Load more'),
          ),
      ],
    );
  }

  Widget _buildYourActivityFeed() {
    if (_yourLoading && _yourMeals.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(20),
          child: CircularProgressIndicator(),
        ),
      );
    }
    if (_yourError != null && _yourMeals.isEmpty) {
      return _panel(
        Column(
          children: [
            Text(_yourError!),
            TextButton(
              onPressed: () => _loadYourActivity(reset: true),
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }
    if (_yourMeals.isEmpty) {
      return _panel(
        const Text('Your saved KliK meals will appear here.'),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final meal in _yourMeals) ...[
          InkWell(
            onTap: () => _openMealReceipt(meal),
            borderRadius: BorderRadius.circular(15),
            child: _panel(
              Row(
                children: [
                  SizedBox(
                    width: 64,
                    height: 64,
                    child: _mealThumbnail(meal.imageUrl, radius: 10),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${meal.mealType.label} · ${meal.date}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF07512D),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          meal.combinedFoodName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${meal.totals.calories.round()} kcal · ${meal.postStatus}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (_yourHasMore)
          TextButton(
            onPressed: _yourLoading ? null : () => _loadYourActivity(),
            child: Text(_yourLoading ? 'Loading...' : 'Load more'),
          ),
      ],
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.number,
    this.day,
    required this.current,
    this.onTap,
  });

  final int number;
  final OfficialChallengeDayProgress? day;
  final bool current;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final currentDay = day;
    final meals = currentDay?.meals ?? const <NutritionMealReceipt>[];
    final hasMeal = meals.isNotEmpty;
    final multiSlot = (currentDay?.totalActivities ?? 0) > 1;
    return InkWell(
      key: ValueKey('local_meal_day_$number'),
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Column(
          children: [
            SizedBox(
              width: 44,
              height: 65,
              child: !hasMeal
                  ? SvgPicture.asset(
                      current || (currentDay?.isCurrent ?? false)
                          ? 'assets/images/currentDay_challenge_icon.svg'
                          : 'assets/images/challenge_missed.svg',
                    )
                  : Stack(
                      alignment: Alignment.topCenter,
                      children: [
                        Positioned(
                          bottom: 2,
                          child: _mealThumbnail(
                            meals.first.imageUrl,
                            width: 32,
                            height: 28,
                            radius: 4,
                          ),
                        ),
                        IgnorePointer(
                          child: SvgPicture.string(
                            kChallengeCompletedCharacterSvg,
                            width: 32,
                            height: 63,
                          ),
                        ),
                      ],
                    ),
            ),
            const SizedBox(height: 5),
            Text(
              multiSlot && currentDay != null
                  ? 'Day $number (${currentDay.completedActivities}/${currentDay.totalActivities})'
                  : 'Day $number',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }
}

class _SelfiePage extends StatefulWidget {
  const _SelfiePage({
    required this.meal,
    required this.onUpload,
  });
  final NutritionMealReceipt meal;
  final Future<NutritionMealReceipt> Function(File) onUpload;

  @override
  State<_SelfiePage> createState() => _SelfiePageState();
}

class _SelfiePageState extends State<_SelfiePage> {
  final _picker = ImagePicker();
  File? _image;
  bool _working = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_capture());
    });
  }

  Future<void> _capture() async {
    if (_working) return;
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      if (!await AppPermissionService.requestCamera()) {
        if (mounted) setState(() => _error = 'Allow camera access in Settings and try again.');
        return;
      }
      if (!mounted) return;
      final image = await _picker.pickImage(
        source: ImageSource.camera,
        preferredCameraDevice: CameraDevice.front,
        imageQuality: 85,
      );
      if (mounted && image != null) setState(() => _image = File(image.path));
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Camera could not open. Check permission and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _saveSelfie(File photo) async {
    if (_working) return;
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      final updated = await widget.onUpload(photo);
      if (mounted) Navigator.pop(context, updated);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Could not upload your selfie. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final photo = _image;
    final meal = widget.meal;
    return _page(
      photo == null ? 'KLiK selfie' : 'Review your selfie',
      ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (photo == null) ...[
            _heading('Take a selfie'),
            const Text('Keep your face and meal in frame.'),
            const SizedBox(height: 16),
            _button('Open front camera', _working ? null : _capture),
            TextButton(
              onPressed: _working ? null : () => Navigator.pop(context),
              child: const Text('Skip selfie'),
            ),
          ] else ...[
            Text('${meal.date} · KLIK YOUR MEAL'),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Image.file(photo, height: 310, fit: BoxFit.cover),
            ),
            const SizedBox(height: 14),
            _panel(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _heading('Meal summary'),
                  Text(
                    '${meal.mealType.label} · ${meal.items.length} items · ${meal.totals.calories.round()} kcal',
                  ),
                  const Text(
                    'Selfie stays private until you explicitly choose to post.',
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            _button('Save Selfie', _working ? null : () => _saveSelfie(photo)),
            const SizedBox(height: 8),
            _button('Retake selfie', _working ? null : _capture, outline: true),
          ],
          if (_error case final error?) ...[
            const SizedBox(height: 12),
            Text(error, style: const TextStyle(color: Colors.redAccent)),
          ],
        ],
      ),
    );
  }
}

class _MealDayPage extends ConsumerStatefulWidget {
  const _MealDayPage({
    required this.challengeId,
    required this.title,
    required this.initialMeals,
    this.origin,
    this.onMutated,
  });

  final String challengeId;
  final String title;
  final List<NutritionMealReceipt> initialMeals;
  final Route<dynamic>? origin;
  final Future<void> Function()? onMutated;

  @override
  ConsumerState<_MealDayPage> createState() => _MealDayPageState();
}

class _MealDayPageState extends ConsumerState<_MealDayPage> {
  late List<NutritionMealReceipt> _meals = List.of(widget.initialMeals);
  bool _posting = false;

  Future<void> _takeOrRetakeSelfie(int index) async {
    final meal = _meals[index];
    final updated = await Navigator.of(context).push<NutritionMealReceipt>(
      MaterialPageRoute(
        builder: (_) => _SelfiePage(
          meal: meal,
          onUpload: (photo) => NutritionService.uploadMealSelfie(
            mealId: meal.mealId,
            imageFile: photo,
          ),
        ),
      ),
    );
    if (updated != null && mounted) {
      setState(() => _meals[index] = updated);
      await widget.onMutated?.call();
    }
  }

  Future<void> _postMeal(int index) async {
    if (_posting) return;
    final meal = _meals[index];
    final captionCtrl = TextEditingController(
      text: 'Logged ${meal.combinedFoodName}! #KliKYourMeal',
    );
    var audience = 'friends';

    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              16,
              20,
              MediaQuery.of(ctx).viewInsets.bottom + 20,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _heading('Post to Circle'),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: audience,
                  decoration: const InputDecoration(
                    labelText: 'Audience',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'friends', child: Text('Friends')),
                    DropdownMenuItem(value: 'challenges', child: Text('Challenges')),
                    DropdownMenuItem(value: 'discover', child: Text('Discover')),
                  ],
                  onChanged: (v) {
                    if (v != null) setSheetState(() => audience = v);
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: captionCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Caption (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                _button('Publish Post', () => Navigator.pop(ctx, true)),
              ],
            ),
          ),
        ),
      ),
    );

    if (confirmed != true || !mounted) return;
    setState(() => _posting = true);
    try {
      final updated = await NutritionService.postMealToChallenge(
        mealId: meal.mealId,
        challengeId: widget.challengeId,
        audience: audience,
        caption: captionCtrl.text.trim(),
      );
      if (!mounted) return;
      setState(() => _meals[index] = updated);
      await refreshAfterConfirmedMealMutation(ref, challengeId: widget.challengeId);
      await widget.onMutated?.call();
      if (!mounted) return;
      final bonusText = formatKlikReward(
        totalSilver: updated.netSilverAwarded,
        xp: updated.netXpAwarded,
      );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            bonusText.isNotEmpty ? 'Posted! Confirmed: $bonusText' : 'Posted!',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not post meal: $e')),
      );
    } finally {
      if (mounted) setState(() => _posting = false);
    }
  }

  @override
  Widget build(BuildContext context) => _page(
    'Previous meals',
    ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text('KLIK YOUR MEAL · YOUR PHOTO COLLAGE'),
        const SizedBox(height: 14),
        for (var i = 0; i < _meals.length; i++) ...[
          _buildMealCard(context, i, _meals[i]),
          const SizedBox(height: 14),
        ],
        _button(
          'Back to challenge',
          () => Navigator.pop(context),
          outline: true,
        ),
      ],
    ),
  );

  Widget _buildMealCard(
    BuildContext context,
    int index,
    NutritionMealReceipt meal,
  ) {
    final rewardText = formatKlikReward(
      totalSilver: meal.netSilverAwarded,
      xp: meal.netXpAwarded,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _heading('${widget.title} · ${meal.mealType.label}'),
              const SizedBox(height: 6),
              Text(
                meal.combinedFoodName,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              Text(
                '${meal.items.length} ${meal.items.length == 1 ? 'item' : 'items'}'
                ' · ${meal.totals.calories.round()} kcal',
              ),
              for (final item in meal.items)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    '• ${item.name}'
                    '${item.servingDescription != null ? ' (${item.servingDescription})' : ''}'
                    ' · ${item.calories.round()} kcal',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              const SizedBox(height: 10),
              if (meal.selfieUrl case final selfie?) ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _collagePhoto(
                        context, meal.imageUrl, 'Meal photo', meal: meal,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _collagePhoto(context, selfie, 'Meal selfie'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (!meal.isPendingSync) ...[
                  Row(
                    children: [
                      Expanded(
                        child: _button(
                          'Retake selfie',
                          () => _takeOrRetakeSelfie(index),
                          outline: true,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: meal.isPosted
                            ? _button('Posted', null, outline: true)
                            : _button(
                                _posting ? 'Posting...' : 'Post',
                                _posting ? null : () => _postMeal(index),
                              ),
                      ),
                    ],
                  ),
                ],
              ] else ...[
                _historyPhoto(context, meal.imageUrl, 'Meal photo', meal: meal),
                if (!meal.isPendingSync) ...[
                  const SizedBox(height: 12),
                  _button(
                    'Take selfie',
                    () => _takeOrRetakeSelfie(index),
                    outline: true,
                  ),
                ],
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        _panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _heading('Confirmed rewards'),
              _Amount(
                'Status',
                meal.isPendingSync
                    ? 'Pending sync'
                    : rewardText.isNotEmpty
                    ? rewardText
                    : 'No reward claimed',
              ),
              for (final claim in meal.rewardClaims)
                _Amount(
                  claim.rewardCode,
                  claim.isReversed
                      ? 'Reversed'
                      : formatKlikReward(
                          totalSilver: claim.netCoins,
                          xp: claim.netXp,
                        ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _collagePhoto(
    BuildContext context,
    String? url,
    String label, {
    NutritionMealReceipt? meal,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(label),
      const SizedBox(height: 6),
      _historyPhoto(context, url, label, meal: meal, height: 145),
    ],
  );
}

class _RewardsPage extends StatelessWidget {
  const _RewardsPage({
    required this.progress,
    required this.rewards,
    required this.origin,
  });

  final Route<dynamic> origin;
  final OfficialChallengeProgress progress;
  final OfficialChallengeRewards? rewards;

  @override
  Widget build(BuildContext context) {
    final earnedText = rewards != null
        ? formatKlikReward(
            totalSilver: rewards!.totalEarnedSilver,
            xp: rewards!.totalEarnedXp,
          )
        : '';
    return _page(
      'Challenge complete',
      ListView(
        padding: const EdgeInsets.all(20),
        children: [
          _GreenCard(
            'CHALLENGE COMPLETE',
            '${progress.completedDays} / ${progress.durationDays} days',
            earnedText.isNotEmpty ? earnedText : 'Challenge completed.',
          ),
          const SizedBox(height: 16),
          _panel(
            Column(
              children: [
                _Amount('Total earned', earnedText.isNotEmpty ? earnedText : '—'),
                for (final claim in rewards?.earnedClaims ?? const <OfficialChallengeRewardClaim>[])
                  _Amount(
                    claim.rewardName,
                    formatKlikReward(
                      totalSilver: claim.coinsAwarded,
                      xp: claim.xpAwarded,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
      bottom: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
        child: _button('View meal timeline', () => Navigator.pop(context), outline: true),
      ),
    );
  }
}

Widget _page(
  String title,
  Widget content, {
  Widget? bottom,
  Color headerColor = _mint,
}) => Scaffold(
  backgroundColor: _mint,
  appBar: AppBar(
    title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
    foregroundColor: _ink,
    backgroundColor: headerColor,
    systemOverlayStyle: headerColor == _cream
        ? SystemUiOverlayStyle.dark
        : null,
    scrolledUnderElevation: 0,
  ),
  body: DefaultTextStyle.merge(
    style: const TextStyle(color: _ink),
    child: content,
  ),
  bottomNavigationBar: bottom == null
      ? null
      : SafeArea(top: false, child: bottom),
);

Future<T?> _sheet<T>(BuildContext context, List<Widget> children) =>
    showModalBottomSheet<T>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      builder: (_) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
          child: DefaultTextStyle.merge(
            style: const TextStyle(color: _ink),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          ),
        ),
      ),
    );

Widget _heading(String text) => Text(
  text,
  style: const TextStyle(
    color: _ink,
    fontSize: 22,
    fontWeight: FontWeight.w800,
  ),
);

Widget _button(String label, VoidCallback? onPressed, {bool outline = false}) =>
    SizedBox(
      width: double.infinity,
      child: FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: outline ? Colors.white : _green,
          foregroundColor: outline ? _ink : Colors.white,
          minimumSize: const Size(0, 50),
          side: outline ? const BorderSide(color: Color(0xFFD2E3D6)) : null,
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
        onPressed: onPressed,
        child: Text(label, textAlign: TextAlign.center),
      ),
    );

Widget _panel(Widget child) => Container(
  padding: const EdgeInsets.all(16),
  decoration: BoxDecoration(
    color: Colors.white,
    border: Border.all(color: const Color(0xFFD2E3D6)),
    borderRadius: BorderRadius.circular(15),
  ),
  child: child,
);

class _MealHistoryMacros extends StatelessWidget {
  const _MealHistoryMacros({required this.totals, this.compact = false});

  final NutritionMealTotals totals;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final macros = {
      'Protein': totals.protein.round(),
      'Carbs': totals.carbs.round(),
      'Fat': totals.fat.round(),
      'Fiber': totals.fiber.round(),
    };
    final labels = ['PRO', 'CARB', 'FAT', 'FIBR'];
    final colors = [
      const Color(0xFFB45400),
      const Color(0xFF08734D),
      const Color(0xFF7939BF),
      const Color(0xFF075CC9),
    ];
    final entries = macros.entries.toList();
    Widget card(int index) {
      final entry = entries[index];
      return Container(
        margin: const EdgeInsets.all(2),
        padding: EdgeInsets.all(compact ? 4 : 8),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: .90),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                compact ? labels[index] : entry.key,
                style: TextStyle(
                  color: colors[index],
                  fontSize: compact ? 9 : 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                '${entry.value} g',
                style: TextStyle(
                  color: _ink,
                  fontSize: compact ? 11 : 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var start = 0; start < 4; start += compact ? 2 : 4)
          Row(
            children: [
              for (var i = start; i < start + (compact ? 2 : 4); i++)
                Expanded(child: card(i)),
            ],
          ),
      ],
    );
  }
}

Widget _historyPhoto(
  BuildContext context,
  String? url,
  String label, {
  NutritionMealReceipt? meal,
  double height = 210,
}) {
  final borderRadius = BorderRadius.circular(12);
  return Material(
    borderRadius: borderRadius,
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: () => Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => Scaffold(
            backgroundColor: Colors.black,
            appBar: AppBar(
              title: Text(label),
              backgroundColor: Colors.black,
              foregroundColor: Colors.white,
            ),
            body: SafeArea(
              child: InteractiveViewer(
                maxScale: 4,
                child: Center(
                  child: _photoWithMacros(
                    _mealThumbnail(url, fit: BoxFit.contain, radius: 0),
                    meal,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      child: Semantics(
        label: 'View $label',
        child: _photoWithMacros(
          _mealThumbnail(url, height: height),
          meal,
          compact: height < 180,
        ),
      ),
    ),
  );
}

Widget _photoWithMacros(
  Widget photo,
  NutritionMealReceipt? meal, {
  bool compact = false,
}) => Stack(
  alignment: Alignment.bottomCenter,
  children: [
    photo,
    if (meal != null)
      Positioned(
        left: 4,
        right: 4,
        bottom: 6,
        child: _MealHistoryMacros(totals: meal.totals, compact: compact),
      ),
  ],
);

Widget _mealThumbnail(
  String? url, {
  double width = double.infinity,
  double? height,
  double radius = 12,
  BoxFit fit = BoxFit.cover,
}) {
  Widget fallback() => Container(
    color: const Color(0xFFD2E3D6),
    width: width,
    height: height,
    alignment: Alignment.center,
    child: const Icon(Icons.image_outlined),
  );

  final trimmed = url?.trim();
  if (trimmed == null || trimmed.isEmpty) return fallback();

  final Widget child = trimmed.startsWith('http')
      ? AuthenticatedCachedImage(
          imageUrl: trimmed,
          width: width,
          height: height,
          fit: fit,
          placeholder: (_, __) => fallback(),
          errorWidget: (_, __, ___) => fallback(),
        )
      : Image.file(
          File(trimmed),
          width: width,
          height: height,
          fit: fit,
          errorBuilder: (_, __, ___) => fallback(),
        );

  return ClipRRect(
    borderRadius: BorderRadius.circular(radius),
    child: child,
  );
}

class _GreenCard extends StatelessWidget {
  const _GreenCard(this.label, this.title, this.subtitle);
  final String label;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: _green,
      borderRadius: BorderRadius.circular(16),
    ),
    child: DefaultTextStyle.merge(
      style: const TextStyle(color: Colors.white),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 5),
          Text(
            title,
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 3),
          Text(subtitle),
        ],
      ),
    ),
  );
}

class _Amount extends StatelessWidget {
  const _Amount(this.label, this.amount);
  final String label;
  final String amount;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(label, style: const TextStyle(color: _ink)),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            amount,
            textAlign: TextAlign.end,
            style: const TextStyle(
              color: Color(0xFF07512D),
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    ),
  );
}
