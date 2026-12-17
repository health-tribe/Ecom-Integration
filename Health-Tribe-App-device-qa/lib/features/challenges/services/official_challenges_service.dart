import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/core/services/engagement/engagement_hooks.dart';
import 'package:health_tribe_app/core/services/hive_service.dart';
import 'package:health_tribe_app/features/challenges/domain/models/official_challenge_models.dart';
import 'package:health_tribe_app/features/challenges/domain/models/official_challenge_overview.dart';

/// Result returned by POST /api/challenges-v2/official/{challenge_id}/join
class OfficialChallengeJoinResult {
  final bool success;
  final String challengeId;
  final String? enrollmentId;
  final String? status;
  final bool alreadyJoined;
  final int? statusCode;
  final String? errorMessage;

  const OfficialChallengeJoinResult({
    required this.success,
    required this.challengeId,
    this.enrollmentId,
    this.status,
    this.alreadyJoined = false,
    this.statusCode,
    this.errorMessage,
  });

  bool get isConflict => statusCode == 409;
  bool get isUnavailable => statusCode == 404;
}

/// Service responsible for fetching official challenge details from FastAPI.
class OfficialChallengesService {
  OfficialChallengesService._();
  static final OfficialChallengesService instance = OfficialChallengesService._();

  static const String _overviewCacheBox = 'official_challenge_overviews_cache';
  static const Duration _overviewCacheTtl = Duration(hours: 12);

  static final RegExp _uuidRegex = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  final Map<String, OfficialChallengeOverview> _cache = {};
  final Map<String, Future<OfficialChallengeOverview?>> _inFlight = {};
  final Map<String, Future<OfficialChallengeJoinResult>> _inFlightJoins = {};
  final Map<String, OfficialChallengeProgress> _progressCache = {};
  final Map<String, Future<OfficialChallengeProgress?>> _inFlightProgress = {};
  final Map<String, OfficialChallengeRewards> _rewardsCache = {};
  final Map<String, Future<OfficialChallengeRewards?>> _inFlightRewards = {};
  List<OfficialChallengeEnrollment>? _enrollmentsCache;

  @visibleForTesting
  bool enableHivePersistence = true;

  String? _accountScopeId;
  bool _isAuthenticated = false;
  bool _authGateActive = false;
  int _sessionEpoch = 0;

  int get sessionEpoch => _sessionEpoch;
  String? get accountScopeId => _accountScopeId;
  bool get isAuthenticated => _isAuthenticated;

  bool get _canAccessPersonalized {
    if (!_authGateActive) return true;
    return _isAuthenticated && _accountScopeId != null && _accountScopeId!.isNotEmpty;
  }

  bool _isSameSession(int epoch, String? accountId) {
    if (_sessionEpoch != epoch || _accountScopeId != accountId) return false;
    if (_authGateActive && (!_isAuthenticated || accountId == null || accountId.isEmpty)) {
      return false;
    }
    return true;
  }

  /// Configures auth gate state and account scope from AuthController.
  /// Always increments [_sessionEpoch] and clears in-memory/in-flight state.
  void setAuthState({
    required bool isAuthenticated,
    String? accountId,
  }) {
    _authGateActive = true;
    final normalized = accountId?.trim();
    final nextAccount =
        (isAuthenticated && normalized != null && normalized.isNotEmpty)
            ? normalized
            : null;
    _sessionEpoch++;
    _isAuthenticated = nextAccount != null;
    _accountScopeId = nextAccount;
    clearMemoryCache();
  }

  @visibleForTesting
  void resetAuthGateForTesting() {
    _authGateActive = false;
    _isAuthenticated = false;
    _accountScopeId = null;
    _sessionEpoch++;
    clearMemoryCache();
  }

  /// Updates the active account scope for Hive overview caching and clears
  /// in-memory per-user caches when switching accounts.
  void setAccountScope(String? accountId) {
    final normalized = accountId?.trim();
    final next = (normalized != null && normalized.isNotEmpty) ? normalized : null;
    if (_accountScopeId == next) return;
    _sessionEpoch++;
    _accountScopeId = next;
    clearMemoryCache();
  }

