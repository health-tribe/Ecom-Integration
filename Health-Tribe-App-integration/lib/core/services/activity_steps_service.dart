import 'dart:async';
import 'dart:io' show Platform;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/core/services/engagement/engagement_hooks.dart';
import 'package:health_tribe_app/features/challenges/services/official_challenges_service.dart';

/// Supported step sources expected by `POST /api/v1/activity/steps/sync`.
enum ActivityStepSource {
  healthConnect('HEALTH_CONNECT'),
  appleHealthKit('APPLE_HEALTHKIT');

  final String apiValue;
  const ActivityStepSource(this.apiValue);

  static ActivityStepSource get platformDefault {
    if (!kIsWeb && Platform.isIOS) {
      return ActivityStepSource.appleHealthKit;
    }
    return ActivityStepSource.healthConnect;
  }
}

/// Response returned by `POST /api/v1/activity/steps/sync`.
class StepSyncResult {
  final bool success;
  final String date;
  final int steps;
  final String source;
  final String timezone;
  final String? syncStatus;
  final DateTime? recordedAt;
  final DateTime? lastSyncedAt;
  final List<Map<String, dynamic>> challengeUpdates;
  final int? statusCode;
  final String? errorMessage;

  const StepSyncResult({
    required this.success,
    required this.date,
    required this.steps,
    required this.source,
    required this.timezone,
    this.syncStatus,
    this.recordedAt,
    this.lastSyncedAt,
    this.challengeUpdates = const [],
    this.statusCode,
    this.errorMessage,
  });

  factory StepSyncResult.fromJson(Map<String, dynamic> json, {int? statusCode}) {
    final rawUpdates = json['challenge_updates'];
    final updates = rawUpdates is List
        ? rawUpdates
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList()
        : const <Map<String, dynamic>>[];

    return StepSyncResult(
      success: json['success'] == true,
      date: (json['date'] ?? '').toString(),
      steps: _parseInt(json['steps'], fallback: 0),
      source: (json['source'] ?? '').toString(),
      timezone: (json['timezone'] ?? 'Asia/Kolkata').toString(),
      syncStatus: json['sync_status']?.toString(),
      recordedAt: DateTime.tryParse(json['recorded_at']?.toString() ?? ''),
      lastSyncedAt: DateTime.tryParse(json['last_synced_at']?.toString() ?? ''),
      challengeUpdates: updates,
      statusCode: statusCode,
    );
  }
}

/// Snapshot returned by `GET /api/v1/activity/steps/today` and items in `/steps/history`.
class DailyStepSnapshot {
  final String date;
  final int? steps;
  final String? source;
  final String timezone;
  final DateTime? recordedAt;
  final DateTime? lastSyncedAt;
  final bool hasData;

  const DailyStepSnapshot({
    required this.date,
    this.steps,
    this.source,
    required this.timezone,
    this.recordedAt,
    this.lastSyncedAt,
    required this.hasData,
  });

  factory DailyStepSnapshot.fromJson(Map<String, dynamic> json) {
    final rawSteps = json['steps'];
    final parsedSteps = rawSteps == null ? null : _parseInt(rawSteps, fallback: 0);
    return DailyStepSnapshot(
      date: (json['date'] ?? '').toString(),
      steps: parsedSteps,
      source: json['source']?.toString(),
      timezone: (json['timezone'] ?? 'Asia/Kolkata').toString(),
      recordedAt: DateTime.tryParse(json['recorded_at']?.toString() ?? ''),
      lastSyncedAt: DateTime.tryParse(json['last_synced_at']?.toString() ?? ''),
      hasData: json['has_data'] == true || parsedSteps != null,
    );
  }
}

/// Response returned by `GET /api/v1/activity/steps/history`.
class StepHistoryResult {
  final String startDate;
  final String endDate;
  final int totalDays;
  final int syncedDays;
  final List<DailyStepSnapshot> days;

