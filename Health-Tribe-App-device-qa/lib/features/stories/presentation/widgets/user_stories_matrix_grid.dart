import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/network/authenticated_cached_image.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/story_service.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/story_viewer_page.dart';

final profileStoryHistoryProvider =
    FutureProvider.autoDispose.family<List<StoryPost>, String>((ref, userId) {
  return StoryService.getUserStories(userId);
});

class UserStoriesMatrixGrid extends ConsumerWidget {
  final String userId;
  final String? userName;
  final List<StoryPost>? profilePosts;
  final bool shrinkWrap;
  final ScrollPhysics? physics;

  const UserStoriesMatrixGrid({
    super.key,
    required this.userId,
    this.userName,
    this.profilePosts,
    this.shrinkWrap = true,
    this.physics = const NeverScrollableScrollPhysics(),
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final storyProviderState = ref.watch(storyProvider);
    final history = profilePosts == null && userId.isNotEmpty
        ? ref.watch(profileStoryHistoryProvider(userId))
        : null;
    final stories = ref
        .read(storyProvider.notifier)
        .storiesForUser(userId, fallbackAuthorName: userName,
            profilePosts: profilePosts ?? history?.asData?.value ?? const []);

    if ((storyProviderState.isLoading || history?.isLoading == true) && stories.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Center(
          child: CircularProgressIndicator(color: Color(0xFF14AE5C)),
        ),
      );
    }

    if (stories.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.auto_stories_outlined,
              size: 40,
              color: isDark ? Colors.white38 : Colors.grey.shade400,
            ),
            const SizedBox(height: 10),
            Text(
              'No stories posted yet',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white70 : Colors.grey.shade700,
              ),
            ),
          ],
        ),
      );
    }

    return GridView.builder(
      shrinkWrap: shrinkWrap,
      physics: physics,
      padding: const EdgeInsets.all(2),
      itemCount: stories.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 2,
        mainAxisSpacing: 2,
        childAspectRatio: 9 / 16, // Strict 9:16 vertical story matrix
      ),
      itemBuilder: (context, index) {
        final post = stories[index];
        final mediaUrl = post.imageUrls.isNotEmpty ? post.imageUrls.first : '';
        final isVideo = mediaUrl.isNotEmpty && StoryPost.isVideoUrl(mediaUrl);
        final isCarousel = post.imageUrls.length > 1;

        return GestureDetector(
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => StoryViewerPage(
                  stories: stories,
                  initialIndex: index,
                  sortNewestFirst: true,
                ),
              ),
            );
          },
          child: Container(
            color: isDark ? const Color(0xFF1C1C1E) : Colors.grey.shade200,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (mediaUrl.isNotEmpty && !isVideo)
                  _buildThumbnail(mediaUrl)
                else
                  Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0xFF2A2A2E), Color(0xFF141416)],
                      ),
                    ),
                    child: Center(
                      child: Icon(
                        isVideo
                            ? Icons.play_circle_fill_rounded
                            : Icons.image_outlined,
                        color: Colors.white70,
                        size: 32,
                      ),
                    ),
                  ),

                // Bottom readability scrim
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: 44,
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.transparent,
                          Colors.black.withOpacity(0.75),
                        ],
                      ),
                    ),
                  ),
                ),

                // Top-right badge: Carousel count or Video icon
                if (isCarousel || isVideo)
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.6),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            isCarousel
                                ? Icons.collections_rounded
                                : Icons.play_arrow_rounded,
                            size: 12,
                            color: Colors.white,
                          ),
                          if (isCarousel) ...[
                            const SizedBox(width: 2),
                            Text(
                              '${post.imageUrls.length}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),

                // Bottom-left timestamp & likes
                Positioned(
                  left: 6,
                  right: 6,
                  bottom: 6,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Text(
                          post.timeAgo,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (!post.isLikesHidden && post.likesCount > 0)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.favorite_rounded,
                              color: Colors.white,
                              size: 10,
                            ),
                            const SizedBox(width: 2),
                            Text(
                              '${post.likesCount}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildThumbnail(String url) {
    if (url.startsWith('http')) {
      return AuthenticatedCachedImage(
        imageUrl: url,
        fit: BoxFit.cover,
        memCacheWidth: 360,
        placeholder: (_, __) => Container(color: const Color(0xFF1C1C1E)),
        errorWidget: (_, __, ___) => const Icon(
          Icons.broken_image_rounded,
          color: Colors.white54,
        ),
      );
    }
    if (kIsWeb) {
      return Image.network(url, fit: BoxFit.cover);
    }
    return Image.file(File(url), fit: BoxFit.cover);
  }
}
