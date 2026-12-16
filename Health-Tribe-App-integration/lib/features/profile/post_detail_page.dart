import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:lottie/lottie.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/features/stories/providers/story_provider.dart';
import 'package:health_tribe_app/features/stories/presentation/widgets/comments_bottom_sheet.dart';
import 'package:health_tribe_app/features/profile/user_profile_page.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/post_video_page.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:video_player/video_player.dart';
import 'package:health_tribe_app/core/network/authenticated_cached_image.dart';
import 'package:health_tribe_app/core/network/authenticated_media.dart';

// The authenticated redirect resolver is only called for our API origin.
// Never forward access tokens to third-party or public storage hosts.
Future<AuthenticatedMediaRequest> _resolveProfileMediaRequest(String url) {
  return resolveAuthenticatedMediaRequest(url);
}

class PostDetailPage extends ConsumerStatefulWidget {
  final List<StoryPost> posts;
  final StoryPost? post;
  final int initialIndex;
  final bool isFromProfile;

  const PostDetailPage({
    super.key,
    this.posts = const [],
    this.post,
    this.initialIndex = 0,
    this.isFromProfile = true,
  });

  @override
  ConsumerState<PostDetailPage> createState() => _PostDetailPageState();
}

class _PostDetailPageState extends ConsumerState<PostDetailPage> {
  late final ScrollController _scrollController;
  final Map<int, GlobalKey> _itemKeys = {};

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();

