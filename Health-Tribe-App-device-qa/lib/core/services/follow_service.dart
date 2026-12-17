import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:health_tribe_app/core/constants/api_endpoints.dart';
import 'package:health_tribe_app/core/models/follow_model.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/hive_service.dart';
import 'package:health_tribe_app/core/services/tribe_service.dart';

class FollowService {
  FollowService._();

  static const String _boxName = 'social_cache';
  static const Duration _defaultTtl = Duration(minutes: 5);

  /// Helper to get current authenticated user ID reliably.
  static Future<String?> _resolveCurrentUserId() async {
    final apiId = await ApiService.userId;
    final normalized = apiId?.trim();
    if (normalized == null || normalized.isEmpty) return null;
    return normalized;
  }

  /// Single write: Follow / Request Follow with conflict safety.
  static Future<FollowStatus> followUser({
    required String targetUserId,
    bool isTargetPrivate = false,
  }) async {
    final currentUserId = await _resolveCurrentUserId();
    final cleanTargetId = targetUserId.trim();

    if (currentUserId == null || cleanTargetId.isEmpty) {
      throw StateError('Cannot follow without a valid user session and target');
    }

    final response = await ApiService.authPost(
      'api/users/$cleanTargetId/follow',
      baseUrl: ApiConstants.tribeBaseUrl,
    );

    if (!response.success) {
      debugPrint('FollowService.followUser API error: ${response.error}');
      throw StateError('Failed to follow user: ${response.error}');
    }

    var status = isTargetPrivate ? FollowStatus.pending : FollowStatus.accepted;

    if (response.data is Map) {
      final data = Map<String, dynamic>.from(response.data as Map);
      status = FollowStatus.fromString(data['status']?.toString());
    }
    if (status != FollowStatus.accepted && status != FollowStatus.pending) {
      throw StateError('Unexpected follow response status: $status');
    }

    await _invalidateUserCaches(currentUserId, cleanTargetId);

    return status;
  }

  /// Single write: Unfollow a user or cancel a pending request.
  static Future<void> unfollowUser(String targetUserId) async {
    final currentUserId = await _resolveCurrentUserId();
    final cleanTargetId = targetUserId.trim();

    if (currentUserId == null || cleanTargetId.isEmpty) return;

    final response = await ApiService.authDelete(
      'api/users/$cleanTargetId/follow',
      baseUrl: ApiConstants.tribeBaseUrl,
    );

    if (!response.success) {
      throw response.error ?? 'Failed to unfollow user';
    }

    await _invalidateUserCaches(currentUserId, cleanTargetId);
  }

  /// Accept an incoming follow request.
  static Future<void> acceptFollowRequest(String requesterUserId) async {
    final currentUserId = await _resolveCurrentUserId();
    final cleanRequesterId = requesterUserId.trim();

    if (currentUserId == null || cleanRequesterId.isEmpty) {
      return;
    }

    final response = await ApiService.authPost(
      'api/users/requests/$cleanRequesterId/accept',
      baseUrl: ApiConstants.tribeBaseUrl,
    );

    if (!response.success) {
      throw response.error ?? 'Failed to accept follow request';
    }

    await _invalidateUserCaches(cleanRequesterId, currentUserId);
  }

  /// Decline an incoming follow request.
  static Future<void> declineFollowRequest(String requesterUserId) async {
    final currentUserId = await _resolveCurrentUserId();
    final cleanRequesterId = requesterUserId.trim();

    if (currentUserId == null || cleanRequesterId.isEmpty) {
      return;
    }

    final response = await ApiService.authPost(
      'api/users/requests/$cleanRequesterId/decline',
      baseUrl: ApiConstants.tribeBaseUrl,
    );

    if (!response.success) {
      throw response.error ?? 'Failed to decline follow request';
    }

    await _invalidateUserCaches(cleanRequesterId, currentUserId);
  }

  /// Remove a follower.
  static Future<void> removeFollower(String followerUserId) async {
    final currentUserId = await _resolveCurrentUserId();
    final cleanFollowerId = followerUserId.trim();

    if (currentUserId == null || cleanFollowerId.isEmpty) {
      return;
    }

    final response = await ApiService.authDelete(
      'api/users/followers/$cleanFollowerId',
      baseUrl: ApiConstants.tribeBaseUrl,
    );

    if (!response.success) {
      throw response.error ?? 'Failed to remove follower';
    }

    await _invalidateUserCaches(cleanFollowerId, currentUserId);
  }

