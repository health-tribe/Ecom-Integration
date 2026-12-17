import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/constants/asset_codes.dart';
import 'package:health_tribe_app/features/wellness/reset/emotionscreen/trigger_thought_picker_page.dart';

class FrustrationPage extends StatelessWidget {
  const FrustrationPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const TriggerThoughtPickerPage(
      title: 'Frustration',
      l0Slug: 'workspace',
      signalSlug: 'frustration',
      signalNameFallback: 'Frustration',
      assetCodes: AssetCodes.workspaceFrustration,
      accentColor: Color(0xFFE895BF),
    );
  }
}
