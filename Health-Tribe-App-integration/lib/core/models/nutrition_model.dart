import 'package:health_tribe_app/core/constants/api_endpoints.dart';

class NutritionFoodItem {
  final String? id;
  final String name;
  final double calories;
  final double protein;
  final double carbs;
  final double fat;
  final double fiber;
  final String icon;
  final double? quantity;
  final String? unit;
  final String? servingDescription;
  final String? source;

  const NutritionFoodItem({
    this.id,
    required this.name,
    required this.calories,
    required this.protein,
    required this.carbs,
    required this.fat,
    required this.fiber,
    this.icon = '',
    this.quantity,
    this.unit,
    this.servingDescription,
    this.source,
  });

  factory NutritionFoodItem.fromJson(Map<String, dynamic> json) {
    return NutritionFoodItem(
      id: _stringOrNull(json['id']),
      name: _stringValue(json['name'], fallback: 'Food item'),
      calories: _numValue(json['calories']),
      protein: _numValue(json['protein']),
      carbs: _numValue(json['carbs']),
      fat: _numValue(json['fat']),
      fiber: _numValue(json['fiber']),
      icon: _stringValue(json['icon']),
      quantity: _nullableNumValue(json['quantity']),
      unit: _stringOrNull(json['unit']),
      servingDescription:
          _stringOrNull(json['serving_description']) ??
          _stringOrNull(json['serving']),
      source: _stringOrNull(json['source']),
    );
  }

  Map<String, dynamic> toApiJson() {
    return <String, dynamic>{
      'name': name,
      'calories': _normalizedNumber(calories),
      'protein': _normalizedNumber(protein),
      'carbs': _normalizedNumber(carbs),
      'fat': _normalizedNumber(fat),
      'fiber': _normalizedNumber(fiber),
      if (icon.trim().isNotEmpty) 'icon': icon.trim(),
      if (quantity != null && quantity! > 0) 'quantity': _normalizedNumber(quantity!),
      if (unit != null && unit!.trim().isNotEmpty) 'unit': unit!.trim(),
      if (servingDescription != null && servingDescription!.trim().isNotEmpty) ...{
        'serving_description': servingDescription!.trim(),
        'serving': servingDescription!.trim(),
      },
    };
  }

  /// Strict payload matching backend `MealItem` (`ConfigDict(extra="forbid")`).
  Map<String, dynamic> toGroupedMealItemJson() {
    final trimmedName = name.trim().isEmpty ? 'Food item' : name.trim();
    return <String, dynamic>{
      'name': trimmedName.length > 200 ? trimmedName.substring(0, 200) : trimmedName,
      'calories': _normalizedNumber(calories < 0 ? 0 : calories),
      'protein': _normalizedNumber(protein < 0 ? 0 : protein),
      'carbs': _normalizedNumber(carbs < 0 ? 0 : carbs),
      'fat': _normalizedNumber(fat < 0 ? 0 : fat),
      'fiber': _normalizedNumber(fiber < 0 ? 0 : fiber),
      if (icon.trim().isNotEmpty) 'icon': icon.trim(),
      if (quantity != null && quantity! > 0) 'quantity': _normalizedNumber(quantity!),
      if (unit != null && unit!.trim().isNotEmpty) 'unit': unit!.trim(),
      if (servingDescription != null && servingDescription!.trim().isNotEmpty)
        'serving_description': servingDescription!.trim(),
    };
  }

  NutritionFoodItem copyWith({
    String? id,
    String? name,
    double? calories,
    double? protein,
    double? carbs,
    double? fat,
    double? fiber,
    String? icon,
    double? quantity,
    String? unit,
    String? servingDescription,
    String? source,
  }) {
    return NutritionFoodItem(
      id: id ?? this.id,
      name: name ?? this.name,
      calories: calories ?? this.calories,
      protein: protein ?? this.protein,
      carbs: carbs ?? this.carbs,
      fat: fat ?? this.fat,
      fiber: fiber ?? this.fiber,
      icon: icon ?? this.icon,
      quantity: quantity ?? this.quantity,
      unit: unit ?? this.unit,
      servingDescription: servingDescription ?? this.servingDescription,
      source: source ?? this.source,
    );
  }
}

enum NutritionMealType { breakfast, lunch, dinner, snacks }

extension NutritionMealTypeX on NutritionMealType {
  String get apiValue => switch (this) {
    NutritionMealType.breakfast => 'breakfast',
    NutritionMealType.lunch => 'lunch',
    NutritionMealType.dinner => 'dinner',
    NutritionMealType.snacks => 'snacks',
  };

