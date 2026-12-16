class TribeMatch {
  final String archetypeKey;
  final String tribeId;
  final String tribeName;
  final double matchPercentage;
  final int matchRank;
  final bool recommended;

  const TribeMatch({
    required this.archetypeKey,
    required this.tribeId,
    required this.tribeName,
    required this.matchPercentage,
    required this.matchRank,
    required this.recommended,
  });

  factory TribeMatch.fromJson(Map<String, dynamic> json) {
    return TribeMatch(
      archetypeKey: json['archetype_key']?.toString() ?? '',
      tribeId: json['tribe_id']?.toString() ?? '',
      tribeName: json['tribe_name']?.toString() ?? '',
      matchPercentage: (json['match_percentage'] as num?)?.toDouble() ?? 0.0,
      matchRank: (json['match_rank'] as num?)?.toInt() ?? 0,
      recommended: json['recommended'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
    'archetype_key': archetypeKey,
    'tribe_id': tribeId,
    'tribe_name': tribeName,
    'match_percentage': matchPercentage,
    'match_rank': matchRank,
    'recommended': recommended,
  };

  String get svgAsset {
    switch (archetypeKey) {
      case 'metabolic_rebuilder':
        return 'assets/images/MetabolicRebuilder_group_icon.svg';
      case 'super_movers':
        return 'assets/images/supermovers_group_icons.svg';
      case 'yoga_harmonizer':
        return 'assets/images/yogaharmonizer_group_icon.svg';
      case 'recomp_rebel':
        return 'assets/images/balance_group_icon.svg';
      case 'mystic_hybrids':
        return 'assets/images/running_group_icon.svg';
      default:
        return 'assets/images/MetabolicRebuilder_group_icon.svg';
    }
  }

  String get defaultSubtitle {
    switch (archetypeKey) {
      case 'metabolic_rebuilder':
        return 'Connect with like minded people';
      case 'super_movers':
        return 'Connect with active movers';
      case 'yoga_harmonizer':
        return 'Connect with mindful practitioners';
      case 'recomp_rebel':
        return 'Transform body & strength';
      case 'mystic_hybrids':
        return 'Holistic performance & endurance';
      default:
        return 'Connect with like minded people';
    }
  }
}
