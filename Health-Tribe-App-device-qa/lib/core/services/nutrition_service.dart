import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:path/path.dart' as path;
import 'package:google_mlkit_image_labeling/google_mlkit_image_labeling.dart';

import 'package:health_tribe_app/core/database/sync_queue_store.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/models/user_profile_extended_model.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/engagement/engagement_hooks.dart';
import 'package:health_tribe_app/core/database/nutrition_local_store.dart';
import 'package:health_tribe_app/core/services/nutrition_widget_service.dart';
import 'package:health_tribe_app/core/services/onboarding_service.dart';
import 'package:health_tribe_app/core/services/perf_logger.dart';
import 'package:health_tribe_app/core/services/image_compression_service.dart';
import 'package:health_tribe_app/core/services/user_alias_service.dart';
import 'package:health_tribe_app/core/utils/calorie_plan_calculator.dart';
import 'package:health_tribe_app/features/challenges/services/official_challenges_service.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';

class NutritionInferenceMetadata {
  final String? sessionId;
  final String? inferenceId;
  final String? eventId;
  final String? parentInferenceId;
  final String? originalInferenceId;
  final int rerunNumber;
  final String? imageUrl;

  const NutritionInferenceMetadata({
    this.sessionId,
    this.inferenceId,
    this.eventId,
    this.parentInferenceId,
    this.originalInferenceId,
    this.rerunNumber = 0,
    this.imageUrl,
  });

  factory NutritionInferenceMetadata.fromJson(Map<String, dynamic> json) {
    return NutritionInferenceMetadata(
      sessionId: json['session_id']?.toString(),
      inferenceId: json['inference_id']?.toString(),
      eventId: json['event_id']?.toString(),
      parentInferenceId: json['parent_inference_id']?.toString(),
      originalInferenceId: json['original_inference_id']?.toString(),
      rerunNumber: (json['rerun_number'] as num?)?.toInt() ?? 0,
      imageUrl: json['image_url']?.toString(),
    );
  }
}

class NutritionCorrectionResult {
  final NutritionScanResult result;
  final NutritionInferenceMetadata metadata;

  const NutritionCorrectionResult({
    required this.result,
    required this.metadata,
  });
}

class NutritionService {
  static const String _basePath = 'api/nutrition';

  /// Injectable hook set by [officialChallengesProvider] so diary syncs
  /// refresh reactive challenge state without tight coupling.
  static Future<void> Function({
    String? expectedAccountId,
    int? expectedDioEpoch,
  })? officialProgressRefreshHook;

  static int? _currentDioEpoch() {
    try {
      return DioClient.instance.sessionEpoch;
    } catch (_) {
      return null;
    }
  }

  static String? _currentDioAccountId() {
    try {
      return DioClient.instance.activeAccountId;
    } catch (_) {
      return null;
    }
  }

  static bool _isSameDioSession(String? accountId, int? epoch) {
    if (epoch != null && _currentDioEpoch() != epoch) return false;
    if (accountId != null && _currentDioAccountId() != accountId) return false;
    return true;
  }

  static void _triggerOfficialProgressRefresh({
    String? expectedAccountId,
    int? expectedDioEpoch,
  }) {
    if (!_isSameDioSession(expectedAccountId, expectedDioEpoch)) return;
    final hook = officialProgressRefreshHook;
    if (hook != null) {
      unawaited(
        hook(
          expectedAccountId: expectedAccountId,
          expectedDioEpoch: expectedDioEpoch,
        ),
      );
    } else {
      unawaited(OfficialChallengesService.instance.refreshActiveProgresses());
    }
  }

  static NutritionInferenceMetadata? lastInferenceMetadata;

  /// Broadcasts the latest known daily nutrition goals across screens.
  static final ValueNotifier<NutritionGoals?> goalsNotifier =
      ValueNotifier<NutritionGoals?>(null);

  /// Increments whenever nutrition goals are explicitly updated or reset so
  /// listeners (Home, Klik Insight, Nutrition Diary) refresh reactively.
  static final ValueNotifier<int> goalsRevision = ValueNotifier<int>(0);

  /// Increments whenever grouped meals or diary entries change on server/cache.
  static final ValueNotifier<int> diaryRevision = ValueNotifier<int>(0);

  /// Increments whenever pending grouped meal sync queue state changes.
  static final ValueNotifier<int> pendingMealsRevision = ValueNotifier<int>(0);

  @visibleForTesting
  static Future<ApiResponse> Function(String endpoint, {Map<String, String>? params})?
      testAuthGet;
  @visibleForTesting
  static Future<ApiResponse> Function(String endpoint, {dynamic body})?
      testAuthPost;
  @visibleForTesting
  static Future<ApiResponse> Function(String endpoint, {dynamic body})?
      testAuthPut;
  @visibleForTesting
  static Future<ApiResponse> Function(String endpoint)? testAuthDelete;
  @visibleForTesting
  static Future<ApiResponse> Function({
    required String endpoint,
    required String fileField,
    required File file,
    String method,
  })? testMultipart;
  @visibleForTesting
  static Future<String?> Function()? testUserId;
  @visibleForTesting
  static bool skipLocalDbInTests = false;

  static Future<ApiResponse> _authGet(String endpoint, {Map<String, String>? params}) =>
      testAuthGet != null
          ? testAuthGet!(endpoint, params: params)
          : ApiService.authGet(endpoint, params: params);

  static Future<ApiResponse> _authPost(String endpoint, {dynamic body}) =>
      testAuthPost != null
          ? testAuthPost!(endpoint, body: body)
          : ApiService.authPost(endpoint, body: body);

  static Future<ApiResponse> _authPut(String endpoint, {dynamic body}) =>
      testAuthPut != null
          ? testAuthPut!(endpoint, body: body)
          : ApiService.authPut(endpoint, body: body);

  static Future<ApiResponse> _authDelete(String endpoint) =>
      testAuthDelete != null
          ? testAuthDelete!(endpoint)
          : ApiService.authDelete(endpoint);

  static Future<String?> _activeUserId() =>
      testUserId != null ? testUserId!() : ApiService.userId;

  static bool _backfillAttemptedInSession = false;

  static void _publishGoalsUpdate(NutritionGoals goals) {
    goalsNotifier.value = goals;
    goalsRevision.value++;
  }

  /// Clears in-memory goal caches & one-shot flags on logout/account switch.
  static void resetSessionState() {
    _backfillAttemptedInSession = false;
    goalsNotifier.value = null;
    goalsRevision.value++;
    diaryRevision.value++;
    pendingMealsRevision.value++;
  }

