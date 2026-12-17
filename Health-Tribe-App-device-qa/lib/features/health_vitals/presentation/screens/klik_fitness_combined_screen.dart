import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lottie/lottie.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/health_document_service.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/full_camera_screen.dart';
import 'health_info_add_screen.dart';

enum FitnessIconType {
  steps,
  activeCalories,
  exerciseTime,
  distance,
  flights,
  stand,
  workouts,
  custom,
}

class FitnessMetricDefinition {
  final String id;
  final List<String> queryKeys;
  final String name;
  final String defaultUnit;
  final Color color;
  final Color bgColor;
  final FitnessIconType iconType;
  final double normalMin;
  final double normalMax;
  final double defaultInitialValue;
  final double stepIncrement;

  const FitnessMetricDefinition({
    required this.id,
    required this.queryKeys,
    required this.name,
    required this.defaultUnit,
    required this.color,
    required this.bgColor,
    required this.iconType,
    required this.normalMin,
    required this.normalMax,
    required this.defaultInitialValue,
    this.stepIncrement = 1.0,
  });
}

class FitnessMetricData {
  final String id;
  final String name;
  final double? numericValue;
  final String displayValue;
  final String unit;
  final Color color;
  final Color bgColor;
  final FitnessIconType iconType;
  final double normalMin;
  final double normalMax;
  final double defaultInitialValue;
  final double stepIncrement;
  final List<double> history;

  FitnessMetricData({
    required this.id,
    required this.name,
    required this.numericValue,
    required this.displayValue,
    required this.unit,
    required this.color,
    required this.bgColor,
    required this.iconType,
    required this.normalMin,
    required this.normalMax,
    required this.defaultInitialValue,
    this.stepIncrement = 1.0,
    required this.history,
  });
}

class KlikFitnessCombinedScreen extends ConsumerStatefulWidget {
  const KlikFitnessCombinedScreen({super.key});

  @override
  ConsumerState<KlikFitnessCombinedScreen> createState() =>
      _KlikFitnessCombinedScreenState();
}

