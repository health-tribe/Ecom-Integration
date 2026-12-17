import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/models/saved_meal_model.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/health_provider.dart';
import 'package:health_tribe_app/core/services/klik/klik_ai_contracts.dart';
import 'package:health_tribe_app/core/services/klik/klik_session_guard.dart';
import 'package:health_tribe_app/core/services/klik/klik_user_preferences_service.dart';
import 'package:health_tribe_app/core/services/klik/meal_pattern_engine.dart';
import 'package:health_tribe_app/core/services/klik/nutrition_trend_engine.dart';
import 'package:health_tribe_app/core/services/nutrition_service.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/run_challenge_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/run_challenge_ui.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/run_route_preview.dart';
import 'package:health_tribe_app/features/challenges/services/run_challenge_store.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/full_camera_screen.dart';
import 'package:health_tribe_app/features/rewards/providers/wallet_provider.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/voice_logging_sheet.dart';
import 'package:health_tribe_app/features/nutrition/presentation/widgets/saved_meal_dialogs.dart';
import 'package:health_tribe_app/features/health_vitals/domain/insight_card_resolver.dart';
import 'package:health_tribe_app/features/health_vitals/presentation/screens/klik_vitals_page.dart';
import 'package:health_tribe_app/features/health_vitals/presentation/screens/klik_health_page.dart';
import 'package:health_tribe_app/features/health_vitals/presentation/screens/klik_vitals_health_combined_screen.dart';
import 'package:health_tribe_app/features/health_vitals/presentation/screens/klik_fitness_combined_screen.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/nutritionpage.dart';

import 'package:health_tribe_app/app/scaffold/bottomnavigation.dart';
import 'package:intl/intl.dart';

class KlikInsightPage extends ConsumerStatefulWidget {
  const KlikInsightPage({
    super.key,
    this.initialInnerTab = 0,
    this.runStore,
    this.runCameraPicker,
  });

  /// Inner navigation tab index inside KliK (`0` = Run first tab, `1` = Insights).
  final int initialInnerTab;
  final RunChallengeStore? runStore;
  final Future<XFile?> Function()? runCameraPicker;

  @override
  ConsumerState<KlikInsightPage> createState() => _KlikInsightPageState();
}

