import 'dart:io';
import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/network/authenticated_cached_image.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';
import 'package:health_tribe_app/features/profile/widgets/video_grid_thumbnail.dart';

class ProfileMediaBox extends StatelessWidget {
  final StoryPost post;
  final VoidCallback onTap;

  const ProfileMediaBox({
    super.key,
    required this.post,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final mediaUrl = post.imageUrls.isNotEmpty ? post.imageUrls.first : '';
    final isVideo = StoryPost.isVideoUrl(mediaUrl);
    final hasMultipleMedia = post.imageUrls.length > 1;

    final viewsCount = post.likesCount > 0
        ? post.likesCount
        : (post.fireCount > 0 ? post.fireCount : 0);
    final viewsText = _formatViews(viewsCount);

    return GestureDetector(
      onTap: onTap,
      child: Container(
        color: const Color(0xFF1E1E1E),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Media Content (Image or Video preview)
            if (mediaUrl.isNotEmpty)
              isVideo
                  ? VideoGridThumbnail(
                      videoUrl: mediaUrl,
                      isDark: true,
                    )
                  : _buildMediaImage(mediaUrl)
            else
              Container(
                color: const Color(0xFF2B2B2B),
                child: const Center(
                  child: Icon(
                    Icons.image_outlined,
                    color: Colors.white38,
                    size: 36,
                  ),
                ),
              ),

            // Top-Right Icon (Multi-photo layered icon or Reel/Video icon)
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

            // Subtle gradient at bottom for view count readability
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
                    colors: [
                      Color(0x7F000000),
                      Color(0x00000000),
                    ],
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
  }

  Widget _buildMediaImage(String url) {
    if (url.startsWith('http')) {
      return AuthenticatedCachedImage(
        imageUrl: url,
        fit: BoxFit.cover,
        memCacheWidth: 400,
        memCacheHeight: 600,
        maxWidthDiskCache: 600,
        maxHeightDiskCache: 900,
        placeholder: (_, __) => Container(
          color: const Color(0xFF242424),
          child: const Center(
            child: SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Color(0xFF14AE5C),
              ),
            ),
          ),
        ),
        errorWidget: (_, __, ___) => Container(
          color: const Color(0xFF242424),
          child: const Center(
            child: Icon(
              Icons.broken_image_rounded,
              color: Colors.white38,
              size: 28,
            ),
          ),
        ),
      );
    } else {
      return Image.file(
        File(url),
        fit: BoxFit.cover,
        cacheWidth: 400,
        cacheHeight: 600,
        errorBuilder: (_, __, ___) => Container(
          color: const Color(0xFF242424),
          child: const Center(
            child: Icon(
              Icons.broken_image_rounded,
              color: Colors.white38,
              size: 28,
            ),
          ),
        ),
      );
    }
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
