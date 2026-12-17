import 'package:flutter/foundation.dart';

import '../database/mind_mirror_local_store.dart';
import '../models/workout_model.dart';
import 'api_service.dart';

Map<String, dynamic>? _extractMap(dynamic data) {
  if (data is! Map) {
    return null;
  }

  final map = data is Map<String, dynamic>
      ? data
      : Map<String, dynamic>.from(data as Map);

  for (final key in const ['data', 'session', 'payload', 'result']) {
    final nested = map[key];
    if (nested is Map<String, dynamic>) {
      return _extractMap(nested) ?? nested;
    }
    if (nested is Map) {
      final normalizedNested = Map<String, dynamic>.from(nested);
      return _extractMap(normalizedNested) ?? normalizedNested;
    }
  }

  return map;
}

List<Map<String, dynamic>> _extractList(dynamic data) {
  if (data is List<dynamic>) {
    return data
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  if (data is! Map) {
    return const <Map<String, dynamic>>[];
  }

  final map = data is Map<String, dynamic>
      ? data
      : Map<String, dynamic>.from(data as Map);

  for (final key in const [
    'data',
    'items',
    'results',
    'sessions',
    'history',
    'payload',
    'result',
  ]) {
    final nested = map[key];
    if (nested is List<dynamic>) {
      return nested
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    }
    if (nested is Map) {
      final extracted = _extractList(Map<String, dynamic>.from(nested));
      if (extracted.isNotEmpty) {
        return extracted;
      }
    }
  }

  return const <Map<String, dynamic>>[];
}

List<String> _extractStringList(dynamic data) {
  if (data is List) {
    return data
        .map((item) => item?.toString().trim() ?? '')
        .where((item) => item.isNotEmpty)
        .toList();
  }

  if (data is! Map) {
    return const <String>[];
  }

  final map = data is Map<String, dynamic>
      ? data
      : Map<String, dynamic>.from(data as Map);

  for (final key in const ['data', 'categories', 'items', 'results']) {
    final nested = map[key];
    if (nested is List) {
      return nested
          .map((item) => item?.toString().trim() ?? '')
          .where((item) => item.isNotEmpty)
          .toList();
    }
  }

  return const <String>[];
}

Future<ApiResponse> _getFirstSuccessful(
  List<String> paths, {
  bool auth = false,
}) async {
  ApiResponse? lastResponse;

  for (final path in paths) {
    final response = auth
        ? await ApiService.authGet(path)
        : await ApiService.get(path);
    if (response.success) {
      return response;
    }

    lastResponse = response;

    if (!auth && (response.statusCode == 401 || response.statusCode == 403)) {
      final authResponse = await ApiService.authGet(path);
      if (authResponse.success) {
        return authResponse;
      }
      lastResponse = authResponse;
    }
  }

  return lastResponse ??
      ApiResponse(success: false, error: 'Failed to fetch Mind Mirror data');
}

Future<ApiResponse> _sendRequest(
  String method,
  String path, {
  Map<String, dynamic>? body,
}) {
  switch (method.toUpperCase()) {
    case 'PUT':
      return ApiService.authPut(path, body: body);
    case 'PATCH':
      return ApiService.authPatch(path, body: body);
    default:
      return ApiService.authPost(path, body: body);
  }
}

Future<void> _writeLocalCacheSafely(Future<void> Function() action) async {
  try {
    await action();
  } catch (error) {
    debugPrint('SessionService: Mind Mirror local cache write failed: $error');
  }
}

Future<T?> _readLocalCacheSafely<T>(Future<T> Function() action) async {
  try {
    return await action();
  } catch (error) {
    debugPrint('SessionService: Mind Mirror local cache read failed: $error');
    return null;
  }
}

class SessionService {
  static const String _adminBasePath = 'api/admin/mm/sessions';
  static const List<String> _sessionListPaths = [
    'api/sessions',
    'api/sessions/',
  ];
  static const List<MapEntry<String, String>> _playbackTrackingCandidates = [
    MapEntry('POST', 'api/user/history'),
    MapEntry('POST', 'api/sessions/{id}/history'),
    MapEntry('PUT', 'api/sessions/{id}/progress'),
    MapEntry('PATCH', 'api/sessions/{id}/progress'),
    MapEntry('POST', 'api/sessions/{id}/progress'),
  ];
  static MapEntry<String, String>? _cachedPlaybackTrackingRoute;

  static List<SessionModel> _parseSessions(List<Map<String, dynamic>> raw) {
    final sessions = <SessionModel>[];

    for (final item in raw) {
      try {
        sessions.add(SessionModel.fromJson(item));
      } catch (error, stackTrace) {
        debugPrint(
          'SessionService: Skipping invalid Mind Mirror session payload: '
          '$error\n$stackTrace',
        );
      }
    }

    return sessions;
  }

  static Future<List<SessionModel>> getAllSessions({
    String? type,
    String? query,
  }) async {
    final response = await _getFirstSuccessful(_sessionListPaths);
    List<SessionModel> sessions;
    if (response.success) {
      final raw = _extractList(response.data);
      sessions = _parseSessions(raw);
      await _writeLocalCacheSafely(
        () => MindMirrorLocalStore.saveSessions(sessions),
      );
    } else {
      sessions =
          await _readLocalCacheSafely(MindMirrorLocalStore.getSessions) ??
          const <SessionModel>[];
      if (sessions.isEmpty) {
        throw response.error ?? 'Failed to fetch sessions';
      }
    }

    return sessions.where((session) {
      final matchesType =
          type == null ||
          type.isEmpty ||
          session.filterTag.toUpperCase() == type.toUpperCase();
      final normalizedQuery = query?.trim().toLowerCase() ?? '';
      final matchesQuery =
          normalizedQuery.isEmpty ||
          session.title.toLowerCase().contains(normalizedQuery) ||
          session.description.toLowerCase().contains(normalizedQuery) ||
          session.author.toLowerCase().contains(normalizedQuery);
      return matchesType && matchesQuery;
    }).toList();
  }
  static Future<SessionModel> getSessionDetail(String sessionId) async {
    final normalizedId = sessionId.trim();
    final response = await _getFirstSuccessful([
      'api/sessions/$normalizedId',
      'api/sessions/$normalizedId/',
    ]);
    if (!response.success) {
      final cached = await _readLocalCacheSafely(
        () => MindMirrorLocalStore.getSessionDetail(normalizedId),
      );
      if (cached != null) return cached;
      throw response.error ?? 'Failed to fetch session detail';
    }

    final data = _extractMap(response.data);
    if (data == null) throw 'Session detail response is invalid';
    final session = SessionModel.fromJson(data);
    await _writeLocalCacheSafely(
      () => MindMirrorLocalStore.saveSessionDetail(session),
    );
    return session;
  }

  static Future<void> rateSession(String sessionId, double rating) async {
    final response = await ApiService.authPost(
      'api/sessions/$sessionId/rating',
      body: {'rating': rating},
    );
    if (!response.success) {
      throw response.error ?? 'Failed to rate session';
    }
  }

  static Future<List<String>> getCategories() async {
    final response = await ApiService.get('api/categories');
    if (!response.success) {
      final cached =
          await _readLocalCacheSafely(MindMirrorLocalStore.getCategories) ??
          const <String>[];
      if (cached.isNotEmpty) return cached;
      throw response.error ?? 'Failed to fetch categories';
    }

    final categories = _extractStringList(response.data);
    await _writeLocalCacheSafely(
      () => MindMirrorLocalStore.saveCategories(categories),
    );
    return categories;
  }

  static Future<List<SessionModel>> getUserHistory() async {
    final response = await ApiService.authGet('api/user/history');
    if (!response.success) {
      final cached =
          await _readLocalCacheSafely(MindMirrorLocalStore.getHistory) ??
          const <SessionModel>[];
      if (cached.isNotEmpty) return cached;
      throw response.error ?? 'Failed to fetch playback history';
    }

    final history = _parseSessions(_extractList(response.data));
    await _writeLocalCacheSafely(
      () => MindMirrorLocalStore.saveHistory(history),
    );
    return history;
  }

  static Future<bool> recordPlaybackProgress(
    String sessionId, {
    required int positionSeconds,
    required int durationSeconds,
    bool completed = false,
  }) async {
    final normalizedId = sessionId.trim();
    if (normalizedId.isEmpty) {
      return false;
    }

    final safePosition = positionSeconds < 0 ? 0 : positionSeconds;
    final safeDuration = durationSeconds < safePosition
        ? safePosition
        : durationSeconds;
    final progress = safeDuration <= 0
        ? 0.0
        : (safePosition / safeDuration).clamp(0.0, 1.0);

    final body = <String, dynamic>{
      'session_id': normalizedId,
      'position_seconds': safePosition,
      'duration_seconds': safeDuration,
      'played_seconds': safePosition,
      'progress': progress,
      'completed': completed,
      'is_completed': completed,
      'status': completed ? 'completed' : 'in_progress',
    };

    final orderedCandidates = <MapEntry<String, String>>[
      if (_cachedPlaybackTrackingRoute != null) _cachedPlaybackTrackingRoute!,
      ..._playbackTrackingCandidates.where(
        (candidate) => candidate != _cachedPlaybackTrackingRoute,
      ),
    ];

    for (final candidate in orderedCandidates) {
      final path = candidate.value.replaceAll('{id}', normalizedId);
      final response = await _sendRequest(candidate.key, path, body: body);
      if (response.success) {
        _cachedPlaybackTrackingRoute = candidate;
        return true;
      }
    }

    debugPrint(
      'SessionService: Failed to record playback progress for session '
      '$normalizedId',
    );
    await _writeLocalCacheSafely(
      () => MindMirrorLocalStore.savePlaybackProgress(
        sessionId: normalizedId,
        payload: body,
      ),
    );
    await _writeLocalCacheSafely(
      () => MindMirrorLocalStore.enqueuePlaybackProgress(
        sessionId: normalizedId,
        payload: body,
      ),
    );
    return true;
  }

  static Future<SessionModel> createAdminSession(
    MindMirrorSessionPayload payload,
  ) async {
    final response = await ApiService.authPost(
      _adminBasePath,
      body: payload.toJson(),
    );
    if (!response.success) {
      throw response.error ?? 'Failed to create MindMirror session';
    }

    final data = _extractMap(response.data);
    if (data == null || data.isEmpty) {
      throw 'MindMirror session create response is invalid';
    }
    return SessionModel.fromJson(data);
  }

  static Future<SessionModel> updateAdminSession(
    String sessionId,
    MindMirrorSessionPayload payload,
  ) async {
    final normalizedId = sessionId.trim();
    if (normalizedId.isEmpty) {
      throw 'Session ID is invalid';
    }

    final response = await ApiService.authPut(
      '$_adminBasePath/$normalizedId',
      body: payload.toJson(),
    );
    if (!response.success) {
      throw response.error ?? 'Failed to update MindMirror session';
    }

    final data = _extractMap(response.data);
    if (data == null || data.isEmpty) {
      throw 'MindMirror session update response is invalid';
    }
    return SessionModel.fromJson(data);
  }
}
