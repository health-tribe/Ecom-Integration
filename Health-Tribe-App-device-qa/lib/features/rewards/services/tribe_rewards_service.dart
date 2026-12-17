import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';
import 'package:hive/hive.dart';
import 'package:health_tribe_app/core/constants/api_endpoints.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/core/services/engagement/engagement_hooks.dart';
import 'package:health_tribe_app/core/services/hive_service.dart';
import 'package:health_tribe_app/core/storage/token_vault.dart';
import 'package:health_tribe_app/features/rewards/models/tribe_rewards_model.dart';

/// Service interfacing with the authoritative backend for gamification & Tribe Points.
class TribeRewardsService {
  static const TribePointsSummary _emptySummary = TribePointsSummary(
    availableBalance: 0,
    lifetimePoints: 0,
    currentLevel: TribeLevel.beginner,
    activeStreakDays: 0,
  );
  static const String _summaryEndpoint = '/api/v1/gamification/summary';
  static const String _awardEndpoint = '/api/v1/gamification/award';
  static const String _transactionsEndpoint = '/api/v1/gamification/transactions';
  static const String _boxName = 'tribe_rewards_cache';

  // In-memory cache for instant 0ms access
  static TribePointsSummary? _cachedSummary;
  static final Set<String> _processedIdempotencyKeys = <String>{};

  static TribePointsSummary? get inMemorySummary => _cachedSummary;

  static Dio? get _safeDio {
    try {
      return DioClient.instance.dio;
    } catch (_) {
      try {
        DioClient.instance.init();
        return DioClient.instance.dio;
      } catch (_) {
        return null;
      }
    }
  }

  /// Fetches the user's authoritative Tribe Points summary.
  /// Uses a stale-while-revalidate strategy: returns cached state immediately
  /// and updates with fresh data from the server.
  static Future<TribePointsSummary?> getSummary({
    bool forceRefresh = false,
  }) async {
    final entryEpoch = _sessionEpoch;
    // 1. In-memory cache
    if (!forceRefresh && _cachedSummary != null) {
      return _cachedSummary;
    }

    // 2. Persistent Hive cache
    final localCached = await _loadFromHive();
    if (entryEpoch != _sessionEpoch) return null;
    if (localCached != null && !forceRefresh) {
      _cachedSummary = localCached;
      // Refresh in background if needed
      _fetchFromServer().catchError((e) {
        debugPrint('[TribeRewardsService] Background refresh ignored: $e');
        return localCached;
      });
      return localCached;
    }

    // 3. Network fetch
    final summary = await _fetchFromServer();
    if (entryEpoch != _sessionEpoch) return null;
    return summary ?? _cachedSummary ?? await _loadFromHive() ?? _emptySummary;
  }

  static Future<TribePointsSummary?> _fetchFromServer() async {
    final requestEpoch = _sessionEpoch;
    final startKey = await _scopedSummaryKey();
    final dio = dioOverrideForTesting ?? _safeDio;
    if (dio == null) {
      return _cachedSummary ?? await _loadFromHive() ?? _emptySummary;
    }

    try {
      final response = await dio.get(
        _summaryEndpoint,
        options: Options(
          headers: {'Accept': 'application/json'},
          sendTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 12),
        ),
      );

      final currentKey = await _scopedSummaryKey();
      if (requestEpoch != _sessionEpoch ||
          startKey == null ||
          currentKey != startKey) {
        return null;
      }

      if (response.statusCode == 200 && response.data != null) {
        final Map<String, dynamic> data;
        if (response.data is Map) {
          final rawMap = response.data as Map;
          data = (rawMap['data'] is Map)
              ? Map<String, dynamic>.from(rawMap['data'] as Map)
              : Map<String, dynamic>.from(rawMap);
        } else {
          data = {};
        }

        final fresh = TribePointsSummary.fromJson(data).copyWith(
          isFromCache: false,
          lastSyncedAt: DateTime.now(),
        );
        if (requestEpoch != _sessionEpoch) return null;
        _cachedSummary = fresh;
        await _saveToHive(
          fresh,
          expectedEpoch: requestEpoch,
          expectedKey: startKey,
        );
        return fresh;
      }
    } on DioException catch (e) {
      // Handle when backend endpoint is not yet deployed (404/501/502)
      if (e.response?.statusCode == 404 || e.response?.statusCode == 501) {
        debugPrint(
          '[TribeRewardsService] Endpoint $_summaryEndpoint not yet deployed on server (${e.response?.statusCode}). Using local store.',
        );
      } else {
        debugPrint('[TribeRewardsService] DioException fetching summary: ${e.message}');
      }
    } catch (e) {
      debugPrint('[TribeRewardsService] Unexpected error fetching summary: $e');
    }

