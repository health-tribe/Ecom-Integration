import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/network/authenticated_cached_image.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/features/profile/user_profile_page.dart';
import 'package:health_tribe_app/core/services/compliance/content_report_service.dart';
import 'package:health_tribe_app/features/profile/presentation/widgets/report_content_dialog.dart';
import 'package:health_tribe_app/features/profile/presentation/widgets/block_user_dialog.dart';

class CommentsBottomSheet extends ConsumerStatefulWidget {
  final String postId;
  final bool? isDarkMode;

  const CommentsBottomSheet({
    super.key,
    required this.postId,
    this.isDarkMode,
  });

  @override
  ConsumerState<CommentsBottomSheet> createState() => _CommentsBottomSheetState();
}

class _CommentsBottomSheetState extends ConsumerState<CommentsBottomSheet> {
  final TextEditingController _commentController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final FocusNode _focusNode = FocusNode();

  @override
  void dispose() {
    _commentController.dispose();
    _scrollController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _submitComment() {
    final text = _commentController.text.trim();
    if (text.isEmpty) return;

    final posts = ref.read(storyProvider).posts;
    final post = posts.firstWhere(
      (p) => p.id == widget.postId,
      orElse: () => StoryPost(
        id: widget.postId,
        authorName: '',
        imageUrls: [],
        caption: '',
        createdAt: DateTime.now(),
        audience: 'discover',
      ),
    );
    final currentAuth = ref.read(authProvider);
    final currentUserId = currentAuth.user?['id']?.toString() ?? currentAuth.profile?['id']?.toString();
    final isMyPost = post.userId != null && post.userId == currentUserId;
    final isFollowingAuthor = post.userId != null && ref.read(followProvider).isFollowing(post.userId!);
    final isLockedForPrivate = post.isAuthorPrivate && !isMyPost && !isFollowingAuthor;
    if (post.isCommentsDisabled || isLockedForPrivate) return;

    final authorName = currentAuth.displayName.trim().isNotEmpty
        ? currentAuth.displayName.trim()
        : 'You';
    final authorAvatar = currentAuth.profile?['avatar_url']?.toString();

    ref.read(storyProvider.notifier).addComment(
      widget.postId,
      text,
      authorName: authorName,
      authorAvatar: authorAvatar,
      userId: currentUserId,
    );
    _commentController.clear();
    FocusScope.of(context).unfocus();


    // Scroll to the bottom after comment is posted
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent + 80,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _replyToUser(String username) {
    _commentController.text = '@$username ';
    _commentController.selection = TextSelection.fromPosition(
      TextPosition(offset: _commentController.text.length),
    );
    _focusNode.requestFocus();
  }

  Future<void> _toggleCommentLike(String commentId) async {
    HapticFeedback.selectionClick();
    try {
      await ref.read(storyProvider.notifier).toggleCommentLike(widget.postId, commentId);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not update the comment like. Try again.')),
        );
      }
    }
  }

