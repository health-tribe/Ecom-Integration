import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

import 'package:health_tribe_app/core/models/reminder_preferences.dart';
import 'package:health_tribe_app/core/services/notification_action_coordinator.dart';
import 'package:health_tribe_app/core/services/reminder_preferences_service.dart';

/// Snapshot of an active/joined challenge used to schedule timely local reminders.
@immutable
class ChallengeReminderTarget {
  final String accountId;
  final String challengeId;
  final String title;
  final int currentDay;
  final int durationDays;
  final bool isJoined;
  final bool isTodayCompleted;
  final bool isPhotoDue;
  final String activityUnit;

  const ChallengeReminderTarget({
    required this.accountId,
    required this.challengeId,
    required this.title,
    required this.currentDay,
    required this.durationDays,
    required this.isJoined,
    required this.isTodayCompleted,
    required this.isPhotoDue,
    this.activityUnit = 'steps',
  });

  Map<String, dynamic> toSignatureMap() => {
        'accountId': accountId,
        'challengeId': challengeId,
        'title': title,
        'currentDay': currentDay,
        'durationDays': durationDays,
        'isJoined': isJoined,
        'isTodayCompleted': isTodayCompleted,
        'isPhotoDue': isPhotoDue,
        'activityUnit': activityUnit,
      };
}

/// Manages local timing notifications tailored to active challenges
/// (daily check-in reminders, photo-due nudges, final-day deadlines, and inactivity nudges).
class ChallengeReminderService {
  ChallengeReminderService._();
  static final ChallengeReminderService instance = ChallengeReminderService._();

  static const String _channelId = 'health_tribe_challenge_reminders';
  static const String _channelName = 'Challenge Reminders';
  static const String _channelDesc =
      'Timely reminders for your active challenges, daily goals, and deadlines.';
  static const String _prefScheduledIdsKey = 'ht_challenge_reminder_ids_v1';

  // ID range [800000..899999] is disjoint from MealReminderService IDs (<= 12314).
  static const int _idBase = 800000;
  static const int _idBuckets = 9000;

  final FlutterLocalNotificationsPlugin _notificationsPlugin =
      FlutterLocalNotificationsPlugin();

  bool _isInitialized = false;
  List<ChallengeReminderTarget> _lastTargets = const [];
  String? _lastSyncSignature;
  final Map<int, String> _scheduledSignatures = {};
  Completer<void>? _syncLock;

  @visibleForTesting
  static Future<void> Function(
    int id,
    String title,
    String body,
    DateTime scheduledDate,
    String payload,
  )? scheduleOverride;

  @visibleForTesting
  static Future<void> Function(int id)? cancelOverride;

  Future<void> initialize() async {
    if (_isInitialized) return;
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      _isInitialized = true;
      return;
    }

    try {
      tz.initializeTimeZones();
      try {
        final offset = DateTime.now().timeZoneOffset;
        for (final loc in tz.timeZoneDatabase.locations.values) {
          if (loc.currentTimeZone.offset == offset) {
            tz.setLocalLocation(loc);
            break;
          }
        }
      } catch (_) {
        tz.setLocalLocation(tz.getLocation('UTC'));
      }

      const androidInit = AndroidInitializationSettings('ic_stat_healthtribe');
      const darwinInit = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      );

      await _notificationsPlugin.initialize(
        settings: const InitializationSettings(
          android: androidInit,
          iOS: darwinInit,
        ),
        onDidReceiveNotificationResponse:
            NotificationActionCoordinator.handleLocalNotificationResponse,
      );

      if (Platform.isAndroid) {
        const channel = AndroidNotificationChannel(
          _channelId,
          _channelName,
          description: _channelDesc,
          importance: Importance.high,
          playSound: true,
          enableVibration: true,
        );
        await _notificationsPlugin
            .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>()
            ?.createNotificationChannel(channel);
      }

