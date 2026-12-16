import 'package:flutter/foundation.dart';
import 'package:health_tribe_app/core/models/buddy_model.dart';
import 'package:health_tribe_app/core/models/tribe_model.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/hive_service.dart';
import 'package:health_tribe_app/core/services/tribe_service.dart';

class BuddyService {
  static Future<BuddyProfile?> getCurrentBuddy() async {
    final res = await _withBuddyPathFallback((path) => ApiService.authGet(path));
    if (!res.success) {
      if (_isAuthFailure(res)) return null;
      if (res.statusCode == 404) return null;
      throw res.error ?? 'Failed to fetch current buddy';
    }
    final map = _extractMap(res.data);
    if (map == null || map.isEmpty || _isNullishEnvelope(map)) return null;
    return BuddyProfile.fromJson(map);
  }

  static Future<List<BuddyProfile>> getFriends() async {
    final res = await _withBuddyPathFallback(
      (path) => ApiService.authGet(path),
      subPath: 'friends',
    );
    if (!res.success) {
      if (_isAuthFailure(res)) return const [];
      if (res.statusCode == 404) return const [];
      throw res.error ?? 'Failed to fetch buddy friends';
    }
    return _extractList(res.data)
        .map(BuddyProfile.fromJson)
        .where((item) => item.id.isNotEmpty)
        .toList();
  }

  static Future<List<BuddyRequest>> getPendingRequests() async {
    final res = await _withBuddyPathFallback(
      (path) => ApiService.authGet(path),
      subPath: 'requests',
    );
    if (!res.success) {
      if (_isAuthFailure(res)) return const [];
      if (res.statusCode == 404) return const [];
      throw res.error ?? 'Failed to fetch buddy requests';
    }
    return _extractList(res.data)
        .map(BuddyRequest.fromJson)
        .where((item) => item.id.isNotEmpty)
        .toList();
  }

  static Future<void> sendBuddyRequest(String buddyId) async {
    if (buddyId.trim().isEmpty) {
      throw 'Buddy ID is invalid';
    }

    final payloads = <Map<String, dynamic>>[
      {'buddy_id': buddyId},
      {'target_user_id': buddyId},
      {'user_id': buddyId},
    ];

    String? lastError;
    for (final body in payloads) {
      final res = await _withBuddyPathFallback(
        (path) => ApiService.authPost(path, body: body),
        subPath: 'request',
      );
      if (res.success) return;
      lastError = res.error;
      if (res.statusCode != 404 && res.statusCode != 422) {
        throw res.error ?? 'Failed to send buddy request';
      }
    }

    throw lastError ?? 'Failed to send buddy request';
  }

  static Future<void> respondToBuddyRequest(
    String requestId, {
    required bool accept,
  }) async {
    if (requestId.trim().isEmpty) {
      throw 'Buddy request ID is invalid';
    }

    final payloads = <Map<String, dynamic>>[
      {'status': accept ? 'ACCEPTED' : 'DECLINED'},
      {'status': accept ? 'accepted' : 'declined'},
      {'action': accept ? 'accept' : 'decline'},
      {'accepted': accept},
    ];

    String? lastError;
    for (final body in payloads) {
      final res = await _withBuddyPathFallback(
        (path) => ApiService.authPut(path, body: body),
        subPath: 'requests/$requestId/respond',
      );
      if (res.success) return;
      lastError = res.error;
      if (res.statusCode != 404 && res.statusCode != 422) {
        throw res.error ?? 'Failed to update buddy request';
      }
    }

    throw lastError ?? 'Failed to update buddy request';
  }

  static Future<void> removeBuddy({String? buddyId}) async {
    final trimmedBuddyId = buddyId?.trim();
    final res = await _withBuddyPathFallback(
      (path) => ApiService.authDelete(
        path,
        body: trimmedBuddyId == null || trimmedBuddyId.isEmpty
            ? null
            : {'buddy_id': trimmedBuddyId},
      ),
      subPath: 'remove',
    );
    if (!res.success) throw res.error ?? 'Failed to remove buddy';
  }

