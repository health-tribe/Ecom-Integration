import 'package:flutter/material.dart';

/// Data model for the Challenge Summary & Expandable Offer card.
/// Designed to be populated from backend/admin JSON (`fromJson`) or
/// static demo presets until the admin offer endpoint is live.
@immutable
class ChallengeOfferSummaryData {
  const ChallengeOfferSummaryData({
    required this.categoryLabel,
    required this.headline,
    required this.subtitle,
    required this.cashbackBadge,
    required this.offerSectionLabel,
    required this.offerTitle,
    required this.baseCashbackLabel,
    required this.bonusSuffixLabel,
    required this.totalCashbackNote,
    required this.howToEarnSteps,
    required this.cashbackRows,
    required this.cashbackFootnote,
    required this.goldCoinsTitle,
    required this.goldCoinsMaxLabel,
    required this.goldCoinsSubtitle,
    required this.ctaLabel,
  });

  final String categoryLabel;
  final String headline;
  final String subtitle;
  final String cashbackBadge;
  final String offerSectionLabel;
  final String offerTitle;
  final String baseCashbackLabel;
  final String bonusSuffixLabel;
  final String totalCashbackNote;
  final List<String> howToEarnSteps;
  final List<({String label, String amount})> cashbackRows;
  final String cashbackFootnote;
  final String goldCoinsTitle;
  final String goldCoinsMaxLabel;
  final String goldCoinsSubtitle;
  final String ctaLabel;

  factory ChallengeOfferSummaryData.fromJson(Map<String, dynamic> json) {
    final stepsRaw = json['how_to_earn_steps'] as List<dynamic>? ?? const [];
    final rowsRaw = json['cashback_rows'] as List<dynamic>? ?? const [];
    return ChallengeOfferSummaryData(
      categoryLabel:
          (json['category_label'] as String?) ?? 'CHALLENGE',
      headline: (json['headline'] as String?) ?? '',
      subtitle: (json['subtitle'] as String?) ?? 'Eligible brand offers',
      cashbackBadge:
          (json['cashback_badge'] as String?) ?? 'Up to ₹500 cashback',
      offerSectionLabel:
          (json['offer_section_label'] as String?) ?? 'PRODUCT OFFER',
      offerTitle:
          (json['offer_title'] as String?) ?? 'Eligible brand offers',
      baseCashbackLabel:
          (json['base_cashback_label'] as String?) ?? '₹200 base',
      bonusSuffixLabel:
          (json['bonus_suffix_label'] as String?) ?? '+ selfie bonus',
      totalCashbackNote:
          (json['total_cashback_note'] as String?) ??
          'Up to ₹500 total brand cashback.',
      howToEarnSteps: stepsRaw.map((e) => e.toString()).toList(),
      cashbackRows: rowsRaw
          .whereType<Map<String, dynamic>>()
          .map(
            (r) => (
              label: (r['label'] as String?) ?? '',
              amount: (r['amount'] as String?) ?? '',
            ),
          )
          .toList(),
      cashbackFootnote:
          (json['cashback_footnote'] as String?) ??
          'Up to ₹500 total discount. Cashback applies to listed offers.',
      goldCoinsTitle:
          (json['gold_coins_title'] as String?) ??
          'HT rewards · Earn Gold Coins',
      goldCoinsMaxLabel:
          (json['gold_coins_max_label'] as String?) ?? 'Max ₹75 in GC',
      goldCoinsSubtitle: (json['gold_coins_subtitle'] as String?) ?? '',
      ctaLabel: (json['cta_label'] as String?) ?? 'Get started',
    );
  }

  /// Server-driven summary for KliK Your Meal (no hardcoded demo coins or cashback).
  static ChallengeOfferSummaryData klikMealOfficial({
    required int durationDays,
    required String slotSummary,
    required String rewardBadge,
    required String rewardSummary,
    required String rewardDetail,
    required String ctaLabel,
  }) => ChallengeOfferSummaryData(
    categoryLabel: 'MEAL CHALLENGE',
    headline: 'Log meals for $durationDays ${durationDays == 1 ? 'day' : 'days'}',
    subtitle: slotSummary,
    cashbackBadge: rewardBadge,
    offerSectionLabel: 'DAILY GOAL',
    offerTitle: slotSummary,
    baseCashbackLabel: '$durationDays ${durationDays == 1 ? 'day' : 'days'}',
    bonusSuffixLabel: 'server tracked',
    totalCashbackNote: 'Progress and rewards are verified on the server.',
    howToEarnSteps: const [
      'Take a photo of your meal with KliK.',
      'Review or edit the detected items and portions, then save.',
      'Optionally add a selfie and post to share with your circle.',
    ],
    cashbackRows: const [],
    cashbackFootnote: 'Rewards follow your pinned challenge configuration.',
    goldCoinsTitle: 'HT rewards',
    goldCoinsMaxLabel: rewardSummary,
    goldCoinsSubtitle: rewardDetail,
    ctaLabel: ctaLabel,
  );

