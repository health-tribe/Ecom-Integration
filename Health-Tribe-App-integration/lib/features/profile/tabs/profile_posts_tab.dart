import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/network/authenticated_cached_image.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/create_story_page.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';
import 'package:health_tribe_app/features/profile/post_detail_page.dart';
import 'package:health_tribe_app/core/services/story_media_pipeline.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/story_drafts_page.dart';
import 'package:health_tribe_app/features/profile/widgets/user_mysterious_empty_state.dart';
import 'package:health_tribe_app/features/profile/widgets/video_grid_thumbnail.dart';

class ProfilePostsTab extends ConsumerWidget {
  final List<StoryPost> userPosts;
  final bool isOwner;

  const ProfilePostsTab({
    super.key,
    required this.userPosts,
    this.isOwner = true,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final drafts = isOwner ? ref.watch(storyProvider).drafts : [];
    final bool showDraftsTile = isOwner && drafts.isNotEmpty;

    if (userPosts.isEmpty) {
      if (showDraftsTile) {
        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16.0,
                  vertical: 12.0,
                ),
                child: _buildDraftsBanner(
                  context,
                  drafts.length,
                  isDark: Theme.of(context).brightness == Brightness.dark,
                ),
              ),
              const ProfilePostsEmptyState(),
            ],
          ),
        );
      }
      return SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: isOwner
            ? const ProfilePostsEmptyState()
            : const UserMysteriousEmptyState(),
      );
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final int totalCount = userPosts.length + (showDraftsTile ? 1 : 0);

    return GridView.builder(
      physics: const NeverScrollableScrollPhysics(),
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      itemCount: totalCount,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 1.5,
        mainAxisSpacing: 1.5,
        childAspectRatio: 130.33 / 188.0,
      ),
      itemBuilder: (context, index) {
        if (showDraftsTile && index == 0) {
          final firstDraft = drafts.first;
          final previewPath =
              firstDraft.renderedMediaPath ??
              (firstDraft.originalMediaPaths.isNotEmpty
                  ? firstDraft.originalMediaPaths.first
                  : null);
          return _buildDraftsGridTile(
            context,
            drafts.length,
            previewPath,
            isDark,
          );
        }

        final postIndex = showDraftsTile ? index - 1 : index;
        final post = userPosts[postIndex];
        final mediaUrl = post.imageUrls.isNotEmpty ? post.imageUrls.first : '';
        final isVideo = StoryPost.isVideoUrl(mediaUrl);
        final hasMultipleMedia = post.imageUrls.length > 1;

        final viewsCount = post.likesCount > 0
            ? post.likesCount
            : (post.fireCount > 0 ? post.fireCount : 0);
        final viewsText = _formatViews(viewsCount);

        return GestureDetector(
          onTap: () {
            // Navigate directly to scrollable POST feed starting at tapped item
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) =>
                    PostDetailPage(posts: userPosts, initialIndex: postIndex),
              ),
            );
          },
          child: Container(
            color: isDark ? const Color(0xFF1E1E1E) : Colors.grey.shade200,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (mediaUrl.isNotEmpty)
                  isVideo
                      ? VideoGridThumbnail(videoUrl: mediaUrl, isDark: isDark)
                      : _ProfileGridImage(url: mediaUrl, isDark: isDark)
                else
                  Container(
                    color: isDark ? Colors.grey.shade900 : Colors.grey.shade300,
                    child: const Icon(
                      Icons.image_outlined,
                      color: Colors.grey,
                      size: 24,
                    ),
                  ),

                // Top-Right indicator badge (Multi-photo layered icon or Video icon)
                if (hasMultipleMedia || isVideo)
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Container(
                      padding: const EdgeInsets.all(3.5),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.55),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Icon(
                        hasMultipleMedia
                            ? Icons.collections_rounded
                            : Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 14,
                      ),
                    ),
                  ),

                // Bottom gradient for view count readability
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: 44,
                  child: Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [Color(0x7F000000), Color(0x00000000)],
                      ),
                    ),
                  ),
                ),

                // Bottom-Left View Count Badge with Eye Icon
                Positioned(
                  left: 8,
                  bottom: 8,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.visibility_rounded,
                        color: Colors.white,
                        size: 14,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        viewsText,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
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

  Widget _buildDraftsGridTile(
    BuildContext context,
    int count,
    String? previewPath,
    bool isDark,
  ) {
    final bool fileExists =
        previewPath != null && File(previewPath).existsSync();

    return GestureDetector(
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const StoryDraftsPage()),
        );
      },
      child: Container(
        color: isDark ? const Color(0xFF2C2C2C) : Colors.grey.shade300,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (fileExists && !StoryMediaPipeline.isVideoFile(previewPath))
              Image.file(
                File(previewPath),
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              ),
            Container(color: Colors.black.withOpacity(0.55)),
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.drafts_rounded,
                    color: Colors.white,
                    size: 28,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Drafts ($count)',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      letterSpacing: -0.2,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDraftsBanner(
    BuildContext context,
    int count, {
    required bool isDark,
  }) {
    return InkWell(
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const StoryDraftsPage()),
        );
      },
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isDark ? Colors.white10 : Colors.grey.shade200,
          ),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFF14AE5C).withOpacity(0.15),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.drafts_rounded,
                color: Color(0xFF14AE5C),
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'You have $count drafted story${count > 1 ? 's' : ''}',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                      color: isDark ? Colors.white : const Color(0xFF242424),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Tap to view and finish posting',
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark ? Colors.white60 : Colors.grey.shade600,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.arrow_forward_ios_rounded,
              size: 14,
              color: isDark ? Colors.white38 : Colors.grey.shade400,
            ),
          ],
        ),
      ),
    );
  }

  String _formatViews(int count) {
    if (count >= 1000000) {
      return '${(count / 1000000).toStringAsFixed(1).replaceAll('.0', '')}M';
    } else if (count >= 1000) {
      return '${(count / 1000).toStringAsFixed(1).replaceAll('.0', '')}k';
    }
    return count.toString();
  }
}

