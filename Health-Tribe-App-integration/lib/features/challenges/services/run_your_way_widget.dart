import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../domain/models/dynamic_widget_snapshot.dart';
import '../providers/running_sync_coordinator.dart';
import 'run_challenge_store.dart';

const runYourWayWidgetProviderName =
    'com.healthtribe.app.RunYourWayWidgetProvider';

/// Manages per-`appWidgetId` preferences and versioned `schemaVersion = 2`
/// snapshots for independent Android/iOS widget instances.
class WidgetInstanceRegistry {
  static const _prefsKey = 'widget_instance_registry_v2';

  static String snapshotKey(String widgetInstanceId) =>
      'widget_instance_${widgetInstanceId}_v2';

  static Future<List<WidgetInstancePreference>> loadForAccount(
    String accountId,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map>()
          .map(
            (item) => WidgetInstancePreference.fromJson(
              Map<String, dynamic>.from(item),
            ),
          )
          .where((item) => item.accountId == accountId)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<void> savePreference(WidgetInstancePreference pref) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    final items = <WidgetInstancePreference>[];
    if (raw != null && raw.isNotEmpty) {
      try {
        final list = jsonDecode(raw) as List<dynamic>;
        for (final entry in list.whereType<Map>()) {
          final parsed = WidgetInstancePreference.fromJson(
            Map<String, dynamic>.from(entry),
          );
          if (parsed.widgetInstanceId != pref.widgetInstanceId) {
            items.add(parsed);
          }
        }
      } catch (_) {}
    }
    items.add(pref);
    await prefs.setString(
      _prefsKey,
      jsonEncode(items.map((e) => e.toJson()).toList()),
    );
  }

  static Future<void> clearAllSnapshots() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      for (final entry in list.whereType<Map>()) {
        final id = entry['widgetInstanceId']?.toString();
        if (id != null && id.isNotEmpty) {
          await HomeWidget.saveWidgetData<String>(snapshotKey(id), null);
        }
      }
    } catch (_) {}
  }
}

class RunYourWayWidget {
  static const _snapshotKey = 'run_your_way_widget_v1';
  static const _duration = runChallengeDays;
  static String? _account;
  static int _revision = 0;
  static Future<void> _pending = Future.value();

  static bool get _supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<void> setAccount(String? account) async {
    if (!_supported) return;
    if (_account != account || account == null) {
      _account = account;
      await _write(null, ++_revision);
      if (account == null) {
        await WidgetInstanceRegistry.clearAllSnapshots();
      }
    }
    if (account != null && _account == account) await refresh(account);
  }

  static Future<void> refresh(
    String account, {
    RunningSyncStatus? syncStatus,
  }) async {
    if (!_supported || _account != account) return;
    final revision = ++_revision;
    try {
      final saved = await RunChallengeStore(account).load();
      if (_revision != revision || _account != account) return;
      final joined = DateTime.tryParse(saved['joined'] as String? ?? '');
      final runs = (saved['runs'] as List? ?? const [])
          .cast<Map<String, dynamic>>()
          .map(RecordedRun.fromJson)
          .toList();

      final defaultSnapshot = joined == null
          ? null
          : resolveRunningWidgetSnapshot(
              joined: joined,
              runs: runs,
              syncStatus: syncStatus,
              sessionEpoch: revision,
            ).toJson();
      await _write(defaultSnapshot, revision);

      // Update any registered independent running widget instances.
      final instances = await WidgetInstanceRegistry.loadForAccount(account);
      for (final inst in instances) {
        if (inst.activityCode != 'RUNNING_DISTANCE') continue;
        if (_revision != revision || _account != account) return;
        final snap = resolveRunningWidgetSnapshot(
          widgetInstanceId: inst.widgetInstanceId,
          widgetFamily: inst.widgetFamily,
          challengeId: inst.challengeId.isEmpty
              ? 'local_run_your_way'
              : inst.challengeId,
          enrollmentId: inst.enrollmentId,
          joined: joined,
          runs: runs,
          syncStatus: syncStatus,
          sessionEpoch: revision,
          actionUri: inst.actionUri,
        );
        await HomeWidget.saveWidgetData<String>(
          WidgetInstanceRegistry.snapshotKey(inst.widgetInstanceId),
          jsonEncode(snap.toJson()),
        );
      }
      if (instances.isNotEmpty) {
        await HomeWidget.updateWidget(
          qualifiedAndroidName: runYourWayWidgetProviderName,
        );
      }
    } catch (error) {
      debugPrint('Could not read Run Your Way widget progress: $error');
      await _write(null, revision);
    }
  }

  /// Backward-compatible static snapshot helper preserving existing test contracts
  /// while emitting v2 fields without misusing `distance` for days.
  static Map<String, Object> snapshot({
    required DateTime joined,
    required Iterable<RecordedRun> runs,
    double? goalMeters,
  }) {
    final start = joined.toLocal();
    final days = RunDailyProgress(
      start,
      runs,
      goalMeters: goalMeters,
    ).completedDays;
    final remaining = _duration - days.length;
    final v2 = resolveRunningWidgetSnapshot(
      joined: joined,
      runs: runs,
      dailyTargetMeters: goalMeters,
    );
    return {
      ...v2.toJson(),
      'startDate': start.toIso8601String().split('T').first,
      'duration': _duration,
      'distance': days.length.toString(),
      'target': '$_duration days',
      'remaining': remaining == 1 ? '1 day' : '$remaining days',
      'progress': days.length * 100 ~/ _duration,
      'recordedDays': days.toList()..sort(),
    };
  }

  static Future<void> _write(Map<String, Object?>? snapshot, int revision) {
    _pending = _pending
        .then((_) async {
          if (revision != _revision) return;
          await HomeWidget.saveWidgetData<String>(
            _snapshotKey,
            snapshot == null ? null : jsonEncode(snapshot),
          );
          await HomeWidget.updateWidget(
            qualifiedAndroidName: runYourWayWidgetProviderName,
          );
        })
        .catchError((Object error) {
          debugPrint('Could not update Run Your Way widget: $error');
        });
    return _pending;
  }
}