  static Future<Map<NutritionMealType, List<NutritionDiaryEntry>>> getDiary(
    DateTime date,
  ) async {
    // 1. Try local cache first for instant data
    final localDiary = await _getLocalDiary(date);
    final hasLocalData = localDiary.values.any((entries) => entries.isNotEmpty);

    // 2. Try network refresh
    try {
      final response = await ApiService.authGet(
        '$_basePath/diary',
        params: {'date': _formatDate(date)},
      );

      if (!response.success) {
        if (hasLocalData) return localDiary;
        if (_canFallbackToLocal(response)) return localDiary;
        throw response.error ?? 'Failed to load nutrition diary';
      }

      final payload = _extractMap(response.data) ?? const <String, dynamic>{};
      final meals = emptyNutritionMealMap();
      final parsedDate =
          DateTime.tryParse(payload['date']?.toString() ?? _formatDate(date)) ??
          date;

      final rawMeals = payload['meals'];
      if (rawMeals is Map) {
        final localLookup = <String, NutritionDiaryEntry>{};
        for (final list in localDiary.values) {
          for (final entry in list) {
            if (entry.id.isNotEmpty) {
              localLookup[entry.id] = entry;
            }
          }
        }

        for (final meal in NutritionMealType.values) {
          final rawEntries = rawMeals[meal.apiValue];
          final entries = <NutritionDiaryEntry>[];
          if (rawEntries is List) {
            for (final item in rawEntries.whereType<Map>()) {
              final parsed = NutritionDiaryEntry.fromJson(
                Map<String, dynamic>.from(item),
                mealType: meal,
                date: parsedDate,
              );
              final localMatch = localLookup[parsed.id];
              if ((parsed.item.servingDescription == null ||
                      parsed.item.servingDescription!.trim().isEmpty) &&
                  localMatch?.item.servingDescription != null &&
                  localMatch!.item.servingDescription!.trim().isNotEmpty) {
                entries.add(
                  NutritionDiaryEntry(
                    id: parsed.id,
                    mealType: parsed.mealType,
                    date: parsed.date,
                    item: parsed.item.copyWith(
                      servingDescription: localMatch.item.servingDescription,
                    ),
                    source: parsed.source,
                    imageUrl: parsed.imageUrl,
                  ),
                );
              } else {
                entries.add(parsed);
              }
            }
          }
          meals[meal] = entries;
        }
      }

      await NutritionLocalStore.saveDiary(parsedDate, meals);
      return meals;
    } catch (e) {
      // 3. Graceful fallback to local data on any network error
      if (hasLocalData) return localDiary;
      rethrow;
    }
  }

  static Future<NutritionSummary> getSummary(DateTime date) async {
    // 1. Try to build local summary first for instant data
    NutritionSummary? localSummary;
    try {
      localSummary = await _buildLocalSummary(date);
    } catch (_) {
      // Local summary not available, will rely on network
    }

    // 2. Try network refresh
    try {
      final response = await ApiService.authGet(
        '$_basePath/summary',
        params: {'date': _formatDate(date)},
      );

      if (!response.success) {
        if (localSummary != null) return localSummary;
        if (_isTransientMealError(response)) {
          return await _buildLocalSummary(date);
        }
        throw response.error ?? 'Failed to load nutrition summary';
      }

      final payload = _extractMap(response.data);
      if (payload == null) {
        if (localSummary != null) return localSummary;
        throw 'Nutrition summary response is invalid';
      }

      final summary = NutritionSummary.fromJson(payload);
      await NutritionLocalStore.saveDiary(summary.date, summary.meals);
      if (summary.goals.hasAnyTarget) {
        await NutritionLocalStore.saveGoals(summary.goals);
        goalsNotifier.value = summary.goals;
        unawaited(NutritionWidgetService.syncCurrentSummary(summary));
        return summary;
      }

      NutritionGoals fallbackGoals = const NutritionGoals.empty();
      try {
        fallbackGoals = await NutritionLocalStore.getGoals();
      } catch (_) {}
      final resolvedSummary = fallbackGoals.hasAnyTarget
          ? summary.copyWith(goals: fallbackGoals)
          : summary;
      unawaited(NutritionWidgetService.syncCurrentSummary(resolvedSummary));
      return resolvedSummary;
    } catch (e) {
      // 3. Graceful fallback to local summary
      if (localSummary != null) {
        unawaited(NutritionWidgetService.syncCurrentSummary(localSummary));
        return localSummary;
      }
      rethrow;
    }
  }

  static Future<NutritionGoals> getGoals() async {
    // 1. Try local cache first
    NutritionGoals? localGoals;
    try {
      localGoals = await NutritionLocalStore.getGoals();
    } catch (_) {}

    // 2. Try network
    try {
      final response = await ApiService.authGet('$_basePath/goals');
      if (!response.success) {
        if (response.statusCode == 404) {
          return const NutritionGoals.empty();
        }
        if (localGoals != null && localGoals.hasAnyTarget) {
          goalsNotifier.value = localGoals;
          return localGoals;
        }
        if (_isTransientMealError(response)) {
          return localGoals ?? const NutritionGoals.empty();
        }
        throw response.error ?? 'Failed to load nutrition goals';
      }

      final payload = _extractMap(response.data);
      if (payload == null || payload.isEmpty) {
        return const NutritionGoals.empty();
      }

      final goals = NutritionGoals.fromJson(payload);
      await NutritionLocalStore.saveGoals(goals);
      if (goals.hasAnyTarget) {
        goalsNotifier.value = goals;
      }
      return goals;
    } catch (e) {
      // 3. Graceful fallback
      if (localGoals != null && localGoals.hasAnyTarget) {
        goalsNotifier.value = localGoals;
        return localGoals;
      }
      rethrow;
    }
  }

  /// Silently computes and persists daily nutrition goals once per session from
  /// onboarding answers or extended profile when `/api/nutrition/goals` is empty.
  static Future<NutritionGoals?> ensureGoalsSeededFromProfile({
    Future<NutritionGoals> Function()? goalsLoader,
    Future<OnboardingResult> Function()? onboardingLoader,
    Future<UserProfileExtended> Function()? profileLoader,
    Future<NutritionGoals> Function(NutritionGoals goals)? goalsSaver,
  }) async {
    try {
      final cached = await NutritionLocalStore.getGoals();
      if (cached.hasAnyTarget) {
        goalsNotifier.value = cached;
        return cached;
      }
    } catch (_) {}

    try {
      final existing = await (goalsLoader ?? getGoals)();
      if (existing.hasAnyTarget) {
        return existing;
      }
    } catch (_) {}

    if (_backfillAttemptedInSession) {
      return null;
    }
    _backfillAttemptedInSession = true;

    Map<String, dynamic>? onboardingData;
    UserProfileExtended? profile;

    try {
      final onboardingRes =
          await (onboardingLoader ?? OnboardingService.getOnboarding)();
      if (onboardingRes.success) {
        onboardingData = onboardingRes.data;
      }
    } catch (_) {}

    try {
      profile = await (profileLoader ?? UserAliasService.getProfile)();
    } catch (_) {}

    final plan = CaloriePlanCalculator.tryCalculateFromSources(
      onboardingData: onboardingData,
      profile: profile,
    );
    if (plan == null) {
      return null;
    }

    final seededGoals = plan.toNutritionGoals();
    try {
      return await (goalsSaver ?? updateGoals)(seededGoals);
    } catch (_) {
      await NutritionLocalStore.saveGoals(seededGoals);
      _publishGoalsUpdate(seededGoals);
      return seededGoals;
    }
  }

  static Future<Map<String, double>> getAllCachedDailyCalories() {
    return NutritionLocalStore.getAllCachedDailyCalories();
  }

  static Future<NutritionGoals> updateGoals(NutritionGoals goals) async {
    final response = await ApiService.authPut(
      '$_basePath/goals',
      body: goals.toApiJson(),
    );

    if (!response.success) {
      if (_isTransientMealError(response)) {
        await NutritionLocalStore.saveGoals(goals);
        await SyncQueueStore.enqueue(
          entityType: 'nutrition_goals',
          action: 'update',
          payload: goals.toApiJson(),
        );
        _publishGoalsUpdate(goals);
        return goals;
      }
      throw response.error ?? 'Failed to save nutrition goals';
    }

    final payload = _extractMap(response.data);
    if (payload == null || payload.isEmpty) {
      await NutritionLocalStore.saveGoals(goals);
      _publishGoalsUpdate(goals);
      return goals;
    }

    final updatedGoals = NutritionGoals.fromJson(payload);
    final resolved = updatedGoals.hasAnyTarget ? updatedGoals : goals;
    await NutritionLocalStore.saveGoals(resolved);
    _publishGoalsUpdate(resolved);
    return resolved;
  }

  static Future<Map<NutritionMealType, List<NutritionDiaryEntry>>>
  getCachedDiary(DateTime date) {
    return NutritionLocalStore.getDiary(date);
  }

  static Future<NutritionSummary> getCachedSummary(DateTime date) {
    return _buildLocalSummary(date);
  }

