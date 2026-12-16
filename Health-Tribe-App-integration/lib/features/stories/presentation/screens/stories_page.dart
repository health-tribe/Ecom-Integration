import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:health_tribe_app/core/network/authenticated_cached_image.dart';
import 'package:health_tribe_app/core/network/authenticated_media.dart';
import 'package:health_tribe_app/core/services/media_cache_manager.dart';
import 'package:health_tribe_app/core/storage/token_vault.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:video_player/video_player.dart';
import 'package:health_tribe_app/core/theme/app_theme.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/features/stories/providers/story_provider.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/create_story_page.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/post_video_page.dart';
import 'package:health_tribe_app/features/stories/presentation/widgets/challenge_details_drawer.dart';
import 'package:health_tribe_app/features/stories/presentation/widgets/comments_bottom_sheet.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';
import 'package:health_tribe_app/features/profile/user_profile_page.dart';
import 'package:health_tribe_app/features/community/presentation/screens/followers_following_page.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lottie/lottie.dart';
import 'package:health_tribe_app/main.dart' show routeObserver;
import 'package:health_tribe_app/core/services/compliance/content_report_service.dart';
import 'package:health_tribe_app/features/profile/presentation/widgets/report_content_dialog.dart';
import 'package:health_tribe_app/features/profile/presentation/widgets/block_user_dialog.dart';

class StoriesPage extends ConsumerStatefulWidget {
  final bool isActive;
  const StoriesPage({super.key, this.isActive = true});

  @override
  ConsumerState<StoriesPage> createState() => _StoriesPageState();
}