  /// Fetches follow counts {followers_count, following_count} directly from API
  static Future<Map<String, int>> getFollowCounts(String userId) async {
    final cleanId = userId.trim();
    if (cleanId.isEmpty) return {'followers_count': 0, 'following_count': 0};

    try {
      final res = await ApiService.authGet(
        'api/users/$cleanId/follow-counts',
        baseUrl: ApiConstants.tribeBaseUrl,
      );
      if (res.success && res.data is Map) {
        final data = Map<String, dynamic>.from(res.data as Map);
        return {
          'followers_count':
              int.tryParse(data['followers_count']?.toString() ?? '0') ?? 0,
          'following_count':
              int.tryParse(data['following_count']?.toString() ?? '0') ?? 0,
        };
      }
    } catch (e) {
      debugPrint('FollowService.getFollowCounts error: $e');
    }

    return {'followers_count': 0, 'following_count': 0};
  }

  /// Fetches single-payload summary stats with fast DB RPC and local caching.
  static Future<UserProfileSummary> getUserProfileSummary({
    required String targetUserId,
    String? viewerId,
    bool forceRefresh = false,
  }) async {
    final cleanTargetId = targetUserId.trim();
    if (cleanTargetId.isEmpty) {
      return const UserProfileSummary();
    }

    final currentViewerId = (viewerId ?? await _resolveCurrentUserId())?.trim();

    final cacheKey = 'summary_${cleanTargetId}_${currentViewerId ?? ""}';

    if (!forceRefresh) {
      final cached = await HiveService.instance.getValidCache(
        _boxName,
        cacheKey,
      );

      if (cached != null && cached is Map) {
        return UserProfileSummary.fromJson(Map<String, dynamic>.from(cached));
      }
    }

    try {
      final res = await ApiService.authGet(
        'api/users/$cleanTargetId',
        baseUrl: ApiConstants.tribeBaseUrl,
      );

      if (res.success && res.data is Map) {
        final data = Map<String, dynamic>.from(res.data as Map);

        final summary = UserProfileSummary(
          followersCount:
              int.tryParse(data['followers_count']?.toString() ?? '0') ?? 0,
          followingCount:
              int.tryParse(data['following_count']?.toString() ?? '0') ?? 0,
          isFollowing: data['is_following'] == true,
          status: FollowStatus.fromString(data['follow_status']?.toString()),
          isPrivate: data['is_private'] == true,
        );

        await HiveService.instance.putCache(
          _boxName,
          cacheKey,
          summary.toJson(),
          ttl: _defaultTtl,
        );

        return summary;
      }

      debugPrint('FollowService.getUserProfileSummary API error: ${res.error}');
    } catch (e) {
      debugPrint('FollowService.getUserProfileSummary API error: $e');
    }

    return const UserProfileSummary();
  }

  /// Fetches real followers for a user using backend API only.
  static Future<List<FollowUser>> getFollowers({
    String? userId,
    bool forceRefresh = false,
  }) async {
    final currentUserId =
        (userId ?? await _resolveCurrentUserId())?.trim() ?? '';

    if (currentUserId.isEmpty) return const [];

    final cacheKey = 'followers_$currentUserId';

    if (!forceRefresh) {
      try {
        final cached = await HiveService.instance.getValidCache(
          _boxName,
          cacheKey,
        );

        if (cached != null && cached is List) {
          return cached
              .map((e) => FollowUser.fromJson(Map<String, dynamic>.from(e)))
              .toList();
        }
      } catch (e) {
        debugPrint('FollowService.getFollowers cache read error: $e');
      }
    }

    try {
      final res = await ApiService.authGet(
        'api/users/$currentUserId/followers',
        baseUrl: ApiConstants.tribeBaseUrl,
      );

      if (!res.success || res.data is! Map) {
        throw res.error ?? 'Failed to load followers';
      }

      final rawList =
          (res.data as Map)['followers'] as List<dynamic>? ?? const [];

      final list = rawList
          .whereType<Map>()
          .map((item) => FollowUser.fromJson(Map<String, dynamic>.from(item)))
          .toList();

      await HiveService.instance.putCache(
        _boxName,
        cacheKey,
        list.map((e) => e.toJson()).toList(),
        ttl: _defaultTtl,
      );

      return list;
    } catch (e) {
      debugPrint('FollowService.getFollowers API error: $e');
      return const [];
    }
  }