  /// Static demo preset for KliK Your Meal.
  static ChallengeOfferSummaryData klikMealDemo({
    required String ctaLabel,
  }) => ChallengeOfferSummaryData(
    categoryLabel: 'MEAL CHALLENGE',
    headline: 'Log meals for 30 days',
    subtitle: 'Eligible brand offers',
    cashbackBadge: 'Up to ₹500 cashback',
    offerSectionLabel: 'PRODUCT OFFER',
    offerTitle: 'Eligible brand offers',
    baseCashbackLabel: '₹200 base',
    bonusSuffixLabel: '+ selfie bonus',
    totalCashbackNote: 'Up to ₹500 total brand cashback.',
    howToEarnSteps: const [
      'Take a photo of your meal with Klick.',
      'Review the AI estimate and save your meal.',
      'Post an optional selfie to earn the bonus.',
    ],
    cashbackRows: const [
      (label: 'Complete the challenge without selfies', amount: '₹200'),
      (label: 'Per meal selfie (up to ₹50/day)', amount: '+₹50'),
    ],
    cashbackFootnote:
        'Up to ₹500 total discount. Cashback applies to listed offers.',
    goldCoinsTitle: 'HT rewards · Earn Gold Coins',
    goldCoinsMaxLabel: 'Max ₹75 in GC',
    goldCoinsSubtitle: '2 GC per meal · +3 GC per posted selfie',
    ctaLabel: ctaLabel,
  );

  /// Static demo preset for Run Your Way.
  static ChallengeOfferSummaryData runYourWayDemo({
    required String headline,
    required String ctaLabel,
  }) => ChallengeOfferSummaryData(
    categoryLabel: 'RUNNING CHALLENGE',
    headline: headline,
    subtitle: 'Eligible brand offers',
    cashbackBadge: 'Up to ₹500 cashback',
    offerSectionLabel: 'PRODUCT OFFER',
    offerTitle: 'Eligible brand offers',
    baseCashbackLabel: '₹200 base',
    bonusSuffixLabel: '+ selfie bonus',
    totalCashbackNote: 'Up to ₹500 total brand cashback.',
    howToEarnSteps: const [
      'Start a GPS run and hit your daily distance.',
      'Save your run to record today’s progress.',
      'Post an optional selfie to earn the bonus.',
    ],
    cashbackRows: const [
      (label: 'Complete the challenge without selfies', amount: '₹200'),
      (label: 'Per run selfie (up to ₹50/day)', amount: '+₹50'),
    ],
    cashbackFootnote:
        'Up to ₹500 total discount. Cashback applies to listed offers.',
    goldCoinsTitle: 'HT rewards · Earn Gold Coins',
    goldCoinsMaxLabel: 'Max ₹75 in GC',
    goldCoinsSubtitle: '2 GC per run · +3 GC per posted selfie',
    ctaLabel: ctaLabel,
  );
}

/// Expandable Challenge Summary & Offer Card matching the Figma design:
/// - Emerald green header with Silver metallic pill & View Offer button (collapsed)
/// - Gold cashback pill, mint Hide Offer button, mint Product Offer box,
///   numbered How to Earn steps, Challenge cashback breakdown, Gold gradient
///   HT rewards card, and full-width primary CTA (expanded).
class ChallengeOfferSummaryCard extends StatefulWidget {
  const ChallengeOfferSummaryCard({
    super.key,
    required this.data,
    this.onCtaPressed,
    this.initiallyExpanded = false,
    this.toggleButtonKey,
    this.expandedPanelKey,
    this.ctaButtonKey,
  });

  final ChallengeOfferSummaryData data;
  final VoidCallback? onCtaPressed;
  final bool initiallyExpanded;
  final Key? toggleButtonKey;
  final Key? expandedPanelKey;
  final Key? ctaButtonKey;

  @override
  State<ChallengeOfferSummaryCard> createState() =>
      _ChallengeOfferSummaryCardState();
}

class _ChallengeOfferSummaryCardState extends State<ChallengeOfferSummaryCard> {
  static const _headerGreen = Color(0xFF10A857);
  static const _ink = Color(0xFF111827);
  static const _muted = Color(0xFF4B5563);
  static const _subtle = Color(0xFF6B7280);
  static const _forest = Color(0xFF0B6E3A);
  static const _mintSurface = Color(0xFFEAF9F0);
  static const _mintBorder = Color(0xFFCDECD9);
  static const _mintPill = Color(0xFF9DF2C2);
  static const _amberNote = Color(0xFF8A5A19);

