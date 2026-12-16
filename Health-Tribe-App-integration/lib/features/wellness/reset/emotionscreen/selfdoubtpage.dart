import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/constants/asset_codes.dart';
import 'package:health_tribe_app/features/wellness/reset/emotionscreen/trigger_thought_picker_page.dart';

class SelfDoubtPage extends StatelessWidget {
  const SelfDoubtPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const TriggerThoughtPickerPage(
      title: 'Self-doubt',
      l0Slug: 'workspace',
      signalSlug: 'doubt',
      signalNameFallback: 'Self Doubt',
      assetCodes: AssetCodes.workspaceSelfDoubt,
      accentColor: Color(0xFF7B4DFF),
    );
  }
}
