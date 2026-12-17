import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import 'package:health_tribe_app/core/database/local_cache_store.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/models/saved_meal_model.dart';
import 'package:health_tribe_app/core/services/klik/klik_ai_contracts.dart';
import 'package:health_tribe_app/core/services/klik/klik_session_guard.dart';
import 'package:health_tribe_app/core/services/nutrition_service.dart';

/// Account-scoped Personal Meal Library service.
///
/// Stores reusable user-confirmed meal templates under `saved_meals:<accountId>`,
/// supports CRUD + recently-used sorting + portion-scaled repeat tracking,
/// and creates fresh dated diary records via [NutritionService.saveMealBatch]
/// without triggering image inference or bypassing UCGE rules.
class SavedMealsService {
  const SavedMealsService._();

  static const String _storagePrefix = 'saved_meals';
  static const Uuid _uuid = Uuid();

  /// Broadcasts changes to saved meals so SearchMealsPage / KliK sheets refresh.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  @visibleForTesting
  static Future<List<String>> Function({
    required DateTime date,
    required NutritionMealType mealType,
    required List<NutritionFoodItem> foodItems,
    required String source,
    required String saveGroupId,
    required List<String> preGeneratedEntryIds,
    String? imageUrl,
    String? accountId,
  })?
  testDiaryBatchSaver;

  static String? _resolveAccountId(String? accountId) {
    final candidate =
        accountId?.trim() ?? KlikSessionGuard.capture().accountId?.trim();
    if (candidate == null || candidate.isEmpty) return null;
    return candidate;
  }

  static String _keyFor(String accountId) => '$_storagePrefix:$accountId';

  /// Lists all saved meals belonging to [accountId], sorted by most recently
  /// used then updated timestamp.
  static Future<List<SavedMeal>> listSavedMeals({String? accountId}) async {
    final resolved = _resolveAccountId(accountId);
    if (resolved == null) return const [];
    final raw = await LocalCacheStore.readMap(_keyFor(resolved));
    if (raw == null) return const [];
    if (raw['account_id']?.toString() != resolved) return const [];
    final items = raw['meals'];
    if (items is! List) return const [];

    final parsed = items
        .whereType<Map>()
        .map((m) => SavedMeal.fromJson(Map<String, dynamic>.from(m)))
        .where((m) => m.accountId == resolved && m.items.isNotEmpty)
        .toList();

    parsed.sort((a, b) {
      final aUsed = a.lastUsedAt ?? a.updatedAt;
      final bUsed = b.lastUsedAt ?? b.updatedAt;
      return bUsed.compareTo(aUsed);
    });
    return parsed;
  }

  /// Lists recently used saved meals (with `lastUsedAt != null`).
  static Future<List<SavedMeal>> listRecentlyUsedMeals({
    String? accountId,
    int limit = 10,
  }) async {
    final all = await listSavedMeals(accountId: accountId);
    return all.where((m) => m.lastUsedAt != null).take(limit).toList();
  }

  /// Saves a new reusable meal template for [accountId].
  /// If an existing saved meal has the exact same normalized name (case-insensitive),
  /// updates it idempotently instead of duplicating.
  static Future<SavedMeal> saveMeal({
    String? accountId,
    required String name,
    required List<NutritionFoodItem> items,
    required NutritionMealType defaultMealType,
    NutritionValueSource valueSource = NutritionValueSource.userConfirmed,
    String? imageRef,
    DateTime? now,
  }) async {
    final resolved = _resolveAccountId(accountId);
    if (resolved == null) {
      throw StateError('Authenticated account required to save a meal.');
    }
    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      throw ArgumentError('Meal name cannot be empty.');
    }
    if (items.isEmpty) {
      throw ArgumentError('Cannot save an empty meal.');
    }

    final timestamp = (now ?? DateTime.now()).toUtc();
    final existing = await listSavedMeals(accountId: resolved);
    final normName = cleanName.toLowerCase();
    final matchIndex = existing.indexWhere(
      (m) => m.name.trim().toLowerCase() == normName,
    );

    final SavedMeal saved;
    final updatedList = List<SavedMeal>.from(existing);
    if (matchIndex >= 0) {
      saved = existing[matchIndex].copyWith(
        name: cleanName,
        items: List<NutritionFoodItem>.from(items),
        defaultMealType: defaultMealType,
        valueSource: valueSource,
        updatedAt: timestamp,
        imageRef: imageRef ?? existing[matchIndex].imageRef,
      );
      updatedList[matchIndex] = saved;
    } else {
      saved = SavedMeal(
        id: _uuid.v4(),
        accountId: resolved,
        name: cleanName,
        items: List<NutritionFoodItem>.from(items),
        defaultMealType: defaultMealType,
        valueSource: valueSource,
        createdAt: timestamp,
        updatedAt: timestamp,
        lastUsedAt: timestamp,
        usageCount: 1,
        imageRef: imageRef,
      );
      updatedList.insert(0, saved);
    }

