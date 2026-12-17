import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Coin variant for [RewardCoinImage].
enum RewardCoinVariant { gold, silver }

/// Renders the Gold or Silver Coin SVG illustration from bundled assets.
class RewardCoinImage extends StatelessWidget {
  final double width;
  final double height;
  final BoxFit fit;
  final RewardCoinVariant variant;

  const RewardCoinImage({
    super.key,
    this.width = 80,
    this.height = 80,
    this.fit = BoxFit.contain,
    this.variant = RewardCoinVariant.gold,
  });

  const RewardCoinImage.gold({
    super.key,
    this.width = 80,
    this.height = 80,
    this.fit = BoxFit.contain,
  }) : variant = RewardCoinVariant.gold;

  const RewardCoinImage.silver({
    super.key,
    this.width = 80,
    this.height = 80,
    this.fit = BoxFit.contain,
  }) : variant = RewardCoinVariant.silver;

  String get _assetPath => switch (variant) {
    RewardCoinVariant.gold => 'assets/images/Gold_coin.svg',
    RewardCoinVariant.silver => 'assets/images/silver_coin.svg',
  };

  @override
  Widget build(BuildContext context) {
    return SvgPicture.asset(
      _assetPath,
      width: width,
      height: height,
      fit: fit,
    );
  }
}