  static Future<NutritionGoals> getCachedGoals() {
    return NutritionLocalStore.getGoals();
  }

  static Future<List<NutritionFoodItem>> searchFood(
    String query, {
    bool allowCache = true,
  }) async {
    final normalizedQuery = query.trim();
    if (normalizedQuery.isEmpty) return const <NutritionFoodItem>[];

    if (allowCache) {
      final cached = await NutritionLocalStore.getCachedSearchResults(
        normalizedQuery,
      );
      if (cached != null && cached.isNotEmpty) {
        return cached;
      }
    }

    final response = await ApiService.authGet(
      '$_basePath/food-search',
      params: {'q': normalizedQuery},
    );

    if (!response.success) {
      if (_isTransientMealError(response)) {
        final cached = await NutritionLocalStore.getCachedSearchResults(
          normalizedQuery,
        );
        return cached ?? const <NutritionFoodItem>[];
      }
      throw response.error ?? 'Failed to search foods';
    }

    final payload = _extractMap(response.data) ?? const <String, dynamic>{};
    final rawResults = payload['results'];
    if (rawResults is! List) return const <NutritionFoodItem>[];

    final results = rawResults
        .whereType<Map>()
        .map(
          (item) => NutritionFoodItem.fromJson(Map<String, dynamic>.from(item)),
        )
        .toList();

    if (results.isNotEmpty) {
      unawaited(
        NutritionLocalStore.cacheSearchResults(normalizedQuery, results),
      );
    }

    return results;
  }

  static List<NutritionFoodItem> getRecommendedFoods({
    NutritionMealType? mealType,
  }) {
    switch (mealType) {
      case NutritionMealType.breakfast:
        return const [
          NutritionFoodItem(
            name: 'Rolled Oatmeal',
            calories: 150,
            protein: 6.0,
            carbs: 27.0,
            fat: 2.5,
            fiber: 4.0,
            servingDescription: '1 cup cooked (234g)',
          ),
          NutritionFoodItem(
            name: 'Large Whole Eggs',
            calories: 143,
            protein: 12.6,
            carbs: 0.7,
            fat: 9.5,
            fiber: 0.0,
            servingDescription: '2 eggs',
          ),
          NutritionFoodItem(
            name: 'Greek Yogurt (Plain)',
            calories: 100,
            protein: 17.0,
            carbs: 6.0,
            fat: 0.7,
            fiber: 0.0,
            servingDescription: '3/4 cup (170g)',
          ),
          NutritionFoodItem(
            name: 'Whole Grain Toast',
            calories: 138,
            protein: 6.0,
            carbs: 24.0,
            fat: 2.0,
            fiber: 4.0,
            servingDescription: '2 slices (64g)',
          ),
          NutritionFoodItem(
            name: 'Fresh Banana',
            calories: 105,
            protein: 1.3,
            carbs: 27.0,
            fat: 0.4,
            fiber: 3.1,
            servingDescription: '1 medium (118g)',
          ),
          NutritionFoodItem(
            name: 'Whole Milk',
            calories: 149,
            protein: 7.7,
            carbs: 11.7,
            fat: 8.0,
            fiber: 0.0,
            servingDescription: '1 cup (244g)',
          ),
        ];

      case NutritionMealType.lunch:
        return const [
          NutritionFoodItem(
            name: 'Grilled Chicken Breast',
            calories: 165,
            protein: 31.0,
            carbs: 0.0,
            fat: 3.6,
            fiber: 0.0,
            servingDescription: '1 serving',
          ),
          NutritionFoodItem(
            name: 'Cooked White Rice',
            calories: 205,
            protein: 4.2,
            carbs: 44.5,
            fat: 0.4,
            fiber: 0.6,
            servingDescription: '1 cup (158g)',
          ),
          NutritionFoodItem(
            name: 'Mixed Garden Salad',
            calories: 35,
            protein: 1.5,
            carbs: 7.0,
            fat: 0.3,
            fiber: 2.5,
            servingDescription: '1 bowl (150g)',
          ),
          NutritionFoodItem(
            name: 'Canned Tuna in Water',
            calories: 130,
            protein: 29.0,
            carbs: 0.0,
            fat: 1.0,
            fiber: 0.0,
            servingDescription: '1 can drained (165g)',
          ),
          NutritionFoodItem(
            name: 'Cooked Quinoa',
            calories: 222,
            protein: 8.1,
            carbs: 39.4,
            fat: 3.6,
            fiber: 5.2,
            servingDescription: '1 cup cooked (185g)',
          ),
          NutritionFoodItem(
            name: 'Steamed Broccoli',
            calories: 55,
            protein: 3.7,
            carbs: 11.2,
            fat: 0.6,
            fiber: 5.1,
            servingDescription: '1 cup (156g)',
          ),
        ];

      case NutritionMealType.dinner:
        return const [
          NutritionFoodItem(
            name: 'Atlantic Salmon Fillet',
            calories: 208,
            protein: 22.0,
            carbs: 0.0,
            fat: 13.0,
            fiber: 0.0,
            servingDescription: '1 fillet',
          ),
          NutritionFoodItem(
            name: 'Baked Sweet Potato',
            calories: 103,
            protein: 2.3,
            carbs: 23.6,
            fat: 0.2,
            fiber: 3.8,
            servingDescription: '1 medium (114g)',
          ),
          NutritionFoodItem(
            name: 'Grilled Chicken Breast',
            calories: 165,
            protein: 31.0,
            carbs: 0.0,
            fat: 3.6,
            fiber: 0.0,
            servingDescription: '1 serving',
          ),
          NutritionFoodItem(
            name: 'Steamed Asparagus & Veggies',
            calories: 40,
            protein: 4.0,
            carbs: 7.0,
            fat: 0.4,
            fiber: 3.6,
            servingDescription: '1 cup (180g)',
          ),
          NutritionFoodItem(
            name: 'Cooked Brown Rice',
            calories: 218,
            protein: 4.5,
            carbs: 45.8,
            fat: 1.6,
            fiber: 3.5,
            servingDescription: '1 cup (195g)',
          ),
          NutritionFoodItem(
            name: 'Lentil Dal',
            calories: 160,
            protein: 9.0,
            carbs: 24.0,
            fat: 3.0,
            fiber: 8.0,
            servingDescription: '1 cup (200g)',
          ),
        ];

      case NutritionMealType.snacks:
      default:
        return const [
          NutritionFoodItem(
            name: 'Crisp Red Apple',
            calories: 95,
            protein: 0.5,
            carbs: 25.0,
            fat: 0.3,
            fiber: 4.4,
            servingDescription: '1 medium (182g)',
          ),
          NutritionFoodItem(
            name: 'Raw Almonds',
            calories: 164,
            protein: 6.0,
            carbs: 6.1,
            fat: 14.2,
            fiber: 3.5,
            servingDescription: '1 handful (28g / 23 nuts)',
          ),
          NutritionFoodItem(
            name: 'Whey Protein Shake',
            calories: 130,
            protein: 25.0,
            carbs: 3.0,
            fat: 1.5,
            fiber: 1.0,
            servingDescription: '1 scoop with water (32g)',
          ),
          NutritionFoodItem(
            name: 'Boiled Egg',
            calories: 78,
            protein: 6.3,
            carbs: 0.6,
            fat: 5.3,
            fiber: 0.0,
            servingDescription: '1 large egg (50g)',
          ),
          NutritionFoodItem(
            name: 'Greek Yogurt (Plain)',
            calories: 100,
            protein: 17.0,
            carbs: 6.0,
            fat: 0.7,
            fiber: 0.0,
            servingDescription: '3/4 cup (170g)',
          ),
          NutritionFoodItem(
            name: 'Fresh Banana',
            calories: 105,
            protein: 1.3,
            carbs: 27.0,
            fat: 0.4,
            fiber: 3.1,
            servingDescription: '1 medium (118g)',
          ),
        ];
    }
  }

