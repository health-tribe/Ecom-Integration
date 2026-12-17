import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'run_challenge_ui.dart';
import 'run_route_preview.dart';

const _r01Green = Color(0xFF0EAC57);
const _r01HeroYellow = Color(0xFFFFFBDE);

/// R01 Hero section matching Figma `11808:2533`.
/// [joinedCount] is nullable so live production UI never fabricates social proof.
class RunOverviewHero extends StatelessWidget {
  const RunOverviewHero({
    super.key,
    required this.title,
    required this.description,
    required this.durationLabel,
    required this.goalLabel,
    this.joinedCount,
  });

  final String title;
  final String description;
  final String durationLabel;
  final String goalLabel;
  final int? joinedCount;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          color: _r01HeroYellow,
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                flex: 5,
                child: SizedBox(
                  height: 152,
                  child: SvgPicture.asset(
                    runKettlebellSvg,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                flex: 6,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: runInk,
                        fontSize: 26,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      description,
                      style: const TextStyle(color: runInk, fontSize: 13),
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _HeroPill(durationLabel),
                        _HeroPill(goalLabel),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (joinedCount != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
            child: Row(
              children: [
                SizedBox(
                  width: 52,
                  height: 24,
                  child: Stack(
                    children: [
                      for (var i = 0; i < 3; i++)
                        Positioned(
                          left: i * 13.0,
                          child: Container(
                            width: 22,
                            height: 22,
                            decoration: BoxDecoration(
                              color: [
                                const Color(0xFFD9DEE2),
                                const Color(0xFFC7CFD6),
                                const Color(0xFFB5BFC8),
                              ][i],
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: Colors.white,
                                width: 1.5,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '$joinedCount Joined',
                  style: const TextStyle(
                    color: runInk,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _HeroPill extends StatelessWidget {
  const _HeroPill(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
    decoration: BoxDecoration(
      color: _r01Green,
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(
      label,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 12,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

/// Design/API model for sponsored product offer on R01.
/// Use [RunProductOfferFixture.figmaPreview] ONLY in isolated preview/tests.
class RunProductOfferData {
  const RunProductOfferData({
    required this.challengeTitle,
    required this.productName,
    required this.quantityLabel,
    required this.cashbackBadge,
    required this.sellingPrice,
    required this.mrpPrice,
    required this.goldCoinInfo,
    required this.howToEarnSteps,
    required this.challengeCashback,
    required this.selfieBonus,
    required this.maxCashback,
    required this.rewardsSummary,
    this.rewardsEnabled = false,
  });

  final String challengeTitle;
  final String productName;
  final String quantityLabel;
  final String cashbackBadge;
  final String sellingPrice;
  final String mrpPrice;
  final String goldCoinInfo;
  final List<String> howToEarnSteps;
  final String challengeCashback;
  final String selfieBonus;
  final String maxCashback;
  final String rewardsSummary;
  final bool rewardsEnabled;

  static const figmaPreview = RunProductOfferData(
    challengeTitle: 'Run 15 km in 10 days',
    productName: 'SupeWhey Protein',
    quantityLabel: '1 kg',
    cashbackBadge: 'Up to ₹500 cashback',
    sellingPrice: '₹4,990',
    mrpPrice: '₹5,900',
    goldCoinInfo: 'Earn additional Health Tribe Gold Coins on completion',
    howToEarnSteps: [
      'Complete 15 km total running across 10 days.',
      'Optionally add a post-run selfie to unlock selfie bonus.',
      'Cashback & coins apply only after backend verification.',
    ],
    challengeCashback: '₹200 challenge cashback',
    selfieBonus: '₹50 per qualifying selfie bonus',
    maxCashback: '₹500 maximum cashback',
    rewardsSummary:
        'Verified runs unlock eligible cashback & Gold Coin rewards.',
    rewardsEnabled: false,
  );
}

/// Inline expandable sponsored product offer matching R01 Figma.
/// When [offer] is null (production without active sponsored offer), renders a
/// clean non-promotional challenge card without fake prices or cashback.
class RunProductOfferCard extends StatefulWidget {
  const RunProductOfferCard({
    super.key,
    required this.fallbackTitle,
    required this.fallbackSubtitle,
    this.fallbackEyebrow = 'RUNNING CHALLENGE',
    this.offer,
    this.initiallyExpanded = false,
    this.onCommit,
  });

  final String fallbackTitle;
  final String fallbackSubtitle;
  final String fallbackEyebrow;
  final RunProductOfferData? offer;
  final bool initiallyExpanded;
  final VoidCallback? onCommit;

  @override
  State<RunProductOfferCard> createState() => _RunProductOfferCardState();
}

class _RunProductOfferCardState extends State<RunProductOfferCard> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final offer = widget.offer;
    if (offer == null) {
      return RunPanel(
        color: _r01Green,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.directions_run, color: Colors.white, size: 18),
                const SizedBox(width: 6),
                Text(
                  widget.fallbackEyebrow,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              widget.fallbackTitle,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              widget.fallbackSubtitle,
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RunPanel(
          color: _r01Green,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.directions_run,
                    color: Colors.white,
                    size: 18,
                  ),
                  const SizedBox(width: 6),
                  const Expanded(
                    child: Text(
                      'RUNNING CHALLENGE',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        offer.cashbackBadge,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: runInk,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                offer.challengeTitle,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${offer.productName} · ${offer.quantityLabel}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const ValueKey('run_offer_toggle_button'),
                    onPressed: () => setState(() => _expanded = !_expanded),
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: runInk,
                      minimumSize: const Size(48, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                    child: Text(_expanded ? 'Hide Offer' : 'View Offer'),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (_expanded) ...[
          const SizedBox(height: 8),
          RunPanel(
            key: const ValueKey('run_offer_expanded_panel'),
            padding: 16,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'PRODUCT OFFER',
                  style: TextStyle(
                    color: runMuted,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  offer.productName,
                  style: const TextStyle(
                    color: runInk,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      offer.sellingPrice,
                      style: const TextStyle(
                        color: runInk,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      offer.mrpPrice,
                      style: const TextStyle(
                        color: runMuted,
                        fontSize: 13,
                        decoration: TextDecoration.lineThrough,
                      ),
                    ),
                    Text(
                      '· ${offer.quantityLabel}',
                      style: const TextStyle(color: runMuted, fontSize: 13),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  offer.goldCoinInfo,
                  style: const TextStyle(
                    color: runForest,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'How to Earn Reward',
                  style: TextStyle(
                    color: runInk,
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                for (var i = 0; i < offer.howToEarnSteps.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      '${i + 1}. ${offer.howToEarnSteps[i]}',
                      style: const TextStyle(color: runInk, fontSize: 13),
                    ),
                  ),
                const SizedBox(height: 8),
                Text(
                  '${offer.challengeCashback} · ${offer.selfieBonus}',
                  style: const TextStyle(color: runMuted, fontSize: 12),
                ),
                Text(
                  offer.maxCashback,
                  style: const TextStyle(
                    color: runForest,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                RunPanel(
                  color: _r01HeroYellow,
                  padding: 12,
                  child: Text(
                    offer.rewardsSummary,
                    style: const TextStyle(
                      color: runInk,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                RunButton(
                  offer.rewardsEnabled
                      ? 'Commit Now'
                      : 'Rewards unavailable in current build',
                  offer.rewardsEnabled ? widget.onCommit : null,
                  key: const ValueKey('run_offer_commit_button'),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// R01 Green Challenge Status Card with segmented progress bar (`11808:2533`).
class RunChallengeStatusCard extends StatelessWidget {
  const RunChallengeStatusCard({
    super.key,
    required this.completedDistanceLabel,
    required this.targetDistanceLabel,
    required this.currentDay,
    required this.totalDays,
    required this.completedSegments,
    required this.remainingLabel,
    this.isConfirmed = false,
  });

  final String completedDistanceLabel;
  final String targetDistanceLabel;
  final int currentDay;
  final int totalDays;
  final int completedSegments;
  final String remainingLabel;
  final bool isConfirmed;

  @override
  Widget build(BuildContext context) {
    final safeTotal = totalDays < 1 ? 10 : totalDays;
    final safeDone = completedSegments.clamp(0, safeTotal);
    return RunPanel(
      color: _r01Green,
      padding: 16,
      child: Row(
        children: [
          SizedBox(
            width: 58,
            height: 76,
            child: SvgPicture.asset(runKettlebellSvg, fit: BoxFit.contain),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'CHALLENGE STATUS',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ),
                    Text(
                      isConfirmed ? 'Confirmed' : 'Local progress',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.9),
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '$completedDistanceLabel / $targetDistanceLabel',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    for (var i = 0; i < safeTotal; i++)
                      Expanded(
                        child: Container(
                          height: 6,
                          margin: EdgeInsets.only(
                            right: i == safeTotal - 1 ? 0 : 3,
                          ),
                          decoration: BoxDecoration(
                            color: i < safeDone
                                ? const Color(0xFFFFDB43)
                                : Colors.white.withValues(alpha: 0.35),
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Day $currentDay of $safeTotal · $remainingLabel',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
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
