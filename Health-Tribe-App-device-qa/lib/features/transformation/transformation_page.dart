import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/core/models/workout_model.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/transformation_service.dart';
import 'package:health_tribe_app/app/scaffold/bottomnavigation.dart';
import 'package:health_tribe_app/features/transformation/transformation_exercises_page.dart';
import 'package:health_tribe_app/features/transformation/transformation_overview_page.dart';
import 'package:health_tribe_app/features/wellness/widgets/resumecard.dart';
import 'package:health_tribe_app/shared/widgets/api_error_state.dart';
import 'package:lottie/lottie.dart';
import 'package:health_tribe_app/features/transformation/create_plan/create_plan_page.dart';
import 'package:health_tribe_app/features/transformation/get_expert_coming_soon_page.dart';

class TransformationPage extends StatefulWidget {
  const TransformationPage({super.key});

  @override
  State<TransformationPage> createState() => _TransformationPageState();
}

class _TransformationPageState extends State<TransformationPage> {
  static const _allFilterValue = 'ALL';
  static const _heroYellow = Color(0xFFFFE01C);
  static const _recommendedIllustrations = <String>[
    'assets/images/trans1.svg',
    'assets/images/trans2.svg',
    'assets/images/trans3.svg',
    'assets/images/trans4.svg',
  ];
  static const _recommendedPalettes = <_MovementPalette>[
    _MovementPalette(
      background: Color(0xFF9EF1D0),
      accent: Color(0xFF5DDEAC),
      badgeBackground: Color(0xFF1E8CFF),
      buttonBackground: Color(0xFF1DB95D),
      textColor: Color(0xFF202020),
    ),
    _MovementPalette(
      background: Color(0xFFFFE663),
      accent: Color(0xFFFFD21A),
      badgeBackground: Color(0xFF1E8CFF),
      buttonBackground: Color(0xFF1DB95D),
      textColor: Color(0xFF202020),
    ),
    _MovementPalette(
      background: Color(0xFFAFCBFF),
      accent: Color(0xFF87B3FF),
      badgeBackground: Color(0xFF1E8CFF),
      buttonBackground: Color(0xFF1DB95D),
      textColor: Color(0xFF202020),
    ),
    _MovementPalette(
      background: Color(0xFF92F0C1),
      accent: Color(0xFF69DCA3),
      badgeBackground: Color(0xFF29A164),
      buttonBackground: Color(0xFF1DB95D),
      textColor: Color(0xFF202020),
    ),
    _MovementPalette(
      background: Color(0xFFDA7A00),
      accent: Color(0xFFFFB14A),
      badgeBackground: Color(0xFF199B59),
      buttonBackground: Color(0xFF1DB95D),
      textColor: Colors.white,
    ),
  ];

  String _selectedFilter = _allFilterValue;
  bool _loading = true;
  bool _loadingCategories = true;
  TransformationException? _error;
  List<BrowseItem> _items = const [];
  List<String> _filters = const [_allFilterValue];
  String _emptyStateMessage = 'No movements found';
  final Set<String> _favoriteBusyIds = <String>{};
  @override
  void initState() {
    super.initState();
    _loadPage();
  }