  static Future<void> syncPendingDiaryOperations({String? accountId}) async {
    if (skipLocalDbInTests) return;
    final targetAccountId = accountId ?? await _activeUserId();
    if (targetAccountId == null || targetAccountId.isEmpty) return;

    final pendingItems = await SyncQueueStore.pending(
      limit: 30,
      accountId: targetAccountId,
    );
    if (pendingItems.isEmpty) return;

    for (final item in pendingItems) {
      // Reject stale session operations before each request: abort if account changed or logged out
      final activeAccount = await _activeUserId();
      if (activeAccount != targetAccountId) {
        debugPrint('[NutritionService] Aborting sync: active account changed during processing ($targetAccountId vs $activeAccount)');
        return;
      }

      final id = item['id'] as int?;
      if (id == null) continue;

      final entityType = item['entity_type']?.toString();
      final action = item['action']?.toString();
      final rawPayload = item['payload_json']?.toString();
      if (rawPayload == null || rawPayload.isEmpty) {
        await SyncQueueStore.markCompleted(id);
        continue;
      }

      Map<String, dynamic> payload;
      try {
        payload = Map<String, dynamic>.from(jsonDecode(rawPayload));
      } catch (_) {
        await SyncQueueStore.markCompleted(id);
        continue;
      }

      final capturedAccountId = accountId ?? _currentDioAccountId();
      final capturedDioEpoch = _currentDioEpoch();

      try {
        if (entityType == 'nutrition_goals' && action == 'update') {
          final res = await _authPut(
            '$_basePath/goals',
            body: payload,
          );
          if (res.success) {
            await SyncQueueStore.markCompleted(id);
          } else if (!_canFallbackToLocal(res)) {
            await SyncQueueStore.markFailed(id);
          }
        } else if (entityType == 'nutrition_meal' && action == 'create') {
          final res = await _authPost(
            '$_basePath/meals',
            body: payload,
          );
          if (res.success) {
            await SyncQueueStore.markCompleted(id);
            diaryRevision.value++;
            pendingMealsRevision.value++;
            _triggerOfficialProgressRefresh(
              expectedAccountId: capturedAccountId,
              expectedDioEpoch: capturedDioEpoch,
            );
          } else if (res.statusCode == 409 || res.statusCode == 422 || res.statusCode == 403) {
            // Permanent server rejection (e.g. scan already saved or invalid payload); stop retrying.
            await SyncQueueStore.markCompleted(id);
            pendingMealsRevision.value++;
          } else if (!_isTransientMealError(res)) {
            await SyncQueueStore.markFailed(id);
          }
        } else if (entityType == 'nutrition_diary') {
          if (action == 'create') {
            final res = await _authPost(
              '$_basePath/diary',
              body: payload,
            );
            if (res.success) {
              await SyncQueueStore.markCompleted(id);
              _triggerOfficialProgressRefresh(
                expectedAccountId: capturedAccountId,
                expectedDioEpoch: capturedDioEpoch,
              );
            } else if (!_canFallbackToLocal(res)) {
              await SyncQueueStore.markFailed(id);
            }
          } else if (action == 'update') {
            final entryId =
                item['entity_id']?.toString() ??
                payload['entry_id']?.toString();
            if (entryId == null) {
              await SyncQueueStore.markCompleted(id);
              continue;
            }
            final res = await _authPut(
              '$_basePath/diary/$entryId',
              body: payload,
            );
            if (res.success) {
              await SyncQueueStore.markCompleted(id);
              _triggerOfficialProgressRefresh(
                expectedAccountId: capturedAccountId,
                expectedDioEpoch: capturedDioEpoch,
              );
            } else if (!_canFallbackToLocal(res)) {
              await SyncQueueStore.markFailed(id);
            }
          } else if (action == 'delete') {
            final entryId =
                item['entity_id']?.toString() ??
                payload['entry_id']?.toString();
            if (entryId == null) {
              await SyncQueueStore.markCompleted(id);
              continue;
            }
            final res = await _authDelete(
              '$_basePath/diary/$entryId',
            );
            if (res.success || res.statusCode == 404) {
              await SyncQueueStore.markCompleted(id);
              _triggerOfficialProgressRefresh(
                expectedAccountId: capturedAccountId,
                expectedDioEpoch: capturedDioEpoch,
              );
            } else if (!_canFallbackToLocal(res)) {
              await SyncQueueStore.markFailed(id);
            }
          }
        }
      } catch (_) {
        await SyncQueueStore.markFailed(id);
      }
    }
  }

  static Future<bool> hasPendingGroupedMeals({String? accountId}) async {
    if (skipLocalDbInTests) return false;
    final targetAccountId = accountId ?? await _activeUserId();
    if (targetAccountId == null || targetAccountId.isEmpty) return false;
    final rows = await SyncQueueStore.pending(
      limit: 1,
      entityType: 'nutrition_meal',
      accountId: targetAccountId,
    );
    return rows.isNotEmpty;
  }

  static Future<NutritionMealReceipt> createGroupedMeal({
    required String clientKey,
    required String inferenceId,
    required DateTime date,
    required NutritionMealType mealType,
    required List<NutritionFoodItem> items,
    String? accountId,
    String? localImagePath,
  }) async {
    final effectiveAccountId = accountId ?? await _activeUserId();
    final body = <String, dynamic>{
      'client_key': clientKey,
      'inference_id': inferenceId,
      'date': _formatDate(date),
      'meal_type': mealType.apiValue,
      'items': items.map((e) => e.toGroupedMealItemJson()).toList(),
    };

    ApiResponse response;
    try {
      response = await _authPost('$_basePath/meals', body: body);
    } catch (_) {
      response = ApiResponse(
        success: false,
        statusCode: 0,
        error: 'Unable to reach the server.',
      );
    }

    if (response.success) {
      final map = _extractMap(response.data);
      if (map == null) {
        throw 'Invalid meal receipt from server';
      }
      final receipt = NutritionMealReceipt.fromJson(map);
      if (effectiveAccountId != null && effectiveAccountId.isNotEmpty) {
        try {
          await SyncQueueStore.removeForEntity(
            entityType: 'nutrition_meal',
            entityId: clientKey,
            accountId: effectiveAccountId,
          );
        } catch (_) {}
      }
      await _cacheConfirmedMealToDiary(date, receipt);
      diaryRevision.value++;
      pendingMealsRevision.value++;
      _triggerOfficialProgressRefresh(
        expectedAccountId: effectiveAccountId ?? _currentDioAccountId(),
        expectedDioEpoch: _currentDioEpoch(),
      );
      return receipt;
    }

    if (_isTransientMealError(response)) {
      if (effectiveAccountId != null && effectiveAccountId.isNotEmpty) {
        await SyncQueueStore.removeForEntity(
          entityType: 'nutrition_meal',
          entityId: clientKey,
          accountId: effectiveAccountId,
        );
        await SyncQueueStore.enqueue(
          entityType: 'nutrition_meal',
          entityId: clientKey,
          action: 'create',
          payload: body,
          accountId: effectiveAccountId,
        );
      }
      final pendingReceipt = NutritionMealReceipt(
        mealId: 'pending_$clientKey',
        clientKey: clientKey,
        date: _formatDate(date),
        mealType: mealType,
        inferenceId: inferenceId,
        imageUrl: localImagePath,
        items: items,
        totals: NutritionMealTotals.fromItems(items),
        isPendingSync: true,
      );
      await _cacheConfirmedMealToDiary(date, pendingReceipt);
      diaryRevision.value++;
      pendingMealsRevision.value++;
      return pendingReceipt;
    }

    throw response.error ?? 'Failed to save meal';
  }

