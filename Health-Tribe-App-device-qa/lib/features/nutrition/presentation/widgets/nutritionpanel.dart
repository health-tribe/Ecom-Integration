import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/search_meals_page.dart';
import 'package:health_tribe_app/features/nutrition/presentation/widgets/nutrition_summary_card.dart';

class NutritionPanel extends StatelessWidget {
  final NutritionSummary? summary;
  final bool isLoading;

  const NutritionPanel({
    super.key,
    required this.summary,
    required this.isLoading,
  });

  @override
  Widget build(BuildContext context) {
    return NutritionSummaryCard(
      summary: summary,
      isLoading: isLoading,
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const SearchMealsPage(),
          ),
        );
      },
    );
  }
}