  /// Fetches users that [userId] is following using backend API only.
  static Future<List<FollowUser>> getFollowing({
    String? userId,
    bool forceRefresh = false,
  }) async {
    final currentUserId =
        (userId ?? await _resolveCurrentUserId())?.trim() ?? '';

    if (currentUserId.isEmpty)
      throw StateError('No authenticated user for following refresh');

    final cacheKey = 'following_$currentUserId';

    if (!forceRefresh) {
      try {
        final cached = await HiveService.instance.getValidCache(
          _boxName,
          cacheKey,
        );

        if (cached != null && cached is List) {
          return cached
              .map((e) => FollowUser.fromJson(Map<String, dynamic>.from(e)))
              .toList();
        }
      } catch (e) {
        debugPrint('FollowService.getFollowing cache read error: $e');
      }
    }

    try {
      final res = await ApiService.authGet(
        'api/users/$currentUserId/following',
        baseUrl: ApiConstants.tribeBaseUrl,
      );

      if (!res.success || res.data is! Map) {
        throw res.error ?? 'Failed to load following';
      }

      final rawList =
          (res.data as Map)['following'] as List<dynamic>? ?? const [];

      final list = rawList
          .whereType<Map>()
          .map((item) => FollowUser.fromJson(Map<String, dynamic>.from(item)))
          .toList();

      await HiveService.instance.putCache(
        _boxName,
        cacheKey,
        list.map((e) => e.toJson()).toList(),
        ttl: _defaultTtl,
      );

      return list;
    } catch (e) {
      debugPrint('FollowService.getFollowing API error: $e');
      rethrow;
    }
  }

  /// Suggested people to follow.
  static Future<List<FollowUser>> getSuggestedToFollow({int limit = 15}) async {
    final currentUserId = await _resolveCurrentUserId();
    final following = await getFollowing();
    final followedIds = following.map((u) => u.id).toSet();
    if (currentUserId != null && currentUserId.isNotEmpty) {
      followedIds.add(currentUserId);
    }

    final seenIds = <String>{};
    final suggestions = <FollowUser>[];

    final members = await TribeService.getUserSuggestions();
    for (final m in members) {
      if (m.id.isNotEmpty && !followedIds.contains(m.id) && seenIds.add(m.id)) {
        suggestions.add(
          FollowUser(
            id: m.id,
            username: m.name.toLowerCase().replaceAll(RegExp(r'\s+'), '_'),
            displayName: m.name,
            avatarUrl: m.avatarUrl,
            isFollowing: false,
            isFollower: false,
            status: FollowStatus.none,
          ),
        );
        if (suggestions.length >= limit) break;
      }
    }

    return suggestions;
  }

  /// Invalidates local cache entries for both related users.
  static Future<void> _invalidateUserCaches(
    String userId1,
    String userId2,
  ) async {
    try {
      await HiveService.instance.delete(_boxName, 'following_$userId1');
      await HiveService.instance.delete(_boxName, 'followers_$userId1');
      await HiveService.instance.delete(_boxName, 'summary_$userId1');
      await HiveService.instance.delete(
        _boxName,
        'summary_${userId1}_$userId2',
      );
      await HiveService.instance.delete(_boxName, 'summary_${userId1}_');
      await HiveService.instance.delete(_boxName, 'following_$userId2');
      await HiveService.instance.delete(_boxName, 'followers_$userId2');
      await HiveService.instance.delete(_boxName, 'summary_$userId2');
      await HiveService.instance.delete(
        _boxName,
        'summary_${userId2}_$userId1',
      );
      await HiveService.instance.delete(_boxName, 'summary_${userId2}_');
    } catch (_) {}
  }
}
