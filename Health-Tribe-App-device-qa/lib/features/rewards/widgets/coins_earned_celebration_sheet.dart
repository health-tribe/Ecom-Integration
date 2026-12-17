import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';

/// Reusable celebratory reward drawer for earned coins (e.g. challenges, streaks).
class CoinsEarnedCelebrationSheet extends StatelessWidget {
  final int coins;
  final String reason;
  final String primaryActionLabel;
  final VoidCallback? onPrimaryAction;

  const CoinsEarnedCelebrationSheet({
    super.key,
    this.coins = 5,
    this.reason = 'joining this challenge',
    this.primaryActionLabel = 'View Challenge',
    this.onPrimaryAction,
  });

  static Future<T?> show<T>(
    BuildContext context, {
    int coins = 5,
    String reason = 'joining this challenge',
    String primaryActionLabel = 'View Challenge',
    VoidCallback? onPrimaryAction,
  }) {
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => CoinsEarnedCelebrationSheet(
        coins: coins,
        reason: reason,
        primaryActionLabel: primaryActionLabel,
        onPrimaryAction: onPrimaryAction,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);

    return Container(
      constraints: BoxConstraints(
        maxHeight: mediaQuery.size.height * 0.85,
      ),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            24,
            12,
            24,
            mediaQuery.viewPadding.bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Drag Handle
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: IconButton(
                  icon: const Icon(Icons.close_rounded, color: Colors.black54),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
              const SizedBox(height: 8),

              // Celebratory Mascot Graphic
              SvgPicture.asset(
                'assets/images/coins_earned.svg',
                height: 220,
                fit: BoxFit.contain,
              ),
              const SizedBox(height: 24),

              // Title
              Text(
                'You have earned $coins coins by\n$reason',
                textAlign: TextAlign.center,
                style: GoogleFonts.dmSans(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: const Color(0xFF1F2937),
                  height: 1.3,
                ),
              ),
              const SizedBox(height: 28),

              // Primary CTA
              SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton(
                  onPressed: () {
                    if (onPrimaryAction != null) {
                      onPrimaryAction!();
                    } else {
                      Navigator.of(context).pop();
                    }
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF14AE5C),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(26),
                    ),
                  ),
                  child: Text(
                    primaryActionLabel,
                    style: GoogleFonts.dmSans(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
