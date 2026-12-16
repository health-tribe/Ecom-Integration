import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/constants/asset_codes.dart';
import 'package:health_tribe_app/features/wellness/reset/emotionscreen/trigger_thought_picker_page.dart';

class RelationshipPage extends StatelessWidget {
  const RelationshipPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const TriggerThoughtPickerPage(
      title: 'Relationship',
      l0Slug: 'relationships',
      signalSlug: 'frustration',
      signalNameFallback: 'Frustration',
      assetCodes: AssetCodes.relationship,
      accentColor: Color(0xFFFF3347),
      backgroundColor: Color(0xFFF2DFE4),
    );
  }
}
