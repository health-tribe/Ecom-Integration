import 'dart:convert';
import 'package:sqflite/sqflite.dart';
import 'package:health_tribe_app/core/database/app_database.dart';
import 'package:health_tribe_app/core/database/local_cache_store.dart';
import 'dart:async';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/services/meal_reminder_service.dart';

class NutritionLocalStore {
  const NutritionLocalStore._();

  static const String _diaryPrefix = 'nutrition_diary';
  static const String _goalsKey = 'nutrition_goals';

  static Future<Map<NutritionMealType, List<NutritionDiaryEntry>>> getDiary(
    DateTime date,
  ) async {
    final meals = emptyNutritionMealMap();
    final payload = await LocalCacheStore.readMap(_diaryKey(date));
    if (payload == null) return meals;

    for (final meal in NutritionMealType.values) {
      final rawEntries = payload[meal.apiValue];
      final entries = rawEntries is List
          ? rawEntries
                .whereType<Map>()
                .map(
                  (entry) => NutritionDiaryEntry.fromJson(
                    Map<String, dynamic>.from(entry),
                    mealType: meal,
                    date: date,
                  ),
                )
                .toList()
          : <NutritionDiaryEntry>[];
      meals[meal] = entries;
    }

    return meals;
  }

  static Future<void> clearAll() async {
    await LocalCacheStore.deleteByPrefix('nutrition_');
  }

  static Future<void> saveDiary(
    DateTime date,
    Map<NutritionMealType, List<NutritionDiaryEntry>> meals,
  ) async {
    await LocalCacheStore.writeMap(_diaryKey(date), _serializeMeals(meals));
    try {
      final now = DateTime.now();
      final targetDay = DateTime(date.year, date.month, date.day);
      final today = DateTime(now.year, now.month, now.day);
      final diff = targetDay.difference(today).inDays;
      // Only reconcile reminders if date is within active reminder window (today up to 7 days ahead)
      if (diff >= 0 && diff <= 7) {
        for (final entry in meals.entries) {
          // Cancel ONLY for successfully saved, non-empty meal entries of scheduled types
          if (entry.value.isNotEmpty &&
              (entry.key == NutritionMealType.breakfast ||
               entry.key == NutritionMealType.lunch ||
               entry.key == NutritionMealType.dinner)) {
            unawaited(MealReminderService.instance.cancelReminderForMeal(date, entry.key));
          }
        }
      }
      // Reconcile future schedule & adaptive learning separately from save success
      unawaited(MealReminderService.instance.onDiaryUpdated(date, meals));
    } catch (_) {}
  }

  static Future<void> addDiaryEntry({
    required DateTime date,
    required NutritionMealType mealType,
    required NutritionFoodItem foodItem,
    required String source,
    String? imageUrl,
    DateTime? eatingTime,
  }) async {
    final now = DateTime.now();
    final effectiveEatingTime = eatingTime ??
        ((date.year == now.year && date.month == now.month && date.day == now.day)
            ? now
            : null);
    final meals = await getDiary(date);
    final entry = NutritionDiaryEntry(
      id: 'local_${now.microsecondsSinceEpoch}',
      mealType: mealType,
      date: date,
      item: foodItem.copyWith(source: source),
      source: source,
      imageUrl: imageUrl,
      eatingTime: effectiveEatingTime,
    );
    final currentEntries = meals[mealType] ?? const <NutritionDiaryEntry>[];
    meals[mealType] = [...currentEntries, entry];
    await saveDiary(date, meals);
  }

