import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/models/buddy_model.dart';
import 'package:health_tribe_app/core/services/buddy_service.dart';
import 'package:health_tribe_app/features/challenges/domain/models/challenge_task_config.dart';
import 'package:health_tribe_app/features/challenges/models/challenge_model.dart';
import 'package:health_tribe_app/features/challenges/providers/challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/ongoing_challenge_page.dart';
import 'package:health_tribe_app/features/challenges/services/challenge_mock_service.dart';

/// Phase 2: Challenge Acceptance Screen
/// Refined acceptance flow using canonical ChallengesCoordinator.
class ChallengeAcceptancePage extends ConsumerStatefulWidget {
  final ChallengeTemplate template;
  final bool initialIsSolo;
  final List<BuddyProfile> selectedBuddies;

  const ChallengeAcceptancePage({
    super.key,
    required this.template,
    this.initialIsSolo = true,
    this.selectedBuddies = const [],
  });

  @override
  ConsumerState<ChallengeAcceptancePage> createState() =>
      _ChallengeAcceptancePageState();
}

class _ChallengeAcceptancePageState
    extends ConsumerState<ChallengeAcceptancePage> {
  late bool _isSolo;
  late List<BuddyProfile> _selectedBuddies;
  bool _rulesAcknowledged = true;
  bool _isSuccess = false;
  BuddyChallenge? _createdChallenge;

  @override
  void initState() {
    super.initState();
    _isSolo = widget.initialIsSolo;
    _selectedBuddies = List.from(widget.selectedBuddies);
  }

  Future<void> _confirmAcceptance() async {
    if (!_rulesAcknowledged) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please acknowledge the rules to proceed.'),
          backgroundColor: Color(0xFFEF4444),
        ),
      );
      return;
    }

    final mode = _isSolo
        ? ChallengeParticipationMode.solo
        : ChallengeParticipationMode.buddy;
    final buddyNames = _selectedBuddies.map((b) => b.name).toList();
    final totalDays = ChallengeTaskConfig.parseDurationDays(
      widget.template.durationLabel,
      fallback: 30,
    );
    final dailyTargetSteps = ChallengeTaskConfig.parseDailyStepsTarget(
      widget.template.timeLabel ?? widget.template.title,
    );

    final fallback = UnifiedChallenge(
      id: widget.template.id,
      title: widget.template.title,
      description: widget.template.description ?? '',
      category: 'Challenge',
      totalDays: totalDays,
      durationLabel: widget.template.durationLabel ?? '$totalDays Days',
      dailyTargetSteps: dailyTargetSteps,
      targetLabel: widget.template.timeLabel ?? '10,000 steps/day',
    );

    // 1. Authoritative enrollment via coordinator (if ProviderScope available)
    try {
      await ref.read(challengesCoordinatorProvider.notifier).enrollInChallenge(
            challengeId: widget.template.id,
            mode: mode,
            invitedBuddyNames: buddyNames,
            context: mounted ? context : null,
            fallbackChallenge: fallback,
          );
    } catch (_) {}

    // 2. Keep ChallengeMockService synchronized for legacy UI/tests
    BuddyChallenge challenge;
    try {
      challenge = ChallengeMockService.acceptChallenge(
        template: widget.template,
        isSolo: _isSolo,
        invitedBuddies: _selectedBuddies,
      );
    } catch (_) {
      challenge = BuddyChallenge(
        id: widget.template.id,
        title: widget.template.title,
        subtitle: widget.template.description,
        durationLabel: widget.template.durationLabel ?? '$totalDays Days',
        timeLabel: widget.template.timeLabel ?? '10,000 steps/day',
        intensityLabel: widget.template.intensityLabel ?? 'LOW',
        progress: 0.0,
        isFinished: false,
        status: 'ACTIVE',
        buddyName: _isSolo || _selectedBuddies.isEmpty ? null : _selectedBuddies.first.name,
        updatedAt: DateTime.now(),
        participants: const [],
      );
    }

    // 3. Dispatch server buddy invite / challenge creation when friends are selected
    if (!_isSolo && _selectedBuddies.isNotEmpty) {
      final friendIds = _selectedBuddies
          .map((b) => b.id.trim())
          .where((id) => id.isNotEmpty)
          .toList();
      if (friendIds.isNotEmpty) {
        unawaited(
          BuddyService.sendChallenge(
            templateId: widget.template.id,
            friendIds: friendIds,
          ).catchError((_) => null),
        );
      }
    }

    if (!mounted) return;
    setState(() {
      _createdChallenge = challenge;
      _isSuccess = true;
    });
  }

  void _navigateToOngoingDashboard() {
    final challenge = _createdChallenge;
    if (challenge == null) return;

    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        settings: const RouteSettings(name: '/ongoing_challenge'),
        builder: (_) => OngoingChallengePage(
          challengeId: challenge.id,
          initialChallenge: challenge,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isSuccess) {
      return _buildSuccessView();
    }

    final duration = widget.template.durationLabel ?? '30 Days';
    final target = widget.template.timeLabel ?? '10,000 steps/day';

    return Scaffold(
      backgroundColor: const Color(0xFFFAFAFA),
      appBar: AppBar(
        backgroundColor: const Color(0xFFFAFAFA),
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            color: Color(0xFF1E293B),
            size: 20,
          ),
          onPressed: () => Navigator.maybePop(context),
        ),
        centerTitle: true,
        title: Text(
          'Accept Challenge',
          style: GoogleFonts.dmSans(
            color: const Color(0xFF1E293B),
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      bottomNavigationBar: Container(
        color: Colors.white,
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          MediaQuery.of(context).viewPadding.bottom + 14,
        ),
        child: SizedBox(
          height: 52,
          child: ElevatedButton(
            key: const Key('confirm_acceptance_button'),
            onPressed: _confirmAcceptance,
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF0FA958),
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            child: Text(
              'I Accept the Challenge',
              style: GoogleFonts.dmSans(
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
      body: ListView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          // Challenge summary card
          _buildSummaryCard(duration: duration, target: target),
          const SizedBox(height: 18),

          // Participation type toggle (Solo by default)
          _buildParticipationSection(),
          const SizedBox(height: 18),

          // Rules & expectations
          _buildRulesCard(),
          const SizedBox(height: 18),

          // Acknowledgment checkbox
          _buildAcknowledgmentTile(),
        ],
      ),
    );
  }

  Widget _buildSummaryCard({
    required String duration,
    required String target,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.02),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: const Color(0xFFE8FDF0),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.emoji_events_rounded,
                  color: Color(0xFF0FA958),
                  size: 24,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.template.title,
                      style: GoogleFonts.dmSans(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF1E293B),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Consistency Habit Challenge',
                      style: GoogleFonts.dmSans(
                        fontSize: 12.5,
                        color: const Color(0xFF64748B),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(height: 1, color: Color(0xFFF1F5F9)),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _buildMetricPill(
                  label: 'Duration',
                  value: duration,
                  icon: Icons.calendar_today_rounded,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildMetricPill(
                  label: 'Daily Target',
                  value: target,
                  icon: Icons.directions_walk_rounded,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.access_time_rounded,
                  size: 16,
                  color: Color(0xFF64748B),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Starts: Today • Concludes in ${widget.template.durationLabel ?? '30 Days'}',
                    style: GoogleFonts.dmSans(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFF475569),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMetricPill({
    required String label,
    required String value,
    required IconData icon,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFF1F5F9)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: const Color(0xFF0FA958)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.dmSans(
                    fontSize: 11.5,
                    color: const Color(0xFF64748B),
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: GoogleFonts.dmSans(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF1E293B),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildParticipationSection() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Participation Mode',
            style: GoogleFonts.dmSans(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF1E293B),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _buildParticipationOption(
                  title: 'Solo Challenge',
                  subtitle: 'Walk independently',
                  isSelected: _isSolo,
                  icon: Icons.person_rounded,
                  onTap: () => setState(() => _isSolo = true),
                  keyName: 'participation_solo_option',
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildParticipationOption(
                  title: 'With Buddy',
                  subtitle: 'Shared accountability',
                  isSelected: !_isSolo,
                  icon: Icons.group_rounded,
                  onTap: () => setState(() => _isSolo = false),
                  keyName: 'participation_buddy_option',
                ),
              ),
            ],
          ),
          if (!_isSolo) ...[
            const SizedBox(height: 16),
            const Divider(height: 1, color: Color(0xFFF1F5F9)),
            const SizedBox(height: 14),
            Text(
              'Select Buddies to Invite (Optional)',
              style: GoogleFonts.dmSans(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: const Color(0xFF475569),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: widget.selectedBuddies.isEmpty
                  ? [
                      Text(
                        'No buddies selected. Challenge will run solo.',
                        style: GoogleFonts.dmSans(
                          fontSize: 12.5,
                          color: const Color(0xFF64748B),
                        ),
                      ),
                    ]
                  : widget.selectedBuddies.map((buddy) {
                final isSelected =
                    _selectedBuddies.any((b) => b.id == buddy.id);
                return FilterChip(
                  key: Key('buddy_chip_${buddy.id}'),
                  selected: isSelected,
                  label: Text(buddy.name),
                  labelStyle: GoogleFonts.dmSans(
                    fontSize: 12.5,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                    color: isSelected
                        ? const Color(0xFF0FA958)
                        : const Color(0xFF475569),
                  ),
                  backgroundColor: const Color(0xFFF8FAFC),
                  selectedColor: const Color(0xFFE8FDF0),
                  checkmarkColor: const Color(0xFF0FA958),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: BorderSide(
                      color: isSelected
                          ? const Color(0xFF0FA958)
                          : const Color(0xFFE2E8F0),
                    ),
                  ),
                  onSelected: (val) {
                    setState(() {
                      if (val) {
                        _selectedBuddies.add(buddy);
                      } else {
                        _selectedBuddies.removeWhere((b) => b.id == buddy.id);
                      }
                    });
                  },
                );
              }).toList(),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildParticipationOption({
    required String title,
    required String subtitle,
    required bool isSelected,
    required IconData icon,
    required VoidCallback onTap,
    required String keyName,
  }) {
    return GestureDetector(
      key: Key(keyName),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFFE8FDF0) : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color:
                isSelected ? const Color(0xFF0FA958) : const Color(0xFFE2E8F0),
            width: isSelected ? 1.8 : 1.0,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  icon,
                  size: 18,
                  color: isSelected
                      ? const Color(0xFF0FA958)
                      : const Color(0xFF64748B),
                ),
                const Spacer(),
                if (isSelected)
                  const Icon(
                    Icons.check_circle_rounded,
                    size: 16,
                    color: Color(0xFF0FA958),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              title,
              style: GoogleFonts.dmSans(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: isSelected
                    ? const Color(0xFF0F766E)
                    : const Color(0xFF1E293B),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: GoogleFonts.dmSans(
                fontSize: 11,
                color: const Color(0xFF64748B),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRulesCard() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.policy_rounded,
                color: Color(0xFF0FA958),
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Rules & Expectations',
                  style: GoogleFonts.dmSans(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF1E293B),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _buildRuleItem(
            icon: Icons.warning_amber_rounded,
            title: 'Strict Missed-Day Policy',
            body:
                'Every single day requires hitting 10,000 steps. Missing a day resets your streak.',
            isWarning: true,
          ),
          const SizedBox(height: 10),
          _buildRuleItem(
            icon: Icons.nightlight_round,
            title: 'Daily Cutoff at 11:59 PM',
            body:
                'Steps logged after midnight will count toward the subsequent day.',
          ),
          const SizedBox(height: 10),
          _buildRuleItem(
            icon: Icons.sync_rounded,
            title: 'Automatic Health Hub Tracking',
            body:
                'No manual fake logs needed. Wear your tracker or carry your phone as you move.',
          ),
        ],
      ),
    );
  }

  Widget _buildRuleItem({
    required IconData icon,
    required String title,
    required String body,
    bool isWarning = false,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isWarning ? const Color(0xFFFFFBEB) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isWarning ? const Color(0xFFFDE68A) : const Color(0xFFF1F5F9),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            icon,
            size: 18,
            color:
                isWarning ? const Color(0xFFD97706) : const Color(0xFF0FA958),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.dmSans(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: isWarning
                        ? const Color(0xFF92400E)
                        : const Color(0xFF1E293B),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  body,
                  style: GoogleFonts.dmSans(
                    fontSize: 11.5,
                    color: isWarning
                        ? const Color(0xFFB45309)
                        : const Color(0xFF64748B),
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAcknowledgmentTile() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        children: [
          Checkbox(
            key: const Key('rules_acknowledgment_checkbox'),
            value: _rulesAcknowledged,
            activeColor: const Color(0xFF0FA958),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(4),
            ),
            onChanged: (val) {
              setState(() => _rulesAcknowledged = val ?? false);
            },
          ),
          Expanded(
            child: GestureDetector(
              onTap: () =>
                  setState(() => _rulesAcknowledged = !_rulesAcknowledged),
              child: Text(
                'I understand the rules and commit to completing the daily step goal.',
                style: GoogleFonts.dmSans(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: const Color(0xFF334155),
                  height: 1.3,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSuccessView() {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Spacer(),
              Container(
                width: 100,
                height: 100,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFFE8FDF0), Color(0xFFD1FAE5)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF10B981).withOpacity(0.2),
                      blurRadius: 24,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.check_circle_rounded,
                  color: Color(0xFF0FA958),
                  size: 58,
                ),
              ),
              const SizedBox(height: 28),
              Text(
                'Challenge Accepted!',
                textAlign: TextAlign.center,
                style: GoogleFonts.dmSans(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  color: const Color(0xFF1E293B),
                  letterSpacing: -0.4,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'You are officially enrolled in the\n${widget.template.title}.\nDay 1 starts today — get moving towards your ${widget.template.timeLabel ?? 'daily goal'}!',
                textAlign: TextAlign.center,
                style: GoogleFonts.dmSans(
                  fontSize: 14.5,
                  color: const Color(0xFF64748B),
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 28),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: _buildSuccessMetric(
                        label: 'Target',
                        value: widget.template.timeLabel ?? '10,000 steps',
                      ),
                    ),
                    Container(width: 1, height: 36, color: const Color(0xFFE2E8F0)),
                    Expanded(
                      child: _buildSuccessMetric(
                        label: 'Duration',
                        value: widget.template.durationLabel ?? '30 Days',
                      ),
                    ),
                    Container(width: 1, height: 36, color: const Color(0xFFE2E8F0)),
                    Expanded(
                      child: _buildSuccessMetric(
                        label: 'Mode',
                        value: _isSolo ? 'Solo' : 'Buddy',
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton(
                  key: const Key('go_to_ongoing_dashboard_button'),
                  onPressed: _navigateToOngoingDashboard,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0FA958),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  child: Text(
                    'Go to Challenge Dashboard',
                    style: GoogleFonts.dmSans(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSuccessMetric({required String label, required String value}) {
    return Column(
      children: [
        Text(
          label,
          style: GoogleFonts.dmSans(
            fontSize: 11.5,
            color: const Color(0xFF64748B),
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: GoogleFonts.dmSans(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF1E293B),
          ),
        ),
      ],
    );
  }
}