  static List<SuggestedUser>? _cachedSuggestedUsers;
  static DateTime? _suggestedUsersExpiry;
  static const _cacheDuration = Duration(minutes: 30);
  static const _boxName = 'suggested_users_cache';

  static Future<List<SuggestedUser>> getSuggestedUsers({
    bool forceRefresh = false,
  }) async {
    // 1. Return in-memory cache if valid
    if (!forceRefresh &&
        _cachedSuggestedUsers != null &&
        _cachedSuggestedUsers!.isNotEmpty &&
        _suggestedUsersExpiry != null) {
      if (DateTime.now().isBefore(_suggestedUsersExpiry!)) {
        return _cachedSuggestedUsers!;
      }
    }

    // 2. Check persistent Hive cache if memory was empty
    if (_cachedSuggestedUsers == null || _cachedSuggestedUsers!.isEmpty) {
      final hiveUsers = await _loadHiveSuggestedUsers();
      if (hiveUsers.isNotEmpty) {
        _cachedSuggestedUsers = hiveUsers;
        _suggestedUsersExpiry = DateTime.now().add(_cacheDuration);
        if (!forceRefresh) {
          _refreshSuggestedUsersInBackground();
          return hiveUsers;
        }
      }
    }

    // 3. Fetch fresh data from network
    try {
      final users = await TribeService.getUserSuggestions();
      if (users.isNotEmpty) {
        _cachedSuggestedUsers = users;
        _suggestedUsersExpiry = DateTime.now().add(_cacheDuration);
        await _saveHiveSuggestedUsers(users);
      }
      return users.isNotEmpty ? users : (_cachedSuggestedUsers ?? const []);
    } catch (_) {
      return _cachedSuggestedUsers ?? const [];
    }
  }

  static int _sessionEpoch = 0;

  @visibleForTesting
  static int get sessionEpoch => _sessionEpoch;

  @visibleForTesting
  static Future<List<SuggestedUser>> Function()? suggestedUsersLoaderForTesting;

  @visibleForTesting
  static Future<List<ChallengeTemplate>> Function()? templatesLoaderForTesting;

  static void _refreshSuggestedUsersInBackground() {
    final requestEpoch = _sessionEpoch;
    final loader = suggestedUsersLoaderForTesting ?? TribeService.getUserSuggestions;
    loader().then((users) {
      if (requestEpoch != _sessionEpoch) return;
      if (users.isNotEmpty) {
        _cachedSuggestedUsers = users;
        _suggestedUsersExpiry = DateTime.now().add(_cacheDuration);
        _saveHiveSuggestedUsers(users, expectedEpoch: requestEpoch);
      }
    }).catchError((_) {});
  }

  static Future<List<SuggestedUser>> _loadHiveSuggestedUsers() async {
    try {
      final box = await HiveService.instance.getBox(_boxName);
      final rawList = box.get('items');
      if (rawList is List) {
        return rawList
            .whereType<Map>()
            .map((m) => SuggestedUser.fromJson(Map<String, dynamic>.from(m)))
            .where((u) => u.id.isNotEmpty)
            .toList();
      }
    } catch (e) {
      debugPrint('Error loading hive suggested users: $e');
    }
    return const [];
  }

  static Future<void> _saveHiveSuggestedUsers(
    List<SuggestedUser> users, {
    int? expectedEpoch,
  }) async {
    try {
      if (expectedEpoch != null && expectedEpoch != _sessionEpoch) return;
      final box = await HiveService.instance.getBox(_boxName);
      if (expectedEpoch != null && expectedEpoch != _sessionEpoch) return;
      final list = users.map((u) => u.toJson()).toList();
      await box.put('items', list);
      if (expectedEpoch != null && expectedEpoch != _sessionEpoch) {
        await box.delete('items');
      }
    } catch (e) {
      debugPrint('Error saving hive suggested users: $e');
    }
  }

  static List<ChallengeTemplate>? _cachedChallengeTemplates;
  static final Map<String, ChallengeTemplate> _cachedTemplateDetails = {};
  static const String _challengeTemplatesBox = 'challenge_templates_cache';

