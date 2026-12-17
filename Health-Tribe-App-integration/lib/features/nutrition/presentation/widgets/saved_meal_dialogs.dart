import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/models/saved_meal_model.dart';
import 'package:health_tribe_app/core/services/klik/klik_ai_contracts.dart';
import 'package:health_tribe_app/core/services/klik/klik_session_guard.dart';
import 'package:health_tribe_app/core/services/klik/saved_meals_service.dart';

/// Shared dialogs for saving, editing, and portion-adjusting before
/// tracking a [SavedMeal] across KliK surfaces.
class SavedMealDialogs {
  const SavedMealDialogs._();

  /// Prompts the user for a friendly meal name and saves [items] under the
  /// authenticated account without altering any existing diary record.
  static Future<SavedMeal?> showSaveAsMealDialog(
    BuildContext context, {
    required List<NutritionFoodItem> items,
    required NutritionMealType defaultMealType,
    String? suggestedName,
    String? imageRef,
    String? accountId,
    NutritionValueSource valueSource = NutritionValueSource.userConfirmed,
  }) async {
    final resolvedAccount =
        accountId?.trim() ?? KlikSessionGuard.capture().accountId?.trim();
    if (resolvedAccount == null || resolvedAccount.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please sign in to save meals.')),
      );
      return null;
    }

    final defaultName = (suggestedName != null && suggestedName.trim().isNotEmpty)
        ? suggestedName.trim()
        : items.map((e) => e.name).take(3).join(' + ');

    return showDialog<SavedMeal>(
      context: context,
      builder: (dialogCtx) => _SaveMealDialog(
        resolvedAccount: resolvedAccount,
        items: items,
        defaultMealType: defaultMealType,
        defaultName: defaultName,
        valueSource: valueSource,
        imageRef: imageRef,
      ),
    );
  }

  /// Opens an edit modal for an existing [SavedMeal] (name, category, portion scale).
  static Future<SavedMeal?> showEditSavedMealDialog(
    BuildContext context, {
    required SavedMeal meal,
  }) {
    return showDialog<SavedMeal>(
      context: context,
      builder: (dialogCtx) => _EditSavedMealDialog(meal: meal),
    );
  }

  /// Shows explicit user confirmation & portion adjustment sheet before
  /// tracking a [SavedMeal] into today's diary.
  static Future<bool> showTrackSavedMealSheet(
    BuildContext context, {
    required SavedMeal meal,
    NutritionMealType? initialMealType,
  }) async {
    var selectedType = initialMealType ?? meal.defaultMealType;
    double multiplier = 1.0;
    bool isSaving = false;
    final stableSubmissionId = SavedMealsService.newSubmissionId(meal.id);

    final logged = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final previewItems = meal.scaledItems(multiplier);
            final previewTotals = SavedMeal(
              id: meal.id,
              accountId: meal.accountId,
              name: meal.name,
              items: previewItems,
              defaultMealType: selectedType,
              valueSource: meal.valueSource,
              createdAt: meal.createdAt,
              updatedAt: meal.updatedAt,
            ).totals;

            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Track "${meal.name}"',
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${previewTotals.calories.round()} kcal • P ${previewTotals.protein.round()}g • C ${previewTotals.carbs.round()}g • F ${previewTotals.fat.round()}g • Fib ${previewTotals.fiber.round()}g',
                      style: const TextStyle(
                        color: Color(0xFF64748B),
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Portion',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: SegmentedButton<double>(
                                segments: const [
                                  ButtonSegment(value: 0.5, label: Text('0.5x')),
                                  ButtonSegment(value: 1.0, label: Text('1x')),
                                  ButtonSegment(value: 1.5, label: Text('1.5x')),
                                  ButtonSegment(value: 2.0, label: Text('2x')),
                                ],
                                selected: {multiplier},
                                onSelectionChanged: (set) {
                                  setSheetState(() => multiplier = set.first);
                                },
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      children: NutritionMealType.values
                          .map(
                            (m) => ChoiceChip(
                              label: Text(m.label),
                              selected: selectedType == m,
                              onSelected: (_) =>
                                  setSheetState(() => selectedType = m),
                            ),
                          )
                          .toList(),
                    ),
                    const SizedBox(height: 18),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF14AE5C),
                        minimumSize: const Size.fromHeight(48),
                      ),
                      onPressed: isSaving
                          ? null
                          : () async {
                              setSheetState(() => isSaving = true);
                              HapticFeedback.mediumImpact();
                              try {
                                await SavedMealsService.trackSavedMeal(
                                  meal: meal,
                                  userConfirmed: true,
                                  mealTypeOverride: selectedType,
                                  portionMultiplier: multiplier,
                                  clientSubmissionId: stableSubmissionId,
                                );
                                if (sheetCtx.mounted) {
                                  Navigator.of(sheetCtx).pop(true);
                                }
                              } catch (e) {
                                setSheetState(() => isSaving = false);
                                if (sheetCtx.mounted) {
                                  ScaffoldMessenger.of(sheetCtx).showSnackBar(
                                    SnackBar(
                                      content: Text('Could not track meal: $e'),
                                    ),
                                  );
                                }
                              }
                            },
                      child: isSaving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Text('Confirm & Log Meal'),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    return logged == true;
  }
}

