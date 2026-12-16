import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/constants/asset_codes.dart';
import 'package:health_tribe_app/features/wellness/reset/emotionscreen/trigger_thought_picker_page.dart';

class ShamePage extends StatelessWidget {
  const ShamePage({super.key});

  @override
  Widget build(BuildContext context) {
    return const TriggerThoughtPickerPage(
      title: 'Shame',
      l0Slug: 'workspace',
      signalSlug: 'shame',
      signalNameFallback: 'Shame',
      assetCodes: AssetCodes.workspaceShame,
      accentColor: Color(0xFFFB3748),
    );
  }
}