  static List<ChallengeTemplate>? getCachedChallengeTemplates() => _cachedChallengeTemplates;
  static ChallengeTemplate? getCachedChallengeTemplateDetail(String id) => _cachedTemplateDetails[id];

  static Future<void> clearChallengeCaches() async {
    _sessionEpoch++;
    _cachedSuggestedUsers = null;
    _suggestedUsersExpiry = null;
    _cachedChallengeTemplates = null;
    _cachedTemplateDetails.clear();
    try {
      await HiveService.instance.clear(_challengeTemplatesBox);
      await HiveService.instance.clear(_boxName);
    } catch (_) {}
  }

  static Future<List<ChallengeTemplate>> getChallengeTemplates({
    bool forceRefresh = false,
    Function(List<ChallengeTemplate>)? onRevalidated,
  }) async {
    // 1. Return in-memory cache if available (0ms)
    if (!forceRefresh && _cachedChallengeTemplates != null && _cachedChallengeTemplates!.isNotEmpty) {
      _refreshChallengeTemplatesInBackground(onRevalidated);
      return _cachedChallengeTemplates!;
    }

    // 2. Check persistent Hive cache
    if (!forceRefresh) {
      final hiveTemplates = await _loadHiveChallengeTemplates();
      if (hiveTemplates.isNotEmpty) {
        _cachedChallengeTemplates = hiveTemplates;
        _refreshChallengeTemplatesInBackground(onRevalidated);
        return hiveTemplates;
      }
    }

    // 3. Network fetch
    return await _fetchAndCacheChallengeTemplates(onRevalidated);
  }

  static void _refreshChallengeTemplatesInBackground([Function(List<ChallengeTemplate>)? onRevalidated]) {
    _fetchAndCacheChallengeTemplates(onRevalidated).catchError((_) => <ChallengeTemplate>[]);
  }

  static Future<List<ChallengeTemplate>> _fetchAndCacheChallengeTemplates([Function(List<ChallengeTemplate>)? onRevalidated]) async {
    final requestEpoch = _sessionEpoch;
    List<ChallengeTemplate> fresh = [];
    bool fetchedSuccessfully = false;
    try {
      final override = templatesLoaderForTesting;
      if (override != null) {
        fresh = await override();
      } else {
        final raw = await _withChallengeFallback(
          (path) => ApiService.authGet(path),
          subPath: 'templates',
        );
        fresh = _extractTemplateList(raw).map(ChallengeTemplate.fromJson).toList();
      }
      fetchedSuccessfully = true;
    } catch (e, stack) {
      debugPrint('[BuddyService] _fetchAndCacheChallengeTemplates error: $e\n$stack');
    }

    if (requestEpoch != _sessionEpoch) {
      return const [];
    }

    if (fetchedSuccessfully) {
      _cachedChallengeTemplates = fresh;
      await _saveHiveChallengeTemplates(fresh, expectedEpoch: requestEpoch);
      if (requestEpoch == _sessionEpoch) {
        onRevalidated?.call(fresh);
      }
      return fresh;
    }

    return _cachedChallengeTemplates ?? const [];
  }

  static Future<List<ChallengeTemplate>> _loadHiveChallengeTemplates() async {
    try {
      final box = await HiveService.instance.getBox(_challengeTemplatesBox);
      final raw = box.get('templates');
      if (raw is List) {
        return raw
            .whereType<Map>()
            .map((m) => ChallengeTemplate.fromJson(Map<String, dynamic>.from(m)))
            .toList();
      }
    } catch (e) {
      debugPrint('Error loading hive challenge templates: $e');
    }
    return const [];
  }

