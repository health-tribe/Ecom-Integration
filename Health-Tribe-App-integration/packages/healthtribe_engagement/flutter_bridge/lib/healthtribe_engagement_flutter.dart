import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:healthtribe_engagement/healthtribe_engagement.dart';
import 'package:timezone/timezone.dart' as tz;

/// The host must initialize the timezone database and supply the user's chosen
/// location. No device permission requests or plugin initialization here.
class TimezoneCalendarPolicy extends CalendarPolicy {
  final tz.Location location;
  TimezoneCalendarPolicy(this.location);
  @override
  DateTime local(DateTime t) => tz.TZDateTime.from(t, location);
  @override
  DateTime atHour(DateTime t, int hour) {
    final d = local(t);
    return tz.TZDateTime(location, d.year, d.month, d.day, hour).toUtc();
  }

  @override
  DateTime shiftDays(DateTime instant, int days) {
    final d = local(instant);
    return tz.TZDateTime(
      location,
      d.year,
      d.month,
      d.day + days,
      d.hour,
      d.minute,
      d.second,
      d.millisecond,
      d.microsecond,
    ).toUtc();
  }
}

/// Uses the exact named-argument APIs observed in ChallengeReminderService.
/// The same plugin singleton must own all pending reminders. Permissions and
/// tap dispatch are supplied by the host, not by this adapter.
class FlutterLocalNotificationDriver implements LocalNotificationDriver {
  final FlutterLocalNotificationsPlugin plugin;
  final tz.Location location;
  final Future<bool> Function() permissionCheck;
  final int maxPending;
  final ExternalNotificationInventory? externalInventory;
  final bool allowMacOS;
  FlutterLocalNotificationDriver({
    required this.plugin,
    required this.location,
    required this.permissionCheck,
    this.maxPending = 60,
    this.externalInventory,
    this.allowMacOS = false,
  });
  bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          (allowMacOS && defaultTargetPlatform == TargetPlatform.macOS));
  @override
  Future<bool> permitted() async => supported && await permissionCheck();
  @override
  Future<Set<int>> pendingIds() async => supported
      ? (await plugin.pendingNotificationRequests()).map((r) => r.id).toSet()
      : <int>{};
  @override
  Future<void> cancel(int id) async {
    if (supported) {
      await plugin.cancel(id: id);
    }
  }

  @override
  Future<void> upsert(
    int id,
    String channel,
    String title,
    String body,
    DateTime utc,
    String payload,
  ) async {
    if (!await permitted()) {
      throw StateError('Notification permission unavailable');
    }
    final pending = await pendingIds();
    final extIds = externalInventory == null
        ? const <int>{}
        : (await externalInventory!.activeEntries()).map((e) => e.id).toSet();
    final occupied = <int>{...pending, ...extIds};
    if (!occupied.contains(id) && occupied.length >= maxPending) {
      throw NotificationCapacityException(
        'Pending notification capacity reached',
      );
    }
    final now = DateTime.now().toUtc();
    // Never schedule an instant in the past, including a just-selected immediate nudge.
    final instant = utc.isAfter(now.add(const Duration(seconds: 2)))
        ? utc
        : now.add(const Duration(seconds: 2));
    await plugin.zonedSchedule(
      id: id,
      title: title,
      body: body,
      scheduledDate: tz.TZDateTime.from(instant, location),
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          channel,
          'Health Tribe engagement',
          channelDescription: 'Optional habit and cart reminders',
          importance: Importance.defaultImportance,
          priority: Priority.defaultPriority,
        ),
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: false,
          presentSound: false,
        ),
        macOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: false,
          presentSound: false,
        ),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      payload: payload,
    );
  }
}
