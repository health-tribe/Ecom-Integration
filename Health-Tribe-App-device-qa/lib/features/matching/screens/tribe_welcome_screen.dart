import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/features/matching/screens/tribe_selection_sheet.dart';
import 'package:health_tribe_app/app/scaffold/bottomnavigation.dart';

/// The 7 levels/tiers across tribe categories (Image 3)
enum TribeTier {
  greenhorn('Green Horn', 'Level 1: Starting your wellness journey'),
  gladiator('Gladiator', 'Level 2: Building momentum & discipline'),
  epic('Epic', 'Level 3: Consistent habits & routine'),
  mythic('Mythic', 'Level 4: High performance & endurance'),
  cosmic('Cosmic', 'Level 5: Mastered habits & inspiration'),
  omega('Omega', 'Level 6: Elite discipline & community mentor'),
  godLike('God Like', 'Level 7: Legendary wellness & mastery');

  final String displayName;
  final String description;
  const TribeTier(this.displayName, this.description);
}

class TribeWelcomeScreen extends StatelessWidget {
  final TribeSelectionItem tribe;
  final TribeTier tier;
  final VoidCallback? onExplore;

  const TribeWelcomeScreen({
    super.key,
    required this.tribe,
    this.tier = TribeTier.greenhorn,
    this.onExplore,
  });

  void _showTiersSheet(BuildContext context) {
    HapticFeedback.lightImpact();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        final maxHeight = MediaQuery.of(ctx).size.height * 0.85;
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: const Color(0xFFCBD5E1),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Tribe Levels & Tiers',
                    style: GoogleFonts.dmSans(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Every member begins at Green Horn and levels up with consistent activity.',
                    style: GoogleFonts.dmSans(
                      fontSize: 14,
                      color: const Color(0xFF64748B),
                    ),
                  ),
                  const SizedBox(height: 16),
                  ...TribeTier.values.map((t) {
                    final isCurrent = t == tier;
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        color: isCurrent ? const Color(0xFF14AE5C).withValues(alpha: 0.10) : const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isCurrent ? const Color(0xFF14AE5C) : const Color(0xFFE2E8F0),
                          width: isCurrent ? 1.5 : 1,
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 24,
                            height: 24,
                            decoration: BoxDecoration(
                              color: isCurrent ? const Color(0xFF14AE5C) : const Color(0xFF94A3B8),
                              shape: BoxShape.circle,
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              '${t.index + 1}',
                              style: GoogleFonts.dmSans(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  t.displayName,
                                  style: GoogleFonts.dmSans(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: isCurrent ? const Color(0xFF14AE5C) : const Color(0xFF0F172A),
                                  ),
                                ),
                                Text(
                                  t.description,
                                  style: GoogleFonts.dmSans(
                                    fontSize: 12,
                                    color: const Color(0xFF64748B),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (isCurrent)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: const Color(0xFF14AE5C),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                'Current',
                                style: GoogleFonts.dmSans(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  }),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            children: [
              const SizedBox(height: 48),

              // "Welcome Green Horn"
              RichText(
                textAlign: TextAlign.center,
                text: TextSpan(
                  children: [
                    TextSpan(
                      text: 'Welcome ',
                      style: GoogleFonts.dmSans(
                        fontSize: 28,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF0F172A),
                        letterSpacing: -0.5,
                      ),
                    ),
                    TextSpan(
                      text: tier.displayName,
                      style: GoogleFonts.dmSans(
                        fontSize: 28,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF14AE5C),
                        letterSpacing: -0.5,
                      ),
                    ),
                  ],
                ),
              ),

              const Spacer(flex: 2),

              // Mascot Illustration with soft ground shadow (Image 4)
              Center(
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Positioned(
                      bottom: 8,
                      child: Container(
                        width: 230,
                        height: 18,
                        decoration: BoxDecoration(
                          color: const Color(0xFFE4F4EC),
                          borderRadius: BorderRadius.circular(100),
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 210,
                      height: 210,
                      child: _buildMascot(tribe),
                    ),
                  ],
                ),
              ),

              const Spacer(flex: 2),

              // "You are now part of"
              Text(
                'You are now part of',
                style: GoogleFonts.dmSans(
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                  color: const Color(0xFF475569),
                  letterSpacing: -0.2,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),

              // Tribe Title
              Text(
                tribe.title,
                style: GoogleFonts.dmSans(
                  fontSize: 25,
                  fontWeight: FontWeight.w800,
                  color: const Color(0xFF0F172A),
                  letterSpacing: -0.5,
                ),
                textAlign: TextAlign.center,
              ),

              const SizedBox(height: 14),

              // Subtle Tier chip button allowing user to explore the 7 levels
              GestureDetector(
                onTap: () => _showTiersSheet(context),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.stars_rounded, color: Color(0xFF14AE5C), size: 16),
                      const SizedBox(width: 6),
                      Text(
                        'Tier 1 of 7 • View Levels',
                        style: GoogleFonts.dmSans(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF475569),
                        ),
                      ),
                      const SizedBox(width: 4),
                      const Icon(Icons.chevron_right_rounded, color: Color(0xFF94A3B8), size: 16),
                    ],
                  ),
                ),
              ),

              const Spacer(flex: 3),

              // Bottom Explore Button
              SizedBox(
                width: double.infinity,
                height: 54,
                child: ElevatedButton(
                  onPressed: () async {
                    HapticFeedback.lightImpact();
                    try {
                      final prefs = await SharedPreferences.getInstance();
                      await prefs.setString('user_tribe', tribe.title);
                      if (tribe.tribeId != null) {
                        await prefs.setString('user_tribe_id', tribe.tribeId!);
                      }
                      await prefs.setString('user_tribe_tier', tier.displayName);
                      await prefs.setBool('has_completed_goals_onboarding', true);
                    } catch (_) {}

                    if (!context.mounted) return;

                    // Navigate directly using this screen's live context
                    Navigator.pushAndRemoveUntil(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const BottomNavShell(),
                      ),
                      (route) => false,
                    );
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF14AE5C),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(27),
                    ),
                  ),
                  child: Text(
                    'Explore',
                    style: GoogleFonts.dmSans(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.2,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMascot(TribeSelectionItem tribe) {
    if (tribe.svgAsset != null) {
      return SvgPicture.asset(
        tribe.svgAsset!,
        fit: BoxFit.contain,
      );
    } else if (tribe.imageAsset != null) {
      return Image.asset(
        tribe.imageAsset!,
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => SvgPicture.asset(
          'assets/images/MetabolicRebuilder_group_icon.svg',
          fit: BoxFit.contain,
        ),
      );
    }
    return SvgPicture.asset(
      'assets/images/MetabolicRebuilder_group_icon.svg',
      fit: BoxFit.contain,
    );
  }
}
