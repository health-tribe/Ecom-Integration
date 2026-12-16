import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

class TextStyles {
  TextStyles();

  // Headlines
  static const double normalText = 14.0; // default text

  static const double h1 = 48;
  static const double h2 = 40;
  static const double h3 = 36;
  static const double h4 = 32;
  static const double h5 = 24;

  // Subtitles
  static const double subtitle1 = 20;
  static const double subtitle2 = 16;

  // Body
  static const double body1 = 20;
  static const double body2 = 16;

  // Caption
  static const double caption1 = 12;
  static const double caption2 = 10;
}

class AppTextStyles {
  AppTextStyles();

  //  HEADLINES (DMSans)
  static final h1 = GoogleFonts.dmSans(
    fontWeight: FontWeight.w600,
    fontSize: 48,
    letterSpacing: 0,
  );

  static final h2 = GoogleFonts.dmSans(
    fontWeight: FontWeight.w600,
    fontSize: 40,
  );

  static final h3 = GoogleFonts.dmSans(
    fontWeight: FontWeight.w600,
    fontSize: 36,
  );

  static final h4 = GoogleFonts.dmSans(
    fontWeight: FontWeight.w600,
    fontSize: 32,
  );

  static final h5 = GoogleFonts.dmSans(
    fontWeight: FontWeight.w600,
    fontSize: 24,
  );
  static final h6 = GoogleFonts.dmSans(
    fontWeight: FontWeight.w600,
    fontSize: 20,
  );
  static final title28 = GoogleFonts.dmSans(
    fontWeight: FontWeight.w600,
    fontSize: 28,
  );

  //  SUBTITLES (DM SANS)
  static final subtitle1 = GoogleFonts.dmSans(
    fontWeight: FontWeight.w600,
    fontSize: 20,
  );

  static final subtitle3 = GoogleFonts.dmSans(
    fontWeight: FontWeight.w600,
    fontSize: 18,
  );

  static final subtitle2 = GoogleFonts.dmSans(
    fontWeight: FontWeight.w600,
    fontSize: 16,
  );

  static final subtitle4 = GoogleFonts.dmSans(
    fontWeight: FontWeight.w600,
    fontSize: 12,
  );

  // BODY TEXT (DM SANS)
  static final body1 = GoogleFonts.dmSans(
    fontWeight: FontWeight.w400,
    fontSize: 20,
  );

  static final body2 = GoogleFonts.dmSans(
    fontWeight: FontWeight.w300,
    fontSize: 16,
  );

  static final body3 = GoogleFonts.dmSans(
    fontWeight: FontWeight.w400,
    fontSize: 20,
  );

  static final body4 = GoogleFonts.dmSans(
    fontWeight: FontWeight.w300,
    fontSize: 16,
  );

  // CAPTIONS (DM SANS)
  static final caption1 = GoogleFonts.dmSans(
    fontWeight: FontWeight.w400,
    fontSize: 12,
  );

  static final caption2 = GoogleFonts.dmSans(
    fontWeight: FontWeight.w300,
    fontSize: 12,
  );

  static final caption3 = GoogleFonts.dmSans(
    fontWeight: FontWeight.w400,
    fontSize: 10,
  );

  //  HEADLINES (Quicksand)

  static final size48 = GoogleFonts.quicksand(
    fontWeight: FontWeight.w600,
    fontSize: 48,
    letterSpacing: 0,
  );

  static final size40 = GoogleFonts.quicksand(
    fontWeight: FontWeight.w600,
    fontSize: 40,
  );

  static final size36 = GoogleFonts.quicksand(
    fontWeight: FontWeight.bold,
    fontSize: 36,
  );
  static final size32 = GoogleFonts.quicksand(
    fontWeight: FontWeight.w600,
    fontSize: 32,
  );
  static final size22 = GoogleFonts.quicksand(
    fontWeight: FontWeight.w600,
    fontSize: 22,
  );

  static final size24 = GoogleFonts.quicksand(
    fontWeight: FontWeight.w600,
    fontSize: 24,
  );

  static final size20 = GoogleFonts.quicksand(
    fontWeight: FontWeight.w600,
    fontSize: 20,
  );
  static final size16 = GoogleFonts.quicksand(
    fontWeight: FontWeight.w600,
    fontSize: 16,
  );
  static final size12 = GoogleFonts.quicksand(
    fontWeight: FontWeight.bold,
    fontSize: 12,
  );
  static final size18 = GoogleFonts.quicksand(
    fontWeight: FontWeight.w600,
    fontSize: 18,
  );
}
