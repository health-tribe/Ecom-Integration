import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/features/profile/presentation/screens/health_tribe_club_page.dart';
import 'package:health_tribe_app/features/profile/presentation/screens/whey_reward_details_page.dart';

/// Intro perks & club tiers overview screen shown before the full
/// [HealthTribeClubPage] (Silver card, 4 tasks, 1,100 Silver Coins, and rewards).
class HealthTribeClubPerksPage extends StatelessWidget {
  const HealthTribeClubPerksPage({
    super.key,
    this.onContinue,
    this.onSelectProfileTab,
  });

  final VoidCallback? onContinue;
  final ValueChanged<int>? onSelectProfileTab;

  void _handleContinue(BuildContext context) {
    final customContinue = onContinue;
    if (customContinue != null) {
      customContinue();
      return;
    }
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => HealthTribeClubPage(
          onSelectProfileTab: onSelectProfileTab,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0A0D0B),
      body: Stack(
        children: [
          const Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0xFF1A201C),
                    Color(0xFF141816),
                    Color(0xFF111513),
                    Color(0xFF090B0A),
                  ],
                  stops: [0, 0.3, 0.7, 1],
                ),
              ),
            ),
          ),
          // Subtle metallic orb in the top-right corner.
          Positioned(
            top: -54,
            right: -46,
            child: IgnorePointer(
              child: Container(
                width: 220,
                height: 220,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    center: Alignment(-0.25, -0.25),
                    radius: 0.85,
                    colors: [
                      Color(0x40D7DCE2),
                      Color(0x1F8F969E),
                      Color(0x00000000),
                    ],
                    stops: [0, 0.55, 1],
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 500),
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                      child: Row(
                        children: [
                          Semantics(
                            button: true,
                            label: 'Back',
                            child: Material(
                              color: const Color(0xFF40434A),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                                side: const BorderSide(
                                  color: Color(0xFF62656B),
                                ),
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
                        ],
                      ),
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        physics: const BouncingScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'HEALTH TRIBE CLUB',
                              style: TextStyle(
                                color: Color(0xFFDDC991),
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.4,
                              ),
                            ),
                            const SizedBox(height: 8),
                            const Text(
                              'Perks for people\nWho show up',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 34,
                                height: 1.08,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.4,
                              ),
                            ),
                            const SizedBox(height: 10),
                            const Text(
                              'The art of showing up. Now with perks',
                              style: TextStyle(
                                color: Color(0xFFC9CDD4),
                                fontSize: 14,
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                            const SizedBox(height: 22),
                            const _PremiumPerksCard(),
                            const SizedBox(height: 28),
                            const Text(
                              'CLUB TIERS',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 2.2,
                              ),
                            ),
                            const SizedBox(height: 14),
                            const _PerksTierCard(
                              title: 'Basic',
                              pillLabel: 'Free',
                              headline: '1 month AI tracking',
                              subtitle: 'Complete 4 tasks\nto claim Basic.',
                              isGold: false,
                            ),
                            const SizedBox(height: 16),
                            const _PerksTierCard(
                              title: 'Consistent',
                              pillLabel: 'Earned',
                              headline: '3 months AI tracking',
                              subtitle: 'Earn exclusive upgrade, by\nshowing up',
                              isGold: true,
                            ),
                          ],
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Color(0x00090B0A),
                            Color(0xE6090B0A),
                            Color(0xFF090B0A),
                          ],
                          stops: [0, 0.32, 1],
                        ),
                      ),
                      child: SizedBox(
                        width: double.infinity,
                        child: ClubPrimaryButton(
                          label: 'Continue',
                          metallic: true,
                          onPressed: () => _handleContinue(context),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PremiumPerksCard extends StatelessWidget {
  const _PremiumPerksCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: const Color(0xFF9F8859),
          width: 1.1,
        ),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFF151614),
            Color(0xFF20211F),
            Color(0xFF090A09),
          ],
          stops: [0, 0.42, 1],
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 20,
            offset: Offset(0, 10),
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                'PREMIUM',
                style: TextStyle(
                  color: Color(0xFFE7E2D4),
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.2,
                ),
              ),
              const Spacer(),
              _TierPill(
                label: 'Paid',
                colors: const [
                  Color(0xFFF6E7BD),
                  Color(0xFFE3C77F),
                  Color(0xFFC5A253),
                ],
                textColor: const Color(0xFF3E2B07),
                borderColor: const Color(0xFFFFF2CE),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '2',
                style: GoogleFonts.playfairDisplay(
                  color: const Color(0xFFF2E2BF),
                  fontSize: 64,
                  height: 0.95,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 4),
              const Text(
                '×',
                style: TextStyle(
                  color: Color(0xFFE5D29F),
                  fontSize: 44,
                  height: 0.95,
                  fontWeight: FontWeight.w200,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'REWARD POINTS',
            style: TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.5,
            ),
          ),
          const SizedBox(height: 16),
          const Divider(height: 1, color: Color(0xFF474133)),
          const SizedBox(height: 16),
          const Text(
            'Exclusive Experience and Rewards.\nEarn unlimited gold coins.',
            style: TextStyle(
              color: Color(0xFFD5D7DD),
              fontSize: 13.5,
              height: 1.4,
              fontWeight: FontWeight.w400,
            ),
          ),
        ],
      ),
    );
  }
}