  String? _scopedOverviewKeyForAccount(String cleanId, String? accountId) {
    final uid = accountId?.trim();
    if (uid != null && uid.isNotEmpty) {
      return '${uid}_$cleanId';
    }
    if (_authGateActive) return null;
    return cleanId;
  }

  String? _scopedOverviewKey(String cleanId) =>
      _scopedOverviewKeyForAccount(cleanId, _accountScopeId);

  /// Checks if the provided challenge ID matches standard UUID v4 format.
  static bool isValidUuid(String id) => _uuidRegex.hasMatch(id.trim());

  /// Recursively converts Hive-decoded maps into typed `Map<String, dynamic>`.
  static Map<String, dynamic> normalizeJsonMap(Map<dynamic, dynamic> raw) {
    return raw.map((key, value) {
      return MapEntry(key.toString(), _normalizeJsonValue(value));
    });
  }

  static dynamic _normalizeJsonValue(dynamic value) {
    if (value is Map) {
      return normalizeJsonMap(value);
    }
    if (value is List) {
      return value.map(_normalizeJsonValue).toList();
    }
    return value;
  }

  /// Returns cached overview if available
  OfficialChallengeOverview? getCachedOverview(String challengeId) {
    if (!_canAccessPersonalized) return null;
    return _cache[challengeId.trim()];
  }

  /// Reads persisted overview from Hive if available and not expired.
  Future<OfficialChallengeOverview?> getPersistedOverview(
    String challengeId, {
    int? expectedEpoch,
    String? expectedAccountId,
  }) async {
    final cleanId = challengeId.trim();
    final epoch = expectedEpoch ?? _sessionEpoch;
    final accountId = expectedAccountId ?? _accountScopeId;
    if (!_isSameSession(epoch, accountId)) return null;
    if (_cache.containsKey(cleanId)) {
      return _cache[cleanId];
    }
    if (!isValidUuid(cleanId)) return null;

    try {
      final scopedKey = _scopedOverviewKeyForAccount(cleanId, accountId);
      if (scopedKey == null) return null;
      final cached = await HiveService.instance.getValidCache(
        _overviewCacheBox,
        scopedKey,
      );
      if (!_isSameSession(epoch, accountId)) return null;
      if (cached is Map) {
        final normalized = normalizeJsonMap(cached);
        final overview = OfficialChallengeOverview.fromJson(normalized);
        _cache[cleanId] = overview;
        return overview;
      }
    } catch (_) {
      // Hive may be uninitialized in headless unit tests.
    }
    return null;
  }

  /// Fetches published official challenge overview from backend
  /// GET /api/challenges-v2/official/{challenge_id}/overview
  Future<OfficialChallengeOverview?> fetchOverview(
    String challengeId, {
    bool forceRefresh = false,
    bool Function()? shouldCommit,
  }) async {
    if (!_canAccessPersonalized) return null;
    final cleanId = challengeId.trim();
    if (!isValidUuid(cleanId)) {
      debugPrint('[OfficialChallengesService] Skip overview fetch: "$cleanId" is not a UUID');
      return null;
    }

    final capturedEpoch = _sessionEpoch;
    final capturedAccountId = _accountScopeId;

    if (!forceRefresh && _cache.containsKey(cleanId)) {
      return _cache[cleanId];
    }

    final flightKey = '${capturedEpoch}_$cleanId';
    final existing = shouldCommit == null ? _inFlight[flightKey] : null;
    if (existing != null) {
      return existing;
    }

    // Use a block body so whenComplete returns void rather than awaiting the removed Future itself.
    final future = _performFetchOverview(
      cleanId,
      forceRefresh: forceRefresh,
      capturedEpoch: capturedEpoch,
      capturedAccountId: capturedAccountId,
      shouldCommit: shouldCommit,
    ).whenComplete(() {
      if (shouldCommit == null) {
        _inFlight.remove(flightKey);
      }
    });

    if (shouldCommit == null) {
      _inFlight[flightKey] = future;
    }
    return future;
  }

