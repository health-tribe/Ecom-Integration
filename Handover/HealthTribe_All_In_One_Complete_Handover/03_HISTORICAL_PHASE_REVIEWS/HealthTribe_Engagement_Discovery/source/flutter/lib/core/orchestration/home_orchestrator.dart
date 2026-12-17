import 'package:flutter/foundation.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/models/reminder_preferences.dart';
import 'package:health_tribe_app/core/services/health_provider.dart';
import 'package:health_tribe_app/core/services/nutrition_service.dart';
import 'package:health_tribe_app/core/services/reminder_preferences_service.dart';
import 'package:health_tribe_app/core/services/nutrition_widget_service.dart';

typedef ReminderPreferencesLoader = Future<ReminderPreferences> Function();
typedef NutritionSummaryLoader =
    Future<NutritionSummary> Function(DateTime date);

class HomeOrchestrator extends ChangeNotifier {
  HomeOrchestrator({
    ReminderPreferencesLoader? reminderPreferencesLoader,
    NutritionSummaryLoader? nutritionSummaryLoader,
  }) : _reminderPreferencesLoader =
           reminderPreferencesLoader ??
           ReminderPreferencesService.getPreferences,
       _nutritionSummaryLoader =
           nutritionSummaryLoader ?? NutritionService.getSummary;

  final ReminderPreferencesLoader _reminderPreferencesLoader;
  final NutritionSummaryLoader _nutritionSummaryLoader;

  ReminderPreferences? _reminderPreferences;
  NutritionSummary? _nutritionSummary;
  bool _isLoading = false;

  ReminderPreferences? get reminderPreferences => _reminderPreferences;
  NutritionSummary? get nutritionSummary => _nutritionSummary;
  bool get isLoading => _isLoading;

  Future<void> loadHomeSections({
    required bool isLoggedIn,
    required HealthProvider healthProvider,
    bool forceHealthReload = false,
  }) async {
    if (!isLoggedIn) {
      _reminderPreferences = null;
      _nutritionSummary = null;
      _isLoading = false;
      notifyListeners();
      return;
    }

    // Only show loading spinner if we have no cached data (first load)
    final hasCachedData = _nutritionSummary != null;
    if (!hasCachedData) {
      _isLoading = true;
      notifyListeners();
    }

    final shouldLoadHealth =
        forceHealthReload || _shouldReloadHealthData(healthProvider);

    final reminderFuture = _loadReminderPreferencesSafely();
    final nutritionFuture = _loadNutritionSummarySafely(DateTime.now());
    final healthFuture = shouldLoadHealth
        ? healthProvider.loadHealthData(forceReload: forceHealthReload)
        : Future<void>.value();

    final results = await Future.wait<Object?>([
      reminderFuture,
      nutritionFuture,
      healthFuture.then((_) => null),
    ]);

    _reminderPreferences = results[0] as ReminderPreferences?;
    _nutritionSummary = results[1] as NutritionSummary?;
    _isLoading = false;
    notifyListeners();

    if (_nutritionSummary != null) {
      NutritionWidgetService.syncCurrentSummary(_nutritionSummary!);
    }
  }

  bool _shouldReloadHealthData(HealthProvider healthProvider) {
    return !healthProvider.isLoading &&
        healthProvider.vitals.isEmpty &&
        healthProvider.insights.isEmpty &&
        healthProvider.documents.isEmpty;
  }

  Future<ReminderPreferences?> _loadReminderPreferencesSafely() async {
    try {
      return await _reminderPreferencesLoader();
    } catch (_) {
      return null;
    }
  }

  Future<NutritionSummary?> _loadNutritionSummarySafely(DateTime date) async {
    try {
      return await _nutritionSummaryLoader(date);
    } catch (_) {
      return null;
    }
  }
}