  static Future<void> saveCompleteMeal({
    required DateTime date,
    required NutritionMealType mealType,
    required List<NutritionFoodItem> foodItems,
    required List<String> entryIds,
    required String source,
    required String saveGroupId,
    String? imageUrl,
    DateTime? eatingTime,
    String? accountId,
    String? challengeId,
    String? enrollmentId,
    String? inferenceId,
  }) async {
    final now = DateTime.now();
    final effectiveEatingTime = eatingTime ??
        ((date.year == now.year && date.month == now.month && date.day == now.day)
            ? now
            : null);

    final db = await AppDatabase.instance;
    final diaryKey = _diaryKey(date);
    Map<NutritionMealType, List<NutritionDiaryEntry>> meals = emptyNutritionMealMap();

    await db.transaction((txn) async {
      final rows = await txn.query(
        'local_cache',
        columns: const ['payload_json'],
        where: 'cache_key = ?',
        whereArgs: [diaryKey],
        limit: 1,
      );

      if (rows.isNotEmpty) {
        final raw = rows.first['payload_json']?.toString();
        if (raw != null && raw.isNotEmpty) {
          try {
            final decoded = jsonDecode(raw);
            if (decoded is! Map) {
              throw FormatException('Corrupted diary JSON in local_cache for key: $diaryKey');
            }
            final map = Map<String, dynamic>.from(decoded);
            for (final meal in NutritionMealType.values) {
              final rawEntries = map[meal.apiValue];
              if (rawEntries is List) {
                meals[meal] = rawEntries
                    .whereType<Map>()
                    .map((entry) => NutritionDiaryEntry.fromJson(
                          Map<String, dynamic>.from(entry),
                          mealType: meal,
                          date: date,
                        ))
                    .toList();
              }
            }
          } catch (e) {
            if (e is FormatException) rethrow;
            throw FormatException('Failed to parse diary payload: $e');
          }
        }
      }

      final existingEntries = List<NutritionDiaryEntry>.from(meals[mealType] ?? const []);
      final existingIds = existingEntries.map((e) => e.id).toSet();

      for (var i = 0; i < foodItems.length; i++) {
        final foodItem = foodItems[i];
        final entryId = i < entryIds.length ? entryIds[i] : '${saveGroupId}_item_$i';

        if (!existingIds.contains(entryId)) {
          final entry = NutritionDiaryEntry(
            id: entryId,
            mealType: mealType,
            date: date,
            item: foodItem.copyWith(source: source),
            source: source,
            imageUrl: imageUrl,
            eatingTime: effectiveEatingTime,
          );
          existingEntries.add(entry);
          existingIds.add(entryId);
        }
      }

      meals[mealType] = existingEntries;

      await txn.insert(
        'local_cache',
        <String, Object?>{
          'cache_key': diaryKey,
          'payload_json': jsonEncode(_serializeMeals(meals)),
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      // 2. Challenge completion evidence: only created when actively enrolled
      if (accountId != null &&
          challengeId != null &&
          enrollmentId != null &&
          enrollmentId.isNotEmpty) {
        await txn.insert(
          'challenge_meal_completions',
          <String, Object?>{
            'save_group_id': saveGroupId,
            'account_id': accountId,
            'enrollment_id': enrollmentId,
            'challenge_id': challengeId,
            'meal_date': _formatDate(date),
            'source': source,
            'diary_entry_ids': jsonEncode(entryIds),
            'created_at': DateTime.now().toUtc().toIso8601String(),
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }

      // 3. Atomically enqueue pending sync records in the same SQLite transaction
      final nowUtc = DateTime.now().toUtc().toIso8601String();
      for (var i = 0; i < foodItems.length; i++) {
        final item = foodItems[i];
        final entryId = i < entryIds.length ? entryIds[i] : '${saveGroupId}_item_$i';
        final syncPayload = <String, dynamic>{
          'meal_type': mealType.apiValue,
          'date': _formatDate(date),
          'food_item': item.toApiJson(),
          'source': source,
          'image_url': imageUrl,
          'client_entry_id': entryId,
          if (inferenceId != null && inferenceId.isNotEmpty) 'inference_id': inferenceId,
        };
        await txn.insert(
          'sync_queue',
          <String, Object?>{
            'account_id': accountId,
            'entity_type': 'nutrition_diary',
            'entity_id': entryId,
            'action': 'create',
            'payload_json': jsonEncode(syncPayload),
            'status': 'pending',
            'attempts': 0,
            'created_at': nowUtc,
            'updated_at': nowUtc,
          },
        );
      }
    });

    try {
      final nowTime = DateTime.now();
      final targetDay = DateTime(date.year, date.month, date.day);
      final today = DateTime(nowTime.year, nowTime.month, nowTime.day);
      final diff = targetDay.difference(today).inDays;
      if (diff >= 0 && diff <= 7) {
        for (final entry in meals.entries) {
          if (entry.value.isNotEmpty &&
              (entry.key == NutritionMealType.breakfast ||
               entry.key == NutritionMealType.lunch ||
               entry.key == NutritionMealType.dinner)) {
            unawaited(MealReminderService.instance.cancelReminderForMeal(date, entry.key));
          }
        }
      }
      unawaited(MealReminderService.instance.onDiaryUpdated(date, meals));
    } catch (_) {}
  }

  static Future<List<Map<String, dynamic>>> getChallengeMealCompletions(
    String accountId, {
    String? challengeId,
    String? enrollmentId,
  }) async {
    final db = await AppDatabase.instance;
    final conditions = <String>['account_id = ?'];
    final args = <Object?>[accountId];

    if (challengeId != null && challengeId.isNotEmpty) {
      conditions.add('challenge_id = ?');
      args.add(challengeId);
    }
    if (enrollmentId != null && enrollmentId.isNotEmpty) {
      conditions.add('enrollment_id = ?');
      args.add(enrollmentId);
    }

    return await db.query(
      'challenge_meal_completions',
      where: conditions.join(' AND '),
      whereArgs: args,
      orderBy: 'meal_date ASC',
    );
  }

  static Future<void> updateDiaryEntry({
    required String entryId,
    required DateTime date,
    required NutritionMealType mealType,
    required NutritionFoodItem foodItem,
    required String source,
    String? imageUrl,
    DateTime? eatingTime,
  }) async {
    final meals = await getDiary(date);
    DateTime? existingEatingTime;

    // Remove entryId from any previous mealType to prevent duplicates upon reassignment
    for (final m in NutritionMealType.values) {
      final entries = meals[m];
      if (entries != null) {
        final found = entries.where((e) => e.id == entryId);
        if (found.isNotEmpty) {
          existingEatingTime = found.first.eatingTime;
          meals[m] = entries.where((e) => e.id != entryId).toList();
        }
      }
    }

    final currentEntries = meals[mealType] ?? const <NutritionDiaryEntry>[];
    final existingEntries = [...currentEntries];
    final updatedEntry = NutritionDiaryEntry(
      id: entryId,
      mealType: mealType,
      date: date,
      item: foodItem.copyWith(source: source),
      source: source,
      imageUrl: imageUrl,
      eatingTime: eatingTime ?? existingEatingTime,
    );

    existingEntries.add(updatedEntry);
    meals[mealType] = existingEntries;
    await saveDiary(date, meals);
  }

  static Future<void> deleteDiaryEntry(String entryId, {DateTime? date}) async {
    if (date != null) {
      final meals = await getDiary(date);
      var didChange = false;

      for (final meal in NutritionMealType.values) {
        final entries = meals[meal] ?? const <NutritionDiaryEntry>[];
        final filtered = entries
            .where((entry) => entry.id != entryId)
            .toList(growable: false);
        if (filtered.length != entries.length) {
          meals[meal] = filtered;
          didChange = true;
        }
      }

      if (didChange) {
        await saveDiary(date, meals);
      }
      return;
    }

    // Fallback if date is not provided: scan a practical 3-week window around today
    final today = DateTime.now();
    for (var offset = -14; offset <= 7; offset += 1) {
      final d = DateTime(today.year, today.month, today.day + offset);
      final meals = await getDiary(d);
      var didChange = false;

      for (final meal in NutritionMealType.values) {
        final entries = meals[meal] ?? const <NutritionDiaryEntry>[];
        final filtered = entries
            .where((entry) => entry.id != entryId)
            .toList(growable: false);
        if (filtered.length != entries.length) {
          meals[meal] = filtered;
          didChange = true;
        }
      }

      if (didChange) {
        await saveDiary(d, meals);
      }
    }
  }

  static Future<Map<String, double>> getAllCachedDailyCalories() async {
    final db = await AppDatabase.instance;
    final rows = await db.query(
      'local_cache',
      columns: const ['cache_key', 'payload_json'],
      where: 'cache_key LIKE ?',
      whereArgs: ['$_diaryPrefix:%'],
    );

    final result = <String, double>{};
    for (final row in rows) {
      final key = row['cache_key']?.toString();
      if (key == null) continue;
      final dateStr = key.split(':').last;

      final rawJson = row['payload_json']?.toString();
      if (rawJson == null || rawJson.isEmpty) continue;

      try {
        final decoded = jsonDecode(rawJson);
        if (decoded is Map) {
          double dailyCalories = 0.0;
          for (final rawEntries in decoded.values) {
            if (rawEntries is List) {
              for (final entry in rawEntries) {
                if (entry is Map) {
                  final cals = entry['calories'];
                  if (cals is num) {
                    dailyCalories += cals.toDouble();
                  }
                }
              }
            }
          }
          result[dateStr] = dailyCalories;
        }
      } catch (_) {}
    }
    return result;
  }

  static const String _searchPrefix = 'nutrition_search';

  static Future<List<NutritionFoodItem>> getRecentLoggedFoods({
    int limit = 30,
  }) async {
    final db = await AppDatabase.instance;
    final rows = await db.query(
      'local_cache',
      columns: const ['cache_key', 'payload_json', 'updated_at'],
      where: 'cache_key LIKE ?',
      whereArgs: ['$_diaryPrefix:%'],
      orderBy: 'updated_at DESC',
      limit: 60,
    );

    final recentFoods = <NutritionFoodItem>[];
    final seenNames = <String>{};

    for (final row in rows) {
      final rawJson = row['payload_json']?.toString();
      if (rawJson == null || rawJson.isEmpty) continue;

      try {
        final decoded = jsonDecode(rawJson);
        if (decoded is Map) {
          for (final mealList in decoded.values) {
            if (mealList is List) {
              for (final entry in mealList) {
                if (entry is Map) {
                  final map = Map<String, dynamic>.from(entry);
                  final name = map['name']?.toString() ?? '';
                  if (name.isNotEmpty &&
                      !seenNames.contains(name.toLowerCase())) {
                    seenNames.add(name.toLowerCase());
                    recentFoods.add(NutritionFoodItem.fromJson(map));
                    if (recentFoods.length >= limit) {
                      return recentFoods;
                    }
                  }
                }
              }
            }
          }
        }
      } catch (_) {}
    }
    return recentFoods;
  }

  static Future<List<NutritionFoodItem>> getFrequentFoodsByMealType({
    NutritionMealType? mealType,
    int limit = 15,
  }) async {
    final db = await AppDatabase.instance;
    final rows = await db.query(
      'local_cache',
      columns: const ['cache_key', 'payload_json', 'updated_at'],
      where: 'cache_key LIKE ?',
      whereArgs: ['$_diaryPrefix:%'],
      orderBy: 'updated_at DESC',
      limit: 60,
    );

    final frequencyCount = <String, int>{};
    final foodMap = <String, NutritionFoodItem>{};

    for (final row in rows) {
      final rawJson = row['payload_json']?.toString();
      if (rawJson == null || rawJson.isEmpty) continue;

      try {
        final decoded = jsonDecode(rawJson);
        if (decoded is Map) {
          final targetLists = mealType != null
              ? [decoded[mealType.apiValue]]
              : decoded.values;

          for (final mealList in targetLists) {
            if (mealList is List) {
              for (final entry in mealList) {
                if (entry is Map) {
                  final map = Map<String, dynamic>.from(entry);
                  final name = map['name']?.toString().trim() ?? '';
                  if (name.isNotEmpty) {
                    final normalizedName = name.toLowerCase();
                    frequencyCount[normalizedName] =
                        (frequencyCount[normalizedName] ?? 0) + 1;
                    foodMap.putIfAbsent(
                      normalizedName,
                      () => NutritionFoodItem.fromJson(map),
                    );
                  }
                }
              }
            }
          }
        }
      } catch (_) {}
    }

    final sortedNames = frequencyCount.keys.toList()
      ..sort(
        (a, b) => (frequencyCount[b] ?? 0).compareTo(frequencyCount[a] ?? 0),
      );

    return sortedNames
        .take(limit)
        .map((name) => foodMap[name]!)
        .toList(growable: false);
  }

  static Future<List<NutritionFoodItem>?> getCachedSearchResults(
    String query, {
    Duration maxAge = const Duration(hours: 2),
  }) async {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return null;

    final key = '$_searchPrefix:$normalized';
    final payload = await LocalCacheStore.readMap(key);
    if (payload == null) return null;

    final timestamp = payload['timestamp'] as int?;
    if (timestamp != null) {
      final age = DateTime.now().difference(
        DateTime.fromMillisecondsSinceEpoch(timestamp),
      );
      if (age > maxAge) return null;
    }

    final rawResults = payload['results'];
    if (rawResults is List) {
      return rawResults
          .whereType<Map>()
          .map(
            (item) =>
                NutritionFoodItem.fromJson(Map<String, dynamic>.from(item)),
          )
          .toList();
    }
    return null;
  }

  static Future<void> cacheSearchResults(
    String query,
    List<NutritionFoodItem> results,
  ) async {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty || results.isEmpty) return;

    final key = '$_searchPrefix:$normalized';
    await LocalCacheStore.writeMap(key, <String, dynamic>{
      'timestamp': DateTime.now().millisecondsSinceEpoch,
      'results': results.map((item) => item.toApiJson()).toList(),
    });
  }

  static Future<NutritionGoals> getGoals() async {
    final payload = await LocalCacheStore.readMap(_goalsKey);
    if (payload == null || payload.isEmpty) {
      return const NutritionGoals.empty();
    }
    return NutritionGoals.fromJson(payload);
  }

  static Future<void> saveGoals(NutritionGoals goals) {
    return LocalCacheStore.writeMap(_goalsKey, goals.toApiJson());
  }

  static String _diaryKey(DateTime date) {
    return '$_diaryPrefix:${_formatDate(date)}';
  }

  static String _formatDate(DateTime date) {
    final local = date.toLocal();
    final year = local.year.toString().padLeft(4, '0');
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    return '$year-$month-$day';
  }

  static Map<String, dynamic> _serializeMeals(
    Map<NutritionMealType, List<NutritionDiaryEntry>> meals,
  ) {
    return <String, dynamic>{
      for (final meal in NutritionMealType.values)
        meal.apiValue: (meals[meal] ?? const <NutritionDiaryEntry>[])
            .map(_serializeDiaryEntry)
            .toList(),
    };
  }

  static Map<String, dynamic> _serializeDiaryEntry(NutritionDiaryEntry entry) {
    return <String, dynamic>{
      'id': entry.id,
      'name': entry.item.name,
      'calories': entry.item.calories,
      'protein': entry.item.protein,
      'carbs': entry.item.carbs,
      'fat': entry.item.fat,
      'fiber': entry.item.fiber,
      'icon': entry.item.icon,
      'serving_description': entry.item.servingDescription,
      'source': entry.source,
      'image_url': entry.imageUrl,
      'date': entry.date?.toIso8601String(),
      if (entry.eatingTime != null) 'eating_time': entry.eatingTime!.toIso8601String(),
    };
  }
}
