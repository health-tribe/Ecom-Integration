import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/create_story_page.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/story_viewer_page.dart';
import 'package:health_tribe_app/features/profile/widgets/profile_media_box.dart';

import 'package:health_tribe_app/features/profile/widgets/user_mysterious_empty_state.dart';

class ProfileVideosTab extends StatelessWidget {
  final List<StoryPost> userVideos;
  final bool isOwner;

  const ProfileVideosTab({
    super.key,
    required this.userVideos,
    this.isOwner = true,
  });

  @override
  Widget build(BuildContext context) {
    if (userVideos.isEmpty) {
      return SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: isOwner
            ? const ProfileVideosEmptyState()
            : const UserMysteriousEmptyState(),
      );
    }

    return GridView.builder(
      physics: const NeverScrollableScrollPhysics(),
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      itemCount: userVideos.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 1.5,
        mainAxisSpacing: 1.5,
        childAspectRatio: 130.33 / 188.0,
      ),
      itemBuilder: (context, index) {
        final post = userVideos[index];
        return ProfileMediaBox(
          post: post,
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => StoryViewerPage(
                  stories: userVideos,
                  initialIndex: index,
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class ProfileVideosEmptyState extends StatelessWidget {
  const ProfileVideosEmptyState({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 60.0, bottom: 32.0),
      child: Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: 276,
          height: 238,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              SvgPicture.asset(
                'assets/images/stories_icon.svg',
                height: 85,
                fit: BoxFit.contain,
                colorFilter: const ColorFilter.mode(
                  Color(0xFFDCDCDC),
                  BlendMode.srcIn,
                ),
                errorBuilder: (context, error, stackTrace) {
                  return const Icon(
                    Icons.play_circle_outline_rounded,
                    size: 60,
                    color: Color(0xFFDCDCDC),
                  );
                },
              ),
              const Text(
                'Videos',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF242424),
                ),
                textAlign: TextAlign.center,
              ),
              const Text(
                'Share moments in video format\nyour stories will appear here',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFF9A9A9A),
                  height: 1.3,
                ),
              ),
              ElevatedButton(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const CreateStoryPage(),
                    ),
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
                  'Create',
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
