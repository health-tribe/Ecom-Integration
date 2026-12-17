import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/theme/app_theme.dart';

class VitalsChartWidget extends StatelessWidget {
  final List<dynamic> vitals;
  final String metricType;

  const VitalsChartWidget({
    super.key,
    required this.vitals,
    required this.metricType,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (vitals.isEmpty) {
      return Container(
        height: 180,
        decoration: BoxDecoration(
          color: isDark ? AppColors.darkSurfaceElevated : Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isDark ? AppColors.darkBorder : AppColors.border,
            width: 0.5,
          ),
        ),
        child: const Center(child: Text('No data yet. Start logging!')),
      );
    }

    // Simple bar-style visualization
    final values = vitals.take(14).toList().reversed.toList();
    final maxVal = values
        .map((v) => (v['value'] as num).toDouble())
        .reduce((a, b) => a > b ? a : b);

    return Container(
      height: 200,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceElevated : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDark ? AppColors.darkBorder : AppColors.border,
          width: 0.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${values.last['value']} ${values.last['unit'] ?? ''}',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  color: AppColors.primary,
                ),
              ),
              Text(
                'Latest',
                style: TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: values.map((v) {
                final val = (v['value'] as num).toDouble();
                final height = maxVal > 0 ? (val / maxVal) : 0.5;
                return Expanded(
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 2),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [AppColors.primary, AppColors.primaryLight],
                      ),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    height: height * 100,
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }
}
