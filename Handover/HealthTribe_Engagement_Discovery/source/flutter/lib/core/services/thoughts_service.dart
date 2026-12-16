import 'package:health_tribe_app/core/database/local_cache_store.dart';
import 'package:health_tribe_app/core/models/thought_model.dart';
export 'package:health_tribe_app/core/models/thought_model.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/constants/api_endpoints.dart';

/// Wraps the `/api/thoughts/*` API documented in `API.md` § Thoughts API.
///
/// Read endpoints (E1–E9) take optional Bearer auth — we still call the
/// `auth*` variants so an authenticated user gets per-user telemetry on the
/// server, but the unauthenticated case still returns 200.
///
/// The Reset / Ghost-Breaking flow uses three reads in sequence:
///   1. `getCategories()` -> user picks an L0
///   2. `getSignals(l0Id)` -> user picks an L1
///   3. `listThoughts(l0Id, l1Id)` -> user picks 3 thoughts to play
class ThoughtsService {
  static const String _basePath = 'api/thoughts';
  static const String _baseUrl = ApiConstants.apiBaseUrl;

  static const Duration _cacheTtl = Duration(minutes: 5);

  static ThoughtMap? _cachedMap;
  static DateTime? _mapCachedAt;

  static List<ThoughtCategory>? _cachedCategories;
  static DateTime? _categoriesCachedAt;

  static final Map<String, List<ThoughtSignal>> _cachedSignalsByL0 = {};
  static final Map<String, DateTime> _signalsCachedAt = {};

  static final Map<String, List<Thought>> _cachedThoughtsByKey = {};
  static final Map<String, DateTime> _thoughtsCachedAt = {};

  static final Map<String, ThoughtAsset> _assetCache = {};

  /// Returns true if a cached ThoughtMap is available in memory for instant rendering.
  static bool get hasMemoryCachedMap => _cachedMap != null;

  /// Returns the in-memory cached ThoughtMap if available.
  static ThoughtMap? get cachedMap => _cachedMap;

  /// Clears in-memory cache manually if needed (e.g. after admin edits).
  static void clearCache() {
    _cachedMap = null;
    _mapCachedAt = null;
    _cachedCategories = null;
    _categoriesCachedAt = null;
    _cachedSignalsByL0.clear();
    _signalsCachedAt.clear();
    _cachedThoughtsByKey.clear();
    _thoughtsCachedAt.clear();
    _assetCache.clear();
  }

  /// E1 — list of L0 categories (sorted by `sort_order`) with persistent disk cache.
  static Future<List<ThoughtCategory>> getCategories({
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh &&
        _cachedCategories != null &&
        _categoriesCachedAt != null &&
        DateTime.now().difference(_categoriesCachedAt!) < _cacheTtl) {
      return _cachedCategories!;
    }

    // 1. Try disk cache if RAM is empty
    if (_cachedCategories == null) {
      try {
        final diskData = await LocalCacheStore.readMap('thought_categories');
        final rawList = diskData?['data'];
        if (rawList is List && rawList.isNotEmpty) {
          _cachedCategories = rawList
              .whereType<Map>()
              .map((item) => ThoughtCategory.fromJson(Map<String, dynamic>.from(item)))
              .toList();
        }
      } catch (_) {}
    }

    final hasLocalData = _cachedCategories != null && _cachedCategories!.isNotEmpty;

    // 2. Try network refresh
    try {
      final response = await ApiService.authGet(
        '$_basePath/categories',
        baseUrl: _baseUrl,
      );

      if (!response.success) {
        if (hasLocalData) return _cachedCategories!;
        throw Exception(response.error ?? 'Failed to load thought categories.');
      }

      final list = _extractList(response.data) ?? const <dynamic>[];
      final categories = list
          .whereType<Map>()
          .map(
            (item) => ThoughtCategory.fromJson(Map<String, dynamic>.from(item)),
          )
          .toList();

      _cachedCategories = categories;
      _categoriesCachedAt = DateTime.now();

      // Persist to disk
      await LocalCacheStore.writeMap('thought_categories', {'data': list});
      return categories;
    } catch (e) {
      if (hasLocalData) return _cachedCategories!;
      rethrow;
    }
  }

