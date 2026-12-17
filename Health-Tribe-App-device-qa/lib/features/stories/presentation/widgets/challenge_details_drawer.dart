import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/core/models/buddy_model.dart';
import 'package:health_tribe_app/features/challenges/models/challenge_model.dart';
import 'package:health_tribe_app/features/challenges/providers/challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_experience.dart';
import 'package:health_tribe_app/features/discover/presentation/screens/discover_page.dart';
import 'package:health_tribe_app/features/rewards/widgets/coins_earned_celebration_sheet.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/ongoing_challenge_page.dart';

class ChallengeDetailsDrawer extends ConsumerStatefulWidget {
  final String challengeTitle;
  final String challengeId;
  final String? description;
  final int participantsCount;

  const ChallengeDetailsDrawer({
    super.key,
    this.challengeTitle = '7 Day Running',
    this.challengeId = 'challenge_running_7day',
    this.description,
    this.participantsCount = 0,
  });

  static Future<void> show(
    BuildContext context, {
    String challengeTitle = '7 Day Running',
    String challengeId = 'challenge_running_7day',
    String? description,
    int participantsCount = 0,
  }) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => ChallengeDetailsDrawer(
        challengeTitle: challengeTitle,
        challengeId: challengeId,
        description: description,
        participantsCount: participantsCount,
      ),
    );
  }

  @override
  ConsumerState<ChallengeDetailsDrawer> createState() => _ChallengeDetailsDrawerState();
}

class _ChallengeDetailsDrawerState extends ConsumerState<ChallengeDetailsDrawer> {
  final List<Map<String, String>> _topParticipants = const [];

  ChallengeTemplate _resolveTemplate() {
    return ChallengeTemplate(
      id: widget.challengeId,
      title: widget.challengeTitle,
      description: widget.description ??
          'Join our ${widget.challengeTitle} Challenge! Each day, push your limits to build endurance and achieve your fitness goals.',
      durationLabel: '7 Days',
      timeLabel: 'Habit',
      intensityLabel: 'LOW',
    );
  }

  String _resolveCanonicalId() {
    final coordinator = ref.read(challengesCoordinatorProvider);
    final catalog = coordinator.catalog;

    if (catalog.any((c) => c.id == widget.challengeId)) {
      return widget.challengeId;
    }
    if (widget.challengeId == 'mock-7-day-running') return 'challenge_running_7day';
    if (widget.challengeId == 'challenge_klik_meal_1') return 'challenge_snap_meal';
    if (widget.challengeId == 'mock-14-day-morning-walk') return 'challenge_walking_10k';

    final norm = widget.challengeTitle.toLowerCase().trim();
    for (final c in catalog) {
      final cNorm = c.title.toLowerCase().trim();
      if (cNorm == norm ||
          (norm.contains('running') && cNorm.contains('running')) ||
          (norm.contains('klik') && cNorm.contains('snap')) ||
          (norm.contains('10,000') && cNorm.contains('10,000')) ||
          (norm.contains('10k') && cNorm.contains('10k'))) {
        return c.id;
      }
    }
    return widget.challengeId;
  }