class _KlikFitnessCombinedScreenState
    extends ConsumerState<KlikFitnessCombinedScreen> {
  // Standard fitness definitions matching the Klik Health & Vitals system
  static const List<FitnessMetricDefinition> _standardDefinitions = [
    FitnessMetricDefinition(
      id: 'steps',
      queryKeys: ['steps', 'step_count', 'step'],
      name: 'Daily Steps',
      defaultUnit: 'steps',
      color: Color(0xFF0284C7),
      bgColor: Color(0xFFE0F2FE),
      iconType: FitnessIconType.steps,
      normalMin: 5000,
      normalMax: 10000,
      defaultInitialValue: 6500,
      stepIncrement: 250,
    ),
    FitnessMetricDefinition(
      id: 'active_calories',
      queryKeys: [
        'active_calories',
        'active_energy',
        'active_energy_burned',
        'calories_burned',
      ],
      name: 'Active Burn',
      defaultUnit: 'kcal',
      color: Color(0xFFEA580C),
      bgColor: Color(0xFFFFEDD5),
      iconType: FitnessIconType.activeCalories,
      normalMin: 300,
      normalMax: 600,
      defaultInitialValue: 450,
      stepIncrement: 25,
    ),
    FitnessMetricDefinition(
      id: 'exercise_time',
      queryKeys: [
        'exercise_time',
        'active_minutes',
        'workout_duration',
        'exercise',
      ],
      name: 'Active Time',
      defaultUnit: 'mins',
      color: Color(0xFF16A34A),
      bgColor: Color(0xFFDCFCE7),
      iconType: FitnessIconType.exerciseTime,
      normalMin: 20,
      normalMax: 45,
      defaultInitialValue: 30,
      stepIncrement: 5,
    ),
    FitnessMetricDefinition(
      id: 'distance',
      queryKeys: [
        'distance',
        'walking_running_distance',
        'distance_walking_running',
      ],
      name: 'Distance',
      defaultUnit: 'km',
      color: Color(0xFF7C3AED),
      bgColor: Color(0xFFEDE9FE),
      iconType: FitnessIconType.distance,
      normalMin: 3.0,
      normalMax: 7.0,
      defaultInitialValue: 4.5,
      stepIncrement: 0.25,
    ),
    FitnessMetricDefinition(
      id: 'flights_climbed',
      queryKeys: ['flights_climbed', 'flights', 'stairs'],
      name: 'Flights',
      defaultUnit: 'floors',
      color: Color(0xFFDB2777),
      bgColor: Color(0xFFFCE7F3),
      iconType: FitnessIconType.flights,
      normalMin: 5,
      normalMax: 15,
      defaultInitialValue: 8,
      stepIncrement: 1,
    ),
    FitnessMetricDefinition(
      id: 'stand_hours',
      queryKeys: ['stand_hours', 'stand_time', 'sedentary_break'],
      name: 'Stand Hours',
      defaultUnit: 'hrs',
      color: Color(0xFF0D9488),
      bgColor: Color(0xFFCCFBF1),
      iconType: FitnessIconType.stand,
      normalMin: 8,
      normalMax: 12,
      defaultInitialValue: 10,
      stepIncrement: 1,
    ),
    FitnessMetricDefinition(
      id: 'workouts',
      queryKeys: ['workouts', 'workout_sessions', 'gym'],
      name: 'Workouts',
      defaultUnit: 'sessions',
      color: Color(0xFF4F46E5),
      bgColor: Color(0xFFE0E7FF),
      iconType: FitnessIconType.workouts,
      normalMin: 1,
      normalMax: 2,
      defaultInitialValue: 1,
      stepIncrement: 1,
    ),
  ];

  // User-created custom fitness metrics
  final List<FitnessMetricData> _customMetrics = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(healthProvider).fetchVitalsFast();
        _syncHealthHub();
      }
    });

    HealthDocumentService.ocrUpdateNotifier.addListener(_onOcrUpdate);
  }

  void _onOcrUpdate() {
    if (mounted) {
      ref.read(healthProvider).fetchVitalsFast(forceReload: true);
    }
  }

  Future<void> _syncHealthHub() async {
    try {
      await ref
          .read(healthProvider)
          .syncWithHealthHub(promptIfDisconnected: true);
    } catch (_) {}
  }

  @override
  void dispose() {
    HealthDocumentService.ocrUpdateNotifier.removeListener(_onOcrUpdate);
    super.dispose();
  }

  String _formatNumber(double val) {
    if (val == val.roundToDouble()) {
      return val.round().toString();
    }
    return val.toStringAsFixed(1);
  }

  List<double> _extractHistory(
    List<dynamic> allVitals,
    List<String> queryKeys,
  ) {
    final history = <double>[];
    for (final item in allVitals) {
      if (item is! Map) continue;
      final type = item['metric_type']?.toString().trim().toLowerCase();
      if (type != null && queryKeys.contains(type)) {
        final valStr = item['value']?.toString();
        if (valStr != null) {
          final v = double.tryParse(valStr);
          if (v != null && v >= 0) {
            history.add(v);
          }
        }
      }
    }
    final chronological = history.reversed.toList();
    if (chronological.length > 7) {
      return chronological.sublist(chronological.length - 7);
    }
    return chronological;
  }

  List<FitnessMetricData> _buildDynamicMetrics(dynamic health) {
    final List<dynamic> allVitals = health.vitals;
    final List<FitnessMetricData> result = [];

    for (final def in _standardDefinitions) {
      Map<String, dynamic>? latestVital;
      for (final key in def.queryKeys) {
        latestVital = health.getLatestVital(key);
        if (latestVital != null) break;
      }

      double? numVal;
      String displayVal = '--';
      String unit = def.defaultUnit;

      if (latestVital != null) {
        final rawVal = latestVital['value'];
        if (rawVal != null) {
          final parsed = double.tryParse(rawVal.toString());
          if (parsed != null && parsed >= 0) {
            numVal = parsed;
            displayVal = _formatNumber(parsed);
          } else {
            displayVal = rawVal.toString();
          }
        }
        if (latestVital['unit'] != null &&
            latestVital['unit'].toString().trim().isNotEmpty) {
          unit = latestVital['unit'].toString().trim();
        }
      }

      final history = _extractHistory(allVitals, def.queryKeys);
      if (history.isEmpty && numVal != null) {
        history.add(numVal);
      }

      result.add(
        FitnessMetricData(
          id: def.id,
          name: def.name,
          numericValue: numVal,
          displayValue: displayVal,
          unit: unit,
          color: def.color,
          bgColor: def.bgColor,
          iconType: def.iconType,
          normalMin: def.normalMin,
          normalMax: def.normalMax,
          defaultInitialValue: def.defaultInitialValue,
          stepIncrement: def.stepIncrement,
          history: history,
        ),
      );
    }

    result.addAll(_customMetrics);
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final health = ref.watch(healthProvider);
    final dynamicMetrics = _buildDynamicMetrics(health);
    final topPadding = MediaQuery.of(context).padding.top;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: RefreshIndicator(
          color: const Color(0xFF0284C7),
          onRefresh: () async {
            await ref.read(healthProvider).fetchVitalsFast(forceReload: true);
            await _syncHealthHub();
          },
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            child: Column(
              children: [
                // Electric Cobalt / Blue Hero Header with Mascot
                Container(
                  width: double.infinity,
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Color(0xFF0369A1),
                        Color(0xFF0284C7),
                        Color(0xFF0EA5E9),
                      ],
                    ),
                    borderRadius: BorderRadius.vertical(
                      bottom: Radius.circular(32),
                    ),
                  ),
                  padding: EdgeInsets.only(
                    top: topPadding > 0 ? topPadding : 12,
                    left: 16,
                    right: 16,
                    bottom: 48,
                  ),
                  child: Column(
                    children: [
                      // Back button + Camera Shutter row
                      Row(
                        children: [
                          IconButton(
                            onPressed: () => Navigator.pop(context),
                            icon: const Icon(
                              Icons.arrow_back_ios_new_rounded,
                              color: Colors.white,
                              size: 22,
                            ),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                          ),
                          const SizedBox(width: 8),
                          const Text(
                            'Fitness & Activity',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.3,
                            ),
                          ),
                          const Spacer(),
                          if (health.isLoading) ...[
                            const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white70,
                              ),
                            ),
                            const SizedBox(width: 12),
                          ],
                          InkWell(
                            onTap: () {
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => const FullCameraScreen(),
                                ),
                              );
                            },
                            borderRadius: BorderRadius.circular(18),
                            child: Container(
                              width: 36,
                              height: 36,
                              decoration: const BoxDecoration(
                                shape: BoxShape.circle,
                              ),
                              child: Center(
                                child: Image.asset(
                                  'assets/images/Camera_Shutter.png',
                                  width: 28,
                                  height: 28,
                                  color: Colors.white,
                                  colorBlendMode: BlendMode.srcIn,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),

                      // Dynamic Fitness Exercise Lottie Animation
                      Container(
                        width: 220,
                        height: 130,
                        alignment: Alignment.center,
                        child: Lottie.asset(
                          'assets/animations/personexercise.json',
                          fit: BoxFit.contain,
                          repeat: true,
                        ),
                      ),
                    ],
                  ),
                ),

                // Floating Dynamic Metric Cards Grid (overlapping header)
                Transform.translate(
                  offset: const Offset(0, -32),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      padding: EdgeInsets.zero,
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            crossAxisSpacing: 12,
                            mainAxisSpacing: 12,
                            childAspectRatio: 1.35,
                          ),
                      itemCount: dynamicMetrics.length + 1,
                      itemBuilder: (context, index) {
                        if (index < dynamicMetrics.length) {
                          final metric = dynamicMetrics[index];
                          return _buildMetricCard(metric);
                        } else {
                          return _buildAddYourOwnCard();
                        }
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMetricCard(FitnessMetricData metric) {
    return Material(
      color: const Color(0xFFFFFFFF),
      borderRadius: BorderRadius.circular(22),
      elevation: 0,
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: () => _openDetailSheet(metric),
        child: Container(
          decoration: BoxDecoration(
            color: const Color(0xFFFFFFFF),
            borderRadius: BorderRadius.circular(22),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.03),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              // Top Row: Metric Name & Icon Badge
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      metric.name,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF1E293B),
                        letterSpacing: -0.2,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: metric.bgColor,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Center(
                      child: _buildMetricIcon(metric.iconType, metric.color),
                    ),
                  ),
                ],
              ),

              // Bottom Row: Value and Unit
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    metric.displayValue,
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      color: metric.color,
                      letterSpacing: -0.5,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      metric.unit,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF64748B),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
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

  Widget _buildAddYourOwnCard() {
    return Material(
      color: const Color(0xFFF5F5F5),
      borderRadius: BorderRadius.circular(22),
      elevation: 0,
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const HealthInfoAddScreen()),
          );
        },
        child: Container(
          decoration: BoxDecoration(
            color: const Color(0xFFF5F5F5),
            borderRadius: BorderRadius.circular(22),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: const BoxDecoration(
                  color: Color(0xFF0284C7),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.add, color: Colors.white, size: 24),
              ),
              const SizedBox(height: 10),
              const Text(
                'Add Activity',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF475569),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMetricIcon(FitnessIconType type, Color color) {
    switch (type) {
      case FitnessIconType.steps:
        return Icon(Icons.directions_walk_rounded, color: color, size: 24);
      case FitnessIconType.activeCalories:
        return Icon(
          Icons.local_fire_department_rounded,
          color: color,
          size: 24,
        );
      case FitnessIconType.exerciseTime:
        return Icon(Icons.timer_outlined, color: color, size: 22);
      case FitnessIconType.distance:
        return Icon(Icons.route_outlined, color: color, size: 22);
      case FitnessIconType.flights:
        return Icon(Icons.stairs_rounded, color: color, size: 22);
      case FitnessIconType.stand:
        return Icon(Icons.accessibility_new_rounded, color: color, size: 22);
      case FitnessIconType.workouts:
        return Icon(Icons.fitness_center_rounded, color: color, size: 22);
      case FitnessIconType.custom:
        return Icon(Icons.sports_rounded, color: color, size: 22);
    }
  }

  void _openDetailSheet(FitnessMetricData metric) {
    double tempVal = metric.numericValue ?? metric.defaultInitialValue;
    bool saving = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final isAchieved = tempVal >= metric.normalMax;
            final isNearGoal = tempVal >= metric.normalMin;

            return Container(
              padding: const EdgeInsets.all(24),
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Drag bar
                  Container(
                    width: 44,
                    height: 4,
                    decoration: BoxDecoration(
                      color: const Color(0xFFE2E8F0),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 18),

                  // Header with Icon & Status
                  Row(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: metric.bgColor,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Center(
                          child: _buildMetricIcon(
                            metric.iconType,
                            metric.color,
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            metric.name,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          Row(
                            children: [
                              Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  color: isAchieved
                                      ? const Color(0xFF16A34A)
                                      : (isNearGoal
                                            ? const Color(0xFF0284C7)
                                            : const Color(0xFFF59E0B)),
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                isAchieved
                                    ? 'Daily Goal Achieved! 🎉'
                                    : (isNearGoal
                                          ? 'On Track (${_formatNumber(metric.normalMax)} goal)'
                                          : 'Goal: ${_formatNumber(metric.normalMax)} ${metric.unit}'),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: isAchieved
                                      ? const Color(0xFF16A34A)
                                      : (isNearGoal
                                            ? const Color(0xFF0284C7)
                                            : const Color(0xFFF59E0B)),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),

                  Container(
                    padding: const EdgeInsets.symmetric(
                      vertical: 16,
                      horizontal: 20,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: const Color(0xFFF1F5F9)),
                    ),
                    child: Column(
                      children: [
                        Text(
                          'Today\'s Activity',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5,
                            color: Colors.grey.shade500,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(
                              _formatNumber(tempVal),
                              style: TextStyle(
                                fontSize: 40,
                                fontWeight: FontWeight.w800,
                                color: metric.color,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              metric.unit,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF64748B),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        // Stepper buttons with configured step increment
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            _circleStepBtn(
                              icon: Icons.remove,
                              onTap: () {
                                setSheetState(() {
                                  tempVal = math.max(
                                    0,
                                    tempVal - metric.stepIncrement,
                                  );
                                });
                              },
                            ),
                            const SizedBox(width: 24),
                            _circleStepBtn(
                              icon: Icons.add,
                              onTap: () {
                                setSheetState(() {
                                  tempVal += metric.stepIncrement;
                                });
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 16),

                  // Mini 7-day sparkline trend chart
                  if (metric.history.isNotEmpty)
                    Container(
                      height: 70,
                      width: double.infinity,
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: CustomPaint(
                        painter: FitnessSparklineChartPainter(
                          data: metric.history,
                          color: metric.color,
                        ),
                      ),
                    ),

                  const SizedBox(height: 20),

                  Row(
                    children: [
                      // Delete / clear button
                      IconButton(
                        style: IconButton.styleFrom(
                          backgroundColor: const Color(0xFFFEE2E2),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          padding: const EdgeInsets.all(14),
                        ),
                        icon: const Icon(
                          Icons.delete_outline,
                          color: Colors.red,
                        ),
                        onPressed: () {
                          setState(() {
                            _customMetrics.removeWhere(
                              (m) => m.id == metric.id,
                            );
                          });
                          Navigator.pop(ctx);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Cleared ${metric.name}')),
                          );
                        },
                      ),
                      const SizedBox(width: 12),
                      // Save button
                      Expanded(
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF0284C7),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                            elevation: 0,
                          ),
                          onPressed: saving
                              ? null
                              : () async {
                                  setSheetState(() => saving = true);

                                  await ref
                                      .read(healthProvider)
                                      .logVitalReading(
                                        metricType: metric.id,
                                        value: tempVal,
                                        unit: metric.unit,
                                        source: 'fitness_manual',
                                      );

                                  if (ctx.mounted) {
                                    Navigator.pop(ctx);
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          'Logged ${_formatNumber(tempVal)} ${metric.unit} for ${metric.name}',
                                        ),
                                      ),
                                    );
                                  }
                                },
                          child: saving
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Text(
                                  'Save Activity',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 15,
                                  ),
                                ),
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: MediaQuery.of(context).viewInsets.bottom),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _circleStepBtn({required IconData icon, required VoidCallback onTap}) {
    return Material(
      color: Colors.white,
      shape: const CircleBorder(),
      elevation: 1,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(8.0),
          child: Icon(icon, size: 20, color: const Color(0xFF1E293B)),
        ),
      ),
    );
  }
}

/// Custom Sparkline Chart Painter for 7-day fitness history
class FitnessSparklineChartPainter extends CustomPainter {
  final List<double> data;
  final Color color;

  FitnessSparklineChartPainter({required this.data, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    if (data.isEmpty) return;

    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [color.withValues(alpha: 0.25), color.withValues(alpha: 0.0)],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height))
      ..style = PaintingStyle.fill;

    final minVal = data.reduce(math.min);
    final maxVal = data.reduce(math.max);
    final range = (maxVal - minVal == 0) ? 1.0 : (maxVal - minVal);

    final points = <Offset>[];
    final stepX = size.width / (data.length > 1 ? data.length - 1 : 1);

    for (int i = 0; i < data.length; i++) {
      final x = i * stepX;
      final y =
          size.height - ((data[i] - minVal) / range * (size.height - 16)) - 8;
      points.add(Offset(x, y));
    }

    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (int i = 1; i < points.length; i++) {
      final p0 = points[i - 1];
      final p1 = points[i];
      final controlX = (p0.dx + p1.dx) / 2;
      path.cubicTo(controlX, p0.dy, controlX, p1.dy, p1.dx, p1.dy);
    }

    final fillPath = Path.from(path)
      ..lineTo(points.last.dx, size.height)
      ..lineTo(points.first.dx, size.height)
      ..close();

    canvas.drawPath(fillPath, fillPaint);
    canvas.drawPath(path, paint);

    // Latest point highlight
    final lastPoint = points.last;
    canvas.drawCircle(lastPoint, 4.5, Paint()..color = Colors.white);
    canvas.drawCircle(lastPoint, 3.0, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

/// Custom Mascot Painter for Fitness: Cute Athletic Sneaker with animated eyes and headband
class FitnessMascotPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2 + 10;

    // Soft drop shadow under sneaker
    final shadowPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.12)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
    canvas.drawOval(
      Rect.fromCenter(center: Offset(cx, cy + 32), width: 140, height: 18),
      shadowPaint,
    );

    // Sole of the shoe
    final solePaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    final solePath = Path()
      ..moveTo(cx - 55, cy + 22)
      ..quadraticBezierTo(cx - 60, cy + 30, cx - 40, cy + 30)
      ..lineTo(cx + 45, cy + 30)
      ..quadraticBezierTo(cx + 65, cy + 28, cx + 60, cy + 18)
      ..lineTo(cx - 55, cy + 22)
      ..close();
    canvas.drawPath(solePath, solePaint);

    // Main Sneaker Body (Energetic Sky / Cyan)
    final bodyPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFFE0F2FE), Colors.white],
      ).createShader(Rect.fromLTWH(cx - 60, cy - 35, 125, 65))
      ..style = PaintingStyle.fill;

    final bodyPath = Path()
      ..moveTo(cx - 55, cy + 22)
      ..quadraticBezierTo(cx - 52, cy - 10, cx - 35, cy - 25)
      ..quadraticBezierTo(cx - 15, cy - 35, cx + 10, cy - 30)
      ..quadraticBezierTo(cx + 30, cy - 10, cx + 45, cy + 10)
      ..lineTo(cx + 60, cy + 18)
      ..lineTo(cx - 55, cy + 22)
      ..close();
    canvas.drawPath(bodyPath, bodyPaint);

    // Athletic Headband / Stripe
    final stripePaint = Paint()
      ..color = const Color(0xFF0284C7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6.0
      ..strokeCap = StrokeCap.round;
    final stripePath = Path()
      ..moveTo(cx - 40, cy - 10)
      ..quadraticBezierTo(cx - 10, cy - 20, cx + 25, cy - 15);
    canvas.drawPath(stripePath, stripePaint);

    // Left Round Eye
    canvas.drawCircle(
      Offset(cx - 14, cy - 2),
      8,
      Paint()..color = const Color(0xFF0F172A),
    );
    canvas.drawCircle(
      Offset(cx - 16, cy - 4),
      2.5,
      Paint()..color = Colors.white,
    );

    // Right Winking Eye '<'
    final winkPaint = Paint()
      ..color = const Color(0xFF0F172A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.0
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final winkPath = Path()
      ..moveTo(cx + 16, cy - 6)
      ..lineTo(cx + 10, cy - 2)
      ..lineTo(cx + 16, cy + 2);
    canvas.drawPath(winkPath, winkPaint);

    // Cute Cheerful Smile
    final mouthPaint = Paint()
      ..color = const Color(0xFF0F172A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.8
      ..strokeCap = StrokeCap.round;
    final mouthPath = Path()
      ..moveTo(cx - 6, cy + 10)
      ..quadraticBezierTo(cx + 2, cy + 16, cx + 10, cy + 10);
    canvas.drawPath(mouthPath, mouthPaint);

    // Cute Rosy Cheeks
    final cheekPaint = Paint()
      ..color = const Color(0xFFF43F5E).withValues(alpha: 0.45)
      ..style = PaintingStyle.fill;
    canvas.drawOval(
      Rect.fromCenter(center: Offset(cx - 22, cy + 6), width: 7, height: 4),
      cheekPaint,
    );
    canvas.drawOval(
      Rect.fromCenter(center: Offset(cx + 20, cy + 6), width: 7, height: 4),
      cheekPaint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
