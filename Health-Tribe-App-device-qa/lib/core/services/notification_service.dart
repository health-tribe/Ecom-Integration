import 'package:flutter/foundation.dart';
import 'package:health_tribe_app/core/constants/api_endpoints.dart';
import '../models/notification_model.dart';
import 'api_service.dart';
import 'buddy_service.dart';
import 'follow_service.dart';

class _NotificationCacheEntry {
  final List<NotificationItem> items;
  final DateTime expiry;

  _NotificationCacheEntry(this.items, Duration ttl)
      : expiry = DateTime.now().add(ttl);

  bool get isExpired => DateTime.now().isAfter(expiry);
}

class NotificationService {
  static final Map<String, _NotificationCacheEntry> _cache = {};
  static const Duration _cacheTtl = Duration(seconds: 45);

  /// Clears in-memory notification caches.
  static void clearCache() {
    _cache.clear();
  }

  /// Returns cached notifications synchronously if available.
  static List<NotificationItem>? getCachedNotifications({String filter = 'ALL'}) {
    final normalizedFilter = _normalizeFilter(filter);
    final entry = _cache[normalizedFilter];
    if (entry != null && !entry.isExpired) {
      return entry.items;
    }
    return null;
  }

  static String _normalizeFilter(String filter) {
    switch (filter.trim().toUpperCase()) {
      case 'ALL':
        return 'ALL';
      case 'CHALLENGES':
      case 'CHALLENGE':
        return 'CHALLENGES';
      case 'INVITES':
      case 'INVITE':
        return 'INVITES';
      case 'REQUESTS':
      case 'REQUEST':
        return 'REQUESTS';
      default:
        return 'ALL';
    }
  }

  static Future<List<NotificationItem>> getNotifications({
    String filter = 'ALL',
    bool? read,
    bool forceRefresh = false,
  }) async {
    final normalizedFilter = _normalizeFilter(filter);
    final cacheKey = '$normalizedFilter:${read ?? "all"}';

    if (!forceRefresh) {
      final cached = _cache[cacheKey];
      if (cached != null && !cached.isExpired) {
        return cached.items;
      }
    }

    final params = {
      'filter': normalizedFilter,
      if (read != null) 'read': read.toString(),
    };

    List<NotificationItem>? items;

    // 1. Try Users-V2 notifications endpoint (primary fast route)
    try {
      final v2Response = await ApiService.authGet(
        'api/users-v2/notifications',
        params: {
          if (read == true) 'unread': 'true',
        },
      );
      if (v2Response.success && v2Response.data != null) {
        final data = v2Response.data is List ? v2Response.data as List : const [];
        items = data
            .whereType<Map>()
            .map((n) => NotificationItem.fromJson(Map<String, dynamic>.from(n)))
            .where((item) {
              if (normalizedFilter == 'ALL') return true;
              if (normalizedFilter == 'CHALLENGES') return item.isChallenge;
              if (normalizedFilter == 'INVITES') return item.isInvite;
              if (normalizedFilter == 'REQUESTS') return item.isRequest;
              return true;
            })
            .toList();
      }
    } catch (e) {
      debugPrint('[NotificationService] V2 getNotifications error: $e');
    }

    // 2. Fallback to api/notifications/ if V2 did not succeed
    if (items == null) {
      try {
        final response = await ApiService.authGet(
          'api/notifications/',
          params: params,
          baseUrl: ApiConstants.tribeBaseUrl,
        );
        if (response.success && response.data != null) {
          final data = response.data is List ? response.data as List : const [];
          items = data
              .whereType<Map>()
              .map((n) => NotificationItem.fromJson(Map<String, dynamic>.from(n)))
              .toList();
        }
      } catch (e) {
        debugPrint('[NotificationService] V1 getNotifications error: $e');
      }
    }

    if (items != null) {
      _cache[cacheKey] = _NotificationCacheEntry(items, _cacheTtl);
      return items;
    }

    // Return stale cache if available upon failure
    final stale = _cache[cacheKey];
    if (stale != null) {
      return stale.items;
    }

    return const [];
  }

  static Future<NotificationItem> createNotification({
    required String userId,
    String? actorId,
    required String notificationType,
    required String title,
    required String body,
    String? actionStatus,
  }) async {
    clearCache();
    final response = await ApiService.authPost(
      'api/notifications/',
      body: {
        'user_id': userId,
        if (actorId != null && actorId.trim().isNotEmpty) 'actor_id': actorId,
        'notification_type': notificationType,
        'title': title,
        'body': body,
        if (actionStatus != null && actionStatus.trim().isNotEmpty)
          'action_status': actionStatus.trim().toUpperCase(),
      },
      baseUrl: ApiConstants.tribeBaseUrl,
    );

    if (response.success && response.data is Map<String, dynamic>) {
      return NotificationItem.fromJson(response.data as Map<String, dynamic>);
    }

    throw response.error ?? 'Failed to create notification';
  }

  static Future<NotificationItem?> markAsRead(String notificationId) async {
    // Update in-memory cache immediately
    _updateLocalItemStatus(notificationId, read: true);

    try {
      final v2Response = await ApiService.authPut(
        'api/users-v2/notifications/$notificationId/read',
        body: {},
      );
      if (v2Response.success && v2Response.data is Map<String, dynamic>) {
        return NotificationItem.fromJson(
          v2Response.data as Map<String, dynamic>,
        );
      }
    } catch (_) {}

    try {
      final fallbackResponse = await ApiService.authPatch(
        'api/notifications/$notificationId/read',
        body: {},
        baseUrl: ApiConstants.tribeBaseUrl,
      );
      if (fallbackResponse.success && fallbackResponse.data is Map<String, dynamic>) {
        return NotificationItem.fromJson(
          fallbackResponse.data as Map<String, dynamic>,
        );
      }
    } catch (_) {}

    return null;
  }