  const StepHistoryResult({
    required this.startDate,
    required this.endDate,
    required this.totalDays,
    required this.syncedDays,
    required this.days,
  });

  factory StepHistoryResult.fromJson(Map<String, dynamic> json) {
    final rawDays = json['days'];
    final days = rawDays is List
        ? rawDays
            .whereType<Map>()
            .map((e) => DailyStepSnapshot.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : const <DailyStepSnapshot>[];

    return StepHistoryResult(
      startDate: (json['start_date'] ?? '').toString(),
      endDate: (json['end_date'] ?? '').toString(),
      totalDays: _parseInt(json['total_days'], fallback: days.length),
      syncedDays: _parseInt(json['synced_days'], fallback: 0),
      days: days,
    );
  }
}

/// Service integrating `/api/v1/activity/steps/{sync,today,history}`.
class ActivityStepsService {
  ActivityStepsService._();
  static final ActivityStepsService instance = ActivityStepsService._();

  /// Injectable hook set by [officialChallengesProvider] so step syncs
  /// refresh reactive challenge state without tight coupling.
  Future<void> Function({String? expectedAccountId, int? expectedDioEpoch})?
      officialProgressRefreshHook;

  int? _currentDioEpoch() {
    try {
      return DioClient.instance.sessionEpoch;
    } catch (_) {
      return null;
    }
  }

  String? _currentDioAccountId() {
    try {
      return DioClient.instance.activeAccountId;
    } catch (_) {
      return null;
    }
  }

  bool _isSameDioSession(String? accountId, int? epoch) {
    if (epoch != null && _currentDioEpoch() != epoch) return false;
    if (accountId != null && _currentDioAccountId() != accountId) return false;
    return true;
  }

  static const String defaultTimezone = 'Asia/Kolkata';