  String get label => switch (this) {
    NutritionMealType.breakfast => 'Breakfast',
    NutritionMealType.lunch => 'Lunch',
    NutritionMealType.dinner => 'Dinner',
    NutritionMealType.snacks => 'Snacks',
  };
}

NutritionMealType nutritionMealTypeFromValue(String? value) {
  return NutritionMealType.values.firstWhere(
    (meal) => meal.apiValue == (value ?? '').trim().toLowerCase(),
    orElse: () => NutritionMealType.breakfast,
  );
}

Map<NutritionMealType, List<NutritionDiaryEntry>> emptyNutritionMealMap() {
  return <NutritionMealType, List<NutritionDiaryEntry>>{
    for (final meal in NutritionMealType.values) meal: <NutritionDiaryEntry>[],
  };
}

class NutritionDiaryEntry {
  final String id;
  final String? mealId;
  final NutritionMealType mealType;
  final DateTime? date;
  final NutritionFoodItem item;
  final String source;
  final String? imageUrl;
  final DateTime? eatingTime;

  const NutritionDiaryEntry({
    required this.id,
    this.mealId,
    required this.mealType,
    required this.item,
    required this.source,
    this.date,
    this.imageUrl,
    this.eatingTime,
  });

  factory NutritionDiaryEntry.fromJson(
    Map<String, dynamic> json, {
    required NutritionMealType mealType,
    DateTime? date,
  }) {
    DateTime? resolvedEatingTime;
    final rawEatingTime = json['eating_time'] ?? json['consumed_at'] ?? json['logged_at'];
    if (rawEatingTime != null) {
      resolvedEatingTime = DateTime.tryParse(rawEatingTime.toString());
    } else {
      final rawId = json['id']?.toString() ?? '';
      if (rawId.startsWith('local_')) {
        final micros = int.tryParse(rawId.substring(6));
        if (micros != null) {
          final fromId = DateTime.fromMicrosecondsSinceEpoch(micros);
          if (date != null && fromId.year == date.year && fromId.month == date.month && fromId.day == date.day) {
            resolvedEatingTime = fromId;
          }
        }
      }
    }

    return NutritionDiaryEntry(
      id: _stringValue(json['id'], fallback: ''),
      mealId: _stringOrNull(json['meal_id']),
      mealType: mealType,
      date: date,
      item: NutritionFoodItem.fromJson(json),
      source: _stringValue(json['source'], fallback: 'manual'),
      imageUrl: _stringOrNull(json['image_url']),
      eatingTime: resolvedEatingTime,
    );
  }
}

class NutritionGoals {
  final double? dailyCalories;
  final double? dailyProtein;
  final double? dailyCarbs;
  final double? dailyFat;
  final double? dailyFiber;

  const NutritionGoals({
    this.dailyCalories,
    this.dailyProtein,
    this.dailyCarbs,
    this.dailyFat,
    this.dailyFiber,
  });

  const NutritionGoals.empty()
    : dailyCalories = null,
      dailyProtein = null,
      dailyCarbs = null,
      dailyFat = null,
      dailyFiber = null;

  factory NutritionGoals.fromJson(Map<String, dynamic> json) {
    return NutritionGoals(
      dailyCalories: _nullableNumValue(
        json['daily_calories'] ?? json['goal_calories'],
      ),
      dailyProtein: _nullableNumValue(
        json['daily_protein'] ?? json['goal_protein'],
      ),
      dailyCarbs: _nullableNumValue(json['daily_carbs'] ?? json['goal_carbs']),
      dailyFat: _nullableNumValue(json['daily_fat'] ?? json['goal_fat']),
      dailyFiber: _nullableNumValue(json['daily_fiber'] ?? json['goal_fiber']),
    );
  }

  bool get hasAnyTarget =>
      dailyCalories != null ||
      dailyProtein != null ||
      dailyCarbs != null ||
      dailyFat != null ||
      dailyFiber != null;

  Map<String, dynamic> toApiJson() {
    return <String, dynamic>{
      if (dailyCalories != null)
        'daily_calories': _normalizedNumber(dailyCalories!),
      if (dailyProtein != null)
        'daily_protein': _normalizedNumber(dailyProtein!),
      if (dailyCarbs != null) 'daily_carbs': _normalizedNumber(dailyCarbs!),
      if (dailyFat != null) 'daily_fat': _normalizedNumber(dailyFat!),
      if (dailyFiber != null) 'daily_fiber': _normalizedNumber(dailyFiber!),
    };
  }