      _isInitialized = true;
    } catch (e) {
      debugPrint('[ChallengeReminderService] Initialization error: $e');
    }
  }

  /// Computes a deterministic notification ID for a challenge, slot, and day offset.
  static int computeReminderId(String challengeId, int slot, {int dayOffset = 0}) {
    final bucket = challengeId.hashCode.abs() % _idBuckets;
    return _idBase + bucket * 10 + (dayOffset.clamp(0, 7) * 1 + slot).clamp(0, 9);
  }

  /// Parses `HH:mm` into `(hour, minute)` with a safe fallback of `09:00`.
  static (int, int) parseReminderTime(String rawTime) {
    final parts = rawTime.trim().split(':');
    if (parts.length == 2) {
      final h = int.tryParse(parts[0]);
      final m = int.tryParse(parts[1]);
      if (h != null && m != null && h >= 0 && h <= 23 && m >= 0 && m <= 59) {
        return (h, m);
      }
    }
    return (9, 0);
  }

  /// Synchronizes local challenge notifications for the given active targets.
  Future<void> syncChallenges(
    List<ChallengeReminderTarget> targets, {
    ReminderPreferences? preferencesOverride,
    DateTime? nowOverride,
  }) async {
    _lastTargets = List<ChallengeReminderTarget>.unmodifiable(targets);
    while (_syncLock != null) {
      try {
        await _syncLock!.future;
      } catch (_) {}
    }

    final lock = Completer<void>();
    _syncLock = lock;
    try {
      await _doSyncChallenges(
        targets,
        preferencesOverride: preferencesOverride,
        nowOverride: nowOverride,
      );
    } finally {
      if (_syncLock == lock) {
        _syncLock = null;
      }
      if (!lock.isCompleted) {
        lock.complete();
      }
    }
  }

  /// Re-evaluates the most recent challenge targets after reminder preferences change.
  Future<void> resyncWithLatestTargets() async {
    _lastSyncSignature = null;
    await syncChallenges(_lastTargets);
  }

  Future<void> _doSyncChallenges(
    List<ChallengeReminderTarget> targets, {
    ReminderPreferences? preferencesOverride,
    DateTime? nowOverride,
  }) async {
    final prefs =
        preferencesOverride ?? await ReminderPreferencesService.getPreferences();
    final now = nowOverride ?? DateTime.now();
    final todayKey =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

    final signature = jsonEncode({
      'day': todayKey,
      'prefs': prefs.toJson(),
      'targets': targets.map((t) => t.toSignatureMap()).toList(),
    });
    if (_lastSyncSignature == signature) return;

    await initialize();

    final activeTargets = targets.where((t) => t.isJoined).toList();
    final desiredReminders = <int, _PlannedChallengeReminder>{};
    final (dailyHour, dailyMinute) = parseReminderTime(prefs.dailyReminderTime);

    for (final target in activeTargets) {
      final remainingDays =
          (target.durationDays - target.currentDay + 1).clamp(1, 7);

      // 1. Daily challenge timing reminder
      if (prefs.dailyReminderEnabled) {
        for (int offset = 0; offset < remainingDays; offset++) {
          if (offset == 0 && target.isTodayCompleted) continue;
          final day = DateTime(now.year, now.month, now.day + offset);
          final fireAt = DateTime(day.year, day.month, day.day, dailyHour, dailyMinute);
          if (!fireAt.isAfter(now)) continue;

          final id = computeReminderId(target.challengeId, 0, dayOffset: offset);
          desiredReminders[id] = _PlannedChallengeReminder(
            id: id,
            title: target.title,
            body: offset == 0 && target.isPhotoDue
                ? 'You hit today\'s goal! Post your photo to complete Day ${target.currentDay}.'
                : 'Day ${(target.currentDay + offset).clamp(1, target.durationDays)} of ${target.durationDays}: keep your ${target.title} streak going.',
            scheduledDate: fireAt,
            payload: jsonEncode({
              'action': 'open_challenge',
              'challengeId': target.challengeId,
              'postPhoto': offset == 0 && target.isPhotoDue,
            }),
          );
        }
      }

      // 2. Same-day photo-due nudge (19:30) when goal is met but photo is pending
      if (target.isPhotoDue && !target.isTodayCompleted) {
        final photoDueAt = DateTime(now.year, now.month, now.day, 19, 30);
        if (photoDueAt.isAfter(now)) {
          final id = computeReminderId(target.challengeId, 8);
          desiredReminders[id] = _PlannedChallengeReminder(
            id: id,
            title: '${target.title} — Photo due',
            body:
                'Goal reached for Day ${target.currentDay}! Share your challenge photo before midnight.',
            scheduledDate: photoDueAt,
            payload: jsonEncode({
              'action': 'open_challenge',
              'challengeId': target.challengeId,
              'postPhoto': true,
            }),
          );
        }
      }

      // 3. Deadline reminder on the final day (18:00) if not yet completed
      if (prefs.deadlineReminderEnabled &&
          target.currentDay >= target.durationDays &&
          !target.isTodayCompleted) {
        final deadlineAt = DateTime(now.year, now.month, now.day, 18, 0);
        if (deadlineAt.isAfter(now)) {
          final id = computeReminderId(target.challengeId, 9);
          desiredReminders[id] = _PlannedChallengeReminder(
            id: id,
            title: '${target.title} ends today',
            body:
                'Final day! Finish today\'s ${target.activityUnit.isEmpty ? 'task' : target.activityUnit} to complete the challenge.',
            scheduledDate: deadlineAt,
            payload: jsonEncode({
              'action': 'open_challenge',
              'challengeId': target.challengeId,
              'postPhoto': target.isPhotoDue,
            }),
          );
        }
      }

      // 4. Inactivity nudge (scheduled N days from now, reset on every sync)
      if (prefs.inactivityNudgeEnabled && prefs.inactivityNudgeDays > 0) {
        final nudgeDay = DateTime(
          now.year,
          now.month,
          now.day + prefs.inactivityNudgeDays,
        );
        final nudgeAt = DateTime(
          nudgeDay.year,
          nudgeDay.month,
          nudgeDay.day,
          dailyHour,
          dailyMinute,
        );
        final id = computeReminderId(target.challengeId, 7);
        desiredReminders[id] = _PlannedChallengeReminder(
          id: id,
          title: 'Missing you in ${target.title}',
          body:
              'Jump back in today to keep your ${target.title} progress alive.',
          scheduledDate: nudgeAt,
          payload: jsonEncode({
            'action': 'open_challenge',
            'challengeId': target.challengeId,
            'postPhoto': false,
          }),
        );
      }
    }

    // Cancel any previously scheduled challenge reminders that are no longer desired
    final sp = await SharedPreferences.getInstance();
    final previousIds = (sp.getStringList(_prefScheduledIdsKey) ?? const [])
        .map(int.tryParse)
        .whereType<int>()
        .toSet();
    final toCancel = previousIds.difference(desiredReminders.keys.toSet());
    for (final id in toCancel) {
      await _cancelById(id);
      _scheduledSignatures.remove(id);
    }

    // Schedule new or updated reminders
    for (final reminder in desiredReminders.values) {
      final itemSig =
          '${reminder.scheduledDate.millisecondsSinceEpoch}:${reminder.title}:${reminder.body}';
      if (_scheduledSignatures[reminder.id] == itemSig) continue;
      await _scheduleReminder(reminder);
      _scheduledSignatures[reminder.id] = itemSig;
    }

    await sp.setStringList(
      _prefScheduledIdsKey,
      desiredReminders.keys.map((id) => id.toString()).toList(),
    );
    _lastSyncSignature = signature;
  }

  Future<void> _scheduleReminder(_PlannedChallengeReminder reminder) async {
    if (scheduleOverride != null) {
      await scheduleOverride!(
        reminder.id,
        reminder.title,
        reminder.body,
        reminder.scheduledDate,
        reminder.payload,
      );
      return;
    }
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return;
    }

    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        _channelId,
        _channelName,
        channelDescription: _channelDesc,
        importance: Importance.high,
        priority: Priority.high,
        icon: 'ic_stat_healthtribe',
        color: const Color(0xFF14AE5C),
      ),
      iOS: const DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      ),
    );

    await _notificationsPlugin.zonedSchedule(
      id: reminder.id,
      title: reminder.title,
      body: reminder.body,
      scheduledDate: tz.TZDateTime.from(reminder.scheduledDate, tz.local),
      notificationDetails: details,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      payload: reminder.payload,
    );
  }

  Future<void> _cancelById(int id) async {
    if (cancelOverride != null) {
      await cancelOverride!(id);
      return;
    }
    try {
      await _notificationsPlugin.cancel(id: id);
    } catch (e) {
      debugPrint('[ChallengeReminderService] Error cancelling id=$id: $e');
    }
  }

  /// Cancels all scheduled challenge timing notifications (e.g., on logout).
  Future<void> cancelAll() async {
    _lastTargets = const [];
    _lastSyncSignature = null;
    _scheduledSignatures.clear();
    try {
      final sp = await SharedPreferences.getInstance();
      final ids = (sp.getStringList(_prefScheduledIdsKey) ?? const [])
          .map(int.tryParse)
          .whereType<int>();
      for (final id in ids) {
        await _cancelById(id);
      }
      await sp.remove(_prefScheduledIdsKey);
    } catch (e) {
      debugPrint('[ChallengeReminderService] Error cancelling all: $e');
    }
  }
}

class _PlannedChallengeReminder {
  final int id;
  final String title;
  final String body;
  final DateTime scheduledDate;
  final String payload;

  const _PlannedChallengeReminder({
    required this.id,
    required this.title,
    required this.body,
    required this.scheduledDate,
    required this.payload,
  });
}