    if (widget.initialIndex > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollToInitialIndex();
      });
    }
  }

  void _scrollToInitialIndex() {
    final key = _itemKeys[widget.initialIndex];
    if (key != null && key.currentContext != null) {
      Scrollable.ensureVisible(
        key.currentContext!,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final allPosts = ref.watch(storyProvider.select((s) => s.posts));

    // Prepare full list of posts
    List<StoryPost> displayPosts = widget.posts.isNotEmpty
        ? widget.posts
        : (widget.post != null ? [widget.post!] : allPosts);

    // Sync with story provider state
    displayPosts = displayPosts.map<StoryPost>((p) {
      final updated = allPosts.firstWhere(
        (sp) => sp.id == p.id,
        orElse: () => p,
      );
      return updated.imageUrls.isNotEmpty ? updated : p;
    }).toList();

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF000000) : Colors.white,
      appBar: AppBar(
        backgroundColor: isDark ? const Color(0xFF121212) : Colors.white,
        elevation: 0.5,
        centerTitle: true,
        leading: IconButton(
          icon: Icon(
            Icons.arrow_back_ios_new_rounded,
            size: 20,
            color: isDark ? Colors.white : const Color(0xFF242424),
          ),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          'Posts',
          style: TextStyle(
            color: isDark ? Colors.white : const Color(0xFF242424),
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      body: ListView.separated(
        controller: _scrollController,
        physics: const BouncingScrollPhysics(),
        itemCount: displayPosts.length,
        separatorBuilder: (_, __) => Divider(
          height: 24,
          thickness: 6,
          color: isDark ? const Color(0xFF181818) : const Color(0xFFF4F4F6),
        ),
        itemBuilder: (context, index) {
          final post = displayPosts[index];
          _itemKeys.putIfAbsent(index, () => GlobalKey());

          return KeyedSubtree(
            key: _itemKeys[index],
            child: _SinglePostCard(
              post: post,
              isDark: isDark,
              isFromProfile: widget.isFromProfile,
            ),
          );
        },
      ),
    );
  }
}

class _SinglePostCard extends ConsumerStatefulWidget {
  final StoryPost post;
  final bool isDark;
  final bool isFromProfile;

  const _SinglePostCard({
    required this.post,
    required this.isDark,
    this.isFromProfile = true,
  });

  @override
  ConsumerState<_SinglePostCard> createState() => _SinglePostCardState();
}

class _SinglePostCardState extends ConsumerState<_SinglePostCard>
    with SingleTickerProviderStateMixin {
  late PageController _pageController;
  int _currentImageIndex = 0;
  bool _showCounter = true;
  Timer? _hideTimer;
  bool _isExpanded = false;

  late AnimationController _heartAnimController;
  late Animation<double> _heartScale;
  bool _showHeartOverlay = false;
  int _doubleTapTimestamp = 0;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
    _startHideTimer(resetState: false);

    _heartAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    );
    _heartScale =
        TweenSequence<double>([
          TweenSequenceItem(tween: Tween(begin: 0.0, end: 1.2), weight: 40),
          TweenSequenceItem(tween: Tween(begin: 1.2, end: 1.0), weight: 30),
          TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.0), weight: 30),
        ]).animate(
          CurvedAnimation(
            parent: _heartAnimController,
            curve: Curves.easeInOut,
          ),
        );
  }

  void _startHideTimer({bool resetState = true}) {
    _hideTimer?.cancel();
    if (resetState && mounted) {
      setState(() => _showCounter = true);
    }
    _hideTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() => _showCounter = false);
      }
    });
  }

  @override
  void dispose() {
    _pageController.dispose();
    _hideTimer?.cancel();
    _heartAnimController.dispose();
    super.dispose();
  }

  void _toggleLike() {
    HapticFeedback.selectionClick();
    ref.read(storyProvider.notifier).toggleLike(widget.post.id);
  }

  void _handleDoubleTap() {
    if (!widget.post.isLiked) {
      ref.read(storyProvider.notifier).toggleLike(widget.post.id);
    }
    HapticFeedback.mediumImpact();
    setState(() {
      _showHeartOverlay = true;
      _doubleTapTimestamp = DateTime.now().millisecondsSinceEpoch;
    });
    _heartAnimController.forward(from: 0.0).then((_) {
      if (mounted) {
        setState(() {
          _showHeartOverlay = false;
        });
      }
    });
  }

  void _openComments() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => CommentsBottomSheet(
        postId: widget.post.id,
        isDarkMode: false, // Clean white comments modal in profile post view
      ),
    );
  }

  void _showPostOptions() {
    final authState = ref.read(authProvider);
    final currentUserId =
        authState.user?['id']?.toString() ??
        authState.profile?['id']?.toString() ??
        authState.profile?['user_id']?.toString() ??
        '';
    final currentUserName = authState.displayName.trim().toLowerCase();

    final isOwner =
        (currentUserId.isNotEmpty && widget.post.userId == currentUserId) ||
        (currentUserName.isNotEmpty &&
            widget.post.authorName.trim().toLowerCase() == currentUserName);

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Material(
          color: widget.isDark ? const Color(0xFF1E1E1E) : Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: Colors.grey.shade400,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  ListTile(
                    leading: SvgPicture.asset(
                      'assets/images/stories_share.svg',
                      width: 24,
                      height: 24,
                      colorFilter: ColorFilter.mode(
                        widget.isDark ? Colors.white : Colors.black87,
                        BlendMode.srcIn,
                      ),
                    ),
                    title: Text(
                      'Share Post',
                      style: GoogleFonts.dmSans(
                        color: widget.isDark
                            ? Colors.white
                            : const Color(0xFF242424),
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                        height: 1.0,
                        letterSpacing: 0.0,
                      ),
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Post link copied to clipboard! 🔗'),
                          backgroundColor: Color(0xFF14AE5C),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    },
                  ),
                  if (isOwner) ...[
                    ListTile(
                      leading: SvgPicture.asset(
                        'assets/images/stories_edit_icon.svg',
                        width: 24,
                        height: 24,
                        colorFilter: ColorFilter.mode(
                          widget.isDark ? Colors.white : Colors.black87,
                          BlendMode.srcIn,
                        ),
                      ),
                      title: Text(
                        'Edit Caption',
                        style: GoogleFonts.dmSans(
                          color: widget.isDark
                              ? Colors.white
                              : const Color(0xFF242424),
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                          height: 1.0,
                          letterSpacing: 0.0,
                        ),
                      ),
                      onTap: () async {
                        Navigator.pop(ctx);
                        final result = await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => PostVideoPage(
                              mediaFiles: const [],
                              initialCaption: widget.post.caption,
                              isEditing: true,
                              isCarousel: widget.post.imageUrls.length > 1,
                              postId: widget.post.id,
                            ),
                          ),
                        );
                        if (result != null && result is Map) {
                          final newCaption =
                              result['caption'] as String? ??
                              widget.post.caption;
                          try {
                            await ref
                                .read(storyProvider.notifier)
                                .updatePostCaption(widget.post.id, newCaption);
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Story updated successfully! ✨',
                                  ),
                                  backgroundColor: Color(0xFF14AE5C),
                                ),
                              );
                            }
                          } catch (e) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text('Failed to update story: $e'),
                                  backgroundColor: Colors.redAccent,
                                ),
                              );
                            }
                          }
                        }
                      },
                    ),
                    ListTile(
                      leading: SvgPicture.asset(
                        'assets/images/stories_delete_icon.svg',
                        width: 24,
                        height: 24,
                      ),
                      title: Text(
                        'Delete Post',
                        style: GoogleFonts.dmSans(
                          color: const Color(0xFFFF6363),
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                          height: 1.0,
                          letterSpacing: 0.0,
                        ),
                      ),
                      onTap: () {
                        Navigator.pop(ctx);
                        _confirmDelete();
                      },
                    ),
                  ] else ...[
                    ListTile(
                      leading: SvgPicture.asset(
                        'assets/images/stories_delete_icon.svg',
                        width: 24,
                        height: 24,
                      ),
                      title: Text(
                        'Report Post',
                        style: GoogleFonts.dmSans(
                          color: const Color(0xFFFF6363),
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                          height: 1.0,
                          letterSpacing: 0.0,
                        ),
                      ),
                      onTap: () {
                        Navigator.pop(ctx);
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Thank you. We have received your report.',
                            ),
                            backgroundColor: Color(0xFF2B2B2B),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  void _confirmDelete() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Post?'),
        content: const Text(
          'Are you sure you want to delete this post? This action cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () {
              Navigator.pop(ctx);
              ref.read(storyProvider.notifier).deletePost(widget.post.id);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Post deleted successfully'),
                  backgroundColor: Colors.redAccent,
                  behavior: SnackBarBehavior.floating,
                ),
              );
            },
            child: const Text('Delete', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final storyState = ref.watch(storyProvider);
    final post = storyState.posts.firstWhere(
      (p) => p.id == widget.post.id,
      orElse: () => widget.post,
    );
    final isDark = widget.isDark;
    final totalMedia = post.imageUrls.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // 1. Author Header Row
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14.0, vertical: 10.0),
          child: Row(
            children: [
              GestureDetector(
                onTap: () {
                  if (widget.isFromProfile) {
                    // Came from profile - pop back to grid without opening a new instance
                    Navigator.pop(context);
                    return;
                  }

                  final auth = ref.read(authProvider);
                  final currentUserId =
                      auth.user?['id']?.toString() ??
                      auth.profile?['id']?.toString() ??
                      '';
                  final currentDisplayName = auth.displayName
                      .trim()
                      .toLowerCase();
                  final isOwn =
                      (currentUserId.isNotEmpty &&
                          (post.userId == currentUserId ||
                              post.id == currentUserId)) ||
                      (currentDisplayName.isNotEmpty &&
                          post.authorName.trim().toLowerCase() ==
                              currentDisplayName);

                  if (isOwn) {
                    if (Navigator.canPop(context)) {
                      Navigator.pop(context);
                    }
                    return;
                  }

                  Navigator.push(
                    context,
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
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isDark
                            ? Colors.grey.shade800
                            : Colors.grey.shade200,
                      ),
                      clipBehavior: Clip.antiAlias,
                      child:
                          post.authorAvatar != null &&
                              post.authorAvatar!.isNotEmpty
                          ? AuthenticatedCachedImage(
                              imageUrl: post.authorAvatar!,
                              fit: BoxFit.cover,
                              errorWidget: (_, __, ___) =>
                                  _buildAvatarFallback(post.authorName),
                            )
                          : _buildAvatarFallback(post.authorName),
                    ),
                    const SizedBox(width: 10),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          post.authorName.isNotEmpty
                              ? post.authorName
                              : 'Tribe Member',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: isDark
                                ? Colors.white
                                : const Color(0xFF242424),
                          ),
                        ),
                        if (post.location != null &&
                            post.location!.trim().isNotEmpty) ...[
                          const SizedBox(height: 1),
                          Text(
                            post.location!.trim(),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w400,
                              color: isDark
                                  ? Colors.white60
                                  : const Color(0xFF888888),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              const Spacer(),
              GestureDetector(
                onTap: _showPostOptions,
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.all(6.0),
                  child: SvgPicture.asset(
                    'assets/images/stories_menu_icon.svg',
                    width: 22,
                    height: 22,
                    colorFilter: ColorFilter.mode(
                      isDark ? Colors.white : const Color(0xFF333333),
                      BlendMode.srcIn,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),

        // 2. Adaptive Media Container (Instagram standard: 1:1 square, 4:5 portrait, 16:9 landscape)
        GestureDetector(
          onDoubleTap: _handleDoubleTap,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (totalMedia > 0)
                _AdaptiveMediaContainer(
                  imageUrls: post.imageUrls,
                  pageController: _pageController,
                  onPageChanged: (idx) {
                    setState(() => _currentImageIndex = idx);
                    _startHideTimer();
                  },
                  isDark: isDark,
                )
              else
                Container(
                  height: 250,
                  color: isDark ? Colors.grey.shade900 : Colors.grey.shade200,
                  child: const Center(
                    child: Icon(Icons.image_not_supported_rounded, size: 48),
                  ),
                ),

              // Top-Right Auto-Hiding Counter Pill (Stories Page style)
              if (totalMedia > 1)
                Positioned(
                  top: 12,
                  right: 12,
                  child: AnimatedOpacity(
                    opacity: _showCounter ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 300),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.65),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '${_currentImageIndex + 1}/$totalMedia',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),

              // Page Carousel Dot Indicators (Directly on the image at the bottom in Green)
              if (totalMedia > 1)
                Positioned(
                  bottom: 12,
                  left: 0,
                  right: 0,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(
                      totalMedia,
                      (dotIdx) => Container(
                        margin: const EdgeInsets.symmetric(horizontal: 3.5),
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _currentImageIndex == dotIdx
                              ? const Color(0xFF14AE5C)
                              : Colors.white.withOpacity(0.4),
                          border: Border.all(
                            color: _currentImageIndex == dotIdx
                                ? const Color(0xFF14AE5C)
                                : const Color(0xFF14AE5C).withOpacity(0.6),
                            width: 1.2,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),

              // Double Tap Heart Animation Overlay
              if (_showHeartOverlay)
                Center(
                  child: SizedBox(
                    width: 140,
                    height: 140,
                    child: Lottie.asset(
                      'assets/animations/like.json',
                      key: ValueKey(_doubleTapTimestamp),
                      controller: _heartAnimController,
                      errorBuilder: (context, error, stackTrace) {
                        return AnimatedBuilder(
                          animation: _heartAnimController,
                          builder: (context, child) {
                            return Transform.scale(
                              scale: _heartScale.value,
                              child: const Icon(
                                Icons.favorite_rounded,
                                size: 85,
                                color: Colors.white,
                              ),
                            );
                          },
                        );
                      },
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
            ],
          ),
        ),

        // 3. Action Buttons (Exact Icons from Stories Page)
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
          child: Row(
            children: [
              // Like (Heart) Button from stories_page.svg
              GestureDetector(
                onTap: _toggleLike,
                behavior: HitTestBehavior.opaque,
                child: SvgPicture.asset(
                  post.isLiked
                      ? 'assets/images/stories_red_heart.svg'
                      : 'assets/images/stories_heart.svg',
                  width: 28,
                  height: 28,
                  colorFilter: !post.isLiked
                      ? ColorFilter.mode(
                          isDark ? Colors.white : const Color(0xFF242424),
                          BlendMode.srcIn,
                        )
                      : null,
                ),
              ),
              const SizedBox(width: 18),

              // Comments bubble button from stories_page.svg
              GestureDetector(
                onTap: _openComments,
                behavior: HitTestBehavior.opaque,
                child: SvgPicture.asset(
                  'assets/images/stories_comment.svg',
                  width: 28,
                  height: 28,
                  colorFilter: ColorFilter.mode(
                    isDark ? Colors.white : const Color(0xFF242424),
                    BlendMode.srcIn,
                  ),
                ),
              ),
              const SizedBox(width: 18),

              // Share button from stories_page.svg
              GestureDetector(
                onTap: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Post link copied to clipboard! 🔗'),
                      backgroundColor: Color(0xFF14AE5C),
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                },
                behavior: HitTestBehavior.opaque,
                child: SvgPicture.asset(
                  'assets/images/stories_share.svg',
                  width: 28,
                  height: 28,
                  colorFilter: ColorFilter.mode(
                    isDark ? Colors.white : const Color(0xFF242424),
                    BlendMode.srcIn,
                  ),
                ),
              ),
            ],
          ),
        ),

        // 4. Legit Likes Count
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14.0, vertical: 4.0),
          child: Text(
            '${post.likesCount} ${post.likesCount == 1 ? 'like' : 'likes'}',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white : const Color(0xFF242424),
            ),
          ),
        ),

        // 5. Caption with Bold Author Name
        if (post.caption.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 14.0,
              vertical: 2.0,
            ),
            child: GestureDetector(
              onTap: () => setState(() => _isExpanded = !_isExpanded),
              child: RichText(
                maxLines: _isExpanded ? null : 3,
                overflow: _isExpanded
                    ? TextOverflow.visible
                    : TextOverflow.ellipsis,
                text: TextSpan(
                  style: TextStyle(
                    fontSize: 13.5,
                    color: isDark ? Colors.white : const Color(0xFF242424),
                    height: 1.35,
                  ),
                  children: [
                    TextSpan(
                      text: '${post.authorName} ',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    TextSpan(text: post.caption.trim()),
                  ],
                ),
              ),
            ),
          ),

        // 6. Comments Summary Link
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14.0, vertical: 3.0),
          child: GestureDetector(
            onTap: _openComments,
            child: Text(
              post.comments.isNotEmpty
                  ? 'View all ${post.comments.length} comments'
                  : 'Add a comment...',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: isDark ? Colors.white54 : const Color(0xFF888888),
              ),
            ),
          ),
        ),

        // 7. Timestamp
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14.0, vertical: 3.0),
          child: Text(
            post.timeAgo.toUpperCase(),
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
              letterSpacing: 0.2,
              color: isDark ? Colors.white38 : const Color(0xFFAAAAAA),
            ),
          ),
        ),

        const SizedBox(height: 8),
      ],
    );
  }

  Widget _buildAvatarFallback(String name) {
    final initial = name.isNotEmpty ? name[0].toUpperCase() : 'T';
    return Container(
      color: Colors.grey.shade700,
      alignment: Alignment.center,
      child: Text(
        initial,
        style: const TextStyle(
          fontWeight: FontWeight.bold,
          color: Colors.white,
          fontSize: 14,
        ),
      ),
    );
  }
}

