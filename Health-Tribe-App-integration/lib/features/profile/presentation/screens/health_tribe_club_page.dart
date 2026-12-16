import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/activity_steps_service.dart';
import 'package:health_tribe_app/core/services/health_sync_service.dart';
import 'package:health_tribe_app/core/services/nutrition_service.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_experience.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';
import 'package:health_tribe_app/features/discover/presentation/screens/discover_page.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/nutritionpage.dart';
import 'package:health_tribe_app/features/profile/domain/membership_state.dart';
import 'package:health_tribe_app/features/profile/presentation/screens/profile_edit_page.dart';
import 'package:health_tribe_app/features/profile/presentation/screens/silver_club_profile_screen.dart';
import 'package:health_tribe_app/features/profile/presentation/screens/whey_reward_details_page.dart';
import 'package:health_tribe_app/features/profile/presentation/widgets/basic_membership_claim_sheet.dart';
import 'package:health_tribe_app/features/profile/providers/membership_provider.dart';
import 'package:health_tribe_app/features/rewards/models/wallet_balance.dart';
import 'package:health_tribe_app/features/rewards/providers/silver_club_rewards_provider.dart';
import 'package:health_tribe_app/features/rewards/providers/wallet_provider.dart';
import 'package:health_tribe_app/features/rewards/screens/wallet_activity_screen.dart';
import 'package:health_tribe_app/features/rewards/widgets/wallet/club_wallet_card.dart';

enum ClubMembershipTask {
  completeProfile,
  logMeal,
  connectHealthApp,
  joinMealChallenge,
}

/// Full Health Tribe Club screen with Silver/Gold tier cards, coins panel,
/// four membership tasks, and the whey reward card.
class HealthTribeClubPage extends ConsumerStatefulWidget {
  const HealthTribeClubPage({
    super.key,
    this.reward = const ClubWheyReward(),
    this.onClaimMembership,
    this.onTaskPressed,
    this.onCoinsPressed,
    this.onSelectProfileTab,
  });

  final ClubWheyReward reward;
  final VoidCallback? onClaimMembership;
  final ValueChanged<ClubMembershipTask>? onTaskPressed;
  final VoidCallback? onCoinsPressed;
  final ValueChanged<int>? onSelectProfileTab;

  @override
  ConsumerState<HealthTribeClubPage> createState() =>
      _HealthTribeClubPageState();
}

