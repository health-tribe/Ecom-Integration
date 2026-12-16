import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/models/follow_model.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/follow_service.dart';

class FollowState {
  final Set<String> followingIds;
  final Set<String> pendingRequestIds;
  final Map<String, int> followersCountMap;
  final Map<String, int> followingCountMap;
  final bool isLoading;
  final String? errorMessage;

  const FollowState({
    this.followingIds = const {},
    this.pendingRequestIds = const {},
    this.followersCountMap = const {},
    this.followingCountMap = const {},
    this.isLoading = false,
    this.errorMessage,
  });

  FollowButtonState getButtonState(String targetUserId) {
    if (followingIds.contains(targetUserId)) {
      return FollowButtonState.following;
    }
    if (pendingRequestIds.contains(targetUserId)) {
      return FollowButtonState.requested;
    }
    return FollowButtonState.follow;
  }

  bool isFollowing(String targetUserId) => followingIds.contains(targetUserId);
  bool isRequested(String targetUserId) =>
      pendingRequestIds.contains(targetUserId);
  bool isPending(String targetUserId) =>
      pendingRequestIds.contains(targetUserId);

  int getFollowersCount(String targetUserId, int fallback) {
    final mapped = followersCountMap[targetUserId];
    if (mapped != null) return mapped;
    return fallback;
  }

  int getFollowingCount(String targetUserId, int fallback) {
    final mapped = followingCountMap[targetUserId];
    if (mapped != null) return mapped;
    return fallback;
  }

  FollowState copyWith({
    Set<String>? followingIds,
    Set<String>? pendingRequestIds,
    Map<String, int>? followersCountMap,
    Map<String, int>? followingCountMap,
    bool? isLoading,
    String? errorMessage,
  }) {
    return FollowState(
      followingIds: followingIds ?? this.followingIds,
      pendingRequestIds: pendingRequestIds ?? this.pendingRequestIds,
      followersCountMap: followersCountMap ?? this.followersCountMap,
      followingCountMap: followingCountMap ?? this.followingCountMap,
      isLoading: isLoading ?? this.isLoading,
      errorMessage: errorMessage,
    );
  }
}

class FollowNotifier extends StateNotifier<FollowState> {
  FollowNotifier({
    bool autoInitialize = true,
    Future<void> Function(String viewerId, String targetId)?
    invalidateRelationships,
    Future<List<FollowUser>> Function({String? userId, bool forceRefresh})?
    loadFollowing,
    Future<List<FollowUser>> Function({String? userId, bool forceRefresh})?
    loadFollowers,
  }) : _invalidateRelationships = invalidateRelationships,
       _loadFollowing = loadFollowing,
       _loadFollowers = loadFollowers,
       super(const FollowState()) {
    if (autoInitialize) {
      init();
    }
  }

  final Future<void> Function(String viewerId, String targetId)?
  _invalidateRelationships;
  final Future<List<FollowUser>> Function({String? userId, bool forceRefresh})?
  _loadFollowing;
  final Future<List<FollowUser>> Function({String? userId, bool forceRefresh})?
  _loadFollowers;

  // Invalidate older fetches when newer fetches or follow actions start.
  int _revision = 0;

  Future<void> init([String? userId]) async {
    final revision = ++_revision;
    state = state.copyWith(isLoading: true);
    final loadFollowing = _loadFollowing;
    try {
      final targetUserId = (userId ?? await ApiService.userId)?.trim() ?? '';
      if (targetUserId.isEmpty) {
        throw StateError('No authenticated user for following refresh');
      }
      final following = loadFollowing != null
          ? await loadFollowing(userId: targetUserId, forceRefresh: true)
          : await FollowService.getFollowing(
              userId: targetUserId,
              forceRefresh: true,
            );
      if (!mounted || revision != _revision) return;
      final followingSet = <String>{};
      final pendingSet = <String>{};
      for (final user in following) {
        if (user.status == FollowStatus.pending) {
          pendingSet.add(user.id);
        } else if (user.status == FollowStatus.accepted) {
          followingSet.add(user.id);
        }
      }
      state = state.copyWith(
        followingIds: followingSet,
        pendingRequestIds: pendingSet,
        isLoading: false,
      );
    } catch (e) {
      if (!mounted || revision != _revision) return;
      // Preserve known states: request failures are not an empty follow list.
      state = state.copyWith(isLoading: false, errorMessage: e.toString());
    }
  }

