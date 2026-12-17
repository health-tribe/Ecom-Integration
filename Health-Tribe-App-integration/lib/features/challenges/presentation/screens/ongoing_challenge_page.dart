import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:health_tribe_app/core/models/buddy_model.dart';
import 'package:health_tribe_app/core/services/buddy_service.dart';
import 'package:health_tribe_app/features/challenges/domain/models/challenge_task_config.dart';
import 'package:health_tribe_app/features/challenges/models/challenge_model.dart';
import 'package:health_tribe_app/features/challenges/providers/challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/services/challenges_coordinator.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_finished_page.dart';
import 'package:health_tribe_app/features/challenges/services/challenge_mock_service.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/challenge_progress_calendar.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/create_story_page.dart';
import 'package:health_tribe_app/shared/widgets/api_error_state.dart';
import 'package:health_tribe_app/features/customer_support/presentation/support_navigation.dart';
import 'package:health_tribe_app/features/rewards/services/tribe_rewards_coordinator.dart';
import 'package:health_tribe_app/app/scaffold/bottomnavigation.dart';

/// Production-ready Ongoing Challenge Dashboard & 30-Day Progress UI (Phase 3)
/// Uses canonical ChallengesCoordinator state with backward-compatible fallback.
class OngoingChallengePage extends ConsumerStatefulWidget {
  final String challengeId;
  final BuddyChallenge? initialChallenge;
  final bool showSimulationControls;

  const OngoingChallengePage({
    super.key,
    required this.challengeId,
    this.initialChallenge,
    this.showSimulationControls = false,
  });

  @override
  ConsumerState<OngoingChallengePage> createState() => _OngoingChallengePageState();
}

class _OngoingChallengePageState extends ConsumerState<OngoingChallengePage> {
  BuddyChallenge? _challenge;
  bool _isLoading = true;
  String? _error;

  // Active mock scenario for testing and previewing all 30-day states
  ChallengeProgressScenario _scenario = ChallengeProgressScenario.active;
  late List<ChallengeDayProgress> _calendarDays;
  late ChallengeProgressSummary _summary;

  // Interactive simulated today steps (for interactive demo in emulator)
  int? _simulatedTodaySteps;

  @override
  void initState() {
    super.initState();
    _loadProgressData();
    _loadChallenge();
  }

  void _loadProgressData([ChallengeEnrollment? enrollment]) {
    final totalDays = ChallengeTaskConfig.parseDurationDays(
      enrollment?.challenge.durationLabel ??
          widget.initialChallenge?.durationLabel ??
          _challenge?.durationLabel,
      fallback: 30,
    );
    final dailyTarget = enrollment?.challenge.dailyTargetSteps ??
        ChallengeTaskConfig.parseDailyStepsTarget(
          widget.initialChallenge?.timeLabel ??
              _challenge?.timeLabel ??
              _challenge?.title,
        );

    if (_scenario == ChallengeProgressScenario.active && enrollment != null) {
      _calendarDays = enrollment.dailyRecords.map((r) {
        return ChallengeDayProgress(
          dayNumber: r.dayNumber,
          date: r.date,
          status: ChallengeDayStatus.values.firstWhere(
            (s) => s.name == r.status.name,
            orElse: () => ChallengeDayStatus.upcoming,
          ),
          steps: r.measuredSteps,
          targetSteps: r.targetSteps,
          note: r.note,
        );
      }).toList();
    } else if (_scenario == ChallengeProgressScenario.missedDay) {
      _calendarDays = ChallengeMockService.get30DayProgress(
        scenario: ChallengeProgressScenario.missedDay,
      );
    } else if (_scenario == ChallengeProgressScenario.unverifiedDay) {
      _calendarDays = ChallengeMockService.get30DayProgress(
        scenario: ChallengeProgressScenario.unverifiedDay,
      );
    } else if (_scenario == ChallengeProgressScenario.todayTargetMet) {
      _calendarDays = ChallengeMockService.get30DayProgress(
        scenario: ChallengeProgressScenario.todayTargetMet,
      );
    } else if (_scenario == ChallengeProgressScenario.completed30Days) {
      _calendarDays = ChallengeMockService.get30DayProgress(
        scenario: ChallengeProgressScenario.completed30Days,
      );
    } else {
      final start = DateTime.now();
      _calendarDays = List.generate(totalDays, (index) {
        final day = index + 1;
        return ChallengeDayProgress(
          dayNumber: day,
          date: start.add(Duration(days: index)),
          status: day == 1 ? ChallengeDayStatus.inProgress : ChallengeDayStatus.upcoming,
          steps: day == 1 ? (_simulatedTodaySteps ?? 0) : null,
          targetSteps: dailyTarget,
        );
      });
    }

    _summary = ChallengeMockService.computeSummary(_calendarDays);
  }