  void _showCommentOptions(StoryComment comment) {
    final isDark = widget.isDarkMode ?? (Theme.of(context).brightness == Brightness.dark);
    showModalBottomSheet(
      context: context,
      backgroundColor: isDark ? const Color(0xFF242424) : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.flag_outlined, color: Colors.redAccent),
                title: const Text(
                  'Report Comment',
                  style: TextStyle(
                    color: Colors.redAccent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  ReportContentDialog.show(
                    context,
                    reportedUserId: comment.userId ?? comment.authorName,
                    contentId: comment.id,
                    contentType: ContentReportType.comment,
                    targetTitle: 'Comment: "${comment.text}"',
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.block_rounded, color: Colors.redAccent),
                title: Text(
                  'Block ${comment.authorName.isNotEmpty ? comment.authorName : "User"}',
                  style: const TextStyle(
                    color: Colors.redAccent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onTap: () async {
                  Navigator.pop(ctx);
                  final blocked = await BlockUserDialog.show(
                    context,
                    userId: comment.userId ?? comment.authorName,
                    userName: comment.authorName,
                    avatarUrl: comment.authorAvatar,
                  );
                  if (blocked == true && mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          '${comment.authorName} has been blocked and removed from your view.',
                        ),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _formatCount(int count) {
    if (count >= 1000000) {
      return '${(count / 1000000).toStringAsFixed(1)}m';
    } else if (count >= 1000) {
      return '${(count / 1000).toStringAsFixed(count % 1000 == 0 ? 0 : 1)}k';
    }
    return count.toString();
  }

  Widget _buildCommentText(String text, bool isDark) {
    final RegExp mentionRegex = RegExp(r'(@[a-zA-Z0-9_]+)');
    final matches = mentionRegex.allMatches(text);

    if (matches.isEmpty) {
      return Text(
        text,
        style: TextStyle(
          fontSize: 13.5,
          height: 1.35,
          color: isDark ? Colors.white.withOpacity(0.9) : const Color(0xFF242424),
        ),
      );
    }

    final List<InlineSpan> spans = [];
    int lastIndex = 0;

    for (final match in matches) {
      if (match.start > lastIndex) {
        spans.add(
          TextSpan(
            text: text.substring(lastIndex, match.start),
            style: TextStyle(
              color: isDark ? Colors.white.withOpacity(0.9) : const Color(0xFF242424),
            ),
          ),
        );
      }

      final mention = match.group(0)!;
      spans.add(
        TextSpan(
          text: mention,
          style: const TextStyle(
            color: Color(0xFF14AE5C), // Vibrant brand green mention highlight
            fontWeight: FontWeight.w600,
          ),
        ),
      );
      lastIndex = match.end;
    }

    if (lastIndex < text.length) {
      spans.add(
        TextSpan(
          text: text.substring(lastIndex),
          style: TextStyle(
            color: isDark ? Colors.white.withOpacity(0.9) : const Color(0xFF242424),
          ),
        ),
      );
    }

    return RichText(
      text: TextSpan(
        style: TextStyle(
          fontSize: 13.5,
          height: 1.35,
          color: isDark ? Colors.white.withOpacity(0.9) : const Color(0xFF242424),
        ),
        children: spans,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDarkMode ?? (Theme.of(context).brightness == Brightness.dark);
    final stories = ref.watch(storyProvider).posts;
    final post = stories.firstWhere(
      (p) => p.id == widget.postId,
      orElse: () => StoryPost(
        id: '',
        authorName: '',
        imageUrls: const [],
        caption: '',
        createdAt: DateTime.now(),
        audience: 'discover',
      ),
    );

    final comments = post.comments;
    final currentAuth = ref.watch(authProvider);
    final myAvatarUrl = currentAuth.profile?['avatar_url']?.toString();
    final myName = currentAuth.displayName;
    final currentUserId = currentAuth.user?['id']?.toString() ?? currentAuth.profile?['id']?.toString();
    final isMyPost = post.userId != null && post.userId == currentUserId;
    final isFollowingAuthor = post.userId != null && ref.watch(followProvider).isFollowing(post.userId!);
    final isLockedForPrivate = post.isAuthorPrivate && !isMyPost && !isFollowingAuthor;


    return Container(
      height: MediaQuery.of(context).size.height * 0.72,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: Column(
        children: [
          // 1. Top Drag Handle
          const SizedBox(height: 10),
          Container(
            width: 44,
            height: 4.5,
            decoration: BoxDecoration(
              color: isDark ? Colors.grey.shade700 : Colors.grey.shade300,
              borderRadius: BorderRadius.circular(3),
            ),
          ),

          // 2. Centered "Comments" Header
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Center(
              child: Text(
                'Comments',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : const Color(0xFF242424),
                ),
              ),
            ),
          ),
          Divider(
            height: 1,
            thickness: 0.8,
            color: isDark ? Colors.white12 : const Color(0xFFEEEEEE),
          ),

          // 3. Comments List
          Expanded(
            child: comments.isEmpty
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.chat_bubble_outline_rounded,
                          size: 56,
                          color: isDark ? Colors.white24 : Colors.grey.shade300,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'No comments yet',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: isDark ? Colors.white70 : const Color(0xFF666666),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Be the first to share your thoughts!',
                          style: TextStyle(
                            fontSize: 13,
                            color: isDark ? Colors.white38 : const Color(0xFF999999),
                          ),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    controller: _scrollController,
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    itemCount: comments.length,
                    itemBuilder: (context, index) {
                      final comment = comments[index];
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10.0),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Commenter Circular Avatar
                            GestureDetector(
                              onTap: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => UserProfilePage(
                                      userId: comment.userId ?? comment.authorName,
                                      userName: comment.authorName,
                                      avatarUrl: comment.authorAvatar,
                                    ),
                                  ),
                                );
                              },
                              child: Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: isDark ? Colors.grey.shade800 : Colors.grey.shade200,
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: comment.authorAvatar != null && comment.authorAvatar!.isNotEmpty
                                    ? AuthenticatedCachedImage(
                                        imageUrl: comment.authorAvatar!,
                                        fit: BoxFit.cover,
                                        errorWidget: (_, __, ___) =>
                                            _buildAvatarFallback(comment.authorName),
                                      )
                                    : _buildAvatarFallback(comment.authorName),
                              ),
                            ),
                            const SizedBox(width: 12),

                            // Comment Details (Username, Text with Green @Mentions, Reply link)
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  GestureDetector(
                                    onTap: () {
                                      Navigator.of(context).push(
                                        MaterialPageRoute(
                                          builder: (_) => UserProfilePage(
                                            userId: comment.userId ?? comment.authorName,
                                            userName: comment.authorName,
                                            avatarUrl: comment.authorAvatar,
                                          ),
                                        ),
                                      );
                                    },
                                    child: Text(
                                      comment.authorName.isNotEmpty ? comment.authorName : 'User Profile',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13.5,
                                        color: isDark ? Colors.white : const Color(0xFF242424),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  _buildCommentText(comment.text, isDark),
                                  const SizedBox(height: 6),
                                  Row(
                                    children: [
                                      GestureDetector(
                                        onTap: () => _replyToUser(comment.authorName),
                                        child: Text(
                                          'Reply',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: isDark ? Colors.white60 : const Color(0xFF777777),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 14),
                                      Text(
                                        comment.timeAgo,
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: isDark ? Colors.white38 : const Color(0xFFAAAAAA),
                                        ),
                                      ),
                                      const SizedBox(width: 14),
                                      GestureDetector(
                                        onTap: () => _showCommentOptions(comment),
                                        behavior: HitTestBehavior.opaque,
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 4,
                                            vertical: 2,
                                          ),
                                          child: Icon(
                                            Icons.more_horiz_rounded,
                                            size: 16,
                                            color: isDark
                                                ? Colors.white38
                                                : const Color(0xFFAAAAAA),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),

                            // Right Side: Heart (Like) Icon + Likes Count
                            Padding(
                              padding: const EdgeInsets.only(left: 8.0, top: 4.0),
                              child: GestureDetector(
                                onTap: () => _toggleCommentLike(comment.id),
                                behavior: HitTestBehavior.opaque,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      comment.isLiked
                                          ? Icons.favorite_rounded
                                          : Icons.favorite_border_rounded,
                                      size: 18,
                                      color: comment.isLiked
                                          ? const Color(0xFFE91E63)
                                          : (isDark ? Colors.white60 : const Color(0xFF777777)),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      _formatCount(comment.likesCount),
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w500,
                                        color: isDark ? Colors.white60 : const Color(0xFF777777),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),

          Divider(
            height: 1,
            thickness: 0.8,
            color: isDark ? Colors.white12 : const Color(0xFFEEEEEE),
          ),

          // 4. Bottom Comment Input Bar
          Padding(
            padding: EdgeInsets.only(
              left: 16,
              right: 16,
              top: 10,
              bottom: MediaQuery.of(context).viewInsets.bottom + 14,
            ),
            child: (post.isCommentsDisabled || isLockedForPrivate)
                ? Container(
                    padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF2A2A2A) : const Color(0xFFF4F4F6),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: isDark ? Colors.white12 : Colors.black12,
                        width: 0.8,
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          post.isCommentsDisabled
                              ? Icons.comments_disabled_rounded
                              : Icons.lock_outline_rounded,
                          size: 18,
                          color: isDark ? Colors.white54 : Colors.black45,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          post.isCommentsDisabled
                              ? 'Comments are turned off for this story'
                              : 'Only approved followers can comment',
                          style: TextStyle(
                            color: isDark ? Colors.white54 : Colors.black54,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  )
                : Row(

                    children: [
                      // User Current Avatar
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: isDark ? Colors.grey.shade800 : Colors.grey.shade200,
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: myAvatarUrl != null && myAvatarUrl.isNotEmpty
                            ? AuthenticatedCachedImage(
                                imageUrl: myAvatarUrl,
                                fit: BoxFit.cover,
                                errorWidget: (_, __, ___) => _buildAvatarFallback(myName),
                              )
                            : _buildAvatarFallback(myName),
                      ),
                      const SizedBox(width: 12),

                      // Text Input Field
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          decoration: BoxDecoration(
                            color: isDark ? const Color(0xFF2A2A2A) : const Color(0xFFF4F4F6),
                            borderRadius: BorderRadius.circular(22),
                            border: Border.all(
                              color: isDark ? Colors.white12 : Colors.black12,
                              width: 0.8,
                            ),
                          ),
                          child: TextField(
                            controller: _commentController,
                            focusNode: _focusNode,
                            style: TextStyle(
                              color: isDark ? Colors.white : const Color(0xFF242424),
                              fontSize: 13.5,
                            ),
                            maxLines: null,
                            textInputAction: TextInputAction.send,
                            onSubmitted: (_) => _submitComment(),
                            decoration: InputDecoration(
                              hintText: 'Add a comment...',
                              hintStyle: TextStyle(
                                color: isDark ? Colors.white38 : const Color(0xFF999999),
                                fontSize: 13.5,
                              ),
                              border: InputBorder.none,
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(vertical: 10),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),

                      // Post / Send Button
                      GestureDetector(
                        onTap: _submitComment,
                        behavior: HitTestBehavior.opaque,
                        child: Container(
                          padding: const EdgeInsets.all(9),
                          decoration: const BoxDecoration(
                            color: Color(0xFF14AE5C),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.arrow_upward_rounded,
                            size: 18,
                            color: Colors.white,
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
          fontSize: 13,
        ),
      ),
    );
  }
}
