import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/models/tribe_match_model.dart';
import 'package:health_tribe_app/features/matching/screens/tribe_selection_sheet.dart';

class TribeSelectionScreen extends StatelessWidget {
  final List<TribeMatch>? tribeMatches;
  final VoidCallback? onExplore;

  const TribeSelectionScreen({
    super.key,
    this.tribeMatches,
    this.onExplore,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF6F8F6),
      appBar: AppBar(
        title: Text(
          'Health Tribe Matching',
          style: GoogleFonts.dmSans(
            color: const Color(0xFF0F172A),
            fontWeight: FontWeight.w700,
            fontSize: 19,
          ),
        ),
        backgroundColor: Colors.white,
        elevation: 0,
        centerTitle: true,
      ),
      body: SafeArea(
        child: TribeSelectionSheet(
          tribeMatches: tribeMatches,
          onExplore: onExplore,
          isModal: false,
        ),
      ),
    );
  }
}