class _HealthTribeClubPageState extends ConsumerState<HealthTribeClubPage>
    with WidgetsBindingObserver {
  void _openReward() {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => WheyRewardDetailsPage(reward: widget.reward),
      ),
    );
  }

  Future<void> _showCoins([WalletCoin? coin]) async {
    final handler = widget.onCoinsPressed;
    if (handler != null) {
      handler();
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => WalletActivityScreen(coin: coin)),
    );
    if (mounted) ref.invalidate(walletBalanceProvider);
  }

  Future<void> _handleClaim() async {
    if (_claimInProgress ||
        !ref.read(profileMembershipProvider).canClaimSilver) {
      return;
    }
    final customHandler = widget.onClaimMembership;
    if (customHandler != null) {
      customHandler();
      return;
    }
    _claimInProgress = true;
    try {
      await claimBasicMembership(
        context: context,
        ref: ref,
        onClaimed: _refreshProgress,
      );
    } finally {
      _claimInProgress = false;
    }
  }

  bool _claimInProgress = false;
  bool _inviteScheduled = false;
  bool _connectingHealth = false;
  Timer? _rewardRetry;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_refreshProgress());
    });
  }

  @override
  void dispose() {
    _rewardRetry?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refreshProgress());
  }

  void _scheduleInvitation(ProfileMembershipState membership) {
    if (_inviteScheduled ||
        !membership.isLoaded ||
        membership.isClaimed ||
        membership.hasSeenSilverInvite) {
      return;
    }
    _inviteScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final current = ref.read(profileMembershipProvider);
      if (current.isClaimed || current.hasSeenSilverInvite) {
        return;
      }
      unawaited(ref.read(profileMembershipProvider.notifier).markSilverInviteSeen());
      final start = await showBasicMembershipClaimSheet(context);
      if (mounted && start) await _handleClaim();
    });
  }

  DiscoverChallenge? _mealChallenge(List<DiscoverChallenge> challenges) {
    final days = widget.reward.days;
    final duration = RegExp('\\b$days[ -]?day', caseSensitive: false);
    DiscoverChallenge? available;
    DiscoverChallenge? anyJoinedMeal;
    for (final challenge in challenges) {
      if (!challenge.title.toLowerCase().contains('meal')) continue;
      if (challenge.isJoined) anyJoinedMeal ??= challenge;
      if (challenge.overview?.durationDays != days &&
          !duration.hasMatch(challenge.duration) &&
          !duration.hasMatch(challenge.title)) {
        continue;
      }
      if (challenge.isJoined) return challenge;
      available ??= challenge;
    }
    return anyJoinedMeal ?? available;
  }

  Future<bool> _hasLoggedMeal() async {
    try {
      final cached = await NutritionService.getAllCachedDailyCalories();
      if (cached.values.any((calories) => calories > 0)) return true;
    } catch (_) {
      // A missing local cache can still be recovered from the diary.
    }
    final diary = await NutritionService.getDiary(DateTime.now());
    return diary.values.any((entries) => entries.isNotEmpty);
  }

  Future<bool?> _checkTask(Future<bool> Function() check) async {
    try {
      return await check();
    } catch (_) {
      return null;
    }
  }

  Future<void> _syncRewards({Set<String> completed = const {}}) async {
    final account = ref.read(walletAccountProvider);
    if (account == null) return;
    final membership = ref.read(profileMembershipProvider);
    if (!membership.isLoaded) return;
    final confirmed = await ref.read(silverClubRewardsProvider.notifier).sync(
      claimBadge: membership.isClaimed,
      completed: completed,
    );
    if (!mounted || ref.read(walletAccountProvider) != account) return;
    final rewards = ref.read(silverClubRewardsProvider);
    _rewardRetry?.cancel();
    if (rewards.pending.isNotEmpty || rewards.hasSyncError) {
      _rewardRetry = Timer(const Duration(seconds: 45), () {
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          unawaited(_refreshProgress());
        }
      });
    }
    final current = ref.read(profileMembershipProvider);
    if (confirmed && current.canClaimSilver) {
      await ref.read(profileMembershipProvider.notifier).claimSilverBadge();
    }
  }

  Future<bool> _claimTask(String taskId) async {
    final account = ref.read(walletAccountProvider);
    if (account == null) return false;
    await _syncRewards(completed: {taskId});
    return mounted &&
        ref.read(walletAccountProvider) == account &&
        ref.read(silverClubRewardsProvider).credited.contains(taskId);
  }

  Future<bool> _checkHealthConnection() async {
    final health = HealthSyncService.instance;
    final connected = await health.isConnected();
    if (!connected) return false;
    if (ref.read(silverClubRewardsProvider).credited.contains('connect_health')) {
      return true;
    }
    final summary = await health.fetchTodaySummary();
    if (summary.hasSteps) {
      await ActivityStepsService.instance.syncDailySteps(
        steps: summary.steps,
        triggerProgressRefresh: false,
      );
    }
    return true;
  }

  Future<void> _refreshProgress() async {
    final auth = ref.read(authProvider);
    if (!auth.isLoggedIn) return;
    final account = ref.read(walletAccountProvider);
    final membership = ref.read(profileMembershipProvider);
    if (account == null || !membership.isLoaded) return;
    if (!membership.isClaimed) {
      await _syncRewards();
      if (!mounted || ref.read(walletAccountProvider) != account ||
          !ref.read(profileMembershipProvider).isClaimed) return;
    }
    final checks = Future.wait<bool?>([
      _checkTask(_hasLoggedMeal),
      _checkTask(_checkHealthConnection),
    ]);
    try {
      await ref.read(discoverChallengesProvider.notifier).loadChallenges();
    } catch (_) {
      // The other milestones can still be checked when discovery is unavailable.
    }
    final results = await checks;
    if (!mounted || ref.read(walletAccountProvider) != account) return;
    final challenge = _mealChallenge(ref.read(discoverChallengesProvider).allChallenges);
    ref.read(profileMembershipProvider.notifier).syncContext(
      hasCompletedProfile: auth.hasProfileName ? true : null,
      hasLoggedMeal: results[0] == true ? true : null,
      hasConnectedHealth: results[1],
      hasJoinedMealChallenge: challenge?.isJoined,
      mealChallengeId: challenge?.id,
    );
    await _syncRewards();
  }

  Future<void> _handleTaskTap(ClubMembershipTask task) async {
    final customHandler = widget.onTaskPressed;
    if (customHandler != null) {
      customHandler(task);
      return;
    }
    switch (task) {
      case ClubMembershipTask.completeProfile:
        final auth = ref.read(authProvider);
        final profile = auth.profile ?? const <String, dynamic>{};
        await Navigator.of(context).push<bool>(
          MaterialPageRoute<bool>(
            builder: (_) => ProfileEditPage(
              initialName: auth.displayName,
              initialAvatarUrl: profile['avatar_url']?.toString() ?? '',
              initialBio:
                  (profile['bio'] ?? profile['caption'] ?? '').toString(),
            ),
          ),
        );
      case ClubMembershipTask.logMeal:
        await Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => const NutritionScannerScreen(initialView: AppView.diary),
          ),
        );
      case ClubMembershipTask.connectHealthApp:
        if (_connectingHealth) return;
        _connectingHealth = true;
        final granted = await _checkTask(HealthSyncService.instance.requestPermissions);
        _connectingHealth = false;
        if (!mounted) return;
        if (granted != true) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Allow access in your health app to complete this step.')),
          );
        }
      case ClubMembershipTask.joinMealChallenge:
        final challenge = _mealChallenge(ref.read(discoverChallengesProvider).allChallenges);
        await Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => challenge == null
                ? const DiscoverPage(showBackButton: true)
                : buildChallengeExperience(challenge: challenge),
          ),
        );
    }
    if (mounted) {
      ref.invalidate(silverClubMilestonesProvider);
      await _refreshProgress();
    }
  }

  @override
  Widget build(BuildContext context) {
    final membership = ref.watch(profileMembershipProvider);
    final rewards = ref.watch(silverClubRewardsProvider);
    final reward = widget.reward;
    _scheduleInvitation(membership);

    ref.listen(authProvider.select((auth) => (auth.isLoggedIn, auth.hasProfileName)),
        (_, next) {
      if (next.$1) unawaited(_refreshProgress());
    });

    ref.listen(profileMembershipProvider.select((state) => state.isLoaded),
        (_, isLoaded) {
      if (isLoaded) unawaited(_refreshProgress());
    });

    if (membership.isClaimed) {
      const descriptions = {
        MembershipTaskDestination.editProfile: ('All set', 'Profile', ClubMembershipTask.completeProfile),
        MembershipTaskDestination.logMeal: ('First bite', 'First meal', ClubMembershipTask.logMeal),
        MembershipTaskDestination.connectHealth: ('In sync', 'Health app', ClubMembershipTask.connectHealthApp),
        MembershipTaskDestination.challenge: ('Challenger', 'Joined', ClubMembershipTask.joinMealChallenge),
      };
      return SilverClubProfileScreen(
        silverActive: membership.tier == ProfileMembershipTier.silver,
        tasks: [
          for (final task in membership.tasks)
            (
              id: task.id,
              title: task.title,
              badge: descriptions[task.destination]!.$1,
              detail: descriptions[task.destination]!.$2,
              reward: task.rewardLabel,
              coins: silverClubTaskCoins[task.id] ?? 0,
              icon: task.icon,
              completed: task.isCompleted ||
                  rewards.credited.contains(task.id) ||
                  rewards.pending.contains(task.id),
              claimed: rewards.credited.contains(task.id),
              onTap: () => _handleTaskTap(descriptions[task.destination]!.$3),
            ),
        ],
        reward: reward,
        onOpenWallet: _showCoins,
        onContinueMeal: () => _handleTaskTap(ClubMembershipTask.joinMealChallenge),
        onLogMeal: () => _handleTaskTap(ClubMembershipTask.logMeal),
        onViewReward: _openReward,
        onSync: _refreshProgress,
        onClaimTask: _claimTask,
      );
    }

    return ClubScreen(
      title: 'Health Tribe Club',
      horizontalPadding: 18,
      topGap: 20,
      bottomGap: 12,
      translucentBack: true,
      footer: ClubPrimaryButton(
        label: membership.isClaiming
            ? 'Activating…'
            : 'Claim Basic Membership for free',
        onPressed: membership.canClaimSilver ? _handleClaim : null,
        metallic: true,
      ),
      children: [
          const _DarkPanel(
            endColor: Color(0xFF222730),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Basic Membership',
                  style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
                ),
                SizedBox(height: 8),
                Text(
                  'Claim your free Basic Membership to unlock four ways to earn '
                  'Silver Coins.',
                  style: TextStyle(color: _muted),
                ),
              ],
            ),
          ),
        const SizedBox(height: 16),
        ClubWalletCard(onActivityTap: _showCoins),
        const SizedBox(height: 26),
        const _SectionRule(label: 'A LITTLE EXTRA'),
        const SizedBox(height: 21),
        _WheyChallengeCard(reward: reward, onPressed: _openReward),
        const SizedBox(height: 27),
        const _SectionRule(label: 'YOUR NEXT TIER'),
        const SizedBox(height: 21),
        _ClubTierCard(
          finish: _gold,
          title: 'Consistent',
          badgeLabel: membership.tier == ProfileMembershipTier.gold
              ? 'Earned'
              : 'Earn',
          headline: '3 months AI tracking',
          lines: const ['Earn exclusive upgrade, by\nshowing up'],
          minHeight: 254,
        ),
        const SizedBox(height: 25),
        const Divider(height: 1, color: Color(0xFF27292F)),
        const SizedBox(height: 21),
        Center(child: _ClubArt(bytes: _crownBytes, width: 53, height: 53)),
        const SizedBox(height: 11),
        const Text(
          'EXPERIENCE EXCLUSIVE HEALTH',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: _muted,
            fontSize: 9,
            letterSpacing: 2,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 40),
      ],
    );
  }
}

