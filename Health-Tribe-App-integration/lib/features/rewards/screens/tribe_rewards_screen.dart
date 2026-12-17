import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:health_tribe_app/features/rewards/models/tribe_rewards_model.dart';
import 'package:health_tribe_app/features/rewards/providers/tribe_rewards_provider.dart';
import 'package:health_tribe_app/features/rewards/providers/wallet_provider.dart';
import 'package:health_tribe_app/features/customer_support/presentation/support_navigation.dart';
import 'package:health_tribe_app/features/rewards/widgets/reward_coin_image.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/full_camera_screen.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_experience.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/discover_challenge_card.dart';
import 'package:health_tribe_app/features/challenges/models/challenge_model.dart';
import 'package:health_tribe_app/features/challenges/providers/challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/try_klik_reward_sheet.dart';

enum _RewardsTab { earn, redeem, tribe, history }

class _RedeemedVoucher {
  final String title;
  final String code;
  final String date;

  const _RedeemedVoucher({
    required this.title,
    required this.code,
    required this.date,
  });
}

class TribeRewardsScreen extends ConsumerStatefulWidget {
  const TribeRewardsScreen({super.key});

  @override
  ConsumerState<TribeRewardsScreen> createState() => _TribeRewardsScreenState();
}

class _TribeRewardsScreenState extends ConsumerState<TribeRewardsScreen> {
  _RewardsTab _selectedTab = _RewardsTab.earn;

  bool _jamCompleted = false;
  final Set<String> _completedChallenges = {};

  final List<double> _weeklyFills = [0.8, 0.6, 0.9, 0.7, 0.85, 0.5, 0.4];
  final List<String> _weeklyDays = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

