import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/network/authenticated_cached_image.dart';
import 'package:health_tribe_app/core/network/authenticated_media.dart';
import 'package:health_tribe_app/core/services/media_cache_manager.dart';
import 'package:health_tribe_app/features/stories/presentation/widgets/comments_bottom_sheet.dart';
import 'package:health_tribe_app/features/profile/user_profile_page.dart';

class StoryViewerPage extends ConsumerStatefulWidget {
  final List<StoryPost> stories;
  final int initialIndex;
  final bool sortNewestFirst;

  const StoryViewerPage({
    super.key,
    required this.stories,
    required this.initialIndex,
    this.sortNewestFirst = true,
  });

  @override
  ConsumerState<StoryViewerPage> createState() => _StoryViewerPageState();
}

class _StoryViewerPageState extends ConsumerState<StoryViewerPage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late List<StoryPost> _orderedStories;
  late int _currentIndex;
  int _currentMediaSlideIndex = 0;
  late AnimationController _animController;
  final TextEditingController _commentController = TextEditingController();
  final FocusNode _commentFocusNode = FocusNode();
  bool _hideUI = false;
  bool _videoSlide = false;
  int _playbackGeneration = 0;
  bool _appActive = true;
  bool _covered = false;
  bool _commentFocused = false;

  bool get _paused => !_appActive || _covered || _hideUI ||
      _isDraggingVertically || _commentFocused;
  double _verticalDragOffset = 0.0;
  bool _isDraggingVertically = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    if (widget.sortNewestFirst && widget.stories.isNotEmpty) {
      final initialPostId = widget.stories[
              widget.initialIndex.clamp(0, widget.stories.length - 1)]
          .id;
      _orderedStories = List<StoryPost>.from(widget.stories)
        ..sort((a, b) {
          final cmp = b.createdAt.compareTo(a.createdAt);
          return cmp != 0 ? cmp : b.id.compareTo(a.id);
        });
      final mappedIdx =
          _orderedStories.indexWhere((p) => p.id == initialPostId);
      _currentIndex = mappedIdx != -1 ? mappedIdx : 0;
    } else {
      _orderedStories = List<StoryPost>.from(widget.stories);
      _currentIndex = widget.initialIndex.clamp(
        0,
        _orderedStories.isEmpty ? 0 : _orderedStories.length - 1,
      );
    }

    _animController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 5),
    );

    _animController.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        _nextStory();
      }
    });

    _commentFocusNode.addListener(() {
      if (!mounted || _commentFocused == _commentFocusNode.hasFocus) return;
      setState(() => _commentFocused = _commentFocusNode.hasFocus);
      _syncPhotoTimer();
    });

    _startStory();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _animController.dispose();
    _commentController.dispose();
    _commentFocusNode.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (!mounted) return;

    setState(() => _appActive = state == AppLifecycleState.resumed);
    _syncPhotoTimer();
  }

  void _syncPhotoTimer() {
    if (_paused || _videoSlide) {
      _animController.stop();
    } else if (_animController.value < 1.0) {
      _animController.forward();
    }
  }

  void _setCovered(bool covered) {
    if (!mounted) return;
    setState(() => _covered = covered);
    _syncPhotoTimer();
  }

  void _startStory() {
    _playbackGeneration++;
    final urls = _orderedStories.isEmpty
        ? const <String>[]
        : _orderedStories[_currentIndex].imageUrls;
    _videoSlide = urls.isNotEmpty &&
        StoryPost.isVideoUrl(urls[_currentMediaSlideIndex]);
    _animController.reset();
    _syncPhotoTimer();
  }

  void _nextStory() {
    if (!mounted || _orderedStories.isEmpty) return;
    if (_currentIndex >= _orderedStories.length) {
      Navigator.pop(context);
      return;
    }
    final currentPost = _orderedStories[_currentIndex];
    if (_currentMediaSlideIndex < currentPost.imageUrls.length - 1) {
      setState(() {
        _currentMediaSlideIndex++;
      });
      _startStory();
    } else if (_currentIndex < _orderedStories.length - 1) {
      setState(() {
        _currentIndex++;
        _currentMediaSlideIndex = 0;
      });
      _startStory();
    } else {
      Navigator.pop(context);
    }
  }

  void _previousStory() {
    if (!mounted || _orderedStories.isEmpty) return;
    if (_currentIndex >= _orderedStories.length) {
      _currentIndex = _orderedStories.length - 1;
    }
    if (_currentMediaSlideIndex > 0) {
      setState(() {
        _currentMediaSlideIndex--;
      });
      _startStory();
    } else if (_currentIndex > 0) {
      setState(() {
        _currentIndex--;
        final prevPost = _orderedStories[_currentIndex];
        _currentMediaSlideIndex = prevPost.imageUrls.length > 1
            ? prevPost.imageUrls.length - 1
            : 0;
      });
      _startStory();
    } else {
      setState(_startStory); // Restart current story if on the first one
    }
  }

  void _submitComment() {
    final text = _commentController.text.trim();
    if (text.isEmpty) return;

    final currentPost = _orderedStories[_currentIndex];
    if (currentPost.isCommentsDisabled) return;
    ref.read(storyProvider.notifier).addComment(currentPost.id, text);

    _commentController.clear();
    _commentFocusNode.unfocus();

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Comment posted! 💬'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final screenHeight = MediaQuery.of(context).size.height;
    final post = _orderedStories[_currentIndex];
    final mediaUrl = post.imageUrls.isNotEmpty
        ? post.imageUrls[_currentMediaSlideIndex.clamp(
            0,
            post.imageUrls.length - 1,
          )]
        : '';

    final dragProgress = (_verticalDragOffset / screenHeight).clamp(0.0, 1.0);
    final scale = 1.0 - (dragProgress * 0.25);
    final borderRadius = BorderRadius.circular(dragProgress * 32.0);

    final generation = _playbackGeneration;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
      ),
      child: Scaffold(
        backgroundColor: Colors.black,
      body: GestureDetector(
        onVerticalDragStart: (_) {
          setState(() {
            _isDraggingVertically = true;
          });
          _syncPhotoTimer();
        },
        onVerticalDragUpdate: (details) {
          if (details.delta.dy > 0 || _verticalDragOffset > 0) {
            setState(() {
              _verticalDragOffset = (_verticalDragOffset + details.delta.dy)
                  .clamp(0.0, screenHeight);
            });
          }
        },
        onVerticalDragEnd: (details) {
          if (_verticalDragOffset > 100 ||
              (details.primaryVelocity ?? 0) > 350) {
            Navigator.pop(context);
          } else {
            setState(() {
              _verticalDragOffset = 0.0;
              _isDraggingVertically = false;
            });
            _syncPhotoTimer();
          }
        },
        onLongPressStart: (_) {
          setState(() {
            _hideUI = true;
          });
          _syncPhotoTimer();
        },
        onLongPressEnd: (_) {
          setState(() {
            _hideUI = false;
          });
          _syncPhotoTimer();
        },
        onTapUp: (details) {
          final tapX = details.globalPosition.dx;
          if (tapX < screenWidth * 0.3) {
            _previousStory();
          } else {
            _nextStory();
          }
        },
        child: AnimatedContainer(
          duration: _isDraggingVertically
              ? Duration.zero
              : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          transform: Matrix4.identity()
            ..translate(0.0, _verticalDragOffset)
            ..scale(scale),
          transformAlignment: Alignment.center,
          child: ClipRRect(
            borderRadius: borderRadius,
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Instagram-Style Adaptive Media Viewer
                if (mediaUrl.isEmpty)
                  Container(color: Colors.black)
                else if (StoryPost.isVideoUrl(mediaUrl))
                  _StoryViewerVideoPlayer(
                    key: ValueKey('${post.id}_${_currentMediaSlideIndex}_$generation'),
                    url: mediaUrl,
                    paused: _paused,
                    onProgress: (progress) {
                      if (mounted && _videoSlide && generation == _playbackGeneration) {
                        _animController.value = progress;
                      }
                    },
                  )
                else
                  _buildImageViewer(mediaUrl),

                // Top Scrim/Gradient Overlay
                if (!_hideUI)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: 160,
                    child: Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.black54, Colors.transparent],
                        ),
                      ),
                    ),
                  ),

                // Bottom Scrim/Gradient Overlay
                if (!_hideUI)
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    height: 220,
                    child: Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [Colors.black87, Colors.transparent],
                        ),
                      ),
                    ),
                  ),

                // UI Elements: Top Bars & User Details
                if (!_hideUI)
                  SafeArea(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 8),
                        // Progress Bars
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12.0),
                          child: Row(
                            children: List.generate(
                              _orderedStories.length,
                              (index) => Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 2.0,
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(2),
                                    child: Container(
                                      height: 3,
                                      color: Colors.white.withOpacity(0.3),
                                      child: index < _currentIndex
                                          ? Container(color: Colors.white)
                                          : index == _currentIndex
                                          ? AnimatedBuilder(
                                              animation: _animController,
                                              builder: (context, child) {
                                                return FractionallySizedBox(
                                                  alignment:
                                                      Alignment.centerLeft,
                                                  widthFactor:
                                                      _animController.value,
                                                  child: Container(
                                                    color: Colors.white,
                                                  ),
                                                );
                                              },
                                            )
                                          : const SizedBox.shrink(),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),

                        // User Info Header
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16.0),
                          child: Row(
                            children: [
                              Expanded(
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () {
                                    _setCovered(true);
                                    Navigator.of(context)
                                        .push(
                                          MaterialPageRoute(
                                            builder: (_) => UserProfilePage(
                                              userId: post.userId ?? post.id,
                                              userName: post.authorName,
                                              avatarUrl: post.authorAvatar,
                                              location: post.location,
                                            ),
                                          ),
                                        )
                                        .then((_) {
                                          _setCovered(false);
                                        });
                                  },
                                  child: Row(
                                    children: [
                                      // Avatar
                                      Container(
                                        width: 38,
                                        height: 38,
                                        decoration: const BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: Colors.white24,
                                        ),
                                        child: ClipRRect(
                                          borderRadius: BorderRadius.circular(
                                            19,
                                          ),
                                          child:
                                              post.authorAvatar != null &&
                                                  post.authorAvatar!.startsWith(
                                                    'http',
                                                  )
                                              ? AuthenticatedCachedImage(
                                                  imageUrl: post.authorAvatar!,
                                                  fit: BoxFit.cover,
                                                  errorWidget: (_, __, ___) =>
                                                      _buildAvatarPlaceholder(
                                                        post.authorName,
                                                      ),
                                                )
                                              : _buildAvatarPlaceholder(
                                                  post.authorName,
                                                ),
                                        ),
                                      ),
                                      const SizedBox(width: 12),

                                      // Username and location
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Text(
                                                  post.authorName,
                                                  style: const TextStyle(
                                                    color: Colors.white,
                                                    fontWeight: FontWeight.bold,
                                                    fontSize: 14,
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                                Text(
                                                  post.timeAgo,
                                                  style: TextStyle(
                                                    color: Colors.white
                                                        .withOpacity(0.6),
                                                    fontSize: 12,
                                                  ),
                                                ),
                                              ],
                                            ),
                                            if (post.location != null &&
                                                post.location!.isNotEmpty) ...[
                                              const SizedBox(height: 2),
                                              Row(
                                                children: [
                                                  const Icon(
                                                    Icons.location_on,
                                                    color: Colors.white70,
                                                    size: 10,
                                                  ),
                                                  const SizedBox(width: 2),
                                                  Text(
                                                    post.location!,
                                                    style: const TextStyle(
                                                      color: Colors.white70,
                                                      fontSize: 10,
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

                              // Inline Follow button
                              () {
                                final followState = ref.watch(followProvider);
                                final authState = ref.watch(authProvider);
                                final currentUserId =
                                    authState.user?['id']?.toString() ??
                                    authState.profile?['id']?.toString() ??
                                    '';
                                final authorId = post.userId ?? '';
                                final isOwnPost =
                                    currentUserId.isNotEmpty &&
                                    authorId == currentUserId;
                                if (isOwnPost || authorId.isEmpty)
                                  return const SizedBox.shrink();

                                final isFollowing = followState.isFollowing(
                                  authorId,
                                );
                                final isPending = followState.isPending(
                                  authorId,
                                );

                                return Padding(
                                  padding: const EdgeInsets.only(right: 8.0),
                                  child: InkWell(
                                    onTap: () {
                                      ref
                                          .read(followProvider.notifier)
                                          .toggleFollow(
                                            authorId,
                                            currentUserId: currentUserId,
                                            isPrivate: post.isAuthorPrivate,
                                          );
                                    },
                                    borderRadius: BorderRadius.circular(14),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isFollowing || isPending
                                            ? Colors.white24
                                            : const Color(0xFFFF4B26),
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                      child: Text(
                                        isPending
                                            ? 'Requested'
                                            : (isFollowing
                                                  ? 'Following'
                                                  : 'Follow'),
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              }(),

                              if (post.imageUrls.length > 1)
                                Container(
                                  margin: const EdgeInsets.only(right: 6),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black54,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    '${_currentMediaSlideIndex + 1}/${post.imageUrls.length}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),

                              // Close button
                              IconButton(
                                onPressed: () => Navigator.pop(context),
                                icon: const Icon(
                                  Icons.close,
                                  color: Colors.white,
                                  size: 24,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                // Bottom UI: Caption and Reply bar
                if (!_hideUI)
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    child: SafeArea(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Caption Text Box
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16.0,
                              vertical: 8,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                RichText(
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  text: TextSpan(
                                    children: [
                                      TextSpan(
                                        text: '${post.authorName} ',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13.5,
                                          color: Colors.white,
                                        ),
                                      ),
                                      TextSpan(
                                        text: post.caption,
                                        style: const TextStyle(
                                          fontSize: 13.5,
                                          color: Colors.white70,
                                          height: 1.4,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (!post.isCommentsDisabled &&
                                    (post.comments.isNotEmpty ||
                                        (post.commentsCount ?? 0) > 0)) ...[
                                  const SizedBox(height: 6),
                                  GestureDetector(
                                    onTap: () {
                                      _setCovered(true);
                                      showModalBottomSheet(
                                        context: context,
                                        isScrollControlled: true,
                                        backgroundColor: Colors.transparent,
                                        builder: (context) =>
                                            CommentsBottomSheet(
                                              postId: post.id,
                                              isDarkMode: true,
                                            ),
                                      ).then((_) {
                                        _setCovered(false);
                                      });
                                    },
                                    child: Text(
                                      'View all ${post.comments.isNotEmpty ? post.comments.length : post.commentsCount} comments',
                                      style: TextStyle(
                                        color: Colors.white.withOpacity(0.6),
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),

                          const SizedBox(height: 8),

                          // Bottom Input bar (hidden when comments_disabled == true)
                          if (!post.isCommentsDisabled)
                            Padding(
                            padding: EdgeInsets.only(
                              left: 16,
                              right: 16,
                              bottom:
                                  MediaQuery.of(context).viewInsets.bottom + 8,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _commentController,
                                    focusNode: _commentFocusNode,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 14,
                                    ),
                                    maxLines: null,
                                    decoration: InputDecoration(
                                      hintText: 'Send message...',
                                      hintStyle: TextStyle(
                                        color: Colors.white.withOpacity(0.5),
                                        fontSize: 14,
                                      ),
                                      fillColor: Colors.white.withOpacity(0.15),
                                      filled: true,
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: 20,
                                            vertical: 12,
                                          ),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(24),
                                        borderSide: BorderSide(
                                          color: Colors.white.withOpacity(0.2),
                                          width: 1,
                                        ),
                                      ),
                                      focusedBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(24),
                                        borderSide: const BorderSide(
                                          color: Colors.white,
                                          width: 1.5,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                GestureDetector(
                                  onTap: _submitComment,
                                  child: Container(
                                    padding: const EdgeInsets.all(12),
                                    decoration: const BoxDecoration(
                                      color: Colors.white,
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(
                                      Icons.send_rounded,
                                      size: 16,
                                      color: Colors.black,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
    );
  }

  Widget _buildImageViewer(String url) {
    final isNetwork = url.startsWith('http');

    if (isNetwork) {
      return AuthenticatedCachedImage(
        imageUrl: url,
        fit: BoxFit.contain,
        memCacheWidth: 1080,
        placeholder: (_, __) => const ColoredBox(color: Colors.black),
        errorWidget: (_, __, ___) => const Center(
          child: Icon(Icons.broken_image, color: Colors.white, size: 50),
        ),
      );
    }

    if (kIsWeb) {
      return Image.network(url, fit: BoxFit.contain);
    }

    return Image.file(File(url), fit: BoxFit.contain);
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
}

class _StoryViewerVideoPlayer extends StatefulWidget {
  final String url;
  final bool paused;
  final ValueChanged<double> onProgress;

  const _StoryViewerVideoPlayer({
    super.key,
    required this.url,
    required this.paused,
    required this.onProgress,
  });

  @override
  State<_StoryViewerVideoPlayer> createState() =>
      _StoryViewerVideoPlayerState();
}

class _StoryViewerVideoPlayerState extends State<_StoryViewerVideoPlayer>
    {
  VideoPlayerController? _controller;
  bool _isInitialized = false;
  int _initEpoch = 0;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    _initializeVideo();
  }

  @override
  void dispose() {
    _disposeController();
    super.dispose();
  }

  void _reportProgress() {
    final value = _controller?.value;
    if (value == null || value.duration <= Duration.zero) return;
    final position = value.position.inMilliseconds;
    final duration = value.duration.inMilliseconds;
    if (duration <= 0) return;
    widget.onProgress(value.isCompleted ? 1.0 : (position / duration).clamp(0.0, 0.999));
  }

  @override
  void didUpdateWidget(covariant _StoryViewerVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.url != widget.url) {
      _disposeController();
      _loadFailed = false;
      _initializeVideo();
    } else if (oldWidget.paused != widget.paused) {
      if (widget.paused) {
        _controller?.pause();
      } else {
        _controller?.play();
      }
    }
  }

  Future<void> _initializeVideo() async {
    final epoch = ++_initEpoch;
    VideoPlayerController? tempController;

    try {
      if (widget.url.startsWith('http')) {
        final resolved = await resolveAuthenticatedMediaRequest(widget.url);

        final cachedFile = await MediaCacheManager.instance
            .getOrDownloadMediaFileForKey(
              cacheKey: widget.url,
              downloadUrl: resolved.url,
              headers: resolved.headers,
            );

        if (cachedFile != null) {
          tempController = VideoPlayerController.file(cachedFile);
        } else {
          tempController = VideoPlayerController.networkUrl(
            Uri.parse(resolved.url),
            httpHeaders: resolved.headers ?? const {},
          );
        }
      } else {
        tempController = VideoPlayerController.file(File(widget.url));
      }

      await tempController.initialize();

      if (!mounted || epoch != _initEpoch) {
        await tempController.dispose();
        return;
      }

      _controller = tempController;

      tempController.addListener(_reportProgress);

      setState(() {
        _isInitialized = true;
      });

      if (!widget.paused && mounted) {
        await tempController.play();
      }
    } catch (error) {
      await tempController?.dispose();

      if (mounted && epoch == _initEpoch) {
        _controller = null;
        setState(() => _loadFailed = true);
        debugPrint('Story viewer video error: $error');
      }
    }
  }

  void _disposeController() {
    _initEpoch++;

    final controller = _controller;
    _controller = null;
    _isInitialized = false;

    if (controller != null) {
      controller.removeListener(_reportProgress);
      try {
        controller.pause();
        controller.dispose();
      } catch (e) {
        debugPrint('Error disposing viewer video controller: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;

    if (_loadFailed) {
      return const Center(child: Text('Could not play this video',
          style: TextStyle(color: Colors.white)));
    }
    if (!_isInitialized || controller == null) {
      return const ColoredBox(
        color: Colors.black,
        child: Center(
          child: CircularProgressIndicator(color: Color(0xFF14AE5C)),
        ),
      );
    }

    return Container(
      color: Colors.black,
      alignment: Alignment.center,
      child: AspectRatio(
        aspectRatio: controller.value.aspectRatio,
        child: VideoPlayer(controller),
      ),
    );
  }
}