  /// E2 — list of L1 signals scoped to [l0Id] with persistent disk cache.
  static Future<List<ThoughtSignal>> getSignals({
    required String l0Id,
    bool forceRefresh = false,
  }) async {
    final key = l0Id.trim();
    if (!forceRefresh &&
        _cachedSignalsByL0.containsKey(key) &&
        _signalsCachedAt.containsKey(key) &&
        DateTime.now().difference(_signalsCachedAt[key]!) < _cacheTtl) {
      return _cachedSignalsByL0[key]!;
    }

    // 1. Try disk cache if RAM is empty
    if (!_cachedSignalsByL0.containsKey(key)) {
      try {
        final diskData = await LocalCacheStore.readMap('thought_signals_$key');
        final rawList = diskData?['data'];
        if (rawList is List && rawList.isNotEmpty) {
          _cachedSignalsByL0[key] = rawList
              .whereType<Map>()
              .map((item) => ThoughtSignal.fromJson(Map<String, dynamic>.from(item)))
              .toList();
        }
      } catch (_) {}
    }

    final hasLocalData = _cachedSignalsByL0.containsKey(key) && _cachedSignalsByL0[key]!.isNotEmpty;

    // 2. Try network refresh
    try {
      final response = await ApiService.authGet(
        '$_basePath/signals',
        baseUrl: _baseUrl,
        params: <String, String>{
          if (key.isNotEmpty) 'l0_id': key,
        },
      );

      if (!response.success) {
        if (hasLocalData) return _cachedSignalsByL0[key]!;
        throw Exception(response.error ?? 'Failed to load thought signals.');
      }

      final list = _extractList(response.data) ?? const <dynamic>[];
      final signals = list
          .whereType<Map>()
          .map((item) => ThoughtSignal.fromJson(Map<String, dynamic>.from(item)))
          .toList();

      _cachedSignalsByL0[key] = signals;
      _signalsCachedAt[key] = DateTime.now();

      // Persist to disk
      await LocalCacheStore.writeMap('thought_signals_$key', {'data': list});
      return signals;
    } catch (e) {
      if (hasLocalData) return _cachedSignalsByL0[key]!;
      rethrow;
    }
  }

  /// E3 — list of L2/L3 thoughts under [l0Id]/[l1Id] with persistent disk cache.
  static Future<List<Thought>> listThoughts({
    String? l0Id,
    String? l1Id,
    bool forceRefresh = false,
  }) async {
    var resolvedL1Id = l1Id;
    if (l0Id == 'relationships' && l1Id != null && (l1Id.trim().toLowerCase() == 'guilt' || l1Id.trim().toLowerCase() == 'shame')) {
      resolvedL1Id = 'shame';
    }

    final key = '${l0Id?.trim() ?? ''}_${resolvedL1Id?.trim() ?? ''}';

    if (!forceRefresh &&
        _cachedThoughtsByKey.containsKey(key) &&
        _thoughtsCachedAt.containsKey(key) &&
        DateTime.now().difference(_thoughtsCachedAt[key]!) < _cacheTtl) {
      return _cachedThoughtsByKey[key]!;
    }

    // 1. Check disk cache if RAM is empty
    if (!_cachedThoughtsByKey.containsKey(key)) {
      try {
        final diskData = await LocalCacheStore.readMap('thought_list_$key');
        final rawList = diskData?['data'];
        if (rawList is List && rawList.isNotEmpty) {
          _cachedThoughtsByKey[key] = rawList
              .whereType<Map>()
              .map((item) => Thought.fromJson(Map<String, dynamic>.from(item)))
              .toList();
        }
      } catch (_) {}
    }

    final hasLocalData = _cachedThoughtsByKey.containsKey(key) && _cachedThoughtsByKey[key]!.isNotEmpty;

    // 2. Try network refresh
    try {
      final response = await ApiService.authGet(
        '$_basePath/',
        baseUrl: _baseUrl,
        params: <String, String>{
          if (l0Id != null && l0Id.trim().isNotEmpty) 'l0_id': l0Id.trim(),
          if (resolvedL1Id != null && resolvedL1Id.trim().isNotEmpty) 'l1_id': resolvedL1Id.trim(),
        },
      );

      if (!response.success) {
        if (hasLocalData) return _cachedThoughtsByKey[key]!;
        throw Exception(response.error ?? 'Failed to load thoughts.');
      }

      final list = _extractList(response.data) ?? const <dynamic>[];
      final thoughts = list
          .whereType<Map>()
          .map((item) => Thought.fromJson(Map<String, dynamic>.from(item)))
          .toList();

      _cachedThoughtsByKey[key] = thoughts;
      _thoughtsCachedAt[key] = DateTime.now();

      // Persist to disk for instant future loads
      await LocalCacheStore.writeMap('thought_list_$key', {'data': list});
      return thoughts;
    } catch (e) {
      if (hasLocalData) return _cachedThoughtsByKey[key]!;
      rethrow;
    }
  }