const _muted = Color(0xFFB5B7C1);

class _SectionRule extends StatelessWidget {
  const _SectionRule({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Expanded(child: _RuleLine()),
        Flexible(
          flex: 4,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 15),
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: _muted,
                fontSize: 9,
                letterSpacing: 1.9,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ),
        const Expanded(child: _RuleLine()),
      ],
    );
  }
}

class _RuleLine extends StatelessWidget {
  const _RuleLine();
  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      height: 1,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              Colors.transparent,
              Color(0xFF4A4C55),
              Colors.transparent,
            ],
          ),
        ),
      ),
    );
  }
}

class _DarkPanel extends StatelessWidget {
  const _DarkPanel({required this.child, required this.endColor});
  final Widget child;
  final Color endColor;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFF575962), width: 0.85),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [const Color(0xFF34363E), const Color(0xFF22242B), endColor],
          stops: const [0, 0.36, 1],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 17),
        child: child,
      ),
    );
  }
}

class _WheyChallengeCard extends StatelessWidget {
  const _WheyChallengeCard({required this.reward, required this.onPressed});
  final ClubWheyReward reward;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return _DarkPanel(
      endColor: const Color(0xFF0F1014),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0xFF34363A),
                        borderRadius: BorderRadius.circular(30),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 6,
                        ),
                        child: Text(
                          '${reward.days}-DAY CHALLENGE',
                          style: const TextStyle(
                            color: _muted,
                            fontSize: 9,
                            letterSpacing: 0.65,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                _ClubArt(bytes: _giftBytes, width: 70, height: 75),
              ],
            ),
            const SizedBox(height: 11),
            const Text(
              'Consistency\ncomes with perks.',
              style: TextStyle(
                fontSize: 24,
                height: 1.18,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Free whey for the\nfirst ${reward.finisherLimit} finishers',
              style: const TextStyle(
                fontSize: 16,
                height: 1.35,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Log at least ${reward.mealsPerDay} meals each day\nfor all ${reward.days} days.',
              style: const TextStyle(
                color: _muted,
                fontSize: 12,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 13),
            SizedBox(
              width: double.infinity,
              child: ClubPrimaryButton(
                label: 'View reward',
                onPressed: onPressed,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ClubTierCard extends StatelessWidget {
  const _ClubTierCard({
    required this.finish,
    required this.title,
    required this.badgeLabel,
    required this.headline,
    required this.lines,
    this.bottomLine,
    this.minHeight = 197,
    this.clubLabel,
  });

  final _MetalFinish finish;
  final String title;
  final String badgeLabel;
  final String headline;
  final List<String> lines;
  final String? bottomLine;
  final double minHeight;
  final String? clubLabel;

  @override
  Widget build(BuildContext context) {
    final label = clubLabel;
    final ink = finish.ink;
    return CustomPaint(
      painter: _MetalPainter(finish),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: minHeight),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            21,
            label == null ? 28 : 20,
            19,
            22,
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final identity = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: ink,
                      fontSize: label == null ? 22 : 34,
                      height: 1.1,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 13),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: finish.badge,
                      ),
                      borderRadius: BorderRadius.circular(30),
                      border: Border.all(
                        color: const Color(0x33000000),
                        width: 0.7,
                      ),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x45000000),
                          blurRadius: 4,
                          offset: Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 15,
                        vertical: 4,
                      ),
                      child: Text(
                        badgeLabel,
                        style: TextStyle(
                          color: ink,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ],
              );
              final details = Padding(
                padding: EdgeInsets.only(top: label == null ? 0 : 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      headline,
                      style: TextStyle(
                        color: ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    for (final line in lines) ...[
                      const SizedBox(height: 8),
                      Text(
                        line,
                        style: TextStyle(
                          color: ink,
                          fontSize: 12.5,
                          height: 1.48,
                        ),
                      ),
                    ],
                  ],
                ),
              );
              final isStacked =
                  constraints.maxWidth < 245 ||
                  MediaQuery.textScalerOf(context).scale(16) > 21;

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  if (label != null) ...[
                    Text(
                      label,
                      style: TextStyle(
                        color: ink,
                        fontSize: 10,
                        letterSpacing: 1.4,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                  if (isStacked)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [identity, const SizedBox(height: 12), details],
                    )
                  else
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: label == null ? 46 : 48,
                          child: identity,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: label == null ? 54 : 52,
                          child: details,
                        ),
                      ],
                    ),
                  if (bottomLine != null) ...[
                    const SizedBox(height: 18),
                    Text(
                      bottomLine!,
                      style: TextStyle(
                        color: ink,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _MetalFinish {
  const _MetalFinish({
    required this.face,
    required this.outer,
    required this.inner,
    this.ink = Colors.white,
    this.badge = const [],
  });

  final LinearGradient face;
  final List<Color> outer;
  final List<Color> inner;
  final Color ink;
  final List<Color> badge;
}

const _gold = _MetalFinish(
  face: LinearGradient(
    begin: Alignment(-1, -0.85),
    end: Alignment(1, 0.9),
    colors: [
      Color(0xFFB8A074),
      Color(0xFFDBC69C),
      Color(0xFFFDF5DA),
      Color(0xFFC9B285),
      Color(0xFFE6D3AA),
    ],
    stops: [0, 0.27, 0.50, 0.74, 1],
  ),
  outer: [Color(0xFFFFF6DC), Color(0xFFEAC971), Color(0xFFB69862)],
  inner: [Color(0xFFA78B5E), Color(0xFFF4E7C1), Color(0xFFB49A71)],
  ink: Color(0xFF543607),
  badge: [Color(0xFFD9B75F), Color(0xFFF3D988), Color(0xFFB38A38)],
);

class _MetalPainter extends CustomPainter {
  const _MetalPainter(this.finish);
  final _MetalFinish finish;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 16 || size.height < 16) return;
    final rect = Offset.zero & size;
    const radius = 17.0;
    final card = RRect.fromRectAndRadius(rect, const Radius.circular(radius));
    canvas.drawShadow(
      Path()..addRRect(card),
      const Color(0xB5000000),
      7,
      false,
    );
    canvas.drawRRect(
      card,
      Paint()..shader = finish.face.createShader(rect),
    );

    final strokes = [
      (1.0, 2.0, finish.outer),
      (6.0, 1.3, finish.inner),
    ];
    for (final (inset, width, colors) in strokes) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          rect.deflate(inset),
          Radius.circular(radius - inset),
        ),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..shader = LinearGradient(colors: colors).createShader(rect),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MetalPainter oldDelegate) =>
      oldDelegate.finish != finish;
}

class _ClubArt extends StatelessWidget {
  const _ClubArt({
    required this.bytes,
    required this.width,
    required this.height,
  });
  final Uint8List bytes;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Image.memory(
      bytes,
      width: width,
      height: height,
      fit: BoxFit.contain,
      excludeFromSemantics: true,
    );
  }
}

final Uint8List _crownBytes = base64Decode(
  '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',
);

final Uint8List _giftBytes = base64Decode(
  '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',
);
