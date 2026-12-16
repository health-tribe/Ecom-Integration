import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/constants/asset_codes.dart';
import 'package:health_tribe_app/features/wellness/reset/emotionscreen/trigger_thought_picker_page.dart';

class AnxietyPage extends StatelessWidget {
  const AnxietyPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const TriggerThoughtPickerPage(
      title: 'Anxiety',
      l0Slug: 'workspace',
      signalSlug: 'anxiety',
      signalNameFallback: 'Anxiety',
      assetCodes: AssetCodes.workspaceAnxiety,
      accentColor: Color(0xFF1565F6),
    );
  }
}
