import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/features/health_vitals/presentation/widgets/vital_log_sheet.dart';

class KlikVitalsPage extends ConsumerStatefulWidget {
  final double bgRight;
  final double bgBottom;
  final double bgWidth;
  final double bgHeight;
  final double bgOpacity;

  const KlikVitalsPage({
    super.key,
    this.bgRight = -10.0,
    this.bgBottom = -10.0,
    this.bgWidth = 180.0,
    this.bgHeight = 220.0,
    this.bgOpacity = 0.15,
  });

  @override
  ConsumerState<KlikVitalsPage> createState() => _KlikVitalsPageState();
}

class _KlikVitalsPageState extends ConsumerState<KlikVitalsPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(healthProvider).loadHealthData();
      }
    });
  }

  void _showLogSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => VitalLogSheet(
        onSaved: () {
          ref.read(healthProvider).loadHealthData();
          Navigator.pop(context);
        },
      ),
    );
  }

  String _formatVitalValue(Map<String, dynamic>? val, String fallback) {
    if (val == null) return fallback;
    final numValue = val['value'];
    if (numValue is num) {
      if (numValue == numValue.roundToDouble()) {
        return numValue.round().toString();
      }
      return numValue.toString();
    }
    return numValue?.toString() ?? fallback;
  }

  @override
  Widget build(BuildContext context) {
    final health = ref.watch(healthProvider);

    // Get vital values from healthProvider, fallback to design defaults
    final bpVal = health.getLatestVital('blood_pressure') ?? health.getLatestVital('blood_pressure_systolic');
    final bpValueStr = _formatVitalValue(bpVal, '0');

    final sugarVal = health.getLatestVital('blood_sugar');
    final sugarValueStr = _formatVitalValue(sugarVal, '0');

    final weightVal = health.getLatestVital('weight');
    final weightValueStr = _formatVitalValue(weightVal, '0');

    return Scaffold(
      backgroundColor: const Color(0xFF0063FF), // Match primary blue of header
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Column(
          children: [
            // Blue Header Section
            Container(
              height: 240,
              width: double.infinity,
              color: const Color(0xFF0063FF),
              child: Stack(
                children: [
                  // Stethoscope Background (stresscope) with opacity
                  Positioned(
                    right: widget.bgRight,
                    bottom: widget.bgBottom,
                    child: Opacity(
                      opacity: widget.bgOpacity,
                      child: SvgPicture.asset(
                        'assets/images/stereoscope.svg',
                        width: widget.bgWidth,
                        height: widget.bgHeight,
                        fit: BoxFit.contain,
                        colorFilter: const ColorFilter.mode(Colors.white, BlendMode.srcIn),
                      ),
                    ),
                  ),
                  // Back Button
                  Positioned(
                    left: 14,
                    top: MediaQuery.of(context).padding.top + 8,
                    child: GestureDetector(
                      onTap: () => Navigator.pop(context),
                      behavior: HitTestBehavior.opaque,
                      child: const Padding(
                        padding: EdgeInsets.all(8),
                        child: Icon(
                          Icons.arrow_back_ios_new_rounded,
                          color: Colors.white,
                          size: 24,
                        ),
                      ),
                    ),
                  ),
                  // Title / Subtitle Column
                  Positioned(
                    left: 24,
                    bottom: 24,
                    child: const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Vitals',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 42,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.5,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Insights',
                          style: TextStyle(
                            color: Colors.white60,
                            fontSize: 22,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  // Vitals Droplet Icon Circle on Right
                  Positioned(
                    right: 24,
                    bottom: 20,
                    child: SvgPicture.asset(
                      'assets/images/vitals.svg',
                      width: 86,
                      height: 86,
                    ),
                  ),
                ],
              ),
            ),
            // White Card Section containing vitals list
            Expanded(
              child: Container(
                width: double.infinity,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.only(
                    topLeft: Radius.circular(32),
                    topRight: Radius.circular(32),
                  ),
                ),
                child: Column(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(24, 32, 24, 16),
                        child: Column(
                          children: [
                            // Blood Pressure row
                            _buildVitalRow(
                              iconAsset: 'assets/images/BloodPressure.svg',
                              label: 'Blood pressure',
                              textColor: const Color(0xFFFF4B55),
                              value: bpValueStr,
                              unit: 'mmHg',
                            ),
                            const Divider(color: Color(0xFFF1F5F9), height: 36, thickness: 1),
                            // Sugar row
                            _buildVitalRow(
                              iconAsset: 'assets/images/Blood Glucose Meter.svg',
                              label: 'Sugar',
                              textColor: const Color(0xFF9E6CF5),
                              value: sugarValueStr,
                              unit: 'mg/Dl',
                            ),
                            const Divider(color: Color(0xFFF1F5F9), height: 36, thickness: 1),
                            // Body Weight row
                            _buildVitalRow(
                              iconAsset: 'assets/images/Body Weight Tracker.svg',
                              label: 'Body Weight',
                              textColor: const Color(0xFFFF8F21),
                              value: weightValueStr,
                              unit: 'Kgs',
                            ),
                          ],
                        ),
                      ),
                    ),
                    // Log Data Button at the bottom
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        24,
                        16,
                        24,
                        MediaQuery.of(context).padding.bottom > 0
                            ? MediaQuery.of(context).padding.bottom + 8
                            : 24,
                      ),
                      child: SizedBox(
                        width: double.infinity,
                        height: 52,
                        child: ElevatedButton(
                          onPressed: () => _showLogSheet(context),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF1CB162),
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(26),
                            ),
                          ),
                          child: const Text(
                            'Log Data +',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildVitalRow({
    required String iconAsset,
    required String label,
    required Color textColor,
    required String value,
    required String unit,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          // SVG Icon
          SvgPicture.asset(
            iconAsset,
            width: 32,
            height: 32,
            fit: BoxFit.contain,
          ),
          const SizedBox(width: 16),
          // Vital Name
          Text(
            label,
            style: TextStyle(
              color: textColor,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
          const Spacer(),
          // Value & Unit
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                value,
                style: const TextStyle(
                  color: Color(0xFF1C1C1E),
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 4),
              Text(
                unit,
                style: const TextStyle(
                  color: Color(0xFF8A8A8F),
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
