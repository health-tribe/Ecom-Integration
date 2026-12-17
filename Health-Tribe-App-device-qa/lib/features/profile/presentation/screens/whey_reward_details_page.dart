import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

/// Shared data model for the 7-day challenge whey gift pack reward.
@immutable
class ClubWheyReward {
  const ClubWheyReward({
    this.title = 'Whey gift pack',
    this.mealsPerDay = 2,
    this.days = 7,
    this.finisherLimit = 500,
    this.proteinGrams = 30,
    this.image,
  });

  final String title;
  final int mealsPerDay;
  final int days;
  final int finisherLimit;
  final int proteinGrams;
  final ImageProvider? image;
}

/// Reward details screen pushed from `HealthTribeClubPage`'s `View reward` CTA.
class WheyRewardDetailsPage extends StatelessWidget {
  const WheyRewardDetailsPage({super.key, required this.reward});

  final ClubWheyReward reward;

  @override
  Widget build(BuildContext context) {
    return ClubScreen(
      title: 'Reward details',
      horizontalPadding: 20,
      footer: ClubPrimaryButton(
        label: 'Back to membership',
        onPressed: () => Navigator.of(context).maybePop(),
      ),
      children: [
        _RewardArtwork(reward: reward),
        const SizedBox(height: 24),
        Text(
          reward.title,
          style: const TextStyle(
            fontSize: 28,
            height: 1.15,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'A free whey trial pack for the first ${reward.finisherLimit} challenge finishers.',
          style: const TextStyle(fontSize: 14.5, height: 1.55),
        ),
        const SizedBox(height: 23),
        const Text(
          'How to earn this reward',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 16),
        DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(19),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF353740), Color(0xFF1B1D24), Color(0xFF101115)],
              stops: [0, 0.47, 1],
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              children: [
                _RewardStep(
                  number: '01',
                  title: 'Log at least ${reward.mealsPerDay} meals',
                  subtitle: 'Each day of the challenge',
                ),
                const Divider(
                  height: 1,
                  thickness: 0.75,
                  color: Color(0xFF62646B),
                ),
                _RewardStep(
                  number: '02',
                  title: 'Keep it going for ${reward.days} days',
                  subtitle: 'Complete all ${reward.days} challenge days',
                ),
                const Divider(
                  height: 1,
                  thickness: 0.75,
                  color: Color(0xFF62646B),
                ),
                _RewardStep(
                  number: '03',
                  title: 'Be among the first ${reward.finisherLimit}',
                  subtitle:
                      'Free whey for the first ${reward.finisherLimit} finishers',
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _RewardArtwork extends StatelessWidget {
  const _RewardArtwork({required this.reward});

  final ClubWheyReward reward;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFF9294A3), width: 0.9),
        gradient: const LinearGradient(
          begin: Alignment(-1, -0.55),
          end: Alignment(1, 0.45),
          colors: [
            Color(0xFF202124),
            Color(0xFF62687B),
            Color(0xFF979DB5),
            Color(0xFFE8EBF5),
          ],
          stops: [0, 0.43, 0.70, 1],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 21),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF2C303A), Color(0xFF111215)],
                ),
                borderRadius: BorderRadius.circular(30),
              ),
              child: const Text(
                'CHALLENGE REWARD',
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.15,
                ),
              ),
            ),
            const SizedBox(height: 15),
            Image(
              image: reward.image ?? MemoryImage(_pouchBytes),
              width: 118,
              height: 159,
              fit: BoxFit.contain,
              semanticLabel: 'Silver whey trial pouch',
              errorBuilder: (context, error, stackTrace) => const SizedBox(
                width: 118,
                height: 159,
                child: Icon(Icons.inventory_2_outlined, size: 48),
              ),
            ),
            const SizedBox(height: 15),
            Text(
              'One serving · ${reward.proteinGrams} gram protein',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }
}

class _RewardStep extends StatelessWidget {
  const _RewardStep({
    required this.number,
    required this.title,
    required this.subtitle,
  });

  final String number;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          SizedBox(
            width: 34,
            child: Text(
              number,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFFF1F1F3),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Shared dark page chrome for membership and its pushed reward route.
class ClubScreen extends StatelessWidget {
  const ClubScreen({
    super.key,
    required this.title,
    required this.horizontalPadding,
    required this.children,
    required this.footer,
    this.topGap = 24,
    this.bottomGap = 18,
    this.translucentBack = false,
  });

  final String title;
  final double horizontalPadding;
  final List<Widget> children;
  final Widget footer;
  final double topGap;
  final double bottomGap;
  final bool translucentBack;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF090A0D),
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0xFF34363D),
              Color(0xFF1B1D23),
              Color(0xFF111216),
              Color(0xFF191B20),
              Color(0xFF090A0D),
            ],
            stops: [0, 0.20, 0.48, 0.74, 1],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 500),
              child: DefaultTextStyle(
                style: Theme.of(context).textTheme.bodyMedium!.copyWith(
                  color: const Color(0xFFFAFAFC),
                  height: 1.35,
                ),
                child: Column(
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        horizontalPadding,
                        12,
                        horizontalPadding,
                        0,
                      ),
                      child: Row(
                        children: [
                          Semantics(
                            button: true,
                            label: 'Back',
                            child: Material(
                              color: translucentBack
                                  ? const Color(0xFF40434A)
                                  : const Color(0xFF1B1D23),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                                side: translucentBack
                                    ? const BorderSide(
                                        color: Color(0xFF62656B),
                                      )
                                    : BorderSide.none,
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: () => Navigator.of(context).maybePop(),
                                child: const SizedBox(
                                  width: 44,
                                  height: 44,
                                  child: Icon(
                                    Icons.chevron_left,
                                    color: Colors.white,
                                    size: 23,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              title,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: EdgeInsets.fromLTRB(
                          horizontalPadding,
                          topGap,
                          horizontalPadding,
                          16,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: children,
                        ),
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        horizontalPadding,
                        8,
                        horizontalPadding,
                        bottomGap,
                      ),
                      child: SizedBox(width: double.infinity, child: footer),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Primary CTA button used in `ClubScreen` footers and reward cards.
class ClubPrimaryButton extends StatelessWidget {
  const ClubPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.metallic = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool metallic;

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(15));
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: radius,
        gradient: metallic
            ? const LinearGradient(
                begin: Alignment(-1, -0.7),
                end: Alignment(1, 0.78),
                colors: [
                  Color(0xFFA9ABAB),
                  Color(0xFFFDFDFD),
                  Color(0xFFCFD0D0),
                  Colors.white,
                ],
                stops: [0, 0.42, 0.66, 1],
              )
            : null,
      ),
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          foregroundColor: const Color(0xFF121317),
          disabledForegroundColor: const Color(0xFF606267),
          minimumSize: const Size(0, 50),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          shape: const RoundedRectangleBorder(borderRadius: radius),
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
        ),
        child: Text(label, textAlign: TextAlign.center),
      ),
    );
  }
}

// Cropped pouch artwork from the supplied reward design.
final Uint8List _pouchBytes = base64Decode(
  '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'
);