  Future<OfficialChallengeOverview?> _performFetchOverview(
    String cleanId, {
    required bool forceRefresh,
    required int capturedEpoch,
    required String? capturedAccountId,
    bool Function()? shouldCommit,
  }) async {
    if (!forceRefresh && enableHivePersistence) {
      final persisted = await getPersistedOverview(
        cleanId,
        expectedEpoch: capturedEpoch,
        expectedAccountId: capturedAccountId,
      );
      if (!_isSameSession(capturedEpoch, capturedAccountId)) return null;
      if (shouldCommit != null && !shouldCommit()) return null;
      if (persisted != null) {
        unawaited(
          _fetchAndPersistOverview(
            cleanId,
            capturedEpoch: capturedEpoch,
            capturedAccountId: capturedAccountId,
            shouldCommit: shouldCommit,
          ),
        );
        return persisted;
      }
    }

    return _fetchAndPersistOverview(
      cleanId,
      capturedEpoch: capturedEpoch,
      capturedAccountId: capturedAccountId,
      shouldCommit: shouldCommit,
    );
  }

  Future<OfficialChallengeOverview?> _fetchAndPersistOverview(
    String cleanId, {
    required int capturedEpoch,
    required String? capturedAccountId,
    bool Function()? shouldCommit,
  }) async {
    try {
      final dio = DioClient.instance.dio;
      final response = await dio.get(
        '/api/challenges-v2/official/$cleanId/overview',
        options: Options(
          extra: {'useCache': false},
        ),
      );

      if (!_isSameSession(capturedEpoch, capturedAccountId)) {
        return null;
      }
      if (shouldCommit != null && !shouldCommit()) {
        return null;
      }

      if (response.statusCode == 200 && response.data != null) {
        final data = response.data is Map<String, dynamic>
            ? response.data as Map<String, dynamic>
            : normalizeJsonMap(response.data as Map);
        final overview = OfficialChallengeOverview.fromJson(data);
        _cache[cleanId] = overview;
        if (enableHivePersistence) {
          try {
            final scopedKey = _scopedOverviewKeyForAccount(cleanId, capturedAccountId);
            if (scopedKey != null &&
                _isSameSession(capturedEpoch, capturedAccountId) &&
                (shouldCommit == null || shouldCommit())) {
              await HiveService.instance.putCache(
                _overviewCacheBox,
                scopedKey,
                data,
                ttl: _overviewCacheTtl,
              );
            }
          } catch (_) {}
        }
        return overview;
      }
    } catch (e) {
      debugPrint('[OfficialChallengesService] fetchOverview failed for $cleanId: $e');
    }

    if (!_isSameSession(capturedEpoch, capturedAccountId)) return null;
    if (shouldCommit != null && !shouldCommit()) return null;
    return _cache[cleanId];
  }

  /// Prefetches overviews in parallel batches so opening any challenge hub is instant.
  Future<void> prefetchOverviews(
    Iterable<String> challengeIds, {
    int maxConcurrent = 4,
    int maxCount = 8,
    bool forceRefresh = false,
  }) async {
    final idsToFetch = <String>[];
    final seen = <String>{};
    for (final rawId in challengeIds) {
      final cleanId = rawId.trim();
      if (!isValidUuid(cleanId) || !seen.add(cleanId)) continue;
      if (!forceRefresh && _cache.containsKey(cleanId)) continue;
      idsToFetch.add(cleanId);
      if (idsToFetch.length >= maxCount) break;
    }

    for (var i = 0; i < idsToFetch.length; i += maxConcurrent) {
      final batch = idsToFetch.skip(i).take(maxConcurrent);
      await Future.wait(
        batch.map(
          (id) => fetchOverview(id, forceRefresh: forceRefresh).catchError((_) => null),
        ),
      );
    }
  }

