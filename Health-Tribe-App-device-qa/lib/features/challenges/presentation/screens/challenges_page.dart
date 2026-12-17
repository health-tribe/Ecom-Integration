import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/models/buddy_model.dart';
import 'package:health_tribe_app/core/models/workout_model.dart';
import 'package:health_tribe_app/core/services/buddy_service.dart';
import 'package:health_tribe_app/features/challenges/providers/challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_template_detail_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_acceptance_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/first_time_challenge_prompt.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/try_klik_reward_sheet.dart';
import 'package:health_tribe_app/features/transformation/transformpage.dart';
import 'package:health_tribe_app/shared/widgets/api_error_state.dart';
import 'package:health_tribe_app/shared/widgets/app_mascot_image.dart';
import 'package:health_tribe_app/shared/widgets/horizontal_filter_bar.dart';
import 'package:health_tribe_app/features/series/models/series_program.dart';
import 'package:health_tribe_app/features/series/services/series_service.dart';
import 'package:health_tribe_app/features/series/widgets/series_program_card.dart';

class ChallengesPage extends ConsumerStatefulWidget {
  final int initialTab;
  const ChallengesPage({super.key, this.initialTab = 0});

  @override
  ConsumerState<ChallengesPage> createState() => _ChallengesPageState();
}

class _ChallengesPageState extends ConsumerState<ChallengesPage> {
  bool _isLoading = false;
  String? _error;
  late int _selectedTab;
  String _selectedDifficulty = 'ALL'; // 'ALL', 'LOW', 'MEDIUM', 'HIGH'
  String _selectedSeriesDifficulty = 'ALL';

  List<ChallengeTemplate> _templates = const [];
  List<BuddyProfile> _friends = const [];
  List<SeriesProgram> _seriesPrograms = const [];
  bool _isLoadingSeries = false;