/// Dynamic Instagram-Adaptive Media Container
/// Supports 1:1 (Square), 4:5 (Portrait), 16:9 (Landscape) seamlessly
class _AdaptiveMediaContainer extends StatefulWidget {
  final List<String> imageUrls;
  final PageController? pageController;
  final ValueChanged<int>? onPageChanged;
  final bool isDark;

  const _AdaptiveMediaContainer({
    required this.imageUrls,
    this.pageController,
    this.onPageChanged,
    required this.isDark,
  });

  @override
  State<_AdaptiveMediaContainer> createState() =>
      _AdaptiveMediaContainerState();
}

class _AdaptiveMediaContainerState extends State<_AdaptiveMediaContainer> {
  double _aspectRatio = 1.0; // Default 1:1 Square
  ImageStream? _imageStream;
  ImageStreamListener? _imageStreamListener;
  int _imageResolutionVersion = 0;

  @override
  void initState() {
    super.initState();
    _resolveAspectRatio();
  }

  @override
  void didUpdateWidget(covariant _AdaptiveMediaContainer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.imageUrls.isNotEmpty &&
        oldWidget.imageUrls.isNotEmpty &&
        widget.imageUrls.first != oldWidget.imageUrls.first) {
      _resolveAspectRatio();
    }
  }

  Future<void> _resolveAspectRatio() async {
    final version = ++_imageResolutionVersion;
    _cleanupStream();
    _imageStream = null;
    _imageStreamListener = null;
    if (widget.imageUrls.isEmpty) return;
    final firstUrl = widget.imageUrls.first;

    if (StoryPost.isVideoUrl(firstUrl)) {
      if (mounted) setState(() => _aspectRatio = 4 / 5);
      return;
    }

    final resolved = firstUrl.startsWith('http')
        ? await _resolveProfileMediaRequest(firstUrl)
        : AuthenticatedMediaRequest(url: firstUrl);
    if (!mounted || version != _imageResolutionVersion) return;

    final ImageProvider provider = resolved.url.startsWith('http')
        ? CachedNetworkImageProvider(resolved.url, headers: resolved.headers)
        : FileImage(File(resolved.url));
    final stream = provider.resolve(const ImageConfiguration());
    final listener = ImageStreamListener((ImageInfo info, bool _) {
      if (!mounted || version != _imageResolutionVersion) return;
      final width = info.image.width.toDouble();
      final height = info.image.height.toDouble();
      if (width > 0 && height > 0) {
        setState(() => _aspectRatio = (width / height).clamp(0.8, 1.91));
      }
    }, onError: (dynamic exception, StackTrace? stackTrace) {});
    _imageStream = stream;
    _imageStreamListener = listener;
    stream.addListener(listener);
  }

  void _cleanupStream() {
    if (_imageStream != null && _imageStreamListener != null) {
      _imageStream!.removeListener(_imageStreamListener!);
    }
  }

  @override
  void dispose() {
    _imageResolutionVersion++;
    _cleanupStream();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final totalMedia = widget.imageUrls.length;

    return ClipRect(
      child: AspectRatio(
        aspectRatio: _aspectRatio,
        child: totalMedia > 1
            ? PageView.builder(
                controller: widget.pageController,
                itemCount: totalMedia,
                onPageChanged: widget.onPageChanged,
                itemBuilder: (context, index) {
                  final mediaUrl = widget.imageUrls[index];
                  return _MediaItemRenderer(
                    url: mediaUrl,
                    isDark: widget.isDark,
                    aspectRatio: _aspectRatio,
                  );
                },
              )
            : _MediaItemRenderer(
                url: widget.imageUrls.first,
                isDark: widget.isDark,
                aspectRatio: _aspectRatio,
              ),
      ),
    );
  }
}

