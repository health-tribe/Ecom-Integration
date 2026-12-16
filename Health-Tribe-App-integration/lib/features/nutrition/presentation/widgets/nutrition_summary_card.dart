import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:health_tribe_app/core/theme/app_text_styles.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';

class NutritionSummaryCard extends StatefulWidget {
  final NutritionSummary? summary;
  final bool isLoading;
  final VoidCallback? onTap;
  final VoidCallback? onCaloriesTap;
  final bool expandable;

  const NutritionSummaryCard({
    super.key,
    required this.summary,
    required this.isLoading,
    this.onTap,
    this.onCaloriesTap,
    this.expandable = true,
  });

  @override
  State<NutritionSummaryCard> createState() => _NutritionSummaryCardState();
}

class _NutritionSummaryCardState extends State<NutritionSummaryCard> {
  bool _isExpanded = false;

  @override
  Widget build(BuildContext context) {
    final consumedCalories = widget.summary?.totalCalories ?? 0;
    final calorieGoal = widget.summary?.goals.dailyCalories;
    final remainingCalories = calorieGoal != null
        ? calorieGoal - consumedCalories
        : null;
    final progressValue = calorieGoal != null && calorieGoal > 0
        ? (consumedCalories / calorieGoal).clamp(0.0, 1.0).toDouble()
        : 0.0;
    final consumedLabel = widget.isLoading
        ? '---'
        : _formatCalories(consumedCalories);
    final goalLabel = widget.isLoading
        ? '---'
        : _formatGoalCalories(calorieGoal);
    final remainingLabel = widget.isLoading
        ? '---'
        : _formatRemainingCalories(remainingCalories);

    final nutrientTiles = [
      _NutritionMetricTile(
        label: 'Protein',
        value: _formatGrams(widget.summary?.totalProtein),
        labelColor: const Color(0xFFFE7900),
      ),
      _NutritionMetricTile(
        label: 'Carbs',
        value: _formatGrams(widget.summary?.totalCarbs),
        labelColor: const Color(0xFF23B177),
      ),
      _NutritionMetricTile(
        label: 'Fat',
        value: _formatGrams(widget.summary?.totalFat),
        labelColor: const Color(0xFF9B5DE5),
      ),
      _NutritionMetricTile(
        label: 'Fiber',
        value: _formatGrams(widget.summary?.totalFiber),
        labelColor: const Color(0xFF2C79F9),
      ),
    ];

    return InkWell(
      onTap: () {
        if (widget.expandable) {
          setState(() {
            _isExpanded = !_isExpanded;
          });
        }
        if (widget.onTap != null) {
          widget.onTap!();
        }
      },
      borderRadius: BorderRadius.circular(24),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeInOut,
        height: _isExpanded ? 378 : 194,
        decoration: BoxDecoration(
          color: const Color(0xFFF5F5F5),
          borderRadius: BorderRadius.circular(24),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final showIllustration = !_isExpanded;
              final bottomPadding = showIllustration ? 76.0 : 0.0;

              return Stack(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: GestureDetector(
                                onTap: widget.onCaloriesTap,
                                behavior: HitTestBehavior.opaque,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Calories',
                                      style: AppTextStyles.caption1.copyWith(
                                        color: const Color(0xFF111111),
                                        fontWeight: FontWeight.w700,
                                        fontSize: 12,
                                        letterSpacing: 0,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.end,
                                      children: [
                                        Flexible(
                                          child: Text(
                                            consumedLabel,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: AppTextStyles.title28
                                                .copyWith(
                                                  color: const Color(
                                                    0xFF111111,
                                                  ),
                                                  fontWeight: FontWeight.w800,
                                                  fontSize: 42,
                                                  letterSpacing: 0,
                                                  height: 0.92,
                                                ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            bottom: 5,
                                          ),
                                          child: Text(
                                            '/ $goalLabel kcal',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: AppTextStyles.caption1
                                                .copyWith(
                                                  color: const Color(
                                                    0xFF6D6D6D,
                                                  ),
                                                  fontWeight: FontWeight.w600,
                                                  fontSize: 12,
                                                  letterSpacing: 0,
                                                ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 96),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    'Remaining',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyles.caption1.copyWith(
                                      color: const Color(0xFF777777),
                                      fontWeight: FontWeight.w600,
                                      fontSize: 12,
                                      letterSpacing: 0,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    remainingLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyles.size18.copyWith(
                                      color: const Color(0xFF777777),
                                      fontWeight: FontWeight.w800,
                                      fontSize: 25,
                                      height: 1.0,
                                      letterSpacing: 0,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 13),
                        Padding(
                          padding: EdgeInsets.only(
                            right: showIllustration ? 42 : 0,
                          ),
                          child: _NutritionProgressBar(value: progressValue),
                        ),
                        if (!_isExpanded) ...[
                          const SizedBox(height: 28),
                          Padding(
                            padding: EdgeInsets.only(right: bottomPadding),
                            child: Row(
                              children: [
                                Expanded(child: nutrientTiles[0]),
                                const SizedBox(width: 5),
                                Expanded(child: nutrientTiles[1]),
                                const SizedBox(width: 5),
                                Expanded(child: nutrientTiles[2]),
                                const SizedBox(width: 5),
                                Expanded(child: nutrientTiles[3]),
                              ],
                            ),
                          ),
                        ] else ...[
                          const SizedBox(height: 14),
                          Expanded(
                            child: SingleChildScrollView(
                              physics: const NeverScrollableScrollPhysics(),
                              child: Column(
                                children: [
                                  _buildMacroProgressRow(
                                    'Protein',
                                    widget.summary?.totalProtein ?? 0,
                                    widget.summary?.goals.dailyProtein ?? 0,
                                    const Color(0xFFFE7900),
                                  ),
                                  const SizedBox(height: 12),
                                  _buildMacroProgressRow(
                                    'Carbohydrates',
                                    widget.summary?.totalCarbs ?? 0,
                                    widget.summary?.goals.dailyCarbs ?? 0,
                                    const Color(0xFF23B177),
                                  ),
                                  const SizedBox(height: 12),
                                  _buildMacroProgressRow(
                                    'Fats',
                                    widget.summary?.totalFat ?? 0,
                                    widget.summary?.goals.dailyFat ?? 0,
                                    const Color(0xFF9B5DE5),
                                  ),
                                  const SizedBox(height: 12),
                                  _buildMacroProgressRow(
                                    'Fiber',
                                    widget.summary?.totalFiber ?? 0,
                                    widget.summary?.goals.dailyFiber ?? 0,
                                    const Color(0xFF2C79F9),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (showIllustration)
                    Positioned(
                      right: -10,
                      bottom: 0,
                      child: IgnorePointer(
                        child: SvgPicture.asset(
                          'assets/images/klik_figure_226.svg',
                          width: 76,
                          height: 100,
                          fit: BoxFit.contain,
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildMacroProgressRow(
    String label,
    double consumed,
    double goal,
    Color color,
  ) {
    final progress = goal > 0
        ? (consumed / goal).clamp(0.0, 1.0).toDouble()
        : 0.0;
    final consumedText = _formatGrams(consumed);
    final goalText = _formatGrams(goal);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: AppTextStyles.caption1.copyWith(
            color: color,
            fontWeight: FontWeight.w700,
            fontSize: 13,
            height: 1.0,
            letterSpacing: 0,
          ),
        ),
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              consumedText,
              style: AppTextStyles.subtitle2.copyWith(
                color: const Color(0xFF1E1E1E),
                fontWeight: FontWeight.w700,
                fontSize: 14,
                height: 1.0,
                letterSpacing: 0,
              ),
            ),
            Text(
              goalText.endsWith('g') ? goalText : '${goalText}g',
              style: AppTextStyles.subtitle2.copyWith(
                color: const Color(0xFF8C8472),
                fontWeight: FontWeight.w600,
                fontSize: 13,
                height: 1.0,
                letterSpacing: 0,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 8,
            backgroundColor: const Color(0xFFE5E7EB),
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ],
    );
  }
}

String _formatCalories(double value) => value.round().toString();

String _formatGoalCalories(double? value) {
  if (value == null) return '---';
  return value.round().toString();
}

String _formatRemainingCalories(double? value) {
  if (value == null) return '---';
  final normalized = value < 0 ? 0 : value;
  return normalized.round().toString();
}

String _formatGrams(double? value) {
  if (value == null) return '0g';
  final normalized = value % 1 == 0
      ? value.toInt().toString()
      : value.toStringAsFixed(1);
  return '${normalized}g';
}

class _NutritionProgressBar extends StatelessWidget {
  final double value;

  const _NutritionProgressBar({required this.value});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: SizedBox(
        height: 10,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Color(0xFFDCDCDC)),
            FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: value,
              child: const ColoredBox(color: Color(0xFF22D66B)),
            ),
          ],
        ),
      ),
    );
  }
}

class _NutritionMetricTile extends StatelessWidget {
  final String label;
  final String value;
  final Color labelColor;

  const _NutritionMetricTile({
    required this.label,
    required this.value,
    required this.labelColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFEFEFEF)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: AppTextStyles.caption1.copyWith(
              color: labelColor,
              fontWeight: FontWeight.w700,
              fontSize: 9,
              height: 1.0,
              letterSpacing: 0,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: AppTextStyles.subtitle2.copyWith(
              color: const Color(0xFF1E1E1E),
              fontWeight: FontWeight.w800,
              fontSize: 12,
              height: 1.0,
              letterSpacing: 0,
            ),
          ),
        ],
      ),
    );
  }
}