  /// E4 — single thought lookup by [thoughtId].
  static Future<Thought> getThought(String thoughtId) async {
    final response = await ApiService.authGet(
      '$_basePath/$thoughtId',
      baseUrl: _baseUrl,
    );

    if (!response.success) {
      throw Exception(response.error ?? 'Failed to load thought.');
    }

    final payload = _extractMap(response.data);
    if (payload == null) {
      throw Exception('Invalid thought response.');
    }

    return Thought.fromJson(payload);
  }

  /// E6 — single random thought (optionally scoped to an L0/L1 pair).
  static Future<Thought> getRandomThought({String? l0Id, String? l1Id}) async {
    var resolvedL1Id = l1Id;
    if (l0Id == 'relationships' && l1Id != null && (l1Id.trim().toLowerCase() == 'guilt' || l1Id.trim().toLowerCase() == 'shame')) {
      resolvedL1Id = 'shame';
    }
    final response = await ApiService.authGet(
      '$_basePath/random',
      baseUrl: _baseUrl,
      params: <String, String>{
        if (l0Id != null && l0Id.trim().isNotEmpty) 'l0_id': l0Id.trim(),
        if (resolvedL1Id != null && resolvedL1Id.trim().isNotEmpty) 'l1_id': resolvedL1Id.trim(),
      },
    );

    if (!response.success) {
      throw Exception(response.error ?? 'Failed to load random thought.');
    }

    final payload = _extractMap(response.data);
    if (payload == null) {
      throw Exception('Invalid random thought response.');
    }

    return Thought.fromJson(payload);
  }

  /// E7 — heavy preload returning the full L0 -> L1 -> L2 hierarchy with persistent disk cache.
  static Future<ThoughtMap> getMap({bool forceRefresh = false}) async {
    if (!forceRefresh &&
        _cachedMap != null &&
        _mapCachedAt != null &&
        DateTime.now().difference(_mapCachedAt!) < _cacheTtl) {
      return _cachedMap!;
    }

    // 1. Try disk cache if RAM is empty
    if (_cachedMap == null) {
      try {
        final diskData = await LocalCacheStore.readMap('thought_map');
        final rawList = diskData?['data'];
        if (rawList is List && rawList.isNotEmpty) {
          _cachedMap = ThoughtMap.fromList(rawList);
        }
      } catch (_) {}
    }

    final hasLocalData = _cachedMap != null && _cachedMap!.categories.isNotEmpty;

    // 2. Try network refresh
    try {
      final response = await ApiService.authGet(
        '$_basePath/map',
        baseUrl: _baseUrl,
      );

      if (!response.success) {
        if (hasLocalData) return _cachedMap!;
        return ThoughtMap.fromList(const []);
      }

      final list = _extractList(response.data) ?? const <dynamic>[];
      final map = ThoughtMap.fromList(list);
      _cachedMap = map;
      _mapCachedAt = DateTime.now();

      // Persist to disk for instant future launches
      await LocalCacheStore.writeMap('thought_map', {'data': list});
      return map;
    } catch (e) {
      if (hasLocalData) return _cachedMap!;
      return ThoughtMap.fromList(const []);
    }
  }

