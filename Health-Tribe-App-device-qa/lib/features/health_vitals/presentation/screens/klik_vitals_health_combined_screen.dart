import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/health_document_service.dart';
import 'package:health_tribe_app/core/services/health_sync_service.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/full_camera_screen.dart';
import 'health_info_add_screen.dart';

enum MetricIconType {
  heart,
  sugar,
  bp,
  cholesterol,
  iron,
  vitamins,
  weight,
  sleep,
  spo2,
  restingHeart,
  custom,
}

class HealthMetricDefinition {
  final String id;
  final List<String> queryKeys;
  final String name;
  final String defaultUnit;
  final Color color;
  final Color bgColor;
  final MetricIconType iconType;
  final double normalMin;
  final double normalMax;
  final double defaultInitialValue;

  const HealthMetricDefinition({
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
  });
}

class HealthMetricData {
  final String id;
  final String name;
  final double? numericValue;
  final String displayValue;
  final String unit;
  final Color color;
  final Color bgColor;
  final MetricIconType iconType;
  final double normalMin;
  final double normalMax;
  final double defaultInitialValue;
  final List<double> history;

  HealthMetricData({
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
    required this.history,
  });
}

class KlikVitalsHealthCombinedScreen extends ConsumerStatefulWidget {
  const KlikVitalsHealthCombinedScreen({super.key});

  @override
  ConsumerState<KlikVitalsHealthCombinedScreen> createState() =>
      _KlikVitalsHealthCombinedScreenState();
}