  static Future<void> _saveHiveChallengeTemplates(
    List<ChallengeTemplate> templates, {
    int? expectedEpoch,
  }) async {
    try {
      if (expectedEpoch != null && expectedEpoch != _sessionEpoch) return;
      final box = await HiveService.instance.getBox(_challengeTemplatesBox);
      if (expectedEpoch != null && expectedEpoch != _sessionEpoch) return;
      await box.put('templates', templates.map((t) => t.toJson()).toList());
      if (expectedEpoch != null && expectedEpoch != _sessionEpoch) {
        await box.delete('templates');
      }
    } catch (e) {
      debugPrint('Error saving hive challenge templates: $e');
    }
  }

  static Future<ChallengeTemplate?> getChallengeTemplateDetail(
    String templateId, {
    bool forceRefresh = false,
    Function(ChallengeTemplate)? onRevalidated,
  }) async {
    if (templateId.trim().isEmpty) return null;

    if (!forceRefresh && _cachedTemplateDetails.containsKey(templateId)) {
      _refreshTemplateDetailInBackground(templateId, onRevalidated);
      return _cachedTemplateDetails[templateId];
    }

    return await _fetchAndCacheTemplateDetail(templateId, onRevalidated);
  }

  static void _refreshTemplateDetailInBackground(String templateId, [Function(ChallengeTemplate)? onRevalidated]) {
    _fetchAndCacheTemplateDetail(templateId, onRevalidated).catchError((_) => null);
  }

  static Future<ChallengeTemplate?> _fetchAndCacheTemplateDetail(String templateId, [Function(ChallengeTemplate)? onRevalidated]) async {
    try {
      final raw = await _withChallengeFallback(
        (path) => ApiService.authGet(path),
        subPath: 'templates/$templateId',
      );
      final map = _extractMap(raw);
      if (map != null && map.isNotEmpty) {
        final t = ChallengeTemplate.fromJson(map);
        _cachedTemplateDetails[templateId] = t;
        onRevalidated?.call(t);
        return t;
      }
    } catch (_) {}

    return _cachedTemplateDetails[templateId];
  }

  static Future<List<BuddyChallenge>> getOngoingChallenges() async {
    final raw = await _withChallengeFallback(
      (path) => ApiService.authGet(path),
      subPath: 'ongoing',
    );
    return _extractList(raw).map(BuddyChallenge.fromJson).toList();
  }

  static Future<List<BuddyChallenge>> getChallengeHistory({
    String status = '',
    int page = 1,
    int limit = 20,
  }) async {
    final raw = await _withChallengeFallback(
      (path) => ApiService.authGet(path),
      subPath: 'history?status=$status&page=$page&limit=$limit',
    );
    return _extractList(raw).map(BuddyChallenge.fromJson).toList();
  }

  static Future<BuddyChallenge?> getChallengeDetail(String challengeId) async {
    if (challengeId.trim().isEmpty) return null;
    final raw = await _withChallengeFallback(
      (path) => ApiService.authGet(path),
      subPath: challengeId,
    );
    final map = _extractMap(raw);
    if (map == null || map.isEmpty) return null;
    return BuddyChallenge.fromJson(map);
  }

  static Future<BuddyChallenge?> updateChallengeProgress(
    String challengeId,
    double progress, {
    int? stepsLogged,
  }) async {
    if (challengeId.trim().isEmpty) {
      throw 'Challenge ID is invalid';
    }

    final normalizedProgress = progress.clamp(0.0, 1.0);
    final res = await _withChallengeActionFallback(
      (path, body) => ApiService.authPut(path, body: body),
      subPath: '$challengeId/progress',
      payloads: [
        {
          'progress': normalizedProgress,
          if (stepsLogged != null) 'steps_logged': stepsLogged,
        },
        {
          'progress': normalizedProgress,
          if (stepsLogged != null) 'stepsLogged': stepsLogged,
        },
        {
          'value': normalizedProgress,
          if (stepsLogged != null) 'steps_logged': stepsLogged,
        },
      ],
    );
    if (!res.success) {
      throw res.error ?? 'Failed to update challenge progress';
    }
    final map = _extractMap(res.data);
    if (map == null || map.isEmpty) return null;
    return BuddyChallenge.fromJson(map);
  }