  static Future<void> _cacheConfirmedMealToDiary(
    DateTime date,
    NutritionMealReceipt receipt,
  ) async {
    try {
      final diary = await NutritionLocalStore.getDiary(date);
      final existing = List<NutritionDiaryEntry>.from(
        diary[receipt.mealType] ?? const <NutritionDiaryEntry>[],
      );
      existing.removeWhere(
        (e) =>
            e.mealId == receipt.mealId ||
            (receipt.clientKey != null && e.id.startsWith('pending_${receipt.clientKey}')),
      );
      for (var i = 0; i < receipt.items.length; i++) {
        final item = receipt.items[i];
        existing.add(
          NutritionDiaryEntry(
            id: item.id ?? '${receipt.mealId}_$i',
            mealId: receipt.mealId,
            mealType: receipt.mealType,
            date: date,
            item: item.copyWith(source: 'ai_scan'),
            source: 'ai_scan',
            imageUrl: receipt.imageUrl,
          ),
        );
      }
      diary[receipt.mealType] = existing;
      await NutritionLocalStore.saveDiary(date, diary);
    } catch (_) {}
  }

  static Future<NutritionMealReceipt> getGroupedMeal(String mealId) async {
    final response = await _authGet('$_basePath/meals/$mealId');
    if (!response.success) {
      throw response.error ?? 'Failed to load meal';
    }
    final map = _extractMap(response.data);
    if (map == null) throw 'Invalid meal response';
    return NutritionMealReceipt.fromJson(map);
  }

  static Future<NutritionMealReceipt> updateGroupedMeal({
    required String mealId,
    required DateTime date,
    required NutritionMealType mealType,
    required List<NutritionFoodItem> items,
  }) async {
    final response = await _authPut(
      '$_basePath/meals/$mealId',
      body: <String, dynamic>{
        'date': _formatDate(date),
        'meal_type': mealType.apiValue,
        'items': items.map((e) => e.toGroupedMealItemJson()).toList(),
      },
    );
    if (!response.success) {
      throw response.error ?? 'Failed to update meal';
    }
    final map = _extractMap(response.data);
    if (map == null) throw 'Invalid meal update response';
    final receipt = NutritionMealReceipt.fromJson(map);
    diaryRevision.value++;
    _triggerOfficialProgressRefresh();
    return receipt;
  }

  static Future<void> deleteGroupedMeal(String mealId) async {
    final response = await _authDelete('$_basePath/meals/$mealId');
    if (!response.success) {
      throw response.error ?? 'Failed to delete meal';
    }
    diaryRevision.value++;
    _triggerOfficialProgressRefresh();
  }

  static Future<NutritionMealReceipt> uploadMealSelfie({
    required String mealId,
    required File imageFile,
    http.Client? client,
  }) async {
    final endpoint = '$_basePath/meals/$mealId/selfie';
    final response = testMultipart != null
        ? await testMultipart!(
            endpoint: endpoint,
            fileField: 'image',
            file: imageFile,
            method: 'PUT',
          )
        : await _sendMultipartRequest(
            endpoint: endpoint,
            fileField: 'image',
            file: imageFile,
            method: 'PUT',
            client: client,
          );
    if (!response.success) {
      throw response.error ?? 'Failed to upload selfie';
    }
    final map = _extractMap(response.data);
    if (map == null) throw 'Invalid selfie upload response';
    diaryRevision.value++;
    return NutritionMealReceipt.fromJson(map);
  }

  static Future<NutritionMealReceipt> postMealToChallenge({
    required String mealId,
    required String challengeId,
    required String audience,
    String caption = '',
  }) async {
    final response = await _authPost(
      '$_basePath/meals/$mealId/post',
      body: <String, dynamic>{
        'challenge_id': challengeId,
        'audience': audience,
        'caption': caption,
      },
    );
    if (!response.success) {
      throw response.error ?? 'Failed to post meal';
    }
    final map = _extractMap(response.data);
    if (map == null) throw 'Invalid post response';
    final receipt = NutritionMealReceipt.fromJson(map);
    diaryRevision.value++;
    _triggerOfficialProgressRefresh();
    return receipt;
  }

  static Future<NutritionMealHistoryPage> getGroupedMeals({
    DateTime? fromDate,
    DateTime? toDate,
    int page = 1,
    int limit = 20,
  }) async {
    final response = await _authGet(
      '$_basePath/meals',
      params: <String, String>{
        if (fromDate != null) 'from_date': _formatDate(fromDate),
        if (toDate != null) 'to_date': _formatDate(toDate),
        'page': '$page',
        'limit': '$limit',
      },
    );
    if (!response.success) {
      throw response.error ?? 'Failed to load meals';
    }
    final map = _extractMap(response.data);
    if (map == null) throw 'Invalid meals response';
    return NutritionMealHistoryPage.fromJson(map);
  }

  static Future<NutritionMealHistoryPage> getYourMealActivity({
    DateTime? fromDate,
    DateTime? toDate,
    int page = 1,
    int limit = 20,
  }) async {
    final response = await _authGet(
      '$_basePath/meal-activity/your-activity',
      params: <String, String>{
        if (fromDate != null) 'from_date': _formatDate(fromDate),
        if (toDate != null) 'to_date': _formatDate(toDate),
        'page': '$page',
        'limit': '$limit',
      },
    );
    if (!response.success) {
      throw response.error ?? 'Failed to load your meal activity';
    }
    final map = _extractMap(response.data);
    if (map == null) throw 'Invalid activity response';
    return NutritionMealHistoryPage.fromJson(map);
  }