  NutritionGoals copyWith({
    double? dailyCalories,
    double? dailyProtein,
    double? dailyCarbs,
    double? dailyFat,
    double? dailyFiber,
    bool clearCalories = false,
    bool clearProtein = false,
    bool clearCarbs = false,
    bool clearFat = false,
    bool clearFiber = false,
  }) {
    return NutritionGoals(
      dailyCalories: clearCalories
          ? null
          : (dailyCalories ?? this.dailyCalories),
      dailyProtein: clearProtein ? null : (dailyProtein ?? this.dailyProtein),
      dailyCarbs: clearCarbs ? null : (dailyCarbs ?? this.dailyCarbs),
      dailyFat: clearFat ? null : (dailyFat ?? this.dailyFat),
      dailyFiber: clearFiber ? null : (dailyFiber ?? this.dailyFiber),
    );
  }
}

class NutritionSummary {
  final DateTime date;
  final double totalCalories;
  final double totalProtein;
  final double totalCarbs;
  final double totalFat;
  final double totalFiber;
  final NutritionGoals goals;
  final Map<NutritionMealType, List<NutritionDiaryEntry>> meals;

  const NutritionSummary({
    required this.date,
    required this.totalCalories,
    required this.totalProtein,
    required this.totalCarbs,
    required this.totalFat,
    required this.totalFiber,
    required this.goals,
    required this.meals,
  });

  factory NutritionSummary.fromJson(Map<String, dynamic> json) {
    final parsedDate = _dateValue(json['date']) ?? DateTime.now();
    final rawMeals = json['meals'];
    final meals = emptyNutritionMealMap();

    if (rawMeals is Map) {
      for (final meal in NutritionMealType.values) {
        final rawList = rawMeals[meal.apiValue];
        final entries = rawList is List
            ? rawList
                .whereType<Map>()
                .map(
                  (item) => NutritionDiaryEntry.fromJson(
                    Map<String, dynamic>.from(item),
                    mealType: meal,
                    date: parsedDate,
                  ),
                )
                .toList()
            : <NutritionDiaryEntry>[];
        meals[meal] = entries;
      }
    }

    return NutritionSummary(
      date: parsedDate,
      totalCalories: _numValue(json['total_calories']),
      totalProtein: _numValue(json['total_protein']),
      totalCarbs: _numValue(json['total_carbs']),
      totalFat: _numValue(json['total_fat']),
      totalFiber: _numValue(json['total_fiber']),
      goals: NutritionGoals.fromJson(json),
      meals: meals,
    );
  }

  factory NutritionSummary.fromDiary({
    required DateTime date,
    required Map<NutritionMealType, List<NutritionDiaryEntry>> meals,
    required NutritionGoals goals,
  }) {
    double totalCalories = 0;
    double totalProtein = 0;
    double totalCarbs = 0;
    double totalFat = 0;
    double totalFiber = 0;

    for (final entries in meals.values) {
      for (final entry in entries) {
        totalCalories += entry.item.calories;
        totalProtein += entry.item.protein;
        totalCarbs += entry.item.carbs;
        totalFat += entry.item.fat;
        totalFiber += entry.item.fiber;
      }
    }

    return NutritionSummary(
      date: date,
      totalCalories: totalCalories,
      totalProtein: totalProtein,
      totalCarbs: totalCarbs,
      totalFat: totalFat,
      totalFiber: totalFiber,
      goals: goals,
      meals: meals,
    );
  }

  NutritionSummary copyWith({
    DateTime? date,
    double? totalCalories,
    double? totalProtein,
    double? totalCarbs,
    double? totalFat,
    double? totalFiber,
    NutritionGoals? goals,
    Map<NutritionMealType, List<NutritionDiaryEntry>>? meals,
  }) {
    return NutritionSummary(
      date: date ?? this.date,
      totalCalories: totalCalories ?? this.totalCalories,
      totalProtein: totalProtein ?? this.totalProtein,
      totalCarbs: totalCarbs ?? this.totalCarbs,
      totalFat: totalFat ?? this.totalFat,
      totalFiber: totalFiber ?? this.totalFiber,
      goals: goals ?? this.goals,
      meals: meals ?? this.meals,
    );
  }
}

class NutritionScanTimings {
  final int? uploadToBackendMs;
  final int? uploadToStorageMs;
  final int? aiMs;
  final int? responseBuildMs;