  static const _silverGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFFFFFFF), Color(0xFFEAE6E6), Color(0xFFD5CECE)],
  );

  static const _goldGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFFDF3D1), Color(0xFFF3DF9D), Color(0xFFE6C573)],
  );

  late bool _expanded = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final d = widget.data;
    return Container(
      decoration: BoxDecoration(
        color: _expanded ? Colors.white : _headerGreen,
        borderRadius: BorderRadius.circular(16),
        border: _expanded
            ? Border.all(color: const Color(0xFFE5E7EB), width: 1)
            : null,
        boxShadow: _expanded
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.05),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ]
            : null,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: _headerGreen,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        d.categoryLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        gradient: _expanded ? _goldGradient : _silverGradient,
                        borderRadius: BorderRadius.circular(999),
                        border: _expanded
                            ? Border.all(
                                color: const Color(0xFFD5B05A),
                                width: 0.8,
                              )
                            : null,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.14),
                            blurRadius: 5,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: Text(
                        d.cashbackBadge,
                        style: const TextStyle(
                          color: _ink,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  d.headline,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 23,
                    fontWeight: FontWeight.w800,
                    height: 1.15,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        d.subtitle,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Material(
                      color: Colors.transparent,
                      child: InkWell(
                        key: widget.toggleButtonKey,
                        onTap: () => setState(() => _expanded = !_expanded),
                        borderRadius: BorderRadius.circular(999),
                        child: Container(
                          padding: EdgeInsets.symmetric(
                            horizontal: _expanded ? 14 : 16,
                            vertical: _expanded ? 7 : 9,
                          ),
                          decoration: BoxDecoration(
                            color: _expanded ? _mintPill : null,
                            gradient: _expanded ? null : _silverGradient,
                            borderRadius: BorderRadius.circular(999),
                            boxShadow: _expanded
                                ? null
                                : [
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                        alpha: 0.16,
                                      ),
                                      blurRadius: 6,
                                      offset: const Offset(0, 2),
                                    ),
                                  ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _expanded ? 'Hide Offer' : 'View Offer',
                                style: const TextStyle(
                                  color: _ink,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(
                                _expanded
                                    ? Icons.keyboard_arrow_up_rounded
                                    : Icons.keyboard_arrow_down_rounded,
                                size: 18,
                                color: _ink,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (_expanded)
            Padding(
              key: widget.expandedPanelKey,
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: _mintSurface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: _mintBorder),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          d.offerSectionLabel,
                          style: const TextStyle(
                            color: _forest,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.6,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          d.offerTitle,
                          style: const TextStyle(
                            color: _ink,
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: d.baseCashbackLabel,
                                style: const TextStyle(
                                  color: _forest,
                                  fontSize: 19,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              TextSpan(
                                text: '  ${d.bonusSuffixLabel}',
                                style: const TextStyle(
                                  color: _muted,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          d.totalCashbackNote,
                          style: const TextStyle(
                            color: _amberNote,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'How to Earn Reward',
                    style: TextStyle(
                      color: _ink,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (var i = 0; i < d.howToEarnSteps.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 7),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 20,
                            height: 20,
                            alignment: Alignment.center,
                            decoration: const BoxDecoration(
                              color: Color(0xFFDCFCE7),
                              shape: BoxShape.circle,
                            ),
                            child: Text(
                              '${i + 1}',
                              style: const TextStyle(
                                color: _forest,
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              d.howToEarnSteps[i],
                              style: const TextStyle(
                                color: _muted,
                                fontSize: 13,
                                height: 1.3,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  const Divider(height: 18, color: Color(0xFFE5E7EB)),
                  const Text(
                    'Challenge cashback',
                    style: TextStyle(
                      color: _ink,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final row in d.cashbackRows)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              row.label,
                              style: const TextStyle(
                                color: _muted,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            row.amount,
                            style: const TextStyle(
                              color: _headerGreen,
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 2),
                  Text(
                    d.cashbackFootnote,
                    style: const TextStyle(color: _subtle, fontSize: 11.5),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      gradient: _goldGradient,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: const Color(0xFFC59B38),
                        width: 1,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                d.goldCoinsTitle,
                                style: const TextStyle(
                                  color: Color(0xFF1F1600),
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              d.goldCoinsMaxLabel,
                              style: const TextStyle(
                                color: Color(0xFF3B2B00),
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          d.goldCoinsSubtitle,
                          style: const TextStyle(
                            color: Color(0xFF3B2B00),
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    key: widget.ctaButtonKey,
                    onPressed: widget.onCtaPressed,
                    style: FilledButton.styleFrom(
                      backgroundColor: _headerGreen,
                      foregroundColor: Colors.white,
                      minimumSize: const Size.fromHeight(48),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999),
                      ),
                      textStyle: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    child: Text(d.ctaLabel),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