  static Future<({List<StoryPost> posts, int page, bool hasMore})>
      getFollowingMealActivity({
    int page = 1,
    int limit = 20,
  }) async {
    final response = await _authGet(
      '$_basePath/meal-activity/following',
      params: <String, String>{
        'page': '$page',
        'limit': '$limit',
      },
    );
    if (!response.success) {
      throw response.error ?? 'Failed to load following meal posts';
    }
    final map = _extractMap(response.data);
    if (map == null) throw 'Invalid following feed response';
    final rawPosts = map['posts'];
    final posts = rawPosts is List
        ? rawPosts
            .whereType<Map>()
            .map((e) => StoryPost.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : const <StoryPost>[];
    return (
      posts: posts,
      page: (map['page'] as num?)?.toInt() ?? page,
      hasMore: map['has_more'] == true,
    );
  }

  static Future<void> addDiaryEntry({
    required DateTime date,
    required NutritionMealType mealType,
    required NutritionFoodItem foodItem,
    String source = 'manual',
    String? imageUrl,
    String? inferenceId,
  }) async {
    final response = await PerfLogger.track<ApiResponse>(
      'Nutrition',
      'Add Diary API',
      () async {
        return await ApiService.authPost(
          '$_basePath/diary',
          body: <String, dynamic>{
            'meal_type': mealType.apiValue,
            'date': _formatDate(date),
            'food_item': foodItem.toApiJson(),
            'source': source,
            'image_url': imageUrl,
            if (inferenceId?.isNotEmpty == true) 'inference_id': inferenceId,
          },
        );
      },
    );

    if (!response.success) {
      if (_isTransientMealError(response)) {
        await PerfLogger.track<void>('Nutrition', 'SQLite Save', () async {
          await NutritionLocalStore.addDiaryEntry(
            date: date,
            mealType: mealType,
            foodItem: foodItem,
            source: source,
            imageUrl: imageUrl,
          );
        });
        await _queueDiaryChange(
          action: 'create',
          date: date,
          mealType: mealType,
          foodItem: foodItem,
          source: source,
          imageUrl: imageUrl,
          inferenceId: inferenceId,
        );
        return;
      }
      throw response.error ?? 'Failed to add diary entry';
    }

    await PerfLogger.track<void>('Nutrition', 'SQLite Save', () async {
      await NutritionLocalStore.addDiaryEntry(
        date: date,
        mealType: mealType,
        foodItem: foodItem,
        source: source,
        imageUrl: imageUrl,
      );
    });
    unawaited(OfficialChallengesService.instance.refreshActiveProgresses());
    unawaited(
      EngagementHooks.onMealSaved(
        date: date,
        entityId: inferenceId ?? '${mealType.apiValue}_${foodItem.name}',
      ),
    );
  }

  static Future<List<String>> saveMealBatch({
    required DateTime date,
    required NutritionMealType mealType,
    required List<NutritionFoodItem> foodItems,
    required String source,
    required String saveGroupId,
    List<String>? preGeneratedEntryIds,
    String? imageUrl,
    String? inferenceId,
    String? accountId,
    String? challengeId,
    String? enrollmentId,
  }) async {
    // Prevent late local writes from crossing logout/account switching
    final activeUserId = await ApiService.userId;
    if (accountId != null && activeUserId != null && activeUserId != accountId) {
      throw StateError('Cannot save meal batch: active account has changed ($accountId vs $activeUserId)');
    }

    final entryIds = preGeneratedEntryIds ??
        List<String>.generate(
          foodItems.length,
          (i) => '${saveGroupId}_item_$i',
        );

    // 1. Authoritative local SQLite atomic write (local_cache, challenge_meal_completions & sync_queue)
    await PerfLogger.track<void>('Nutrition', 'SQLite Save Complete Meal', () async {
      await NutritionLocalStore.saveCompleteMeal(
        date: date,
        mealType: mealType,
        foodItems: foodItems,
        entryIds: entryIds,
        source: source,
        saveGroupId: saveGroupId,
        imageUrl: imageUrl,
        inferenceId: inferenceId,
        accountId: accountId ?? activeUserId,
        challengeId: challengeId,
        enrollmentId: enrollmentId,
      );
    });

    // 2. Process records through the single synchronization path (bounded await so challenge progress reflects immediately)
    final effectiveAccountId = accountId ?? activeUserId;
    if (effectiveAccountId != null && effectiveAccountId.isNotEmpty) {
      try {
        await syncPendingDiaryOperations(accountId: effectiveAccountId)
            .timeout(const Duration(seconds: 4));
      } catch (_) {}
    }
    unawaited(
      EngagementHooks.onMealSaved(
        date: date,
        entityId: saveGroupId,
        accountId: effectiveAccountId,
      ),
    );

    return entryIds;
  }

  static Future<void> updateDiaryEntry({
    required String entryId,
    required DateTime date,
    required NutritionMealType mealType,
    required NutritionFoodItem foodItem,
    String source = 'manual',
    String? imageUrl,
  }) async {
    final foodMap = foodItem.toApiJson();
    final payload = <String, dynamic>{
      'meal_type': mealType.apiValue,
      ...foodMap,
      'date': _formatDate(date),
      'source': source,
      'image_url': imageUrl,
      'food_item': foodMap,
    };

    final response = await ApiService.authPut(
      '$_basePath/diary/$entryId',
      body: payload,
    );

    if (!response.success) {
      if (_isTransientMealError(response)) {
        await NutritionLocalStore.updateDiaryEntry(
          entryId: entryId,
          date: date,
          mealType: mealType,
          foodItem: foodItem,
          source: source,
          imageUrl: imageUrl,
        );
        await _queueDiaryChange(
          action: 'update',
          entryId: entryId,
          date: date,
          mealType: mealType,
          foodItem: foodItem,
          source: source,
          imageUrl: imageUrl,
        );
        return;
      }
      throw response.error ?? 'Failed to update diary entry';
    }

    await NutritionLocalStore.updateDiaryEntry(
      entryId: entryId,
      date: date,
      mealType: mealType,
      foodItem: foodItem,
      source: source,
      imageUrl: imageUrl,
    );
    _triggerOfficialProgressRefresh();
  }

  static Future<void> deleteDiaryEntry(String entryId, {DateTime? date}) async {
    // 1. If entry is local-only, delete from local cache and purge any queued sync operations
    if (entryId.startsWith('local_') || entryId.isEmpty) {
      await NutritionLocalStore.deleteDiaryEntry(entryId, date: date);
      try {
        await SyncQueueStore.removeForEntity(
          entityType: 'nutrition_diary',
          entityId: entryId,
        );
      } catch (_) {}
      return;
    }

    // 2. Dispatch remote delete
    final response = await ApiService.authDelete('$_basePath/diary/$entryId');
    if (!response.success) {
      final isNotFound =
          response.statusCode == 404 ||
          (response.error ?? '').toLowerCase().contains('not found') ||
          (response.error ?? '').toLowerCase().contains('does not exist');

      if (isNotFound) {
        // Already gone from server; update local cache cleanly
        await NutritionLocalStore.deleteDiaryEntry(entryId, date: date);
        return;
      }

      if (_isTransientMealError(response)) {
        await NutritionLocalStore.deleteDiaryEntry(entryId, date: date);
        await SyncQueueStore.enqueue(
          entityType: 'nutrition_diary',
          entityId: entryId,
          action: 'delete',
          payload: <String, dynamic>{'entry_id': entryId},
        );
        return;
      }
      throw response.error ?? 'Failed to delete diary entry';
    }

    await NutritionLocalStore.deleteDiaryEntry(entryId, date: date);
    _triggerOfficialProgressRefresh();
  }

  static Future<NutritionScanResult> scanFood(
    File file, {
    http.Client? client,
  }) async {
    // Ensure image is compressed if not already optimized (skip if already under 350KB)
    File uploadFile = file;
    try {
      final size = await file.length();
      if (size > 350 * 1024) {
        uploadFile = await ImageCompressionService.compressAndResize(
          file: file,
          maxDimension: 800,
          quality: 70,
        );
      }
    } catch (_) {}

    final response = await PerfLogger.track<ApiResponse>(
      'Nutrition',
      'scanFood API',
      () async {
        return await _sendMultipartRequest(
          endpoint: '$_basePath/scan-food',
          fileField: 'image',
          file: uploadFile,
          client: client,
        );
      },
    );

    final payload = PerfLogger.trackSync<Map<String, dynamic>>(
      'Nutrition',
      'JSON Parse',
      () {
        return _extractMap(response.data) ?? const <String, dynamic>{};
      },
    );

    lastInferenceMetadata = NutritionInferenceMetadata.fromJson(payload);

    if (payload['error']?.toString() == 'not_food') {
      return PerfLogger.trackSync<NutritionScanResult>(
        'Nutrition',
        'JSON Parse',
        () {
          return NutritionScanResult.fromJson(payload);
        },
      );
    }

    if (!response.success) {
      throw response.error ?? 'Failed to scan food image';
    }

    final scanResult = PerfLogger.trackSync<NutritionScanResult>(
      'Nutrition',
      'JSON Parse',
      () {
        return NutritionScanResult.fromJson(payload);
      },
    );

    if (scanResult.timings != null) {
      final t = scanResult.timings!;
      if (t.uploadToBackendMs != null) {
        PerfLogger.addStep(
          'Nutrition',
          'Upload To Backend',
          t.uploadToBackendMs!,
        );
      }
      if (t.uploadToStorageMs != null) {
        PerfLogger.addStep(
          'Nutrition',
          'Upload To Storage',
          t.uploadToStorageMs!,
        );
      }
      if (t.aiMs != null) {
        PerfLogger.addStep('Nutrition', 'AI Processing', t.aiMs!);
      }
      if (t.responseBuildMs != null) {
        PerfLogger.addStep('Nutrition', 'Response Build', t.responseBuildMs!);
      }
    }

    return scanResult;
  }

  static Future<void> submitInferenceFeedback({
    required String inferenceId,
    required String correctionText,
  }) async {
    final clean = correctionText.trim();
    if (clean.isEmpty) {
      throw ArgumentError('Correction text cannot be empty');
    }

    final response = await ApiService.authPost(
      '$_basePath/inference/$inferenceId/feedback',
      body: <String, dynamic>{
        'feedback_type': 'correction',
        'correction_text': clean,
      },
    );

    if (!response.success) {
      throw response.error ?? 'Failed to submit correction';
    }
  }

  static Future<NutritionCorrectionResult> rerunInference({
    required String inferenceId,
  }) async {
    final response = await ApiService.authPost(
      '$_basePath/inference/$inferenceId/rerun',
      body: const <String, dynamic>{},
    );

    final payload = _extractMap(response.data) ?? const <String, dynamic>{};
    if (!response.success) {
      throw response.error ?? 'Failed to rerun nutrition analysis';
    }

    final result = NutritionScanResult.fromJson(payload);
    final metadata = NutritionInferenceMetadata.fromJson(payload);
    lastInferenceMetadata = metadata;

    return NutritionCorrectionResult(result: result, metadata: metadata);
  }

  static Future<NutritionCorrectionResult> correctInference({
    required String inferenceId,
    required String correctionText,
  }) async {
    await submitInferenceFeedback(
      inferenceId: inferenceId,
      correctionText: correctionText,
    );
    return rerunInference(inferenceId: inferenceId);
  }

  static Future<NutritionScanResult> parseVoiceText(String text) async {
    final response = await ApiService.authPost(
      '$_basePath/parse-voice',
      body: <String, dynamic>{'text': text.trim()},
    );

    if (!response.success) {
      throw response.error ?? 'Failed to parse voice description';
    }

    final payload = _extractMap(response.data) ?? const <String, dynamic>{};
    return NutritionScanResult.fromJson(payload);
  }

  static Future<Map<String, dynamic>> sendChatImage({
    required File file,
    String? content,
    String? conversationId,
  }) async {
    final response = await _sendMultipartRequest(
      endpoint: '$_basePath/chat/image',
      fileField: 'image',
      file: file,
      fields: <String, String>{
        if (content?.trim().isNotEmpty == true) 'content': content!.trim(),
        if (conversationId?.trim().isNotEmpty == true)
          'conversation_id': conversationId!.trim(),
      },
    );

    final payload = _extractMap(response.data) ?? const <String, dynamic>{};
    if (!response.success) {
      throw response.error ?? 'Failed to analyze food image in chat';
    }
    return payload;
  }

  static Future<Map<String, dynamic>> sendChatMessage({
    required String message,
    String? conversationId,
  }) async {
    final response = await ApiService.authPost(
      '$_basePath/chat',
      body: <String, dynamic>{
        'content': message.trim(),
        if (conversationId?.trim().isNotEmpty == true)
          'conversation_id': conversationId!.trim(),
      },
    );

    if (!response.success) {
      throw response.error ?? 'Failed to send nutrition chat message';
    }

    final payload = _extractMap(response.data) ?? const <String, dynamic>{};
    return payload;
  }

  static Future<List<Map<String, dynamic>>> getChatHistory({
    int page = 1,
    int limit = 20,
  }) async {
    final response = await ApiService.authGet(
      '$_basePath/chat/history',
      params: {'page': page.toString(), 'limit': limit.toString()},
    );

    if (!response.success) {
      throw response.error ?? 'Failed to fetch nutrition chat history';
    }

    final map = _extractMap(response.data);
    if (map != null && map['conversations'] is List) {
      return List<Map<String, dynamic>>.from(
        (map['conversations'] as List).whereType<Map>(),
      );
    }
    return const [];
  }

  static Future<Map<String, dynamic>> getConversationMessages(
    String conversationId, {
    int page = 1,
    int limit = 50,
  }) async {
    final response = await ApiService.authGet(
      '$_basePath/chat/history/$conversationId',
      params: {'page': page.toString(), 'limit': limit.toString()},
    );

    if (!response.success) {
      throw response.error ?? 'Failed to fetch conversation messages';
    }

    return _extractMap(response.data) ?? const <String, dynamic>{};
  }

  static String _formatDate(DateTime date) {
    final local = date.toLocal();
    final year = local.year.toString().padLeft(4, '0');
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    return '$year-$month-$day';
  }

  static bool _isTransientMealError(ApiResponse response) {
    final status = response.statusCode;
    if (status == null || status == 0 || status == 408 || status == 429 || status >= 500) {
      return true;
    }
    final error = (response.error ?? '').toLowerCase();
    return error.contains('unable to reach the server') ||
        error.contains('network error') ||
        error.contains('timed out');
  }

  static bool _canFallbackToLocal(ApiResponse response) {
    final status = response.statusCode;
    if (status == 401 || status == 403 || status == 503) return true;

    final error = (response.error ?? '').toLowerCase();
    return error.contains('unauthorized') ||
        error.contains('authorization') ||
        error.contains('forbidden') ||
        error.contains('access token') ||
        error.contains('jwt') ||
        error.contains('not authenticated') ||
        error.contains('unable to reach the server') ||
        error.contains('network error') ||
        error.contains('timed out');
  }

  static Future<NutritionSummary> _buildLocalSummary(DateTime date) async {
    final meals = await NutritionLocalStore.getDiary(date);
    final goals = await NutritionLocalStore.getGoals();
    return NutritionSummary.fromDiary(date: date, meals: meals, goals: goals);
  }

  static Future<void> _queueDiaryChange({
    required String action,
    String? entryId,
    required DateTime date,
    required NutritionMealType mealType,
    required NutritionFoodItem foodItem,
    required String source,
    String? imageUrl,
    String? inferenceId,
    String? accountId,
  }) async {
    final effectiveAccountId = accountId ?? await ApiService.userId;
    final foodMap = foodItem.toApiJson();
    return SyncQueueStore.enqueue(
      entityType: 'nutrition_diary',
      entityId: entryId,
      action: action,
      accountId: effectiveAccountId,
      payload: <String, dynamic>{
        if (entryId != null) 'entry_id': entryId,
        'meal_type': mealType.apiValue,
        ...foodMap,
        'date': _formatDate(date),
        'food_item': foodMap,
        'source': source,
        'image_url': imageUrl,
        if (inferenceId?.isNotEmpty == true) 'inference_id': inferenceId,
      },
    );
  }

  static Future<Map<NutritionMealType, List<NutritionDiaryEntry>>>
  _getLocalDiary(DateTime date) async {
    return NutritionLocalStore.getDiary(date);
  }

  static Map<String, dynamic>? _extractMap(dynamic data) {
    if (data is Map<String, dynamic>) {
      if (data['data'] is Map<String, dynamic>) {
        return data['data'] as Map<String, dynamic>;
      }
      if (data['result'] is Map<String, dynamic>) {
        return data['result'] as Map<String, dynamic>;
      }
      return data;
    }
    if (data is Map) {
      return Map<String, dynamic>.from(data);
    }
    return null;
  }

  static Future<ApiResponse> _sendMultipartRequest({
    required String endpoint,
    required String fileField,
    required File file,
    String method = 'POST',
    Map<String, String>? fields,
    http.Client? client,
  }) async {
    Future<ApiResponse> sendOnce() async {
      final uri = Uri.parse('${ApiService.defaultBaseUrl}/$endpoint');
      final request = http.MultipartRequest(method, uri);
      final token = await ApiService.accessToken;
      final userId = await ApiService.userId;

      if (ApiService.defaultApiKey.isNotEmpty) {
        request.headers['apikey'] = ApiService.defaultApiKey;
      }
      if (token?.isNotEmpty == true) {
        request.headers['Authorization'] = 'Bearer $token';
      }
      if (userId?.isNotEmpty == true) {
        request.headers['x-user-id'] = userId!;
      }

      if (fields != null && fields.isNotEmpty) {
        request.fields.addAll(fields);
      }
      request.files.add(await _buildImageMultipartFile(fileField, file));

      final http.StreamedResponse streamed;
      if (client != null) {
        streamed = await client
            .send(request)
            .timeout(const Duration(seconds: 75));
      } else {
        streamed = await request.send().timeout(const Duration(seconds: 75));
      }
      final rawBody = await streamed.stream.bytesToString().timeout(
        const Duration(seconds: 15),
      );
      final decoded = _decodeBody(rawBody);

      return ApiResponse(
        success: streamed.statusCode >= 200 && streamed.statusCode < 300,
        data: decoded,
        error: streamed.statusCode >= 200 && streamed.statusCode < 300
            ? null
            : _extractError(decoded, rawBody),
        statusCode: streamed.statusCode,
      );
    }

    Future<ApiResponse> attemptSend() async {
      try {
        return await sendOnce();
      } on SocketException catch (error) {
        debugPrint('Nutrition multipart SocketException ($endpoint): $error');
        return ApiResponse(
          success: false,
          error:
              'Unable to reach the server. Please check your internet connection and try again.',
          statusCode: 0,
        );
      } on http.ClientException catch (error) {
        final details = error.message.trim();
        debugPrint(
          'Nutrition multipart ClientException ($endpoint): $details',
        );
        if (client != null &&
            details.toLowerCase().contains('client is already closed')) {
          return ApiResponse(
            success: false,
            error: 'Scan cancelled',
            statusCode: 499,
          );
        }
        return ApiResponse(
          success: false,
          error: details.isEmpty
              ? 'Network error while contacting the server. Please try again.'
              : 'Network error while contacting the server: $details',
          statusCode: 0,
        );
      } on TimeoutException {
        return ApiResponse(
          success: false,
          error:
              'Food scan timed out. Please try again with a clearer or smaller image.',
          statusCode: 408,
        );
      }
    }

    var response = await attemptSend();
    if (response.statusCode == 401) {
      final refreshed = await ApiService.refreshAccessToken();
      if (refreshed) {
        response = await attemptSend();
      }
    }
    return response;
  }

  static dynamic _decodeBody(String body) {
    if (body.trim().isEmpty) return null;
    try {
      return jsonDecode(body);
    } catch (_) {
      return body;
    }
  }

  static String _extractError(dynamic body, String rawBody) {
    if (body is Map<String, dynamic>) {
      final detail = body['detail'];
      if (detail is String && detail.isNotEmpty) return detail;

      final error = body['error'];
      if (error is String && error.isNotEmpty) return error;
      if (error is Map) {
        final message = error['message'] ?? error['detail'] ?? error['error'];
        if (message is String && message.isNotEmpty) return message;
      }

      final message = body['message'];
      if (message is String && message.isNotEmpty) return message;
    }

    try {
      final decoded = jsonDecode(rawBody);
      if (decoded is Map) {
        if (decoded['error'] is Map && decoded['error']['message'] != null) {
          return decoded['error']['message'].toString();
        }
        if (decoded['error'] is String &&
            (decoded['error'] as String).isNotEmpty) {
          return decoded['error'].toString();
        }
        if (decoded['message'] is String &&
            (decoded['message'] as String).isNotEmpty) {
          return decoded['message'].toString();
        }
      }
    } catch (_) {}

    return rawBody.isNotEmpty ? rawBody : 'Unknown error';
  }

  static Future<http.MultipartFile> _buildImageMultipartFile(
    String fieldName,
    File file,
  ) async {
    final bytes = await file.readAsBytes();
    final contentType = _detectImageContentType(bytes, file.path);

    if (contentType == null) {
      throw 'Selected image format is not supported. '
          'Please use JPG, JPEG, PNG, or WEBP.';
    }

    return http.MultipartFile.fromBytes(
      fieldName,
      bytes,
      filename: _normalizedFilename(file.path, contentType),
      contentType: contentType,
    );
  }

  static MediaType? _detectImageContentType(List<int> bytes, String filePath) {
    if (_isJpeg(bytes)) return MediaType('image', 'jpeg');
    if (_isPng(bytes)) return MediaType('image', 'png');
    if (_isWebp(bytes)) return MediaType('image', 'webp');

    final lowerPath = filePath.toLowerCase();
    if (lowerPath.endsWith('.jpg') || lowerPath.endsWith('.jpeg')) {
      return MediaType('image', 'jpeg');
    }
    if (lowerPath.endsWith('.png')) return MediaType('image', 'png');
    if (lowerPath.endsWith('.webp')) return MediaType('image', 'webp');

    return null;
  }

  static String _normalizedFilename(String filePath, MediaType contentType) {
    final originalName = path.basename(filePath);
    final basename = path.basenameWithoutExtension(originalName);
    final safeBasename = basename.isEmpty ? 'nutrition_image' : basename;
    final originalExtension = path.extension(originalName).toLowerCase();
    final expectedExtensions = _extensionsForContentType(contentType);

    if (expectedExtensions.contains(originalExtension)) {
      return originalName;
    }

    return '$safeBasename${expectedExtensions.first}';
  }

  static List<String> _extensionsForContentType(MediaType contentType) {
    if (contentType.type == 'image' && contentType.subtype == 'jpeg') {
      return const ['.jpg', '.jpeg'];
    }
    if (contentType.type == 'image' && contentType.subtype == 'png') {
      return const ['.png'];
    }
    if (contentType.type == 'image' && contentType.subtype == 'webp') {
      return const ['.webp'];
    }
    return const ['.jpg'];
  }

  static bool _isJpeg(List<int> bytes) =>
      bytes.length >= 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF;

  static bool _isPng(List<int> bytes) =>
      bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47 &&
      bytes[4] == 0x0D &&
      bytes[5] == 0x0A &&
      bytes[6] == 0x1A &&
      bytes[7] == 0x0A;

  static bool _isWebp(List<int> bytes) =>
      bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50;

  static Future<bool> _containsFoodLocally(File imageFile) async {
    final stopwatch = Stopwatch()..start();
    dev.log('🔍 [Local ML] Starting food verification...');
    try {
      final inputImage = InputImage.fromFile(imageFile);
      final imageLabeler = ImageLabeler(
        options: ImageLabelerOptions(confidenceThreshold: 0.5),
      );
      final labels = await imageLabeler.processImage(inputImage);
      await imageLabeler.close();

      dev.log(
        '🔍 [Local ML] Found ${labels.length} labels in ${stopwatch.elapsedMilliseconds}ms',
      );

      final foodKeywords = {
        'food',
        'cuisine',
        'dish',
        'ingredient',
        'meal',
        'produce',
        'fruit',
        'vegetable',
        'meat',
        'bakery',
        'dessert',
        'beverage',
        'drink',
        'dairy',
        'pastry',
        'snack',
        'seafood',
        'breakfast',
        'lunch',
        'dinner',
        'cooking',
        'fast food',
        'confectionery',
        'soup',
        'salad',
        'bread',
        'cake',
        'cheese',
        'sweet',
        'baked goods',
        'recipe',
        'culinary',
      };

      for (final label in labels) {
        final text = label.label.toLowerCase();
        dev.log(
          '   - Label: $text (confidence: ${(label.confidence * 100).toStringAsFixed(1)}%)',
        );

        for (final keyword in foodKeywords) {
          if (text.contains(keyword)) {
            dev.log(
              '✅ [Local ML] Food detected: "$text" matches keyword "$keyword"',
            );
            return true;
          }
        }
      }

      dev.log('❌ [Local ML] No food detected in labels.');
      return false;
    } catch (e) {
      dev.log('⚠️ [Local ML] Error during labeling: $e. Bypassing check.');
      return true;
    }
  }
}
