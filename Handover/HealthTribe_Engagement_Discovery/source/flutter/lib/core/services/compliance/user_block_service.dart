import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class BlockedUser {
  final String userId;
  final String userName;
  final String? avatarUrl;
  final DateTime blockedAt;
  final String? reason;

  const BlockedUser({
    required this.userId,
    required this.userName,
    this.avatarUrl,
    required this.blockedAt,
    this.reason,
  });

  Map<String, dynamic> toJson() => {
    'userId': userId,
    'userName': userName,
    'avatarUrl': avatarUrl,
    'blockedAt': blockedAt.toIso8601String(),
    'reason': reason,
  };

  factory BlockedUser.fromJson(Map<String, dynamic> json) => BlockedUser(
    userId: json['userId'] as String? ?? '',
    userName: json['userName'] as String? ?? 'User',
    avatarUrl: json['avatarUrl'] as String?,
    blockedAt:
        DateTime.tryParse(json['blockedAt'] as String? ?? '') ?? DateTime.now(),
    reason: json['reason'] as String?,
  );
}

class BlockUserResult {
  final bool success;
  final BlockedUser? blockedUser;
  final String? errorMessage;
  final bool isServerConfirmed;

  const BlockUserResult({
    required this.success,
    this.blockedUser,
    this.errorMessage,
    this.isServerConfirmed = false,
  });

  factory BlockUserResult.success(
    BlockedUser user, {
    bool isServerConfirmed = false,
  }) => BlockUserResult(
    success: true,
    blockedUser: user,
    isServerConfirmed: isServerConfirmed,
  );

  factory BlockUserResult.failure(String error) => BlockUserResult(
    success: false,
    errorMessage: error,
    isServerConfirmed: false,
  );
}

class UnblockUserResult {
  final bool success;
  final String userId;
  final String? errorMessage;
  final bool isServerConfirmed;

  const UnblockUserResult({
    required this.success,
    required this.userId,
    this.errorMessage,
    this.isServerConfirmed = false,
  });

  factory UnblockUserResult.success(
    String userId, {
    bool isServerConfirmed = false,
  }) => UnblockUserResult(
    success: true,
    userId: userId,
    isServerConfirmed: isServerConfirmed,
  );

  factory UnblockUserResult.failure(String userId, String error) =>
      UnblockUserResult(
        success: false,
        userId: userId,
        errorMessage: error,
        isServerConfirmed: false,
      );
}

/// Abstract contract for user blocking and unblocking.
abstract class IUserBlockService {
  Future<List<BlockedUser>> getBlockedUsers();

  Future<bool> isUserBlocked(String userId);

  Future<Set<String>> getBlockedUserIds();

  Future<BlockUserResult> blockUser({
    required String userId,
    required String userName,
    String? avatarUrl,
    String? reason,
  });

  Future<UnblockUserResult> unblockUser(String userId);

  Future<void> clearAllBlocked();
}

/// Replaceable Mock / Local persistent implementation of [IUserBlockService].
///
/// NOTE: Stores blocked accounts in local SharedPreferences for immediate
/// client-side feed filtering and Apple App Store compliance. This is clearly
/// documented as a local mock until the backend server-side blocking API is
/// connected.
class MockUserBlockService implements IUserBlockService {
  static const String _prefKeyBlockedList = 'compliance_blocked_users_json_v1';

  final List<BlockedUser> _inMemoryList = [];
  bool _initialized = false;

  Future<void> _ensureLoaded() async {
    if (_initialized) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefKeyBlockedList);
      if (raw != null && raw.isNotEmpty) {
        final List<dynamic> decoded = jsonDecode(raw) as List<dynamic>;
        _inMemoryList.clear();
        for (final item in decoded) {
          if (item is Map<String, dynamic>) {
            _inMemoryList.add(BlockedUser.fromJson(item));
          }
        }
      }
    } catch (e) {
      debugPrint('[UserBlockService] Error reading local blocked list: $e');
    } finally {
      _initialized = true;
    }
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode(_inMemoryList.map((u) => u.toJson()).toList());
      await prefs.setString(_prefKeyBlockedList, encoded);
    } catch (e) {
      debugPrint('[UserBlockService] Error saving local blocked list: $e');
    }
  }

  @override
  Future<List<BlockedUser>> getBlockedUsers() async {
    await _ensureLoaded();
    return List.unmodifiable(_inMemoryList);
  }

  @override
  Future<bool> isUserBlocked(String userId) async {
    await _ensureLoaded();
    return _inMemoryList.any((u) => u.userId == userId);
  }

  @override
  Future<Set<String>> getBlockedUserIds() async {
    await _ensureLoaded();
    return _inMemoryList.map((u) => u.userId).toSet();
  }

  @override
  Future<BlockUserResult> blockUser({
    required String userId,
    required String userName,
    String? avatarUrl,
    String? reason,
  }) async {
    if (userId.trim().isEmpty) {
      return BlockUserResult.failure('Cannot block empty user ID.');
    }

    await _ensureLoaded();

    // Check if already blocked to avoid duplicates
    final existingIndex = _inMemoryList.indexWhere((u) => u.userId == userId);
    if (existingIndex != -1) {
      return BlockUserResult.success(
        _inMemoryList[existingIndex],
        isServerConfirmed: false,
      );
    }

    final blocked = BlockedUser(
      userId: userId,
      userName: userName.isNotEmpty ? userName : 'User $userId',
      avatarUrl: avatarUrl,
      blockedAt: DateTime.now().toUtc(),
      reason: reason,
    );

    _inMemoryList.add(blocked);
    await _persist();

    debugPrint(
      '[Compliance][MockUserBlockService] User $userId ($userName) blocked locally. '
      '(Note: Backend blocking API pending; client feed filtered).',
    );

    return BlockUserResult.success(blocked, isServerConfirmed: false);
  }

  @override
  Future<UnblockUserResult> unblockUser(String userId) async {
    await _ensureLoaded();

    final removedCount = _inMemoryList.where((u) => u.userId == userId).length;
    if (removedCount == 0) {
      return UnblockUserResult.failure(userId, 'User was not blocked.');
    }

    _inMemoryList.removeWhere((u) => u.userId == userId);
    await _persist();

    debugPrint(
      '[Compliance][MockUserBlockService] User $userId unblocked locally.',
    );

    return UnblockUserResult.success(userId, isServerConfirmed: false);
  }

  @override
  Future<void> clearAllBlocked() async {
    _inMemoryList.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefKeyBlockedList);
    } catch (_) {}
  }
}