  /// E8 — batch lookup by id. Soft-deleted / unknown ids are silently
  /// dropped server-side, so the returned list may be shorter than the
  /// input.
  static Future<List<Thought>> getThoughtsByIds(List<String> thoughtIds) async {
    final cleanedIds = thoughtIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toList();

    if (cleanedIds.isEmpty) {
      return const <Thought>[];
    }

    final response = await ApiService.authPost(
      '$_basePath/bulk',
      baseUrl: _baseUrl,
      body: <String, dynamic>{'thought_ids': cleanedIds},
    );

    if (!response.success) {
      throw Exception(response.error ?? 'Failed to load thoughts.');
    }

    final list = _extractList(response.data) ?? const <dynamic>[];
    return list
        .whereType<Map>()
        .map((item) => Thought.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  /// E9 â€” database-backed thought suggestions by context.
  ///
  /// v1 backend returns active thoughts matching [l0Id]/[l1Id]. Future backend
  /// versions may rank results using [context].
  static Future<List<Thought>> recommendThoughts({
    required String l0Id,
    String? l1Id,
    String? context,
  }) async {
    final response = await ApiService.authPost(
      '$_basePath/recommend',
      baseUrl: _baseUrl,
      body: <String, dynamic>{
        'l0_id': l0Id.trim(),
        if (l1Id != null && l1Id.trim().isNotEmpty) 'l1_id': l1Id.trim(),
        if (context != null && context.trim().isNotEmpty)
          'context': context.trim(),
      },
    );

    if (!response.success) {
      throw Exception(response.error ?? 'Failed to recommend thoughts.');
    }

    final list = _extractList(response.data) ?? const <dynamic>[];
    return list
        .whereType<Map>()
        .map((item) => Thought.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  /// E10 — admin create thought.
  ///
  /// Mirrors the thought structure expected by the admin panel:
  /// L0 category + L1 signal + title + L3 cards + take_action.
  static Future<Thought> createAdminThought({
    required String l0Id,
    required String l1Id,
    required String title,
    required String ground,
    required String reframe,
    required String release,
    String? takeAction,
  }) async {
    final response = await ApiService.authPost(
      '$_basePath/',
      baseUrl: _baseUrl,
      body: _thoughtWriteBody(
        l0Id: l0Id,
        l1Id: l1Id,
        title: title,
        ground: ground,
        reframe: reframe,
        release: release,
        takeAction: takeAction,
      ),
    );

    if (!response.success) {
      throw Exception(response.error ?? 'Failed to create thought.');
    }

    final payload = _extractMap(response.data);
    if (payload == null) {
      throw Exception('Invalid thought response.');
    }
    return Thought.fromJson(payload);
  }

  /// E11 — admin update thought. Only non-null fields are sent.
  static Future<Thought> updateAdminThought({
    required String thoughtId,
    String? l0Id,
    String? l1Id,
    String? title,
    String? ground,
    String? reframe,
    String? release,
    String? takeAction,
  }) async {
    final body = _thoughtWriteBody(
      l0Id: l0Id,
      l1Id: l1Id,
      title: title,
      ground: ground,
      reframe: reframe,
      release: release,
      takeAction: takeAction,
      includeOnlyPresent: true,
    );
    if (body.isEmpty) {
      throw Exception('At least one thought field is required.');
    }

    final response = await ApiService.authPut(
      '$_basePath/${thoughtId.trim()}',
      baseUrl: _baseUrl,
      body: body,
    );

    if (!response.success) {
      throw Exception(response.error ?? 'Failed to update thought.');
    }

    final payload = _extractMap(response.data);
    if (payload == null) {
      throw Exception('Invalid thought response.');
    }
    return Thought.fromJson(payload);
  }

  /// E12 — admin soft-delete thought.
  static Future<void> deleteAdminThought(String thoughtId) async {
    final response = await ApiService.authDelete(
      '$_basePath/${thoughtId.trim()}',
      baseUrl: _baseUrl,
    );
    if (!response.success) {
      throw Exception(response.error ?? 'Failed to delete thought.');
    }
  }

  /// Resolve a single asset code to its full record (URL + format).
  ///
  /// Used by screens that hardcode codes (e.g. FrustrationPage). Throws on
  /// 404 — caller should catch and fall back to a placeholder.
  static Future<ThoughtAsset> getAsset(String code, {bool forceRefresh = false}) async {
    final cleanCode = code.trim();
    if (!forceRefresh && _assetCache.containsKey(cleanCode)) {
      return _assetCache[cleanCode]!;
    }

    final response = await ApiService.authGet(
      '$_basePath/assets/$cleanCode',
      baseUrl: _baseUrl,
    );
    if (!response.success) {
      throw Exception(response.error ?? 'Failed to load asset $cleanCode.');
    }
    final payload = _extractMap(response.data);
    if (payload == null) {
      throw Exception('Invalid asset response.');
    }
    final asset = ThoughtAsset.fromJson(payload);
    _assetCache[cleanCode] = asset;
    return asset;
  }

  /// Resolve N codes in parallel. Missing/failed codes are dropped from the
  /// result; the caller pairs survivors back to their code list.
  static Future<List<ThoughtAsset>> getAssetsByCodes(
    List<String> codes, {
    bool forceRefresh = false,
  }) async {
    final cleaned = codes
        .map((c) => c.trim())
        .where((c) => c.isNotEmpty)
        .toList();
    if (cleaned.isEmpty) return const <ThoughtAsset>[];
    final results = await Future.wait(
      cleaned.map(
        (c) => getAsset(c, forceRefresh: forceRefresh)
            .then<ThoughtAsset?>((a) => a)
            .catchError((_) => null),
      ),
    );
    return results.whereType<ThoughtAsset>().toList();
  }

  /// List the full asset pool (admin/diagnostics — Flutter screens normally
  /// call [getAssetsByCodes] instead).
  static Future<List<ThoughtAsset>> getAllAssets() async {
    final response = await ApiService.authGet(
      '$_basePath/assets',
      baseUrl: _baseUrl,
    );
    if (!response.success) {
      throw Exception(response.error ?? 'Failed to load assets.');
    }
    final list = _extractList(response.data) ?? const <dynamic>[];
    return list
        .whereType<Map>()
        .map((item) => ThoughtAsset.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  static Map<String, dynamic>? _extractMap(dynamic data) {
    if (data is Map<String, dynamic>) {
      if (data['data'] is Map<String, dynamic>) {
        return data['data'] as Map<String, dynamic>;
      }
      if (data['result'] is Map<String, dynamic>) {
        return data['result'] as Map<String, dynamic>;
      }
      return data;
    }
    if (data is Map) {
      return Map<String, dynamic>.from(data);
    }
    return null;
  }

  static List<dynamic>? _extractList(dynamic data) {
    if (data is List) return data;
    if (data is Map<String, dynamic>) {
      for (final key in const ['data', 'results', 'items', 'thoughts']) {
        final nested = data[key];
        if (nested is List) return nested;
      }
    }
    return null;
  }

  static Map<String, dynamic> _thoughtWriteBody({
    String? l0Id,
    String? l1Id,
    String? title,
    String? ground,
    String? reframe,
    String? release,
    String? takeAction,
    bool includeOnlyPresent = false,
  }) {
    final body = <String, dynamic>{};
    void put(String key, String? value) {
      if (value == null) {
        if (!includeOnlyPresent) body[key] = '';
        return;
      }
      final trimmed = value.trim();
      if (trimmed.isNotEmpty || !includeOnlyPresent) {
        body[key] = trimmed;
      }
    }

    put('l0_id', l0Id);
    put('l1_id', l1Id);
    put('title', title);
    put('ground', ground);
    put('reframe', reframe);
    put('release', release);
    put('take_action', takeAction);
    return body;
  }
}
