import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:healthtribe_engagement/healthtribe_engagement.dart';
import 'package:healthtribe_engagement_flutter/healthtribe_engagement_flutter.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

void main() {
  setUpAll(tzdata.initializeTimeZones);

  test('calendar-day addition preserves local hour across DST', () {
    final calendar = TimezoneCalendarPolicy(tz.getLocation('America/New_York'));
    final before = calendar.atHour(DateTime.utc(2026, 3, 7, 18), 18);
    final after = calendar.shiftDays(before, 1);
    expect(calendar.local(after).hour, 18);
    expect(after.difference(before), const Duration(hours: 23));
    expect(calendar.daysBetween(before, after), 1);
  });

  test('fall-back 25-hour DST preserves quiet hours and local calendar days', () {
    final calendar = TimezoneCalendarPolicy(tz.getLocation('America/New_York'));
    const cfg = EngagementConfig(enabled: true, quietStart: 21, quietEnd: 8);
    // 2026-11-01 is US Fall Back (EDT -04 -> EST -05).
    final before = calendar.atHour(DateTime.utc(2026, 10, 31, 22), 22);
    final after = calendar.shiftDays(before, 1);
    expect(calendar.local(after).hour, 22);
    expect(after.difference(before), const Duration(hours: 25));
    expect(calendar.daysBetween(before, after), 1);

    // 22:00 EDT on Oct 31 pushed outside quiet hours lands at 08:00 EST on Nov 1.
    final deferred = calendar.outsideQuiet(before, cfg);
    expect(calendar.local(deferred).hour, 8);
    expect(calendar.daysBetween(before, deferred), 1);
  });

  test(
    'timezone shift between IST and America/New_York adjusts quiet and preferred times',
    () {
      final ist = TimezoneCalendarPolicy(tz.getLocation('Asia/Kolkata'));
      final ny = TimezoneCalendarPolicy(tz.getLocation('America/New_York'));
      final instant = DateTime.utc(2026, 12, 16, 16); // 21:30 IST, 11:00 EST
      const cfg = EngagementConfig(enabled: true, quietStart: 21, quietEnd: 8);
      expect(ist.outsideQuiet(instant, cfg).isAfter(instant), isTrue);
      expect(ny.outsideQuiet(instant, cfg), instant);
    },
  );

  test(
    'driver supported flag defaults to Android/iOS unless allowMacOS is opted in',
    () {
      final plugin = FlutterLocalNotificationsPlugin();
      final loc = tz.UTC;
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final defaultDriver = FlutterLocalNotificationDriver(
        plugin: plugin,
        location: loc,
        permissionCheck: () async => true,
      );
      expect(defaultDriver.supported, isFalse);

      final macDriver = FlutterLocalNotificationDriver(
        plugin: plugin,
        location: loc,
        permissionCheck: () async => true,
        allowMacOS: true,
      );
      expect(macDriver.supported, isTrue);
    },
  );
}
