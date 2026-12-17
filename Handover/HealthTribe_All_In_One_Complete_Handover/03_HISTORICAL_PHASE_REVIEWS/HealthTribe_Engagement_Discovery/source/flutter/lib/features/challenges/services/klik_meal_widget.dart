import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';

import '../domain/models/dynamic_widget_snapshot.dart';
import 'local_meal_challenge_store.dart';
import 'run_your_way_widget.dart';

const klikMealWidgetProviderName = 'com.healthtribe.app.KlikMealWidgetProvider';

class KlikMealWidget {
  static const _key = 'klik_meal_widget_v1';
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
    }
    if (account == null || _account != account) return;
    final revision = ++_revision;
    try {
      final progress = await LocalMealChallengeStore(account).load();
      if (_revision != revision || _account != account) return;
      await _write(snapshot(progress), revision);
      await _refreshInstances(account, progress, revision);
    } catch (error) {
      debugPrint('Could not read KliK widget progress: $error');
      await _write(null, revision);
    }
  }

  static Future<void> update(
    String account,
    LocalMealChallengeProgress progress, {
    int mealsLoggedToday = 0,
    int mealTargetPerDay = 1,
  }) async {
    if (!_supported || _account != account) return;
    final revision = ++_revision;
    await _write(
      snapshot(
        progress,
        mealsLoggedToday: mealsLoggedToday,
        mealTargetPerDay: mealTargetPerDay,
      ),
      revision,
    );
    await _refreshInstances(
      account,
      progress,
      revision,
      mealsLoggedToday: mealsLoggedToday,
      mealTargetPerDay: mealTargetPerDay,
    );
  }

  static Future<void> _refreshInstances(
    String account,
    LocalMealChallengeProgress progress,
    int revision, {
    int mealsLoggedToday = 0,
    int mealTargetPerDay = 1,
  }) async {
    final instances = await WidgetInstanceRegistry.loadForAccount(account);
    var updatedAny = false;
    for (final inst in instances) {
      if (inst.activityCode != 'NUTRITION_DIARY') continue;
      if (_revision != revision || _account != account) return;
      final snap = resolveMealWidgetSnapshot(
        widgetInstanceId: inst.widgetInstanceId,
        widgetFamily: inst.widgetFamily,
        challengeId: inst.challengeId.isEmpty
            ? 'local_klik_your_meal'
            : inst.challengeId,
        enrollmentId: inst.enrollmentId,
        progress: progress,
        mealsLoggedToday: mealsLoggedToday,
        mealTargetPerDay: mealTargetPerDay,
        sessionEpoch: revision,
        actionUri: inst.actionUri,
      );
      await HomeWidget.saveWidgetData<String>(
        WidgetInstanceRegistry.snapshotKey(inst.widgetInstanceId),
        jsonEncode(snap.toJson()),
      );
      updatedAny = true;
    }
    if (updatedAny) {
      await HomeWidget.updateWidget(
        qualifiedAndroidName: klikMealWidgetProviderName,
      );
    }
  }

  static Map<String, Object?>? snapshot(
    LocalMealChallengeProgress progress, {
    int mealsLoggedToday = 0,
    int mealTargetPerDay = 1,
  }) {
    if (!progress.joined && progress.days.isEmpty) return null;
    final v2 = resolveMealWidgetSnapshot(
      progress: progress,
      mealsLoggedToday: mealsLoggedToday,
      mealTargetPerDay: mealTargetPerDay,
    );
    return v2.toJson();
  }

  static Future<void> _write(Map<String, Object?>? data, int revision) {
    _pending = _pending
        .then((_) async {
          if (revision != _revision) return;
          await HomeWidget.saveWidgetData<String>(
            _key,
            data == null ? null : jsonEncode(data),
          );
          await HomeWidget.updateWidget(
            qualifiedAndroidName: klikMealWidgetProviderName,
          );
        })
        .catchError((Object error) {
          debugPrint('Could not refresh KliK widget: $error');
        });
    return _pending;
  }
}