class _StoriesPageState extends ConsumerState<StoriesPage> with RouteAware {
  late PageController _pageController;
  int _selectedTabIndex =
      1; // 0: Friends, 1: Feed, 2: Challenge (Mockup 3 has Feed selected)
  int _currentVerticalIndex = 0;
  bool _isRouteCovered = false;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(storyProvider.notifier).initIfNeeded();
      ref.read(followProvider.notifier).refreshFollowing();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final modalRoute = ModalRoute.of(context);
    if (modalRoute != null) {
      routeObserver.subscribe(this, modalRoute);
    }
  }

  @override
  void didPushNext() {
    if (mounted) {
      setState(() {
        _isRouteCovered = true;
      });
    }
  }

  @override
  void didPopNext() {
    if (mounted) {
      setState(() {
        _isRouteCovered = false;
      });
      // Use initIfNeeded() instead of destructive init() to preserve feed scroll position and pagination
      unawaited(ref.read(storyProvider.notifier).initIfNeeded());
    }
  }

  @override
  void dispose() {
    routeObserver.unsubscribe(this);
    _pageController.dispose();
    super.dispose();
  }

  List<StoryPost> _getFilteredPosts(StoryProvider storyData) {
    final List<StoryPost> raw;
    if (_selectedTabIndex == 0) {
      raw = storyData.friendsPosts;
    } else if (_selectedTabIndex == 2) {
      raw = storyData.challengesPosts;
    } else {
      raw = storyData.discoverPosts;
    }

    // Guarantee strict newest-first order at render time
    final sorted = List<StoryPost>.from(raw)
      ..sort((a, b) {
        final cmp = b.createdAt.compareTo(a.createdAt);
        return cmp != 0 ? cmp : b.id.compareTo(a.id);
      });
    return sorted;
  }

  void _checkAndLoadMore(int currentIndex, int totalCount) {
    if (currentIndex >= totalCount - 2) {
      final notifier = ref.read(storyProvider.notifier);
      if (_selectedTabIndex == 0) {
        notifier.loadMoreFriendsPosts();
      } else if (_selectedTabIndex == 2) {
        notifier.loadMoreChallengePosts();
      } else {
        notifier.loadMoreDiscoverPosts();
      }
    }
  }

  Future<void> _prefetchNextStoryVideo(
    int currentIndex,
    List<StoryPost> posts,
  ) async {
    final nextIndex = currentIndex + 1;

    if (nextIndex >= posts.length) return;

    final nextPost = posts[nextIndex];

    if (nextPost.imageUrls.isEmpty) return;

    final url = nextPost.imageUrls.first;

    if (!StoryPost.isVideoUrl(url) || !url.startsWith('http')) {
      return;
    }

    try {
      final media = await resolveAuthenticatedMediaRequest(url);

      await MediaCacheManager.instance.getOrDownloadMediaFileForKey(
        cacheKey: url,
        downloadUrl: media.url,
        headers: media.headers,
      );

      debugPrint('[Stories] Prefetched next video: $url');
    } catch (e) {
      debugPrint('[Stories] Video prefetch failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final storyData = ref.watch(storyProvider);
    final posts = _getFilteredPosts(storyData);

    if (posts.isNotEmpty && _currentVerticalIndex >= posts.length) {
      _currentVerticalIndex = posts.length - 1;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pageController.hasClients) {
          _pageController.jumpToPage(_currentVerticalIndex);
        }
      });
    }

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
      ),
      child: Container(
        color: const Color(0xFF000000),
      child: Scaffold(
        extendBody: true,
        backgroundColor: const Color(0xFF000000),
        body: Container(
          color: const Color(0xFF000000),
          width: double.infinity,
          height: double.infinity,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Full-Screen PageView of Stories (Instagram Reels style)
              storyData.isLoading
                  ? const Center(
                      child: CircularProgressIndicator(
                        color: Color(0xFF14AE5C),
                      ),
                    )
                  : posts.isEmpty
                  ? _buildEmptyState(isDark)
                  : MediaQuery.removePadding(
                      context: context,
                      removeBottom: true,
                      child: PageView.builder(
                        controller: _pageController,
                        scrollDirection: Axis.vertical,
                        itemCount: posts.length,
                        onPageChanged: (index) {
                          setState(() {
                            _currentVerticalIndex = index;
                          });
                          _checkAndLoadMore(index, posts.length);

                          unawaited(_prefetchNextStoryVideo(index, posts));
                        },
                        itemBuilder: (context, index) {
                          final post = posts[index];
                          return _ReelsPageItem(
                            key: ValueKey('reel_${_selectedTabIndex}_${post.id}'),
                            post: post,
                            isDark: isDark,
                            isPageActive:
                                widget.isActive &&
                                !_isRouteCovered &&
                                _currentVerticalIndex == index,
                            onDeleted: () {
                              if (index >= posts.length - 1 && index > 0) {
                                if (_pageController.hasClients) {
                                  _pageController.jumpToPage(index - 1);
                                }
                              }
                            },
                          );
                        },
                      ),
                    ),

              // Top Header Overlay with Friends | Feed Tabs + Plus Button
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: Container(
                  padding: const EdgeInsets.only(top: 8, bottom: 20),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withOpacity(0.75),
                        Colors.black.withOpacity(0.3),
                        Colors.transparent,
                      ],
                    ),
                  ),
                  child: SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16.0,
                        vertical: 4.0,
                      ),
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          // Centered Tabs: Friends | Feed | Challenges
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _buildTabItem(0, 'Friends'),
                              const SizedBox(width: 4),
                              _buildTabItem(1, 'Feed'),
                              const SizedBox(width: 4),
                              _buildTabItem(2, 'Challenges'),
                            ],
                          ),

                          // Plus Button on top right (Mockup 3)
                          Align(
                            alignment: Alignment.centerRight,
                            child: GestureDetector(
                              onTap: () async {
                                setState(() {
                                  _isRouteCovered = true;
                                });
                                await Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (context) =>
                                        const CreateStoryPage(),
                                  ),
                                );
                                if (mounted) {
                                  setState(() {
                                    _isRouteCovered = false;
                                  });
                                }
                              },
                              child: Container(
                                width: 36,
                                height: 36,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Colors.white.withOpacity(0.22),
                                  border: Border.all(
                                    color: Colors.white30,
                                    width: 1,
                                  ),
                                ),
                                child: const Icon(
                                  Icons.add,
                                  color: Colors.white,
                                  size: 22,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
    );
  }

  Widget _buildTabItem(int index, String label) {
    final isSelected = _selectedTabIndex == index;
    return GestureDetector(
      onTap: () {
        if (_selectedTabIndex != index) {
          setState(() {
            _selectedTabIndex = index;
            _currentVerticalIndex = 0; // Reset active index so newest story plays immediately
          });
          if (_pageController.hasClients) {
            _pageController.jumpToPage(0);
          }
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected
              ? Colors.white.withOpacity(0.22)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 14,
            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
            color: isSelected ? Colors.white : Colors.white.withOpacity(0.7),
            letterSpacing: -0.2,
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState(bool isDark) {
    final isFriendsTab = _selectedTabIndex == 0;
    final isChallengesTab = _selectedTabIndex == 2;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.06),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white12, width: 1),
              ),
              child: Icon(
                isFriendsTab
                    ? Icons.people_outline_rounded
                    : (isChallengesTab
                        ? Icons.sports_kabaddi_rounded
                        : Icons.photo_library_outlined),
                size: 46,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              isFriendsTab
                  ? 'No stories from friends yet'
                  : (isChallengesTab
                      ? 'No challenge stories yet'
                      : 'No feed stories yet'),
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              isFriendsTab
                  ? 'Follow tribe members and friends to see their daily stories and workout progress here.'
                  : (isChallengesTab
                      ? 'Join an ongoing challenge and share your video progress with the Tribe!'
                      : 'Be the first to share your fitness moments and healthy habits with the tribe!'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                color: Colors.white.withOpacity(0.65),
                height: 1.4,
              ),
            ),
            const SizedBox(height: 26),
            if (isFriendsTab) ...[
              ElevatedButton.icon(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const FollowersFollowingPage(
                        initialTab: FollowersFollowingTab.following,
                        userName: 'Tribe',
                      ),
                    ),
                  );
                },
                icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
                label: const Text('Find People to Follow'),
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 13,
                  ),
                  backgroundColor: const Color(0xFF14AE5C),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(22),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const CreateStoryPage(),
                    ),
                  );
                },
                icon: const Icon(
                  Icons.add_photo_alternate_outlined,
                  size: 18,
                  color: Colors.white70,
                ),
                label: const Text(
                  'Post a Story',
                  style: TextStyle(color: Colors.white70),
                ),
              ),
            ] else ...[
              ElevatedButton.icon(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const CreateStoryPage(),
                    ),
                  );
                },
                icon: const Icon(Icons.add_photo_alternate_rounded, size: 18),
                label: const Text('Add Story'),
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 13,
                  ),
                  backgroundColor: const Color(0xFF14AE5C),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(22),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ReelsPageItem extends ConsumerStatefulWidget {
  final StoryPost post;
  final bool isDark;
  final bool isPageActive;
  final VoidCallback? onDeleted;

  const _ReelsPageItem({
    super.key,
    required this.post,
    required this.isDark,
    this.isPageActive = true,
    this.onDeleted,
  });

  @override
  ConsumerState<_ReelsPageItem> createState() => _ReelsPageItemState();
}

