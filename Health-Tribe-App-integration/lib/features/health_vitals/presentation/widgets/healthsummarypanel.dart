import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/core/theme/app_text_styles.dart';
import 'package:health_tribe_app/core/services/health_provider.dart';
import 'package:health_tribe_app/features/health_vitals/presentation/screens/health_dashboard_screen.dart';

class HealthSummaryPanel extends StatelessWidget {
  final HealthProvider health;
  final bool isLoading;

  const HealthSummaryPanel({required this.health, required this.isLoading});

  @override
  Widget build(BuildContext context) {
    final metrics = [
      _HomeMetricData(
        label: 'Weight',
        value: _formatVital(health.getLatestVital('weight')),
        icon: Icons.monitor_weight_outlined,
        accent: const Color(0xFF94B8FF),
      ),
      _HomeMetricData(
        label: 'BPM',
        value: _formatVital(health.getLatestVital('heart_rate')),
        icon: Icons.favorite_border,
        accent: const Color(0xFFF5A7B4),
      ),
      _HomeMetricData(
        label: 'Blood Sugar',
        value: _formatVital(health.getLatestVital('blood_sugar')),
        icon: Icons.water_drop_outlined,
        accent: const Color(0xFFD7B3FF),
      ),
    ];

    final insightTitle = isLoading
        ? 'Refreshing insights'
        : health.insights.isEmpty
        ? 'No insights'
        : '${health.insights.length} insight${health.insights.length == 1 ? '' : 's'} available';
    final insightSubtitle = isLoading
        ? 'Fetching the latest data.'
        : health.insights.isEmpty
        ? 'No medical highlights yet'
        : 'Tap to open your full health dashboard';

    return InkWell(
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const HealthDashboardScreen()),
        );
      },
      borderRadius: BorderRadius.circular(24),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFFE7F6EF),
          borderRadius: BorderRadius.circular(24),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Health Summary',
              style: AppTextStyles.size20.copyWith(
                color: const Color(0xFF5AB889),
                fontWeight: FontWeight.w700,
                fontSize: 26,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              _healthUpdatedText(health, isLoading: isLoading),
              style: AppTextStyles.caption1.copyWith(
                color: AppColors.neutral600,
                fontWeight: FontWeight.w500,
                fontSize: 15,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: metrics
                  .map(
                    (metric) =>
                        Expanded(child: _HealthMetricTile(metric: metric)),
                  )
                  .toList(),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F6FF),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.note_alt_outlined,
                      size: 16,
                      color: Color(0xFF80A2E8),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          insightTitle,
                          style: AppTextStyles.size12.copyWith(
                            color: AppColors.pblack500,
                            fontWeight: FontWeight.w700,
                            fontSize: 15.5,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          insightSubtitle,
                          style: AppTextStyles.caption1.copyWith(
                            color: AppColors.neutral600,
                            fontSize: 15,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  const ArrowChip(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HomeMetricData {
  final String label;
  final String value;
  final IconData icon;
  final Color accent;

  const _HomeMetricData({
    required this.label,
    required this.value,
    required this.icon,
    required this.accent,
  });
}

class _HealthMetricTile extends StatelessWidget {
  final _HomeMetricData metric;

  const _HealthMetricTile({required this.metric});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 4),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: metric.accent.withOpacity(0.16),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(metric.icon, size: 17, color: metric.accent),
          ),
          const SizedBox(height: 8),
          Text(
            metric.value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.size12.copyWith(
              color: AppColors.pblack500,
              fontWeight: FontWeight.w700,
              fontSize: 15.5,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            metric.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.caption1.copyWith(
              color: AppColors.neutral600,
              fontWeight: FontWeight.w500,
              fontSize: 15,
            ),
          ),
        ],
      ),
    );
  }
}

String _formatVital(Map<String, dynamic>? vital) {
  if (vital == null) return '--';

  final rawValue =
      vital['value'] ??
      vital['metric_value'] ??
      vital['reading'] ??
      vital['avg'];
  final unit = vital['unit']?.toString().trim() ?? '';
  if (rawValue == null) return '--';

  final numericValue = rawValue is num
      ? rawValue
      : num.tryParse(rawValue.toString());
  final valueText = numericValue == null
      ? rawValue.toString()
      : numericValue % 1 == 0
      ? numericValue.toInt().toString()
      : numericValue.toStringAsFixed(1);

  return unit.isEmpty ? valueText : '$valueText $unit';
}

class ArrowChip extends StatelessWidget {
  const ArrowChip();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(
        color: const Color(0xFFF6F7FB),
        borderRadius: BorderRadius.circular(15),
      ),
      child: const Icon(
        Icons.chevron_right_rounded,
        size: 18,
        color: Color(0xFF86A3DA),
      ),
    );
  }
}

String _healthUpdatedText(HealthProvider health, {required bool isLoading}) {
  if (isLoading && health.vitals.isEmpty) {
    return 'Fetching the latest health data';
  }

  final latest = health.vitals.isNotEmpty ? health.vitals.first : null;
  if (latest is! Map) return 'Fetch to get data';

  final timestamp =
      latest['recorded_at'] ??
      latest['created_at'] ??
      latest['updated_at'] ??
      latest['logged_at'];
  final parsed = DateTime.tryParse(timestamp?.toString() ?? '');
  if (parsed == null) return 'Fetch to get data';

  return 'Last updated ${_formatShortDateTime(parsed)}';
}

String _formatShortDateTime(DateTime value) {
  const months = [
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

  final local = value.toLocal();
  final hour = local.hour == 0
      ? 12
      : local.hour > 12
      ? local.hour - 12
      : local.hour;
  final suffix = local.hour >= 12 ? 'PM' : 'AM';
  final minute = local.minute.toString().padLeft(2, '0');

  return '${local.day} ${months[local.month - 1]}, $hour:$minute $suffix';
}