  const NutritionScanTimings({
    this.uploadToBackendMs,
    this.uploadToStorageMs,
    this.aiMs,
    this.responseBuildMs,
  });

  factory NutritionScanTimings.fromJson(Map<String, dynamic> json) {
    return NutritionScanTimings(
      uploadToBackendMs: (json['upload_to_backend_ms'] as num?)?.toInt() ??
          (json['uploadToBackendMs'] as num?)?.toInt(),
      uploadToStorageMs: (json['upload_to_storage_ms'] as num?)?.toInt() ??
          (json['uploadToStorageMs'] as num?)?.toInt(),
      aiMs: (json['ai_ms'] as num?)?.toInt() ??
          (json['aiMs'] as num?)?.toInt(),
      responseBuildMs: (json['response_build_ms'] as num?)?.toInt() ??
          (json['responseBuildMs'] as num?)?.toInt(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'upload_to_backend_ms': uploadToBackendMs,
      'upload_to_storage_ms': uploadToStorageMs,
      'ai_ms': aiMs,
      'response_build_ms': responseBuildMs,
    };
  }
}

class NutritionScanResult {
  final List<NutritionFoodItem> items;
  final NutritionFoodItem? total;
  final String? filename;
  final String? contentType;
  final int? sizeBytes;
  final String? imageUrl;
  final String? errorCode;
  final String? message;
  final NutritionScanTimings? timings;

  const NutritionScanResult({
    required this.items,
    this.total,
    this.filename,
    this.contentType,
    this.sizeBytes,
    this.imageUrl,
    this.errorCode,
    this.message,
    this.timings,
  });

  factory NutritionScanResult.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final items = rawItems is List
        ? rawItems
            .whereType<Map>()
            .map((item) => NutritionFoodItem.fromJson(Map<String, dynamic>.from(item)))
            .toList()
        : <NutritionFoodItem>[];

    return NutritionScanResult(
      items: items,
      total: json['total'] is Map
          ? NutritionFoodItem.fromJson(
              Map<String, dynamic>.from(json['total'] as Map)..['name'] = 'Total',
            )
          : null,
      filename: _stringOrNull(json['filename']),
      contentType: _stringOrNull(json['content_type']),
      sizeBytes: (json['size_bytes'] as num?)?.toInt(),
      imageUrl: _stringOrNull(json['image_url']),
      errorCode: _stringOrNull(json['error']),
      message: _stringOrNull(json['message']),
      timings: json['timings'] is Map
          ? NutritionScanTimings.fromJson(Map<String, dynamic>.from(json['timings'] as Map))
          : null,
    );
  }

  bool get isFood => errorCode == null && items.isNotEmpty;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'items': items.map((e) => e.toApiJson()).toList(),
      if (total != null) 'total': total!.toApiJson(),
      if (filename != null) 'filename': filename,
      if (contentType != null) 'content_type': contentType,
      if (sizeBytes != null) 'size_bytes': sizeBytes,
      if (imageUrl != null) 'image_url': imageUrl,
      if (errorCode != null) 'error': errorCode,
      if (message != null) 'message': message,
    };
  }
}

String _stringValue(dynamic value, {String fallback = ''}) {
  final text = value?.toString().trim();
  if (text == null || text.isEmpty || text == 'null') {
    return fallback;
  }
  return text;
}

String? _stringOrNull(dynamic value) {
  final text = value?.toString().trim();
  if (text == null || text.isEmpty || text == 'null') {
    return null;
  }
  return text;
}

double _numValue(dynamic value, {double fallback = 0}) {
  if (value is num) return value.toDouble();
  final parsed = double.tryParse(value?.toString() ?? '');
  return parsed ?? fallback;
}

double? _nullableNumValue(dynamic value) {
  if (value == null) return null;
  if (value is num) return value.toDouble();
  final text = value.toString().trim();
  if (text.isEmpty || text == 'null') return null;
  return double.tryParse(text);
}

DateTime? _dateValue(dynamic value) {
  final text = _stringOrNull(value);
  if (text == null) return null;
  return DateTime.tryParse(text);
}

num _normalizedNumber(double value) {
  final rounded = value.roundToDouble();
  if ((value - rounded).abs() < 0.001) {
    return rounded.toInt();
  }
  return double.parse(value.toStringAsFixed(1));
}

