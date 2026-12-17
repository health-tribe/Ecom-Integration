import 'package:health_tribe_app/core/constants/api_endpoints.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/compliance/user_block_service.dart';

/// Server-authoritative blocks. No success is reported from local storage alone.
class ApiUserBlockService implements IUserBlockService {
  ApiUserBlockService({this.isSessionCurrent, this.fetchPage});
  final bool Function()? isSessionCurrent;
  final Future<ApiResponse> Function(int offset)? fetchPage;
  Future<List<BlockedUser>>? _inFlightBlockedUsers;

  void _checkSession() {
    if (isSessionCurrent != null && !isSessionCurrent!()) {
      throw StateError('The authenticated account changed');
    }
  }

  static final RegExp _uuid = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
    r'[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  static String _validId(String id) {
    final value = id.trim();
    if (!_uuid.hasMatch(value)) {
      throw ArgumentError.value(id, 'userId', 'A valid UUID is required');
    }
    return value;
  }

  static List<BlockedUser> parseBlockedUsers(dynamic payload) {
    if (payload is! Map || payload['items'] is! List) {
      throw const FormatException('Invalid blocked users response');
    }
    return (payload['items'] as List).map((item) {
      if (item is! Map || item['blocked_user_id'] is! String) {
        throw const FormatException('Invalid blocked user entry');
      }
      final id = _validId(item['blocked_user_id'] as String);
      final name = item['full_name']?.toString().trim();
      final timestamp = item['created_at']?.toString();
      return BlockedUser(
        userId: id,
        userName: name == null || name.isEmpty ? 'User' : name,
        avatarUrl: item['avatar_url']?.toString(),
        blockedAt: DateTime.tryParse(timestamp ?? '')?.toUtc() ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      );
    }).toList(growable: false);
  }

  @override
  Future<List<BlockedUser>> getBlockedUsers() {
    final existing = _inFlightBlockedUsers;
    if (existing != null) {
      return existing;
    }

    final future = _fetchBlockedUsers().whenComplete(() {
      _inFlightBlockedUsers = null;
    });
    _inFlightBlockedUsers = future;
    return future;
  }

  Future<List<BlockedUser>> _fetchBlockedUsers() async {
    final users = <BlockedUser>[];
    for (var offset = 0; ; offset += 100) {
      _checkSession();
      final res = fetchPage != null ? await fetchPage!(offset) : await ApiService.authGet(
        'api/moderation/blocks',
        params: {'limit': '100', 'offset': '$offset'},
        baseUrl: ApiConstants.tribeBaseUrl,
        timeout: const Duration(seconds: 5),
      );
      _checkSession();
      if (!res.success) {
        throw StateError(res.error ?? 'Unable to load blocked accounts');
      }
      final page = parseBlockedUsers(res.data);
      users.addAll(page);
      if (page.length < 100) break;
    }
    return List.unmodifiable(users);
  }

  @override
  Future<Set<String>> getBlockedUserIds() async =>
      (await getBlockedUsers()).map((user) => user.userId).toSet();

  @override
  Future<bool> isUserBlocked(String userId) async =>
      (await getBlockedUserIds()).contains(_validId(userId));

  @override
  Future<BlockUserResult> blockUser({
    required String userId,
    required String userName,
    String? avatarUrl,
    String? reason,
  }) async {
    String target;
    try {
      target = _validId(userId);
    } catch (_) {
      return BlockUserResult.failure('Invalid user identifier.');
    }
    try {
      _checkSession();
      final response = await ApiService.authPut(
        'api/moderation/blocks/$target',
        baseUrl: ApiConstants.tribeBaseUrl,
      );
      _checkSession();
      if (!response.success) {
        return BlockUserResult.failure(response.error ?? 'Failed to block user.');
      }
      if (response.data is! Map || response.data['active'] != true) {
        return BlockUserResult.failure('Block confirmation was invalid.');
      }
      final confirmedId = response.data['user_id']?.toString() ?? '';
      if (!_uuid.hasMatch(confirmedId)) {
        return BlockUserResult.failure('Block identity was not confirmed.');
      }
      return BlockUserResult.success(
        BlockedUser(
          userId: confirmedId,
          userName: userName.trim().isEmpty ? 'User' : userName.trim(),
          avatarUrl: avatarUrl,
          blockedAt: DateTime.now().toUtc(),
          reason: reason,
        ),
        isServerConfirmed: true,
      );
    } catch (_) {
      return BlockUserResult.failure('Unable to block user. Try again.');
    }
  }

  @override
  Future<UnblockUserResult> unblockUser(String userId) async {
    String target;
    try {
      target = _validId(userId);
    } catch (_) {
      return UnblockUserResult.failure(userId, 'Invalid user identifier.');
    }
    try {
      _checkSession();
      final response = await ApiService.authDelete(
        'api/moderation/blocks/$target',
        baseUrl: ApiConstants.tribeBaseUrl,
      );
      _checkSession();
      if (!response.success) {
        return UnblockUserResult.failure(target, response.error ?? 'Unable to unblock user.');
      }
      if (response.data is! Map || response.data['active'] != false ||
          !_uuid.hasMatch(response.data['user_id']?.toString() ?? '')) {
        return UnblockUserResult.failure(target, 'Unblock confirmation was invalid.');
      }
      return UnblockUserResult.success(
        response.data['user_id'].toString(),
        isServerConfirmed: true,
      );
    } catch (_) {
      return UnblockUserResult.failure(target, 'Unable to unblock user. Try again.');
    }
  }

  @override
  Future<void> clearAllBlocked() => Future.error(
    UnsupportedError('Bulk unblocking is not supported by the server API.'),
  );
}
