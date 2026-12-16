import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/theme/app_theme.dart';

class PricingSectionWidget extends StatelessWidget {
  final List pricing;
  final Map<String, dynamic> program;
  final double gstPercent;

  const PricingSectionWidget({
    super.key,
    required this.pricing,
    required this.program,
    required this.gstPercent,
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
            'Choose Your Plan',
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: 16),
          ...pricing.map((tier) {
            final isPopular = tier['is_popular'] == true;
            final price = (tier['price'] as num).toDouble();
            final gst = price * gstPercent / 100;
            final total = price + gst;

            return Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: isPopular
                    ? AppColors.primary.withOpacity(isDark ? 0.2 : 0.05)
                    : (isDark ? AppColors.darkSurfaceElevated : Colors.white),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: isPopular
                      ? AppColors.primary
                      : (isDark ? AppColors.darkBorder : AppColors.border),
                  width: isPopular ? 2 : 0.5,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          tier['label'] ?? '',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      if (isPopular)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.primary,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Text(
                            'Popular',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${tier['duration_months']} month${(tier['duration_months'] as num) > 1 ? 's' : ''}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '₹${price.toInt()}',
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                          color: AppColors.primary,
                        ),
                      ),
                      if (gstPercent > 0)
                        Text(
                          ' + ${gstPercent.toInt()}% GST',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textMuted,
                          ),
                        ),
                    ],
                  ),
                  if (gstPercent > 0) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Total: ₹${total.toInt()}',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
            );
          }),
        ],
      ),
    );
  }
}