  final List<_RedeemedVoucher> _vouchers = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(tribeRewardsProvider.notifier).loadSummary();
    });
  }

  Future<void> _handleRefresh() async {
    await ref
        .read(tribeRewardsProvider.notifier)
        .loadSummary(forceRefresh: true);
  }

  void _triggerToast(String message, {String icon = '🎉'}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        backgroundColor: const Color(0xFF0F172A),
        margin: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        duration: const Duration(milliseconds: 2200),
        content: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(icon, style: const TextStyle(fontSize: 16)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: GoogleFonts.dmSans(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _completeCoinJam(TribePointsSummary summary) async {
    final activityId =
        'jam_${DateTime.now().toIso8601String().substring(0, 10)}';
    final state = ref.read(tribeRewardsProvider);
    if (_jamCompleted || state.isActivityPending(activityId)) return;

    final success = await ref
        .read(tribeRewardsProvider.notifier)
        .recordActivityCompletion(
          activityType: 'streak',
          activityId: activityId,
          points: 50,
          title: 'Daily Coin Jam Reward',
        );

    if (!mounted) return;

    if (success) {
      final currentStreak = summary.activeStreakDays.clamp(1, 7);
      setState(() {
        _jamCompleted = true;
        if (currentStreak < 7) {
          _weeklyFills[currentStreak] = 1.0;
        }
      });
      _triggerToast('Daily Jam checked in! +50 TP', icon: '🔥');
    } else {
      _triggerToast(
        'Sync pending: Server endpoint not yet available. Progress saved.',
        icon: '⏳',
      );
    }
  }

  Future<void> _completeInstantChallenge(
    String id,
    String title,
    int pts,
  ) async {
    final state = ref.read(tribeRewardsProvider);
    if (_completedChallenges.contains(id) || state.isActivityPending(id)) return;

    final success = await ref
        .read(tribeRewardsProvider.notifier)
        .recordActivityCompletion(
          activityType: 'challenge',
          activityId: id,
          points: pts,
          title: 'Challenge: $title',
        );

    if (!mounted) return;

    if (success) {
      setState(() {
        _completedChallenges.add(id);
      });
      _syncChallengeCompletion(id, pts);
      _triggerToast('Completed $title! +$pts TP', icon: '🏆');
    } else {
      _triggerToast(
        'Sync pending: Server endpoint not yet available. Progress saved.',
        icon: '⏳',
      );
    }
  }

  Future<void> _syncChallengeCompletion(String id, int pts) async {
    try {
      final coordinator = ref.read(challengesCoordinatorProvider);

      if (id == 'challenge_snap_meal' || id == 'klik_meal') {
        if (!coordinator.isEnrolled('challenge_snap_meal')) {
          await coordinator.enrollInChallenge(challengeId: 'challenge_snap_meal');
        }
        await coordinator.submitChallengeEvidence(
          challengeId: 'challenge_snap_meal',
          dayNumber: 1,
          mediaUrl: 'https://images.unsplash.com/photo-1546069901-ba9599a7e63c',
          caption: 'Snap Meal KLIK via Rewards',
          initialStatus: EvidenceReviewStatus.approved,
        );
        ref.read(discoverChallengesProvider.notifier).updateProgress(
          'challenge_snap_meal',
          0.2,
        );
      } else if (id == 'challenge_walking_10k' || id == 'steps') {
        if (!coordinator.isEnrolled('challenge_walking_10k')) {
          await coordinator.enrollInChallenge(challengeId: 'challenge_walking_10k');
        }
        await coordinator.recordDailySteps(
          challengeId: 'challenge_walking_10k',
          steps: 10000,
        );
        ref.read(discoverChallengesProvider.notifier).updateProgress(
          'challenge_walking_10k',
          0.2,
        );
      } else if (id == 'challenge_running_7day') {
        if (!coordinator.isEnrolled('challenge_running_7day')) {
          await coordinator.enrollInChallenge(challengeId: 'challenge_running_7day');
        }
        await coordinator.recordDailySteps(
          challengeId: 'challenge_running_7day',
          steps: 8000,
        );
        ref.read(discoverChallengesProvider.notifier).updateProgress(
          'challenge_running_7day',
          0.2,
        );
      }
    } catch (e) {
      debugPrint('[TribeRewardsScreen] _syncChallengeCompletion error: $e');
    }
  }

  Future<void> _startLiveChallenge({
    required String id,
    required String title,
    required int pts,
    required int seconds,
  }) async {
    final state = ref.read(tribeRewardsProvider);
    if (_completedChallenges.contains(id) || state.isActivityPending(id)) return;

    final completed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _LiveChallengeTimerDialog(
        title: title,
        initialSeconds: seconds,
      ),
    );

    if (completed == true) {
      await _completeInstantChallenge(id, title, pts);
    }
  }

  void _showComingSoonDialog(String title) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        elevation: 0,
        shadowColor: Colors.transparent,
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
        ),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: const BoxDecoration(
                  color: Color(0xFFEFF6FF),
                  shape: BoxShape.circle,
                ),
                child: const Center(
                  child: Text('🎟️', style: TextStyle(fontSize: 26)),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Partner Vouchers Coming Soon',
                textAlign: TextAlign.center,
                style: GoogleFonts.dmSans(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: const Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'We are finalizing official partnerships with Amazon, Flipkart, Lenskart, and Cult.fit.\n\nAuthoritative voucher inventory and live point redemption will go live in an upcoming release. Your earned Tribe Points are securely saved in your wallet!',
                textAlign: TextAlign.center,
                style: GoogleFonts.dmSans(
                  fontSize: 13,
                  height: 1.45,
                  color: const Color(0xFF64748B),
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2563EB),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shadowColor: Colors.transparent,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: Text(
                    'Got It',
                    style: GoogleFonts.dmSans(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openVaultModal() {
    showDialog<void>(
      context: context,
      builder: (ctx) {
        return Dialog(
          elevation: 0,
          shadowColor: Colors.transparent,
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        const Text('🎟️', style: TextStyle(fontSize: 22)),
                        const SizedBox(width: 8),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Redeemed Vouchers',
                              style: GoogleFonts.dmSans(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                color: const Color(0xFF0F172A),
                              ),
                            ),
                            Text(
                              'Tap a code to copy it',
                              style: GoogleFonts.dmSans(
                                fontSize: 12,
                                color: const Color(0xFF64748B),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(
                        Icons.close_rounded,
                        size: 20,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                if (_vouchers.isEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      vertical: 24,
                      horizontal: 16,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('🎟️', style: TextStyle(fontSize: 28)),
                        const SizedBox(height: 8),
                        Text(
                          'No Redeemed Vouchers',
                          style: GoogleFonts.dmSans(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'When partner brand vouchers go live, your claimed vouchers and discount codes will be securely kept here.',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.dmSans(
                            fontSize: 11,
                            color: const Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 260),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: _vouchers.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (_, index) {
                      final v = _vouchers[index];
                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    v.title,
                                    style: GoogleFonts.dmSans(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: const Color(0xFF0F172A),
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    v.date,
                                    style: GoogleFonts.dmSans(
                                      fontSize: 10,
                                      color: const Color(0xFF94A3B8),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: () {
                                Clipboard.setData(ClipboardData(text: v.code));
                                Navigator.of(ctx).pop();
                                _triggerToast(
                                  'Copied ${v.code} to clipboard!',
                                  icon: '📋',
                                );
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF0F7FF),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  '${v.code} 📋',
                                  style: GoogleFonts.dmSans(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: const Color(0xFF2563EB),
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
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(tribeRewardsProvider);
    final summary = state.summary;
    final activeSummary = summary ?? TribePointsSummary.initial();

    return Scaffold(
      backgroundColor: const Color(0xFFF9F9F9),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF9F9F9),
        elevation: 0,
        scrolledUnderElevation: 0,
        shadowColor: Colors.transparent,
        centerTitle: true,
        leading: IconButton(
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            color: Color(0xFF242424),
            size: 18,
          ),
        ),
        title: Text(
          'Rewards',
          style: GoogleFonts.dmSans(
            color: const Color(0xFF242424),
            fontWeight: FontWeight.w700,
            fontSize: 18,
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Rewards support',
            onPressed: () => CustomerSupportNavigator.openFromWallet(
              context,
              ref,
              walletAccountId: ref.read(walletAccountProvider) ?? '',
            ),
            icon: const Icon(
              Icons.help_outline_rounded,
              color: Color(0xFF242424),
              size: 20,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 14),
            child: Center(
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: _openVaultModal,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF0F7FF),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('🎟️', style: TextStyle(fontSize: 12)),
                      const SizedBox(width: 5),
                      Text(
                        'Vault (${_vouchers.length})',
                        style: GoogleFonts.dmSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFF2563EB),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          color: const Color(0xFF14AE5C),
          onRefresh: _handleRefresh,
          child: state.isLoading && summary == null
              ? _buildLoadingState()
              : state.error != null && summary == null
                  ? _buildErrorState(state.error!)
                  : _buildContent(activeSummary),
        ),
      ),
    );
  }

  Widget _buildContent(TribePointsSummary summary) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      children: [
        _buildHeroBalanceCard(summary),
        const SizedBox(height: 18),
        _buildSegmentedTabs(),
        const SizedBox(height: 18),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) {
            return FadeTransition(
              opacity: animation,
              child: child,
            );
          },
          child: KeyedSubtree(
            key: ValueKey(_selectedTab),
            child: _buildCurrentTab(summary),
          ),
        ),
        const SizedBox(height: 90),
      ],
    );
  }

  Widget _buildCurrentTab(TribePointsSummary summary) {
    switch (_selectedTab) {
      case _RewardsTab.earn:
        return _buildEarnSection(summary);
      case _RewardsTab.redeem:
        return _buildStoreSection(summary);
      case _RewardsTab.tribe:
        return _buildTribeSection(summary);
      case _RewardsTab.history:
        return _buildHistorySection(summary);
    }
  }

  Widget _buildHeroBalanceCard(TribePointsSummary summary) {
    final String tierName = summary.currentLevel.name;
    final String nextTier = summary.currentLevel.nextLevel?.name ?? 'Max Tier';
    final double progress = summary.progressToNextLevel;
    final int pointsLeft = summary.pointsToNextLevel;
    final formattedPoints =
        NumberFormat('#,###').format(summary.availableBalance);
    final formattedLeft = NumberFormat('#,###').format(pointsLeft);

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFFFFEE8C),
            Color(0xFFFFDE59),
            Color(0xFFFFD54F),
          ],
        ),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: const Color(0xFFFBBF24).withOpacity(0.55),
          width: 1.5,
        ),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Total Points',
                      style: GoogleFonts.dmSans(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                        color: const Color(0xFF242424).withOpacity(0.75),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(
                          formattedPoints,
                          style: GoogleFonts.dmSans(
                            fontSize: 38,
                            fontWeight: FontWeight.w800,
                            color: const Color(0xFF0F172A),
                            letterSpacing: -1.0,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'TP',
                          style: GoogleFonts.dmSans(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: const Color(0xFF0F172A).withOpacity(0.75),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.08),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        tierName,
                        style: GoogleFonts.dmSans(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFF1E293B),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              // Reliable Gold Coin illustration with instant in-memory fallback
              const RewardCoinImage(
                width: 78,
                height: 78,
              ),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.only(top: 14),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      pointsLeft > 0
                          ? '$formattedLeft TP to $nextTier'
                          : 'Max Tier Reached!',
                      style: GoogleFonts.dmSans(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF1E293B),
                      ),
                    ),
                    Text(
                      '${(progress * 100).round()}%',
                      style: GoogleFonts.dmSans(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF1E293B),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: TweenAnimationBuilder<double>(
                    duration: const Duration(milliseconds: 550),
                    curve: Curves.easeOutCubic,
                    tween: Tween<double>(begin: 0.0, end: progress),
                    builder: (context, value, _) {
                      return LinearProgressIndicator(
                        value: value,
                        minHeight: 8,
                        backgroundColor: Colors.white.withOpacity(0.6),
                        valueColor: const AlwaysStoppedAnimation<Color>(
                          Color(0xFF0F172A),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSegmentedTabs() {
    final tabs = [
      (_RewardsTab.earn, '🎯 Earn'),
      (_RewardsTab.redeem, '🎁 Store'),
      (_RewardsTab.tribe, '🏆 Tribe'),
      (_RewardsTab.history, '📜 Ledger'),
    ];

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFFE2E8F0).withOpacity(0.75),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: tabs.map((item) {
          final isSelected = _selectedTab == item.$1;
          return Expanded(
            child: GestureDetector(
              onTap: () => setState(() => _selectedTab = item.$1),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: isSelected ? Colors.white : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  item.$2,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.dmSans(
                    fontSize: 12,
                    fontWeight: isSelected ? FontWeight.w800 : FontWeight.w700,
                    color: isSelected
                        ? const Color(0xFF0F172A)
                        : const Color(0xFF475569),
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  // ==================== SECTION 1: EARN ====================
  Widget _buildEarnSection(TribePointsSummary summary) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildDailyCoinJamCard(summary),
        const SizedBox(height: 16),
        _buildWeeklyCoinTrackerCard(summary),
        const SizedBox(height: 20),
        _buildChallengesSection(summary),
      ],
    );
  }

  Widget _buildDailyCoinJamCard(TribePointsSummary summary) {
    final streak = summary.activeStreakDays.clamp(1, 7);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFF0F7FF),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'DAILY COIN JAM',
                style: GoogleFonts.dmSans(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                  color: const Color(0xFF2563EB),
                ),
              ),
              Text(
                _jamCompleted ? 'Completed! 🎉' : 'Day $streak/7',
                style: GoogleFonts.dmSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF0F172A),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Center(
                  child: Icon(
                    Icons.landscape_rounded,
                    color: Color(0xFFF59E0B),
                    size: 24,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '10k steps milestone',
                      style: GoogleFonts.dmSans(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Earn +50 TP for checking in today',
                      style: GoogleFonts.dmSans(
                        fontSize: 12,
                        color: const Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Builder(
                builder: (context) {
                  final jamActivityId =
                      'jam_${DateTime.now().toIso8601String().substring(0, 10)}';
                  final isJamPending = ref
                      .watch(tribeRewardsProvider)
                      .isActivityPending(jamActivityId);

                  return ElevatedButton(
                    onPressed: (_jamCompleted || isJamPending)
                        ? null
                        : () => _completeCoinJam(summary),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF14AE5C),
                      disabledBackgroundColor: const Color(0xFFE2E8F0),
                      foregroundColor: Colors.white,
                      disabledForegroundColor: const Color(0xFF64748B),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      minimumSize: const Size(0, 34),
                      elevation: 0,
                      shadowColor: Colors.transparent,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: isJamPending
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              valueColor:
                                  AlwaysStoppedAnimation<Color>(Colors.white),
                            ),
                          )
                        : Text(
                            _jamCompleted ? 'Claimed ✓' : 'Check In',
                            style: GoogleFonts.dmSans(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildWeeklyCoinTrackerCard(TribePointsSummary summary) {
    final streak = summary.activeStreakDays.clamp(1, 7);

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFFD4B996),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  children: [
                    const Text('🔥', style: TextStyle(fontSize: 18)),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Weekly Coin Streak',
                        style: GoogleFonts.dmSans(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFF3E2723),
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.9),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.local_fire_department_rounded,
                      size: 14,
                      color: Color(0xFFEA580C),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '$streak Days Active',
                      style: GoogleFonts.dmSans(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF1E3A8A),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: List.generate(7, (index) {
              final isCompleted = index < streak;
              final isCurrent = index == (streak - 1);
              final double targetFill =
                  isCompleted ? 1.0 : (isCurrent && _jamCompleted ? 1.0 : 0.22);

              return Column(
                children: [
                  Container(
                    width: 32,
                    height: 68,
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: TweenAnimationBuilder<double>(
                        duration: const Duration(milliseconds: 500),
                        curve: Curves.easeOutCubic,
                        tween: Tween<double>(begin: 0.1, end: targetFill),
                        builder: (context, fillValue, _) {
                          return FractionallySizedBox(
                            heightFactor: fillValue,
                            widthFactor: 1.0,
                            child: Container(
                              decoration: BoxDecoration(
                                color: isCompleted
                                    ? const Color(0xFF0084FE)
                                    : const Color(0xFFE2E8F0),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: isCompleted && fillValue > 0.8
                                  ? const Center(
                                      child: Icon(
                                        Icons.check_rounded,
                                        size: 13,
                                        color: Colors.white,
                                      ),
                                    )
                                  : null,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _weeklyDays[index],
                    style: GoogleFonts.dmSans(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: isCurrent
                          ? const Color(0xFF0084FE)
                          : const Color(0xFF3E2723),
                    ),
                  ),
                ],
              );
            }),
          ),
        ],
      ),
    );
  }

  Widget _buildChallengesSection(TribePointsSummary summary) {
    final discoverChallenges = ref.watch(discoverChallengesProvider).allChallenges;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final coordinator = ref.watch(challengesCoordinatorProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                'Daily Challenges',
                style: GoogleFonts.dmSans(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                ),
              ),
            ),
            Text(
              'Earn TP daily',
              style: GoogleFonts.dmSans(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: const Color(0xFF2563EB),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 250,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            itemCount: discoverChallenges.length,
            separatorBuilder: (_, __) => const SizedBox(width: 14),
            itemBuilder: (context, index) {
              final challenge = discoverChallenges[index];
              final id = challenge.id;

              final enrollment = coordinator.getEnrollment(id);
              final isCoordinatorCompleted = enrollment != null &&
                  (enrollment.isCompleted ||
                      enrollment.todayRecord?.status == ChallengeDayStatus.completed);

              final isDone = _completedChallenges.contains(id) ||
                  (id == 'challenge_snap_meal' && _completedChallenges.contains('klik_meal')) ||
                  (id == 'challenge_walking_10k' && _completedChallenges.contains('steps')) ||
                  isCoordinatorCompleted;

              return DiscoverChallengeCard(
                challenge: challenge,
                isDark: isDark,
                width: 172,
                height: 250,
                margin: EdgeInsets.zero,
                trailingBadge: isDone
                    ? Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFDCFCE7),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'Done ✓',
                          style: GoogleFonts.inter(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFF16A34A),
                          ),
                        ),
                      )
                    : null,
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => buildChallengeExperience(challenge: challenge),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  // ==================== SECTION 2: STORE ====================
  Widget _buildStoreSection(TribePointsSummary summary) {
    final hotVouchers = [
      {
        'brand': 'amazon',
        'title': 'Shopping Voucher',
        'cost': 2500,
        'prefix': 'AMZ-250',
        'btnColor': const Color(0xFF78350F),
        'bg': const Color(0xFFFEF3C7),
      },
      {
        'brand': 'flipkart',
        'title': 'Shopping Voucher',
        'cost': 2500,
        'prefix': 'FLIP-250',
        'btnColor': const Color(0xFF1E3A8A),
        'bg': const Color(0xFFDBEAFE),
      },
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFEFF6FF),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('ℹ️', style: TextStyle(fontSize: 18)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Partner Redemptions Coming Soon',
                      style: GoogleFonts.dmSans(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF1E3A8A),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Direct brand voucher fulfillment is in final integration with Amazon and Flipkart. Your earned points are safe and will be redeemable soon.',
                      style: GoogleFonts.dmSans(
                        fontSize: 11,
                        color: const Color(0xFF475569),
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Text(
          'Hot Gift Vouchers',
          style: GoogleFonts.dmSans(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF0F172A),
          ),
        ),
        const SizedBox(height: 10),
        _buildDealsGrid(hotVouchers, summary),
      ],
    );
  }

  Widget _buildDealsGrid(
    List<Map<String, dynamic>> items,
    TribePointsSummary summary,
  ) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: items.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        childAspectRatio: 0.80,
      ),
      itemBuilder: (context, index) {
        final item = items[index];
        final cost = item['cost'] as int;
        final formattedCost = NumberFormat('#,###').format(cost);
        final canAfford = summary.availableBalance >= cost;

        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: item['bg'] as Color,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      (item['brand'] as String).toUpperCase(),
                      style: GoogleFonts.dmSans(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                        color: const Color(0xFF0F172A),
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.9),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      'Preview',
                      style: GoogleFonts.dmSans(
                        fontSize: 9,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF64748B),
                      ),
                    ),
                  ),
                ],
              ),
              Column(
                children: [
                  Text(
                    item['title'] as String,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.dmSans(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '$formattedCost TP',
                    style: GoogleFonts.dmSans(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: canAfford
                          ? const Color(0xFF1E293B)
                          : const Color(0xFFDC2626),
                    ),
                  ),
                ],
              ),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => _showComingSoonDialog(
                    '${item['brand']} ${item['title']}',
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: item['btnColor'] as Color,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    minimumSize: const Size(0, 32),
                    elevation: 0,
                    shadowColor: Colors.transparent,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: Text(
                    'Redeem ($formattedCost)',
                    style: GoogleFonts.dmSans(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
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

  // ==================== SECTION 3: TRIBE LEADERBOARD ====================
  Widget _buildTribeSection(TribePointsSummary summary) {
    final currentPoints = summary.availableBalance;
    final members = [
      {
        'name': 'Aarav Sharma',
        'points': 12550,
        'icon': '🏃♂️',
        'isUser': false,
      },
      {
        'name': 'You (${summary.currentLevel.name})',
        'points': currentPoints,
        'icon': '🌟',
        'isUser': true,
      },
      {
        'name': 'Priya Nair',
        'points': 11900,
        'icon': '🧘♀️',
        'isUser': false,
      },
      {
        'name': 'Kabir Verma',
        'points': 10850,
        'icon': '🚴♂️',
        'isUser': false,
      },
    ]..sort((a, b) => (b['points'] as int).compareTo(a['points'] as int));

    final userRank =
        members.indexWhere((m) => m['isUser'] == true) + 1;

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFFF0F7FF),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'WEEKLY STANDINGS',
                    style: GoogleFonts.dmSans(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                      color: const Color(0xFF2563EB),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${summary.currentLevel.name} League 🏆',
                    style: GoogleFonts.dmSans(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Earn points to overtake #1 this week',
                    style: GoogleFonts.dmSans(
                      fontSize: 12,
                      color: const Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '#$userRank',
                    style: GoogleFonts.dmSans(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      color: const Color(0xFF2563EB),
                    ),
                  ),
                  Text(
                    'Your Rank',
                    style: GoogleFonts.dmSans(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF94A3B8),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        ...List.generate(members.length, (idx) {
          final m = members[idx];
          final isUser = m['isUser'] as bool;
          final pts = NumberFormat('#,###').format(m['points'] as int);

          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: isUser
                  ? const Color(0xFFFEF3C7).withOpacity(0.65)
                  : Colors.white,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    SizedBox(
                      width: 24,
                      child: Text(
                        '#${idx + 1}',
                        style: GoogleFonts.dmSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: idx == 0
                              ? const Color(0xFFD97706)
                              : const Color(0xFF94A3B8),
                        ),
                      ),
                    ),
                    Container(
                      width: 36,
                      height: 36,
                      decoration: const BoxDecoration(
                        color: Color(0xFFF1F5F9),
                        shape: BoxShape.circle,
                      ),
                      child: Center(
                        child: Text(
                          m['icon'] as String,
                          style: const TextStyle(fontSize: 16),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          m['name'] as String,
                          style: GoogleFonts.dmSans(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFF0F172A),
                          ),
                        ),
                        Text(
                          idx == 0 ? '🔥 Leading this week' : 'Active today',
                          style: GoogleFonts.dmSans(
                            fontSize: 10,
                            color: const Color(0xFF94A3B8),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                Text(
                  '$pts TP',
                  style: GoogleFonts.dmSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: const Color(0xFF0F172A),
                  ),
                ),
              ],
            ),
          );
        }),
      ],
    );
  }

  // ==================== SECTION 4: LEDGER ====================
  Widget _buildHistorySection(TribePointsSummary summary) {
    final transactions = summary.recentTransactions;
    final dateFormat = DateFormat('MMM d • h:mm a');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Recent History',
                  style: GoogleFonts.dmSans(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF0F172A),
                  ),
                ),
                Text(
                  'Verified point transactions',
                  style: GoogleFonts.dmSans(
                    fontSize: 12,
                    color: const Color(0xFF64748B),
                  ),
                ),
              ],
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFFE2E8F0),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                '${transactions.length} items',
                style: GoogleFonts.dmSans(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF334155),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (transactions.isEmpty)
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Center(
              child: Column(
                children: [
                  const Text('📜', style: TextStyle(fontSize: 28)),
                  const SizedBox(height: 8),
                  Text(
                    'No point transactions yet',
                    style: GoogleFonts.dmSans(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Check in or complete challenges to earn TP!',
                    style: GoogleFonts.dmSans(
                      fontSize: 12,
                      color: const Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ),
          )
        else
          ...transactions.map((tx) {
            final isPositive = tx.points >= 0;
            final formattedPts = NumberFormat('#,###').format(tx.points.abs());
            final timeString = dateFormat.format(tx.createdAt);

            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: isPositive
                          ? const Color(0xFFE8FDF0)
                          : const Color(0xFFFEF2F2),
                      shape: BoxShape.circle,
                    ),
                    child: Center(
                      child: Text(
                        isPositive ? '+' : '−',
                        style: GoogleFonts.dmSans(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: isPositive
                              ? const Color(0xFF14AE5C)
                              : const Color(0xFFDC2626),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tx.title,
                          style: GoogleFonts.dmSans(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: const Color(0xFF1E293B),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          timeString,
                          style: GoogleFonts.dmSans(
                            fontSize: 11,
                            color: const Color(0xFF94A3B8),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    '${isPositive ? '+' : '−'}$formattedPts TP',
                    style: GoogleFonts.dmSans(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: isPositive
                          ? const Color(0xFF0B6234)
                          : const Color(0xFFDC2626),
                    ),
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }

  Widget _buildLoadingState() {
    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      children: [
        Container(
          height: 170,
          decoration: BoxDecoration(
            color: const Color(0xFFE2E8F0).withOpacity(0.45),
            borderRadius: BorderRadius.circular(24),
          ),
        ),
        const SizedBox(height: 18),
        Container(
          height: 42,
          decoration: BoxDecoration(
            color: const Color(0xFFE2E8F0).withOpacity(0.35),
            borderRadius: BorderRadius.circular(16),
          ),
        ),
        const SizedBox(height: 18),
        Container(
          height: 96,
          decoration: BoxDecoration(
            color: const Color(0xFFE2E8F0).withOpacity(0.45),
            borderRadius: BorderRadius.circular(16),
          ),
        ),
        const SizedBox(height: 16),
        Container(
          height: 130,
          decoration: BoxDecoration(
            color: const Color(0xFFE2E8F0).withOpacity(0.45),
            borderRadius: BorderRadius.circular(18),
          ),
        ),
      ],
    );
  }

  Widget _buildErrorState(String error) {
    return ListView(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 60),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                Icons.cloud_off_rounded,
                size: 54,
                color: Color(0xFF94A3B8),
              ),
              const SizedBox(height: 16),
              Text(
                'Unable to sync Tribe Rewards',
                style: GoogleFonts.dmSans(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                error,
                textAlign: TextAlign.center,
                style: GoogleFonts.dmSans(
                  fontSize: 13,
                  color: const Color(0xFF64748B),
                ),
              ),
              const SizedBox(height: 20),
              ElevatedButton.icon(
                onPressed: _handleRefresh,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Try Again'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF14AE5C),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shadowColor: Colors.transparent,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _LiveChallengeTimerDialog extends StatefulWidget {
  final String title;
  final int initialSeconds;

  const _LiveChallengeTimerDialog({
    required this.title,
    required this.initialSeconds,
  });

  @override
  State<_LiveChallengeTimerDialog> createState() =>
      _LiveChallengeTimerDialogState();
}

class _LiveChallengeTimerDialogState extends State<_LiveChallengeTimerDialog> {
  late int _remaining;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _remaining = widget.initialSeconds;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_remaining <= 1) {
        timer.cancel();
        if (mounted) Navigator.of(context).pop(true);
      } else {
        setState(() => _remaining--);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final formatted =
        '00:${_remaining < 10 ? '0$_remaining' : '$_remaining'}';

    return Dialog(
      elevation: 0,
      shadowColor: Colors.transparent,
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
      ),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: const BoxDecoration(
                color: Color(0xFFFFE8D6),
                shape: BoxShape.circle,
              ),
              child: const Center(
                child: Text('⏱️', style: TextStyle(fontSize: 24)),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              widget.title,
              textAlign: TextAlign.center,
              style: GoogleFonts.dmSans(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: const Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Stay active until the timer finishes!',
              textAlign: TextAlign.center,
              style: GoogleFonts.dmSans(
                fontSize: 12,
                color: const Color(0xFF64748B),
              ),
            ),
            const SizedBox(height: 18),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 16),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                formatted,
                textAlign: TextAlign.center,
                style: GoogleFonts.dmSans(
                  fontSize: 36,
                  fontWeight: FontWeight.w800,
                  color: const Color(0xFF0F172A),
                ),
              ),
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                style: TextButton.styleFrom(
                  backgroundColor: const Color(0xFFF1F5F9),
                  foregroundColor: const Color(0xFF334155),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(
                  'Cancel',
                  style: GoogleFonts.dmSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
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