  Future<void> refreshAfterModeration(
    String viewerId,
    String targetId, {
    bool Function()? isCurrent,
  }) async {
    final revision = ++_revision;
    if (isCurrent != null && !isCurrent()) return;
    final invalidateRelationships = _invalidateRelationships;
    if (invalidateRelationships != null) {
      await invalidateRelationships(viewerId, targetId);
    }
    if (isCurrent != null && !isCurrent()) return;

    state = state.copyWith(
      followingIds: {...state.followingIds}..remove(targetId),
      pendingRequestIds: {...state.pendingRequestIds}..remove(targetId),
    );

    final loadFollowing = _loadFollowing;
    final loadFollowers = _loadFollowers;

    List<FollowUser>? following;
    List<FollowUser>? followers;

    await Future.wait([
      () async {
        try {
          following = loadFollowing != null
              ? await loadFollowing(userId: viewerId, forceRefresh: true)
              : await FollowService.getFollowing(
                  userId: viewerId,
                  forceRefresh: true,
                );
        } catch (_) {
          following = null;
        }
      }(),
      () async {
        try {
          followers = loadFollowers != null
              ? await loadFollowers(userId: viewerId, forceRefresh: true)
              : await FollowService.getFollowers(
                  userId: viewerId,
                  forceRefresh: true,
                );
        } catch (_) {
          followers = null;
        }
      }(),
    ]);

    if (!mounted || revision != _revision) return;
    if (isCurrent != null && !isCurrent()) return;

    var updatedFollowingIds = state.followingIds;
    var updatedPendingIds = state.pendingRequestIds;
    var updatedFollowingCountMap = state.followingCountMap;
    var updatedFollowersCountMap = state.followersCountMap;

    if (following != null) {
      final followingSet = <String>{};
      final pendingSet = <String>{};
      for (final user in following!) {
        if (user.id == targetId) continue;
        if (user.status == FollowStatus.pending) {
          pendingSet.add(user.id);
        } else if (user.status == FollowStatus.accepted) {
          followingSet.add(user.id);
        }
      }
      updatedFollowingIds = followingSet;
      updatedPendingIds = pendingSet;
      updatedFollowingCountMap = {
        ...updatedFollowingCountMap,
        viewerId: followingSet.length,
      };
    }

    if (followers != null) {
      final followersCount =
          followers!.where((user) => user.id != targetId).length;
      updatedFollowersCountMap = {
        ...updatedFollowersCountMap,
        viewerId: followersCount,
      };
    }

    state = state.copyWith(
      followingIds: updatedFollowingIds,
      pendingRequestIds: updatedPendingIds,
      followingCountMap: updatedFollowingCountMap,
      followersCountMap: updatedFollowersCountMap,
      isLoading: false,
    );
  }

  Future<void> refreshFollowing([String? userId]) => init(userId);

  /// Sets initial stats for a user when loaded from profile summary.
  void setInitialUserStats({
    required String targetUserId,
    required int followersCount,
    required int followingCount,
    required bool isFollowing,
    required FollowStatus status,
  }) {
    final updatedFollowing = {...state.followingIds};
    final updatedPending = {...state.pendingRequestIds};

    if (status == FollowStatus.pending) {
      updatedPending.add(targetUserId);
      updatedFollowing.remove(targetUserId);
    } else if (isFollowing || status == FollowStatus.accepted) {
      updatedFollowing.add(targetUserId);
      updatedPending.remove(targetUserId);
    } else {
      // If we already know target is pending in state, preserve it unless explicitly following/cleared
      if (!state.pendingRequestIds.contains(targetUserId)) {
        updatedFollowing.remove(targetUserId);
        updatedPending.remove(targetUserId);
      }
    }

    state = state.copyWith(
      followingIds: updatedFollowing,
      pendingRequestIds: updatedPending,
      followersCountMap: {
        ...state.followersCountMap,
        targetUserId: followersCount,
      },
      followingCountMap: {
        ...state.followingCountMap,
        targetUserId: followingCount,
      },
    );
  }

