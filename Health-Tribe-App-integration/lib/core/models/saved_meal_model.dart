import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/services/klik/klik_ai_contracts.dart';
import 'package:health_tribe_app/core/services/klik/klik_prompt_optimizer.dart';

/// User-owned reusable meal template built from confirmed KliK diary items.
class SavedMeal {
  const SavedMeal({
    required this.id,
    required this.accountId,
    required this.name,
    required this.items,
    required this.defaultMealType,
    required this.valueSource,
    required this.createdAt,
    required this.updatedAt,
    this.lastUsedAt,
    this.usageCount = 0,
    this.imageRef,
  });

  final String id;
  final String accountId;
  final String name;
  final List<NutritionFoodItem> items;
  final NutritionMealType defaultMealType;
  final NutritionValueSource valueSource;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? lastUsedAt;
  final int usageCount;
  final String? imageRef;

  /// Deterministic macro totals calculated from [items].
  NutritionFoodItem get totals =>
      NutritionTotalCalculator.sumItems(items, label: name);

  /// Returns a scaled copy of [items] when the user modifies portions before
  /// tracking without mutating the saved template itself.
  List<NutritionFoodItem> scaledItems(double portionMultiplier) {
    if ((portionMultiplier - 1.0).abs() < 0.001) return items;
    return items
        .map(
          (item) => NutritionTotalCalculator.scaleItem(
            item,
            multiplier: portionMultiplier,
          ),
        )
        .toList(growable: false);
  }

  SavedMeal copyWith({
    String? id,
    String? accountId,
    String? name,
    List<NutritionFoodItem>? items,
    NutritionMealType? defaultMealType,
    NutritionValueSource? valueSource,
    DateTime? createdAt,
    DateTime? updatedAt,
    DateTime? lastUsedAt,
    int? usageCount,
    String? imageRef,
  }) {
    return SavedMeal(
      id: id ?? this.id,
      accountId: accountId ?? this.accountId,
      name: name ?? this.name,
      items: items ?? this.items,
      defaultMealType: defaultMealType ?? this.defaultMealType,
      valueSource: valueSource ?? this.valueSource,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      lastUsedAt: lastUsedAt ?? this.lastUsedAt,
      usageCount: usageCount ?? this.usageCount,
      imageRef: imageRef ?? this.imageRef,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'account_id': accountId,
    'name': name,
    'items': items.map((e) => e.toApiJson()).toList(),
    'default_meal_type': defaultMealType.apiValue,
    'value_source': valueSource.wireValue,
    'created_at': createdAt.toUtc().toIso8601String(),
    'updated_at': updatedAt.toUtc().toIso8601String(),
    if (lastUsedAt != null) 'last_used_at': lastUsedAt!.toUtc().toIso8601String(),
    'usage_count': usageCount,
    if (imageRef != null && imageRef!.trim().isNotEmpty) 'image_ref': imageRef,
  };

  factory SavedMeal.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final parsedItems = rawItems is List
        ? rawItems
              .whereType<Map>()
              .map(
                (e) => NutritionFoodItem.fromJson(Map<String, dynamic>.from(e)),
              )
              .toList()
        : <NutritionFoodItem>[];

    final sourceWire = json['value_source']?.toString();
    final valueSource = NutritionValueSource.values.firstWhere(
      (v) => v.wireValue == sourceWire,
      orElse: () => NutritionValueSource.userConfirmed,
    );

    return SavedMeal(
      id: (json['id'] ?? '').toString(),
      accountId: (json['account_id'] ?? '').toString(),
      name: (json['name'] ?? 'Saved Meal').toString(),
      items: parsedItems,
      defaultMealType: nutritionMealTypeFromValue(
        json['default_meal_type']?.toString(),
      ),
      valueSource: valueSource,
      createdAt:
          DateTime.tryParse((json['created_at'] ?? '').toString()) ??
          DateTime.now().toUtc(),
      updatedAt:
          DateTime.tryParse((json['updated_at'] ?? '').toString()) ??
          DateTime.now().toUtc(),
      lastUsedAt: json['last_used_at'] != null
          ? DateTime.tryParse(json['last_used_at'].toString())
          : null,
      usageCount: (json['usage_count'] as num?)?.toInt() ?? 0,
      imageRef: json['image_ref']?.toString(),
    );
  }
}