  /// Joins a published official challenge for the authenticated user.
  /// POST /api/challenges-v2/official/{challenge_id}/join
  Future<OfficialChallengeJoinResult> joinOfficialChallenge(String challengeId) {
    final cleanId = challengeId.trim();
    final overview = _cache[cleanId];
    if (overview?.running != null ||
        OfficialRunConfig.matches(overview?.experienceHint, overview?.activitySourceTypes)) {
      return Future.value(OfficialChallengeJoinResult(
        success: false,
        challengeId: cleanId,
        errorMessage: 'Official running challenges are not available yet.',
      ));
    }
    if (!_canAccessPersonalized) {
      return Future.value(
        OfficialChallengeJoinResult(
          success: false,
          challengeId: cleanId,
          errorMessage: 'Authentication required',
        ),
      );
    }
    if (!isValidUuid(cleanId)) {
      return Future.value(
        OfficialChallengeJoinResult(
          success: false,
          challengeId: cleanId,
          errorMessage: 'Invalid challenge ID',
        ),
      );
    }

    final capturedEpoch = _sessionEpoch;
    final capturedAccountId = _accountScopeId;
    final flightKey = '${capturedEpoch}_$cleanId';
    final existing = _inFlightJoins[flightKey];
    if (existing != null) {
      return existing;
    }

    final future = _performJoinOfficialChallenge(
      cleanId,
      capturedEpoch: capturedEpoch,
      capturedAccountId: capturedAccountId,
    ).whenComplete(() {
      _inFlightJoins.remove(flightKey);
    });
    _inFlightJoins[flightKey] = future;
    return future;
  }

  Future<OfficialChallengeJoinResult> _performJoinOfficialChallenge(
    String cleanId, {
    required int capturedEpoch,
    required String? capturedAccountId,
  }) async {
    try {
      final dio = DioClient.instance.dio;
      final response = await dio.post(
        '/api/challenges-v2/official/$cleanId/join',
        options: Options(
          extra: {'useCache': false},
        ),
      );

      if (!_isSameSession(capturedEpoch, capturedAccountId)) {
        return OfficialChallengeJoinResult(
          success: false,
          challengeId: cleanId,
          errorMessage: 'Session changed',
        );
      }

      if (response.statusCode == 200 && response.data != null) {
        final data = response.data is Map<String, dynamic>
            ? response.data as Map<String, dynamic>
            : normalizeJsonMap(response.data as Map);

        final status = data['status']?.toString().trim().toUpperCase();
        final success = data['success'] == true || status == 'ACTIVE';
        final enrollmentId = data['enrollment_id']?.toString().trim();
        final alreadyJoined = data['already_joined'] == true;

        if (success) {
          await _updateCachedOverviewAfterJoin(
            cleanId,
            enrollmentId: enrollmentId,
            status: status ?? 'ACTIVE',
            alreadyJoined: alreadyJoined,
            capturedEpoch: capturedEpoch,
            capturedAccountId: capturedAccountId,
          );
          if (_isSameSession(capturedEpoch, capturedAccountId)) {
            _enrollmentsCache = null;
            unawaited(
              EngagementHooks.onChallengeJoined(
                challengeId: cleanId,
                accountId: capturedAccountId,
              ),
            );
          }
        }

        return OfficialChallengeJoinResult(
          success: success,
          challengeId: data['challenge_id']?.toString() ?? cleanId,
          enrollmentId: enrollmentId,
          status: status,
          alreadyJoined: alreadyJoined,
          statusCode: response.statusCode,
        );
      }

      return OfficialChallengeJoinResult(
        success: false,
        challengeId: cleanId,
        statusCode: response.statusCode,
        errorMessage: 'Unable to join challenge',
      );
    } on DioException catch (e) {
      final statusCode = e.response?.statusCode;
      String? detail;
      final respData = e.response?.data;
      if (respData is Map) {
        detail = respData['detail']?.toString();
      }
      debugPrint(
        '[OfficialChallengesService] joinOfficialChallenge failed for $cleanId ($statusCode): ${detail ?? e.message}',
      );
      if (statusCode == 409 && _isSameSession(capturedEpoch, capturedAccountId)) {
        unawaited(fetchOverview(cleanId, forceRefresh: true));
      }
      return OfficialChallengeJoinResult(
        success: false,
        challengeId: cleanId,
        statusCode: statusCode,
        errorMessage: (detail != null && detail.trim().isNotEmpty)
            ? detail.trim()
            : 'Unable to join challenge',
      );
    } catch (e) {
      debugPrint('[OfficialChallengesService] joinOfficialChallenge error for $cleanId: $e');
      return OfficialChallengeJoinResult(
        success: false,
        challengeId: cleanId,
        errorMessage: 'Unable to join challenge',
      );
    }
  }

