import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:health_tribe_app/app/scaffold/bottomnavigation.dart';
import 'package:health_tribe_app/features/profile/widgets/user_mysterious_empty_state.dart';

class ProfileVictoryTab extends StatelessWidget {
  final bool isOwner;

  const ProfileVictoryTab({
    super.key,
    this.isOwner = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!isOwner) {
      return const UserMysteriousEmptyState();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 60.0, bottom: 32.0),
      child: Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: 301,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SvgPicture.asset(
                'assets/images/profile_vitory_start_emoji.svg',
                height: 75,
                fit: BoxFit.contain,
                errorBuilder: (context, error, stackTrace) {
                  return const Icon(
                    Icons.cloud_queue_rounded,
                    size: 60,
                    color: Color(0xFFDCDCDC),
                  );
                },
              ),
              const SizedBox(height: 12),
              const Text(
                'Achievements',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF242424),
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              const Text(
                'All achievement will appear here ,people can see\nor you can hide in settings',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFF9A9A9A),
                  height: 1.3,
                ),
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: () {
                  navigateToBottomNavTab(
                    context,
                    currentIndex: VisibleTabIndex.profile,
                    targetIndex: VisibleTabIndex.discover,
                  );
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF14AE5C),
                  foregroundColor: Colors.white,
                  padding: EdgeInsets.zero,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(21),
                  ),
                  elevation: 0,
                  fixedSize: const Size(110, 42),
                ),
                child: const Text(
                  'Explore',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
