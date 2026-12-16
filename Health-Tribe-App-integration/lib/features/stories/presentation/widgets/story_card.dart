import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/network/authenticated_cached_image.dart';
import 'package:health_tribe_app/core/theme/app_theme.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/features/stories/presentation/widgets/comments_bottom_sheet.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/story_viewer_page.dart';
import 'package:health_tribe_app/features/profile/user_profile_page.dart';
import 'package:health_tribe_app/core/services/share_link_service.dart';
import 'package:flutter_svg/flutter_svg.dart';

class StoryCard extends ConsumerStatefulWidget {
  final StoryPost post;
  final VoidCallback? onTapMedia;
  final VoidCallback? onTapLike;

  const StoryCard({
    super.key,
    required this.post,
    this.onTapMedia,
    this.onTapLike,
  });

  @override
  ConsumerState<StoryCard> createState() => _StoryCardState();
}

class _StoryCardState extends ConsumerState<StoryCard> with SingleTickerProviderStateMixin {
  bool _showHeartOverlay = false;
  bool _isExpanded = false;
  late AnimationController _heartAnimController;
  late Animation<double> _heartScale;

  @override
  void initState() {
    super.initState();
    _heartAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    );
    _heartScale = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 0.0, end: 1.2), weight: 40),
      TweenSequenceItem(tween: Tween(begin: 1.2, end: 1.0), weight: 30),
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.0), weight: 30),
    ]).animate(CurvedAnimation(
      parent: _heartAnimController,
      curve: Curves.easeInOut,
    ));
  }

  @override
  void dispose() {
    _heartAnimController.dispose();
    super.dispose();
  }

  void _handleDoubleTap() {
    if (!widget.post.isLiked) {
      _handleLikePress();
    }
    setState(() {
      _showHeartOverlay = true;
    });
    _heartAnimController.forward(from: 0.0).then((_) {
      setState(() {
        _showHeartOverlay = false;
      });
    });
  }

  void _handleLikePress() {
    if (widget.onTapLike != null) {
      widget.onTapLike!();
      return;
    }
    ref.read(storyProvider.notifier).toggleLike(widget.post.id);
  }

  void _openComments() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => CommentsBottomSheet(postId: widget.post.id),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // Dynamic Discovery supplies external state and callbacks via onTapLike;
    // avoid subscribing to or constructing StoryProvider in that mode.
    final StoryPost post = widget.onTapLike != null
        ? widget.post
        : (ref.watch(
              storyProvider.select((s) {
                for (final p in s.posts) {
                  if (p.id == widget.post.id) return p;
                }
                return null;
              }),
            ) ??
            widget.post);

    return Container(
      margin: const EdgeInsets.only(bottom: 24.0),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceElevated : Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: isDark ? AppColors.darkBorder : AppColors.border,
          width: 0.8,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Section
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => UserProfilePage(
                            userId: post.userId ?? post.id,
                            userName: post.authorName,
                            avatarUrl: post.authorAvatar,
                            location: post.location,
                          ),
                        ),
                      );
                    },
                    child: Row(
                      children: [
                        // User Avatar with Ring
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: LinearGradient(
                              colors: isDark
                                  ? [AppColors.primaryLight, AppColors.accent]
                                  : [AppColors.primary, AppColors.primaryLight],
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(2.0),
                            child: Container(
                              decoration: const BoxDecoration(
                                color: Colors.white,
                                shape: BoxShape.circle,
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(20),
                                child: post.authorAvatar != null && post.authorAvatar!.startsWith('http')
                                    ? AuthenticatedCachedImage(
                                        imageUrl: post.authorAvatar!,
                                        fit: BoxFit.cover,
                                        placeholder: (context, url) => Container(color: Colors.grey[200]),
                                        errorWidget: (context, url, error) => _buildAvatarPlaceholder(post.authorName),
                                      )
                                    : _buildAvatarPlaceholder(post.authorName),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        
                        // User Name and Location
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                post.authorName,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.bold,
                                  color: isDark ? Colors.white : AppColors.textPrimary,
                                ),
                              ),
                              if (post.location != null && post.location!.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Row(
                                  children: [
                                    Icon(
                                      Icons.location_on_rounded,
                                      size: 11,
                                      color: isDark ? AppColors.primaryLight : AppColors.primary,
                                    ),
                                    const SizedBox(width: 2),
                                    Text(
                                      post.location!,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: isDark ? Colors.grey[400] : AppColors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                
                // Time Ago & Follow Button
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      post.timeAgo,
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark ? Colors.grey[500] : AppColors.textMuted,
                      ),
                    ),
                    () {
                      final followState = ref.watch(followProvider);
                      final authState = ref.watch(authProvider);
                      final currentUserId = authState.user?['id']?.toString() ?? authState.profile?['id']?.toString() ?? '';
                      final authorId = post.userId ?? '';
                      final isOwnPost = currentUserId.isNotEmpty && authorId == currentUserId;
                      if (isOwnPost || authorId.isEmpty) return const SizedBox.shrink();

                      final isFollowing = followState.isFollowing(authorId);
                      final isPending = followState.isPending(authorId);

                      return Padding(
                        padding: const EdgeInsets.only(left: 8.0),
                        child: InkWell(
                          onTap: () {
                            ref.read(followProvider.notifier).toggleFollow(
                              authorId,
                              currentUserId: currentUserId,
                              isPrivate: post.isAuthorPrivate,
                            );
                          },
                          borderRadius: BorderRadius.circular(14),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: isFollowing || isPending
                                  ? (isDark ? Colors.grey[800] : const Color(0xFFF0F0F0))
                                  : AppColors.primary,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Text(
                              isPending
                                  ? 'Requested'
                                  : (isFollowing ? 'Following' : 'Follow'),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: isFollowing || isPending
                                    ? (isDark ? Colors.grey[300] : const Color(0xFF666666))
                                    : Colors.white,
                              ),
                            ),
                          ),
                        ),
                      );
                    }(),
                  ],
                ),
              ],
            ),
          ),

          // Main Image (Double Tap to Like, Tap to View Story)
          GestureDetector(
            onDoubleTap: _handleDoubleTap,
            onTap: () {
              if (widget.onTapMedia != null) {
                widget.onTapMedia!();
                return;
              }
              final storyData = ref.read(storyProvider);
              final list = storyData.posts;
              final index = list.indexWhere((p) => p.id == widget.post.id);
              if (index != -1) {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => StoryViewerPage(
                      stories: list,
                      initialIndex: index,
                    ),
                  ),
                );
              } else {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => StoryViewerPage(
                      stories: [post],
                      initialIndex: 0,
                    ),
                  ),
                );
              }
            },
            child: Stack(
              alignment: Alignment.center,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.zero,
                  child: AspectRatio(
                    aspectRatio: 1.1,
                    child: _buildPostImage(post, isDark),
                  ),
                ),
                // Multi-item / Carousel Indicator Badge
                if (post.imageUrls.length > 1)
                  Positioned(
                    top: 12,
                    right: 12,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.65),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.collections_rounded,
                            size: 13,
                            color: Colors.white,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '${post.imageUrls.length}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                // Video Indicator Badge
                if (post.imageUrls.isNotEmpty && StoryPost.isVideoUrl(post.imageUrls.first))
                  Positioned(
                    top: 12,
                    right: post.imageUrls.length > 1 ? 58 : 12,
                    child: Container(
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.65),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.play_arrow_rounded,
                        size: 16,
                        color: Colors.white,
                      ),
                    ),
                  ),
                // Heart Overlay Animation
                if (_showHeartOverlay)
                  AnimatedBuilder(
                    animation: _heartAnimController,
                    builder: (context, child) {
                      return Transform.scale(
                        scale: _heartScale.value,
                        child: Icon(
                          Icons.favorite_rounded,
                          size: 100,
                          color: Colors.white.withOpacity(0.9),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),

          // Action Buttons Bar
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
            child: Row(
              children: [
                // Like Button
                GestureDetector(
                  onTap: _handleLikePress,
                  child: AnimatedScale(
                    scale: post.isLiked ? 1.15 : 1.0,
                    duration: const Duration(milliseconds: 150),
                    child: SvgPicture.asset(
                      post.isLiked
                          ? 'assets/images/stories_red_heart.svg'
                          : 'assets/images/stories_heart.svg',
                      width: 32,
                      height: 32,
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                
                // Comment Button
                GestureDetector(
                  onTap: post.isCommentsDisabled ? null : _openComments,
                  child: Opacity(
                    opacity: post.isCommentsDisabled ? 0.4 : 1.0,
                    child: SvgPicture.asset(
                      'assets/images/stories_comment.svg',
                      width: 32,
                      height: 32,
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                
                // Share Button (Opens native share sheet with story link)
                Builder(
                  builder: (btnCtx) => GestureDetector(
                    onTap: () {
                      final box = btnCtx.findRenderObject() as RenderBox?;
                      final origin = box != null
                          ? box.localToGlobal(Offset.zero) & box.size
                          : null;
                      ShareLinkService.shareStory(
                        storyId: widget.post.id,
                        title: widget.post.caption,
                        sharePositionOrigin: origin,
                      );
                    },
                    child: SvgPicture.asset(
                      'assets/images/stories_share.svg',
                      width: 32,
                      height: 32,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Likes Counter (hidden when author enabled hide_likes)
          if (!post.isLikesHidden)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              child: Text(
                '${post.likesCount} likes',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white : AppColors.textPrimary,
                ),
              ),
            ),

          // Caption Section
          Padding(
            padding: const EdgeInsets.only(left: 16.0, right: 16.0, top: 6.0, bottom: 8.0),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final text = TextSpan(
                  children: [
                    TextSpan(
                      text: '${post.authorName} ',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13.5,
                        color: isDark ? Colors.white : AppColors.textPrimary,
                      ),
                    ),
                    TextSpan(
                      text: post.caption,
                      style: TextStyle(
                        fontSize: 13.5,
                        color: isDark ? Colors.grey[300] : AppColors.textSecondary,
                        height: 1.4,
                      ),
                    ),
                  ],
                );

                // Simple check for overflow to show "more" button
                final tp = TextPainter(
                  text: text,
                  maxLines: 2,
                  textDirection: TextDirection.ltr,
                );
                tp.layout(maxWidth: constraints.maxWidth);

                final isLong = tp.didExceedMaxLines;

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text.rich(
                      text,
                      maxLines: _isExpanded ? null : 2,
                      overflow: _isExpanded ? TextOverflow.visible : TextOverflow.ellipsis,
                    ),
                    if (isLong && !_isExpanded)
                      GestureDetector(
                        onTap: () => setState(() => _isExpanded = true),
                        child: Padding(
                          padding: const EdgeInsets.only(top: 4.0),
                          child: Text(
                            'more',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: isDark ? AppColors.primaryLight : AppColors.primary,
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),

          // View Comments Trigger
          if (!post.isCommentsDisabled &&
              (post.comments.isNotEmpty || (post.commentsCount ?? 0) > 0))
            GestureDetector(
              onTap: _openComments,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 4.0),
                child: Text(
                  'View all ${post.comments.isNotEmpty ? post.comments.length : post.commentsCount} comments',
                  style: TextStyle(
                    fontSize: 13,
                    color: isDark ? Colors.grey[500] : AppColors.textMuted,
                  ),
                ),
              ),
            ),

          const SizedBox(height: 16),
        ],
      ),
    );
  }

  Widget _buildPostImage(StoryPost post, bool isDark) {
    if (post.imageUrls.isEmpty) {
      return Container(
        color: isDark ? Colors.grey[900] : Colors.grey[200],
        child: const Icon(Icons.broken_image_rounded, size: 40),
      );
    }

    final imageUrl = post.imageUrls.first;
    if (StoryPost.isVideoUrl(imageUrl)) {
      return Container(
        color: Colors.black,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Center(
              child: Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: AppColors.primary.withOpacity(0.85),
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.3),
                      blurRadius: 10,
                      spreadRadius: 2,
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.play_arrow_rounded,
                  size: 38,
                  color: Colors.white,
                ),
              ),
            ),
            Positioned(
              bottom: 12,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.6),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Text(
                  'Tap to watch video',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (imageUrl.startsWith('http')) {
      return AuthenticatedCachedImage(
        imageUrl: imageUrl,
        fit: BoxFit.cover,
        placeholder: (context, url) => Container(
          color: isDark ? Colors.grey[900] : Colors.grey[100],
          child: const Center(
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
        errorWidget: (context, url, error) => Container(
          color: isDark ? Colors.grey[900] : Colors.grey[200],
          child: const Icon(Icons.broken_image_rounded, size: 40),
        ),
      );
    }

    if (kIsWeb) {
      return Image.network(
        imageUrl,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) => Container(
          color: isDark ? Colors.grey[900] : Colors.grey[200],
          child: const Icon(Icons.broken_image_rounded, size: 40),
        ),
      );
    }

    return Image.file(
      File(imageUrl),
      fit: BoxFit.cover,
      errorBuilder: (context, error, stackTrace) => Container(
        color: isDark ? Colors.grey[900] : Colors.grey[200],
        child: const Icon(Icons.broken_image_rounded, size: 40),
      ),
    );
  }

  Widget _buildAvatarPlaceholder(String name) {
    final initial = name.isNotEmpty ? name[0].toUpperCase() : 'T';
    return Container(
      color: const Color(0xFFE2E8F0),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: const TextStyle(
          fontWeight: FontWeight.bold,
          color: Color(0xFF475569),
          fontSize: 16,
        ),
      ),
    );
  }
}