class _SaveMealDialog extends StatefulWidget {
  const _SaveMealDialog({
    required this.resolvedAccount,
    required this.items,
    required this.defaultMealType,
    required this.defaultName,
    required this.valueSource,
    this.imageRef,
  });

  final String resolvedAccount;
  final List<NutritionFoodItem> items;
  final NutritionMealType defaultMealType;
  final String defaultName;
  final NutritionValueSource valueSource;
  final String? imageRef;

  @override
  State<_SaveMealDialog> createState() => _SaveMealDialogState();
}

class _SaveMealDialogState extends State<_SaveMealDialog> {
  late final TextEditingController _nameCtrl;
  late NutritionMealType _selectedType;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.defaultName);
    _selectedType = widget.defaultMealType;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: const Text(
        'Save as meal',
        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _nameCtrl,
              maxLength: 80,
              decoration: InputDecoration(
                labelText: 'Meal name',
                hintText: 'e.g. Morning Coffee & Eggs',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<NutritionMealType>(
              initialValue: _selectedType,
              decoration: InputDecoration(
                labelText: 'Meal category',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              items: NutritionMealType.values
                  .map((m) => DropdownMenuItem(value: m, child: Text(m.label)))
                  .toList(),
              onChanged: (val) {
                if (val != null) setState(() => _selectedType = val);
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Not now'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF14AE5C),
          ),
          onPressed: _saving
              ? null
              : () async {
                  final cleanName = _nameCtrl.text.trim();
                  if (cleanName.isEmpty) return;
                  setState(() => _saving = true);
                  final result = await SavedMealsService.saveMeal(
                    accountId: widget.resolvedAccount,
                    name: cleanName,
                    items: widget.items,
                    defaultMealType: _selectedType,
                    valueSource: widget.valueSource,
                    imageRef: widget.imageRef,
                  );
                  if (mounted) {
                    Navigator.of(context).pop(result);
                  }
                },
          child: const Text('Save meal'),
        ),
      ],
    );
  }
}

class _EditSavedMealDialog extends StatefulWidget {
  const _EditSavedMealDialog({required this.meal});
  final SavedMeal meal;

  @override
  State<_EditSavedMealDialog> createState() => _EditSavedMealDialogState();
}

class _EditSavedMealDialogState extends State<_EditSavedMealDialog> {
  late final TextEditingController _nameCtrl;
  late NutritionMealType _selectedType;
  double _scale = 1.0;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.meal.name);
    _selectedType = widget.meal.defaultMealType;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scaled = widget.meal.scaledItems(_scale);
    final totals = SavedMeal(
      id: widget.meal.id,
      accountId: widget.meal.accountId,
      name: _nameCtrl.text.trim().isEmpty
          ? widget.meal.name
          : _nameCtrl.text.trim(),
      items: scaled,
      defaultMealType: _selectedType,
      valueSource: widget.meal.valueSource,
      createdAt: widget.meal.createdAt,
      updatedAt: widget.meal.updatedAt,
    ).totals;

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: const Text(
        'Edit saved meal',
        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _nameCtrl,
              maxLength: 80,
              decoration: InputDecoration(
                labelText: 'Meal name',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<NutritionMealType>(
              initialValue: _selectedType,
              decoration: InputDecoration(
                labelText: 'Default category',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              items: NutritionMealType.values
                  .map((m) => DropdownMenuItem(value: m, child: Text(m.label)))
                  .toList(),
              onChanged: (val) {
                if (val != null) setState(() => _selectedType = val);
              },
            ),
            const SizedBox(height: 12),
            Text(
              'Portion scale: ${_scale.toStringAsFixed(2)}x (${totals.calories.round()} kcal)',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            Slider(
              value: _scale,
              min: 0.5,
              max: 2.0,
              divisions: 6,
              activeColor: const Color(0xFF14AE5C),
              onChanged: (v) => setState(() => _scale = v),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF14AE5C),
          ),
          onPressed: () async {
            final result = await SavedMealsService.updateSavedMeal(
              accountId: widget.meal.accountId,
              mealId: widget.meal.id,
              name: _nameCtrl.text.trim(),
              items: widget.meal.scaledItems(_scale),
              defaultMealType: _selectedType,
            );
            if (mounted) {
              Navigator.of(context).pop(result);
            }
          },
          child: const Text('Save changes'),
        ),
      ],
    );
  }
}