  Future<void> _updateCachedOverviewAfterJoin(
    String cleanId, {
    String? enrollmentId,
    required String status,
    required bool alreadyJoined,
    required int capturedEpoch,
    required String? capturedAccountId,
  }) async {
    if (!_isSameSession(capturedEpoch, capturedAccountId)) return;
    final existing = _cache[cleanId] ??
        (enableHivePersistence
            ? await getPersistedOverview(
                cleanId,
                expectedEpoch: capturedEpoch,
                expectedAccountId: capturedAccountId,
              )
            : null);
    if (!_isSameSession(capturedEpoch, capturedAccountId) || existing == null) return;

    final updated = existing.copyWith(
      enrollmentId: enrollmentId ?? existing.enrollmentId,
      enrollmentStatus: status,
      isJoined: status == 'ACTIVE',
      joinedCount: alreadyJoined ? existing.joinedCount : existing.joinedCount + 1,
    );
    _cache[cleanId] = updated;
    if (enableHivePersistence) {
      try {
        final scopedKey = _scopedOverviewKeyForAccount(cleanId, capturedAccountId);
        if (scopedKey != null && _isSameSession(capturedEpoch, capturedAccountId)) {
          await HiveService.instance.putCache(
            _overviewCacheBox,
            scopedKey,
            updated.toJson(),
            ttl: _overviewCacheTtl,
          );
        }
      } catch (_) {}
    }
  }

  /// Lists authenticated user's Official Challenge enrollments with progress summary.
  /// GET /api/challenges-v2/official/enrollments
  Future<List<OfficialChallengeEnrollment>> fetchEnrollments({
    String? status,
    bool forceRefresh = false,
  }) async {
    if (!_canAccessPersonalized) return const [];
    final capturedEpoch = _sessionEpoch;
    final capturedAccountId = _accountScopeId;
    final normalizedStatus = status?.trim().toUpperCase();
    if (!forceRefresh &&
        normalizedStatus == null &&
        _enrollmentsCache != null) {
      return _enrollmentsCache!;
    }

    try {
      final dio = DioClient.instance.dio;
      final response = await dio.get(
        '/api/challenges-v2/official/enrollments',
        queryParameters: {
          if (normalizedStatus != null && normalizedStatus.isNotEmpty)
            'status': normalizedStatus,
        },
        options: Options(extra: {'useCache': false}),
      );

      if (!_isSameSession(capturedEpoch, capturedAccountId)) {
        return const [];
      }

      if (response.statusCode == 200 && response.data is List) {
        final list = (response.data as List)
            .whereType<Map>()
            .map((raw) => OfficialChallengeEnrollment.fromJson(
                  normalizeJsonMap(raw),
                ))
            .toList();
        if (normalizedStatus == null) {
          _enrollmentsCache = list;
        }
        return list;
      }
    } catch (e) {
      debugPrint('[OfficialChallengesService] fetchEnrollments failed: $e');
    }

    if (!_isSameSession(capturedEpoch, capturedAccountId)) return const [];
    if (normalizedStatus == null && _enrollmentsCache != null) {
      return _enrollmentsCache!;
    }
    return const [];
  }

  /// Fetches authoritative day-by-day and activity-by-activity Official Challenge progress.
  /// GET /api/challenges-v2/official/{challenge_id}/progress
  Future<OfficialChallengeProgress?> fetchProgress(
    String challengeId, {
    bool forceRefresh = false,
    bool Function()? shouldCommit,
  }) async {
    if (!_canAccessPersonalized) return null;
    final cleanId = challengeId.trim();
    if (!isValidUuid(cleanId)) {
      debugPrint('[OfficialChallengesService] Skip progress fetch: "$cleanId" is not a UUID');
      return null;
    }

    final capturedEpoch = _sessionEpoch;
    final capturedAccountId = _accountScopeId;

    if (!forceRefresh && _progressCache.containsKey(cleanId)) {
      return _progressCache[cleanId];
    }

    final flightKey = '${capturedEpoch}_$cleanId';
    final existing = shouldCommit == null ? _inFlightProgress[flightKey] : null;
    if (existing != null) {
      return existing;
    }

    final future = _performFetchProgress(
      cleanId,
      capturedEpoch: capturedEpoch,
      capturedAccountId: capturedAccountId,
      shouldCommit: shouldCommit,
    ).whenComplete(() {
      if (shouldCommit == null) {
        _inFlightProgress.remove(flightKey);
      }
    });
    if (shouldCommit == null) {
      _inFlightProgress[flightKey] = future;
    }
    return future;
  }

