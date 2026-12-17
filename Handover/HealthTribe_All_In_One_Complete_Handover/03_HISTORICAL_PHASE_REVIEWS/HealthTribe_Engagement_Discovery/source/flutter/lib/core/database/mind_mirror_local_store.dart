import 'package:health_tribe_app/core/database/local_cache_store.dart';
import 'package:health_tribe_app/core/database/sync_queue_store.dart';
import 'package:health_tribe_app/core/models/workout_model.dart';

class MindMirrorLocalStore {
  const MindMirrorLocalStore._();

  static const String _categoriesKey = 'mind_mirror_categories';
  static const String _sessionsKey = 'mind_mirror_sessions:all';
  static const String _historyKey = 'mind_mirror_history';
  static const String _detailPrefix = 'mind_mirror_session_detail';
  static const String _progressPrefix = 'mind_mirror_progress';
  static const String _progressEntityType = 'mind_mirror_progress';

  static Future<List<String>> getCategories() async {
    final payload = await LocalCacheStore.readMap(_categoriesKey);
    final rawCategories = payload?['categories'];
    if (rawCategories is! List) return const <String>[];

    return rawCategories
        .map((item) => item?.toString().trim() ?? '')
        .where((item) => item.isNotEmpty)
        .toList(growable: false);
  }

  static Future<void> saveCategories(List<String> categories) {
    return LocalCacheStore.writeMap(_categoriesKey, {
      'categories': categories
          .map((category) => category.trim())
          .where((category) => category.isNotEmpty)
          .toList(),
    });
  }

  static Future<List<SessionModel>> getSessions() async {
    final payload = await LocalCacheStore.readMap(_sessionsKey);
    return _parseSessionList(payload?['sessions']);
  }

  static Future<void> saveSessions(List<SessionModel> sessions) {
    return LocalCacheStore.writeMap(_sessionsKey, {
      'sessions': sessions.map(_sessionToJson).toList(),
    });
  }

  static Future<SessionModel?> getSessionDetail(String sessionId) async {
    final normalizedId = sessionId.trim();
    if (normalizedId.isEmpty) return null;

    final payload = await LocalCacheStore.readMap(_detailKey(normalizedId));
    final rawSession = payload?['session'];
    if (rawSession is! Map) return null;

    try {
      return SessionModel.fromJson(Map<String, dynamic>.from(rawSession));
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveSessionDetail(SessionModel session) {
    if (session.id.trim().isEmpty) return Future<void>.value();
    return LocalCacheStore.writeMap(_detailKey(session.id), {
      'session': _sessionToJson(session),
    });
  }

  static Future<List<SessionModel>> getHistory() async {
    final payload = await LocalCacheStore.readMap(_historyKey);
    return _parseSessionList(payload?['history']);
  }

  static Future<void> saveHistory(List<SessionModel> sessions) {
    return LocalCacheStore.writeMap(_historyKey, {
      'history': sessions.map(_sessionToJson).toList(),
    });
  }

  static Future<void> savePlaybackProgress({
    required String sessionId,
    required Map<String, dynamic> payload,
  }) {
    final normalizedId = sessionId.trim();
    if (normalizedId.isEmpty) return Future<void>.value();
    return LocalCacheStore.writeMap(_progressKey(normalizedId), payload);
  }

  static Future<void> enqueuePlaybackProgress({
    required String sessionId,
    required Map<String, dynamic> payload,
  }) {
    final normalizedId = sessionId.trim();
    if (normalizedId.isEmpty) return Future<void>.value();
    return SyncQueueStore.enqueue(
      entityType: _progressEntityType,
      entityId: normalizedId,
      action: 'upsert_progress',
      payload: payload,
    );
  }

  static List<SessionModel> _parseSessionList(dynamic rawSessions) {
    if (rawSessions is! List) return const <SessionModel>[];

    final sessions = <SessionModel>[];
    for (final rawSession in rawSessions) {
      if (rawSession is! Map) continue;
      try {
        sessions.add(
          SessionModel.fromJson(Map<String, dynamic>.from(rawSession)),
        );
      } catch (_) {
        continue;
      }
    }
    return sessions;
  }

  static Map<String, dynamic> _sessionToJson(SessionModel session) {
    return <String, dynamic>{
      'id': session.id,
      'title': session.title,
      'description': session.description,
      'audio_url': session.audioUrl,
      'video_url': session.videoUrl,
      'video_mute': session.videoMute ? 'MUTE' : 'UNMUTE',
      'image_url': session.imageUrl,
      'duration_seconds': session.durationSeconds,
      'author': session.author,
      'rating': session.rating,
      'rating_count': session.ratingCount,
      'filter_tag': session.filterTag,
      'level_type': session.levelType,
      'created_at': session.createdAt.toIso8601String(),
      'lottie_offset_x': session.lottieOffsetX,
      'lottie_offset_y': session.lottieOffsetY,
    };
  }

  static String _detailKey(String sessionId) {
    return '$_detailPrefix:$sessionId';
  }

  static String _progressKey(String sessionId) {
    return '$_progressPrefix:$sessionId';
  }
}