/// Keeps the resolution future stable across grid rebuilds and only sends
/// an access token to the application's own story asset endpoint.
class _ProfileGridImage extends StatelessWidget {
  final String url;
  final bool isDark;

  const _ProfileGridImage({required this.url, required this.isDark});

  @override
  Widget build(BuildContext context) {
    final source = url;
    if (!source.startsWith('http')) {
      return Image.file(
        File(source),
        fit: BoxFit.cover,
        cacheWidth: 400,
        cacheHeight: 600,
        errorBuilder: (_, __, ___) => _brokenImage(isDark),
      );
    }

    return AuthenticatedCachedImage(
      imageUrl: source,
      fit: BoxFit.cover,
      memCacheWidth: 400,
      memCacheHeight: 600,
      maxWidthDiskCache: 600,
      maxHeightDiskCache: 900,
      placeholder: (_, __) => Container(
        color: isDark ? Colors.grey.shade900 : Colors.grey.shade200,
      ),
      errorWidget: (_, __, error) {
        debugPrint('[ProfilePostsTab] Image request failed: $error');
        return _brokenImage(isDark);
      },
    );
  }

  Widget _brokenImage(bool isDark) => Container(
    color: isDark ? Colors.grey.shade900 : Colors.grey.shade300,
    child: const Icon(Icons.broken_image_rounded, color: Colors.grey, size: 24),
  );
}

class ProfilePostsEmptyState extends StatelessWidget {
  const ProfilePostsEmptyState({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 60.0, bottom: 32.0),
      child: Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: 210,
          height: 218,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              SvgPicture.asset(
                'assets/images/profile_post_empty_emoji.svg',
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
              const Text(
                'Every story is worth sharing\nstart with yours.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFF585858),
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
                  'Share',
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
