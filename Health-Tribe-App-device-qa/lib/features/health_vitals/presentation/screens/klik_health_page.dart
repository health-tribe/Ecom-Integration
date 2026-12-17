import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/features/health_vitals/presentation/widgets/vital_log_sheet.dart';

class KlikHealthPage extends ConsumerStatefulWidget {
  const KlikHealthPage({super.key});

  @override
  ConsumerState<KlikHealthPage> createState() => _KlikHealthPageState();
}

class _KlikHealthPageState extends ConsumerState<KlikHealthPage> {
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

    // Get vital values from healthProvider, fallback to design defaults (99)
    final hrVal = health.getLatestVital('heart_rate');
    final hrValueStr = _formatVitalValue(hrVal, '0');

    final vitaminsVal =
        health.getLatestVital('vitamins') ?? health.getLatestVital('vitamin');
    final vitaminsValueStr = _formatVitalValue(vitaminsVal, '0');

    final cholesterolVal =
        health.getLatestVital('cholesterol') ??
        health.getLatestVital('ldl_cholesterol');
    final cholesterolValueStr = _formatVitalValue(cholesterolVal, '0');

    final ironVal = health.getLatestVital('iron');
    final ironValueStr = _formatVitalValue(ironVal, '0');

    return Scaffold(
      backgroundColor: const Color(
        0xFFFB3748,
      ), // Vibrant red background matching mockup
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Column(
          children: [
            // Red Header Section
            Container(
              height: 240,
              width: double.infinity,
              color: const Color(0xFFFB3748),
              child: Stack(
                children: [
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
                          'Health',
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
                  // Red Heart Circle on Right
                  Positioned(
                    right: 24,
                    bottom: 20,
                    child: Container(
                      width: 86,
                      height: 86,
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                      ),
                      padding: const EdgeInsets.all(22),
                      child: SvgPicture.asset(
                        'assets/images/heart1.svg',
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // White Card Section containing health vitals list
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
                            // Heart Rate row
                            _buildVitalRow(
                              iconAsset: 'assets/images/heart1.svg',
                              label: 'Heart Rate',
                              textColor: const Color(0xFFFF4B55),
                              value: hrValueStr,
                              unit: 'Bmp',
                            ),
                            const Divider(
                              color: Color(0xFFF1F5F9),
                              height: 36,
                              thickness: 1,
                            ),
                            // Vitamins row
                            _buildVitalRow(
                              iconAsset: 'assets/images/hugeicons_wellness.svg',
                              label: 'Vitamins',
                              textColor: const Color(0xFFFF8F21),
                              value: vitaminsValueStr,
                              unit: 'Ng/Ml',
                            ),
                            const Divider(
                              color: Color(0xFFF1F5F9),
                              height: 36,
                              thickness: 1,
                            ),
                            // LDL Cholesterol row
                            _buildVitalRow(
                              iconAsset:
                                  'assets/images/Diabetes Blood Test.svg',
                              label: 'LDL Cholesterol',
                              textColor: const Color(0xFF9E6CF5),
                              value: cholesterolValueStr,
                              unit: 'Mg/Dl',
                            ),
                            const Divider(
                              color: Color(0xFFF1F5F9),
                              height: 36,
                              thickness: 1,
                            ),
                            // Iron row
                            _buildVitalRow(
                              iconAsset: 'assets/images/vitals.svg',
                              label: 'Iron',
                              textColor: const Color(0xFF9E6CF5),
                              value: ironValueStr,
                              unit: 'µG/DL',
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
