import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';

class ProfileScoreCard extends StatelessWidget {
  final String title;
  final String value;
  final Color accentColor;
  final String assetPath;

  const ProfileScoreCard({
    super.key,
    required this.title,
    required this.value,
    required this.accentColor,
    required this.assetPath,
  });

  @override
  Widget build(BuildContext context) {
    final illustration = SvgPicture.asset(
      assetPath,
      width: 100,
      height: 78,
      fit: BoxFit.contain,
    );

    return AspectRatio(
      aspectRatio: 0.78,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
        decoration: BoxDecoration(
          color: AppColors.grey20100,
          borderRadius: BorderRadius.circular(22),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: Color(0xFF2B2B2B),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              value,
              style: TextStyle(
                fontSize: 28,
                height: 0.9,
                fontWeight: FontWeight.w900,
                letterSpacing: 2,
                color: accentColor,
              ),
            ),
            const Spacer(),
            Align(
              alignment: Alignment.bottomRight,
              child: Transform.translate(
                offset: const Offset(25, 0),
                child: illustration,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