  void _openResolvedChallenge(String canonicalId) {
    final discoverChallenges = ref.read(discoverChallengesProvider).allChallenges;
    final match = discoverChallenges
        .where((c) => c.id == canonicalId)
        .firstOrNull;
    if (match != null) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => buildChallengeExperience(challenge: match),
        ),
      );
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => OngoingChallengePage(challengeId: canonicalId),
      ),
    );
  }

  Future<void> _handleJoinChallenge() async {
    final canonicalId = _resolveCanonicalId();
    final coordinator = ref.read(challengesCoordinatorProvider.notifier);
    final isAlreadyJoined = ref.read(challengesCoordinatorProvider).isEnrolled(canonicalId);

    if (isAlreadyJoined) {
      Navigator.pop(context);
      _openResolvedChallenge(canonicalId);
      return;
    }

    await coordinator.enrollInChallenge(
      challengeId: canonicalId,
      mode: ChallengeParticipationMode.solo,
    );

    if (!mounted) return;

    // Show celebration drawer for the reward earned upon joining
    await CoinsEarnedCelebrationSheet.show(
      context,
      coins: 5,
      reason: 'joining this challenge',
      primaryActionLabel: 'View Challenge',
      onPrimaryAction: () {
        Navigator.pop(context); // Close celebration sheet
        Navigator.pop(context); // Close details drawer
        _openResolvedChallenge(canonicalId);
      },
    );
  }

  void _handleViewCreator() {
    Navigator.pop(context);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const DiscoverPage(showBackButton: true),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final template = _resolveTemplate();
    final canonicalId = _resolveCanonicalId();
    final isJoined = ref.watch(challengesCoordinatorProvider).isEnrolled(canonicalId);
    final title = template.title == '7 Day Running' || widget.challengeTitle == '7 Days Running'
        ? '7 Day Running'
        : template.title;
    final description = widget.description ?? template.description;

    return Material(
      color: const Color(0xFF242424),
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Top Drag Handle and Close Button
                Stack(
                  alignment: Alignment.center,
                  children: [
                    Center(
                      child: Container(
                        width: 44,
                        height: 4.5,
                        decoration: BoxDecoration(
                          color: Colors.white30,
                          borderRadius: BorderRadius.circular(2.5),
                        ),
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: GestureDetector(
                        onTap: () => Navigator.pop(context),
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white.withOpacity(0.12),
                          ),
                          child: const Icon(
                            Icons.close_rounded,
                            color: Colors.white70,
                            size: 18,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // Challenge Title
                Text(
                  title,
                  style: GoogleFonts.dmSans(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 8),

                // Description
                Text(
                  description ?? '',
                  style: GoogleFonts.dmSans(
                    color: Colors.white70,
                    fontSize: 13.5,
                    height: 1.4,
                    fontWeight: FontWeight.w400,
                  ),
                ),
                const SizedBox(height: 18),

                // Creator Card: "CREATED BY HEALTH TRIBE"
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF333333),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    children: [
                      // Green Tribe Avatar
                      Container(
                        width: 42,
                        height: 42,
                        decoration: const BoxDecoration(
                          color: Color(0xFF14AE5C),
                          shape: BoxShape.circle,
                        ),
                        child: Center(
                          child: CustomPaint(
                            size: const Size(22, 18),
                            painter: _TribeHornsPainter(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'CREATED BY',
                              style: GoogleFonts.dmSans(
                                color: Colors.white54,
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.8,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    'HEALTH TRIBE',
                                    style: GoogleFonts.dmSans(
                                      color: Colors.white,
                                      fontSize: 14,
                                      fontWeight: FontWeight.bold,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 5),
                                const Icon(
                                  Icons.check_circle_rounded,
                                  color: Color(0xFF14AE5C),
                                  size: 16,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      GestureDetector(
                        onTap: _handleViewCreator,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.12),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Text(
                            'View',
                            style: GoogleFonts.dmSans(
                              color: Colors.white,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),

                // Joined Count Header
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          const Icon(
                            Icons.people_alt_outlined,
                            color: Colors.white70,
                            size: 18,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'Participants',
                              style: GoogleFonts.dmSans(
                                color: Colors.white,
                                fontSize: 14.5,
                                fontWeight: FontWeight.bold,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      '${widget.participantsCount} Joined',
                      style: GoogleFonts.dmSans(
                        color: const Color(0xFFF2C94C),
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              if (_topParticipants.isNotEmpty) ...[
                const SizedBox(height: 14),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: _topParticipants.length,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 4,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 10,
                    childAspectRatio: 0.82,
                  ),
                  itemBuilder: (context, index) {
                    final participant = _topParticipants[index];
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircleAvatar(
                          radius: 24,
                          backgroundColor: Colors.white12,
                          backgroundImage: NetworkImage(participant['avatar']!),
                          onBackgroundImageError: (_, __) {},
                          child: const Icon(Icons.person, color: Colors.white30, size: 22),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          participant['name']!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: GoogleFonts.dmSans(
                            color: Colors.white70,
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ],
              const SizedBox(height: 20),

              // Join Challenge Action Button
              SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton(
                  onPressed: _handleJoinChallenge,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isJoined
                        ? Colors.white.withOpacity(0.18)
                        : const Color(0xFF14AE5C),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(26),
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (isJoined) ...[
                        const Icon(Icons.check_rounded, color: Colors.white, size: 20),
                        const SizedBox(width: 8),
                      ],
                      Text(
                        isJoined ? 'View Challenge' : 'Join Challenge',
                        style: GoogleFonts.dmSans(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
 }
}

class _TribeHornsPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;

    final path = Path();
    // Horns shape: curves from top left down to center, across to top right
    path.moveTo(0, 3);
    path.quadraticBezierTo(size.width * 0.25, size.height * 0.45, size.width * 0.5, size.height * 0.45);
    path.quadraticBezierTo(size.width * 0.75, size.height * 0.45, size.width, 3);

    // Center vertical line down
    path.moveTo(size.width * 0.5, size.height * 0.45);
    path.lineTo(size.width * 0.5, size.height);

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
