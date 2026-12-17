import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

class UserMysteriousEmptyState extends StatelessWidget {
  final String? customMessage;

  const UserMysteriousEmptyState({
    super.key,
    this.customMessage,
  });

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      physics: const ClampingScrollPhysics(),
      padding: const EdgeInsets.only(top: 56.0, bottom: 40.0, left: 16.0, right: 16.0),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SvgPicture.asset(
              'assets/images/empty_story_other_users.svg',
              width: 147,
              height: 102,
              fit: BoxFit.contain,
              errorBuilder: (context, error, stackTrace) {
                return const SizedBox(
                  width: 147,
                  height: 102,
                  child: Icon(
                    Icons.cloud_queue_rounded,
                    size: 60,
                    color: Color(0xFFDCDCDC),
                  ),
                );
              },
            ),
            const SizedBox(height: 16),
            Text(
              customMessage ?? 'User likes to stay\nmysterious',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: Color(0xFF8E8E93),
                height: 1.35,
                letterSpacing: -0.2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