String? _resolveMealMediaUrl(dynamic raw) {
  final text = _stringOrNull(raw);
  if (text == null) return null;
  if (text.startsWith('/api/')) {
    final base = ApiConstants.apiBaseUrl.replaceAll(RegExp(r'/+$'), '');
    return '$base$text';
  }
  return ApiConstants.normalizeMediaUrl(text);
}

class NutritionMealChallengeSlot {
  final String challengeId;
  final String activityDate;
  final String activityCode;
  final String status;
  final String sourceType;

  const NutritionMealChallengeSlot({
    required this.challengeId,
    required this.activityDate,
    required this.activityCode,
    required this.status,
    required this.sourceType,
  });

  factory NutritionMealChallengeSlot.fromJson(Map<String, dynamic> json) {
    return NutritionMealChallengeSlot(
      challengeId: _stringValue(json['challenge_id']),
      activityDate: _stringValue(json['activity_date']),
      activityCode: _stringValue(json['activity_code']),
      status: _stringValue(json['status'], fallback: 'PENDING').toUpperCase(),
      sourceType: _stringValue(json['source_type']).toUpperCase(),
    );
  }
}

class NutritionMealRewardClaim {
  final String claimId;
  final String challengeId;
  final String rewardCode;
  final String claimKey;
  final int coinsAwarded;
  final int xpAwarded;
  final int reversedCoins;
  final int reversedXp;
  final String reversalStatus;
  final DateTime? awardedAt;

  const NutritionMealRewardClaim({
    required this.claimId,
    required this.challengeId,
    required this.rewardCode,
    required this.claimKey,
    required this.coinsAwarded,
    required this.xpAwarded,
    this.reversedCoins = 0,
    this.reversedXp = 0,
    this.reversalStatus = 'NONE',
    this.awardedAt,
  });

  bool get isReversed =>
      reversalStatus == 'REVERSED' || reversalStatus == 'PARTIAL';
  int get netCoins => (coinsAwarded - reversedCoins).clamp(0, coinsAwarded);
  int get netXp => (xpAwarded - reversedXp).clamp(0, xpAwarded);
  bool get isSelfieClaim => claimKey.contains(':selfie:');

  factory NutritionMealRewardClaim.fromJson(Map<String, dynamic> json) {
    return NutritionMealRewardClaim(
      claimId: _stringValue(json['claim_id']),
      challengeId: _stringValue(json['challenge_id']),
      rewardCode: _stringValue(json['reward_code']),
      claimKey: _stringValue(json['claim_key']),
      coinsAwarded: _numValue(json['coins_awarded']).round(),
      xpAwarded: _numValue(json['xp_awarded']).round(),
      reversedCoins: _numValue(json['reversed_coins']).round(),
      reversedXp: _numValue(json['reversed_xp']).round(),
      reversalStatus:
          _stringValue(json['reversal_status'], fallback: 'NONE').toUpperCase(),
      awardedAt: _dateValue(json['awarded_at']),
    );
  }
}

class NutritionMealTotals {
  final double calories;
  final double protein;
  final double carbs;
  final double fat;
  final double fiber;

  const NutritionMealTotals({
    required this.calories,
    required this.protein,
    required this.carbs,
    required this.fat,
    required this.fiber,
  });

  factory NutritionMealTotals.fromJson(Map<String, dynamic> json) {
    return NutritionMealTotals(
      calories: _numValue(json['calories']),
      protein: _numValue(json['protein']),
      carbs: _numValue(json['carbs']),
      fat: _numValue(json['fat']),
      fiber: _numValue(json['fiber']),
    );
  }

  factory NutritionMealTotals.fromItems(List<NutritionFoodItem> items) {
    double c = 0, p = 0, cb = 0, f = 0, fb = 0;
    for (final item in items) {
      c += item.calories;
      p += item.protein;
      cb += item.carbs;
      f += item.fat;
      fb += item.fiber;
    }
    return NutritionMealTotals(
      calories: c,
      protein: p,
      carbs: cb,
      fat: f,
      fiber: fb,
    );
  }
}

class NutritionMealReceipt {
  final String mealId;
  final String? clientKey;
  final String date;
  final String? challengeDate;
  final NutritionMealType mealType;
  final String? inferenceId;
  final String? imageUrl;
  final String? selfieUrl;
  final String? storyId;
  final String postStatus;
  final List<NutritionFoodItem> items;
  final NutritionMealTotals totals;
  final List<NutritionMealChallengeSlot> challengeSlots;
  final List<NutritionMealRewardClaim> rewardClaims;
  final List<Map<String, dynamic>> progressChanges;
  final bool isPendingSync;