class _PerksTierCard extends StatelessWidget {
  const _PerksTierCard({
    required this.title,
    required this.pillLabel,
    required this.headline,
    required this.subtitle,
    required this.isGold,
  });

  final String title;
  final String pillLabel;
  final String headline;
  final String subtitle;
  final bool isGold;

  @override
  Widget build(BuildContext context) {
    final outerBorder = isGold
        ? [
            const Color(0xFFFFF6DC),
            const Color(0xFFEAC971),
            const Color(0xFFB69862),
          ]
        : [
            const Color(0xFFFFFFFF),
            const Color(0xFFB0B5BC),
            const Color(0xFFF7F8FA),
          ];
    final faceGradient = isGold
        ? const LinearGradient(
            begin: Alignment(-1, -0.85),
            end: Alignment(1, 0.9),
            colors: [
              Color(0xFFBFA879),
              Color(0xFFDECBA2),
              Color(0xFFFDF5DA),
              Color(0xFFCBB488),
              Color(0xFFE7D5AE),
            ],
            stops: [0, 0.27, 0.5, 0.74, 1],
          )
        : const LinearGradient(
            begin: Alignment(-1, -0.85),
            end: Alignment(1, 0.9),
            colors: [
              Color(0xFFC2C6CC),
              Color(0xFFE3E5E9),
              Color(0xFFFCFEFF),
              Color(0xFFD5D8DD),
              Color(0xFFF1F2F4),
            ],
            stops: [0, 0.25, 0.49, 0.73, 1],
          );
    final innerBorderColor = isGold
        ? const Color(0x66A78B5E)
        : const Color(0x99FFFFFF);
    final titleColor =
        isGold ? const Color(0xFF4C340B) : const Color(0xFF18191B);
    final bodyColor =
        isGold ? const Color(0xFF5A4014) : const Color(0xFF2B2E33);
    final pillColors = isGold
        ? const [
            Color(0xFFD9B75F),
            Color(0xFFF3D988),
            Color(0xFFB38A38),
          ]
        : const [
            Color(0xFFFFFFFF),
            Color(0xFFEAEDF0),
            Color(0xFFC7CCD1),
          ];

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: outerBorder,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x4D000000),
            blurRadius: 14,
            offset: Offset(0, 6),
          ),
        ],
      ),
      padding: const EdgeInsets.all(1.4),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16.6),
          gradient: faceGradient,
        ),
        padding: const EdgeInsets.all(4),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(13),
            border: Border.all(color: innerBorderColor, width: 1),
          ),
          padding: const EdgeInsets.fromLTRB(18, 18, 16, 18),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 5,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: titleColor,
                        fontSize: 23,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(height: 12),
                    _TierPill(
                      label: pillLabel,
                      colors: pillColors,
                      textColor: titleColor,
                      borderColor: isGold
                          ? const Color(0xFFF6E2A6)
                          : const Color(0xFFFFFFFF),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 6,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      headline,
                      style: TextStyle(
                        color: titleColor,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: bodyColor,
                        fontSize: 13.5,
                        height: 1.35,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TierPill extends StatelessWidget {
  const _TierPill({
    required this.label,
    required this.colors,
    required this.textColor,
    required this.borderColor,
  });

  final String label;
  final List<Color> colors;
  final Color textColor;
  final Color borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: colors,
        ),
        border: Border.all(color: borderColor, width: 0.9),
        boxShadow: const [
          BoxShadow(
            color: Color(0x33000000),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Text(
        label,
        style: TextStyle(
          color: textColor,
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
