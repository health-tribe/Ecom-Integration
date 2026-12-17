import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/features/challenges/domain/models/challenge_widget_config.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/widget_setup/challenge_streak_widget_preview.dart';

/// Soft mint preview stage housing a platform-accurate phone mockup
/// for iOS (steps 0..2) and Android (1-tap + added).
class PhonePreviewStage extends StatelessWidget {
  final ChallengeWidgetConfig config;
  final bool isIos;
  final int iosStep;
  final bool isAdded;
  final String caption;

  const PhonePreviewStage({
    super.key,
    required this.config,
    required this.isIos,
    required this.iosStep,
    required this.isAdded,
    required this.caption,
  });

  static const Color _stageBg = Color(0xFFEEF7F1);
  static const Color _phoneBorder = Color(0xFF1F3A2E);
  static const Color _captionGreen = Color(0xFF0E6B38);
  static const Color _placeholderIcon = Color(0xFFE3ECE6);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 14),
      decoration: BoxDecoration(
        color: _stageBg,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        children: [
          Expanded(
            child: Center(
              child: AspectRatio(
                aspectRatio: 9 / 17.5,
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(26),
                    border: Border.all(color: _phoneBorder, width: 1.4),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      const SizedBox(height: 8),
                      _buildTopCutout(),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: _buildPhoneBody(),
                        ),
                      ),
                      Container(
                        width: 46,
                        height: 3,
                        margin: const EdgeInsets.only(bottom: 7),
                        decoration: BoxDecoration(
                          color: const Color(0xFF9CA3AF),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            caption,
            style: GoogleFonts.dmSans(
              color: _captionGreen,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopCutout() {
    if (isIos) {
      return Container(
        width: 42,
        height: 11,
        decoration: BoxDecoration(
          color: const Color(0xFF111827),
          borderRadius: BorderRadius.circular(6),
        ),
      );
    }
    return Container(
      width: 6,
      height: 6,
      decoration: const BoxDecoration(
        color: Color(0xFF111827),
        shape: BoxShape.circle,
      ),
    );
  }

  Widget _buildPhoneBody() {
    if (!isIos || isAdded) {
      return _buildHomeScreenPreview();
    }
    switch (iosStep) {
      case 0:
        return _buildIosPressAndHold();
      case 1:
        return _buildIosEditMenu();
      default:
        return _buildIosWidgetPicker();
    }
  }

  Widget _buildHomeScreenPreview() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        ChallengeStreakWidgetPreview(config: config),
        const SizedBox(height: 6),
        Text(
          config.widgetDisplayName,
          style: GoogleFonts.dmSans(
            color: const Color(0xFF111827),
            fontSize: 9.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 12),
        _buildIconRow(4),
      ],
    );
  }

  Widget _buildIosPressAndHold() {
    return Column(
      children: [
        const SizedBox(height: 18),
        _buildIconRow(4),
        const SizedBox(height: 10),
        _buildIconRow(4),
        const SizedBox(height: 10),
        _buildIconRow(4),
        const Spacer(),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 16,
              height: 16,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFF14AE5C), width: 1.5),
                color: const Color(0xFF14AE5C).withValues(alpha: 0.12),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              'Press and hold',
              style: GoogleFonts.dmSans(
                color: const Color(0xFF1F2937),
                fontSize: 9,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const Spacer(),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(
            color: const Color(0xFFF3F6F4),
            borderRadius: BorderRadius.circular(14),
          ),
          child: _buildIconRow(4, size: 18),
        ),
      ],
    );
  }

  Widget _buildIosEditMenu() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFF0E6B38),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                'Edit',
                style: GoogleFonts.dmSans(
                  color: Colors.white,
                  fontSize: 9,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Text(
              'Done',
              style: GoogleFonts.dmSans(
                color: const Color(0xFF6B7280),
                fontSize: 9,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: const Color(0xFF9CA3AF).withValues(alpha: 0.88),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.25),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.6),
                    width: 0.8,
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.add, size: 11, color: Colors.white),
                    const SizedBox(width: 5),
                    Text(
                      'Add Widget',
                      style: GoogleFonts.dmSans(
                        color: Colors.white,
                        fontSize: 9,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              _menuItem(Icons.tune_rounded, 'Customize'),
              const SizedBox(height: 3),
              _menuItem(Icons.wallpaper_rounded, 'Edit Wallpaper'),
            ],
          ),
        ),
        const Spacer(),
        Opacity(opacity: 0.55, child: _buildIconRow(4)),
        const SizedBox(height: 8),
        Opacity(opacity: 0.55, child: _buildIconRow(4)),
        const Spacer(),
      ],
    );
  }

  Widget _menuItem(IconData icon, String label) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      child: Row(
        children: [
          Icon(icon, size: 10, color: Colors.white.withValues(alpha: 0.9)),
          const SizedBox(width: 5),
          Text(
            label,
            style: GoogleFonts.dmSans(
              color: Colors.white.withValues(alpha: 0.9),
              fontSize: 8.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildIosWidgetPicker() {
    return Column(
      children: [
        const SizedBox(height: 8),
        Opacity(opacity: 0.45, child: _buildIconRow(4, size: 22)),
        const SizedBox(height: 8),
        Expanded(
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFE5E7EB)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.06),
                  blurRadius: 8,
                  offset: const Offset(0, -2),
                ),
              ],
            ),
            child: Column(
              children: [
                Container(
                  height: 20,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF3F4F6),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(
                        Icons.search,
                        size: 10,
                        color: Color(0xFF9CA3AF),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'Search Widgets',
                        style: GoogleFonts.dmSans(
                          color: const Color(0xFF9CA3AF),
                          fontSize: 8,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Container(
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(
                        color: const Color(0xFF14AE5C),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: const Icon(
                        Icons.favorite_rounded,
                        size: 12,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Health Tribe',
                      style: GoogleFonts.dmSans(
                        color: const Color(0xFF374151),
                        fontSize: 8.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ChallengeStreakWidgetPreview(
                  config: config,
                  isPickerSquare: true,
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEEF7F1),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF14AE5C)),
                  ),
                  child: Text(
                    'Add Widget',
                    style: GoogleFonts.dmSans(
                      color: const Color(0xFF0E6B38),
                      fontSize: 8.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
      ],
    );
  }

  Widget _buildIconRow(int count, {double size = 24}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: List.generate(
        count,
        (_) => Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: _placeholderIcon,
            borderRadius: BorderRadius.circular(6),
          ),
        ),
      ),
    );
  }
}
