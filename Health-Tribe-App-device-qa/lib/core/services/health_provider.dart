import 'dart:io';
import 'package:flutter/foundation.dart';
import 'api_service.dart';
import 'health_sync_service.dart';
import 'hive_service.dart';

class HealthProvider with ChangeNotifier {
  HealthProvider({
    Future<String?> Function()? accountIdLoader,
    Future<ApiResponse> Function(String path, {Map<String, String>? params})?
        authGetOverride,
  })  : _accountIdLoader = accountIdLoader,
        _authGetOverride = authGetOverride;

  final Future<String?> Function()? _accountIdLoader;
  final Future<ApiResponse> Function(String path, {Map<String, String>? params})?
      _authGetOverride;

  static const String _cacheBoxName = 'health_cache';
  static const String _cacheKey = 'health_data_payload';
  static int _sessionEpoch = 0;
  int _instanceEpoch = 0;

  @visibleForTesting
  static int get sessionEpoch => _sessionEpoch;

  Future<String?> _currentAccountId() async {
    final loader = _accountIdLoader;
    final uid = loader != null ? await loader() : await ApiService.userId;
    final trimmed = uid?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed;
  }

  Future<String?> _scopedKey(String baseKey) async {
    final uid = await _currentAccountId();
    if (uid == null) return null;
    return '${baseKey}_$uid';
  }

  Future<ApiResponse> _authGet(String path, {Map<String, String>? params}) {
    final override = _authGetOverride;
    if (override != null) return override(path, params: params);
    return ApiService.authGet(path, params: params);
  }

  static Future<void> clearCache() async {
    _sessionEpoch++;
    try {
      await HiveService.instance.clear(_cacheBoxName);
    } catch (_) {}
  }

  void clearLocalState() {
    _instanceEpoch++;
    _vitals = [];
    _documents = [];
    _insights = [];
    _foodRecommendations = [];
    _diseaseProfile = null;
    _todaySteps = null;
    _latestSummary = null;
    _lastHealthSyncAt = null;
    _healthSyncStatus = null;
    notifyListeners();
  }

  List<dynamic> _vitals = [];
  List<dynamic> _documents = [];
  List<dynamic> _insights = [];
  List<dynamic> _foodRecommendations = [];
  Map<String, dynamic>? _diseaseProfile;
  bool _isLoading = false;
  bool _isSyncingHealthHub = false;
  int? _todaySteps;
  HealthDailySummary? _latestSummary;
  DateTime? _lastHealthSyncAt;
  bool _hasStepPermission = false;
  String? _healthSyncStatus;

  List<dynamic> get vitals => _vitals;
  List<dynamic> get documents => _documents;
  List<dynamic> get insights => _insights;
  List<dynamic> get foodRecommendations => _foodRecommendations;
  Map<String, dynamic>? get diseaseProfile => _diseaseProfile;
  bool get isLoading => _isLoading;
  bool get isSyncingHealthHub => _isSyncingHealthHub;
  int? get todaySteps => _todaySteps;
  HealthDailySummary? get latestSummary => _latestSummary;
  DateTime? get lastHealthSyncAt => _lastHealthSyncAt;
  bool get hasStepPermission => _hasStepPermission;
  String? get healthSyncStatus => _healthSyncStatus;
  String get healthSourceLabel =>
      Platform.isIOS ? 'Apple Health' : 'Health Connect';
  bool get isHealthHubConnected =>
      _hasStepPermission || _healthSyncStatus == 'synced';

