import 'package:health_tribe_app/core/constants/api_endpoints.dart';
import 'package:health_tribe_app/core/services/api_service.dart';

/// Directional mute state is stored in PostgreSQL; never use local-only success.
/// Server-provided mute entry. Mute is private to the current viewer.
class MutedUser {
  final String userId;
  final String displayName;
  final String? avatarUrl;
  final DateTime? mutedAt;

  const MutedUser({
    required this.userId,
    required this.displayName,
    this.avatarUrl,
    this.mutedAt,
  });
}

class ApiUserMuteService {
  ApiUserMuteService({this.isSessionCurrent, this.request});
  final bool Function()? isSessionCurrent;
  final Future<ApiResponse> Function(
    String method,
    String path,
    Map<String, String>? params,
  )?
  request;
  Future<List<MutedUser>>? _inFlightMutedUsers;

  Future<ApiResponse> _request(
    String method,
    String path, {
    Map<String, String>? params,
  }) async {
    void check() {
      if (isSessionCurrent != null && !isSessionCurrent!()) {
        throw StateError('The authenticated account changed');
      }
    }

    check();
    final response = request != null
        ? await request!(method, path, params)
        : switch (method) {
            'GET' => await ApiService.authGet(
              path,
              params: params,
              baseUrl: ApiConstants.tribeBaseUrl,
              timeout: const Duration(seconds: 5),
            ),
            'PUT' => await ApiService.authPut(
              path,
              baseUrl: ApiConstants.tribeBaseUrl,
            ),
            'DELETE' => await ApiService.authDelete(
              path,
              baseUrl: ApiConstants.tribeBaseUrl,
            ),
            _ => throw ArgumentError('Unsupported mute method'),
          };
    check();
    return response;
  }

  static final RegExp _uuid = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
    r'[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  static Set<String> parseMutedIds(dynamic payload) {
    if (payload is! Map || payload['items'] is! List) {
      throw const FormatException('Invalid muted accounts response');
    }
    return (payload['items'] as List).map((item) {
      if (item is! Map ||
          item['muted_user_id'] is! String ||
          !_uuid.hasMatch(item['muted_user_id'] as String)) {
        throw const FormatException('Invalid muted user entry');
      }
      return (item['muted_user_id'] as String).toLowerCase();
    }).toSet();
  }

  static List<MutedUser> parseMutedUsers(dynamic payload) {
    if (payload is! Map || payload['items'] is! List) {
      throw const FormatException('Invalid muted accounts response');
    }
    return (payload['items'] as List)
        .map((item) {
          if (item is! Map ||
              item['muted_user_id'] is! String ||
              !_uuid.hasMatch(item['muted_user_id'] as String)) {
            throw const FormatException('Invalid muted user entry');
          }
          final name = item['full_name']?.toString().trim() ?? '';
          final image = item['avatar_url']?.toString().trim() ?? '';
          return MutedUser(
            userId: (item['muted_user_id'] as String).toLowerCase(),
            displayName: name.isNotEmpty ? name : 'User',
            avatarUrl: image.isNotEmpty ? image : null,
            mutedAt: DateTime.tryParse(item['created_at']?.toString() ?? ''),
          );
        })
        .toList(growable: false);
  }

  Future<List<MutedUser>> getMutedUsers() {
    final existing = _inFlightMutedUsers;
    if (existing != null) {
      return existing;
    }

    final future = _fetchMutedUsers().whenComplete(() {
      _inFlightMutedUsers = null;
    });
    _inFlightMutedUsers = future;
    return future;
  }

  Future<List<MutedUser>> _fetchMutedUsers() async {
    final result = <String, MutedUser>{};
    for (var offset = 0; ; offset += 100) {
      final res = await _request(
        'GET',
        'api/moderation/mutes',
        params: {'limit': '100', 'offset': '$offset'},
      );
      if (!res.success) throw StateError(res.error ?? 'Unable to load mutes');
      final page = parseMutedUsers(res.data);
      for (final user in page) {
        result[user.userId] = user;
      }
      if (page.length < 100) break;
    }
    return List.unmodifiable(result.values);
  }

  Future<Set<String>> getMutedUserIds() async =>
      (await getMutedUsers()).map((user) => user.userId).toSet();

  Future<void> setMuted(String userId, bool muted) async {
    final id = userId.trim().toLowerCase();
    if (!_uuid.hasMatch(id)) throw ArgumentError('Invalid muted user UUID');
    final path = 'api/moderation/mutes/$id';
    final response = await _request(muted ? 'PUT' : 'DELETE', path);
    if (!response.success) {
      throw StateError(response.error ?? 'Unable to update mute');
    }
    if (response.data is! Map ||
        response.data['active'] != muted ||
        response.data['user_id']?.toString().toLowerCase() != id) {
      throw StateError('Mute confirmation did not match the request');
    }
  }
}
