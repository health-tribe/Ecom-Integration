import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/theme/app_theme.dart';

class PhaseTimelineWidget extends StatelessWidget {
  final List phases;
  final List milestones;
  final bool isEnrolled;

  const PhaseTimelineWidget({
    super.key,
    required this.phases,
    required this.milestones,
    required this.isEnrolled,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Program Journey',
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: 16),
          ...phases.asMap().entries.map((entry) {
            final phase = entry.value;
            final idx = entry.key;
            final phaseMilestones = milestones
                .where((m) => m['phase_id'] == phase['id'])
                .toList();
            final isLast = idx == phases.length - 1;

            return IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Timeline dot + line
                  SizedBox(
                    width: 32,
                    child: Column(
                      children: [
                        Container(
                          width: 14,
                          height: 14,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: AppColors.primaryLight,
                            border: Border.all(
                              color: AppColors.primary,
                              width: 2,
                            ),
                          ),
                        ),
                        if (!isLast)
                          Expanded(
                            child: Container(
                              width: 2,
                              color: AppColors.primaryLight.withOpacity(0.3),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 20),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: isDark
                            ? AppColors.darkSurfaceElevated
                            : Colors.white,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: isDark
                              ? AppColors.darkBorder
                              : AppColors.border,
                          width: 0.5,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Week badge
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.primary.withOpacity(0.1),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              'Week ${phase['week_number']}${phase['week_end'] != phase['week_number'] ? '–${phase['week_end']}' : ''}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppColors.primary,
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            phase['title'] ?? '',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          if (phase['description'] != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              phase['description'],
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                          if (phaseMilestones.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            ...phaseMilestones.map(
                              (m) => Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Row(
                                  children: [
                                    Icon(
                                      m['session_type'] == '1-on-1'
                                          ? Icons.person_outline
                                          : Icons.groups_outlined,
                                      size: 16,
                                      color: AppColors.textMuted,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        m['title'] ?? '',
                                        style: const TextStyle(fontSize: 13),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }
}