  OfficialChallengeProgress? getCachedProgress(String challengeId) {
    if (!_canAccessPersonalized) return null;
    return _progressCache[challengeId.trim()];
  }

  Future<OfficialChallengeProgress?> _performFetchProgress(
    String cleanId, {
    required int capturedEpoch,
    required String? capturedAccountId,
    bool Function()? shouldCommit,
  }) async {
    try {
      final dio = DioClient.instance.dio;
      final response = await dio.get(
        '/api/challenges-v2/official/$cleanId/progress',
        options: Options(extra: {'useCache': false}),
      );

      if (!_isSameSession(capturedEpoch, capturedAccountId)) return null;
      if (shouldCommit != null && !shouldCommit()) return null;

      if (response.statusCode == 200 && response.data != null) {
        final data = response.data is Map<String, dynamic>
            ? response.data as Map<String, dynamic>
            : normalizeJsonMap(response.data as Map);
        final progress = OfficialChallengeProgress.fromJson(data);
        _progressCache[cleanId] = progress;
        unawaited(
          EngagementHooks.onChallengeProgressUpdated(
            challengeId: cleanId,
            status: progress.status,
            currentDay: progress.currentDay,
            durationDays: progress.durationDays,
            completedDays: progress.completedDays,
            accountId: capturedAccountId,
          ),
        );
        return progress;
      }
    } on DioException catch (e) {
      debugPrint(
        '[OfficialChallengesService] fetchProgress failed for $cleanId (${e.response?.statusCode}): ${e.message}',
      );
    } catch (e) {
      debugPrint('[OfficialChallengesService] fetchProgress error for $cleanId: $e');
    }

    if (!_isSameSession(capturedEpoch, capturedAccountId)) return null;
    if (shouldCommit != null && !shouldCommit()) return null;
    return _progressCache[cleanId];
  }

  /// Fetches authoritative reward rules & claims for an enrolled Official Challenge.
  /// GET /api/challenges-v2/official/{challenge_id}/rewards
  Future<OfficialChallengeRewards?> fetchRewards(
    String challengeId, {
    bool forceRefresh = false,
    bool requireFresh = false,
    bool Function()? shouldCommit,
  }) async {
    if (!_canAccessPersonalized) return null;
    final cleanId = challengeId.trim();
    if (!isValidUuid(cleanId)) return null;

    final capturedEpoch = _sessionEpoch;
    final capturedAccountId = _accountScopeId;

    if (!requireFresh && !forceRefresh && _rewardsCache.containsKey(cleanId)) {
      return _rewardsCache[cleanId];
    }

    final flightKey = '${capturedEpoch}_$cleanId';
    final existing = !requireFresh && shouldCommit == null ? _inFlightRewards[flightKey] : null;
    if (existing != null) {
      return existing;
    }

    final future = _performFetchRewards(
      cleanId,
      capturedEpoch: capturedEpoch,
      capturedAccountId: capturedAccountId,
      shouldCommit: shouldCommit,
      requireFresh: requireFresh,
    ).whenComplete(() {
      if (!requireFresh && shouldCommit == null) {
        _inFlightRewards.remove(flightKey);
      }
    });
    if (!requireFresh && shouldCommit == null) {
      _inFlightRewards[flightKey] = future;
    }
    return future;
  }

  OfficialChallengeRewards? getCachedRewards(String challengeId) {
    if (!_canAccessPersonalized) return null;
    return _rewardsCache[challengeId.trim()];
  }