  static String formatDate(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// Formats a DateTime as timezone-aware ISO-8601 (e.g. `2026-11-27T14:30:00+05:30`).
  static String formatTzAwareIso(DateTime dt) {
    final local = dt.isUtc ? dt.toLocal() : dt;
    final offset = local.timeZoneOffset;
    final sign = offset.isNegative ? '-' : '+';
    final absHours = offset.inHours.abs().toString().padLeft(2, '0');
    final absMinutes = (offset.inMinutes.abs() % 60).toString().padLeft(2, '0');
    final y = local.year.toString().padLeft(4, '0');
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final ss = local.second.toString().padLeft(2, '0');
    return '$y-$m-${d}T$hh:$mm:$ss$sign$absHours:$absMinutes';
  }

  /// Upserts authoritative cumulative daily step snapshot and reconciles active `STEP_COUNT` challenges.
  /// `POST /api/v1/activity/steps/sync`
  Future<StepSyncResult> syncDailySteps({
    required int steps,
    DateTime? date,
    ActivityStepSource? source,
    String timezone = defaultTimezone,
    DateTime? recordedAt,
    bool triggerProgressRefresh = true,
  }) async {
    final now = recordedAt ?? DateTime.now();
    final targetDate = formatDate(date ?? now);
    final resolvedSource = (source ?? ActivityStepSource.platformDefault).apiValue;
    final clampedSteps = steps.clamp(0, 200000);

    final payload = <String, dynamic>{
      'date': targetDate,
      'steps': clampedSteps,
      'source': resolvedSource,
      'timezone': timezone,
      'recorded_at': formatTzAwareIso(now),
    };

    final capturedAccountId = _currentDioAccountId();
    final capturedDioEpoch = _currentDioEpoch();

    try {
      final dio = DioClient.instance.dio;
      final response = await dio.post(
        '/api/v1/activity/steps/sync',
        data: payload,
        options: Options(extra: {'useCache': false}),
      );

      if (!_isSameDioSession(capturedAccountId, capturedDioEpoch)) {
        return StepSyncResult(
          success: false,
          date: targetDate,
          steps: clampedSteps,
          source: resolvedSource,
          timezone: timezone,
          statusCode: response.statusCode,
          errorMessage: 'Session changed',
        );
      }

      if (response.statusCode == 200 && response.data is Map) {
        final result = StepSyncResult.fromJson(
          Map<String, dynamic>.from(response.data as Map),
          statusCode: response.statusCode,
        );
        if (result.success) {
          unawaited(
            EngagementHooks.onStepsSynced(
              date: result.date,
              steps: result.steps,
              recordedAt: result.recordedAt,
              syncedAt: result.lastSyncedAt,
              accountId: capturedAccountId,
            ),
          );
        }
        if (result.success && triggerProgressRefresh) {
          final hook = officialProgressRefreshHook;
          if (hook != null) {
            unawaited(
              hook(
                expectedAccountId: capturedAccountId,
                expectedDioEpoch: capturedDioEpoch,
              ),
            );
          } else {
            unawaited(OfficialChallengesService.instance.refreshActiveProgresses());
          }
        }
        return result;
      }

      return StepSyncResult(
        success: false,
        date: targetDate,
        steps: clampedSteps,
        source: resolvedSource,
        timezone: timezone,
        statusCode: response.statusCode,
        errorMessage: 'Failed to sync daily steps',
      );
    } on DioException catch (e) {
      final statusCode = e.response?.statusCode;
      String? detail;
      final data = e.response?.data;
      if (data is Map) {
        detail = data['detail']?.toString() ?? data['error']?['message']?.toString();
      }
      debugPrint(
        '[ActivityStepsService] syncDailySteps failed ($statusCode): ${detail ?? e.message}',
      );
      return StepSyncResult(
        success: false,
        date: targetDate,
        steps: clampedSteps,
        source: resolvedSource,
        timezone: timezone,
        statusCode: statusCode,
        errorMessage: detail ?? e.message ?? 'Failed to sync daily steps',
      );
    } catch (e) {
      debugPrint('[ActivityStepsService] syncDailySteps error: $e');
      return StepSyncResult(
        success: false,
        date: targetDate,
        steps: clampedSteps,
        source: resolvedSource,
        timezone: timezone,
        errorMessage: e.toString(),
      );
    }
  }

  /// Fetches today's authoritative step snapshot.
  /// `GET /api/v1/activity/steps/today?timezone=...`
  Future<DailyStepSnapshot?> getTodaySteps({
    String timezone = defaultTimezone,
  }) async {
    try {
      final dio = DioClient.instance.dio;
      final response = await dio.get(
        '/api/v1/activity/steps/today',
        queryParameters: {'timezone': timezone},
        options: Options(extra: {'useCache': false}),
      );

      if (response.statusCode == 200 && response.data is Map) {
        return DailyStepSnapshot.fromJson(
          Map<String, dynamic>.from(response.data as Map),
        );
      }
    } catch (e) {
      debugPrint('[ActivityStepsService] getTodaySteps failed: $e');
    }
    return null;
  }

  /// Fetches chronological daily step snapshots for a date range (`<= 90` days).
  /// `GET /api/v1/activity/steps/history?start_date=...&end_date=...`
  Future<StepHistoryResult?> getStepHistory({
    required DateTime startDate,
    required DateTime endDate,
  }) async {
    try {
      final dio = DioClient.instance.dio;
      final response = await dio.get(
        '/api/v1/activity/steps/history',
        queryParameters: {
          'start_date': formatDate(startDate),
          'end_date': formatDate(endDate),
        },
        options: Options(extra: {'useCache': false}),
      );

      if (response.statusCode == 200 && response.data is Map) {
        return StepHistoryResult.fromJson(
          Map<String, dynamic>.from(response.data as Map),
        );
      }
    } catch (e) {
      debugPrint('[ActivityStepsService] getStepHistory failed: $e');
    }
    return null;
  }
}

int _parseInt(dynamic value, {required int fallback}) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? fallback;
}