    await _writeAll(resolved, updatedList);
    return saved;
  }

  /// Updates an existing saved meal owned by [accountId].
  static Future<SavedMeal> updateSavedMeal({
    String? accountId,
    required String mealId,
    String? name,
    List<NutritionFoodItem>? items,
    NutritionMealType? defaultMealType,
    DateTime? now,
  }) async {
    final resolved = _resolveAccountId(accountId);
    if (resolved == null) {
      throw StateError('Authenticated account required to update a saved meal.');
    }
    final existing = await listSavedMeals(accountId: resolved);
    final idx = existing.indexWhere((m) => m.id == mealId);
    if (idx < 0) {
      throw StateError('Saved meal not found for this account.');
    }

    final current = existing[idx];
    final nextName = name != null && name.trim().isNotEmpty
        ? name.trim()
        : current.name;
    final nextItems = (items != null && items.isNotEmpty)
        ? items
        : current.items;

    final updated = current.copyWith(
      name: nextName,
      items: nextItems,
      defaultMealType: defaultMealType ?? current.defaultMealType,
      valueSource: NutritionValueSource.userConfirmed,
      updatedAt: (now ?? DateTime.now()).toUtc(),
    );

    final nextList = List<SavedMeal>.from(existing)..[idx] = updated;
    await _writeAll(resolved, nextList);
    return updated;
  }

  /// Deletes a saved meal owned by [accountId]. Does not mutate historical diary records.
  static Future<bool> deleteSavedMeal({
    String? accountId,
    required String mealId,
  }) async {
    final resolved = _resolveAccountId(accountId);
    if (resolved == null) return false;
    final existing = await listSavedMeals(accountId: resolved);
    final filtered = existing.where((m) => m.id != mealId).toList();
    if (filtered.length == existing.length) return false;
    await _writeAll(resolved, filtered);
    return true;
  }

  /// Tracks a saved meal again ONLY upon explicit user confirmation
  /// ([userConfirmed] must be true).
  ///
  /// - Creates a brand-new dated diary entry via [NutritionService.saveMealBatch]
  ///   with a unique idempotent [clientSubmissionId] / `saveGroupId`.
  /// - Never mutates any previous diary record.
  /// - Never invokes Gemini or image inference.
  /// - Uses `source: 'saved_meal'` (never `'ai_scan'` or direct challenge award).
  static Future<({List<String> entryIds, SavedMeal updatedMeal})> trackSavedMeal({
    required SavedMeal meal,
    required bool userConfirmed,
    String? accountId,
    NutritionMealType? mealTypeOverride,
    DateTime? targetDate,
    double portionMultiplier = 1.0,
    String? clientSubmissionId,
  }) async {
    if (!userConfirmed) {
      throw StateError('Explicit user confirmation is required before tracking.');
    }
    final resolved = _resolveAccountId(accountId ?? meal.accountId);
    if (resolved == null || resolved != meal.accountId) {
      throw StateError('Account mismatch when tracking saved meal.');
    }

    final snapshot = KlikSessionGuard.capture();
    final effectiveDate = targetDate ?? DateTime.now();
    final effectiveMealType = mealTypeOverride ?? meal.defaultMealType;
    final scaledItems = meal.scaledItems(portionMultiplier);
    final groupKey =
        clientSubmissionId ??
        'saved_${meal.id}_${effectiveDate.toIso8601String().substring(0, 10)}_${_uuid.v4()}';
    final entryIds = List<String>.generate(
      scaledItems.length,
      (i) => '${groupKey}_item_$i',
    );

    final saver = testDiaryBatchSaver ?? NutritionService.saveMealBatch;
    final savedEntryIds = await saver(
      date: effectiveDate,
      mealType: effectiveMealType,
      foodItems: scaledItems,
      source: 'saved_meal',
      saveGroupId: groupKey,
      preGeneratedEntryIds: entryIds,
      imageUrl: meal.imageRef,
      accountId: resolved,
    );

    if (!KlikSessionGuard.isStillValid(snapshot)) {
      throw StateError('Session changed while tracking saved meal.');
    }

    final now = DateTime.now().toUtc();
    final existing = await listSavedMeals(accountId: resolved);
    final idx = existing.indexWhere((m) => m.id == meal.id);
    SavedMeal updatedMeal = meal.copyWith(
      lastUsedAt: now,
      updatedAt: now,
      usageCount: meal.usageCount + 1,
    );
    if (idx >= 0) {
      final list = List<SavedMeal>.from(existing)..[idx] = updatedMeal;
      await _writeAll(resolved, list);
    }

    return (entryIds: savedEntryIds, updatedMeal: updatedMeal);
  }

  /// Clears saved meals ONLY for [accountId].
  static Future<void> clearAccountSavedMeals(String accountId) async {
    final clean = accountId.trim();
    if (clean.isEmpty) return;
    await LocalCacheStore.deleteByPrefix(_keyFor(clean));
    revision.value++;
  }

  static Future<void> _writeAll(String accountId, List<SavedMeal> meals) async {
    await LocalCacheStore.writeMap(_keyFor(accountId), <String, dynamic>{
      'account_id': accountId,
      'meals': meals.map((m) => m.toJson()).toList(),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });
    revision.value++;
  }
}
