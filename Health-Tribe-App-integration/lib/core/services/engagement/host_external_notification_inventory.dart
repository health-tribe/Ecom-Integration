import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:healthtribe_engagement/healthtribe_engagement.dart';
import 'package:health_tribe_app/core/models/meal_reminder_settings.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/models/reminder_preferences.dart';
import 'package:health_tribe_app/core/services/meal_reminder_service.dart';
import 'package:health_tribe_app/core/services/reminder_preferences_service.dart';

/// Disjoint ID ranges already owned by existing Health Tribe subsystems:
/// - `MealReminderService`: deterministic YYYYMMDD+meal <= 12314 plus test ID 999999
/// - `ChallengeReminderService`: [800000..899999]
/// Engagement reserves [900000..999000] so no ID collision is possible.
class HostExternalNotificationInventory
    implements ExternalNotificationInventory {
  HostExternalNotificationInventory({
    FlutterLocalNotificationsPlugin? plugin,
    Future<List<PendingNotificationRequest>> Function()? pendingFetcher,
    Future<MealReminderSettings> Function()? mealSettingsLoader,
    Future<ReminderPreferences> Function()? challengePreferencesLoader,
    DateTime Function()? clock,
  })  : _plugin = plugin,
        _pendingFetcher = pendingFetcher,
        _mealSettingsLoader =
            mealSettingsLoader ?? MealReminderService.instance.getSettings,
        _challengePreferencesLoader = challengePreferencesLoader ??
            ReminderPreferencesService.getPreferences,
        _clock = clock ?? DateTime.now;

  static const int engagementFirstId = 900000;
  static const int engagementLastId = 999000;

  static const List<IdRange> hostReservedRanges = <IdRange>[
    IdRange(0, 20000), // MealReminderService rolling window IDs (<= 12314)
    IdRange(700000, 799999), // CustomerSupportNavigator support notification IDs
    IdRange(800000, 899999), // ChallengeReminderService IDs
    IdRange(999999, 999999), // MealReminderService.triggerTestReminder testId
  ];

  final FlutterLocalNotificationsPlugin? _plugin;
  final Future<List<PendingNotificationRequest>> Function()? _pendingFetcher;
  final Future<MealReminderSettings> Function() _mealSettingsLoader;
  final Future<ReminderPreferences> Function() _challengePreferencesLoader;
  final DateTime Function() _clock;

  @override
  List<IdRange> get reservedIdRanges => hostReservedRanges;

  bool get _platformSupportsPending =>
      _pendingFetcher != null ||
      (!kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS ||
              defaultTargetPlatform == TargetPlatform.macOS));

  @override
  Future<List<ExternalNotificationEntry>> activeEntries() async {
    if (!_platformSupportsPending) return const [];
    try {
      final pending = _pendingFetcher != null
          ? await _pendingFetcher()
          : await (_plugin ?? FlutterLocalNotificationsPlugin())
              .pendingNotificationRequests();
      if (pending.isEmpty) return const [];

      MealReminderSettings? mealSettings;
      ReminderPreferences? challengePrefs;
      try {
        mealSettings = await _mealSettingsLoader();
      } catch (_) {}
      try {
        challengePrefs = await _challengePreferencesLoader();
      } catch (_) {}

      final now = _clock();
      final out = <ExternalNotificationEntry>[];
      for (final req in pending) {
        if (req.id >= engagementFirstId && req.id <= engagementLastId) {
          continue; // Owned by engagement, never treat as external.
        }
        final isSupport = req.id >= 700000 && req.id <= 799999;
        final isChallenge = req.id >= 800000 && req.id <= 899999;
        final isMeal = req.id <= 20000 || req.id == 999999;
        final source = isSupport
            ? 'customer_support'
            : isChallenge
                ? 'challenge_reminder'
                : isMeal
                    ? 'meal_reminder'
                    : 'host_notification';

        final scheduledAt = _resolveExternalScheduledTime(
          req: req,
          isMeal: isMeal,
          isChallenge: isChallenge,
          mealSettings: mealSettings,
          challengePrefs: challengePrefs,
          now: now,
        );

        out.add(
          ExternalNotificationEntry(
            id: req.id,
            source: source,
            scheduledAt: scheduledAt,
            channel: source,
          ),
        );
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  DateTime? _resolveExternalScheduledTime({
    required PendingNotificationRequest req,
    required bool isMeal,
    required bool isChallenge,
    required MealReminderSettings? mealSettings,
    required ReminderPreferences? challengePrefs,
    required DateTime now,
  }) {
    Map<String, dynamic>? payloadMap;
    final rawPayload = req.payload;
    if (rawPayload != null && rawPayload.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawPayload);
        if (decoded is Map<String, dynamic>) {
          payloadMap = decoded;
        }
      } catch (_) {}
    }

    final explicitTime = payloadMap?['scheduledAt']?.toString() ??
        payloadMap?['scheduled_at']?.toString();
    if (explicitTime != null) {
      final parsed = DateTime.tryParse(explicitTime)?.toUtc();
      if (parsed != null) return parsed;
    }

    if (isMeal && mealSettings != null && payloadMap != null) {
      final dateStr = payloadMap['date']?.toString();
      final mealName = payloadMap['mealType']?.toString();
      final date = dateStr == null ? null : DateTime.tryParse(dateStr);
      if (date != null && mealName != null) {
        final time = switch (mealName) {
          'breakfast' => mealSettings.effectiveBreakfastTime,
          'lunch' => mealSettings.effectiveLunchTime,
          'dinner' => mealSettings.effectiveDinnerTime,
          _ => null,
        };
        if (time != null) {
          return DateTime(date.year, date.month, date.day, time.hour, time.minute)
              .toUtc();
        }
      }
    }

    if (isChallenge && challengePrefs != null) {
      final parts = challengePrefs.dailyReminderTime.split(':');
      if (parts.length == 2) {
        final hour = int.tryParse(parts[0]);
        final minute = int.tryParse(parts[1]);
        if (hour != null && minute != null) {
          var candidate =
              DateTime(now.year, now.month, now.day, hour, minute);
          if (!candidate.isAfter(now)) {
            candidate = candidate.add(const Duration(days: 1));
          }
          return candidate.toUtc();
        }
      }
    }

    // Also inspect nutrition enum compatibility if needed later.
    assert(NutritionMealType.values.isNotEmpty);
    return null;
  }
}