    // Fallback to local cache if available, or baseline empty summary
    return _cachedSummary ?? await _loadFromHive() ?? _emptySummary;
  }

  /// Claims an activity reward with strict idempotency to prevent duplicate points.
  /// Returns the newly confirmed [TribePointsSummary] if awarded, or null if skipped/failed.
  static Future<TribePointsSummary?> claimActivityReward({
    required String activityType,
    required String activityId,
    required int points,
    String? title,
    String? customIdempotencyKey,
  }) async {
    final key = customIdempotencyKey ??
        await generateIdempotencyKey(activityType: activityType, activityId: activityId);

    // Prevent in-memory duplicates
    if (_processedIdempotencyKeys.contains(key)) {
      debugPrint('[TribeRewardsService] Idempotency key $key already processed in memory. Skipping duplicate.');
      return null;
    }

    // Check persistent idempotency store
    final isPersisted = await _isIdempotencyKeyUsed(key);
    if (isPersisted) {
      _processedIdempotencyKeys.add(key);
      debugPrint('[TribeRewardsService] Idempotency key $key already saved in Hive. Skipping duplicate.');
      return null;
    }

    final dio = _safeDio;
    if (dio == null) {
      return null;
    }

    try {
      final payload = {
        'activity_type': activityType,
        'activity_id': activityId,
        'points': points,
        'title': title ?? 'Completed $activityType',
        'idempotency_key': key,
      };

      final response = await dio.post(
        _awardEndpoint,
        data: payload,
        options: Options(
          headers: {'Content-Type': 'application/json'},
          sendTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 12),
        ),
      );

      if (response.statusCode == 200 || response.statusCode == 201) {
        final Map<String, dynamic> body;
        if (response.data is Map) {
          final rawMap = response.data as Map;
          body = (rawMap['data'] is Map)
              ? Map<String, dynamic>.from(rawMap['data'] as Map)
              : Map<String, dynamic>.from(rawMap);
        } else {
          body = {};
        }

        // Mark key as consumed
        _processedIdempotencyKeys.add(key);
        await _recordIdempotencyKey(key);

        final newBalance = (body['new_balance'] as num?)?.toInt() ??
            (body['balance'] as num?)?.toInt() ??
            ((_cachedSummary?.availableBalance ?? 0) + points);

        final newLifetime = (body['new_lifetime_points'] as num?)?.toInt() ??
            (body['lifetime_points'] as num?)?.toInt() ??
            ((_cachedSummary?.lifetimePoints ?? 0) + points);

        final txId = body['transaction_id']?.toString() ?? 'tx_${DateTime.now().millisecondsSinceEpoch}';
        final newTx = PointTransaction(
          id: txId,
          title: title ?? 'Completed $activityType',
          points: points,
          activityType: activityType,
          createdAt: DateTime.now(),
        );

        final updatedList = [newTx, ...?_cachedSummary?.recentTransactions];
        final updatedSummary = (_cachedSummary ??
                TribePointsSummary(
                  availableBalance: 0,
                  lifetimePoints: 0,
                  currentLevel: TribeLevel.beginner,
                  activeStreakDays: 1,
                ))
            .copyWith(
          availableBalance: newBalance,
          lifetimePoints: newLifetime,
          recentTransactions: updatedList,
        );

        _cachedSummary = updatedSummary;
        await _saveToHive(updatedSummary);
        unawaited(
          EngagementHooks.onRewardClaimed(
            rewardId: txId,
            activityType: activityType,
          ),
        );
        return updatedSummary;
      }
    } on DioException catch (e) {
      if (e.response?.statusCode == 409) {
        // 409 Conflict = already claimed on backend
        debugPrint('[TribeRewardsService] Backend returned 409 Conflict for key $key. Marking consumed.');
        _processedIdempotencyKeys.add(key);
        await _recordIdempotencyKey(key);
        return null;
      }
      debugPrint('[TribeRewardsService] DioException on reward claim (${e.response?.statusCode}): ${e.message}');
      if (e.response?.statusCode != null) {
        return null;
      }
    } catch (e) {
      debugPrint('[TribeRewardsService] Error claiming reward: $e');
    }

    // Local award fallback: when backend endpoint is not yet live or offline, award points locally
    _processedIdempotencyKeys.add(key);
    await _recordIdempotencyKey(key);

    final current = _cachedSummary ?? await _loadFromHive() ?? _emptySummary;
    final newBalance = current.availableBalance + points;
    final newLifetime = current.lifetimePoints + points;

    final newTx = PointTransaction(
      id: 'tx_${DateTime.now().millisecondsSinceEpoch}',
      title: title ?? 'Completed $activityType',
      points: points,
      activityType: activityType,
      createdAt: DateTime.now(),
    );

    final updatedSummary = current.copyWith(
      availableBalance: newBalance,
      lifetimePoints: newLifetime,
      recentTransactions: [newTx, ...current.recentTransactions],
    );

    _cachedSummary = updatedSummary;
    await _saveToHive(updatedSummary);
    return updatedSummary;
  }

  /// Generates a deterministic idempotency key for an activity completion.
  static Future<String> generateIdempotencyKey({
    required String activityType,
    required String activityId,
  }) async {
    try {
      final tokens = await TokenVault.instance.read();
      final userId = tokens?.userId ?? 'anonymous';
      final dateKey = DateTime.now().toUtc().toIso8601String().substring(0, 10); // YYYY-MM-DD
      return '${userId}_${activityType}_${activityId}_$dateKey';
    } catch (_) {
      final dateKey = DateTime.now().toUtc().toIso8601String().substring(0, 10);
      return 'anonymous_${activityType}_${activityId}_$dateKey';
    }
  }

  // --- HIVE STORAGE HELPERS ---

  static Future<Box?> _safeGetBox() async {
    try {
      return await HiveService.instance.getBox(_boxName);
    } catch (_) {
      return null;
    }
  }

  static int _sessionEpoch = 0;

  @visibleForTesting
  static int get sessionEpoch => _sessionEpoch;

  @visibleForTesting
  static Future<String?> Function()? accountIdLoaderForTesting;

  @visibleForTesting
  static Dio? dioOverrideForTesting;

  static Future<String?> _scopedSummaryKey() async {
    try {
      final loader = accountIdLoaderForTesting;
      final uid = loader != null
          ? (await loader())?.trim()
          : (await TokenVault.instance.read())?.userId.trim();
      if (uid == null || uid.isEmpty) return null;
      return 'summary_$uid';
    } catch (_) {
      return null;
    }
  }

  static Future<void> clearCache() async {
    _sessionEpoch++;
    _cachedSummary = null;
    _processedIdempotencyKeys.clear();
    try {
      await HiveService.instance.clear(_boxName);
    } catch (_) {}
  }

  static Future<TribePointsSummary?> _loadFromHive() async {
    try {
      final key = await _scopedSummaryKey();
      if (key == null) return null;
      final box = await _safeGetBox();
      if (box == null) return null;
      final raw = box.get(key);
      if (raw != null) {
        if (raw is Map) {
          return TribePointsSummary.fromJson(Map<String, dynamic>.from(raw))
              .copyWith(isFromCache: true);
        } else if (raw is String) {
          final decoded = jsonDecode(raw);
          if (decoded is Map) {
            return TribePointsSummary.fromJson(Map<String, dynamic>.from(decoded))
                .copyWith(isFromCache: true);
          }
        }
      }
    } catch (_) {
      // In tests or if Hive uninitialized, gracefully return null
    }
    return null;
  }

  static Future<void> _saveToHive(
    TribePointsSummary summary, {
    int? expectedEpoch,
    String? expectedKey,
  }) async {
    try {
      if (expectedEpoch != null && expectedEpoch != _sessionEpoch) return;
      final key = await _scopedSummaryKey();
      if (key == null) return;
      if (expectedKey != null && key != expectedKey) return;
      if (expectedEpoch != null && expectedEpoch != _sessionEpoch) return;
      final box = await _safeGetBox();
      if (box == null) return;
      if (expectedEpoch != null && expectedEpoch != _sessionEpoch) return;
      final writeEpoch = expectedEpoch ?? _sessionEpoch;
      await box.put(key, summary.toJson());
      if (_sessionEpoch != writeEpoch) {
        await box.delete(key);
      }
    } catch (_) {}
  }

  static Future<bool> _isIdempotencyKeyUsed(String key) async {
    try {
      final box = await _safeGetBox();
      if (box == null) return false;
      final keys = box.get('used_idempotency_keys');
      if (keys is List) {
        return keys.contains(key);
      }
    } catch (_) {}
    return false;
  }

  static Future<void> _recordIdempotencyKey(String key) async {
    try {
      final box = await _safeGetBox();
      if (box == null) return;
      final raw = box.get('used_idempotency_keys');
      final list = (raw is List) ? List<String>.from(raw) : <String>[];
      if (!list.contains(key)) {
        list.add(key);
        // Retain latest 200 keys to keep cache lean
        if (list.length > 200) {
          list.removeRange(0, list.length - 200);
        }
        await box.put('used_idempotency_keys', list);
      }
    } catch (_) {}
  }

  @visibleForTesting
  static void clearCacheForTesting() {
    _sessionEpoch++;
    _cachedSummary = null;
    _processedIdempotencyKeys.clear();
  }

  @visibleForTesting
  static void setMockSummaryForTesting(TribePointsSummary? summary) {
    _cachedSummary = summary;
  }
}
