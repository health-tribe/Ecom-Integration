import 'dart:async';
import 'challenge_reminder_service.dart';
import 'engagement/engagement_coordinator.dart';
import 'meal_reminder_service.dart';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/reminder_preferences.dart';
import 'api_service.dart';

class ReminderPreferencesService {
  const ReminderPreferencesService._();

  static const String _storageKey = 'ht_reminder_preferences';
  static const String _primaryPath = 'api/users-v2/reminder-preferences';

  // Backend does not currently have a dedicated /reminder-preferences route
  // and treats it as a :user_id UUID, returning 422. Keep false until backend deploys the route.
  static const bool _syncWithBackend = false;

  static ReminderPreferences? _cachedPreferences;

  static Future<ReminderPreferences> getPreferences() async {
    if (_cachedPreferences != null) {
      return _cachedPreferences!;
    }

    ReminderPreferences localPrefs = ReminderPreferences.defaults();
    try {
      final uid = await ApiService.userId;
      final key = (uid != null && uid.isNotEmpty) ? '${_storageKey}_$uid' : _storageKey;
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = prefs.getString(key) ?? prefs.getString(_storageKey);
      if (jsonStr != null && jsonStr.isNotEmpty) {
        final Map<String, dynamic> decoded =
            jsonDecode(jsonStr) as Map<String, dynamic>;
        localPrefs = ReminderPreferences.fromJson(decoded);
        _cachedPreferences = localPrefs;
      }
    } catch (e) {
      debugPrint('[ReminderPreferencesService] Error loading local prefs: $e');
    }

    if (_syncWithBackend) {
      try {
        final response = await ApiService.authGet(_primaryPath);
        if (response.success && response.data != null) {
          final parsed = _parsePreferences(response.data);
          _cachedPreferences = parsed;
          await _saveLocally(parsed);
          return parsed;
        }
      } catch (_) {}
    }

    _cachedPreferences = localPrefs;
    return localPrefs;
  }

  static Future<ReminderPreferences> updatePreferences(
    ReminderPreferences preferences,
  ) async {
    _cachedPreferences = preferences;
    await _saveLocally(preferences);
    unawaited(MealReminderService.instance.replenishRollingWindow());
    unawaited(ChallengeReminderService.instance.resyncWithLatestTargets());
    unawaited(EngagementCoordinator.instance.syncPreferences(preferences));

    if (_syncWithBackend) {
      try {
        final response = await ApiService.authPut(
          _primaryPath,
          body: preferences.toJson(),
        );
        if (response.success && response.data != null) {
          final parsed =
              _parsePreferences(response.data, fallback: preferences);
          _cachedPreferences = parsed;
          await _saveLocally(parsed);
          return parsed;
        }
      } catch (_) {}
    }

    return preferences;

  }

  static Future<void> _saveLocally(ReminderPreferences preferences) async {
    try {
      final uid = await ApiService.userId;
      final key = (uid != null && uid.isNotEmpty) ? '${_storageKey}_$uid' : _storageKey;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, jsonEncode(preferences.toJson()));
    } catch (e) {
      debugPrint('[ReminderPreferencesService] Error saving local prefs: $e');
    }
  }

  static ReminderPreferences _parsePreferences(
    dynamic data, {
    ReminderPreferences? fallback,
  }) {
    if (data is Map<String, dynamic>) {
      return ReminderPreferences.fromJson(data);
    }
    if (data is Map) {
      return ReminderPreferences.fromJson(
        Map<String, dynamic>.from(data),
      );
    }
    return fallback ?? ReminderPreferences.defaults();
  }
}