  Future<OfficialChallengeRewards?> _performFetchRewards(
    String cleanId, {
    required int capturedEpoch,
    required String? capturedAccountId,
    required bool requireFresh,
    bool Function()? shouldCommit,
  }) async {
    try {
      final dio = DioClient.instance.dio;
      final response = await dio.get(
        '/api/challenges-v2/official/$cleanId/rewards',
        options: Options(extra: {'useCache': false}),
      );

      if (!_isSameSession(capturedEpoch, capturedAccountId)) return null;
      if (shouldCommit != null && !shouldCommit()) return null;

      if (response.statusCode == 200 && response.data != null) {
        final data = response.data is Map<String, dynamic>
            ? response.data as Map<String, dynamic>
            : normalizeJsonMap(response.data as Map);
        final rewards = OfficialChallengeRewards.fromJson(data);
        _rewardsCache[cleanId] = rewards;
        return rewards;
      }
    } on DioException catch (e) {
      debugPrint(
        '[OfficialChallengesService] fetchRewards failed for $cleanId (${e.response?.statusCode}): ${e.message}',
      );
    } catch (e) {
      debugPrint('[OfficialChallengesService] fetchRewards error for $cleanId: $e');
    }

    if (!_isSameSession(capturedEpoch, capturedAccountId)) return null;
    if (shouldCommit != null && !shouldCommit()) return null;
    return requireFresh ? null : _rewardsCache[cleanId];
  }

  /// Submits a manual activity check-in (`POST /api/challenges-v2/official/{challenge_id}/check-in`)
  /// and refreshes progress + rewards from the backend.
  Future<OfficialChallengeProgress?> submitManualCheckIn(
    String challengeId, {
    String? activityCode,
    String? notes,
  }) async {
    if (!_canAccessPersonalized) return null;
    final cleanId = challengeId.trim();
    if (!isValidUuid(cleanId)) return null;
    final capturedEpoch = _sessionEpoch;
    final capturedAccountId = _accountScopeId;
    try {
      final dio = DioClient.instance.dio;
      await dio.post(
        '/api/challenges-v2/official/$cleanId/check-in',
        data: <String, dynamic>{
          if (activityCode != null && activityCode.trim().isNotEmpty)
            'activity_code': activityCode.trim(),
          if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
        },
        options: Options(extra: {'useCache': false}),
      );
      if (!_isSameSession(capturedEpoch, capturedAccountId)) return null;
      final progress = await fetchProgress(cleanId, forceRefresh: true);
      if (_isSameSession(capturedEpoch, capturedAccountId)) {
        unawaited(fetchRewards(cleanId, forceRefresh: true));
      }
      return progress;
    } catch (e) {
      debugPrint('[OfficialChallengesService] submitManualCheckIn error for $cleanId: $e');
      return null;
    }
  }

  /// Refreshes progress (and rewards) for all currently cached/active official challenges
  /// (e.g. after diary or steps write).
  Future<void> refreshActiveProgresses() async {
    if (!_canAccessPersonalized) return;
    final capturedEpoch = _sessionEpoch;
    final capturedAccountId = _accountScopeId;
    final ids = <String>{
      ..._progressCache.keys,
      ..._rewardsCache.keys,
      if (_enrollmentsCache != null)
        ..._enrollmentsCache!
            .where((e) => e.isActive)
            .map((e) => e.challengeId),
    };
    if (ids.isEmpty) return;
    await Future.wait([
      ...ids.map((id) async {
        if (!_isSameSession(capturedEpoch, capturedAccountId)) return null;
        return fetchProgress(id, forceRefresh: true).catchError((_) => null);
      }),
      ...ids.map((id) async {
        if (!_isSameSession(capturedEpoch, capturedAccountId)) return null;
        return fetchRewards(id, forceRefresh: true).catchError((_) => null);
      }),
    ]);
  }