  @override
  void initState() {
    super.initState();
    _selectedTab = widget.initialTab;

    // Check & show first-time prompt bottom sheet once per active session
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        FirstTimeChallengePrompt.showIfNeeded(context);
      }
    });

    // Hydrate cache if available
    try {
      final cachedProgs = SeriesService.getCachedActivePrograms();
      if (cachedProgs != null && cachedProgs.isNotEmpty) {
        _seriesPrograms = cachedProgs;
      }
      final cachedTemplates = BuddyService.getCachedChallengeTemplates();
      if (cachedTemplates != null && cachedTemplates.isNotEmpty) {
        _applyTemplates(cachedTemplates);
      } else if (cachedProgs != null && cachedProgs.isNotEmpty && widget.initialTab == 0) {
        _selectedTab = 1;
      }
    } catch (_) {}

    _loadData();
  }

  void _applyTemplates(List<ChallengeTemplate> list) {
    if (mounted) {
      setState(() {
        _templates = List<ChallengeTemplate>.from(list);
        _isLoading = false;
      });
    }
  }

  Future<void> _loadSeriesData({bool forceRefresh = false}) async {
    try {
      final progs = await SeriesService.getActivePrograms(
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
          _seriesPrograms = progs;
          _isLoadingSeries = false;
          if (_templates.isEmpty && _seriesPrograms.isNotEmpty && widget.initialTab == 0) {
            _selectedTab = 1;
          }
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _seriesPrograms = const [];
          _isLoadingSeries = false;
        });
      }
    }
  }

  Future<void> _loadData({bool forceRefresh = false}) async {
    if (_templates.isEmpty) {
      setState(() => _isLoading = true);
    }
    try {
      await _loadSeriesData(forceRefresh: forceRefresh);
    } catch (_) {}

    try {
      List<ChallengeTemplate> fetched = [];
      try {
        fetched = await BuddyService.getChallengeTemplates(
          forceRefresh: forceRefresh,
          onRevalidated: (fresh) {
            if (mounted) {
              _applyTemplates(fresh);
            }
          },
        );
      } catch (_) {}

      List<BuddyProfile> friends = const [];
      try {
        friends = await BuddyService.getFriends();
      } catch (_) {}

      if (!mounted) return;
      _friends = friends;
      _applyTemplates(fetched);
      if (_templates.isEmpty && _seriesPrograms.isNotEmpty && widget.initialTab == 0) {
        setState(() {
          _selectedTab = 1;
        });
      }
    } catch (err) {
      if (mounted) {
        _friends = const [];
        _applyTemplates(const []);
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  // Filter templates by selected difficulty chip
  List<ChallengeTemplate> get _filteredTemplates {
    if (_templates.isEmpty) return const [];
    if (_selectedDifficulty == 'ALL') return _templates;
    return _templates.where((t) {
      final intensity = (t.intensityLabel ?? '').toUpperCase();
      return intensity == _selectedDifficulty;
    }).toList();
  }

  // Handle Start / Accept challenge action
  Future<void> _onStartChallengeTap(ChallengeTemplate template) async {
    // If template has embedded exercise reps/sets, launch Transform exercise detail
    if (template.exercise != null) {
      Exercise? exerciseToPlay;
      try {
        exerciseToPlay = Exercise.fromJson(template.exercise!);
      } catch (_) {}

      if (exerciseToPlay != null) {
        int durationSec = 60;
        final timeStr = template.timeLabel ?? template.durationLabel ?? '';
        if (timeStr.isNotEmpty) {
          final match = RegExp(r'(\d+)').firstMatch(timeStr);
          if (match != null) {
            final val = int.tryParse(match.group(1) ?? '') ?? 1;
            durationSec = timeStr.toLowerCase().contains('sec') ? val : val * 60;
          }
        }

        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ExerciseDetailPage(
              exercises: [exerciseToPlay!],
              initialIndex: 0,
              workoutTitle: template.title,
              sourceType: 'challenge',
              targetDurationSeconds: durationSec,
              onWorkoutFinished: () async {
                await _loadData(forceRefresh: true);
              },
            ),
          ),
        );
        return;
      }
    }

    // For KLIK meal challenge, open the promo/reward sheet
    if (template.id == 'challenge_klik_meal_1') {
      await TryKlikRewardSheet.show(context);
      return;
    }

    // For step & habit challenges, navigate directly to Challenge Acceptance
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChallengeAcceptancePage(
          template: template,
          initialIsSolo: true,
          selectedBuddies: const [],
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  // Open Challenge Details Page
  Future<void> _openChallengeDetails(ChallengeTemplate template) async {
    if (template.id.trim().isEmpty) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChallengeTemplateDetailPage(
          templateId: template.id,
          initialTemplate: template,
          availableFriends: _friends,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFFAFAFA),
      appBar: AppBar(
        backgroundColor: const Color(0xFFFAFAFA),
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            color: Color(0xFF1E293B),
            size: 20,
          ),
          onPressed: () => Navigator.maybePop(context),
        ),
        centerTitle: true,
        title: _buildSegmentedHeader(),
      ),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: () => _loadData(forceRefresh: true),
          color: const Color(0xFF0FA958),
          child: _selectedTab == 1 ? _buildSeriesTab() : _buildChallengeTab(),
        ),
      ),
    );
  }

  // Segmented Header Toggle: [ Challenge ] | [ Series ]
  Widget _buildSegmentedHeader() {
    return Container(
      width: 220,
      height: 38,
      decoration: BoxDecoration(
        color: const Color(0xFFEDEDED),
        borderRadius: BorderRadius.circular(19),
      ),
      padding: const EdgeInsets.all(3),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: () => setState(() => _selectedTab = 0),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                decoration: BoxDecoration(
                  color: _selectedTab == 0 ? Colors.white : Colors.transparent,
                  borderRadius: BorderRadius.circular(16),
                  border: _selectedTab == 0
                      ? Border.all(color: const Color(0xFFE2E8F0))
                      : null,
                ),
                alignment: Alignment.center,
                child: Text(
                  'Challenge',
                  style: GoogleFonts.dmSans(
                    fontSize: 13,
                    fontWeight:
                        _selectedTab == 0 ? FontWeight.w700 : FontWeight.w500,
                    color: _selectedTab == 0
                        ? const Color(0xFF1E293B)
                        : const Color(0xFF64748B),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: GestureDetector(
              onTap: () {
                setState(() => _selectedTab = 1);
                if (_seriesPrograms.isEmpty) {
                  _loadSeriesData();
                }
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                decoration: BoxDecoration(
                  color: _selectedTab == 1 ? Colors.white : Colors.transparent,
                  borderRadius: BorderRadius.circular(16),
                  border: _selectedTab == 1
                      ? Border.all(color: const Color(0xFFE2E8F0))
                      : null,
                ),
                alignment: Alignment.center,
                child: Text(
                  'Series',
                  style: GoogleFonts.dmSans(
                    fontSize: 13,
                    fontWeight:
                        _selectedTab == 1 ? FontWeight.w700 : FontWeight.w500,
                    color: _selectedTab == 1
                        ? const Color(0xFF1E293B)
                        : const Color(0xFF64748B),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSeriesTab() {
    if (_isLoadingSeries && _seriesPrograms.isEmpty) {
      return const Center(
        child:
            CircularProgressIndicator(color: Color(0xFF0FA958), strokeWidth: 2),
      );
    }

    final filteredPrograms = _selectedSeriesDifficulty == 'ALL'
        ? _seriesPrograms
        : _seriesPrograms
            .where((p) =>
                p.difficulty.toUpperCase() == _selectedSeriesDifficulty)
            .toList();

    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          HorizontalFilterBar<String>(
            padding: EdgeInsets.zero,
            items: const ['ALL', 'BEGINNER', 'ADVANCED', 'EXPERT'],
            selectedItem: _selectedSeriesDifficulty,
            labelBuilder: (item) => item,
            onSelected: (item) =>
                setState(() => _selectedSeriesDifficulty = item),
          ),
          const SizedBox(height: 16),
          if (filteredPrograms.isEmpty)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(40),
                child: Column(
                  children: [
                    const Icon(
                      Icons.fitness_center_rounded,
                      size: 48,
                      color: Color(0xFFCBD5E1),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'No series programs found',
                      style: GoogleFonts.dmSans(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Published programs will appear here.',
                      style: GoogleFonts.dmSans(
                        fontSize: 13,
                        color: const Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            ...filteredPrograms.map(
              (prog) => SeriesProgramCard(
                program: prog,
                onRefresh: _loadSeriesData,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildChallengeTab() {
    if (_isLoading && _templates.isEmpty) {
      return const Center(
        child:
            CircularProgressIndicator(color: Color(0xFF0FA958), strokeWidth: 2),
      );
    }

    if (_error != null && _templates.isEmpty) {
      return ApiErrorState(onRetry: _loadData);
    }

    if (_templates.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 40, 16, 32),
        children: [
          Center(
            child: Column(
              children: [
                const Icon(
                  Icons.emoji_events_outlined,
                  size: 48,
                  color: Color(0xFFCBD5E1),
                ),
                const SizedBox(height: 12),
                Text(
                  'No challenges available',
                  style: GoogleFonts.dmSans(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: const Color(0xFF1E293B),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Published challenges from the server will appear here.',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.dmSans(
                    fontSize: 13,
                    color: const Color(0xFF64748B),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    final displayTemplates = _filteredTemplates;

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        // Featured Challenge Callout Banner
        _buildFeaturedHeaderBanner(_templates.first),
        const SizedBox(height: 16),

        // Difficulty Filter Bar
        _buildDifficultyFilterChips(),
        const SizedBox(height: 16),

        if (displayTemplates.isEmpty)
          _buildEmptyFilterState()
        else
          ...displayTemplates.map(
            (template) => _buildEnhancedChallengeCard(
              template: template,
              onStart: () => _onStartChallengeTap(template),
              onCardTap: () => _openChallengeDetails(template),
            ),
          ),
      ],
    );
  }

  Widget _buildFeaturedHeaderBanner(ChallengeTemplate flagship) {
    final coordinator = ref.watch(challengesCoordinatorProvider);
    final isAccepted = coordinator.isEnrolled(flagship.id);

    return Container(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFE8FDF0), Color(0xFFD1FAE5)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFB7F1CD)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0FA958).withOpacity(0.06),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFF0FA958),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'FLAGSHIP CHALLENGE',
                  style: GoogleFonts.dmSans(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
              const Spacer(),
              if (isAccepted)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F766E),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.check_circle_rounded,
                          size: 12, color: Colors.white),
                      const SizedBox(width: 4),
                      Text(
                        'Enrolled',
                        style: GoogleFonts.dmSans(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            flagship.title,
            style: GoogleFonts.dmSans(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: const Color(0xFF1E293B),
              letterSpacing: -0.2,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '30 consecutive days • 10,000 steps daily • Strict missed-day policy',
            style: GoogleFonts.dmSans(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: const Color(0xFF0F766E),
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ElevatedButton(
                key: const Key('featured_accept_challenge_button'),
                onPressed: () => _openChallengeDetails(flagship),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0FA958),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                child: Text(
                  isAccepted ? 'View Challenge' : 'Accept Challenge',
                  style: GoogleFonts.dmSans(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => _openChallengeDetails(flagship),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Learn More',
                      style: GoogleFonts.dmSans(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: const Color(0xFF0F766E),
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Icon(Icons.arrow_forward_rounded,
                        size: 14, color: Color(0xFF0F766E)),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDifficultyFilterChips() {
    return HorizontalFilterBar<String>(
      padding: EdgeInsets.zero,
      items: const ['ALL', 'LOW', 'MEDIUM', 'HIGH'],
      selectedItem: _selectedDifficulty,
      labelBuilder: (item) => switch (item) {
        'LOW' => 'Beginner',
        'MEDIUM' => 'Advanced',
        'HIGH' => 'Expert',
        _ => 'All',
      },
      onSelected: (item) => setState(() => _selectedDifficulty = item),
    );
  }

  Widget _buildEmptyFilterState() {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 20),
      alignment: Alignment.center,
      child: Column(
        children: [
          const Icon(Icons.tune_rounded, size: 36, color: Color(0xFF94A3B8)),
          const SizedBox(height: 10),
          Text(
            'No challenges found for this difficulty level.',
            style: GoogleFonts.dmSans(
              color: const Color(0xFF64748B),
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 12),
          TextButton(
            onPressed: () => setState(() => _selectedDifficulty = 'ALL'),
            child: const Text('Show All Challenges'),
          ),
        ],
      ),
    );
  }

  // Enhanced challenge card with badges, duration, daily target, and clear actions
  Widget _buildEnhancedChallengeCard({
    required ChallengeTemplate template,
    required VoidCallback onStart,
    required VoidCallback onCardTap,
  }) {
    final title = template.title.trim().isEmpty ? 'Challenge' : template.title.trim();
    final subtitle = template.description?.trim().isNotEmpty == true
        ? template.description!.trim()
        : 'Take on this challenge and transform your body.';
    final duration = template.durationLabel ?? '30 Days';
    final target = template.timeLabel ?? '10,000 steps/day';
    final intensity = template.intensityLabel ?? 'LOW';

    final coordinator = ref.watch(challengesCoordinatorProvider);
    final isEnrolled = coordinator.isEnrolled(template.id);

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.02),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: InkWell(
        onTap: onCardTap,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Top Row: Badges
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _buildTagPill(
                    icon: Icons.calendar_today_rounded,
                    label: duration,
                    color: const Color(0xFF3B82F6),
                    bgColor: const Color(0xFFEFF6FF),
                  ),
                  _buildTagPill(
                    icon: Icons.directions_walk_rounded,
                    label: target,
                    color: const Color(0xFF0FA958),
                    bgColor: const Color(0xFFE8FDF0),
                  ),
                  if (isEnrolled)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFFE8FDF0),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        'Active',
                        style: GoogleFonts.dmSans(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFF0FA958),
                        ),
                      ),
                    )
                  else
                    _buildIntensityPill(intensity),
                ],
              ),
              const SizedBox(height: 12),

              // Title & Description + Icon
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.dmSans(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFF1E293B),
                            letterSpacing: -0.2,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          subtitle,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.dmSans(
                            fontSize: 12,
                            fontWeight: FontWeight.w400,
                            color: const Color(0xFF64748B),
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    height: 64,
                    width: 64,
                    child: AppMascotImage(
                      iconUri: template.icon,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // Action Buttons Row
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      key: Key('view_details_btn_${template.id}'),
                      onPressed: onCardTap,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF334155),
                        side: const BorderSide(color: Color(0xFFCBD5E1)),
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: Text(
                        'View Details',
                        style: GoogleFonts.dmSans(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ElevatedButton(
                      key: Key('start_challenge_btn_${template.id}'),
                      onPressed: onStart,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF0FA958),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: Text(
                        isEnrolled ? 'Open Tracker' : 'Accept Challenge',
                        style: GoogleFonts.dmSans(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTagPill({
    required IconData icon,
    required String label,
    required Color color,
    required Color bgColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: GoogleFonts.dmSans(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildIntensityPill(String intensity) {
    final label = switch (intensity.toUpperCase()) {
      'LOW' => 'Beginner',
      'MEDIUM' => 'Advanced',
      'HIGH' => 'Expert',
      _ => intensity,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: GoogleFonts.dmSans(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          color: const Color(0xFF475569),
        ),
      ),
    );
  }
}