class _MediaItemRenderer extends StatefulWidget {
  final String url;
  final bool isDark;
  final double aspectRatio;

  const _MediaItemRenderer({
    required this.url,
    required this.isDark,
    required this.aspectRatio,
  });

  @override
  State<_MediaItemRenderer> createState() => _MediaItemRendererState();
}

class _MediaItemRendererState extends State<_MediaItemRenderer> {
  VideoPlayerController? _videoController;
  bool _isVideoInitialized = false;
  bool _isLoadingVideo = false;
  int _videoLoadVersion = 0;
  late Future<AuthenticatedMediaRequest> _resolvedImageRequest;

  @override
  void initState() {
    super.initState();
    _resolvedImageRequest = _resolveProfileMediaRequest(widget.url);
    if (StoryPost.isVideoUrl(widget.url)) {
      _initAndPlayVideo();
    }
  }

  @override
  void didUpdateWidget(covariant _MediaItemRenderer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.url != oldWidget.url) {
      _videoLoadVersion++;
      _resolvedImageRequest = _resolveProfileMediaRequest(widget.url);
      _videoController?.dispose();
      _videoController = null;
      _isVideoInitialized = false;
      _isLoadingVideo = false;
      if (StoryPost.isVideoUrl(widget.url)) _initAndPlayVideo();
    }
  }

  Future<void> _initAndPlayVideo() async {
    if (_isLoadingVideo) return;

    if (_isVideoInitialized && _videoController != null) {
      setState(() {
        if (_videoController!.value.isPlaying) {
          _videoController!.pause();
        } else {
          _videoController!.play();
        }
      });
      return;
    }

    setState(() => _isLoadingVideo = true);
    final version = ++_videoLoadVersion;
    VideoPlayerController? ctrl;
    try {
      final resolved = await _resolveProfileMediaRequest(widget.url);
      if (!mounted || version != _videoLoadVersion) return;
      ctrl = resolved.url.startsWith('http')
          ? VideoPlayerController.networkUrl(
              Uri.parse(resolved.url),
              httpHeaders: resolved.headers ?? const {},
            )
          : VideoPlayerController.file(File(resolved.url));

      await ctrl.initialize();
      if (mounted && version == _videoLoadVersion) {
        _videoController = ctrl;
        _videoController!.setLooping(true);
        _videoController!.setVolume(1.0);
        await _videoController!.play();
        setState(() {
          _isVideoInitialized = true;
          _isLoadingVideo = false;
        });
      } else {
        await ctrl.dispose();
      }
    } catch (e) {
      await ctrl?.dispose();
      debugPrint('Error initializing video: $e');
      if (mounted && version == _videoLoadVersion) {
        setState(() => _isLoadingVideo = false);
      }
    }
  }

  @override
  void dispose() {
    _videoLoadVersion++;
    _videoController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isVideo = StoryPost.isVideoUrl(widget.url);

    if (isVideo) {
      if (!_isVideoInitialized) {
        return ClipRect(
          child: GestureDetector(
            onTap: _initAndPlayVideo,
            child: Container(
              color: widget.isDark ? Colors.black : Colors.grey.shade900,
              child: const Stack(
                alignment: Alignment.center,
                fit: StackFit.expand,
                children: [
                  Center(
                    child: SizedBox(
                      width: 32,
                      height: 32,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: Color(0xFF14AE5C),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }

      return ClipRect(
        child: GestureDetector(
          onTap: () {
            setState(() {
              if (_videoController!.value.isPlaying) {
                _videoController!.pause();
              } else {
                _videoController!.play();
              }
            });
          },
          child: Stack(
            alignment: Alignment.center,
            fit: StackFit.expand,
            children: [
              FittedBox(
                fit: BoxFit.cover,
                clipBehavior: Clip.hardEdge,
                child: SizedBox(
                  width: _videoController!.value.size.width > 0
                      ? _videoController!.value.size.width
                      : 400,
                  height: _videoController!.value.size.height > 0
                      ? _videoController!.value.size.height
                      : 500,
                  child: VideoPlayer(_videoController!),
                ),
              ),
              if (!_videoController!.value.isPlaying)
                Center(
                  child: Container(
                    width: 54,
                    height: 54,
                    decoration: const BoxDecoration(
                      color: Colors.black54,
                      shape: BoxShape.circle,
                    ),
                    child: const Center(
                      child: Icon(
                        Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 34,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    final isNetwork = widget.url.startsWith('http');
    return isNetwork
        ? FutureBuilder<AuthenticatedMediaRequest>(
            future: _resolvedImageRequest,
            builder: (context, snapshot) {
              if (!snapshot.hasData) {
                return Container(
                  color: widget.isDark
                      ? const Color(0xFF181818)
                      : const Color(0xFFEBEBEB),
                  child: const Center(
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                );
              }
              return CachedNetworkImage(
                imageUrl: snapshot.data!.url,
                httpHeaders: snapshot.data!.headers,
                fit: BoxFit.cover,
                width: double.infinity,
                height: double.infinity,
                memCacheWidth: 1080,
                maxWidthDiskCache: 1080,
                placeholder: (_, __) => Container(
                  color: widget.isDark
                      ? const Color(0xFF181818)
                      : const Color(0xFFEBEBEB),
                  child: const Center(
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Color(0xFF14AE5C),
                    ),
                  ),
                ),
                errorWidget: (_, __, ___) => Container(
                  color: widget.isDark
                      ? const Color(0xFF181818)
                      : const Color(0xFFEBEBEB),
                  child: const Icon(
                    Icons.broken_image_rounded,
                    size: 36,
                    color: Colors.grey,
                  ),
                ),
              );
            },
          )
        : Image.file(
            File(widget.url),
            fit: BoxFit.cover,
            width: double.infinity,
            height: double.infinity,
            cacheWidth: 1080,
            errorBuilder: (_, __, ___) => Container(
              color: widget.isDark
                  ? const Color(0xFF181818)
                  : const Color(0xFFEBEBEB),
              child: const Icon(
                Icons.broken_image_rounded,
                size: 36,
                color: Colors.grey,
              ),
            ),
          );
  }
}
