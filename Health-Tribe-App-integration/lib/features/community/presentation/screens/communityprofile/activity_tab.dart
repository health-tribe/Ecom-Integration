import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/models/tribe_model.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/app_permission_service.dart';
import 'package:health_tribe_app/core/services/snapshot_service.dart';
import 'package:health_tribe_app/core/services/tribe_activity_service.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as path;

class ActivityTab extends StatefulWidget {
  final String tribeId;

  const ActivityTab({super.key, required this.tribeId});

  @override
  State<ActivityTab> createState() => _ActivityTabState();
}

class _ActivityTabState extends State<ActivityTab> {
  final _contentController = TextEditingController();
  final _picker = ImagePicker();

  List<TribePost> _posts = const [];
  bool _loading = true;
  bool _posting = false;
  bool _pickingMedia = false;
  final Set<String> _updatingPostIds = <String>{};
  File? _selectedMedia;
  String _currentUserId = '';
  String? _message;
  String? _composerError;

  @override
  void initState() {
    super.initState();
    _loadCurrentUserId();
    _loadPosts();
  }

  @override
  void dispose() {
    _contentController.dispose();
    super.dispose();
  }

  Future<void> _loadPosts() async {
    setState(() {
      _loading = true;
      _message = null;
    });

    try {
      final result = await TribeActivityService.getPosts(widget.tribeId);
      setState(() {
        _posts = result.posts;
        _message = result.message;
      });
    } catch (e) {
      setState(() => _message = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pickMedia() async {
    if (_pickingMedia || _posting) return;
    setState(() => _pickingMedia = true);
    try {
      if (!await AppPermissionService.requestGalleryImages()) return;

      final file = await _picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 92,
      );
      if (file == null || !mounted) return;
      setState(() {
        _selectedMedia = File(file.path);
        _composerError = null;
      });
    } finally {
      if (mounted) {
        setState(() => _pickingMedia = false);
      }
    }
  }

  Future<void> _loadCurrentUserId() async {
    final userId = (await ApiService.userId)?.trim() ?? '';
    if (!mounted) return;
    setState(() => _currentUserId = userId);
  }

  Future<void> _post() async {
    if (_posting) return;

    final media = _selectedMedia;
    if (media == null) {
      setState(() => _composerError = 'Please add media before posting.');
      return;
    }

    setState(() {
      _posting = true;
      _composerError = null;
    });

    try {
      final upload = await SnapshotService.requestUploadUrl(
        path.basename(media.path),
      );
      await SnapshotService.uploadFile(
        file: media,
        uploadUrl: upload.uploadUrl,
      );

      await TribeActivityService.createPost(
        widget.tribeId,
        content: _contentController.text.trim(),
        mediaUrl: upload.fileUrl,
        mediaType: 'image',
      );

      if (!mounted) return;
      setState(() {
        _contentController.clear();
        _selectedMedia = null;
      });
      await _loadPosts();
    } catch (e) {
      if (!mounted) return;
      setState(() => _composerError = e.toString());
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) {
        setState(() => _posting = false);
      }
    }
  }

  Future<void> _onPostActionSelected(TribePost post, String action) async {
    if (action == 'edit') {
      await _editPostCaption(post);
      return;
    }

    if (action != 'delete') return;
    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Delete Post'),
        content: const Text('Are you sure you want to delete this post?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (shouldDelete != true) return;

    try {
      await TribeActivityService.deletePost(widget.tribeId, post.id);
      if (!mounted) return;
      setState(
        () => _posts = _posts.where((item) => item.id != post.id).toList(),
      );
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Post deleted')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Failed to delete post: $e')));
    }
  }

  Future<void> _editPostCaption(TribePost post) async {
    if (_updatingPostIds.contains(post.id)) return;

    final initialCaption = post.content.trim() == 'Shared a snapshot'
        ? ''
        : post.content.trim();
    final controller = TextEditingController(text: initialCaption);

    try {
      final updatedCaption = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: const Text('Edit Caption'),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 500,
            minLines: 2,
            maxLines: 5,
            decoration: const InputDecoration(
              hintText: 'Update your caption',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, controller.text.trim()),
              child: const Text('Save'),
            ),
          ],
        ),
      );

      if (updatedCaption == null) return;
      if (updatedCaption.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Caption cannot be empty')),
        );
        return;
      }

      setState(() => _updatingPostIds.add(post.id));
      final updatedPost = await TribeActivityService.updatePostCaption(
        widget.tribeId,
        post.id,
        caption: updatedCaption,
      );

      if (!mounted) return;
      setState(() {
        _posts = _posts.map((item) {
          if (item.id != post.id) return item;
          return updatedPost ??
              TribePost(
                id: item.id,
                tribeId: item.tribeId,
                authorId: item.authorId,
                authorName: item.authorName,
                authorAvatar: item.authorAvatar,
                content: updatedCaption,
                mediaUrl: item.mediaUrl,
                mediaType: item.mediaType,
                createdAt: item.createdAt,
              );
        }).toList();
      });

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Caption updated')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Failed to update caption: $e')));
    } finally {
      controller.dispose();
      if (mounted) {
        setState(() => _updatingPostIds.remove(post.id));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    final bottomSafeInset = MediaQuery.of(context).viewPadding.bottom;

    return RefreshIndicator(
      onRefresh: _loadPosts,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + bottomSafeInset),
        children: [
          _buildComposerCard(),
          const SizedBox(height: 16),
          if (_message != null)
            _buildInfoCard(_message!)
          else if (_posts.isEmpty)
            _buildInfoCard('No posts yet. Be the first one to share progress.')
          else
            ..._posts.map(
              (post) => Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: _buildPostCard(post),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildComposerCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _avatar(name: 'You'),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _contentController,
                  maxLength: 400,
                  maxLines: 3,
                  minLines: 2,
                  decoration: InputDecoration(
                    hintText:
                        'Share achievements and your thoughts and progress with your community',
                    hintStyle: const TextStyle(
                      color: Colors.grey,
                      fontSize: 12,
                    ),
                    counterText: '',
                    isDense: true,
                    contentPadding: const EdgeInsets.all(12),
                    filled: true,
                    fillColor: const Color(0xFFF5F6F8),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (_selectedMedia != null) ...[
            const SizedBox(height: 12),
            Stack(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Image.file(
                    _selectedMedia!,
                    width: double.infinity,
                    height: 170,
                    fit: BoxFit.cover,
                  ),
                ),
                Positioned(
                  top: 8,
                  right: 8,
                  child: InkWell(
                    onTap: _posting
                        ? null
                        : () => setState(() => _selectedMedia = null),
                    borderRadius: BorderRadius.circular(999),
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.55),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.close,
                        size: 16,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (_composerError != null) ...[
            const SizedBox(height: 8),
            Text(
              _composerError!,
              style: const TextStyle(color: Colors.red, fontSize: 12),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              TextButton.icon(
                onPressed: (_posting || _pickingMedia) ? null : _pickMedia,
                icon: _pickingMedia
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.image_outlined, color: Colors.black),
                label: const Text(
                  'Add Media',
                  style: TextStyle(color: Colors.black),
                ),
              ),
              const Spacer(),
              SizedBox(
                height: 38,
                child: ElevatedButton(
                  onPressed: _posting ? null : _post,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1FB65B),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 22),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(30),
                    ),
                  ),
                  child: _posting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text('Post'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildInfoCard(String message) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: TextStyle(color: Colors.grey.shade700),
      ),
    );
  }

  Widget _buildPostCard(TribePost post) {
    final hasMedia = post.mediaUrl?.trim().isNotEmpty == true;
    final canManagePost = hasMedia && post.authorId.trim() == _currentUserId;
    final isUpdatingCaption = _updatingPostIds.contains(post.id);

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 12,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _avatar(name: post.authorName, avatarUrl: post.authorAvatar),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      post.authorName?.trim().isNotEmpty == true
                          ? post.authorName!
                          : 'Member',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      post.timeAgo,
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey.shade600,
                      ),
                    ),
                  ],
                ),
              ),
              if (canManagePost && isUpdatingCaption)
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else if (canManagePost)
                PopupMenuButton<String>(
                  icon: Icon(Icons.more_vert, color: Colors.grey.shade500),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  elevation: 3,
                  onSelected: (value) => _onPostActionSelected(post, value),
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'edit',
                      child: Row(
                        children: [
                          Icon(Icons.edit_outlined, size: 18),
                          SizedBox(width: 10),
                          Text('Edit'),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      value: 'delete',
                      child: Row(
                        children: [
                          Icon(
                            Icons.delete_outline,
                            size: 18,
                            color: Colors.red.shade400,
                          ),
                          const SizedBox(width: 10),
                          Text(
                            'Delete',
                            style: TextStyle(color: Colors.red.shade400),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
            ],
          ),
          if (post.content.trim().isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              post.content,
              style: const TextStyle(fontSize: 14, height: 1.4),
            ),
          ],
          if (hasMedia) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: CachedNetworkImage(
                imageUrl: post.mediaUrl!,
                width: double.infinity,
                height: 210,
                fit: BoxFit.cover,
                errorWidget: (_, __, ___) => Container(
                  height: 210,
                  width: double.infinity,
                  alignment: Alignment.center,
                  color: const Color(0xFFF3F4F6),
                  child: const Icon(Icons.broken_image_outlined),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _avatar({String? name, String? avatarUrl}) {
    final trimmedName = name?.trim();
    final initial = trimmedName != null && trimmedName.isNotEmpty
        ? trimmedName.substring(0, 1).toUpperCase()
        : 'U';

    return CircleAvatar(
      radius: 18,
      backgroundColor: const Color(0xFFE6F4EA),
      backgroundImage: avatarUrl != null && avatarUrl.trim().isNotEmpty
          ? CachedNetworkImageProvider(avatarUrl)
          : null,
      child: avatarUrl != null && avatarUrl.trim().isNotEmpty
          ? null
          : Text(
              initial,
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: Color(0xFF1FB65B),
              ),
            ),
    );
  }
}