  const NutritionMealReceipt({
    required this.mealId,
    this.clientKey,
    required this.date,
    this.challengeDate,
    required this.mealType,
    this.inferenceId,
    this.imageUrl,
    this.selfieUrl,
    this.storyId,
    this.postStatus = 'unposted',
    required this.items,
    required this.totals,
    this.challengeSlots = const [],
    this.rewardClaims = const [],
    this.progressChanges = const [],
    this.isPendingSync = false,
  });

  int get netSilverAwarded =>
      rewardClaims.fold<int>(0, (sum, c) => sum + c.netCoins);
  int get netXpAwarded =>
      rewardClaims.fold<int>(0, (sum, c) => sum + c.netXp);
  bool get isPosted => postStatus == 'posted' && storyId != null;

  String get combinedFoodName => items.isEmpty
      ? 'Meal'
      : items.map((e) => e.name).join(', ');

  factory NutritionMealReceipt.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final items = rawItems is List
        ? rawItems
            .whereType<Map>()
            .map((e) => NutritionFoodItem.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : const <NutritionFoodItem>[];
    final rawSlots = json['challenge_slots'];
    final slots = rawSlots is List
        ? rawSlots
            .whereType<Map>()
            .map((e) => NutritionMealChallengeSlot.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : const <NutritionMealChallengeSlot>[];
    final rawClaims = json['reward_claims'];
    final claims = rawClaims is List
        ? rawClaims
            .whereType<Map>()
            .map((e) => NutritionMealRewardClaim.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : const <NutritionMealRewardClaim>[];
    final rawChanges = json['progress_changes'];
    final changes = rawChanges is List
        ? rawChanges
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList()
        : const <Map<String, dynamic>>[];

    return NutritionMealReceipt(
      mealId: _stringValue(json['meal_id']),
      clientKey: _stringOrNull(json['client_key']),
      date: _stringValue(json['date']),
      challengeDate: _stringOrNull(json['challenge_date']),
      mealType: nutritionMealTypeFromValue(_stringOrNull(json['meal_type'])),
      inferenceId: _stringOrNull(json['inference_id']),
      imageUrl: _resolveMealMediaUrl(json['image_url']),
      selfieUrl: _resolveMealMediaUrl(json['selfie_url']),
      storyId: _stringOrNull(json['story_id']),
      postStatus: _stringValue(json['post_status'], fallback: 'unposted').toLowerCase(),
      items: items,
      totals: json['totals'] is Map
          ? NutritionMealTotals.fromJson(Map<String, dynamic>.from(json['totals'] as Map))
          : NutritionMealTotals.fromItems(items),
      challengeSlots: slots,
      rewardClaims: claims,
      progressChanges: changes,
      isPendingSync: json['is_pending_sync'] == true,
    );
  }
}

class NutritionMealHistoryPage {
  final List<NutritionMealReceipt> meals;
  final int page;
  final bool hasMore;

  const NutritionMealHistoryPage({
    required this.meals,
    required this.page,
    required this.hasMore,
  });

  factory NutritionMealHistoryPage.fromJson(Map<String, dynamic> json) {
    final rawMeals = json['meals'];
    final meals = rawMeals is List
        ? rawMeals
            .whereType<Map>()
            .map((e) => NutritionMealReceipt.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : const <NutritionMealReceipt>[];
    return NutritionMealHistoryPage(
      meals: meals,
      page: (_numValue(json['page'], fallback: 1)).round(),
      hasMore: json['has_more'] == true,
    );
  }
}

/// Formats backend Silver & XP using currency v10 (1,000 Silver = 1 Gold; XP independent).
String formatKlikReward({
  required int totalSilver,
  required int xp,
  int silverPerGold = 1000,
}) {
  final parts = <String>[];
  if (totalSilver > 0) {
    final gold = silverPerGold > 0 ? totalSilver ~/ silverPerGold : 0;
    final silver = silverPerGold > 0 ? totalSilver % silverPerGold : totalSilver;
    if (gold > 0 && silver > 0) {
      parts.add('$gold Gold $silver Silver');
    } else if (gold > 0) {
      parts.add('$gold HT Gold ${gold == 1 ? 'Coin' : 'Coins'}');
    } else {
      parts.add('$silver Silver');
    }
  }
  if (xp > 0) {
    parts.add('$xp XP');
  }
  return parts.join(' · ');
}
