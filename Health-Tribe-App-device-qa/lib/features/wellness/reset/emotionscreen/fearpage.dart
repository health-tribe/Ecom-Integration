import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/constants/asset_codes.dart';
import 'package:health_tribe_app/features/wellness/reset/emotionscreen/trigger_thought_picker_page.dart';

class FearPage extends StatelessWidget {
  const FearPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const TriggerThoughtPickerPage(
      title: 'Fear',
      l0Slug: 'workspace',
      signalSlug: 'fear',
      signalNameFallback: 'Fear',
      assetCodes: AssetCodes.workspaceFear,
      accentColor: Color(0xFF333333),
    );
  }
}