  /// Update follow counts for any user directly in state.
  void updateUserCounts(
    String userId, {
    int? followersCount,
    int? followingCount,
  }) {
    final cleanId = userId.trim();
    if (cleanId.isEmpty) return;

    state = state.copyWith(
      followersCountMap: {
        ...state.followersCountMap,
        if (followersCount != null) cleanId: followersCount,
      },
      followingCountMap: {
        ...state.followingCountMap,
        if (followingCount != null) cleanId: followingCount,
      },
    );
  }

  /// Optimistically toggles follow/unfollow with automatic state rollback on failure.
  Future<void> toggleFollow(
    String targetUserId, {
    bool isPrivate = false,
    String? currentUserId,
  }) async {
    final cleanTargetId = targetUserId.trim();
    if (cleanTargetId.isEmpty) return;

    ++_revision;
    final previousState = state;
    final currentlyFollowing = state.followingIds.contains(cleanTargetId);
    final currentlyPending = state.pendingRequestIds.contains(cleanTargetId);

    // 1. Apply Optimistic Button-State Update (do not synthesize follower/following counts
    // before authoritative backend reconciliation)
    if (currentlyFollowing || currentlyPending) {
      // Unfollow / cancel request
      state = state.copyWith(
        followingIds: {...state.followingIds}..remove(cleanTargetId),
        pendingRequestIds: {...state.pendingRequestIds}..remove(cleanTargetId),
      );

      try {
        await FollowService.unfollowUser(cleanTargetId);
      } catch (e) {
        // Rollback state on error
        state = previousState;
        rethrow;
      }
    } else {
      // Follow / send request
      final nextFollowing = isPrivate
          ? state.followingIds
          : {...state.followingIds, cleanTargetId};
      final nextPending = isPrivate
          ? {...state.pendingRequestIds, cleanTargetId}
          : state.pendingRequestIds;

      state = state.copyWith(
        followingIds: nextFollowing,
        pendingRequestIds: nextPending,
      );

      try {
        final actualStatus = await FollowService.followUser(
          targetUserId: cleanTargetId,
          isTargetPrivate: isPrivate,
        );
        if (actualStatus != FollowStatus.accepted &&
            actualStatus != FollowStatus.pending) {
          throw StateError('Unexpected follow status: $actualStatus');
        }
        final accepted = actualStatus == FollowStatus.accepted;
        state = state.copyWith(
          followingIds: accepted
              ? {...state.followingIds, cleanTargetId}
              : ({...state.followingIds}..remove(cleanTargetId)),
          pendingRequestIds: accepted
              ? ({...state.pendingRequestIds}..remove(cleanTargetId))
              : {...state.pendingRequestIds, cleanTargetId},
        );
      } catch (e) {
        // Rollback state on error
        state = previousState;
        rethrow;
      }
    }
  }

  /// Target user accepts an incoming follow request.
  Future<void> acceptRequest(String requesterUserId) async {
    final previousState = state;
    try {
      await FollowService.acceptFollowRequest(requesterUserId);
    } catch (e) {
      state = previousState;
      rethrow;
    }
  }

  /// Target user declines an incoming follow request.
  Future<void> declineRequest(String requesterUserId) async {
    final previousState = state;
    try {
      await FollowService.declineFollowRequest(requesterUserId);
    } catch (e) {
      state = previousState;
      rethrow;
    }
  }
}

final followProvider = StateNotifierProvider<FollowNotifier, FollowState>((
  ref,
) {
  return FollowNotifier();
});
