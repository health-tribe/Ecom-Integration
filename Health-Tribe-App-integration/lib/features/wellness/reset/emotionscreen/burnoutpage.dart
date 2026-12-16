import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/constants/asset_codes.dart';
import 'package:health_tribe_app/features/wellness/reset/emotionscreen/trigger_thought_picker_page.dart';

class BurnoutPage extends StatelessWidget {
  const BurnoutPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const TriggerThoughtPickerPage(
      title: 'Burnout',
      l0Slug: 'workspace',
      signalSlug: 'burnout',
      signalNameFallback: 'Burnout',
      assetCodes: AssetCodes.workspaceBurnout,
      accentColor: Color(0xFFFF8100),
    );
  }
}
