import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/core/theme/app_text_styles.dart';

class SectionLabel extends StatelessWidget {
  final String title;

  const SectionLabel({required this.title});

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: AppTextStyles.size24.copyWith(
        color: AppColors.pblack500,
        fontWeight: FontWeight.w700,
        fontSize: 30,
      ),
    );
  }
}