  Future<void> loadHealthData({bool forceReload = false}) async {
    final requestEpoch = _sessionEpoch;
    final requestInstanceEpoch = _instanceEpoch;
    final startUid = await _currentAccountId();
    if (requestEpoch != _sessionEpoch ||
        requestInstanceEpoch != _instanceEpoch) {
      return;
    }

    // 1. Instant cache restoration (Stale-While-Revalidate)
    if (!forceReload && _vitals.isEmpty) {
      try {
        final scopedKey = startUid == null ? null : '${_cacheKey}_$startUid';
        final cached = scopedKey == null
            ? null
            : await HiveService.instance.getValidCache(
                _cacheBoxName,
                scopedKey,
              );
        if (requestEpoch != _sessionEpoch ||
            requestInstanceEpoch != _instanceEpoch) {
          return;
        }
        if (cached is Map) {
          _vitals = _sortByMostRecent(_extractList(cached['vitals']));
          _documents = _sortByMostRecent(_extractList(cached['documents']));
          _insights = _sortByMostRecent(_extractList(cached['insights']));
          _foodRecommendations = _extractList(cached['food_recommendations']);
          _diseaseProfile = _extractMap(cached['disease_profile']);
          notifyListeners();
        }
      } catch (e) {
        debugPrint('[HealthProvider] Cache restore ignored: $e');
      }
    }

    _isLoading = true;
    notifyListeners();

    try {
      final results = await Future.wait([
        _authGet('api/health/vitals', params: {'limit': '50'}),
        _authGet('api/health/documents', params: {'limit': '20'}),
        _authGet('api/health/insights', params: {'limit': '20'}),
        _authGet(
          'api/health/food-recommendations',
          params: {'limit': '20'},
        ),
        _authGet('api/health/disease-profile'),
      ]);

      final currentUid = await _currentAccountId();
      if (requestEpoch != _sessionEpoch ||
          requestInstanceEpoch != _instanceEpoch ||
          startUid == null ||
          currentUid != startUid) {
        return;
      }

      _vitals = _sortByMostRecent(_extractList(results[0].data));
      _documents = _sortByMostRecent(_extractList(results[1].data));
      _insights = _sortByMostRecent(_extractList(results[2].data));
      _foodRecommendations = _extractList(results[3].data);
      _diseaseProfile = _extractMap(results[4].data);

      // Persist to local cache for instant future loads (account-scoped only)
      final scopedKey = '${_cacheKey}_$startUid';
      if (requestEpoch == _sessionEpoch &&
          requestInstanceEpoch == _instanceEpoch) {
        await HiveService.instance.putCache(_cacheBoxName, scopedKey, {
          'vitals': _vitals,
          'documents': _documents,
          'insights': _insights,
          'food_recommendations': _foodRecommendations,
          'disease_profile': _diseaseProfile,
        }, ttl: const Duration(hours: 24));
        if (requestEpoch != _sessionEpoch ||
            requestInstanceEpoch != _instanceEpoch) {
          await HiveService.instance.delete(_cacheBoxName, scopedKey);
        }
      }
    } catch (e) {
      debugPrint('Error loading health data: $e');
    } finally {
      if (requestEpoch == _sessionEpoch &&
          requestInstanceEpoch == _instanceEpoch) {
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  static const String _vitalsFastCacheKey = 'vitals_fast_cache';

  /// High-speed dedicated vitals loader querying only api/health/vitals with instant Hive cache
  Future<void> fetchVitalsFast({bool forceReload = false}) async {
    final requestEpoch = _sessionEpoch;
    final requestInstanceEpoch = _instanceEpoch;
    final startUid = await _currentAccountId();
    if (requestEpoch != _sessionEpoch ||
        requestInstanceEpoch != _instanceEpoch) {
      return;
    }

    // 1. Instant Cache from Hive if memory is empty
    if (!forceReload && _vitals.isEmpty) {
      try {
        final scopedKey =
            startUid == null ? null : '${_vitalsFastCacheKey}_$startUid';
        final cached = scopedKey == null
            ? null
            : await HiveService.instance.getValidCache(
                _cacheBoxName,
                scopedKey,
              );
        if (requestEpoch != _sessionEpoch ||
            requestInstanceEpoch != _instanceEpoch) {
          return;
        }
        if (cached is List) {
          _vitals = _sortByMostRecent(_extractList(cached));
          notifyListeners();
        }
      } catch (e) {
        debugPrint('[HealthProvider] Fast vitals cache restore: $e');
      }
    }

    // 2. Fetch only api/health/vitals
    try {
      final res = await _authGet(
        'api/health/vitals',
        params: {'limit': '100'},
      );
      final currentUid = await _currentAccountId();
      if (requestEpoch != _sessionEpoch ||
          requestInstanceEpoch != _instanceEpoch ||
          startUid == null ||
          currentUid != startUid) {
        return;
      }
      if (res.success && res.data != null) {
        final list = _sortByMostRecent(_extractList(res.data));
        if (list.isNotEmpty) {
          _vitals = list;
          notifyListeners();
          final scopedKey = '${_vitalsFastCacheKey}_$startUid';
          if (requestEpoch == _sessionEpoch &&
              requestInstanceEpoch == _instanceEpoch) {
            await HiveService.instance.putCache(
              _cacheBoxName,
              scopedKey,
              _vitals,
              ttl: const Duration(hours: 24),
            );
            if (requestEpoch != _sessionEpoch ||
                requestInstanceEpoch != _instanceEpoch) {
              await HiveService.instance.delete(_cacheBoxName, scopedKey);
            }
          }
        }
      }
    } catch (e) {
      debugPrint('[HealthProvider] Fast vitals fetch error: $e');
    }
  }

  /// Optimistically log a vital reading, update UI in 0ms, and persist to backend
  Future<bool> logVitalReading({
    required String metricType,
    required double value,
    required String unit,
    String source = 'manual',
  }) async {
    final entry = {
      'metric_type': metricType,
      'value': value,
      'unit': unit,
      'source': source,
      'created_at': DateTime.now().toIso8601String(),
    };

    // 0ms instant UI update
    _vitals.insert(0, entry);
    notifyListeners();

    try {
      final res = await ApiService.authPost(
        'api/health/vitals',
        body: {
          'metric_type': metricType,
          'value': value,
          'unit': unit,
          'source': source,
        },
      );
      if (res.success) {
        await fetchVitalsFast(forceReload: true);
        return true;
      }
    } catch (e) {
      debugPrint('[HealthProvider] logVitalReading error: $e');
    }
    return false;
  }

  Map<String, dynamic>? getLatestVital(String metricType) {
    final normalizedMetricType = metricType.trim().toLowerCase();
    for (final vital in _vitals) {
      if (vital is! Map) continue;
      final mappedVital = Map<String, dynamic>.from(vital);
      final type = mappedVital['metric_type']?.toString().trim().toLowerCase();
      if (type == normalizedMetricType) {
        return mappedVital;
      }
    }
    return null;
  }

  Future<ApiResponse> reanalyzeHealth() async {
    _isLoading = true;
    notifyListeners();
    try {
      final res = await ApiService.authPost('api/health/reanalyze', body: {});
      if (res.success) {
        await loadHealthData();
      }
      return res;
    } catch (e) {
      return ApiResponse(success: false, statusCode: 500, error: e.toString());
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  void _upsertLocalVital(
    String metricType,
    double value,
    String unit,
    String source, {
    List<String> aliases = const [],
  }) {
    final normalized = metricType.trim().toLowerCase();
    final allKeys = {normalized, ...aliases.map((a) => a.toLowerCase())};
    final entry = {
      'metric_type': normalized,
      'value': value,
      'unit': unit,
      'source': source,
      'created_at': DateTime.now().toIso8601String(),
    };
    final existingIndex = _vitals.indexWhere((v) {
      if (v is! Map) return false;
      final type = v['metric_type']?.toString().trim().toLowerCase();
      return type != null && allKeys.contains(type);
    });
    if (existingIndex >= 0) {
      _vitals[existingIndex] = entry;
    } else {
      _vitals.insert(0, entry);
    }
  }

  void _applySummaryToLocalVitals(HealthDailySummary summary) {
    final source = Platform.isIOS ? 'apple_health' : 'health_connect';
    if (summary.hasSteps) {
      _todaySteps = summary.steps;
      _upsertLocalVital(
        'steps',
        summary.steps.toDouble(),
        'steps',
        source,
        aliases: const ['step_count'],
      );
    }
    if (summary.activeCalories > 0) {
      _upsertLocalVital(
        'active_calories',
        summary.activeCalories,
        'kcal',
        source,
        aliases: const ['active_energy_burned'],
      );
    }
    if (summary.activeMinutes > 0) {
      _upsertLocalVital(
        'exercise_time',
        summary.activeMinutes.toDouble(),
        'mins',
        source,
        aliases: const ['active_minutes'],
      );
    }
    if (summary.distanceMeters > 0) {
      _upsertLocalVital(
        'distance',
        double.parse((summary.distanceMeters / 1000).toStringAsFixed(2)),
        'km',
        source,
      );
    }
    if (summary.avgHeartRate != null && summary.avgHeartRate! > 0) {
      _upsertLocalVital('heart_rate', summary.avgHeartRate!, 'bpm', source);
    }
    if (summary.restingHeartRate != null && summary.restingHeartRate! > 0) {
      _upsertLocalVital(
        'resting_heart_rate',
        summary.restingHeartRate!,
        'bpm',
        source,
      );
    }
    if (summary.sleepMinutes != null && summary.sleepMinutes! > 0) {
      _upsertLocalVital(
        'sleep',
        summary.sleepMinutes!.toDouble(),
        'minutes',
        source,
      );
    }
    if (summary.spo2 != null && summary.spo2! > 0) {
      _upsertLocalVital('spo2', summary.spo2!, '%', source);
    }
    if (summary.weightKg != null && summary.weightKg! > 0) {
      _upsertLocalVital('weight', summary.weightKg!, 'kg', source);
    }
    if (summary.systolicBloodPressure != null &&
        summary.systolicBloodPressure! > 0) {
      _upsertLocalVital(
        'blood_pressure_systolic',
        summary.systolicBloodPressure!,
        'mmHg',
        source,
      );
    }
    if (summary.diastolicBloodPressure != null &&
        summary.diastolicBloodPressure! > 0) {
      _upsertLocalVital(
        'blood_pressure_diastolic',
        summary.diastolicBloodPressure!,
        'mmHg',
        source,
      );
    }
    if (summary.bloodGlucose != null && summary.bloodGlucose! > 0) {
      _upsertLocalVital('blood_sugar', summary.bloodGlucose!, 'mg/dL', source);
    }
    if (summary.bodyTemperature != null && summary.bodyTemperature! > 0) {
      _upsertLocalVital('body_temperature', summary.bodyTemperature!, '°C', source);
    }
    if (summary.lastWorkoutMinutes != null && summary.lastWorkoutMinutes! > 0) {
      _upsertLocalVital(
        'workout',
        summary.lastWorkoutMinutes!.toDouble(),
        summary.lastWorkoutName ?? 'Workout',
        source,
        aliases: const ['workout_duration'],
      );
    }
  }

  @visibleForTesting
  void seedInsightStateForTest({
    List<dynamic>? vitals,
    Map<String, dynamic>? diseaseProfile,
    int? todaySteps,
    HealthDailySummary? latestSummary,
    DateTime? lastHealthSyncAt,
    bool? hasStepPermission,
    String? healthSyncStatus,
  }) {
    if (vitals != null) _vitals = vitals;
    if (diseaseProfile != null) _diseaseProfile = diseaseProfile;
    if (todaySteps != null) _todaySteps = todaySteps;
    if (latestSummary != null) _latestSummary = latestSummary;
    if (lastHealthSyncAt != null) _lastHealthSyncAt = lastHealthSyncAt;
    if (hasStepPermission != null) _hasStepPermission = hasStepPermission;
    if (healthSyncStatus != null) _healthSyncStatus = healthSyncStatus;
  }

  /// Syncs daily health data from Apple Health / Google Health Connect and refreshes state
  Future<bool> syncWithHealthHub({bool promptIfDisconnected = false}) async {
    if (_isSyncingHealthHub) {
      debugPrint(
        '[HealthProvider] syncWithHealthHub already running, ignoring concurrent call',
      );
      return false;
    }

    _isSyncingHealthHub = true;
    _healthSyncStatus = 'syncing';
    notifyListeners();

    try {
      final isAvailable = await HealthSyncService.instance.isHealthAvailable();
      if (!isAvailable && Platform.isAndroid) {
        debugPrint(
          '[HealthProvider] Health Connect not available on this Android device',
        );
        _healthSyncStatus = 'unavailable';
        return false;
      }

      final hasSteps = await HealthSyncService.instance.hasStepPermission();
      final hasFullPermissions =
          await HealthSyncService.instance.hasFullFitnessPermissions();
      _hasStepPermission = hasSteps;

      if (!hasSteps || !hasFullPermissions) {
        final wasDenied = await HealthSyncService.instance
            .wasPermissionDenied();
        if (wasDenied && !hasSteps && !promptIfDisconnected) {
          debugPrint(
            '[HealthProvider] Health permission was denied; skipping automatic popup',
          );
          _healthSyncStatus = 'denied';
          return false;
        }

        final authorized = await HealthSyncService.instance.requestPermissions(
          stepsOnly: false,
        );
        if (!authorized && !hasSteps) {
          debugPrint('[HealthProvider] Health permissions were not granted');
          _healthSyncStatus = 'denied';
          return false;
        }
        _hasStepPermission = true;
      }

      final summary = await HealthSyncService.instance.fetchTodaySummary();
      _latestSummary = summary;
      _lastHealthSyncAt = DateTime.now();
      _applySummaryToLocalVitals(summary);
      if (summary.hasSteps ||
          summary.activeCalories > 0 ||
          summary.sleepMinutes != null ||
          summary.avgHeartRate != null) {
        _healthSyncStatus = 'synced';
        notifyListeners();
      }

      final success = await HealthSyncService.instance
          .syncDailySummaryToBackend(summary);
      if (success) {
        await fetchVitalsFast(forceReload: true);
      }
      return success;
    } catch (e) {
      debugPrint('[HealthProvider] syncWithHealthHub error: $e');
      _healthSyncStatus = 'error';
      return false;
    } finally {
      _isSyncingHealthHub = false;
      notifyListeners();
    }
  }

  List<Map<String, dynamic>> _extractList(dynamic data) {
    final rawList = switch (data) {
      {'data': final List<dynamic> items} => items,
      {'result': final List<dynamic> items} => items,
      {'items': final List<dynamic> items} => items,
      {'records': final List<dynamic> items} => items,
      {'vitals': final List<dynamic> items} => items,
      {'documents': final List<dynamic> items} => items,
      {'insights': final List<dynamic> items} => items,
      {'food_recommendations': final List<dynamic> items} => items,
      {'recommendations': final List<dynamic> items} => items,
      _ when data is List<dynamic> => data,
      _ => const <dynamic>[],
    };

    return rawList
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  Map<String, dynamic>? _extractMap(dynamic data) {
    if (data is Map<String, dynamic>) {
      if (data['data'] is Map<String, dynamic>) {
        return data['data'] as Map<String, dynamic>;
      }
      if (data['result'] is Map<String, dynamic>) {
        return data['result'] as Map<String, dynamic>;
      }
      if (data['profile'] is Map<String, dynamic>) {
        return data['profile'] as Map<String, dynamic>;
      }
      return data;
    }

    if (data is Map) {
      return Map<String, dynamic>.from(data);
    }

    return null;
  }

  List<Map<String, dynamic>> _sortByMostRecent(
    List<Map<String, dynamic>> items,
  ) {
    final sorted = List<Map<String, dynamic>>.from(items);
    sorted.sort((a, b) => _compareByMostRecent(b, a));
    return sorted;
  }

  int _compareByMostRecent(
    Map<String, dynamic> left,
    Map<String, dynamic> right,
  ) {
    final leftTime = _extractTimestamp(left);
    final rightTime = _extractTimestamp(right);

    if (leftTime == null && rightTime == null) return 0;
    if (leftTime == null) return -1;
    if (rightTime == null) return 1;
    return leftTime.compareTo(rightTime);
  }

  DateTime? _extractTimestamp(Map<String, dynamic> item) {
    const timestampKeys = <String>[
      'recorded_at',
      'created_at',
      'updated_at',
      'logged_at',
      'scheduled_at',
      'date',
    ];

    for (final key in timestampKeys) {
      final rawValue = item[key];
      if (rawValue == null) continue;

      final parsed = DateTime.tryParse(rawValue.toString());
      if (parsed != null) {
        return parsed;
      }
    }

    return null;
  }
}
