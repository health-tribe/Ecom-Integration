import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Approved Design Tokens & Asset Registry extracted from the Health Tribe Figma
/// Dev Handoff Product Journey (`G4mbhkDGnL0x50vlNR5MmI` -> node `12211:4604`).
abstract final class ProductDiscoverTheme {
  // Core colors from Figma variable definitions
  static const Color primary400 = Color(0xFF14AE5C);
  static const Color primary500 = Color(0xFF0B6234);
  static const Color primaryAlpha10 = Color(0x1A14AE5C);
  static const Color headerMintMid = Color(0xFF9FDEBC);
  static const Color curatedStripBg = Color(0xFFD9DEFA);
  static const Color inkBlack = Color(0xFF202020);
  static const Color neutral100 = Color(0xFFFFFFFF);
  static const Color neutral200 = Color(0xFFEBEBEB);
  static const Color neutral800 = Color(0xFF606060);
  static const Color lineGrey100 = Color(0xFFD7D7D7);
  static const Color lineGrey200 = Color(0xFFB5B5B5);

  // Header vertical gradient from Figma 12257:5433 (0% -> 18.75% -> 48.558%)
  static const LinearGradient hubHeaderGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [primary400, headerMintMid, neutral100, neutral100],
    stops: [0.0, 0.28, 0.72, 1.0],
  );

  /// Full-top continuous backdrop gradient matching Figma 12257:5433
  /// (`0% -> 18.75% -> 48.558%` mapped smoothly across the top ~420px).
  static const LinearGradient hubBackdropGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [primary400, headerMintMid, neutral100],
    stops: [0.0, 0.386, 1.0],
  );

  // Spacing & Radii
  static const double radiusSmall = 8;
  static const double radiusMedium = 12;
  static const double radiusLarge = 16;
  static const double radiusFull = 999;

  /// Allows headless visual/golden tests to render with preloaded local fonts
  /// cleanly instead of attempting network fetches from fonts.gstatic.com.
  static bool useSystemFallback = false;

  static TextStyle _dmSans({
    required double fontSize,
    required FontWeight fontWeight,
    required double height,
    required Color color,
  }) {
    if (useSystemFallback) {
      return TextStyle(
        fontFamily: 'Roboto',
        fontSize: fontSize,
        fontWeight: fontWeight,
        height: height,
        color: color,
      );
    }
    return GoogleFonts.dmSans(
      fontSize: fontSize,
      fontWeight: fontWeight,
      height: height,
      color: color,
    );
  }

  // Typography helpers using DM Sans
  static TextStyle h1Bold({Color color = inkBlack}) => _dmSans(
    fontSize: 32,
    fontWeight: FontWeight.w600,
    height: 1.0,
    color: color,
  );

  static TextStyle titleScreen({Color color = inkBlack}) => _dmSans(
    fontSize: 22,
    fontWeight: FontWeight.w600,
    height: 28 / 22,
    color: color,
  );

  static TextStyle title2Bold({Color color = inkBlack}) => _dmSans(
    fontSize: 16,
    fontWeight: FontWeight.w600,
    height: 1.2,
    color: color,
  );

  static TextStyle productTitle({Color color = inkBlack}) => _dmSans(
    fontSize: 15,
    fontWeight: FontWeight.w600,
    height: 20 / 15,
    color: color,
  );

  static TextStyle body1Bold({Color color = inkBlack}) => _dmSans(
    fontSize: 13,
    fontWeight: FontWeight.w600,
    height: 1.4,
    color: color,
  );

  static TextStyle body1({Color color = neutral800}) => _dmSans(
    fontSize: 13,
    fontWeight: FontWeight.w400,
    height: 1.4,
    color: color,
  );

  static TextStyle body2({Color color = neutral800}) => _dmSans(
    fontSize: 12,
    fontWeight: FontWeight.w400,
    height: 1.4,
    color: color,
  );

  static TextStyle captionChip({Color color = primary500}) => _dmSans(
    fontSize: 11,
    fontWeight: FontWeight.w600,
    height: 15 / 11,
    color: color,
  );

  // Optimized Figma SVG assets
  static const String svgBack = 'assets/images/commerce/discover/icon_back_dark.svg';
  static const String svgCartDark = 'assets/images/commerce/discover/icon_cart_dark.svg';
  static const String svgCartLight = 'assets/images/commerce/discover/icon_cart_light.svg';
  static const String svgSearch = 'assets/images/commerce/discover/icon_search.svg';
  static const String svgPlusGreen = 'assets/images/commerce/discover/icon_plus_green.svg';
  static const String svgChevronRight = 'assets/images/commerce/discover/icon_chevron_right.svg';
  static const String svgHeartOutline = 'assets/images/commerce/discover/icon_heart_outline.svg';
  static const String svgHeartSmall = 'assets/images/commerce/discover/icon_heart_small.svg';
  static const String svgFilterSliders = 'assets/images/commerce/discover/icon_filter_sliders.svg';
  static const String svgChevronDown = 'assets/images/commerce/discover/icon_chevron_down.svg';
  static const String svgBagGreen = 'assets/images/commerce/discover/icon_bag_green.svg';

  // Optimized Figma WebP category assets
  static const String imgTopPicks = 'assets/images/commerce/discover/cat_top_picks.webp';
  static const String imgProtein = 'assets/images/commerce/discover/cat_protein.webp';
  static const String imgProteinThumb = 'assets/images/commerce/discover/cat_protein_thumb.webp';
  static const String imgSupplements = 'assets/images/commerce/discover/cat_supplements.webp';
  static const String imgSupplementsThumb = 'assets/images/commerce/discover/cat_supplements_thumb.webp';
  static const String imgDnaKits = 'assets/images/commerce/discover/cat_dna_kits.webp';
  static const String imgHealthChecksThumb = 'assets/images/commerce/discover/cat_health_checks_thumb.webp';
  static const String imgWellnessPackages = 'assets/images/commerce/discover/cat_wellness_packages.webp';
  static const String imgSmartTech = 'assets/images/commerce/discover/cat_smart_tech.webp';
  static const String imgHealthMonitorsThumb = 'assets/images/commerce/discover/cat_health_monitors_thumb.webp';
  static const String imgWearables = 'assets/images/commerce/discover/cat_wearables.webp';
  static const String imgHydrationThumb = 'assets/images/commerce/discover/cat_hydration_thumb.webp';
  static const String imgSmartScalesThumb = 'assets/images/commerce/discover/cat_smart_scales_thumb.webp';
  static const String imgProteinSnacksThumb = 'assets/images/commerce/discover/cat_protein_snacks_thumb.webp';

  static const List<Color> _pastelPalette = [
    Color(0xFFD6F478),
    Color(0xFFFFC27F),
    Color(0xFFCAC4FF),
    Color(0xFFFFC1D8),
    Color(0xFFB1E5FF),
    Color(0xFFA5EAC8),
  ];

  static Color categoryPastelColor(String nameOrCode, int index) {
    final key = nameOrCode.toLowerCase();
    if (key.contains('protein')) return const Color(0xFFD6F478);
    if (key.contains('supplement') || key.contains('vitamin') || key.contains('nutrition')) {
      return const Color(0xFFFFC27F);
    }
    if (key.contains('dna') || key.contains('diagnostic') || key.contains('check')) {
      return const Color(0xFFCAC4FF);
    }
    if (key.contains('wellness') || key.contains('package')) return const Color(0xFFFFC1D8);
    if (key.contains('smart tech') || key.contains('scale') || key.contains('hydration')) {
      return const Color(0xFFB1E5FF);
    }
    if (key.contains('wearable') || key.contains('device') || key.contains('monitor')) {
      return const Color(0xFFA5EAC8);
    }
    return _pastelPalette[index % _pastelPalette.length];
  }

  static String? categoryFallbackAsset(String nameOrCode, {bool smallThumb = false}) {
    final key = nameOrCode.toLowerCase();
    if (key.contains('top')) return imgTopPicks;
    if (key.contains('snack') || key.contains('bar')) return imgProteinSnacksThumb;
    if (key.contains('protein') || key.contains('sports')) {
      return smallThumb ? imgProteinThumb : imgProtein;
    }
    if (key.contains('supplement') || key.contains('vitamin') || key.contains('bcaa') || key.contains('amino')) {
      return smallThumb ? imgSupplementsThumb : imgSupplements;
    }
    if (key.contains('dna')) return smallThumb ? imgHealthChecksThumb : imgDnaKits;
    if (key.contains('check')) return imgHealthChecksThumb;
    if (key.contains('hydration') || key.contains('electrolyte')) return imgHydrationThumb;
    if (key.contains('monitor')) return imgHealthMonitorsThumb;
    if (key.contains('scale')) return imgSmartScalesThumb;
    if (key.contains('wellness') || key.contains('package')) return imgWellnessPackages;
    if (key.contains('smart') || key.contains('tech')) return imgSmartTech;
    if (key.contains('wearable') || key.contains('device')) return imgWearables;
    return smallThumb ? imgProteinThumb : imgProtein;
  }
}
