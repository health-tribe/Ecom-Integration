import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

class MetricItem {
  final String label;
  final String value;

  const MetricItem({
    required this.label,
    required this.value,
  });
}

/// Reusable metric summary row for challenge templates, results, and summary screens.
class MetricSummaryRow extends StatelessWidget {
  final List<MetricItem> metrics;
  final Color labelColor;
  final Color valueColor;
  final Color dividerColor;

  const MetricSummaryRow({
    super.key,
    required this.metrics,
    this.labelColor = const Color(0xFFA3A3A3),
    this.valueColor = const Color(0xFF1E293B),
    this.dividerColor = const Color(0xFFDADADA),
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: List.generate(metrics.length, (index) {
        final metric = metrics[index];
        final isLast = index == metrics.length - 1;

        return Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              border: Border(
                right: BorderSide(
                  color: isLast ? Colors.transparent : dividerColor,
                  width: 1,
                ),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  metric.label,
                  style: GoogleFonts.dmSans(
                    color: labelColor,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  metric.value,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.dmSans(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: valueColor,
                  ),
                ),
              ],
            ),
          ),
        );
      }),
    );
  }
}
