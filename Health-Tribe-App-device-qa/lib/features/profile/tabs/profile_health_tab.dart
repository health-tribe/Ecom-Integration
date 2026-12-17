import 'package:flutter/material.dart';
import 'package:health_tribe_app/features/profile/widgets/profile_score_card.dart';

class ProfileHealthTab extends StatelessWidget {
  final String mindScoreValue;

  const ProfileHealthTab({
    super.key,
    required this.mindScoreValue,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: ProfileScoreCard(
                  title: 'Mind Score',
                  value: mindScoreValue,
                  accentColor: const Color(0xFFA65300),
                  assetPath: 'assets/images/mindscore.svg',
                ),
              ),
              const SizedBox(width: 16),
              const Expanded(
                child: ProfileScoreCard(
                  title: 'Health Score',
                  value: '---',
                  accentColor: Color(0xFF0A6F39),
                  assetPath: 'assets/images/healthscore.svg',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