  static Future<void> sendChallenge({
    required String templateId,
    required List<String> friendIds,
  }) async {
    if (templateId.trim().isEmpty) {
      throw 'Challenge template ID is invalid';
    }
    final validFriendIds = friendIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toList();
    if (validFriendIds.isEmpty) {
      throw 'Buddy ID is invalid';
    }

    final res = await _withChallengeActionFallback(
      (path, body) => ApiService.authPost(path, body: body),
      subPath: 'send',
      payloads: [
        {
          'template_id': templateId,
          'friend_ids': validFriendIds,
        },
        {
          'templateId': templateId,
          'friendIds': validFriendIds,
        },
        {
          'template_id': templateId,
          'buddy_ids': validFriendIds,
        },
      ],
    );

    if (!res.success) {
      throw res.error ?? 'Failed to send challenge';
    }
  }

  static Future<void> finishChallenge(String challengeId) async {
    if (challengeId.trim().isEmpty) {
      throw 'Challenge ID is invalid';
    }
    await _withChallengeFallback(
      (path) => ApiService.authPut(path),
      subPath: '$challengeId/finish',
    );
  }

  static Future<void> abortChallenge(String challengeId) async {
    if (challengeId.trim().isEmpty) {
      throw 'Challenge ID is invalid';
    }
    await _withChallengeFallback(
      (path) => ApiService.authPut(path),
      subPath: '$challengeId/abort',
    );
  }

  static Future<ChallengeResult?> getChallengeResult(String challengeId) async {
    if (challengeId.trim().isEmpty) return null;
    final raw = await _withChallengeFallback(
      (path) => ApiService.authGet(path),
      subPath: '$challengeId/result',
    );
    final map = _extractMap(raw);
    if (map == null || map.isEmpty) return null;
    return ChallengeResult.fromJson(map);
  }

  static Future<dynamic> _withChallengeFallback(
    Future<ApiResponse> Function(String path) request, {
    required String subPath,
  }) async {
    final candidates = _challengeCandidates(subPath);

    String? lastError;
    for (final path in candidates) {
      final res = await request(path);
      if (res.success) return res.data;

      if (!_shouldContinueChallengeFallback(res, subPath)) {
        throw res.error ?? 'Challenge request failed';
      }
      lastError = res.error;
    }

    throw lastError ?? 'Challenge endpoint not found';
  }

  static Future<ApiResponse> _withChallengeActionFallback(
    Future<ApiResponse> Function(String path, Map<String, dynamic>? body) request, {
    required String subPath,
    required List<Map<String, dynamic>> payloads,
  }) async {
    String? lastError;
    for (final body in payloads) {
      final candidates = _challengeCandidates(subPath);
      for (final path in candidates) {
        final res = await request(path, body);
        if (res.success) return res;
        lastError = res.error;
        if (!_shouldContinueChallengeFallback(res, subPath)) {
          return res;
        }
      }
    }

    return ApiResponse(
      success: false,
      error: lastError ?? 'Challenge action failed',
      statusCode: 404,
    );
  }

  static Future<ApiResponse> _withBuddyPathFallback(
    Future<ApiResponse> Function(String path) request, {
    String subPath = '',
  }) async {
    final suffix = subPath.isEmpty ? '' : '/$subPath';
    final candidates = <String>[
      'api/challenges-v2/buddy$suffix',
      'api/buddy$suffix',
      'buddy$suffix',
    ];

    String? lastError;
    for (final path in candidates) {
      final res = await request(path);
      if (res.success) return res;
      lastError = res.error;
      if (res.statusCode != 404) {
        return res;
      }
    }

    return ApiResponse(
      success: false,
      error: lastError ?? 'Buddy endpoint not found',
      statusCode: 404,
    );
  }

  static bool _isNullishEnvelope(Map<String, dynamic> map) {
    if (map['data'] == null && map['buddy'] == null && map['item'] == null) {
      return false;
    }
    final data = map['data'] ?? map['buddy'] ?? map['item'];
    if (data == null) return true;
    if (data is Map<String, dynamic>) return data.isEmpty;
    return false;
  }