class _KlikVitalsHealthCombinedScreenState
    extends ConsumerState<KlikVitalsHealthCombinedScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _mascotAnimController;
  late Animation<double> _mascotBreatheAnim;

  // Static standard definitions matching the mockup design
  static const List<HealthMetricDefinition> _standardDefinitions = [
    HealthMetricDefinition(
      id: 'heart_rate',
      queryKeys: ['heart_rate', 'hr'],
      name: 'Heart Rate',
      defaultUnit: 'bpm',
      color: Color(0xFFEF4444),
      bgColor: Color(0xFFFEE2E2),
      iconType: MetricIconType.heart,
      normalMin: 60,
      normalMax: 100,
      defaultInitialValue: 75,
    ),
    HealthMetricDefinition(
      id: 'blood_sugar',
      queryKeys: ['blood_sugar', 'sugar', 'glucose'],
      name: 'Sugar',
      defaultUnit: 'mg/dL',
      color: Color(0xFF8B5CF6),
      bgColor: Color(0xFFF3E8FF),
      iconType: MetricIconType.sugar,
      normalMin: 70,
      normalMax: 140,
      defaultInitialValue: 100,
    ),
    HealthMetricDefinition(
      id: 'blood_pressure',
      queryKeys: ['blood_pressure', 'blood_pressure_systolic', 'bp'],
      name: 'Blood Pressure',
      defaultUnit: 'mmHg',
      color: Color(0xFFEF4444),
      bgColor: Color(0xFFFFE4E6),
      iconType: MetricIconType.bp,
      normalMin: 90,
      normalMax: 120,
      defaultInitialValue: 120,
    ),
    HealthMetricDefinition(
      id: 'cholesterol',
      queryKeys: ['cholesterol', 'ldl_cholesterol', 'ldl'],
      name: 'Cholesterol',
      defaultUnit: 'mg/dL',
      color: Color(0xFF8B5CF6),
      bgColor: Color(0xFFF3E8FF),
      iconType: MetricIconType.cholesterol,
      normalMin: 125,
      normalMax: 200,
      defaultInitialValue: 150,
    ),
    HealthMetricDefinition(
      id: 'iron',
      queryKeys: ['iron', 'fe'],
      name: 'Iron',
      defaultUnit: 'µg/dL',
      color: Color(0xFF8B5CF6),
      bgColor: Color(0xFFF3E8FF),
      iconType: MetricIconType.iron,
      normalMin: 60,
      normalMax: 170,
      defaultInitialValue: 110,
    ),
    HealthMetricDefinition(
      id: 'vitamins',
      queryKeys: ['vitamins', 'vitamin', 'vitamin_d'],
      name: 'Vitamins',
      defaultUnit: 'ng/mL',
      color: Color(0xFFF97316),
      bgColor: Color(0xFFFFEDD5),
      iconType: MetricIconType.vitamins,
      normalMin: 30,
      normalMax: 100,
      defaultInitialValue: 50,
    ),
    HealthMetricDefinition(
      id: 'weight',
      queryKeys: ['weight', 'body_weight'],
      name: 'Weight',
      defaultUnit: 'kg',
      color: Color(0xFFF97316),
      bgColor: Color(0xFFFFEDD5),
      iconType: MetricIconType.weight,
      normalMin: 50,
      normalMax: 85,
      defaultInitialValue: 70,
    ),
    HealthMetricDefinition(
      id: 'sleep',
      queryKeys: ['sleep', 'sleep_minutes', 'sleep_session'],
      name: 'Sleep',
      defaultUnit: 'mins',
      color: Color(0xFF6366F1),
      bgColor: Color(0xFFE0E7FF),
      iconType: MetricIconType.sleep,
      normalMin: 420,
      normalMax: 540,
      defaultInitialValue: 450,
    ),
    HealthMetricDefinition(
      id: 'spo2',
      queryKeys: ['spo2', 'blood_oxygen'],
      name: 'Blood Oxygen (SpO₂)',
      defaultUnit: '%',
      color: Color(0xFF0EA5E9),
      bgColor: Color(0xFFE0F2FE),
      iconType: MetricIconType.spo2,
      normalMin: 95,
      normalMax: 100,
      defaultInitialValue: 98,
    ),
    HealthMetricDefinition(
      id: 'resting_heart_rate',
      queryKeys: ['resting_heart_rate', 'resting_hr'],
      name: 'Resting Pulse',
      defaultUnit: 'bpm',
      color: Color(0xFFEC4899),
      bgColor: Color(0xFFFCE7F3),
      iconType: MetricIconType.restingHeart,
      normalMin: 55,
      normalMax: 80,
      defaultInitialValue: 64,
    ),
  ];

  // User-created custom metrics
  final List<HealthMetricData> _customMetrics = [];

  @override
  void initState() {
    super.initState();
    _mascotAnimController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )..repeat(reverse: true);

    _mascotBreatheAnim = Tween<double>(begin: 0.0, end: -6.0).animate(
      CurvedAnimation(parent: _mascotAnimController, curve: Curves.easeInOut),
    );

    // 1. Instant Fast Fetch from Hive cache + api/health/vitals
    // 2. Background sync with Apple Health / Google Health Connect
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(healthProvider).fetchVitalsFast();
        _syncHealthHub();
      }
    });

    // 3. Listen to camera OCR completion / document upload notifications
    HealthDocumentService.ocrUpdateNotifier.addListener(_onOcrUpdate);
  }

  void _onOcrUpdate() {
    if (mounted) {
      ref.read(healthProvider).fetchVitalsFast(forceReload: true);
    }
  }

  Future<void> _syncHealthHub() async {
    try {
      await ref.read(healthProvider).syncWithHealthHub();
    } catch (_) {}
  }

  @override
  void dispose() {
    HealthDocumentService.ocrUpdateNotifier.removeListener(_onOcrUpdate);
    _mascotAnimController.dispose();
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
          if (v != null && v > 0) {
            history.add(v);
          }
        }
      }
    }
    // Reverse to chronological order (oldest to newest)
    final chronological = history.reversed.toList();
    if (chronological.length > 7) {
      return chronological.sublist(chronological.length - 7);
    }
    return chronological;
  }

  List<HealthMetricData> _buildDynamicMetrics(dynamic health) {
    final List<dynamic> allVitals = health.vitals;
    final List<HealthMetricData> result = [];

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
          if (parsed != null && parsed > 0) {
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

      // Dual BP Support: format as systolic/diastolic (e.g. 120/80 mmHg)
      if (def.id == 'blood_pressure') {
        final systolic =
            health.getLatestVital('blood_pressure_systolic') ??
            health.getLatestVital('blood_pressure');
        final diastolic = health.getLatestVital('blood_pressure_diastolic');
        if (systolic != null && diastolic != null) {
          final sVal = systolic['value'];
          final dVal = diastolic['value'];
          if (sVal != null && dVal != null) {
            displayVal = '$sVal/$dVal';
            numVal = double.tryParse(sVal.toString());
            unit = systolic['unit']?.toString() ?? 'mmHg';
          }
        }
      }

      final history = _extractHistory(allVitals, def.queryKeys);
      if (history.isEmpty && numVal != null) {
        history.add(numVal);
      }

      result.add(
        HealthMetricData(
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
          history: history,
        ),
      );
    }

    // Append user-created custom metrics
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
          color: const Color(0xFF14AE5C),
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
                // Green Hero Header with Mascot
                Container(
                  width: double.infinity,
                  decoration: const BoxDecoration(
                    color: Color(0xFF14AE5C),
                    borderRadius: BorderRadius.vertical(
                      bottom: Radius.circular(32),
                    ),
                  ),
                  padding: EdgeInsets.only(
                    top: topPadding > 0 ? topPadding : 12,
                    left: 16,
                    right: 16,
                    bottom:
                        48, // Extended so green background sits behind floating top cards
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
                                PageRouteBuilder(
                                  transitionDuration: const Duration(
                                    milliseconds: 420,
                                  ),
                                  reverseTransitionDuration: const Duration(
                                    milliseconds: 300,
                                  ),
                                  pageBuilder: (_, __, ___) =>
                                      const FullCameraScreen(
                                        initToHealth: true,
                                      ),
                                  transitionsBuilder:
                                      (
                                        context,
                                        animation,
                                        secondaryAnimation,
                                        child,
                                      ) {
                                        final curved = CurvedAnimation(
                                          parent: animation,
                                          curve: Curves.easeOutCubic,
                                          reverseCurve: Curves.easeInCubic,
                                        );
                                        final offsetTween = Tween<Offset>(
                                          begin: const Offset(0, 0.18),
                                          end: Offset.zero,
                                        );
                                        final scaleTween = Tween<double>(
                                          begin: 1.02,
                                          end: 1.0,
                                        );
                                        return FadeTransition(
                                          opacity: CurvedAnimation(
                                            parent: curved,
                                            curve: const Interval(
                                              0.0,
                                              1.0,
                                              curve: Curves.easeOut,
                                            ),
                                          ),
                                          child: SlideTransition(
                                            position: offsetTween.animate(
                                              curved,
                                            ),
                                            child: ScaleTransition(
                                              scale: scaleTween.animate(curved),
                                              child: child,
                                            ),
                                          ),
                                        );
                                      },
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
                                  width: 30,
                                  height: 30,
                                  color: Colors.white,
                                  colorBlendMode: BlendMode.srcIn,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),

                      // Animated Stethoscope Mascot
                      AnimatedBuilder(
                        animation: _mascotBreatheAnim,
                        builder: (context, child) {
                          return Transform.translate(
                            offset: Offset(0, _mascotBreatheAnim.value),
                            child: SizedBox(
                              width: 220,
                              height: 125,
                              child: CustomPaint(
                                painter: StethoscopeMascotPainter(),
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),

                // Floating Dynamic Metric Cards Grid (overlapping green header)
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

  Widget _buildMetricCard(HealthMetricData metric) {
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
                      fontSize: 26,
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
                  color: Color(0xFF14AE5C),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.add, color: Colors.white, size: 24),
              ),
              const SizedBox(height: 10),
              const Text(
                'Add your own',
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

  Widget _buildMetricIcon(MetricIconType type, Color color) {
    switch (type) {
      case MetricIconType.heart:
        return Icon(Icons.favorite, color: color, size: 24);
      case MetricIconType.sugar:
        return CustomPaint(
          size: const Size(24, 24),
          painter: SugarCubesPainter(color: color),
        );
      case MetricIconType.bp:
        return CustomPaint(
          size: const Size(24, 24),
          painter: BloodPressureIconPainter(color: color),
        );
      case MetricIconType.cholesterol:
        return CustomPaint(
          size: const Size(24, 24),
          painter: CellClusterPainter(color: color),
        );
      case MetricIconType.iron:
        return CustomPaint(
          size: const Size(24, 24),
          painter: IronCapsulePainter(color: color),
        );
      case MetricIconType.vitamins:
        return CustomPaint(
          size: const Size(24, 24),
          painter: VitaminBottlePainter(color: color),
        );
      case MetricIconType.weight:
        return CustomPaint(
          size: const Size(24, 24),
          painter: WeighingScalePainter(color: color),
        );
      case MetricIconType.sleep:
        return Icon(Icons.bedtime_rounded, color: color, size: 22);
      case MetricIconType.spo2:
        return Icon(Icons.air_rounded, color: color, size: 22);
      case MetricIconType.restingHeart:
        return Icon(Icons.monitor_heart_rounded, color: color, size: 22);
      case MetricIconType.custom:
        return Icon(Icons.analytics_outlined, color: color, size: 22);
    }
  }

  void _openDetailSheet(HealthMetricData metric) {
    double tempVal = metric.numericValue ?? metric.defaultInitialValue;
    bool saving = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final isElevated = tempVal > metric.normalMax;
            final isLow = tempVal < metric.normalMin;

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
                                  color: isElevated
                                      ? Colors.red
                                      : (isLow
                                            ? Colors.orange
                                            : const Color(0xFF14AE5C)),
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                isElevated
                                    ? 'Elevated'
                                    : (isLow ? 'Low' : 'Normal Range'),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: isElevated
                                      ? Colors.red
                                      : (isLow
                                            ? Colors.orange
                                            : const Color(0xFF14AE5C)),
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
                          'Current Reading',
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

                        // Stepper buttons
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            _circleStepBtn(
                              icon: Icons.remove,
                              onTap: () {
                                setSheetState(() {
                                  tempVal = math.max(0, tempVal - 1);
                                });
                              },
                            ),
                            const SizedBox(width: 24),
                            _circleStepBtn(
                              icon: Icons.add,
                              onTap: () {
                                setSheetState(() {
                                  tempVal += 1;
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
                        painter: SparklineChartPainter(
                          data: metric.history,
                          color: metric.color,
                        ),
                      ),
                    ),

                  const SizedBox(height: 20),

                  Row(
                    children: [
                      // Delete button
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
                            backgroundColor: const Color(0xFF14AE5C),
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

                                  // Optimistic in-memory update + save to api/health/vitals
                                  await ref
                                      .read(healthProvider)
                                      .logVitalReading(
                                        metricType: metric.id,
                                        value: tempVal,
                                        unit: metric.unit,
                                        source: 'manual',
                                      );

                                  if (ctx.mounted) {
                                    Navigator.pop(ctx);
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          'Updated ${metric.name} to ${_formatNumber(tempVal)} ${metric.unit}',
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
                                  'Save Reading',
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
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: Colors.white,
          shape: BoxShape.circle,
          border: Border.all(color: const Color(0xFFE2E8F0)),
          boxShadow: [
            BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 4),
          ],
        ),
        child: Icon(icon, size: 20, color: const Color(0xFF1E293B)),
      ),
    );
  }

  void _openAddSheet() {
    final nameCtrl = TextEditingController();
    final valueCtrl = TextEditingController();
    final unitCtrl = TextEditingController();
    Color selectedColor = const Color(0xFFEF4444);
    MetricIconType selectedIcon = MetricIconType.custom;
    bool isAdding = false;

    final colorOptions = [
      const Color(0xFFEF4444),
      const Color(0xFF8B5CF6),
      const Color(0xFFF97316),
      const Color(0xFF14AE5C),
      const Color(0xFF0284C7),
      const Color(0xFFEC4899),
    ];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return Container(
              padding: EdgeInsets.fromLTRB(
                24,
                20,
                24,
                MediaQuery.of(context).viewInsets.bottom + 24,
              ),
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 44,
                        height: 4,
                        decoration: BoxDecoration(
                          color: const Color(0xFFE2E8F0),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Add New Metric',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Name input
                    TextField(
                      controller: nameCtrl,
                      decoration: InputDecoration(
                        labelText: 'Metric Name (e.g. Sleep, Water, Steps)',
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Value and Unit inputs
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: valueCtrl,
                            keyboardType: TextInputType.number,
                            decoration: InputDecoration(
                              labelText: 'Value',
                              filled: true,
                              fillColor: const Color(0xFFF8FAFC),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide.none,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextField(
                            controller: unitCtrl,
                            decoration: InputDecoration(
                              labelText: 'Unit (e.g. hrs, ml)',
                              filled: true,
                              fillColor: const Color(0xFFF8FAFC),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide.none,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    const Text(
                      'Color Accent',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: colorOptions.map((c) {
                        final isSelected = c.value == selectedColor.value;
                        return GestureDetector(
                          onTap: () => setSheetState(() => selectedColor = c),
                          child: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: c,
                              shape: BoxShape.circle,
                              border: isSelected
                                  ? Border.all(color: Colors.black, width: 2.5)
                                  : null,
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 20),

                    // Add Button
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF14AE5C),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          elevation: 0,
                        ),
                        onPressed: isAdding
                            ? null
                            : () async {
                                final name = nameCtrl.text.trim();
                                final val =
                                    double.tryParse(valueCtrl.text.trim()) ??
                                    0.0;
                                final unit = unitCtrl.text.trim().isEmpty
                                    ? 'pts'
                                    : unitCtrl.text.trim();

                                if (name.isNotEmpty) {
                                  setSheetState(() => isAdding = true);
                                  final metricKey = name
                                      .toLowerCase()
                                      .replaceAll(RegExp(r'\s+'), '_');

                                  // Post to API backend with instant Hive cache and optimistic UI update
                                  await ref
                                      .read(healthProvider)
                                      .logVitalReading(
                                        metricType: metricKey,
                                        value: val,
                                        unit: unit,
                                        source: 'manual',
                                      );

                                  setState(() {
                                    _customMetrics.add(
                                      HealthMetricData(
                                        id: metricKey,
                                        name: name,
                                        numericValue: val,
                                        displayValue: _formatNumber(val),
                                        unit: unit,
                                        color: selectedColor,
                                        bgColor: selectedColor.withOpacity(
                                          0.15,
                                        ),
                                        iconType: selectedIcon,
                                        normalMin: val * 0.8,
                                        normalMax: val * 1.2,
                                        defaultInitialValue: val,
                                        history: [val],
                                      ),
                                    );
                                  });

                                  if (ctx.mounted) {
                                    Navigator.pop(ctx);
                                  }
                                }
                              },
                        child: isAdding
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Text(
                                'Add Card',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 16,
                                ),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class StethoscopeMascotPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final double cx = size.width / 2;
    final double cy = size.height * 0.58;

    final tubePaint = Paint()
      ..color = const Color(0xFF6EE7B7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 14
      ..strokeCap = StrokeCap.round;

    final innerTubePaint = Paint()
      ..color = const Color(0xFFA7F3D0)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 8
      ..strokeCap = StrokeCap.round;

    // Bottom U-bend of stethoscope
    final Path lowerLoop = Path()
      ..moveTo(cx - 36, cy + 8)
      ..cubicTo(cx - 36, cy + 44, cx + 36, cy + 44, cx + 36, cy + 8);

    canvas.drawPath(lowerLoop, tubePaint);
    canvas.drawPath(lowerLoop, innerTubePaint);

    // Left earpiece arm curving up
    final Path leftArm = Path()
      ..moveTo(cx - 36, cy + 8)
      ..cubicTo(cx - 56, cy + 4, cx - 68, cy - 24, cx - 62, cy - 44)
      ..cubicTo(cx - 58, cy - 54, cx - 48, cy - 50, cx - 44, cy - 42);

    canvas.drawPath(leftArm, innerTubePaint);

    // Right earpiece arm curving up
    final Path rightArm = Path()
      ..moveTo(cx + 36, cy + 8)
      ..cubicTo(cx + 56, cy + 4, cx + 68, cy - 24, cx + 62, cy - 44)
      ..cubicTo(cx + 58, cy - 54, cx + 48, cy - 50, cx + 44, cy - 42);

    canvas.drawPath(rightArm, innerTubePaint);

    final earBellPaint = Paint()..color = const Color(0xFF6EE7B7);
    final earDetailPaint = Paint()
      ..color = const Color(0xFF065F46)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3
      ..strokeCap = StrokeCap.round;

    // Left ear bell circle
    canvas.drawCircle(Offset(cx - 68, cy - 14), 8, earBellPaint);
    canvas.drawCircle(
      Offset(cx - 70, cy - 15),
      1.2,
      Paint()..color = const Color(0xFF065F46),
    );
    canvas.drawCircle(
      Offset(cx - 66, cy - 15),
      1.2,
      Paint()..color = const Color(0xFF065F46),
    );
    canvas.drawArc(
      Rect.fromCenter(center: Offset(cx - 68, cy - 13), width: 5, height: 4),
      0,
      math.pi,
      false,
      earDetailPaint,
    );

    // Right ear bell circle
    canvas.drawCircle(Offset(cx + 68, cy - 14), 8, earBellPaint);
    canvas.drawCircle(
      Offset(cx + 66, cy - 15),
      1.2,
      Paint()..color = const Color(0xFF065F46),
    );
    canvas.drawCircle(
      Offset(cx + 70, cy - 15),
      1.2,
      Paint()..color = const Color(0xFF065F46),
    );
    canvas.drawArc(
      Rect.fromCenter(center: Offset(cx + 68, cy - 13), width: 5, height: 4),
      0,
      math.pi,
      false,
      earDetailPaint,
    );

    // Left Big Round Eye
    canvas.drawCircle(
      Offset(cx - 12, cy - 35),
      9,
      Paint()..color = Colors.white,
    );
    canvas.drawCircle(
      Offset(cx - 11, cy - 35),
      4.5,
      Paint()..color = const Color(0xFF0F172A),
    );
    canvas.drawCircle(
      Offset(cx - 12, cy - 37),
      1.8,
      Paint()..color = Colors.white,
    );

    // Right Eye: Winking '<' symbol as shown in design
    final winkPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final winkPath = Path()
      ..moveTo(cx + 17, cy - 40)
      ..lineTo(cx + 11, cy - 35)
      ..lineTo(cx + 17, cy - 30);
    canvas.drawPath(winkPath, winkPaint);

    // Cute Wide Smile
    final mouthPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round;

    final mouthPath = Path()
      ..moveTo(cx - 14, cy - 18)
      ..quadraticBezierTo(cx, cy - 8, cx + 14, cy - 18);
    canvas.drawPath(mouthPath, mouthPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class SugarCubesPainter extends CustomPainter {
  final Color color;
  SugarCubesPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    // Bottom left cube
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(3, 10, 8, 8),
        const Radius.circular(2),
      ),
      paint,
    );
    // Bottom right cube
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(12, 10, 8, 8),
        const Radius.circular(2),
      ),
      paint,
    );
    // Top center cube
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(7.5, 3, 8, 8),
        const Radius.circular(2),
      ),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class BloodPressureIconPainter extends CustomPainter {
  final Color color;
  BloodPressureIconPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round;

    // Monitor display body
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(10, 3, 11, 13),
        const Radius.circular(3),
      ),
      strokePaint,
    );

    // Screen lines
    canvas.drawLine(const Offset(13, 6), const Offset(18, 6), strokePaint);
    canvas.drawLine(const Offset(13, 9), const Offset(18, 9), strokePaint);

    // Cuff tube and bulb
    final path = Path()
      ..moveTo(10, 14)
      ..cubicTo(6, 14, 5, 18, 7, 20)
      ..cubicTo(8.5, 21, 10, 20, 10, 18.5);
    canvas.drawPath(path, strokePaint);
    canvas.drawCircle(const Offset(5, 18), 2.5, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class CellClusterPainter extends CustomPainter {
  final Color color;
  CellClusterPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final fillPaint = Paint()..color = color;
    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;

    canvas.drawCircle(const Offset(12, 12), 9, strokePaint);
    canvas.drawCircle(const Offset(9, 9.5), 1.8, fillPaint);
    canvas.drawCircle(const Offset(13, 8.5), 1.5, fillPaint);
    canvas.drawCircle(const Offset(15.5, 11.5), 2.0, fillPaint);
    canvas.drawCircle(const Offset(9.5, 14), 1.8, fillPaint);
    canvas.drawCircle(const Offset(13.5, 14.5), 2.2, fillPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class IronCapsulePainter extends CustomPainter {
  final Color color;
  IronCapsulePainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final fillPaint = Paint()..color = color;

    // Angled capsule
    canvas.save();
    canvas.translate(12, 12);
    canvas.rotate(-math.pi / 6);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(-6, -3, 12, 6),
        const Radius.circular(3),
      ),
      fillPaint,
    );
    canvas.restore();

    // Floating ions
    canvas.drawCircle(const Offset(6, 7), 1.5, fillPaint);
    canvas.drawCircle(const Offset(18, 7), 1.3, fillPaint);
    canvas.drawCircle(const Offset(18, 17), 1.8, fillPaint);
    canvas.drawCircle(const Offset(7, 17), 1.4, fillPaint);

    // Fe text in center
    const textSpan = TextSpan(
      text: 'Fe',
      style: TextStyle(
        color: Colors.white,
        fontSize: 5.5,
        fontWeight: FontWeight.bold,
      ),
    );
    final textPainter = TextPainter(
      text: textSpan,
      textDirection: TextDirection.ltr,
    )..layout();
    textPainter.paint(canvas, const Offset(9.5, 9.5));
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class VitaminBottlePainter extends CustomPainter {
  final Color color;
  VitaminBottlePainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;

    final fillPaint = Paint()..color = color;

    // Bottle bottle shape
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(9, 7, 11, 13),
        const Radius.circular(2.5),
      ),
      strokePaint,
    );
    // Cap
    canvas.drawLine(const Offset(8, 5), const Offset(21, 5), strokePaint);
    canvas.drawLine(const Offset(10, 5), const Offset(10, 7), strokePaint);
    canvas.drawLine(const Offset(19, 5), const Offset(19, 7), strokePaint);

    // Round pill in foreground
    canvas.drawCircle(const Offset(8, 16), 4.5, fillPaint);
    canvas.drawLine(
      const Offset(5.5, 16),
      const Offset(10.5, 16),
      Paint()
        ..color = Colors.white
        ..strokeWidth = 1.2,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class WeighingScalePainter extends CustomPainter {
  final Color color;
  WeighingScalePainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final fillPaint = Paint()..color = color;

    // Scale body
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(4, 4, 16, 16),
        const Radius.circular(4),
      ),
      fillPaint,
    );

    // Top dial display
    final dialPath = Path()
      ..moveTo(9.5, 8)
      ..lineTo(14.5, 8)
      ..arcToPoint(
        const Offset(9.5, 8),
        radius: const Radius.circular(2.5),
        clockwise: false,
      );
    canvas.drawPath(dialPath, Paint()..color = Colors.white);
    canvas.drawCircle(const Offset(12, 7.8), 0.8, fillPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class SparklineChartPainter extends CustomPainter {
  final List<double> data;
  final Color color;

  SparklineChartPainter({required this.data, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    if (data.length < 2) return;

    final min = data.reduce(math.min);
    final max = data.reduce(math.max);
    final range = (max - min) == 0 ? 1.0 : (max - min);

    final linePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final dotPaint = Paint()..color = color;
    final dotInner = Paint()..color = Colors.white;

    final path = Path();
    final stepX = size.width / (data.length - 1);

    for (int i = 0; i < data.length; i++) {
      final x = i * stepX;
      final y =
          size.height - ((data[i] - min) / range) * (size.height - 12) - 6;

      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    canvas.drawPath(path, linePaint);

    for (int i = 0; i < data.length; i++) {
      final x = i * stepX;
      final y =
          size.height - ((data[i] - min) / range) * (size.height - 12) - 6;
      canvas.drawCircle(Offset(x, y), 3.5, dotPaint);
      canvas.drawCircle(Offset(x, y), 1.8, dotInner);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}