  static Future<void> markAllAsRead() async {
    clearCache();
    try {
      await ApiService.authPut(
        'api/users-v2/notifications/read-all',
        body: {},
      );
    } catch (_) {}
  }

  static Future<void> deleteNotification(String notificationId) async {
    clearCache();
    final response = await ApiService.authDelete(
      'api/notifications/$notificationId',
      baseUrl: ApiConstants.tribeBaseUrl,
    );
    if (!response.success) {
      throw response.error ?? 'Failed to delete notification';
    }
  }

  static Future<InviteItem> respondToInvite(String inviteId, String action) async {
    final response = await ApiService.authPost(
      'api/invites/$inviteId/respond',
      body: {'action': action},
      baseUrl: ApiConstants.tribeBaseUrl,
    );
    if (response.success && response.data is Map<String, dynamic>) {
      return InviteItem.fromJson(response.data as Map<String, dynamic>);
    }
    throw response.error ?? 'Failed to respond to invite';
  }

  static Future<Map<String, dynamic>> respondToRequest(
    String requestId,
    String action,
  ) async {
    final response = await ApiService.authPost(
      'api/requests/$requestId/respond',
      body: {'action': action},
      baseUrl: ApiConstants.tribeBaseUrl,
    );
    if (response.success && response.data is Map<String, dynamic>) {
      return Map<String, dynamic>.from(response.data as Map);
    }
    throw response.error ?? 'Failed to respond to request';
  }

  static Future<ChallengeActionResponse> respondToChallenge(
    String challengeId,
    String action,
  ) async {
    final response = await ApiService.authPost(
      'api/challenges/$challengeId/respond',
      body: {'action': action},
      baseUrl: ApiConstants.tribeBaseUrl,
    );
    if (response.success && response.data is Map<String, dynamic>) {
      return ChallengeActionResponse.fromJson(
        response.data as Map<String, dynamic>,
      );
    }
    throw response.error ?? 'Failed to respond to challenge';
  }

  static Future<void> respondToNotificationAction(
    NotificationItem item,
    String action,
  ) async {
    final normalizedAction = action.trim().toLowerCase();
    final isAccept = normalizedAction == 'accept';
    final actionStatus = isAccept ? 'ACCEPTED' : 'DECLINED';

    // 1. If it's a follow/friend request notification:
    if (item.isFollow || item.isRequest) {
      final targetUserId = item.targetUserId;
      if (targetUserId != null && targetUserId.isNotEmpty) {
        try {
          if (isAccept) {
            await FollowService.acceptFollowRequest(targetUserId);
          } else {
            await FollowService.declineFollowRequest(targetUserId);
          }
        } catch (e) {
          debugPrint('[NotificationService] Follow request response error: $e');
        }
      }

      // Update the notification item state directly
      _updateLocalItemStatus(item.id, actionStatus: actionStatus, read: true);

      // Attempt server update
      try {
        await ApiService.authPatch(
          'api/notifications/${item.id}',
          body: {
            'action_status': actionStatus,
            'read': true,
          },
          baseUrl: ApiConstants.tribeBaseUrl,
        );
      } catch (_) {}

      try {
        await markAsRead(item.id);
      } catch (_) {}

      return;
    }

    // 2. Challenge / Invite actionable notifications
    final challengeError = await _tryCandidateIds(
      item.challengeIdCandidates,
      (id) => respondToChallenge(id, action),
    );
    if (challengeError == null) {
      _updateLocalItemStatus(item.id, actionStatus: actionStatus, read: true);
      await BuddyService.clearChallengeCaches();
      return;
    }

    final inviteError = await _tryCandidateIds(
      item.inviteIdCandidates,
      (id) => respondToInvite(id, action),
    );
    if (inviteError == null) {
      _updateLocalItemStatus(item.id, actionStatus: actionStatus, read: true);
      return;
    }

    // Fallback: update status locally and mark read
    _updateLocalItemStatus(item.id, actionStatus: actionStatus, read: true);
    await markAsRead(item.id);
  }

  static void _updateLocalItemStatus(
    String notificationId, {
    String? actionStatus,
    bool? read,
  }) {
    for (final entry in _cache.values) {
      for (int i = 0; i < entry.items.length; i++) {
        if (entry.items[i].id == notificationId) {
          final old = entry.items[i];
          final updated = NotificationItem(
            id: old.id,
            userId: old.userId,
            actorId: old.actorId,
            notificationType: old.notificationType,
            title: old.title,
            body: old.body,
            read: read ?? old.read,
            actionStatus: actionStatus ?? old.actionStatus,
            createdAt: old.createdAt,
            raw: {
              ...old.raw,
              if (actionStatus != null) 'action_status': actionStatus,
              if (read != null) 'read': read,
            },
          );
          entry.items[i] = updated;
        }
      }
    }
  }

  static Future<String?> _tryCandidateIds(
    List<String> candidateIds,
    Future<void> Function(String id) action,
  ) async {
    if (candidateIds.isEmpty) {
      return 'No actionable notification ID found';
    }

    String? lastError;
    for (final id in candidateIds) {
      try {
        await action(id);
        return null;
      } catch (e) {
        lastError = e.toString();
      }
    }
    return lastError;
  }
}