class _ReelsPageItemState extends ConsumerState<_ReelsPageItem>
    with SingleTickerProviderStateMixin {
  bool _showHeartOverlay = false;
  bool _isExpanded = false;
  bool _isModalOpen = false;
  int _currentImageIndex = 0;
  int _doubleTapTimestamp = 0;
  late final PageController _imagePageController;
  bool _showCounter = true;
  Timer? _hideTimer;
  late AnimationController _heartAnimController;
  late Animation<double> _heartScale;

  @override
  void initState() {
    super.initState();
    _imagePageController = PageController();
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
    _imagePageController.dispose();
    _hideTimer?.cancel();
    _heartAnimController.dispose();
    super.dispose();
  }

  void _handleDoubleTap() {
    if (!widget.post.isLiked) {
      ref.read(storyProvider.notifier).toggleLike(widget.post.id);
    }
    setState(() {
      _showHeartOverlay = true;
      _doubleTapTimestamp = DateTime.now().millisecondsSinceEpoch;
    });
    _heartAnimController.duration = const Duration(milliseconds: 500);
    _heartAnimController.forward(from: 0.0).then((_) {
      if (mounted && _showHeartOverlay) {
        setState(() {
          _showHeartOverlay = false;
        });
      }
    });
  }

  void _handleLikePress() {
    ref.read(storyProvider.notifier).toggleLike(widget.post.id);
  }

  Future<void> _showPostOptions() async {
    final authState = ref.read(authProvider);
    final currentUserId =
        authState.user?['id']?.toString() ??
        authState.profile?['id']?.toString() ??
        authState.profile?['user_id']?.toString() ??
        '';
    final currentUserName = authState.displayName.trim().toLowerCase();

    final currentPost = ref
        .read(storyProvider)
        .posts
        .firstWhere((p) => p.id == widget.post.id, orElse: () => widget.post);

    final isOwner =
        (currentUserId.isNotEmpty && currentPost.userId == currentUserId) ||
        (currentUserName.isNotEmpty &&
            currentPost.authorName.trim().toLowerCase() == currentUserName);

    setState(() => _isModalOpen = true);
    try {
      await showModalBottomSheet(
        context: context,
        backgroundColor: Colors.transparent,
        builder: (ctx) {
          return Material(
            color: const Color(0xFF1E1E1E),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
              child: SafeArea(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Top Header Row: Menu title & close button (Image 2)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Menu',
                          style: GoogleFonts.dmSans(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        GestureDetector(
                          onTap: () => Navigator.pop(ctx),
                          child: Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: Colors.white.withOpacity(0.12),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.close_rounded,
                              color: Colors.white70,
                              size: 18,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    if (isOwner) ...[
                      // Option 1: Edit (Only for owner)
                      _buildMenuOption(
                        svgAsset: 'assets/images/stories_edit_icon.svg',
                        title: 'Edit',
                        onTap: () async {
                          Navigator.pop(ctx);
                          final result = await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => PostVideoPage(
                                mediaFiles: const [],
                                initialCaption: currentPost.caption,
                                initialCoverUrl:
                                    currentPost.imageUrls.isNotEmpty
                                    ? currentPost.imageUrls.first
                                    : null,
                                isEditing: true,
                                isCarousel: currentPost.imageUrls.length > 1,
                                postId: currentPost.id,
                              ),
                            ),
                          );
                          if (result != null && result is Map) {
                            final newCaption =
                                result['caption'] as String? ??
                                currentPost.caption;
                            try {
                              await ref
                                  .read(storyProvider.notifier)
                                  .updatePostCaption(currentPost.id, newCaption);
                              if (mounted) {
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
                              if (mounted) {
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
                      const Divider(color: Colors.white12, height: 1),

                      // Option 2: Turn off comment (Only for owner)
                      _buildMenuOption(
                        svgAsset: 'assets/images/stories_off_comment_icon.svg',
                        title: currentPost.isCommentsDisabled
                            ? 'Turn on comment'
                            : 'Turn off comment',
                        onTap: () async {
                          Navigator.pop(ctx);
                          try {
                            final isDisabled = await ref
                                .read(storyProvider.notifier)
                                .toggleComments(currentPost.id);
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    isDisabled
                                        ? 'Comments turned off for this story.'
                                        : 'Comments turned on for this story.',
                                  ),
                                  backgroundColor: const Color(0xFF2B2B2B),
                                ),
                              );
                            }
                          } catch (e) {
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Failed to update comment settings',
                                  ),
                                  backgroundColor: Colors.redAccent,
                                ),
                              );
                            }
                          }
                        },
                      ),
                      const Divider(color: Colors.white12, height: 1),

                      // Option 3: Hide likes (Only for owner)
                      _buildMenuOption(
                        svgAsset: 'assets/images/stories_hide_likes_icon.svg',
                        title: currentPost.isLikesHidden
                            ? 'Unhide likes'
                            : 'Hide likes',
                        onTap: () async {
                          Navigator.pop(ctx);
                          try {
                            final isHidden = await ref
                                .read(storyProvider.notifier)
                                .toggleHideLikes(currentPost.id);
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    isHidden
                                        ? 'Likes count is now hidden.'
                                        : 'Likes count is now visible.',
                                  ),
                                  backgroundColor: const Color(0xFF2B2B2B),
                                ),
                              );
                            }
                          } catch (e) {
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Failed to update likes setting',
                                  ),
                                  backgroundColor: Colors.redAccent,
                                ),
                              );
                            }
                          }
                        },
                      ),
                      const Divider(color: Colors.white12, height: 1),

                      // Option 4: Delete Post (Only for owner)
                      _buildMenuOption(
                        svgAsset: 'assets/images/stories_delete_icon.svg',
                        title: 'Delete Post',
                        isDestructive: true,
                        onTap: () {
                          Navigator.pop(ctx);
                          _confirmDelete();
                        },
                      ),
                    ] else ...[
                      // Option for other users: Share Link
                      _buildMenuOption(
                        svgAsset: 'assets/images/stories_share.svg',
                        title: 'Share / Copy link',
                        onTap: () async {
                          Navigator.pop(ctx);
                          final shareUrl =
                              'https://healthtribe.app/stories/${widget.post.id}';
                          await Clipboard.setData(
                            ClipboardData(text: shareUrl),
                          );
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Post link copied to clipboard! ðŸ”—',
                                ),
                                backgroundColor: Color(0xFF14AE5C),
                                behavior: SnackBarBehavior.floating,
                              ),
                            );
                          }
                        },
                      ),
                      const Divider(color: Colors.white12, height: 1),

                      // Option for other users: Hide Story
                      _buildMenuOption(
                        icon: Icons.visibility_off_outlined,
                        title: 'Hide this story',
                        onTap: () {
                          Navigator.pop(ctx);
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'This story is now hidden from your feed.',
                              ),
                              backgroundColor: Color(0xFF2B2B2B),
                            ),
                          );
                        },
                      ),
                      const Divider(color: Colors.white12, height: 1),

                      // Option for other users: Report Story
                      _buildMenuOption(
                        icon: Icons.flag_outlined,
                        title: 'Report Story',
                        isDestructive: true,
                        onTap: () {
                          Navigator.pop(ctx);
                          ReportContentDialog.show(
                            context,
                            reportedUserId:
                                widget.post.userId ?? widget.post.authorName,
                            contentId: widget.post.id,
                            contentType: ContentReportType.storyPost,
                            targetTitle: 'Story by ${widget.post.authorName}',
                          );
                        },
                      ),
                      const Divider(color: Colors.white12, height: 1),

                      // Option for other users: Block User
                      _buildMenuOption(
                        icon: Icons.block_outlined,
                        title: 'Block User',
                        isDestructive: true,
                        onTap: () async {
                          Navigator.pop(ctx);
                          final blocked = await BlockUserDialog.show(
                            context,
                            userId:
                                widget.post.userId ?? widget.post.authorName,
                            userName: widget.post.authorName,
                          );
                          if (blocked == true && mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  '${widget.post.authorName} has been blocked and removed from your feed.',
                                ),
                                backgroundColor: const Color(0xFF2B2B2B),
                                behavior: SnackBarBehavior.floating,
                              ),
                            );
                          }
                        },
                      ),
                    ],
                    const SizedBox(height: 10),
                  ],
                ),
              ),
            ),
          );
        },
      );
    } finally {
      if (mounted) {
        setState(() => _isModalOpen = false);
      }
    }
  }

  Widget _buildMenuOption({
    String? svgAsset,
    IconData? icon,
    required String title,
    required VoidCallback onTap,
    bool isDestructive = false,
  }) {
    final color = isDestructive ? const Color(0xFFFF6363) : Colors.white;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14.0),
        child: Row(
          children: [
            if (icon != null)
              Icon(icon, size: 24, color: color)
            else if (svgAsset != null)
              SvgPicture.asset(
                svgAsset,
                width: 24,
                height: 24,
                colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
              ),
            const SizedBox(width: 14),
            Text(
              title,
              style: GoogleFonts.dmSans(
                color: color,
                fontSize: 16,
                fontWeight: FontWeight.w500,
                height: 1.0,
                letterSpacing: 0.0,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _confirmDelete() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Material(
          color: const Color(0xFF1E1E1E),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
            child: SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Top Header Row with centered "Are You Sure?" & close icon (Image 4 & 5)
                  Stack(
                    alignment: Alignment.center,
                    children: [
                      const Center(
                        child: Text(
                          'Are You Sure?',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerRight,
                        child: GestureDetector(
                          onTap: () => Navigator.pop(ctx),
                          child: Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: Colors.white.withOpacity(0.12),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.close_rounded,
                              color: Colors.white70,
                              size: 18,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),

                  // Subtitle (Image 4 & 5)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16.0),
                    child: Text(
                      'The story will be permanently deleted from your feed and profile.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white.withOpacity(0.65),
                        fontSize: 14,
                        height: 1.4,
                      ),
                    ),
                  ),
                  const SizedBox(height: 28),

                  // Action Buttons: Delete & Not Now (Image 4 & 5)
                  Row(
                    children: [
                      // Delete Button (Solid Red)
                      Expanded(
                        child: SizedBox(
                          height: 50,
                          child: ElevatedButton(
                            onPressed: () async {
                              Navigator.pop(ctx);
                              try {
                                final success = await ref
                                    .read(storyProvider.notifier)
                                    .deletePost(widget.post.id);
                                if (success && mounted) {
                                  widget.onDeleted?.call();
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('Story deleted'),
                                      backgroundColor: Color(0xFFFF4D4D),
                                    ),
                                  );
                                }
                              } catch (e) {
                                if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text('Failed to delete story: $e'),
                                      backgroundColor: Colors.redAccent,
                                    ),
                                  );
                                }
                              }
                            },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFFFF4D4D),
                              foregroundColor: Colors.white,
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(24),
                              ),
                            ),
                            child: const Text(
                              'Delete',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ),

                      const SizedBox(width: 14),

                      // Not Now Button (Outlined White)
                      Expanded(
                        child: SizedBox(
                          height: 50,
                          child: OutlinedButton(
                            onPressed: () => Navigator.pop(ctx),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: const BorderSide(
                                color: Colors.white70,
                                width: 1.2,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(24),
                              ),
                            ),
                            child: const Text(
                              'Not Now',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _openComments() async {
    final livePost = ref
        .read(storyProvider)
        .posts
        .firstWhere((p) => p.id == widget.post.id, orElse: () => widget.post);

    if (livePost.isCommentsDisabled && livePost.comments.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Comments are turned off for this story.'),
          backgroundColor: Color(0xFF2B2B2B),
        ),
      );
      return;
    }

    setState(() => _isModalOpen = true);
    try {
      await showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (context) =>
            CommentsBottomSheet(postId: widget.post.id, isDarkMode: true),
      );
    } finally {
      if (mounted) {
        setState(() => _isModalOpen = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final post = ref
        .watch(storyProvider)
        .posts
        .firstWhere((p) => p.id == widget.post.id, orElse: () => widget.post);
    final authState = ref.watch(authProvider);
    final currentUserId =
        authState.user?['id']?.toString() ??
        authState.profile?['id']?.toString() ??
        authState.profile?['user_id']?.toString() ??
        '';
    final currentUserName = authState.displayName.trim().toLowerCase();

    final isOwner =
        (currentUserId.isNotEmpty && post.userId == currentUserId) ||
        (currentUserName.isNotEmpty &&
            post.authorName.trim().toLowerCase() == currentUserName);

    return Container(
      color: const Color(0xFF000000),
      width: double.infinity,
      height: double.infinity,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Horizontal PageView for Multiple Images / Videos
          GestureDetector(
            onDoubleTap: _handleDoubleTap,
            onLongPress: _showPostOptions,
            child: Stack(
              fit: StackFit.expand,
              alignment: Alignment.center,
              children: [
                PageView.builder(
                  controller: _imagePageController,
                  scrollDirection: Axis.horizontal,
                  itemCount: post.imageUrls.length,
                  onPageChanged: (idx) {
                    setState(() {
                      _currentImageIndex = idx;
                    });
                    _startHideTimer();
                  },
                  itemBuilder: (context, imgIdx) {
                    final mediaUrl = post.imageUrls[imgIdx];
                    return _StoryMediaItem(
                      url: mediaUrl,
                      isCurrent: _currentImageIndex == imgIdx,
                      isPageActive: widget.isPageActive && !_isModalOpen,
                    );
                  },
                ),

                // Double Tap Heart Overlay
                if (_showHeartOverlay)
                  Center(
                    child: SizedBox(
                      width: 170,
                      height: 170,
                      child: RepaintBoundary(
                        child: Lottie.asset(
                          'assets/animations/like.json',
                          key: ValueKey(_doubleTapTimestamp),
                          controller: _heartAnimController,
                          onLoaded: (composition) {
                            _heartAnimController.duration =
                                composition.duration;
                            _heartAnimController.forward(from: 0.0).then((_) {
                              if (mounted) {
                                setState(() {
                                  _showHeartOverlay = false;
                                });
                              }
                            });
                          },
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
                  ),
              ],
            ),
          ),

          // Bottom Details Gradient Scrim (High contrast protect for text on any background)
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            height: 260,
            child: IgnorePointer(
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.0, 0.45, 1.0],
                    colors: [
                      Colors.transparent,
                      Colors.black.withOpacity(0.45),
                      Colors.black.withOpacity(0.85),
                    ],
                  ),
                ),
              ),
            ),
          ),

          // Top-Right Carousel Index Indicator (Instagram-style autohiding pill, clear of header action buttons)
          if (post.imageUrls.length > 1)
            Positioned(
              top: MediaQuery.of(context).padding.top + 90,
              right: 16,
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
                    '${_currentImageIndex + 1}/${post.imageUrls.length}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),

          // Page Carousel Dot Indicators (Image 4: centered hollow/filled circles)
          if (post.imageUrls.length > 1)
            Positioned(
              bottom: 175,
              left: 0,
              right: 0,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(
                  post.imageUrls.length,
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

          // Right Actions Panel (Vertical layout, flat, no shadows)
          Positioned(
            bottom: 140,
            right: 16,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Like (Heart) Button
                GestureDetector(
                  onTap: _handleLikePress,
                  child: SvgPicture.asset(
                    post.isLiked
                        ? 'assets/images/stories_red_heart.svg'
                        : 'assets/images/stories_heart.svg',
                    width: 32,
                    height: 32,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  post.isLikesHidden && !isOwner
                      ? 'Likes'
                      : '${post.likesCount}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 18),

                // Comments bubble button
                GestureDetector(
                  onTap: _openComments,
                  child: SvgPicture.asset(
                    'assets/images/stories_comment.svg',
                    width: 32,
                    height: 32,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  post.isCommentsDisabled ? 'Off' : '${post.comments.length}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 18),

                // Share Button (Mockup 3)
                GestureDetector(
                  onTap: () {
                    Clipboard.setData(
                      ClipboardData(
                        text: 'https://healthtribe.app/story/${post.id}',
                      ),
                    );
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Story link copied to clipboard! ðŸ”—'),
                        backgroundColor: Color(0xFF14AE5C),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  },
                  child: SvgPicture.asset(
                    'assets/images/stories_share.svg',
                    width: 32,
                    height: 32,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  '0',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                // Stories Menu Icon Button (available for all posts: options vary by owner vs other user)
                const SizedBox(height: 18),
                GestureDetector(
                  onTap: _showPostOptions,
                  child: Container(
                    width: 34,
                    height: 34,
                    alignment: Alignment.center,
                    child: SvgPicture.asset(
                      'assets/images/stories_menu_icon.svg',
                      width: 28,
                      height: 28,
                      colorFilter: const ColorFilter.mode(
                        Colors.white,
                        BlendMode.srcIn,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Overlaid Bottom Metadata Details (Image 1: Avatar + Name + Caption below)
          Positioned(
            bottom: 100,
            left: 16,
            right: 80,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // Tagged Challenge Pill Button (Images 3 & 4)
                if (post.challengeTitle != null && post.challengeTitle!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12.0),
                    child: GestureDetector(
                      onTap: () {
                        ChallengeDetailsDrawer.show(
                          context,
                          challengeTitle: post.challengeTitle!,
                          challengeId: (post.challengeId != null &&
                                  post.challengeId!.trim().isNotEmpty)
                              ? post.challengeId!
                              : '',
                        );
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.35),
                              blurRadius: 6,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text(
                              '⚔',
                              style: TextStyle(
                                fontSize: 13.5,
                                color: Colors.black,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              post.challengeTitle!,
                              style: GoogleFonts.dmSans(
                                color: Colors.black,
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.2,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                // User Details (Avatar & Name & Date)
                GestureDetector(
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
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.white10,
                          border: Border.all(color: Colors.white24, width: 1),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(19),
                          child:
                              post.authorAvatar != null &&
                                  post.authorAvatar!.startsWith('http')
                              ? AuthenticatedCachedImage(
                                  imageUrl: post.authorAvatar!,
                                  fit: BoxFit.cover,
                                  errorWidget: (_, __, ___) =>
                                      _buildAvatarPlaceholder(post.authorName),
                                )
                              : _buildAvatarPlaceholder(post.authorName),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            post.authorName.isNotEmpty
                                ? post.authorName
                                : 'Profile Name',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _formatPostDate(post.createdAt),
                            style: TextStyle(
                              color: Colors.white.withOpacity(0.7),
                              fontSize: 11.5,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),

                // Caption below Profile Name (Image 1)
                if (post.caption.trim().isNotEmpty)
                  GestureDetector(
                    onTap: () => setState(() => _isExpanded = !_isExpanded),
                    child: Text(
                      post.caption.trim(),
                      maxLines: _isExpanded ? null : 3,
                      overflow: _isExpanded
                          ? TextOverflow.visible
                          : TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        color: Colors.white.withOpacity(0.92),
                        height: 1.35,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAvatarPlaceholder(String name) {
    final initial = name.isNotEmpty ? name[0].toUpperCase() : 'T';
    return Container(
      color: Colors.grey[700],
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

  String _formatPostDate(DateTime dt) {
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    final monthName = months[dt.month - 1];
    return 'Posted: ${dt.day} $monthName, ${dt.year}';
  }
}

class _StoryMediaItem extends StatefulWidget {
  final String url;
  final bool isCurrent;
  final bool isPageActive;
  const _StoryMediaItem({
    required this.url,
    required this.isCurrent,
    this.isPageActive = true,
  });

  @override
  State<_StoryMediaItem> createState() => _StoryMediaItemState();
}

class _StoryMediaItemState extends State<_StoryMediaItem>
    with WidgetsBindingObserver {
  VideoPlayerController? _videoController;
  bool _isVideoInitialized = false;
  bool _isMuted = false;
  bool _isUserPaused = false;
  int _initEpoch = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.isCurrent &&
        widget.isPageActive &&
        StoryPost.isVideoUrl(widget.url)) {
      _initVideo();
    }
  }

  void _disposeVideoController() {
    _initEpoch++;
    final controller = _videoController;
    _videoController = null;
    _isVideoInitialized = false;

    if (controller != null) {
      try {
        controller.pause();
        controller.dispose();
      } catch (e) {
        debugPrint('Error disposing video controller: $e');
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disposeVideoController();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (_videoController == null || !_isVideoInitialized) return;

    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden) {
      _videoController!.pause();
    } else if (state == AppLifecycleState.resumed) {
      if (widget.isCurrent && widget.isPageActive && !_isUserPaused) {
        _videoController!.play();
      }
    }
  }

  @override
  void didUpdateWidget(covariant _StoryMediaItem oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (StoryPost.isVideoUrl(widget.url)) {
      if (oldWidget.url != widget.url ||
          oldWidget.isCurrent != widget.isCurrent) {
        if (!widget.isCurrent) {
          _isUserPaused = false;
        }
      }

      final shouldPlay = widget.isCurrent && widget.isPageActive;

      if (shouldPlay) {
        if (_videoController == null) {
          _initVideo();
        } else if (_isVideoInitialized && !_isUserPaused) {
          _videoController!.play();
        }
      } else {
        _videoController?.pause();
      }
    } else {
      _disposeVideoController();
    }
  }

  Future<void> _initVideo() async {
    final int currentEpoch = ++_initEpoch;
    VideoPlayerController? tempController;

    try {
      if (widget.url.startsWith('http')) {
        final media = await resolveAuthenticatedMediaRequest(widget.url);

        final cachedFile = await MediaCacheManager.instance
            .getOrDownloadMediaFileForKey(
              cacheKey: widget.url,
              downloadUrl: media.url,
              headers: media.headers,
            );

        if (cachedFile != null) {
          tempController = VideoPlayerController.file(cachedFile);
        } else {
          tempController = VideoPlayerController.networkUrl(
            Uri.parse(media.url),
            httpHeaders: media.headers ?? const {},
          );
        }
      } else {
        tempController = VideoPlayerController.file(File(widget.url));
      }

      await tempController.initialize();

      // Guard against race conditions: abort if scrolled away, unmounted, or newer epoch started
      if (!mounted || currentEpoch != _initEpoch) {
        tempController.dispose();
        return;
      }

      // Clean up any lingering previous controller before assigning
      if (_videoController != null) {
        _videoController!.dispose();
      }

      _videoController = tempController;
      _videoController!.setLooping(true);
      _videoController!.setVolume(_isMuted ? 0.0 : 1.0);

      if (mounted) {
        setState(() {
          _isVideoInitialized = true;
        });

        final shouldPlay =
            widget.isCurrent && widget.isPageActive && !_isUserPaused;
        if (shouldPlay) {
          _videoController!.play();
        } else {
          _videoController!.pause();
        }
      }
    } catch (e) {
      tempController?.dispose();
      debugPrint('Error initializing video story media: $e');
    }
  }

  void _toggleMute() {
    if (_videoController == null) return;
    setState(() {
      _isMuted = !_isMuted;
      _videoController!.setVolume(_isMuted ? 0.0 : 1.0);
    });
  }

  void _togglePlayPause() {
    if (_videoController == null) return;
    setState(() {
      if (_videoController!.value.isPlaying) {
        _videoController!.pause();
        _isUserPaused = true;
      } else {
        _videoController!.play();
        _isUserPaused = false;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final isVideo = StoryPost.isVideoUrl(widget.url);

    if (isVideo) {
      if (!_isVideoInitialized || _videoController == null) {
        return Container(
          color: Colors.black,
          child: const Center(
            child: CircularProgressIndicator(color: Color(0xFF14AE5C)),
          ),
        );
      }

      return GestureDetector(
        onTap: _togglePlayPause,
        child: Stack(
          alignment: Alignment.center,
          fit: StackFit.expand,
          children: [
            // Clean Full Screen Video (No double background, no zoomy ambient layer)
            SizedBox.expand(
              child: FittedBox(
                fit: BoxFit.cover,
                child: SizedBox(
                  width: _videoController!.value.size.width,
                  height: _videoController!.value.size.height,
                  child: VideoPlayer(_videoController!),
                ),
              ),
            ),
            if (!_videoController!.value.isPlaying)
              Center(
                child: Container(
                  width: 48,
                  height: 48,
                  decoration: const BoxDecoration(
                    color: Colors.black54,
                    shape: BoxShape.circle,
                  ),
                  child: const Center(
                    child: Icon(
                      Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 28,
                    ),
                  ),
                ),
              ),
            Positioned(
              top: MediaQuery.of(context).padding.top + 64,
              right: 16,
              child: GestureDetector(
                onTap: _toggleMute,
                child: Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withOpacity(0.22),
                    border: Border.all(color: Colors.white30, width: 1),
                  ),
                  child: Icon(
                    _isMuted
                        ? Icons.volume_off_rounded
                        : Icons.volume_up_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    // Clean Adaptive Photo Layout (Fits all image dimensions cleanly without cropping)
    final isNetwork = widget.url.startsWith('http');
    return Container(
      color: Colors.black,
      alignment: Alignment.center,
      child: isNetwork
          ? AuthenticatedCachedImage(
              imageUrl: widget.url,
              memCacheWidth: 720,
              maxWidthDiskCache: 1080,
              fit: BoxFit.contain,
              width: double.infinity,
              height: double.infinity,
              placeholder: (_, __) => Container(color: Colors.black),
              errorWidget: (_, __, error) {
                debugPrint('Story image error: $error');

                return Container(
                  color: Colors.grey[900],
                  child: const Icon(
                    Icons.broken_image_rounded,
                    color: Colors.white54,
                    size: 40,
                  ),
                );
              },
            )
          : (kIsWeb
                ? Image.network(
                    widget.url,
                    fit: BoxFit.contain,
                    width: double.infinity,
                    height: double.infinity,
                    errorBuilder: (_, __, ___) => Container(
                      color: Colors.grey[900],
                      child: const Icon(
                        Icons.broken_image_rounded,
                        color: Colors.white54,
                        size: 40,
                      ),
                    ),
                  )
                : Image.file(
                    File(widget.url),
                    fit: BoxFit.contain,
                    width: double.infinity,
                    height: double.infinity,
                    errorBuilder: (_, __, ___) => Container(
                      color: Colors.grey[900],
                      child: const Icon(
                        Icons.broken_image_rounded,
                        color: Colors.white54,
                        size: 40,
                      ),
                    ),
                  )),
    );
  }
}