  Future<void> _loadPage() async {
    setState(() {
      _loadingCategories = true;
      _loading = true;
      _error = null;
    });

    try {
      try {
        final plans = await TransformationService.getUserCustomPlans();
        TransformationService.userPlans.clear();
        TransformationService.userPlans.addAll(plans);
      } catch (e) {
        debugPrint('Error loading custom plans: $e');
      }

      final categories = await TransformationService.getWorkoutCategories();
      final resolvedFilters = <String>[
        _allFilterValue,
        ...categories.tabs.where((tab) => tab.trim().isNotEmpty),
      ];
      final resolvedSelected = resolvedFilters.contains(_selectedFilter)
          ? _selectedFilter
          : resolvedFilters.first;

      if (mounted) {
        setState(() {
          _filters = resolvedFilters;
          _selectedFilter = resolvedSelected;
        });
      }

      await _loadWorkouts(showLoader: false);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = _asTransformationError(
            error,
            operation: 'load transformation page',
            endpoint: 'api/v1/workouts/categories',
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _loadingCategories = false;
          _loading = false;
        });
      }
    }
  }

  Future<void> _loadWorkouts({bool showLoader = true}) async {
    if (showLoader) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }

    try {
      final response = await TransformationService.browseWorkouts(
        type: _selectedFilter == _allFilterValue ? null : _selectedFilter,
      );
      final rawItems = <BrowseItem>[
        if (response.featuredItem != null) response.featuredItem!,
        ...response.items,
      ];
      final apiEmptyMessage = _extractApiEmptyMessage(rawItems);
      final seenIds = <String>{};
      final items = rawItems
          .where(_isRenderableBrowseItem)
          .where(
            (item) =>
                seenIds.add('${item.id}_${item.detailPlanId}_${item.title}'),
          )
          .toList();

      if (mounted) {
        setState(() {
          _items = items;
          _emptyStateMessage = items.isEmpty
              ? (apiEmptyMessage ?? 'No movements found')
              : 'No movements found';
        });
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = _asTransformationError(
            error,
            operation: 'load workouts',
            endpoint: 'api/v1/workouts/browse',
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  void _handleBackPressed() {
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
      return;
    }

    navigator.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const BottomNavShell()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final canPop = Navigator.of(context).canPop();
    return PopScope(
      canPop: canPop,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _handleBackPressed();
      },
      child: Scaffold(
        backgroundColor: AppColors.neutral100,
        appBar: AppBar(
          backgroundColor: AppColors.neutral100,
          elevation: 0,
          scrolledUnderElevation: 0,
          surfaceTintColor: Colors.transparent,
          leadingWidth: 58,
          leading: Padding(
            padding: const EdgeInsets.only(left: 18),
            child: IconButton(
              icon: const Icon(
                Icons.arrow_back_ios_new_rounded,
                color: Color(0xFF212121),
                size: 18,
              ),
              onPressed: _handleBackPressed,
            ),
          ),
          centerTitle: true,
          title: Text(
            'Transformation',
            style: GoogleFonts.dmSans(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF1F1F1F),
            ),
          ),
        ),
        body: SafeArea(top: false, child: _buildBody()),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return _TransformationErrorState(error: _error!, onRetry: _loadPage);
    }
    if (_items.isEmpty) {
      return RefreshIndicator(
        onRefresh: _loadWorkouts,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
          children: [
            _buildFilterStrip(),
            const SizedBox(height: 14),
            _buildQuickActionCards(context),
            _buildMyPlanSection(),
            const SizedBox(height: 14),
            const ResumeCard(enabled: true, hasInProgressSession: true),
            const SizedBox(height: 28),
            Text(
              _emptyStateMessage,
              textAlign: TextAlign.center,
              style: GoogleFonts.dmSans(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: const Color(0xFF686868),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadWorkouts,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
        children: [
          _buildFilterStrip(),
          const SizedBox(height: 14),
          _buildQuickActionCards(context),
          _buildMyPlanSection(),
          const SizedBox(height: 14),
          const ResumeCard(enabled: true, hasInProgressSession: true),
          const SizedBox(height: 18),
          _buildFeaturedTransformationCard(),
          const SizedBox(height: 14),
          ...List.generate(
            _items.length,
            (index) => Padding(
              padding: EdgeInsets.only(
                bottom: index == _items.length - 1 ? 0 : 14,
              ),
              child: _buildMovementCard(item: _items[index], index: index),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuickActionCards(BuildContext context) {
    return Row(
      children: [
        // Left Card: Create your plan
        Expanded(
          child: GestureDetector(
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const CreatePlanPage()),
              );
            },
            child: Container(
              height: 116,
              decoration: BoxDecoration(
                color: const Color(0xFFE8F6EE),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: const Color(0xFF25C46A),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    alignment: Alignment.center,
                    child: SvgPicture.asset(
                      'assets/images/plus_icon.svg',
                      width: 22,
                      height: 22,
                      colorFilter: const ColorFilter.mode(
                        Colors.white,
                        BlendMode.srcIn,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Create your plan',
                    style: GoogleFonts.dmSans(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF202020),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        // Right Card: Get an Expert
        Expanded(
          child: GestureDetector(
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const GetExpertComingSoonPage(),
                ),
              );
            },
            child: Container(
              height: 116,
              decoration: BoxDecoration(
                color: const Color(0xFFEBF3FF),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E8CFF),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    alignment: Alignment.center,
                    child: SvgPicture.asset(
                      'assets/images/Expert1.svg',
                      width: 30,
                      height: 30,
                      colorFilter: const ColorFilter.mode(
                        Colors.white,
                        BlendMode.srcIn,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Get an Expert',
                    style: GoogleFonts.dmSans(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF202020),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildMyPlanSection() {
    if (TransformationService.userPlans.isEmpty) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 18),
        Text(
          'My Plans',
          style: GoogleFonts.dmSans(
            fontSize: 20,
            fontWeight: FontWeight.w800,
            color: const Color(0xFF202020),
            letterSpacing: -0.5,
          ),
        ),
        const SizedBox(height: 10),
        ...List.generate(TransformationService.userPlans.length, (index) {
          final plan = TransformationService.userPlans[index];
          // Calculate total exercises dynamically
          int totalExercises = 0;
          for (var day in plan.days) {
            totalExercises += (day.exercises.length as num).toInt();
          }

          final illustration =
              _recommendedIllustrations[index %
                  _recommendedIllustrations.length];

          return Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(24),
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => TransformationOverviewPage(
                        planId: plan.id,
                        planIdCandidates: [plan.id],
                        fallbackTitle: plan.title,
                        fallbackDescription: plan.description,
                        fallbackHeroImageUrl: plan.heroImageUri,
                      ),
                    ),
                  ).then((_) {
                    setState(() {});
                  });
                },
                child: Container(
                  height: 136,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: const Color(0xFFF5F5F5),
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      const SizedBox(width: 16),
                      // Left: Illustration Box (80 x 80)
                      Container(
                        width: 80,
                        height: 80,
                        alignment: Alignment.center,
                        child: _TransformationArtwork(
                          imageUrl: plan.heroImageUri,
                          fallbackAsset: illustration,
                          fit: BoxFit.contain,
                          alignment: Alignment.center,
                          padding: EdgeInsets.zero,
                        ),
                      ),
                      const SizedBox(width: 12),
                      // Right: Column of Title & metadata (centered vertically)
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              plan.title.isEmpty ? 'Workout Plan' : plan.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.dmSans(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                color: const Color(0xFF202020),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                // Calendar icon + Duration Days
                                const Icon(
                                  Icons.calendar_month_outlined,
                                  size: 18,
                                  color: Color(0xFF555555),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  '${plan.durationDays} Days',
                                  style: GoogleFonts.dmSans(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                    color: const Color(0xFF555555),
                                  ),
                                ),
                                const SizedBox(width: 16),
                                // Fitness icon + exercises
                                const Icon(
                                  Icons.fitness_center_rounded,
                                  size: 18,
                                  color: Color(0xFF555555),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  '$totalExercises Ex',
                                  style: GoogleFonts.dmSans(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                    color: const Color(0xFF555555),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      PopupMenuButton<String>(
                        onSelected: (value) {
                          if (value == 'edit') {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) =>
                                    CreatePlanPage(planToEdit: plan),
                              ),
                            ).then((_) {
                              setState(() {});
                            });
                          } else if (value == 'delete') {
                            _showDeletePlanDialog(plan);
                          }
                        },
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: const BorderSide(
                            color: Color(0xFFF1F5F9),
                            width: 1,
                          ),
                        ),
                        color: Colors.white,
                        surfaceTintColor: Colors.transparent,
                        elevation: 8,
                        shadowColor: const Color(0x1F000000),
                        padding: EdgeInsets.zero,
                        icon: const Icon(
                          Icons.more_vert_rounded,
                          color: Color(0xFF555555),
                          size: 24,
                        ),
                        itemBuilder: (context) => [
                          PopupMenuItem<String>(
                            value: 'edit',
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.edit_outlined,
                                  color: AppColors.neutral700,
                                  size: 20,
                                ),
                                const SizedBox(width: 12),
                                Text(
                                  'Edit',
                                  style: GoogleFonts.dmSans(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.neutral800,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          PopupMenuItem<String>(
                            value: 'delete',
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.delete_outline_rounded,
                                  color: AppColors.red100,
                                  size: 20,
                                ),
                                const SizedBox(width: 12),
                                Text(
                                  'Delete',
                                  style: GoogleFonts.dmSans(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.red100,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(width: 8),
                    ],
                  ),
                ),
              ),
            ),
          );
        }),
      ],
    );
  }

  void _showDeletePlanDialog(WorkoutPlan plan) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(32)),
        contentPadding: const EdgeInsets.fromLTRB(28, 28, 28, 20),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Delete this plan?',
              style: GoogleFonts.dmSans(
                fontSize: 24,
                fontWeight: FontWeight.w800,
                color: const Color(0xFF0F172A),
                letterSpacing: -0.5,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'This action cannot be undone.',
              style: GoogleFonts.dmSans(
                color: const Color(0xFF64748B),
                fontSize: 15,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 48,
                    child: ElevatedButton(
                      onPressed: () => Navigator.pop(ctx),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFF1F5F9),
                        foregroundColor: const Color(0xFF334155),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      child: Text(
                        'Cancel',
                        style: GoogleFonts.dmSans(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: SizedBox(
                    height: 48,
                    child: ElevatedButton(
                      onPressed: () async {
                        Navigator.pop(ctx);
                        final scaffoldMessenger = ScaffoldMessenger.of(context);
                        scaffoldMessenger.showSnackBar(
                          const SnackBar(
                            content: Text('Deleting custom plan...'),
                            duration: Duration(seconds: 10),
                          ),
                        );
                        try {
                          await TransformationService.deleteCustomPlan(plan.id);
                          setState(() {
                            TransformationService.userPlans.remove(plan);
                          });
                          scaffoldMessenger.hideCurrentSnackBar();
                          scaffoldMessenger.showSnackBar(
                            const SnackBar(
                              content: Text('Plan deleted successfully.'),
                            ),
                          );
                        } catch (e) {
                          scaffoldMessenger.hideCurrentSnackBar();
                          scaffoldMessenger.showSnackBar(
                            SnackBar(
                              content: Text(
                                'Failed to delete plan: ${e.toString().replaceAll('Exception: ', '')}',
                              ),
                            ),
                          );
                        }
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.red100,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      child: Text(
                        'Delete',
                        style: GoogleFonts.dmSans(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  int _customPlanWorkoutDurationMins(WorkoutPlan plan) {
    for (final day in plan.days) {
      if (!day.isRestDay && day.durationMins > 0) {
        return day.durationMins;
      }
    }
    return 30;
  }

  Widget _buildFilterStrip() {
    return SizedBox(
      height: 38,
      child: _loadingCategories
          ? const Align(
              alignment: Alignment.centerLeft,
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          : ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _filters.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final key = _filters[index];
                final selected = key == _selectedFilter;

                return GestureDetector(
                  onTap: () {
                    setState(() => _selectedFilter = key);
                    _loadWorkouts();
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: selected
                          ? const Color(0xFF25C46A)
                          : const Color(0xFFF7F7F7),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: selected
                            ? const Color(0xFF25C46A)
                            : const Color(0xFFEAEAEA),
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      _formatApiLabel(key),
                      style: GoogleFonts.dmSans(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: selected
                            ? Colors.white
                            : const Color(0xFF818181),
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }

  Widget _buildFeaturedTransformationCard() {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: _openFeaturedExercises,
        child: Container(
          height: 370,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: AppColors.neutral200),
          ),
          child: Stack(
            children: [
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 180,
                child: Lottie.asset(
                  'assets/animations/Home workout with dumbbells.lottie',
                  fit: BoxFit.cover,
                  alignment: Alignment.bottomCenter,
                  repeat: false,
                  decoder: _decodeDotLottie,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _buildFeaturedPill(
                          label: 'REHAB',
                          backgroundColor: AppColors.primary10,
                          textColor: AppColors.primary500,
                        ),
                        const SizedBox(width: 8),
                        _buildFeaturedPill(
                          label: 'TOP RATED',
                          backgroundColor: AppColors.grey2050,
                          textColor: Colors.black,
                        ),
                      ],
                    ),
                    const SizedBox(height: 22),
                    Text(
                      'Bullet-Proof Knees',
                      style: GoogleFonts.dmSans(
                        fontSize: 40,
                        fontWeight: FontWeight.w700,
                        height: 0.95,
                        color: const Color(0xFFFF5A2A),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: 220,
                      child: Text(
                        'Release tension and rebuild core stability.',
                        style: GoogleFonts.dmSans(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          height: 1.35,
                          color: const Color(0xFF7F7F7F),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFeaturedPill({
    required String label,
    required Color backgroundColor,
    required Color textColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: GoogleFonts.dmSans(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.3,
          color: textColor,
        ),
      ),
    );
  }

  Widget _buildMovementCard({required BrowseItem item, required int index}) {
    final illustration =
        _recommendedIllustrations[index % _recommendedIllustrations.length];

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: () => _openWorkout(item),
        child: Container(
          height: 136,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: const Color(0xFFF5F5F5),
            borderRadius: BorderRadius.circular(24),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const SizedBox(width: 16),
              // Left: Illustration Box (80 x 80)
              Container(
                width: 80,
                height: 80,
                alignment: Alignment.center,
                child: _TransformationArtwork(
                  imageUrl: item.heroImageUrl,
                  fallbackAsset: illustration,
                  fit: BoxFit.contain,
                  alignment: Alignment.center,
                  padding: EdgeInsets.zero,
                ),
              ),
              const SizedBox(width: 12),
              // Right: Column of Title & metadata (centered vertically)
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title.isEmpty ? 'Movement' : item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.dmSans(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF202020),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        // Calendar icon + Duration Days
                        const Icon(
                          Icons.calendar_month_outlined,
                          size: 18,
                          color: Color(0xFF555555),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${item.durationDays} Days',
                          style: GoogleFonts.dmSans(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: const Color(0xFF555555),
                          ),
                        ),
                        const SizedBox(width: 16),
                        // Heart icon + Intensity
                        const Icon(
                          Icons.favorite,
                          size: 18,
                          color: Color(0xFF555555),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          _intensityValue(item.intensityLevel),
                          style: GoogleFonts.dmSans(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: const Color(0xFF555555),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTagBadge(BrowseItem item, _MovementPalette palette) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: palette.badgeBackground,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        item.tag.isEmpty
            ? _formatApiLabel(_selectedFilter).toUpperCase()
            : _formatApiLabel(item.tag).toUpperCase(),
        style: GoogleFonts.dmSans(
          fontSize: 9,
          fontWeight: FontWeight.w700,
          color: Colors.white,
          letterSpacing: 0.2,
        ),
      ),
    );
  }

  Widget _buildFavoriteButton(BrowseItem item) {
    final busyKey = item.browseItemId.isNotEmpty ? item.browseItemId : item.id;
    final isBusy = _favoriteBusyIds.contains(busyKey);

    return GestureDetector(
      onTap: isBusy ? null : () => _toggleFavorite(item),
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: const Color(0xFFF7F7F7),
          shape: BoxShape.circle,
          border: Border.all(color: const Color(0xFFEAEAEA)),
        ),
        alignment: Alignment.center,
        child: isBusy
            ? const SizedBox(
                width: 15,
                height: 15,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(
                item.isFavorite
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                color: item.isFavorite
                    ? const Color(0xFFE25555)
                    : const Color(0xFF7B7B7B),
                size: 18,
              ),
      ),
    );
  }

  Widget _buildCardMeta({required String label, required Color textColor}) {
    return Text(
      label,
      style: GoogleFonts.dmSans(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        color: textColor,
      ),
    );
  }

  Widget _buildCardMetric({
    required String label,
    required String value,
    required Color labelColor,
    required Color valueColor,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: GoogleFonts.dmSans(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            color: labelColor,
          ),
        ),
        const SizedBox(height: 2),
        _buildCardMeta(label: value, textColor: valueColor),
      ],
    );
  }

  void _openWorkout(BrowseItem item) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TransformationOverviewPage(
          planId: item.detailPlanId,
          planIdCandidates: item.detailPlanIdCandidates,
          fallbackTitle: item.title,
          fallbackDescription: item.description,
          fallbackDurationMins: item.durationMins,
          fallbackHeroImageUrl: item.heroImageUrl,
        ),
      ),
    );
  }

  void _openFeaturedExercises() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const TransformationExercisesPage()),
    );
  }

  Future<void> _toggleFavorite(BrowseItem item) async {
    if (!item.canFavorite) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'This workout cannot be favorited until it has a valid item id.',
          ),
        ),
      );
      return;
    }

    final busyKey = item.browseItemId;
    setState(() => _favoriteBusyIds.add(busyKey));

    try {
      if (!await _hasAuthToken()) {
        if (!mounted) {
          return;
        }

        setState(() {
          _items = _items
              .map(
                (current) =>
                    current.id == item.id &&
                        current.detailPlanId == item.detailPlanId
                    ? current.copyWith(isFavorite: !item.isFavorite)
                    : current,
              )
              .toList();
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Favorite updated locally.')),
        );
        return;
      }

      final result = await TransformationService.favoriteItem(
        item.browseItemId,
      );
      if (!mounted) {
        return;
      }

      final nextFavoriteState = result.isFavorite ?? !item.isFavorite;
      setState(() {
        _items = _items
            .map(
              (current) =>
                  current.id == item.id &&
                      current.detailPlanId == item.detailPlanId
                  ? current.copyWith(isFavorite: nextFavoriteState)
                  : current,
            )
            .toList();
      });

      final message = result.message.trim().isEmpty
          ? (nextFavoriteState
                ? 'Added to favorites.'
                : 'Removed from favorites.')
          : result.message.trim();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } catch (error) {
      if (!mounted) {
        return;
      }

      final transformationError = _asTransformationError(
        error,
        operation: 'toggle favorite',
        endpoint: 'api/v1/user/favorites/${item.browseItemId}',
      );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(transformationError.displayMessage)),
      );
    } finally {
      if (mounted) {
        setState(() => _favoriteBusyIds.remove(busyKey));
      }
    }
  }

  Future<bool> _hasAuthToken() async {
    final token = await ApiService.accessToken;
    return token != null && token.trim().isNotEmpty;
  }

  String _durationLabel(int durationMins) {
    final safeDuration = durationMins <= 0 ? 15 : durationMins;
    return '$safeDuration Min';
  }

  String _cardSubtitle(BrowseItem item) {
    if (item.description.trim().isNotEmpty) {
      return item.description;
    }
    return 'Low-impact routine designed to improve strength, ease tension, '
        'and restore mobility.';
  }

  String _intensityValue(String intensity) {
    if (intensity.trim().isEmpty) {
      return 'Low';
    }
    return _formatApiLabel(intensity);
  }

  String _formatApiLabel(String value) {
    if (value == _allFilterValue) {
      return 'All';
    }
    return value
        .split('_')
        .where((part) => part.isNotEmpty)
        .map(
          (part) =>
              '${part.substring(0, 1).toUpperCase()}${part.substring(1).toLowerCase()}',
        )
        .join(' ');
  }

  TransformationException _asTransformationError(
    Object error, {
    required String operation,
    required String endpoint,
  }) {
    return TransformationException.fromUnexpected(
      error: error,
      operation: operation,
      endpoint: endpoint,
    );
  }

  bool _isRenderableBrowseItem(BrowseItem item) {
    return !_isApiEmptyPlaceholder(item);
  }

  String? _extractApiEmptyMessage(List<BrowseItem> items) {
    for (final item in items) {
      if (_isApiEmptyPlaceholder(item)) {
        final title = item.title.trim();
        if (title.isNotEmpty) {
          return title;
        }
        final description = item.description.trim();
        if (description.isNotEmpty) {
          return description;
        }
      }
    }
    return null;
  }

  bool _isApiEmptyPlaceholder(BrowseItem item) {
    final normalizedId = item.id.trim().toLowerCase();
    final normalizedTitle = item.title.trim().toLowerCase();
    return normalizedId == 'empty' && normalizedTitle == 'no workouts yet';
  }
}

Future<LottieComposition?> _decodeDotLottie(List<int> bytes) async {
  return LottieComposition.decodeZip(
    bytes,
    filePicker: (files) {
      dynamic animationJson;
      dynamic fallbackJson;
      dynamic manifestJson;

      for (final file in files) {
        final fileName = file.name.toString().toLowerCase();
        if (!fileName.endsWith('.json')) {
          continue;
        }

        final isManifest = fileName.endsWith('manifest.json');
        final isAnimationPath =
            fileName.contains('/animations/') ||
            fileName.startsWith('animations/') ||
            fileName.contains('/a/') ||
            fileName.startsWith('a/');

        if (isManifest) {
          manifestJson ??= file;
          continue;
        }

        fallbackJson ??= file;

        if (isAnimationPath) {
          animationJson = file;
          break;
        }
      }

      animationJson ??= fallbackJson ?? manifestJson;
      return animationJson;
    },
  );
}

class _MovementPalette {
  final Color background;
  final Color accent;
  final Color badgeBackground;
  final Color buttonBackground;
  final Color textColor;

  const _MovementPalette({
    required this.background,
    required this.accent,
    required this.badgeBackground,
    required this.buttonBackground,
    required this.textColor,
  });
}

class _TransformationArtwork extends StatelessWidget {
  final String imageUrl;
  final String fallbackAsset;
  final BoxFit fit;
  final EdgeInsetsGeometry padding;
  final Alignment alignment;

  const _TransformationArtwork({
    required this.imageUrl,
    required this.fallbackAsset,
    this.fit = BoxFit.contain,
    this.padding = EdgeInsets.zero,
    this.alignment = Alignment.center,
  });

  @override
  Widget build(BuildContext context) {
    final trimmedUrl = imageUrl.trim();

    if (trimmedUrl.isEmpty) {
      return SizedBox.expand(
        child: Padding(
          padding: padding,
          child: SvgPicture.asset(fallbackAsset, fit: BoxFit.contain),
        ),
      );
    }

    if (trimmedUrl.toLowerCase().endsWith('.svg')) {
      return SizedBox.expand(
        child: ClipRect(
          child: Padding(
            padding: padding,
            child: SizedBox.expand(
              child: FittedBox(
                fit: fit,
                alignment: alignment,
                child: SvgPicture.network(
                  trimmedUrl,
                  fit: BoxFit.fill,
                  placeholderBuilder: (_) => const SizedBox(
                    width: 32,
                    height: 32,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return SizedBox.expand(
      child: Padding(
        padding: padding,
        child: FittedBox(
          fit: fit,
          alignment: alignment,
          child: Image.network(
            trimmedUrl,
            filterQuality: FilterQuality.high,
            errorBuilder: (_, __, ___) =>
                SvgPicture.asset(fallbackAsset, fit: BoxFit.contain),
          ),
        ),
      ),
    );
  }
}

class _TransformationErrorState extends StatelessWidget {
  final TransformationException error;
  final Future<void> Function() onRetry;

  const _TransformationErrorState({required this.error, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return ApiErrorState(onRetry: onRetry);
  }
}