  /// Quits an active Official Challenge (`ABORTED`) without deleting history.
  /// POST /api/challenges-v2/official/{challenge_id}/quit
  Future<OfficialChallengeQuitResult> quitOfficialChallenge(
    String challengeId,
  ) async {
    final cleanId = challengeId.trim();
    if (!_canAccessPersonalized) {
      return OfficialChallengeQuitResult(
        success: false,
        challengeId: cleanId,
        errorMessage: 'Authentication required',
      );
    }
    if (!isValidUuid(cleanId)) {
      return OfficialChallengeQuitResult(
        success: false,
        challengeId: cleanId,
        errorMessage: 'Invalid challenge ID',
      );
    }

    final capturedEpoch = _sessionEpoch;
    final capturedAccountId = _accountScopeId;

    try {
      final dio = DioClient.instance.dio;
      final response = await dio.post(
        '/api/challenges-v2/official/$cleanId/quit',
        options: Options(extra: {'useCache': false}),
      );

      if (!_isSameSession(capturedEpoch, capturedAccountId)) {
        return OfficialChallengeQuitResult(
          success: false,
          challengeId: cleanId,
          errorMessage: 'Session changed',
        );
      }

      if (response.statusCode == 200 && response.data != null) {
        final data = response.data is Map<String, dynamic>
            ? response.data as Map<String, dynamic>
            : normalizeJsonMap(response.data as Map);
        final status = data['status']?.toString().trim().toUpperCase();
        final success = data['success'] == true || status == 'ABORTED';
        final enrollmentId = data['enrollment_id']?.toString().trim();
        final alreadyQuit = data['already_quit'] == true;

        if (success) {
          _enrollmentsCache = null;
          _progressCache.remove(cleanId);
          _rewardsCache.remove(cleanId);
          await _updateCachedOverviewAfterJoin(
            cleanId,
            enrollmentId: enrollmentId,
            status: status ?? 'ABORTED',
            alreadyJoined: true,
            capturedEpoch: capturedEpoch,
            capturedAccountId: capturedAccountId,
          );
        }

        return OfficialChallengeQuitResult(
          success: success,
          challengeId: data['challenge_id']?.toString() ?? cleanId,
          enrollmentId: enrollmentId,
          status: status,
          alreadyQuit: alreadyQuit,
          statusCode: response.statusCode,
        );
      }

      return OfficialChallengeQuitResult(
        success: false,
        challengeId: cleanId,
        statusCode: response.statusCode,
        errorMessage: 'Unable to quit challenge',
      );
    } on DioException catch (e) {
      final statusCode = e.response?.statusCode;
      String? detail;
      final respData = e.response?.data;
      if (respData is Map) {
        detail = respData['detail']?.toString();
      }
      debugPrint(
        '[OfficialChallengesService] quitOfficialChallenge failed for $cleanId ($statusCode): ${detail ?? e.message}',
      );
      return OfficialChallengeQuitResult(
        success: false,
        challengeId: cleanId,
        statusCode: statusCode,
        errorMessage: (detail != null && detail.trim().isNotEmpty)
            ? detail.trim()
            : 'Unable to quit challenge',
      );
    } catch (e) {
      debugPrint('[OfficialChallengesService] quitOfficialChallenge error for $cleanId: $e');
      return OfficialChallengeQuitResult(
        success: false,
        challengeId: cleanId,
        errorMessage: 'Unable to quit challenge',
      );
    }
  }

  @visibleForTesting
  void clearMemoryCache() {
    _cache.clear();
    _inFlight.clear();
    _inFlightJoins.clear();
    _progressCache.clear();
    _inFlightProgress.clear();
    _rewardsCache.clear();
    _inFlightRewards.clear();
    _enrollmentsCache = null;
  }

  Future<void> clearCache() async {
    _sessionEpoch++;
    clearMemoryCache();
    await _clearHiveCache();
  }

  Future<void> _clearHiveCache() async {
    try {
      final box = await HiveService.instance.getBox(_overviewCacheBox);
      await box.clear();
    } catch (_) {}
  }
}

/// Riverpod FutureProvider to fetch/cache the official challenge overview
final officialChallengeOverviewProvider =
    FutureProvider.family<OfficialChallengeOverview?, String>((ref, challengeId) async {
  return OfficialChallengesService.instance.fetchOverview(challengeId);
});

/// Riverpod FutureProvider to fetch the user's official challenge enrollments
final officialChallengeEnrollmentsProvider =
    FutureProvider.family<List<OfficialChallengeEnrollment>, String?>((ref, status) async {
  return OfficialChallengesService.instance.fetchEnrollments(status: status);
});

/// Riverpod FutureProvider to fetch/cache an official challenge's authoritative progress
final officialChallengeProgressProvider =
    FutureProvider.family<OfficialChallengeProgress?, String>((ref, challengeId) async {
  return OfficialChallengesService.instance.fetchProgress(challengeId);
});