  void _setScenario(ChallengeProgressScenario newScenario) {
    setState(() {
      _scenario = newScenario;
      _simulatedTodaySteps = null;
      _loadProgressData();
    });
  }

  void _simulateAddSteps(int addSteps) {
    ChallengeEnrollment? enrollment;
    try {
      enrollment = ref.read(challengeEnrollmentProvider(widget.challengeId)) ??
          ref.read(primaryActiveEnrollmentProvider);
    } catch (_) {}
    if (enrollment != null) {
      final current = _summary.todaySteps;
      final next = current + addSteps;
      try {
        ref.read(challengesCoordinatorProvider.notifier).recordDailySteps(
          challengeId: enrollment.challengeId,
          steps: next,
        );
      } catch (_) {}
      return;
    }

    final current = _summary.todaySteps;
    final next = current + addSteps;
    setState(() {
      _simulatedTodaySteps = next;
      _loadProgressData();
    });
  }

  void _simulateCompleteToday() {
    ChallengeEnrollment? enrollment;
    try {
      enrollment = ref.read(challengeEnrollmentProvider(widget.challengeId)) ??
          ref.read(primaryActiveEnrollmentProvider);
    } catch (_) {}
    if (enrollment != null) {
      try {
        ref.read(challengesCoordinatorProvider.notifier).recordDailySteps(
          challengeId: enrollment.challengeId,
          steps: 10000,
        );
      } catch (_) {}
      return;
    }

    setState(() {
      _simulatedTodaySteps = 10000;
      _loadProgressData();
    });
  }