class _KlikInsightPageState extends ConsumerState<KlikInsightPage>
    with WidgetsBindingObserver {
  static const double _scrollTriggerThreshold = 120.0;
  static const Duration _openDelay = Duration(milliseconds: 50);
  late int _innerTabIndex = widget.initialInnerTab.clamp(0, 1);
  double _scrollProgress = 0;
  double _pullIndicatorProgress = 0;
  bool _shouldOpenOnScrollEnd = false;
  bool _isOpenScheduled = false;
  bool _isOpeningCamera = false;
  int? _swipePointerId;
  Offset? _swipeStartPosition;
  DateTime? _swipeStartTime;
  String _nutritionKcalValue = '2,100';
  bool _hasNutritionKcalData = false;
  _CalorieMeterData? _weeklyCaloriesData;
  NutritionTrendReport? _trendReport;
  MealPatternSuggestion? _patternSuggestion;
  int _selectedTrendWindowDays = 14;
  int _lastObservedGoalsRevision = NutritionService.goalsRevision.value;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NutritionService.goalsRevision.addListener(_onGoalsRevisionChanged);
    unawaited(_refreshNutritionData());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        final health = ref.read(healthProvider);
        health.loadHealthData();
        _triggerHealthSync();
        final home = ref.read(homeOrchestratorProvider);
        if (home.nutritionSummary == null) {
          unawaited(
            home.loadHomeSections(
              isLoggedIn: ref.read(authProvider).isLoggedIn,
              healthProvider: health,
            ),
          );
        }
      }
    });
  }

  @override
  void dispose() {
    NutritionService.goalsRevision.removeListener(_onGoalsRevisionChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _onGoalsRevisionChanged() {
    if (!mounted) return;
    final rev = NutritionService.goalsRevision.value;
    if (rev == _lastObservedGoalsRevision) return;
    _lastObservedGoalsRevision = rev;
    unawaited(_refreshNutritionData());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      debugPrint('[KlikInsightPage] App resumed, auto-triggering health sync');
      _triggerHealthSync();
    }
  }

  Future<void> _triggerHealthSync() async {
    try {
      await ref.read(healthProvider).syncWithHealthHub();
    } catch (e) {
      debugPrint('[KlikInsightPage] _triggerHealthSync error: $e');
    }
  }

  Future<void> _openNutritionFoodLog() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            const NutritionScannerScreen(initialView: AppView.diary),
      ),
    );

    if (!mounted) return;
    unawaited(_refreshNutritionData());
    unawaited(
      ref.read(homeOrchestratorProvider).loadHomeSections(
            isLoggedIn: ref.read(authProvider).isLoggedIn,
            healthProvider: ref.read(healthProvider),
          ),
    );
  }

  Future<void> _refreshNutritionData() async {
    final session = KlikSessionGuard.capture();
    try {
      NutritionGoals goals = await NutritionService.getGoals();
      if (!mounted || !KlikSessionGuard.isStillValid(session)) return;
      if (!goals.hasAnyTarget) {
        final seeded = await NutritionService.ensureGoalsSeededFromProfile();
        if (!mounted || !KlikSessionGuard.isStillValid(session)) return;
        if (seeded != null && seeded.hasAnyTarget) {
          goals = seeded;
        }
      }
      final dailyCaloriesGoal = goals.dailyCalories;

      final today = DateTime.now();
      // Find Monday of the current week so the chart represents the current calendar week Mon-Sun
      final monday = today.subtract(Duration(days: today.weekday - 1));

      // Refresh current week's summaries from API/DB to make sure they are up-to-date and saved locally
      await Future.wait(
        List.generate(7, (index) async {
          final date = monday.add(Duration(days: index));
          try {
            await NutritionService.getSummary(date);
          } catch (_) {}
        }),
      );
      if (!mounted || !KlikSessionGuard.isStillValid(session)) return;

      // Now query ALL cached daily calories from SQLite
      final cachedCalories = await NutritionService.getAllCachedDailyCalories();
      if (!mounted || !KlikSessionGuard.isStillValid(session)) return;

      // We also verify if there is any nutrition data at all to decide whether to show the chart
      var hasAnyWeeklyNutritionData = false;
      double weeklyTotal = 0.0;
      for (int i = 0; i < 7; i++) {
        final date = monday.add(Duration(days: i));
        final dateStr = _formatDate(date);
        final cals = cachedCalories[dateStr] ?? 0.0;
        weeklyTotal += cals;
        if (cals > 0) {
          hasAnyWeeklyNutritionData = true;
        }
      }

      // If we don't have weekly nutrition data, let's check if there is any historical nutrition data in cache
      if (!hasAnyWeeklyNutritionData) {
        hasAnyWeeklyNutritionData = cachedCalories.values.any((c) => c > 0);
      }

      final health = ref.read(healthProvider);
      final dietaryPrefs = await KlikUserPreferencesService.loadForAccount(
        accountId: session.accountId,
        diseaseProfile: health.diseaseProfile,
        goalsOverride: goals,
      );
      if (!mounted || !KlikSessionGuard.isStillValid(session)) return;

      final trendReport = await NutritionTrendEngine.analyzeWindow(
        windowDays: _selectedTrendWindowDays,
        goals: goals,
        dietaryPreferences: dietaryPrefs,
        healthSummary: health.latestSummary,
      );
      if (!mounted || !KlikSessionGuard.isStillValid(session)) return;

      final suggestions = (session.accountId != null &&
              session.accountId!.isNotEmpty &&
              session.accountId != 'local_guest')
          ? await MealPatternEngine.detectSuggestions(
              accountId: session.accountId!,
            )
          : const <MealPatternSuggestion>[];

      if (!mounted || !KlikSessionGuard.isStillValid(session)) return;
      setState(() {
        _nutritionKcalValue = NumberFormat.decimalPattern().format(
          weeklyTotal.round(),
        );
        _hasNutritionKcalData = hasAnyWeeklyNutritionData;
        _trendReport = trendReport;
        _patternSuggestion = suggestions.isNotEmpty ? suggestions.first : null;
        _weeklyCaloriesData =
            (dailyCaloriesGoal != null &&
                dailyCaloriesGoal > 0 &&
                hasAnyWeeklyNutritionData)
            ? _CalorieMeterData(
                dailyTarget: dailyCaloriesGoal,
                allCachedCalories: cachedCalories,
              )
            : null;
      });
    } catch (_) {
      if (!mounted || !KlikSessionGuard.isStillValid(session)) return;
      setState(() {
        _hasNutritionKcalData = false;
        _weeklyCaloriesData = null;
      });
    }
  }

  void _updatePullIndicator(double progress, {bool force = false}) {
    final normalized = (progress / _scrollTriggerThreshold).clamp(0.0, 1.0);
    if (!force && (normalized - _pullIndicatorProgress).abs() < 0.015) {
      return;
    }
    if (!mounted) return;
    setState(() {
      _pullIndicatorProgress = normalized;
    });
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (_isOpeningCamera) return false;

    if (notification is ScrollStartNotification) {
      _scrollProgress = 0;
      _shouldOpenOnScrollEnd = false;
      _isOpenScheduled = false;
      _updatePullIndicator(0, force: true);
    } else if (notification is ScrollUpdateNotification) {
      if (notification.dragDetails == null) return false;
      final delta = notification.scrollDelta ?? 0;
      final isAtTop =
          notification.metrics.pixels <=
          notification.metrics.minScrollExtent + 0.5;

      if (delta < 0 && isAtTop) {
        _scrollProgress += -delta;
      } else if (delta > 0 && _scrollProgress > 0) {
        _scrollProgress = (_scrollProgress - delta).clamp(0.0, double.infinity);
      } else if (!isAtTop) {
        _scrollProgress = 0;
      }

      if (_scrollProgress >= _scrollTriggerThreshold) {
        _shouldOpenOnScrollEnd = true;
      }
      _updatePullIndicator(_scrollProgress);
    } else if (notification is OverscrollNotification) {
      final isAtTop =
          notification.metrics.pixels <=
          notification.metrics.minScrollExtent + 0.5;
      if (isAtTop && notification.overscroll < 0) {
        _scrollProgress += -notification.overscroll;
        if (_scrollProgress >= _scrollTriggerThreshold) {
          _shouldOpenOnScrollEnd = true;
        }
        _updatePullIndicator(_scrollProgress);
      }
    } else if (notification is ScrollEndNotification) {
      if (_shouldOpenOnScrollEnd && !_isOpenScheduled) {
        _isOpenScheduled = true;
        Future<void>.delayed(_openDelay, () {
          if (!mounted || !_isOpenScheduled) return;
          _openCameraScreen();
        });
      }
      _scrollProgress = 0;
      _shouldOpenOnScrollEnd = false;
      _updatePullIndicator(0, force: true);
    }

    return false;
  }

  Future<void> _openCameraScreen({bool fromLeft = false}) async {
    if (_isOpeningCamera || !mounted) return;

    _isOpeningCamera = true;
    _isOpenScheduled = false;
    _scrollProgress = 0;
    _shouldOpenOnScrollEnd = false;
    _updatePullIndicator(0, force: true);

    await Navigator.of(context).push(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 360),
        reverseTransitionDuration: const Duration(milliseconds: 280),
        pageBuilder: (_, __, ___) => const FullCameraScreen(),
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          );
          final offsetTween = Tween<Offset>(
            begin: fromLeft ? const Offset(-1.0, 0) : const Offset(0, 0.18),
            end: Offset.zero,
          );
          return FadeTransition(
            opacity: CurvedAnimation(
              parent: curved,
              curve: const Interval(0.0, 1.0, curve: Curves.easeOut),
            ),
            child: SlideTransition(
              position: curved.drive(offsetTween),
              child: child,
            ),
          );
        },
      ),
    );

    if (!mounted) return;
    _isOpeningCamera = false;
  }

  Widget _buildPullToCameraIndicator() {
    final visible = _pullIndicatorProgress > 0.01 && !_isOpeningCamera;
    final pullScale = 0.84 + (_pullIndicatorProgress * 0.16);
    final pullOffset = -14 + (_pullIndicatorProgress * 18);

    return IgnorePointer(
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 120),
            opacity: visible ? 1 : 0,
            child: Transform.translate(
              offset: Offset(0, pullOffset),
              child: AnimatedScale(
                duration: const Duration(milliseconds: 120),
                scale: pullScale,
                child: Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.95),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: const Color(0xFF1CB162).withValues(alpha: 0.35),
                      width: 1.3,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.08),
                        blurRadius: 14,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      CircularProgressIndicator(
                        value: _pullIndicatorProgress,
                        strokeWidth: 2.2,
                        backgroundColor: Colors.transparent,
                        valueColor: const AlwaysStoppedAnimation<Color>(
                          Color(0xFF1CB162),
                        ),
                      ),
                      Image.asset(
                        'assets/images/Camera_Shutter.png',
                        width: 20,
                        height: 20,
                        color: const Color(0xFF1E2430),
                        colorBlendMode: BlendMode.srcIn,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (_isOpeningCamera) return;
    _swipePointerId = event.pointer;
    _swipeStartPosition = event.position;
    _swipeStartTime = DateTime.now();
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (_isOpeningCamera || event.pointer != _swipePointerId) return;
    final start = _swipeStartPosition;
    if (start == null) return;

    final dx = event.position.dx - start.dx;
    final dy = event.position.dy - start.dy;

    if (dx >= 48 && dx.abs() > dy.abs()) {
      _resetSwipeTracking();
      if (mounted) {
        _openCameraScreen(fromLeft: true);
      }
    }
  }

  void _handlePointerUp(PointerUpEvent event) {
    if (event.pointer != _swipePointerId) return;
    final start = _swipeStartPosition;
    final startTime = _swipeStartTime;
    _resetSwipeTracking();

    if (_isOpeningCamera || start == null || startTime == null) return;

    final dx = event.position.dx - start.dx;
    final dy = event.position.dy - start.dy;
    final elapsedMs = DateTime.now().difference(startTime).inMilliseconds;

    final isHorizontalFromLeft = dx > 0 && dx.abs() > dy.abs();
    final isDistanceSwipe = dx >= 36;
    final isQuickFlick = dx >= 24 && elapsedMs > 0 && elapsedMs <= 300;

    if (isHorizontalFromLeft && (isDistanceSwipe || isQuickFlick) && mounted) {
      _openCameraScreen(fromLeft: true);
    }
  }

  void _resetSwipeTracking([PointerCancelEvent? _]) {
    _swipePointerId = null;
    _swipeStartPosition = null;
    _swipeStartTime = null;
  }

  void _openFitnessTab() {
    final health = ref.read(healthProvider);
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const KlikFitnessCombinedScreen()),
    ).then((_) {
      if (mounted) {
        health.fetchVitalsFast(forceReload: true);
      }
    });
  }

  void _openVitalsTab() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const KlikVitalsHealthCombinedScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final health = ref.watch(healthProvider);
    final home = ref.watch(homeOrchestratorProvider);
    final accountId = ref.watch(walletAccountProvider) ?? '';
    final bottomPad = 40 + Bottomnavigation.recommendedBodyBottomPadding(context);

    return Scaffold(
      extendBody: true,
      backgroundColor: const Color(0xFFF9F9F9),
      body: BottomNavSwipeContainer(
        activeIndex: VisibleTabIndex.klik,
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: _handlePointerDown,
          onPointerMove: _handlePointerMove,
          onPointerUp: _handlePointerUp,
          onPointerCancel: _resetSwipeTracking,
          child: BottomNavSafeBody(
            extend: true,
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
            child: Column(
              children: [
                _Header(
                  title: _innerTabIndex == 0 ? 'Run' : 'Your Insights',
                  onCameraTap: _openCameraScreen,
                ),
                const SizedBox(height: 10),
                _KlikInnerTabBar(
                  selectedIndex: _innerTabIndex,
                  onSelectInnerTab: (index) {
                    if (_innerTabIndex == index) return;
                    setState(() => _innerTabIndex = index);
                  },
                  onNutritionTap: _openNutritionFoodLog,
                  onFitnessTap: _openFitnessTab,
                  onVitalsTap: _openVitalsTab,
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: Stack(
                    children: [
                      IndexedStack(
                        index: _innerTabIndex,
                        children: [
                          accountId.trim().isEmpty
                              ? ListView(
                                  physics: const AlwaysScrollableScrollPhysics(),
                                  padding: EdgeInsets.only(bottom: bottomPad),
                                  children: const [
                                    RunPanel(
                                      child: Text(
                                        'Sign in to start tracking outdoor runs and view your activity history.',
                                      ),
                                    ),
                                  ],
                                )
                              : RunChallengePage(
                                  key: ValueKey('klik_run_$accountId'),
                                  accountId: accountId,
                                  embeddedInKlik: true,
                                  store: widget.runStore,
                                  cameraPicker: widget.runCameraPicker,
                                  bottomPadding: bottomPad,
                                ),
                          NotificationListener<ScrollNotification>(
                            onNotification: _handleScrollNotification,
                            child: ListView(
                              physics: const BouncingScrollPhysics(
                                parent: AlwaysScrollableScrollPhysics(),
                              ),
                              padding: EdgeInsets.only(bottom: bottomPad),
                              children: [
                            _InsightsDashboardGrid(
                              nutritionSummary: home.nutritionSummary,
                              isNutritionLoading: home.isLoading,
                              onNutritionTap: _openNutritionFoodLog,
                              health: health,
                            ),
                            const SizedBox(height: 14),
                            _CalorieWeeklyChartCard(data: _weeklyCaloriesData),
                            const SizedBox(height: 14),
                            KlikNutritionInsightsCard(
                              report: _trendReport,
                              patternSuggestion: _patternSuggestion,
                              selectedWindowDays: _selectedTrendWindowDays,
                              onWindowDaysChanged: (days) {
                                setState(() => _selectedTrendWindowDays = days);
                                unawaited(_refreshNutritionData());
                              },
                              onOpenChatPrompt: (prompt) {
                                showModalBottomSheet<void>(
                                  context: context,
                                  isScrollControlled: true,
                                  backgroundColor: Colors.transparent,
                                  builder: (_) => VoiceLoggingSheet(
                                    captureMode: CaptureMode.nutrition,
                                    initialPrompt: prompt,
                                  ),
                                );
                              },
                              onTrackPattern: (suggestion) async {
                                final actionSession = KlikSessionGuard.capture();
                                final savedMeal = SavedMeal(
                                  id: suggestion.savedMealId ??
                                      suggestion.suggestionId,
                                  accountId: suggestion.accountId,
                                  name: suggestion.foodName,
                                  items: suggestion.items,
                                  defaultMealType: suggestion.mealType,
                                  valueSource:
                                      NutritionValueSource.userConfirmed,
                                  createdAt: DateTime.now().toUtc(),
                                  updatedAt: DateTime.now().toUtc(),
                                );
                                final tracked =
                                    await SavedMealDialogs.showTrackSavedMealSheet(
                                      context,
                                      meal: savedMeal,
                                    );
                                if (tracked &&
                                    mounted &&
                                    KlikSessionGuard.isStillValid(actionSession)) {
                                  setState(() => _patternSuggestion = null);
                                  unawaited(_refreshNutritionData());
                                }
                              },
                              onDismissPatternToday: (suggestion) async {
                                final actionSession = KlikSessionGuard.capture();
                                await MealPatternEngine.dismissForToday(
                                  accountId: suggestion.accountId,
                                  deduplicationKey: suggestion.deduplicationKey,
                                );
                                if (mounted &&
                                    KlikSessionGuard.isStillValid(actionSession)) {
                                  setState(() => _patternSuggestion = null);
                                }
                              },
                              onSuppressPatternForever: (suggestion) async {
                                final actionSession = KlikSessionGuard.capture();
                                await MealPatternEngine.suppressForever(
                                  accountId: suggestion.accountId,
                                  deduplicationKey: suggestion.deduplicationKey,
                                );
                                if (mounted &&
                                    KlikSessionGuard.isStillValid(actionSession)) {
                                  setState(() => _patternSuggestion = null);
                                }
                              },
                            ),
                            const SizedBox(height: 10),
                          ],
                        ),
                      ),
                    ],
                  ),
                  Positioned.fill(child: _buildPullToCameraIndicator()),
                ],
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

class _KlikInnerTabBar extends StatelessWidget {
  const _KlikInnerTabBar({
    required this.selectedIndex,
    required this.onSelectInnerTab,
    required this.onNutritionTap,
    required this.onFitnessTap,
    required this.onVitalsTap,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelectInnerTab;
  final VoidCallback onNutritionTap;
  final VoidCallback onFitnessTap;
  final VoidCallback onVitalsTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFFEAECEF),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          _tabItem(
            key: const ValueKey('klik_inner_tab_run'),
            label: 'Run',
            selected: selectedIndex == 0,
            onTap: () => onSelectInnerTab(0),
          ),
          _tabItem(
            key: const ValueKey('klik_inner_tab_insights'),
            label: 'Insights',
            selected: selectedIndex == 1,
            onTap: () => onSelectInnerTab(1),
          ),
          _tabItem(
            key: const ValueKey('klik_inner_tab_nutrition'),
            label: 'Nutrition',
            selected: false,
            onTap: onNutritionTap,
          ),
          _tabItem(
            key: const ValueKey('klik_inner_tab_fitness'),
            label: 'Fitness',
            selected: false,
            onTap: onFitnessTap,
          ),
          _tabItem(
            key: const ValueKey('klik_inner_tab_vitals'),
            label: 'Vitals',
            selected: false,
            onTap: onVitalsTap,
          ),
        ],
      ),
    );
  }

  Widget _tabItem({
    required Key key,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) => Expanded(
    child: InkWell(
      key: key,
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: selected ? runGreen : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
            color: selected ? runInk : runMuted,
          ),
        ),
      ),
    ),
  );
}

class _Header extends StatelessWidget {
  final String title;
  final VoidCallback onCameraTap;

  const _Header({this.title = 'Your Insights', required this.onCameraTap});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: GoogleFonts.dmSans(
                fontSize: 26,
                fontWeight: FontWeight.w700,
                color: const Color(0xFF24262D),
                letterSpacing: -0.3,
              ),
            ),
          ),
          SizedBox(
            width: 40,
            child: Align(
              alignment: Alignment.centerRight,
              child: InkWell(
                onTap: onCameraTap,
                borderRadius: BorderRadius.circular(18),
                child: Container(
                  width: 36,
                  height: 36,
                  decoration: const BoxDecoration(shape: BoxShape.circle),
                  child: Center(
                    child: Image.asset(
                      'assets/images/Camera_Shutter.png',
                      width: 26,
                      height: 26,
                      color: const Color(0xFF24262D),
                      colorBlendMode: BlendMode.srcIn,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _InsightsDashboardGrid extends StatelessWidget {
  final NutritionSummary? nutritionSummary;
  final bool isNutritionLoading;
  final VoidCallback onNutritionTap;
  final HealthProvider health;

  const _InsightsDashboardGrid({
    required this.nutritionSummary,
    required this.isNutritionLoading,
    required this.onNutritionTap,
    required this.health,
  });

  @override
  Widget build(BuildContext context) {
    const double topCardHeight = 316.0;
    final fitnessModel = InsightCardResolver.resolveFitness(health);
    final healthModel = InsightCardResolver.resolveHealth(health);

    return Column(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _InsightNutritionCard(
                height: topCardHeight,
                summary: nutritionSummary,
                isLoading: isNutritionLoading,
                onTap: onNutritionTap,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _InsightFitnessCard(
                height: topCardHeight,
                model: fitnessModel,
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const KlikFitnessCombinedScreen(),
                    ),
                  ).then((_) {
                    if (context.mounted) {
                      health.fetchVitalsFast(forceReload: true);
                    }
                  });
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        _InsightHealthCard(
          model: healthModel,
          onConnectTap: () {
            health.syncWithHealthHub(promptIfDisconnected: true);
          },
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const KlikVitalsHealthCombinedScreen(),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _InsightNutritionCard extends StatelessWidget {
  final double height;
  final NutritionSummary? summary;
  final bool isLoading;
  final VoidCallback onTap;

  const _InsightNutritionCard({
    required this.height,
    required this.summary,
    required this.isLoading,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final consumedCalories = summary?.totalCalories ?? 0.0;
    final calorieGoal = summary?.goals.dailyCalories;

    final protein = summary?.totalProtein ?? 0.0;
    final proteinGoal =
        summary?.goals.dailyProtein ??
        (calorieGoal != null && calorieGoal > 0
            ? (calorieGoal * 0.25 / 4)
            : 100.0);
    final proteinPercent =
        proteinGoal > 0 ? (protein / proteinGoal * 100).round() : 0;
    final proteinProgress = proteinGoal > 0 ? (protein / proteinGoal) : 0.0;

    final carbs = summary?.totalCarbs ?? 0.0;
    final carbsGoal =
        summary?.goals.dailyCarbs ??
        (calorieGoal != null && calorieGoal > 0
            ? (calorieGoal * 0.50 / 4)
            : 250.0);
    final carbsPercent = carbsGoal > 0 ? (carbs / carbsGoal * 100).round() : 0;
    final carbsProgress = carbsGoal > 0 ? (carbs / carbsGoal) : 0.0;

    final fat = summary?.totalFat ?? 0.0;
    final fatGoal =
        summary?.goals.dailyFat ??
        (calorieGoal != null && calorieGoal > 0
            ? (calorieGoal * 0.25 / 9)
            : 65.0);
    final fatPercent = fatGoal > 0 ? (fat / fatGoal * 100).round() : 0;
    final fatProgress = fatGoal > 0 ? (fat / fatGoal) : 0.0;

    final consumedCalText =
        isLoading ? '---' : consumedCalories.round().toString();
    final goalCalText = isLoading
        ? 'Goal --- kcal'
        : 'Goal ${calorieGoal != null && calorieGoal > 0 ? calorieGoal.round() : 2500} kcal';

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(24),
      child: Container(
        height: height,
        decoration: BoxDecoration(
          color: const Color(0xFFF7F1E8),
          borderRadius: BorderRadius.circular(24),
        ),
        clipBehavior: Clip.hardEdge,
        child: Stack(
          children: [
            Positioned(
              left: 0,
              bottom: 0,
              width: 125,
              height: 100,
              child: IgnorePointer(
                child: SvgPicture.asset(
                  'assets/images/new_nutrition_character.svg',
                  fit: BoxFit.contain,
                  alignment: Alignment.bottomLeft,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 16, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Nutrition',
                    style: GoogleFonts.dmSans(
                      color: const Color(0xFF1E1E1E),
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Flexible(
                        child: Text(
                          consumedCalText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.dmSans(
                            color: const Color(0xFF1E1E1E),
                            fontSize: 28,
                            fontWeight: FontWeight.w700,
                            height: 1.0,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'kcal',
                        style: GoogleFonts.dmSans(
                          color: const Color(0xFF8A8A8E),
                          fontSize: 12,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    goalCalText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.dmSans(
                      color: const Color(0xFF8A8A8E),
                      fontSize: 12,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: _MacroCircularGauge(
                          label: 'Protein',
                          percent: proteinPercent,
                          progress: proteinProgress,
                          color: const Color(0xFFFE7900),
                          isLoading: isLoading,
                        ),
                      ),
                      Expanded(
                        child: _MacroCircularGauge(
                          label: 'Carbs',
                          percent: carbsPercent,
                          progress: carbsProgress,
                          color: const Color(0xFF1CB162),
                          isLoading: isLoading,
                        ),
                      ),
                      Expanded(
                        child: _MacroCircularGauge(
                          label: 'Fats',
                          percent: fatPercent,
                          progress: fatProgress,
                          color: const Color(0xFFE53535),
                          isLoading: isLoading,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InsightFitnessCard extends StatelessWidget {
  final double height;
  final InsightFitnessViewModel model;
  final VoidCallback onTap;

  const _InsightFitnessCard({
    required this.height,
    required this.model,
    required this.onTap,
  });

  Widget _buildMetricBlock(InsightMetricSlot slot, {required bool isPrimary}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Flexible(
              child: Text(
                slot.value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.dmSans(
                  color: const Color(0xFF1E1E1E),
                  fontSize: isPrimary ? 28 : 24,
                  fontWeight: FontWeight.w700,
                  height: 1.0,
                ),
              ),
            ),
            if (slot.unit.isNotEmpty) ...[
              const SizedBox(width: 4),
              Text(
                slot.unit,
                style: GoogleFonts.dmSans(
                  color: const Color(0xFF8A8A8E),
                  fontSize: 12,
                  fontWeight: FontWeight.w400,
                ),
              ),
            ],
          ],
        ),
        if (slot.goalText != null) ...[
          const SizedBox(height: 2),
          Text(
            slot.goalText!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.dmSans(
              color: const Color(0xFF8A8A8E),
              fontSize: 12,
              fontWeight: FontWeight.w400,
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(24),
      child: Container(
        height: height,
        decoration: BoxDecoration(
          color: const Color(0xFFFFFAD9),
          borderRadius: BorderRadius.circular(24),
        ),
        clipBehavior: Clip.hardEdge,
        child: Stack(
          children: [
            Positioned(
              left: 0,
              bottom: 0,
              width: 125,
              height: 92,
              child: IgnorePointer(
                child: SvgPicture.asset(
                  'assets/images/Workout_Character.svg',
                  fit: BoxFit.contain,
                  alignment: Alignment.bottomLeft,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 16, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Fitness',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.dmSans(
                            color: const Color(0xFF1E1E1E),
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                            height: 1.2,
                          ),
                        ),
                      ),
                      if (model.badgeText != null)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFDE68A),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            model.badgeText!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.dmSans(
                              color: const Color(0xFF92400E),
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _buildMetricBlock(model.primary, isPrimary: true),
                  const SizedBox(height: 14),
                  _buildMetricBlock(model.secondary, isPrimary: false),
                  if (model.footerText != null) ...[
                    const Spacer(),
                    Align(
                      alignment: Alignment.bottomRight,
                      child: Text(
                        model.footerText!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.dmSans(
                          color: const Color(0xFF6B6E70),
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InsightHealthCard extends StatelessWidget {
  final InsightHealthViewModel model;
  final VoidCallback onTap;
  final VoidCallback onConnectTap;

  const _InsightHealthCard({
    required this.model,
    required this.onTap,
    required this.onConnectTap,
  });

  Widget _buildVitalMetric(InsightMetricSlot slot) {
    return Expanded(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 22,
            child: Center(
              child: slot.hasData
                  ? Text(
                      slot.value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.dmSans(
                        color: const Color(0xFF1CB162),
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    )
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: List.generate(4, (index) {
                        return Container(
                          width: 8,
                          height: 2.5,
                          margin: EdgeInsets.only(right: index == 3 ? 0 : 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1CB162),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        );
                      }),
                    ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            slot.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.dmSans(
              color: const Color(0xFF4B5563),
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(24),
      child: Container(
        height: 194,
        width: double.infinity,
        decoration: BoxDecoration(
          color: const Color(0xFFE3F2EA),
          borderRadius: BorderRadius.circular(24),
        ),
        clipBehavior: Clip.hardEdge,
        child: Stack(
          children: [
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 172,
              child: IgnorePointer(
                child: SvgPicture.asset(
                  'assets/images/Reset_Character.svg',
                  fit: BoxFit.fitWidth,
                ),
              ),
            ),
            Positioned(
              left: 122,
              right: 16,
              top: 20,
              bottom: 18,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Health',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.dmSans(
                      color: const Color(0xFF1E1E1E),
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      height: 1.15,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'All your health insights',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.dmSans(
                      color: const Color(0xFF6B6E70),
                      fontSize: 12,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                  const Spacer(),
                  if (model.needsHealthConnection)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: InkWell(
                        onTap: onConnectTap,
                        borderRadius: BorderRadius.circular(999),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1CB162),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            model.connectLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.dmSans(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    )
                  else
                    Row(
                      children: model.slots
                          .map(_buildVitalMetric)
                          .toList(growable: false),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MacroCircularGauge extends StatelessWidget {
  final String label;
  final int percent;
  final double progress;
  final Color color;
  final bool isLoading;

  const _MacroCircularGauge({
    required this.label,
    required this.percent,
    required this.progress,
    required this.color,
    required this.isLoading,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 36,
          height: 36,
          child: Stack(
            alignment: Alignment.center,
            children: [
              CustomPaint(
                size: const Size(36, 36),
                painter: _CircularGaugePainter(
                  progress: isLoading ? 0.0 : progress.clamp(0.0, 1.0),
                  color: color,
                  trackColor: Colors.white,
                  strokeWidth: 3.5,
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(2.0),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    isLoading ? '-%' : '$percent%',
                    style: GoogleFonts.dmSans(
                      color: const Color(0xFF1E1E1E),
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      height: 1.0,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: GoogleFonts.dmSans(
            color: const Color(0xFF1E1E1E),
            fontSize: 10,
            fontWeight: FontWeight.w400,
            height: 1.0,
          ),
        ),
      ],
    );
  }
}

class _CircularGaugePainter extends CustomPainter {
  final double progress;
  final Color color;
  final Color trackColor;
  final double strokeWidth;

  const _CircularGaugePainter({
    required this.progress,
    required this.color,
    required this.trackColor,
    required this.strokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width - strokeWidth) / 2;

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(center, radius, trackPaint);

    if (progress > 0) {
      final progressPaint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round;

      const startAngle = -3.141592653589793;
      final sweepAngle = 2 * 3.141592653589793 * progress.clamp(0.0, 1.0);
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        startAngle,
        sweepAngle,
        false,
        progressPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CircularGaugePainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.color != color ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.strokeWidth != strokeWidth;
  }
}

class _CalorieWeeklyChartCard extends StatefulWidget {
  final _CalorieMeterData? data;

  const _CalorieWeeklyChartCard({super.key, this.data});

  @override
  State<_CalorieWeeklyChartCard> createState() =>
      _CalorieWeeklyChartCardState();
}

class _CalorieWeeklyChartCardState extends State<_CalorieWeeklyChartCard> {
  String _selectedTab = 'D';

  @override
  Widget build(BuildContext context) {
    final List<_BarData> bars;
    final data = widget.data;

    final String chartTitle;
    switch (_selectedTab) {
      case 'D':
        chartTitle = 'Calorie This Week';
        break;
      case 'W':
        chartTitle = 'Calorie Last 4 Weeks';
        break;
      case 'M':
        chartTitle = 'Calorie Last 6 Months';
        break;
      case '6M':
        chartTitle = 'Calorie Half-Yearly';
        break;
      case 'Y':
        chartTitle = 'Calorie Yearly';
        break;
      default:
        chartTitle = 'Calories';
    }

    final today = DateTime.now();

    if (_selectedTab == 'D') {
      final monday = today.subtract(Duration(days: today.weekday - 1));
      final weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
      bars = List.generate(7, (index) {
        final date = monday.add(Duration(days: index));
        final dateStr = _formatDate(date);
        final cals = data?.allCachedCalories[dateStr] ?? 0.0;
        final target = data?.dailyTarget ?? 2000.0;
        final value = target > 0 ? (cals / target).clamp(0.0, 1.0) : 0.0;
        return _BarData(weekdays[index], value);
      });
    } else if (_selectedTab == 'W') {
      final monday = today.subtract(Duration(days: today.weekday - 1));
      bars = List.generate(4, (index) {
        // index 0 -> W1 (3 weeks ago), index 3 -> W4 (current week)
        final weeksAgo = 3 - index;
        final startOfWeek = monday.subtract(Duration(days: weeksAgo * 7));

        double weekSum = 0.0;
        for (int d = 0; d < 7; d++) {
          final date = startOfWeek.add(Duration(days: d));
          final dateStr = _formatDate(date);
          weekSum += data?.allCachedCalories[dateStr] ?? 0.0;
        }

        final target = (data?.dailyTarget ?? 2000.0) * 7;
        final value = target > 0 ? (weekSum / target).clamp(0.0, 1.0) : 0.0;
        return _BarData('W${index + 1}', value);
      });
    } else if (_selectedTab == 'M') {
      const monthLabels = [
        'Jan',
        'Feb',
        'Mar',
        'Apr',
        'May',
        'Jun',
        'Jul',
        'Aug',
        'Sep',
        'Oct',
        'Nov',
        'Dec',
      ];
      bars = List.generate(6, (index) {
        // index 0 -> oldest (5 months ago), index 5 -> current month
        final monthsAgo = 5 - index;
        int targetMonth = today.month - monthsAgo;
        int targetYear = today.year;
        while (targetMonth <= 0) {
          targetMonth += 12;
          targetYear -= 1;
        }

        final daysInMonth = DateTime(targetYear, targetMonth + 1, 0).day;
        double monthSum = 0.0;
        for (int d = 1; d <= daysInMonth; d++) {
          final date = DateTime(targetYear, targetMonth, d);
          final dateStr = _formatDate(date);
          monthSum += data?.allCachedCalories[dateStr] ?? 0.0;
        }

        final target = (data?.dailyTarget ?? 2000.0) * daysInMonth;
        final value = target > 0 ? (monthSum / target).clamp(0.0, 1.0) : 0.0;
        final label = monthLabels[targetMonth - 1];
        return _BarData(label, value);
      });
    } else if (_selectedTab == '6M') {
      bars = List.generate(3, (index) {
        // index 0 -> oldest, index 2 -> current half-year
        final stepsAgo = 2 - index;

        int currentHalf = today.month <= 6 ? 0 : 1;
        int targetHalf = currentHalf - stepsAgo;
        int targetYear = today.year;
        while (targetHalf < 0) {
          targetHalf += 2;
          targetYear -= 1;
        }

        final DateTime start;
        final DateTime end;
        if (targetHalf == 0) {
          start = DateTime(targetYear, 1, 1);
          end = DateTime(targetYear, 6, 30);
        } else {
          start = DateTime(targetYear, 7, 1);
          end = DateTime(targetYear, 12, 31);
        }

        final daysInPeriod = end.difference(start).inDays + 1;
        double periodSum = 0.0;
        for (int d = 0; d < daysInPeriod; d++) {
          final date = start.add(Duration(days: d));
          final dateStr = _formatDate(date);
          periodSum += data?.allCachedCalories[dateStr] ?? 0.0;
        }

        final target = (data?.dailyTarget ?? 2000.0) * daysInPeriod;
        final value = target > 0 ? (periodSum / target).clamp(0.0, 1.0) : 0.0;
        final label = "${targetHalf == 0 ? 'H1' : 'H2'}'${targetYear % 100}";
        return _BarData(label, value);
      });
    } else {
      bars = List.generate(3, (index) {
        // index 0 -> oldest (2 years ago), index 2 -> current year
        final targetYear = today.year - (2 - index);
        final start = DateTime(targetYear, 1, 1);
        final end = DateTime(targetYear, 12, 31);
        final daysInYear = end.difference(start).inDays + 1;

        double yearSum = 0.0;
        for (int d = 0; d < daysInYear; d++) {
          final date = start.add(Duration(days: d));
          final dateStr = _formatDate(date);
          yearSum += data?.allCachedCalories[dateStr] ?? 0.0;
        }

        final target = (data?.dailyTarget ?? 2000.0) * daysInYear;
        final value = target > 0 ? (yearSum / target).clamp(0.0, 1.0) : 0.0;
        return _BarData(targetYear.toString(), value);
      });
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(
            chartTitle,
            style: const TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
              color: Color(0xFF23262D),
            ),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: const Color(0xFFF1F2F4),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: ['D', 'W', 'M', '6M', 'Y'].map((tab) {
                final isSelected = _selectedTab == tab;
                return Expanded(
                  child: GestureDetector(
                    onTap: () {
                      setState(() {
                        _selectedTab = tab;
                      });
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      decoration: BoxDecoration(
                        color: isSelected ? Colors.white : Colors.transparent,
                        borderRadius: BorderRadius.circular(8),
                        boxShadow: isSelected
                            ? [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.05),
                                  blurRadius: 4,
                                  offset: const Offset(0, 1),
                                ),
                              ]
                            : null,
                      ),
                      child: Text(
                        tab,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: isSelected
                              ? const Color(0xFF23262D)
                              : const Color(0xFFA2A8B0),
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 24),
          SizedBox(
            height: 135,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: bars.map((bar) {
                return Expanded(
                  child: _CalorieBar(
                    bar: bar,
                    fillColor: const Color(0xFF1CB162),
                    trackColor: const Color(0x1A1CB162),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: bars.map((bar) {
              return Expanded(
                child: Text(
                  bar.day,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Color(0xFFA2A8B0),
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}

class _CalorieBar extends StatelessWidget {
  final _BarData bar;
  final Color fillColor;
  final Color trackColor;

  const _CalorieBar({
    required this.bar,
    required this.fillColor,
    required this.trackColor,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 5),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final barWidth = constraints.maxWidth.clamp(14.0, 32.0);
          return Column(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Expanded(
                child: Container(
                  width: barWidth,
                  decoration: BoxDecoration(
                    color: trackColor,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  clipBehavior: Clip.hardEdge,
                  alignment: Alignment.bottomCenter,
                  child: TweenAnimationBuilder<double>(
                    duration: const Duration(milliseconds: 400),
                    curve: Curves.easeOutCubic,
                    tween: Tween<double>(begin: 0.0, end: bar.value),
                    builder: (context, animValue, child) {
                      return FractionallySizedBox(
                        heightFactor: animValue,
                        widthFactor: 1.0,
                        child: child,
                      );
                    },
                    child: Container(
                      decoration: BoxDecoration(
                        color: fillColor,
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _BarData {
  final String day;
  final double value;

  const _BarData(this.day, this.value);
}

class _SmartInsightsCard extends StatelessWidget {
  const _SmartInsightsCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
      ),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.show_chart_rounded,
                color: Color(0xFF7276FF),
                size: 18,
              ),
              SizedBox(width: 6),
              Text(
                'Smart Insights',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF25272E),
                ),
              ),
            ],
          ),
          SizedBox(height: 2),
          Text(
            'AI-generated health analysis',
            style: TextStyle(
              color: Color(0xFFA0A7B1),
              fontSize: 11,
              fontWeight: FontWeight.w500,
            ),
          ),
          SizedBox(height: 12),
          _InsightTile(
            icon: Icons.eco_outlined,
            iconTint: Color(0xFF27B365),
            title: 'Excellent Recovery',
            time: '2h ago',
            message:
                'Resting HR dropped by 3 bpm overnight. Keep up the balanced routine.',
          ),
          _InsightTile(
            icon: Icons.warning_amber_rounded,
            iconTint: Color(0xFFF0B236),
            title: 'Sleep Deficit Detected',
            time: '5h ago',
            message:
                'You averaged under 7h sleep for 3 days. Consider an earlier bedtime tonight.',
          ),
          _InsightTile(
            icon: Icons.emoji_events_outlined,
            iconTint: Color(0xFF4A8EFF),
            title: 'Consistency Streak',
            time: 'Yesterday',
            message:
                'You hit your step goal for 4 straight days. One more day to beat your record.',
          ),
          _InsightTile(
            icon: Icons.water_drop_outlined,
            iconTint: Color(0xFFFF7388),
            title: 'Hydration Reminder',
            time: 'Yesterday',
            message:
                'Based on high activity today, ensure you drink 1.5L more water before bed.',
            removeDivider: true,
          ),
        ],
      ),
    );
  }
}

class _InsightTile extends StatelessWidget {
  final IconData icon;
  final Color iconTint;
  final String title;
  final String time;
  final String message;
  final bool removeDivider;

  const _InsightTile({
    required this.icon,
    required this.iconTint,
    required this.title,
    required this.time,
    required this.message,
    this.removeDivider = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: removeDivider
            ? null
            : const Border(bottom: BorderSide(color: Color(0xFFF2F3F5))),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: iconTint.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: iconTint, size: 15),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF24272E),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      time,
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFFA5ACB4),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  message,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFF808893),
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
}

// _WeeklyGoalCard removed.

/// KliK Nutrition Trends & Recurring Pattern Insights Card.
class KlikNutritionInsightsCard extends StatelessWidget {
  const KlikNutritionInsightsCard({
    super.key,
    required this.report,
    required this.patternSuggestion,
    required this.onOpenChatPrompt,
    required this.onTrackPattern,
    required this.onDismissPatternToday,
    required this.onSuppressPatternForever,
    this.selectedWindowDays = 14,
    this.onWindowDaysChanged,
  });

  final NutritionTrendReport? report;
  final MealPatternSuggestion? patternSuggestion;
  final ValueChanged<String> onOpenChatPrompt;
  final ValueChanged<MealPatternSuggestion> onTrackPattern;
  final ValueChanged<MealPatternSuggestion> onDismissPatternToday;
  final ValueChanged<MealPatternSuggestion> onSuppressPatternForever;
  final int selectedWindowDays;
  final ValueChanged<int>? onWindowDaysChanged;

  @override
  Widget build(BuildContext context) {
    final topObservation = (report != null && report!.observations.isNotEmpty)
        ? report!.observations.first
        : null;
    if (topObservation == null && patternSuggestion == null) {
      return const SizedBox.shrink();
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFE8ECEF)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.auto_awesome,
                size: 18,
                color: Color(0xFF1CB162),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const [
                    Text(
                      'KliK Nutrition Insights',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF24262D),
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'KliK it. YAP it. Track it.',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: Color(0xFF6B7280),
                      ),
                    ),
                  ],
                ),
              ),
              if (onWindowDaysChanged != null)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [7, 14, 30].map((d) {
                    final active = selectedWindowDays == d;
                    return Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: ChoiceChip(
                        label: Text('${d}d', style: const TextStyle(fontSize: 10)),
                        selected: active,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) => onWindowDaysChanged!(d),
                      ),
                    );
                  }).toList(),
                ),
            ],
          ),
          if (patternSuggestion != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFEDFCEF),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    patternSuggestion!.displayPrompt,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF075632),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      FilledButton.tonal(
                        onPressed: () => onTrackPattern(patternSuggestion!),
                        child: Text('Track ${patternSuggestion!.foodName}'),
                      ),
                      TextButton(
                        onPressed: () =>
                            onDismissPatternToday(patternSuggestion!),
                        child: const Text('Not today'),
                      ),
                      TextButton(
                        onPressed: () =>
                            onSuppressPatternForever(patternSuggestion!),
                        child: const Text("Don't suggest again"),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
          if (topObservation != null) ...[
            const SizedBox(height: 10),
            Text(
              topObservation.message,
              style: const TextStyle(
                fontSize: 13,
                color: Color(0xFF475569),
                height: 1.35,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '${topObservation.evidenceSummary} · ${topObservation.limitations}',
              style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: topObservation.contextualCtas
                  .map(
                    (cta) => ActionChip(
                      label: Text(
                        cta,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      onPressed: () => onOpenChatPrompt(cta),
                    ),
                  )
                  .toList(),
            ),
          ],
        ],
      ),
    );
  }
}

class _CalorieMeterData {
  final double dailyTarget;
  final Map<String, double> allCachedCalories;

  const _CalorieMeterData({
    required this.dailyTarget,
    required this.allCachedCalories,
  });
}

String _formatDate(DateTime date) {
  final year = date.year.toString().padLeft(4, '0');
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '$year-$month-$day';
}
