import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/services/api_service.dart';

@immutable
class WidgetSessionToken {
  final String accountId;
  final int sessionSeq;
  final int requestSeq;

  const WidgetSessionToken({
    required this.accountId,
    required this.sessionSeq,
    required this.requestSeq,
  });
}

class NutritionWidgetService {
  static const String androidWidgetProvider = 'com.healthtribe.app.NutritionWidgetProvider';
  static const String iosWidgetKind = 'HealthTribeNutritionWidget';
  static const String appGroupId = 'group.com.healthtribe.app';
  static const String snapshotKey = 'nutrition_widget_snapshot_v1';
  static const String _prefAccountIdKey = 'widget_saved_account_id';
  static const String _prefSessionSeqKey = 'widget_saved_session_seq';

  static String? _activeAccountId;
  static int _activeSessionSeq = 0;
  static int _sequenceCounter = 0;
  static int _lastCommittedRevision = -1;
  static String? _lastCommittedSignature;

  static Future<void> _coordinatorQueue = Future.value();

  static Future<T> _enqueue<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _coordinatorQueue = _coordinatorQueue.then((_) async {
      try {
        final result = await action();
        completer.complete(result);
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  static int? _safeRound(num? val) =>
      (val != null && val.isFinite && val >= 0) ? val.round() : null;

  /// Startup initialization with snapshot identity validation & counter alignment
  static Future<void> initializeWithAuthState({
    required String? authenticatedAccountId,
  }) => _enqueue(() async {
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      try {
        await HomeWidget.setAppGroupId(appGroupId);
      } catch (e) {
        debugPrint('[NutritionWidgetService] setAppGroupId failed: $e');
      }
    }

    final prefs = await SharedPreferences.getInstance();
    final savedAccountId = prefs.getString(_prefAccountIdKey);
    final savedSessionSeq = prefs.getInt(_prefSessionSeqKey) ?? 0;

    if (authenticatedAccountId == null) {
      _activeAccountId = null;
      _activeSessionSeq = savedSessionSeq + 1;
      _sequenceCounter = 0;
      _lastCommittedRevision = -1;
      _lastCommittedSignature = null;
      await prefs.remove(_prefAccountIdKey);
      await prefs.setInt(_prefSessionSeqKey, _activeSessionSeq);
      await _writeSnapshotLocked({'schemaVersion': 1, 'dataStatus': 'LOGGED_OUT'});
      return;
    }

    if (authenticatedAccountId != savedAccountId) {
      _activeAccountId = authenticatedAccountId;
      _activeSessionSeq = savedSessionSeq + 1;
      _sequenceCounter = 0;
      _lastCommittedRevision = -1;
      await prefs.setString(_prefAccountIdKey, authenticatedAccountId);
      await prefs.setInt(_prefSessionSeqKey, _activeSessionSeq);
      await _writeSnapshotLocked({
        'schemaVersion': 1,
        'accountId': authenticatedAccountId,
        'sessionSeq': _activeSessionSeq,
        'dataStatus': 'LOADING',
      });
      return;
    }

    // Authenticated account matches saved account -> Validate stored snapshot strictly
    _activeAccountId = authenticatedAccountId;
    _activeSessionSeq = savedSessionSeq;

    bool restoredAsLoaded = false;
    bool restoredAsLoading = false;
    int restoredRevision = -1;

    final rawSnapshot = await HomeWidget.getWidgetData<String>(snapshotKey);
    if (rawSnapshot != null) {
      try {
        final parsed = jsonDecode(rawSnapshot) as Map<String, dynamic>;
        final schema = parsed['schemaVersion'] as int?;
        final accId = parsed['accountId'] as String?;
        final sSeq = parsed['sessionSeq'] as int?;
        final status = parsed['dataStatus'] as String?;
        final rev = parsed['dataRevision'];

        final identityMatches = schema == 1 &&
            accId == authenticatedAccountId &&
            sSeq == savedSessionSeq;

        if (identityMatches) {
          if (status == 'TODAY_LOADED' && rev is int && rev >= 1) {
            restoredAsLoaded = true;
            restoredRevision = rev;
          } else if (status == 'LOADING') {
            restoredAsLoading = true;
          }
        }
      } catch (_) {
        // Any parse failure falls through to fresh LOADING snapshot
      }
    }

    if (restoredAsLoaded) {
      _lastCommittedRevision = restoredRevision;
      _sequenceCounter = restoredRevision;
    } else if (restoredAsLoading) {
      _lastCommittedRevision = -1;
      _sequenceCounter = 0;
    } else {
      _activeSessionSeq = savedSessionSeq + 1;
      _sequenceCounter = 0;
      _lastCommittedRevision = -1;
      await prefs.setInt(_prefSessionSeqKey, _activeSessionSeq);
      await _writeSnapshotLocked({
        'schemaVersion': 1,
        'accountId': authenticatedAccountId,
        'sessionSeq': _activeSessionSeq,
        'dataStatus': 'LOADING',
      });
    }
  });

  static Future<void> onUserAuthenticated(String accountId) => _enqueue(() async {
    if (_activeAccountId == accountId) return;

    final prefs = await SharedPreferences.getInstance();
    final savedSessionSeq = prefs.getInt(_prefSessionSeqKey) ?? 0;

    _activeAccountId = accountId;
    _activeSessionSeq = savedSessionSeq + 1;
    _sequenceCounter = 0;
    _lastCommittedRevision = -1;
    _lastCommittedSignature = null;

    await prefs.setString(_prefAccountIdKey, accountId);
    await prefs.setInt(_prefSessionSeqKey, _activeSessionSeq);

    await _writeSnapshotLocked({
      'schemaVersion': 1,
      'accountId': accountId,
      'sessionSeq': _activeSessionSeq,
      'dataStatus': 'LOADING',
    });
  });

  static Future<void> onUserLoggedOut() => _enqueue(() async {
    final prefs = await SharedPreferences.getInstance();
    final savedSessionSeq = prefs.getInt(_prefSessionSeqKey) ?? 0;

    _activeAccountId = null;
    _activeSessionSeq = savedSessionSeq + 1;
    _sequenceCounter = 0;
    _lastCommittedRevision = -1;
    _lastCommittedSignature = null;

    await prefs.remove(_prefAccountIdKey);
    await prefs.setInt(_prefSessionSeqKey, _activeSessionSeq);

    await _writeSnapshotLocked({
      'schemaVersion': 1,
      'dataStatus': 'LOGGED_OUT',
    });
  });

  static WidgetSessionToken? captureSessionToken() {
    if (_activeAccountId == null) return null;
    _sequenceCounter++;
    return WidgetSessionToken(
      accountId: _activeAccountId!,
      sessionSeq: _activeSessionSeq,
      requestSeq: _sequenceCounter,
    );
  }

  static Future<void> commitTodaySummary({
    required WidgetSessionToken? token,
    required NutritionSummary summary,
  }) => _enqueue(() async {
    if (token == null) return;

    if (_activeAccountId == null || _activeAccountId != token.accountId) return;
    if (_activeSessionSeq != token.sessionSeq) return;
    if (token.requestSeq <= _lastCommittedRevision) return;

    final now = DateTime.now();
    final isToday = summary.date.year == now.year &&
        summary.date.month == now.month &&
        summary.date.day == now.day;
    if (!isToday) return;

    final dateStr =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

    final totalEntries = (summary.meals[NutritionMealType.breakfast]?.length ?? 0) +
        (summary.meals[NutritionMealType.lunch]?.length ?? 0) +
        (summary.meals[NutritionMealType.dinner]?.length ?? 0) +
        (summary.meals[NutritionMealType.snacks]?.length ?? 0);

    final payload = {
      'schemaVersion': 1,
      'accountId': token.accountId,
      'sessionSeq': token.sessionSeq,
      'dataRevision': token.requestSeq,
      'summaryDate': dateStr,
      'updatedAtEpochMs': now.millisecondsSinceEpoch,
      'dataStatus': 'TODAY_LOADED',
      'entriesCount': totalEntries,
      'caloriesConsumed': _safeRound(summary.totalCalories),
      'caloriesGoal': _safeRound(summary.goals.dailyCalories),
      'proteinConsumed': _safeRound(summary.totalProtein),
      'proteinGoal': _safeRound(summary.goals.dailyProtein),
      'carbsConsumed': _safeRound(summary.totalCarbs),
      'carbsGoal': _safeRound(summary.goals.dailyCarbs),
      'fiberConsumed': _safeRound(summary.totalFiber),
      'fiberGoal': _safeRound(summary.goals.dailyFiber),
      'fatConsumed': _safeRound(summary.totalFat),
      'fatGoal': _safeRound(summary.goals.dailyFat),
      'mealsLogged': {
        'breakfast': summary.meals[NutritionMealType.breakfast]?.isNotEmpty ?? false,
        'lunch': summary.meals[NutritionMealType.lunch]?.isNotEmpty ?? false,
        'dinner': summary.meals[NutritionMealType.dinner]?.isNotEmpty ?? false,
        'snacks': summary.meals[NutritionMealType.snacks]?.isNotEmpty ?? false,
      },
    };

    final signature = jsonEncode({
      'accountId': payload['accountId'],
      'summaryDate': dateStr,
      'entriesCount': totalEntries,
      'caloriesConsumed': payload['caloriesConsumed'],
      'caloriesGoal': payload['caloriesGoal'],
      'proteinConsumed': payload['proteinConsumed'],
      'proteinGoal': payload['proteinGoal'],
      'carbsConsumed': payload['carbsConsumed'],
      'carbsGoal': payload['carbsGoal'],
      'fiberConsumed': payload['fiberConsumed'],
      'fiberGoal': payload['fiberGoal'],
      'fatConsumed': payload['fatConsumed'],
      'fatGoal': payload['fatGoal'],
      'mealsLogged': payload['mealsLogged'],
    });
    if (_lastCommittedSignature == signature) return;

    await HomeWidget.saveWidgetData<String>(snapshotKey, jsonEncode(payload));
    _lastCommittedRevision = token.requestSeq;
    _lastCommittedSignature = signature;
    await _refreshNativeWidgets();
  });

  /// Direct helper to synchronize the active summary from anywhere in the app
  static Future<void> syncCurrentSummary(NutritionSummary summary) async {
    try {
      final uid = (await ApiService.userId)?.trim();
      final accountId = (uid != null && uid.isNotEmpty) ? uid : 'current_user';
      if (_activeAccountId != accountId) {
        await onUserAuthenticated(accountId);
      }
      final token = captureSessionToken();
      await commitTodaySummary(token: token, summary: summary);
    } catch (e) {
      debugPrint('[NutritionWidgetService] syncCurrentSummary error: $e');
    }
  }

  static Future<void> requestWidgetRefresh() => _enqueue(() async {
    await _refreshNativeWidgets();
  });

  static Future<void> _writeSnapshotLocked(Map<String, dynamic> snapshot) async {
    await HomeWidget.saveWidgetData<String>(snapshotKey, jsonEncode(snapshot));
    await _refreshNativeWidgets();
  }

  static Future<void> _refreshNativeWidgets() async {
    try {
      await HomeWidget.updateWidget(
        qualifiedAndroidName: androidWidgetProvider,
        iOSName: iosWidgetKind,
      );
    } catch (e) {
      debugPrint('[NutritionWidgetService] _refreshNativeWidgets error: $e');
    }
  }
}