  Future<void> _loadChallenge() async {
    setState(() {
      _isLoading = true;
      _error = null;
      _challenge ??= widget.initialChallenge ?? _buildFallbackChallenge();
    });

    try {
      final detail = await BuddyService.getChallengeDetail(widget.challengeId);
      if (!mounted) return;
      if (detail != null) {
        setState(() => _challenge = detail);
      }
    } catch (_) {
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  BuddyChallenge _buildFallbackChallenge() {
    return BuddyChallenge(
      id: widget.challengeId,
      title: 'Challenge',
      subtitle: 'Track your daily challenge progress.',
      durationLabel: '30 Days',
      timeLabel: '10,000 steps/day',
      intensityLabel: 'LOW',
      progress: 0.0,
      isFinished: false,
      status: 'ACTIVE',
      updatedAt: DateTime.now(),
      participants: const [],
    );
  }

  Future<void> _finishChallenge() async {
    final challenge = _challenge;
    ChallengeEnrollment? enrollment;
    try {
      enrollment = ref.read(challengeEnrollmentProvider(widget.challengeId)) ??
          ref.read(primaryActiveEnrollmentProvider);
    } catch (_) {}
    final challengeId = enrollment?.challengeId ?? widget.challengeId;

    try {
      await ref
          .read(challengesCoordinatorProvider.notifier)
          .completeChallenge(challengeId);
    } catch (_) {}

    unawaited(BuddyService.finishChallenge(challengeId).catchError((_) => null));

    try {
      unawaited(
        TribeRewardsCoordinator.claimReward(
          context: context,
          activityType: 'challenge',
          activityId: challengeId,
          points: 50,
          title: 'Challenge Finished: ${challenge?.title ?? "Challenge"}',
        ),
      );
    } catch (_) {}

    if (!mounted) return;

    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => ChallengeFinishedPage(
          challengeId: challengeId,
          initialChallenge: challenge,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ChallengeEnrollment? enrollment;
    try {
      ref.listen<ChallengesCoordinator>(challengesCoordinatorProvider, (_, coord) {
        final updated =
            coord.getEnrollment(widget.challengeId) ?? coord.primaryActiveEnrollment;
        if (mounted && _scenario == ChallengeProgressScenario.active) {
          setState(() => _loadProgressData(updated));
        }
      });
      enrollment = ref.watch(challengeEnrollmentProvider(widget.challengeId)) ??
          ref.watch(primaryActiveEnrollmentProvider);
    } catch (_) {}

    final challenge = _challenge ??
        (enrollment != null
            ? BuddyChallenge(
                id: enrollment.challengeId,
                title: enrollment.challenge.title,
                subtitle: enrollment.challenge.description,
                durationLabel: enrollment.challenge.durationLabel,
                timeLabel: enrollment.challenge.targetLabel,
                intensityLabel: 'MEDIUM',
                progress: enrollment.progressRatio,
                isFinished: enrollment.isCompleted,
                status: enrollment.isActive ? 'ACTIVE' : 'COMPLETED',
                updatedAt: DateTime.now(),
                participants: [
                  ChallengeParticipant(
                    id: 'current_user',
                    name: 'You',
                    isCurrentUser: true,
                    progress: enrollment.progressRatio,
                    stepsLogged: _summary.todaySteps,
                    goalSteps: 10000,
                  ),
                ],
              )
            : _buildFallbackChallenge());
    final mine = challenge.currentUserParticipant;
    final other = challenge.otherParticipants.isNotEmpty == true
        ? challenge.otherParticipants.first
        : null;

    final dateFormat = DateFormat('MMM d');
    final dateRangeFormatted =
        '${dateFormat.format(_summary.startDate)} – ${dateFormat.format(_summary.endDate)}';

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          key: const Key('ongoing_back_button'),
          icon: const Icon(Icons.arrow_back_ios_new_rounded,
              color: Color(0xFF1E293B), size: 19),
          onPressed: () => Navigator.maybePop(context),
        ),
        centerTitle: true,
        title: Text(
          'Ongoing Challenge',
          style: GoogleFonts.dmSans(
            color: const Color(0xFF1E293B),
            fontSize: 17,
            fontWeight: FontWeight.w700,
          ),
        ),
        actions: [
          IconButton(
            key: const Key('ongoing_view_in_profile_button'),
            tooltip: 'View in Profile',
            icon: const Icon(Icons.person_outline_rounded,
                color: Color(0xFF64748B), size: 21),
            onPressed: () {
              navigateToBottomNavTab(
                context,
                currentIndex: VisibleTabIndex.discover,
                targetIndex: VisibleTabIndex.profile,
              );
            },
          ),
          IconButton(
            tooltip: '30-Day Rules',
            icon: const Icon(Icons.info_outline_rounded,
                color: Color(0xFF64748B), size: 21),
            onPressed: () => _showRulesDialog(context),
          ),
          IconButton(
            tooltip: 'Challenge support',
            icon: const Icon(Icons.help_outline_rounded,
                color: Color(0xFF64748B), size: 21),
            onPressed: () => CustomerSupportNavigator.openFromChallenge(
              context,
              ref,
              challengeId: challenge.id,
              status: challenge.status,
              title: challenge.title,
            ),
          ),
        ],
      ),
      bottomNavigationBar: Container(
        color: Colors.white,
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.fromLTRB(16, 10, 16, 16),
          child: SizedBox(
            height: 52,
            child: ElevatedButton(
              key: const Key('finish_challenge_button'),
              onPressed: _finishChallenge,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0FA958),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                elevation: 0,
              ),
              child: Text(
                _summary.completedDaysCount >= 30
                    ? 'Claim Challenge Victory 🎉'
                    : 'Finish & View Summary',
                style: GoogleFonts.dmSans(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ),
      ),
      body: _isLoading && _challenge == null
          ? const Center(
              child: CircularProgressIndicator(color: Color(0xFF0FA958)))
          : _error != null && _challenge == null
              ? ApiErrorState(onRetry: _loadChallenge)
              : ListView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 30),
                  children: [
                    if (widget.showSimulationControls) ...[
                      _buildScenarioSelector(),
                      const SizedBox(height: 14),
                    ],

                    // Primary Challenge Header Card
                    _buildChallengeHeroCard(challenge, dateRangeFormatted),
                    const SizedBox(height: 16),

                    // Strict Policy Warning / State-Specific Alerts
                    if (_summary.hasStrictFailure)
                      _buildMissedDayAlert()
                    else if (_summary.completedDaysCount >= 30)
                      _buildChallengeCompletedCelebrationAlert()
                    else if (_summary.isTodayCompleted)
                      _buildTargetAchievedAlert()
                    else if (_summary.hasUnverifiedDays)
                      _buildUnverifiedNoticeAlert(),
                    if (_summary.hasStrictFailure ||
                        _summary.completedDaysCount >= 30 ||
                        _summary.isTodayCompleted ||
                        _summary.hasUnverifiedDays)
                      const SizedBox(height: 14),

                    // Today's Progress Card
                    _buildTodayProgressCard(),
                    const SizedBox(height: 14),

                    // Share Your Progress (Transformation Video to Stories)
                    _buildShareProgressVideoCard(),
                    const SizedBox(height: 16),

                    // Strict Missed-Day Policy Explanation Box
                    _buildStrictPolicyCard(),
                    const SizedBox(height: 16),

                    // 30-Day Interactive Calendar
                    ChallengeProgressCalendar(
                      days: _calendarDays,
                      selectedDayNumber: _summary.currentDayNumber,
                      onDayTapped: (day) =>
                          ChallengeProgressCalendar.showDayDetailsSheet(
                              context, day),
                    ),

                    // Optional Buddy Progress Card (if buddy walking)
                    if (other != null) ...[
                      const SizedBox(height: 18),
                      _buildBuddyCard(other),
                    ],

                  ],
                ),
    );
  }

  Widget _buildScenarioSelector() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          _buildScenarioChip('Active (Day 8)', ChallengeProgressScenario.active),
          const SizedBox(width: 6),
          _buildScenarioChip('Target Met', ChallengeProgressScenario.todayTargetMet),
          const SizedBox(width: 6),
          _buildScenarioChip('Missed Day', ChallengeProgressScenario.missedDay),
          const SizedBox(width: 6),
          _buildScenarioChip('30 Days Done', ChallengeProgressScenario.completed30Days),
          const SizedBox(width: 6),
          _buildScenarioChip('Unverified', ChallengeProgressScenario.unverifiedDay),
        ],
      ),
    );
  }

  Widget _buildScenarioChip(String label, ChallengeProgressScenario scenarioChoice) {
    final isSelected = _scenario == scenarioChoice;
    return InkWell(
      key: Key('scenario_${scenarioChoice.name}'),
      onTap: () => _setScenario(scenarioChoice),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF0FA958) : Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isSelected ? const Color(0xFF0FA958) : const Color(0xFFCBD5E1),
          ),
        ),
        child: Text(
          label,
          style: GoogleFonts.dmSans(
            fontSize: 11,
            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
            color: isSelected ? Colors.white : const Color(0xFF334155),
          ),
        ),
      ),
    );
  }

  // Hero Card with Title, Overall Progress, Dates, and Duration
  Widget _buildChallengeHeroCard(
      BuddyChallenge challenge, String dateRangeFormatted) {
    final overallPercent = (_summary.overallProgress * 100).round();

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFF14AE5C),
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF14AE5C).withOpacity(0.25),
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.2),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        'Day ${_summary.currentDayNumber} of 30',
                        style: GoogleFonts.dmSans(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      challenge.title,
                      style: GoogleFonts.dmSans(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        letterSpacing: -0.2,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.18),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.directions_walk_rounded,
                  color: Colors.white,
                  size: 24,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Overall Completion Linear Bar
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              key: const Key('challenge_overall_progress_bar'),
              value: _summary.overallProgress,
              minHeight: 7,
              backgroundColor: Colors.white.withOpacity(0.25),
              valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
            ),
          ),
          const SizedBox(height: 8),

          Wrap(
            alignment: WrapAlignment.spaceBetween,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '${_summary.completedDaysCount} of 30 days completed ($overallPercent%)',
                style: GoogleFonts.dmSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Colors.white.withOpacity(0.92),
                ),
              ),
              Text(
                dateRangeFormatted,
                style: GoogleFonts.dmSans(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  color: Colors.white.withOpacity(0.85),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // Today's Progress Card with Circular / Metric Display and Quick Actions
  Widget _buildTodayProgressCard() {
    final todaySteps = _summary.todaySteps;
    final targetSteps = 10000;
    final progress = _summary.todayProgress;
    final percent = (progress * 100).round();

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.02),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Today\'s Steps',
                      style: GoogleFonts.dmSans(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF1E293B),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Target: 10,000 steps daily',
                      style: GoogleFonts.dmSans(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: const Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              // Current Streak Pill
              Container(
                key: const Key('current_streak_chip'),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF7ED),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFFED7AA)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('🔥', style: TextStyle(fontSize: 13)),
                    const SizedBox(width: 4),
                    Text(
                      '${_summary.currentStreak} Day Streak',
                      style: GoogleFonts.dmSans(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFFC2410C),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),

          // Steps + Progress Circle / Row
          Row(
            children: [
              SizedBox(
                width: 72,
                height: 72,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    CircularProgressIndicator(
                      key: const Key('today_progress_circular_indicator'),
                      value: progress,
                      strokeWidth: 7,
                      backgroundColor: const Color(0xFFE2E8F0),
                      valueColor: AlwaysStoppedAnimation<Color>(
                        progress >= 1.0
                            ? const Color(0xFF0FA958)
                            : const Color(0xFF3B82F6),
                      ),
                    ),
                    Center(
                      child: Text(
                        '$percent%',
                        style: GoogleFonts.dmSans(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFF1E293B),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          _formatNumber(todaySteps),
                          key: const Key('today_step_count_text'),
                          style: GoogleFonts.dmSans(
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                            color: const Color(0xFF1E293B),
                            letterSpacing: -0.5,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '/ 10,000 steps',
                          style: GoogleFonts.dmSans(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: const Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      todaySteps >= targetSteps
                          ? 'Daily target completed! 🎉 Keep it going!'
                          : '${_formatNumber(targetSteps - todaySteps)} steps remaining today',
                      style: GoogleFonts.dmSans(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: todaySteps >= targetSteps
                            ? const Color(0xFF0FA958)
                            : const Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (widget.showSimulationControls) ...[
            const SizedBox(height: 16),
            // Simulation controls for evaluation
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      key: const Key('simulate_step_button'),
                      onPressed: () => _simulateAddSteps(1000),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        side: const BorderSide(color: Color(0xFFCBD5E1)),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      child: Text(
                        '+1,000 Steps',
                        style: GoogleFonts.dmSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF334155),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ElevatedButton(
                      key: const Key('simulate_complete_today_button'),
                      onPressed: _simulateCompleteToday,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF0FA958),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      child: Text(
                        'Complete (10k)',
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
          ],
        ],
      ),
    );
  }

  // Challenge Video Entry Point: Share Your Progress
  Widget _buildShareProgressVideoCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.02),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: const Color(0xFFE8FDF0),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFB7F1CD)),
            ),
            child: const Icon(
              Icons.video_call_rounded,
              color: Color(0xFF0FA958),
              size: 26,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Share Your Progress',
                  style: GoogleFonts.dmSans(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF1E293B),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Post a video check-in to Stories for Day ${_summary.currentDayNumber}',
                  style: GoogleFonts.dmSans(
                    fontSize: 11.5,
                    color: const Color(0xFF64748B),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          ElevatedButton(
            key: const Key('share_progress_video_button'),
            onPressed: _openVideoSubmissionFlow,
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF0FA958),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              elevation: 0,
            ),
            child: Text(
              'Post Video',
              style: GoogleFonts.dmSans(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _openVideoSubmissionFlow() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CreateStoryPage(
          initialChallengeId: _challenge?.id,
          initialChallengeTitle: _challenge?.title,
        ),
      ),
    );
  }

  // Strict Policy Card
  Widget _buildStrictPolicyCard() {
    final targetLabel = (_challenge?.timeLabel?.isNotEmpty == true)
        ? _challenge!.timeLabel!
        : '${NumberFormat('#,###').format(ChallengeTaskConfig.parseDailyStepsTarget(_challenge?.title, fallback: 10000))} steps/day';
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.shield_outlined,
            size: 20,
            color: Color(0xFF0FA958),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Strict Missed-Day Policy',
                  style: GoogleFonts.dmSans(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF1E293B),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Daily target ($targetLabel) must be logged every consecutive day. Missed days break your streak and fail the challenge. Unverified days remain pending and are never counted as failures.',
                  style: GoogleFonts.dmSans(
                    fontSize: 11.5,
                    color: const Color(0xFF64748B),
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // State-specific alerts
  Widget _buildMissedDayAlert() {
    final missed = _summary.firstMissedDay;
    final dayNum = missed?.dayNumber ?? 4;
    final stepsStr = missed?.formattedSteps ?? '7,300';

    return Container(
      key: const Key('missed_day_alert_card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF1F2),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFFECDD3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.error_outline_rounded,
              color: Color(0xFFE11D48), size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Challenge Notice: Strict Policy Triggered',
                  style: GoogleFonts.dmSans(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF9F1239),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Day $dayNum missed the 10,000-step target ($stepsStr steps recorded). Streak continuity has been reset under strict rules.',
                  style: GoogleFonts.dmSans(
                    fontSize: 12,
                    color: const Color(0xFFBE123C),
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTargetAchievedAlert() {
    return Container(
      key: const Key('target_achieved_alert_card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFE8FDF0),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFB7F1CD)),
      ),
      child: Row(
        children: [
          const Icon(Icons.check_circle_rounded,
              color: Color(0xFF0FA958), size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Target achieved for today! (${(_challenge?.timeLabel?.isNotEmpty == true) ? _challenge!.timeLabel! : '${NumberFormat('#,###').format(ChallengeTaskConfig.parseDailyStepsTarget(_challenge?.title, fallback: 10000))} steps'}) Your streak continues.',
              style: GoogleFonts.dmSans(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: const Color(0xFF065F46),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChallengeCompletedCelebrationAlert() {
    final totalDays = _summary.totalDays > 0
        ? _summary.totalDays
        : ChallengeTaskConfig.parseDurationDays(_challenge?.durationLabel, fallback: 30);
    return Container(
      key: const Key('challenge_completed_celebration_card'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF3C7),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFFCD34D)),
      ),
      child: Row(
        children: [
          const Text('🏆', style: TextStyle(fontSize: 28)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$totalDays-Day Challenge Conquered!',
                  style: GoogleFonts.dmSans(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: const Color(0xFF92400E),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'All $totalDays days completed! Claim your victory reward below.',
                  style: GoogleFonts.dmSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: const Color(0xFF78350F),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUnverifiedNoticeAlert() {
    return Container(
      key: const Key('unverified_notice_alert_card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFFDE68A)),
      ),
      child: Row(
        children: [
          const Icon(Icons.info_outline_rounded,
              color: Color(0xFFD97706), size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Data synchronization pending for Day 5. Unavailable health data is marked unverified and does not fail your challenge.',
              style: GoogleFonts.dmSans(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: const Color(0xFF92400E),
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBuddyCard(ChallengeParticipant buddy) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${buddy.name}\'s Progress',
            style: GoogleFonts.dmSans(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF1E293B),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              CircleAvatar(
                radius: 16,
                backgroundColor: const Color(0xFFEFF6FF),
                child: Text(
                  buddy.name.isNotEmpty ? buddy.name[0] : 'B',
                  style: GoogleFonts.dmSans(
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF3B82F6),
                    fontSize: 13,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: LinearProgressIndicator(
                    value: buddy.progress,
                    minHeight: 6,
                    backgroundColor: const Color(0xFFE2E8F0),
                    valueColor:
                        const AlwaysStoppedAnimation<Color>(Color(0xFF3B82F6)),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                '${(buddy.progress * 100).round()}%',
                style: GoogleFonts.dmSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF3B82F6),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }


  void _showRulesDialog(BuildContext context) {
    final totalDays = _summary.totalDays > 0
        ? _summary.totalDays
        : ChallengeTaskConfig.parseDurationDays(_challenge?.durationLabel, fallback: 30);
    final targetLabel = (_challenge?.timeLabel?.isNotEmpty == true)
        ? _challenge!.timeLabel!
        : '${NumberFormat('#,###').format(ChallengeTaskConfig.parseDailyStepsTarget(_challenge?.title, fallback: 10000))} steps/day';
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          '$totalDays-Day Challenge Rules',
          style: GoogleFonts.dmSans(fontWeight: FontWeight.w700, fontSize: 17),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildRuleRow('1', 'Complete your daily target ($targetLabel) every calendar day.'),
            const SizedBox(height: 8),
            _buildRuleRow('2', 'Strict Missed-Day Policy: Missed days break streak.'),
            const SizedBox(height: 8),
            _buildRuleRow('3', 'Unverified days are pending, not failures.'),
            const SizedBox(height: 8),
            _buildRuleRow('4', 'Complete all $totalDays days to claim your Tribe reward.'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Understood'),
          ),
        ],
      ),
    );
  }

  Widget _buildRuleRow(String number, String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CircleAvatar(
          radius: 10,
          backgroundColor: const Color(0xFFE8FDF0),
          child: Text(
            number,
            style: GoogleFonts.dmSans(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF0FA958),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: GoogleFonts.dmSans(fontSize: 12.5, color: const Color(0xFF475569)),
          ),
        ),
      ],
    );
  }

  String _formatNumber(int number) {
    return number.toString().replaceAllMapped(
          RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
          (Match m) => '${m[1]},',
        );
  }
}
