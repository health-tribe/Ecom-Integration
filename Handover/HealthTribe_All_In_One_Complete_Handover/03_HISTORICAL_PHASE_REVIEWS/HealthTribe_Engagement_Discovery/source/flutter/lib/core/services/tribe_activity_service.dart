import '../models/snapshot_model.dart';
import '../models/tribe_model.dart';
import 'snapshot_service.dart';

class TribeActivityResult {
  final bool isAvailable;
  final List<TribePost> posts;
  final String? message;

  const TribeActivityResult({
    required this.isAvailable,
    this.posts = const [],
    this.message,
  });
}

class TribeActivityService {
  static Future<TribeActivityResult> getPosts(String tribeId) async {
    final snapshots = await SnapshotService.getTribeFeed(tribeId);

    return TribeActivityResult(
      isAvailable: true,
      posts: snapshots.map(_mapSnapshotToPost).toList(),
    );
  }

  static Future<void> createPost(
    String tribeId, {
    required String content,
    String? mediaUrl,
    String? mediaType,
  }) async {
    final cleanedTribeId = tribeId.trim();
    if (cleanedTribeId.isEmpty) {
      throw Exception('Invalid community id.');
    }

    final normalizedMediaUrl = mediaUrl?.trim() ?? '';
    if (normalizedMediaUrl.isEmpty) {
      throw Exception('Please add an image to post in activity.');
    }

    await SnapshotService.createSnapshot(
      imageUrl: normalizedMediaUrl,
      target: 'TRIBE',
      targetId: cleanedTribeId,
      caption: content.trim().isEmpty ? null : content.trim(),
    );
  }

  static Future<void> deletePost(String tribeId, String postId) async {
    final cleanedPostId = postId.trim();
    if (cleanedPostId.isEmpty) {
      throw Exception('Invalid post id.');
    }
    await SnapshotService.deleteSnapshot(cleanedPostId);
  }

  static Future<TribePost?> updatePostCaption(
    String tribeId,
    String postId, {
    required String caption,
  }) async {
    final cleanedTribeId = tribeId.trim();
    if (cleanedTribeId.isEmpty) {
      throw Exception('Invalid community id.');
    }

    final cleanedPostId = postId.trim();
    if (cleanedPostId.isEmpty) {
      throw Exception('Invalid post id.');
    }

    final cleanedCaption = caption.trim();
    if (cleanedCaption.isEmpty) {
      throw Exception('Caption cannot be empty.');
    }

    final updated = await SnapshotService.updateSnapshotCaption(
      snapshotId: cleanedPostId,
      caption: cleanedCaption,
    );

    if (updated == null) return null;
    return _mapSnapshotToPost(updated);
  }

  static TribePost _mapSnapshotToPost(SnapshotItem snapshot) {
    return TribePost(
      id: snapshot.id,
      tribeId: snapshot.targetId ?? '',
      authorId: snapshot.authorId,
      authorName: snapshot.authorName,
      authorAvatar: snapshot.authorAvatar,
      content: _resolveContent(snapshot),
      mediaUrl: snapshot.imageUrl.isNotEmpty ? snapshot.imageUrl : null,
      mediaType: snapshot.imageUrl.isNotEmpty ? 'image' : null,
      createdAt: snapshot.createdAt ?? DateTime.now(),
    );
  }

  static String _resolveContent(SnapshotItem snapshot) {
    final caption = snapshot.caption?.trim();
    if (caption != null && caption.isNotEmpty) {
      return caption;
    }
    return 'Shared a snapshot';
  }
}
