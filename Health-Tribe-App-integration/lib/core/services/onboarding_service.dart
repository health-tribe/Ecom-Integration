import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/models/tribe_match_model.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/engagement/engagement_hooks.dart';
import 'package:health_tribe_app/core/services/tribe_service.dart';
import 'package:health_tribe_app/features/auth/domain/onboarding_routing_snapshot.dart';

class OnboardingProgress {
  final int ver;
  final int answeredCount;
  final int totalCount;
  final List<String> optionalFields;
  final List<String> missingFields;
  final List<String> invalidFields;
  final List<String> remainingFields;
  final bool completed;
  final String? doneAt;

  const OnboardingProgress({
    this.ver = 2,
    this.answeredCount = 0,
    this.totalCount = 10,
    this.optionalFields = const ['hlth_data'],
    this.missingFields = const [],
    this.invalidFields = const [],
    this.remainingFields = const [],
    this.completed = false,
    this.doneAt,
  });

  factory OnboardingProgress.fromJson(Map<String, dynamic> json) {
    return OnboardingProgress(
      ver: json['ver'] as int? ?? 2,
      answeredCount: json['answered_count'] as int? ?? 0,
      totalCount: json['total_count'] as int? ?? 10,
      optionalFields: (json['optional_fields'] as List?)?.map((e) => e.toString()).toList() ?? const ['hlth_data'],
      missingFields: (json['missing_fields'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      invalidFields: (json['invalid_fields'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      remainingFields: (json['remaining_fields'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      completed: json['completed'] as bool? ?? false,
      doneAt: json['done_at'] as String?,
    );
  }
}

class OnboardingResult {
  final bool success;
  final Map<String, dynamic>? data;
  final OnboardingProgress? progress;
  final List<TribeMatch> tribeMatches;
  final String? error;
  final List<String> errorFields;

  const OnboardingResult({
    required this.success,
    this.data,
    this.progress,
    this.tribeMatches = const [],
    this.error,
    this.errorFields = const [],
  });
}

class OnboardingService {
  static const String _basePath = 'api/v1/me/onboarding';

  /// GET /api/v1/me/onboarding - Retrieve saved answers and progress
  static Future<OnboardingResult> getOnboarding() async {
    try {
      final res = await ApiService.authGet(_basePath);
      return _parseResponse(res);
    } catch (e) {
      debugPrint('[OnboardingService] getOnboarding error: $e');
      return OnboardingResult(success: false, error: e.toString());
    }
  }

  /// PATCH /api/v1/me/onboarding - Save selected fields progressively
  static Future<OnboardingResult> patchStep(Map<String, dynamic> body) async {
    try {
      final res = await ApiService.authPatch(_basePath, body: body);
      final parsed = _parseResponse(res);
      if (parsed.success) {
        await OnboardingSnapshotStore.instance.clearForAccount(
          await ApiService.userId,
        );
        unawaited(
          EngagementHooks.onOnboardingProgress(
            completed: parsed.progress?.completed ?? false,
          ),
        );
      }
      return parsed;
    } catch (e) {
      debugPrint('[OnboardingService] patchStep error: $e');
      return OnboardingResult(success: false, error: e.toString());
    }
  }

  /// POST /api/v1/me/onboarding/complete - Bodyless completion request
  static Future<OnboardingResult> complete() async {
    try {
      final res = await ApiService.authPost('$_basePath/complete');
      final parsed = _parseResponse(res);
      if (parsed.success) {
        await OnboardingSnapshotStore.instance.clearForAccount(
          await ApiService.userId,
        );
        unawaited(EngagementHooks.onOnboardingProgress(completed: true));
      }
      return parsed;
    } catch (e) {
      debugPrint('[OnboardingService] complete error: $e');
      return OnboardingResult(success: false, error: e.toString());
    }
  }

  static Future<List<TribeMatch>>? _inFlightTribeMatches;

  /// GET /api/v1/me/tribe-matches - Retrieve saved calculated tribe matches for resume/recovery
  static Future<List<TribeMatch>> getTribeMatches() {
    final existing = _inFlightTribeMatches;
    if (existing != null) {
      return existing;
    }
    final future = _fetchTribeMatches().whenComplete(() {
      _inFlightTribeMatches = null;
    });
    _inFlightTribeMatches = future;
    return future;
  }

  static Future<List<TribeMatch>> _fetchTribeMatches() async {
    try {
      final res = await ApiService.authGet('api/v1/me/tribe-matches');
      if (res.statusCode == 404) {
        debugPrint('[OnboardingService] getTribeMatches 404; returning empty list');
        return const [];
      }
      if (res.success && res.data is Map<String, dynamic>) {
        final map = res.data as Map<String, dynamic>;
        final rawList = map['tribe_matches'] ?? map['data'];
        if (rawList is List) {
          return rawList
              .whereType<Map<String, dynamic>>()
              .map(TribeMatch.fromJson)
              .toList();
        }
      } else if (res.success && res.data is List) {
        return (res.data as List)
            .whereType<Map<String, dynamic>>()
            .map(TribeMatch.fromJson)
            .toList();
      }
      return const [];
    } catch (e) {
      debugPrint('[OnboardingService] getTribeMatches error: $e');
      return const [];
    }
  }

  /// Hardcoded fallback IDs for the 5 official Health Tribe archetypes.
  static const _fallbackOfficialIds = {
    'f658835d-8bd7-42f1-9955-5cde6014d91b', // Metabolic Rebuilder
    '3e4ab65c-7086-43f3-ba68-4bacde9d2170', // Super Movers
    '64a6423b-8db2-40e4-a1d7-864f9fd5df73', // Yoga Harmonizer
    '06695c3c-7664-4b94-a706-59a8fcb50c07', // Recomp Rebel
    'be8bfd10-2ce5-4fb6-ba19-bdac427a340d', // Mystic Hybrids
  };

  /// Determines whether the user is already joined to one of the 5 official Health Tribes.
  /// Uses [preloadedMatches] when available, otherwise fetches matches concurrently with joined tribes.
  /// Throws when network/backend calls fail so the caller distinguishes network failure from non-membership.
  static Future<String?> checkOfficialTribeMembership({
    List<TribeMatch>? preloadedMatches,
  }) async {
    final List<TribeMatch> matches;
    final List<dynamic> joinedTribes;

    if (preloadedMatches != null && preloadedMatches.isNotEmpty) {
      matches = preloadedMatches;
      joinedTribes = await TribeService.getMyTribes(type: MyTribesFilter.joined);
    } else {
      final matchesFuture = getTribeMatches();
      final joinedFuture = TribeService.getMyTribes(type: MyTribesFilter.joined);
      matches = await matchesFuture;
      joinedTribes = await joinedFuture;
    }

    final officialIds = matches.isNotEmpty
        ? matches.map((m) => m.tribeId).toSet()
        : _fallbackOfficialIds;

    for (final t in joinedTribes) {
      if (officialIds.contains(t.id)) {
        return t.id as String?;
      }
    }

    return null;
  }

  static OnboardingResult _parseResponse(ApiResponse res) {
    if (res.data is Map<String, dynamic>) {
      final map = res.data as Map<String, dynamic>;
      final isSuccess = res.success && (map['success'] == true || res.statusCode == 200);

      OnboardingProgress? progress;
      if (map['progress'] is Map<String, dynamic>) {
        progress = OnboardingProgress.fromJson(map['progress'] as Map<String, dynamic>);
      }

      final data = map['data'] is Map<String, dynamic> ? map['data'] as Map<String, dynamic> : null;

      List<TribeMatch> tribeMatches = [];
      if (map['tribe_matches'] is List) {
        tribeMatches = (map['tribe_matches'] as List)
            .whereType<Map<String, dynamic>>()
            .map(TribeMatch.fromJson)
            .toList();
      }

      List<String> errorFields = [];
      String? errorMessage = res.error;
      if (map['error'] is Map<String, dynamic>) {
        final errMap = map['error'] as Map<String, dynamic>;
        if (errMap['message'] is String) errorMessage = errMap['message'] as String;
        if (errMap['fields'] is List) {
          errorFields = (errMap['fields'] as List).map((e) => e.toString()).toList();
        }
      }

      return OnboardingResult(
        success: isSuccess,
        data: data,
        progress: progress,
        tribeMatches: tribeMatches,
        error: isSuccess ? null : (errorMessage ?? 'Onboarding operation failed.'),
        errorFields: errorFields,
      );
    }

    return OnboardingResult(
      success: res.success,
      error: res.error ?? 'Unexpected response format.',
    );
  }

  // ==========================================
  // CODE MAPPERS & UTILITIES
  // ==========================================

  // Step 5: Fitness Goal
  static const Map<String, String> _goalCodeToUi = {
    'weight_loss': 'Weight Loss',
    'muscle_gain': 'Muscle Gain',
    'maintenance': 'Maintain Weight',
    'endurance': 'Endurance',
    'weight_gain': 'Weight Gain',
    'improve_nutrition': 'Improve Nutrition',
  };

  static const Map<String, String> _goalUiToCode = {
    'Weight Loss': 'weight_loss',
    'Muscle Gain': 'muscle_gain',
    'Maintain Weight': 'maintenance',
    'Endurance': 'endurance',
    'Improve Nutrition': 'improve_nutrition',
    'Weight Gain': 'weight_gain',
  };

  static String encodeFitnessGoal(String uiTitle, String customText) {
    if (uiTitle == 'Other') {
      final trimmed = customText.trim();
      return 'other:$trimmed';
    }
    return _goalUiToCode[uiTitle] ?? 'maintenance';
  }

  static (String uiTitle, String? customText) decodeFitnessGoal(String code) {
    if (code.startsWith('other:')) {
      return ('Other', code.substring(6));
    }
    return (_goalCodeToUi[code] ?? code, null);
  }

  // Step 6: Objectives
  static const Map<String, String> _objectiveCodeToUi = {
    'inspiration': 'Get Inspired',
    'community': 'Connect with Like-Minded People',
    'motivation': 'Get Motivation',
    'share_updates': 'Share Updates',
  };

  static const Map<String, String> _objectiveUiToCode = {
    'Get Inspired': 'inspiration',
    'Connect with Like-Minded People': 'community',
    'Get Motivation': 'motivation',
    'Share Updates': 'share_updates',
  };

  static List<String> encodeObjectives(List<String> uiList, String customText) {
    final codes = <String>[];
    for (final item in uiList) {
      if (item == 'Other') {
        final trimmed = customText.trim();
        if (trimmed.isNotEmpty) codes.add('other:$trimmed');
      } else {
        final code = _objectiveUiToCode[item];
        if (code != null) codes.add(code);
      }
    }
    return codes;
  }

  static (List<String> uiList, String? customText) decodeObjectives(List<dynamic> codes) {
    final uiList = <String>[];
    String? customText;
    for (final c in codes) {
      final str = c.toString();
      if (str.startsWith('other:')) {
        uiList.add('Other');
        customText = str.substring(6);
      } else if (_objectiveCodeToUi.containsKey(str)) {
        uiList.add(_objectiveCodeToUi[str]!);
      }
    }
    return (uiList, customText);
  }

  // Step 7: Health Issues
  static const Map<String, String> _healthIssueCodeToUi = {
    'diabetes': 'Diabetes',
    'high_blood_pressure': 'High Blood Pressure',
    'fatty_liver': 'Fatty Liver',
    'high_cholesterol': 'High Cholesterol',
    'heart_condition': 'Heart-Related Condition',
    'none_reported': 'No Issues',
  };

  static const Map<String, String> _healthIssueUiToCode = {
    'Diabetes': 'diabetes',
    'High Blood Pressure': 'high_blood_pressure',
    'Fatty Liver': 'fatty_liver',
    'High Cholesterol': 'high_cholesterol',
    'Heart-Related Condition': 'heart_condition',
    'No Issues': 'none_reported',
  };

  static List<String> encodeHealthIssues(List<String> uiList, String customText) {
    final codes = <String>[];
    for (final item in uiList) {
      if (item == 'Other') {
        final trimmed = customText.trim();
        if (trimmed.isNotEmpty) codes.add('other:$trimmed');
      } else if (item == 'No Issues') {
        return ['none_reported'];
      } else {
        final code = _healthIssueUiToCode[item];
        if (code != null) codes.add(code);
      }
    }
    return codes;
  }

  static (List<String> uiList, String? customText) decodeHealthIssues(List<dynamic> codes) {
    final uiList = <String>[];
    String? customText;
    for (final c in codes) {
      final str = c.toString();
      if (str.startsWith('other:')) {
        uiList.add('Other');
        customText = str.substring(6);
      } else if (_healthIssueCodeToUi.containsKey(str)) {
        uiList.add(_healthIssueCodeToUi[str]!);
      }
    }
    return (uiList, customText);
  }

  // Step 8: Workout Frequency
  static const Map<String, String> _freqCodeToUi = {
    '0_days': '0 days',
    '1_2_days': '1–2 days',
    '3_4_days': '3–4 days',
    '5_plus_days': '5+ days',
  };

  static const Map<String, String> _freqUiToCode = {
    '0 days': '0_days',
    '1–2 days': '1_2_days',
    '1 - 2 days': '1_2_days',
    '3–4 days': '3_4_days',
    '3 - 4 days': '3_4_days',
    '5+ days': '5_plus_days',
    '5–6 days': '5_plus_days',
    '7 days': '5_plus_days',
  };

  static String encodeWorkoutFrequency(String uiFreq) {
    return _freqUiToCode[uiFreq] ?? '0_days';
  }

  static String decodeWorkoutFrequency(String code) {
    return _freqCodeToUi[code] ?? '0 days';
  }

  // Step 9: Workout Style / Preferences
  static const Map<String, String> _workoutPrefCodeToUi = {
    'running': 'Running',
    'walking': 'Walking',
    'strength_training': 'Weight Lifting',
    'yoga': 'Yoga',
  };

  static const Map<String, String> _workoutPrefUiToCode = {
    'Running': 'running',
    'Walking': 'walking',
    'Weight Lifting': 'strength_training',
    'Yoga': 'yoga',
  };

  static List<String> encodeWorkoutPrefs(List<String> uiList, String customText) {
    final codes = <String>[];
    for (final item in uiList) {
      if (item == 'Other') {
        final trimmed = customText.trim();
        if (trimmed.isNotEmpty) codes.add('other:$trimmed');
      } else {
        final code = _workoutPrefUiToCode[item];
        if (code != null) codes.add(code);
      }
    }
    return codes;
  }

  static (List<String> uiList, String? customText) decodeWorkoutPrefs(List<dynamic> codes) {
    final uiList = <String>[];
    String? customText;
    for (final c in codes) {
      final str = c.toString();
      if (str.startsWith('other:')) {
        uiList.add('Other');
        customText = str.substring(6);
      } else if (_workoutPrefCodeToUi.containsKey(str)) {
        uiList.add(_workoutPrefCodeToUi[str]!);
      }
    }
    return (uiList, customText);
  }

  // Step 10: Food Preference
  static const Map<String, String> _foodCodeToUi = {
    'vegetarian': 'Pure Vegetarian',
    'vegetarian_with_eggs': 'Eggetarian (With Eggs)',
    'meat_poultry': 'Non-Vegetarian (Meat & Poultry)',
    'vegan': 'Vegan',
  };

  static const Map<String, String> _foodUiToCode = {
    'Pure Vegetarian': 'vegetarian',
    'Eggetarian (With Eggs)': 'vegetarian_with_eggs',
    'Non-Vegetarian (Meat & Poultry)': 'meat_poultry',
    'Vegan': 'vegan',
  };

  static String encodeFoodPreference(String uiFood) {
    return _foodUiToCode[uiFood] ?? 'vegetarian';
  }

  static String decodeFoodPreference(String code) {
    return _foodCodeToUi[code] ?? 'Pure Vegetarian';
  }
}
