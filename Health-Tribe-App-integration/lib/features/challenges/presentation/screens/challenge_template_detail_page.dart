import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/models/buddy_model.dart';
import 'package:health_tribe_app/core/services/buddy_service.dart';
import 'package:health_tribe_app/features/challenges/domain/models/challenge_task_config.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_acceptance_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/ongoing_challenge_page.dart';
import 'package:health_tribe_app/features/challenges/providers/challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/services/challenge_mock_service.dart';
import 'package:health_tribe_app/shared/widgets/api_error_state.dart';

/// Phase 2: Challenge Details Page
/// Displays comprehensive challenge info, strict missed-day policy,
/// daily tracking explanation, solo default, and leads to Challenge Acceptance.
/// Opening this screen does NOT enroll the user automatically.
class ChallengeTemplateDetailPage extends StatefulWidget {
  final String templateId;
  final ChallengeTemplate? initialTemplate;
  final List<BuddyProfile> availableFriends;

  const ChallengeTemplateDetailPage({
    super.key,
    required this.templateId,
    this.availableFriends = const [],
    this.initialTemplate,
  });

  @override
  State<ChallengeTemplateDetailPage> createState() =>
      _ChallengeTemplateDetailPageState();
}

class _ChallengeTemplateDetailPageState
    extends State<ChallengeTemplateDetailPage> {
  ChallengeTemplate? _template;
  List<BuddyProfile> _friends = const [];
  bool _isLoading = false;
  String? _error;

  // Solo participation is selected by default
  bool _isSolo = true;
  final Set<String> _selectedFriendIds = <String>{};

  @override
  void initState() {
    super.initState();
    _template = widget.initialTemplate;
    _friends = List<BuddyProfile>.from(widget.availableFriends);

    if (_template == null) {
      _loadData();
    }
  }

  Future<void> _loadData() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final detail = await BuddyService.getChallengeTemplateDetail(
        widget.templateId,
      );
      if (detail != null) {
        _template = detail;
      } else {
        _error = 'Challenge details unavailable.';
      }

      if (_friends.isEmpty) {
        try {
          final liveFriends = await BuddyService.getFriends();
          if (liveFriends.isNotEmpty) {
            _friends = liveFriends;
          }
        } catch (_) {}
      }
    } catch (e) {
      _error = 'Failed to load challenge details.';
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  void _toggleFriend(BuddyProfile friend) {
    if (friend.id.trim().isEmpty) return;
    setState(() {
      if (_selectedFriendIds.contains(friend.id)) {
        _selectedFriendIds.remove(friend.id);
      } else {
        _selectedFriendIds.add(friend.id);
      }
    });
  }

  bool get _isAlreadyEnrolled {
    final id = _template?.id ?? widget.templateId;
    final title = _template?.title ?? widget.initialTemplate?.title;
    if (ChallengeMockService.acceptedChallenges.any(
      (c) => c.id == id || (title != null && c.title == title),
    )) {
      return true;
    }
    try {
      final container = ProviderScope.containerOf(context, listen: false);
      return container.read(challengesCoordinatorProvider).isEnrolled(id);
    } catch (_) {
      return false;
    }
  }

  void _goToAcceptancePage() {
    final template = _template ?? widget.initialTemplate;
    if (template == null) return;

    if (_isAlreadyEnrolled) {
      Navigator.push(
        context,
        MaterialPageRoute(
          settings: const RouteSettings(name: '/ongoing_challenge'),
          builder: (_) => OngoingChallengePage(challengeId: template.id),
        ),
      );
      return;
    }

    final selectedBuddies = _friends
        .where((f) => _selectedFriendIds.contains(f.id))
        .toList();

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChallengeAcceptancePage(
          template: template,
          initialIsSolo: _isSolo,
          selectedBuddies: selectedBuddies,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final template = _template ?? widget.initialTemplate;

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
          'Challenge Details',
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
          10,
          16,
          MediaQuery.of(context).viewPadding.bottom + 12,
        ),
        child: SizedBox(
          height: 52,
          child: ElevatedButton(
            key: const Key('accept_challenge_button'),
            onPressed: template == null ? null : _goToAcceptancePage,
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF0FA958),
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            child: Text(
              _isAlreadyEnrolled ? 'View Challenge Progress' : 'Accept Challenge',
              style: GoogleFonts.dmSans(
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
      body: _isLoading && template == null
          ? const Center(
              child: CircularProgressIndicator(color: Color(0xFF0FA958)),
            )
          : (template == null || _error != null)
              ? ApiErrorState(onRetry: _loadData)
              : ListView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  children: [
                    // Visual Banner & Hero Info
                    _buildHeroBanner(template),
                    const SizedBox(height: 18),

                    // Metrics Grid (Duration, Daily Target, Level)
                    _buildMetricsGrid(template),
                    const SizedBox(height: 18),

                    // Objective & Description
                    _buildObjectiveCard(template),
                    const SizedBox(height: 18),

                    // Strict Rules & Missed-Day Policy Card
                    _buildStrictRulesCard(),
                    const SizedBox(height: 18),

                    // Daily Tracking Explanation Card
                    _buildDailyTrackingCard(),
                    const SizedBox(height: 18),

                    // Start/End Date Preview
                    _buildTimelinePreview(template),
                    const SizedBox(height: 18),

                    // Participation Mode: Solo (Default) vs Buddy
                    _buildParticipationModeSection(),
                  ],
                ),
    );
  }

  Widget _buildHeroBanner(ChallengeTemplate? template) {
    final title = template?.title ?? '30-Day 10,000 Steps Challenge';

    return Container(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFE8FDF0), Color(0xFFD1FAE5)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFB7F1CD)),
      ),
      padding: const EdgeInsets.all(20),
      child: Row(
        children: [
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF0FA958).withOpacity(0.12),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: const Icon(
              Icons.directions_walk_rounded,
              color: Color(0xFF0FA958),
              size: 32,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0FA958),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    'FEATURED CHALLENGE',
                    style: GoogleFonts.dmSans(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  title,
                  style: GoogleFonts.dmSans(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF1E293B),
                    height: 1.25,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMetricsGrid(ChallengeTemplate? template) {
    final duration = template?.durationLabel ?? '30 Days';
    final target = template?.timeLabel ?? '10,000 steps/day';
    final intensity = template?.intensityLabel ?? 'Beginner';

    return Row(
      children: [
        Expanded(
          child: _buildMetricTile(
            label: 'Duration',
            value: duration,
            icon: Icons.calendar_month_rounded,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _buildMetricTile(
            label: 'Daily Target',
            value: target,
            icon: Icons.speed_rounded,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _buildMetricTile(
            label: 'Intensity',
            value: intensity,
            icon: Icons.bolt_rounded,
          ),
        ),
      ],
    );
  }

  Widget _buildMetricTile({
    required String label,
    required String value,
    required IconData icon,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: const Color(0xFF0FA958)),
          const SizedBox(height: 8),
          Text(
            label,
            style: GoogleFonts.dmSans(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: const Color(0xFF64748B),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.dmSans(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF1E293B),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildObjectiveCard(ChallengeTemplate? template) {
    final description = template?.description ??
        'Walk 10,000 steps daily for 30 consecutive days. Consistency is key — build enduring cardiovascular health and mental vitality.';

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
            'Objective & Description',
            style: GoogleFonts.dmSans(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF1E293B),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            description,
            style: GoogleFonts.dmSans(
              fontSize: 13,
              color: const Color(0xFF475569),
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStrictRulesCard() {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFFDE68A)),
      ),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.warning_amber_rounded,
                color: Color(0xFFD97706),
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Strict Missed-Day Policy',
                  style: GoogleFonts.dmSans(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF92400E),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '• A single missed day will immediately break your streak.\n'
            '• Each day\'s target (${(_template?.timeLabel?.isNotEmpty == true) ? _template!.timeLabel! : 'daily goal'}) must be completed before 11:59 PM.\n'
            '• Days cannot be made up retroactively.\n'
            '• Completing all ${ChallengeTaskConfig.parseDurationDays(_template?.durationLabel, fallback: 30)} consecutive days earns exclusive Tribe Badges & Rewards.',
            style: GoogleFonts.dmSans(
              fontSize: 12.5,
              color: const Color(0xFFB45309),
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDailyTrackingCard() {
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
                Icons.track_changes_rounded,
                color: Color(0xFF0FA958),
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'How Daily Tracking Works',
                  style: GoogleFonts.dmSans(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF1E293B),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'Your daily steps are synced automatically via Apple Health or Android Health Connect through the Health Hub. Just keep your device or smartwatch on you throughout the day.',
            style: GoogleFonts.dmSans(
              fontSize: 12.5,
              color: const Color(0xFF475569),
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTimelinePreview(ChallengeTemplate? template) {
    final totalDays =
        ChallengeTaskConfig.parseDurationDays(template?.durationLabel, fallback: 30);
    final now = DateTime.now();
    final endDate = now.add(Duration(days: totalDays));
    final endFormatted = '${endDate.day}/${endDate.month}/${endDate.year}';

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
            'Challenge Timeline Preview',
            style: GoogleFonts.dmSans(
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF1E293B),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _buildTimelineNode(
                  label: 'Start Date',
                  date: 'Today',
                  isCompleted: true,
                ),
              ),
              Container(
                width: 30,
                height: 2,
                color: const Color(0xFF0FA958),
                margin: const EdgeInsets.symmetric(horizontal: 4),
              ),
              Expanded(
                child: _buildTimelineNode(
                  label: 'Day $totalDays Finale',
                  date: endFormatted,
                  isCompleted: false,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTimelineNode({
    required String label,
    required String date,
    required bool isCompleted,
  }) {
    return Column(
      children: [
        CircleAvatar(
          radius: 14,
          backgroundColor: isCompleted
              ? const Color(0xFF0FA958)
              : const Color(0xFFF1F5F9),
          child: Icon(
            isCompleted ? Icons.play_arrow_rounded : Icons.flag_rounded,
            size: 16,
            color: isCompleted ? Colors.white : const Color(0xFF94A3B8),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          label,
          style: GoogleFonts.dmSans(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: const Color(0xFF1E293B),
          ),
        ),
        Text(
          date,
          style: GoogleFonts.dmSans(
            fontSize: 11,
            color: const Color(0xFF64748B),
          ),
        ),
      ],
    );
  }

  Widget _buildParticipationModeSection() {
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
                child: _buildParticipationTile(
                  title: 'Solo Participation',
                  subtitle: 'Default choice',
                  isSelected: _isSolo,
                  icon: Icons.person_rounded,
                  onTap: () => setState(() => _isSolo = true),
                  keyName: 'detail_solo_choice',
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildParticipationTile(
                  title: 'Invite Buddies',
                  subtitle: 'Optional buddy walk',
                  isSelected: !_isSolo,
                  icon: Icons.group_rounded,
                  onTap: () => setState(() => _isSolo = false),
                  keyName: 'detail_buddy_choice',
                ),
              ),
            ],
          ),
          if (!_isSolo) ...[
            const SizedBox(height: 16),
            const Divider(height: 1, color: Color(0xFFF1F5F9)),
            const SizedBox(height: 12),
            Text(
              'Select Buddies to Invite',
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
              children: _friends.map((friend) {
                final selected = _selectedFriendIds.contains(friend.id);
                return FilterChip(
                  key: Key('detail_buddy_chip_${friend.id}'),
                  selected: selected,
                  label: Text(friend.name),
                  labelStyle: GoogleFonts.dmSans(
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected
                        ? const Color(0xFF0FA958)
                        : const Color(0xFF475569),
                  ),
                  backgroundColor: const Color(0xFFF8FAFC),
                  selectedColor: const Color(0xFFE8FDF0),
                  checkmarkColor: const Color(0xFF0FA958),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: BorderSide(
                      color: selected
                          ? const Color(0xFF0FA958)
                          : const Color(0xFFE2E8F0),
                    ),
                  ),
                  onSelected: (_) => _toggleFriend(friend),
                );
              }).toList(),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildParticipationTile({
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
                fontSize: 12.5,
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
}