  static Map<String, dynamic>? _extractMap(dynamic data) {
    if (data is Map<String, dynamic>) {
      if (data['data'] is Map<String, dynamic>) {
        return data['data'] as Map<String, dynamic>;
      }
      if (data['result'] is Map<String, dynamic>) {
        return data['result'] as Map<String, dynamic>;
      }
      if (data['challenge'] is Map<String, dynamic>) {
        return data['challenge'] as Map<String, dynamic>;
      }
      if (data['buddy'] is Map<String, dynamic>) {
        return data['buddy'] as Map<String, dynamic>;
      }
      if (data['item'] is Map<String, dynamic>) {
        return data['item'] as Map<String, dynamic>;
      }
      if (data['template'] is Map<String, dynamic>) {
        return data['template'] as Map<String, dynamic>;
      }
      return data;
    }
    return null;
  }

  static List<Map<String, dynamic>> _extractList(dynamic data) {
    final raw = switch (data) {
      {'data': final List<dynamic> items} => items,
      {'items': final List<dynamic> items} => items,
      {'results': final List<dynamic> items} => items,
      {'templates': final List<dynamic> items} => items,
      {'requests': final List<dynamic> items} => items,
      {'friends': final List<dynamic> items} => items,
      {'challenges': final List<dynamic> items} => items,
      _ when data is List<dynamic> => data,
      _ => const <dynamic>[],
    };

    return raw
        .map((item) => item is Map<String, dynamic> ? item : null)
        .whereType<Map<String, dynamic>>()
        .toList();
  }

  static List<Map<String, dynamic>> _extractTemplateList(dynamic data) {
    if (data is Map<String, dynamic>) {
      final direct = switch (data) {
        {'templates': final List<dynamic> items} => items,
        {'challenge_templates': final List<dynamic> items} => items,
        {'challengeTemplates': final List<dynamic> items} => items,
        {'template_list': final List<dynamic> items} => items,
        _ => const <dynamic>[],
      };
      if (direct.isNotEmpty) {
        return direct
            .map((item) => item is Map<String, dynamic> ? item : null)
            .whereType<Map<String, dynamic>>()
            .toList();
      }

      final nestedData = data['data'];
      if (nestedData is Map<String, dynamic>) {
        final nested = switch (nestedData) {
          {'templates': final List<dynamic> items} => items,
          {'challenge_templates': final List<dynamic> items} => items,
          {'challengeTemplates': final List<dynamic> items} => items,
          {'template_list': final List<dynamic> items} => items,
          {'items': final List<dynamic> items} => items,
          {'results': final List<dynamic> items} => items,
          _ => const <dynamic>[],
        };
        if (nested.isNotEmpty) {
          return nested
              .map((item) => item is Map<String, dynamic> ? item : null)
              .whereType<Map<String, dynamic>>()
              .toList();
        }
      }
    }

    return _extractList(data);
  }

  static List<String> _challengeCandidates(String subPath) {
    return <String>[
      'api/challenges-v2/$subPath',
      'api/challenges/$subPath',
      'api/$subPath',
      subPath,
    ];
  }

  static bool _shouldContinueChallengeFallback(
    ApiResponse response,
    String subPath,
  ) {
    if (response.statusCode == 404) return true;
    if (response.statusCode != 422) return false;

    final error = (response.error ?? '').toLowerCase();
    final firstSegment = subPath.split('/').first.split('?').first.toLowerCase();
    final looksStatic =
        firstSegment == 'templates' ||
        firstSegment == 'ongoing' ||
        firstSegment == 'history' ||
        firstSegment == 'send';

    return looksStatic &&
        (error.contains('uuid') ||
            error.contains('challenge') ||
            error.contains('format'));
  }

  static bool _isAuthFailure(ApiResponse response) {
    if (response.statusCode == 401 || response.statusCode == 403) {
      return true;
    }

    final error = (response.error ?? '').toLowerCase();
    return error.contains('unauthorized') ||
        error.contains('authorization') ||
        error.contains('bearer token') ||
        error.contains('forbidden') ||
        error.contains('jwt');
  }
}
