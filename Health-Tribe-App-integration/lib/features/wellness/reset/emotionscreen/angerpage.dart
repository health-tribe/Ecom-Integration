import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/constants/asset_codes.dart';
import 'package:health_tribe_app/features/wellness/reset/emotionscreen/trigger_thought_picker_page.dart';

class AngerPage extends StatelessWidget {
  const AngerPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const TriggerThoughtPickerPage(
      title: 'Anger',
      l0Slug: 'workspace',
      signalSlug: 'anger',
      signalNameFallback: 'Anger',
      assetCodes: AssetCodes.workspaceAnger,
      accentColor: Color(0xFFFB3748),
    );
  }
}
