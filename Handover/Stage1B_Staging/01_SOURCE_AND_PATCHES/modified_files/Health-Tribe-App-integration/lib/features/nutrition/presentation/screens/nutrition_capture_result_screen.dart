import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:uuid/uuid.dart';

import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/services/klik/klik_session_guard.dart';
import 'package:health_tribe_app/core/services/nutrition_service.dart';
import 'package:health_tribe_app/core/services/story_media_pipeline.dart';
import 'package:health_tribe_app/features/challenges/domain/models/challenge_task_config.dart';
import 'package:health_tribe_app/features/challenges/models/challenge_model.dart';
import 'package:health_tribe_app/features/challenges/providers/challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/services/official_challenges_service.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/voice_logging_sheet.dart';
import 'package:health_tribe_app/features/nutrition/presentation/utils/meal_mutation_refresh.dart';
import 'package:health_tribe_app/features/nutrition/presentation/widgets/meal_share_sheet.dart';
import 'package:health_tribe_app/features/nutrition/presentation/widgets/saved_meal_dialogs.dart';

class ScannedFoodDisplay {
  final String name;
  final String serving;
  final String icon;
  final int calories;
  final int protein;
  final int carbs;
  final int fat;
  final int fiber;

  const ScannedFoodDisplay({
    required this.name,
    required this.serving,
    required this.icon,
    required this.calories,
    required this.protein,
    required this.carbs,
    required this.fat,
    required this.fiber,
  });
}

class NutritionCaptureResultScreen extends ConsumerStatefulWidget {
  final File imageFile;
  final ScannedFoodDisplay displayFood;
  final NutritionScanResult scanResult;
  final String? sessionId;
  final String? inferenceId;
  final String? eventId;
  final NutritionMealType? initialMealType;
  final bool returnOnMealLogged;
  final String? activeChallengeId;
  final void Function(NutritionMealReceipt receipt)? onMealSaved;

  const NutritionCaptureResultScreen({
    super.key,
    required this.imageFile,
    required this.displayFood,
    required this.scanResult,
    this.sessionId,
    this.inferenceId,
    this.eventId,
    this.initialMealType,
    this.returnOnMealLogged = false,
    this.activeChallengeId,
    this.onMealSaved,
  });

  @override
  ConsumerState<NutritionCaptureResultScreen> createState() =>
      _NutritionCaptureResultScreenState();
}

class _NutritionCaptureResultScreenState
    extends ConsumerState<NutritionCaptureResultScreen> {
  bool _isLogged = false;
  bool _savedAsRegularMeal = false;
  bool _dismissedSaveMealPrompt = false;
  NutritionMealReceipt? _savedMealReceipt;
  bool _isSubmittingDiary = false;
  bool _isCorrecting = false;
  String? _currentSessionId;
  String? _currentInferenceId;
  String? _currentEventId;
  String? _currentImageUrl;
  late NutritionMealType _selectedMeal;
  double _currentSheetSize = 0.60;
  List<NutritionFoodItem> _items = [];
  DateTime? _frozenSaveDate;
  String? _clientKey;
  String? _saveGroupId;
  List<String>? _stableEntryIds;
  final GlobalKey _shareSnapshotKey = GlobalKey();
  Offset _macroPanOffset = Offset.zero;

  static NutritionMealType _inferMealTypeFromTime(DateTime now) {
    final minutes = now.hour * 60 + now.minute;
    if (minutes >= 5 * 60 && minutes < 11 * 60 + 30) {
      return NutritionMealType.breakfast;
    }
    if (minutes >= 11 * 60 + 30 && minutes < 16 * 60 + 30) {
      return NutritionMealType.lunch;
    }
    if (minutes >= 16 * 60 + 30 && minutes < 23 * 60) {
      return NutritionMealType.dinner;
    }
    return NutritionMealType.snacks;
  }

  @override
  void initState() {
    super.initState();
    _selectedMeal = widget.initialMealType ?? _inferMealTypeFromTime(DateTime.now());
    _currentSessionId = widget.sessionId;
    _currentInferenceId = widget.inferenceId;
    _currentEventId = widget.eventId;
    _currentImageUrl = widget.scanResult.imageUrl;

    // Copy scanned items
    _items = List.from(widget.scanResult.items);
    if (_items.isEmpty) {
      _items.add(
        NutritionFoodItem(
          name: widget.displayFood.name,
          calories: widget.displayFood.calories.toDouble(),
          protein: widget.displayFood.protein.toDouble(),
          carbs: widget.displayFood.carbs.toDouble(),
          fat: widget.displayFood.fat.toDouble(),
          fiber: widget.displayFood.fiber.toDouble(),
          icon: widget.displayFood.icon,
          servingDescription: widget.displayFood.serving,
        ),
      );
    }
  }

  @override
  void dispose() {
    super.dispose();
  }

  Map<String, dynamic> _parseServing(String? servingDesc) {
    if (servingDesc == null || servingDesc.isEmpty) {
      return {'quantity': 1.0, 'unit': 'serving'};
    }
    final regExp = RegExp(r'^([\d\.]+)\s*(.*)$');
    final match = regExp.firstMatch(servingDesc.trim());
    if (match != null) {
      final qty = double.tryParse(match.group(1) ?? '') ?? 1.0;
      final unit = match.group(2)?.trim() ?? 'serving';
      return {'quantity': qty, 'unit': unit.isEmpty ? 'serving' : unit};
    }
    return {'quantity': 1.0, 'unit': servingDesc};
  }

  void _deleteItem(int index) {
    setState(() {
      _items.removeAt(index);
    });
  }

  void _showAddEditItemDialog({int? index}) {
    final isEditing = index != null;
    final item = isEditing ? _items[index] : null;

    final nameController = TextEditingController(text: item?.name ?? '');

    double initialQty = 1.0;
    String initialUnit = 'serving';
    if (isEditing && item != null) {
      if (item.quantity != null && item.quantity! > 0) {
        initialQty = item.quantity!;
      }
      if (item.unit != null && item.unit!.trim().isNotEmpty) {
        initialUnit = item.unit!.trim();
      } else if (item.servingDescription != null) {
        final parsed = _parseServing(item.servingDescription);
        initialQty = parsed['quantity'];
        initialUnit = parsed['unit'];
      }
    }

    final qtyController = TextEditingController(
      text: initialQty == initialQty.toInt()
          ? initialQty.toInt().toString()
          : initialQty.toString(),
    );

    String selectedUnit = initialUnit;

    final calController = TextEditingController(
      text: item?.calories.round().toString() ?? '100',
    );
    final proController = TextEditingController(
      text: item?.protein.round().toString() ?? '0',
    );
    final carbController = TextEditingController(
      text: item?.carbs.round().toString() ?? '0',
    );
    final fatController = TextEditingController(
      text: item?.fat.round().toString() ?? '0',
    );
    final fibController = TextEditingController(
      text: item?.fiber.round().toString() ?? '0',
    );

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
              title: Text(
                isEditing ? 'Edit Item' : 'Add Item Manually',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                ),
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nameController,
                      decoration: const InputDecoration(
                        labelText: 'Food Name',
                        hintText: 'e.g. Apple',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.all(Radius.circular(12)),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: qtyController,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Quantity',
                              hintText: '1.0',
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.all(
                                  Radius.circular(12),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            value:
                                [
                                  'serving',
                                  'grams',
                                  'ml',
                                  'cup',
                                  'oz',
                                ].contains(selectedUnit)
                                ? selectedUnit
                                : 'serving',
                            decoration: const InputDecoration(
                              labelText: 'Unit',
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.all(
                                  Radius.circular(12),
                                ),
                              ),
                            ),
                            items: const [
                              DropdownMenuItem(
                                value: 'serving',
                                child: Text('serving'),
                              ),
                              DropdownMenuItem(
                                value: 'grams',
                                child: Text('grams'),
                              ),
                              DropdownMenuItem(value: 'ml', child: Text('ml')),
                              DropdownMenuItem(
                                value: 'cup',
                                child: Text('cup'),
                              ),
                              DropdownMenuItem(value: 'oz', child: Text('oz')),
                            ],
                            onChanged: (val) {
                              if (val != null) {
                                setDialogState(() {
                                  selectedUnit = val;
                                });
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Nutrition Info (Optional)',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: Colors.black54,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: calController,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Calories',
                              suffixText: 'kcal',
                              contentPadding: EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.all(
                                  Radius.circular(10),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: proController,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Protein',
                              suffixText: 'g',
                              contentPadding: EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.all(
                                  Radius.circular(10),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: carbController,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Carbs',
                              suffixText: 'g',
                              contentPadding: EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.all(
                                  Radius.circular(10),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: fatController,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Fat',
                              suffixText: 'g',
                              contentPadding: EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.all(
                                  Radius.circular(10),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: fibController,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Fiber',
                              suffixText: 'g',
                              contentPadding: EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.all(
                                  Radius.circular(10),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const Expanded(child: SizedBox()),
                      ],
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text(
                    'Cancel',
                    style: TextStyle(color: Colors.grey),
                  ),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF14AE5C),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: () {
                    final name = nameController.text.trim();
                    if (name.isEmpty) return;

                    final qty = double.tryParse(qtyController.text) ?? 1.0;
                    final calories = double.tryParse(calController.text) ?? 0.0;
                    final protein = double.tryParse(proController.text) ?? 0.0;
                    final carbs = double.tryParse(carbController.text) ?? 0.0;
                    final fat = double.tryParse(fatController.text) ?? 0.0;
                    final fiber = double.tryParse(fibController.text) ?? 0.0;

                    final updatedItem = NutritionFoodItem(
                      id: item?.id,
                      name: name,
                      calories: calories,
                      protein: protein,
                      carbs: carbs,
                      fat: fat,
                      fiber: fiber,
                      quantity: qty > 0 ? qty : null,
                      unit: selectedUnit,
                      servingDescription: '${_formatQty(qty)} $selectedUnit',
                      icon: item?.icon ?? '\u{1F34E}',
                      source: item?.source,
                    );

                    setState(() {
                      if (isEditing) {
                        _items[index] = updatedItem;
                      } else {
                        _items.add(updatedItem);
                      }
                    });

                    Navigator.pop(context);
                  },
                  child: Text(
                    isEditing ? 'Save' : 'Add',
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  String get _combinedFoodName {
    if (_items.isEmpty) return 'No items';
    final names = _items
        .map((item) => item.name.trim())
        .where((name) => name.isNotEmpty)
        .toList();
    if (names.length > 1) {
      final last = names.removeLast();
      return '${names.join(", ")} & $last';
    } else if (names.isNotEmpty) {
      return names.first;
    }
    return 'Scanned Meal';
  }

  String get _servingText {
    if (_items.isEmpty) return '1 serving';
    final desc = _items.first.servingDescription;
    if (desc != null && desc.trim().isNotEmpty) {
      return desc.trim();
    }
    return '1 serving';
  }

  String _formatQty(double q) {
    if (q == q.toInt()) return q.toInt().toString();
    return q.toStringAsFixed(1);
  }

  void _showServingAdjusterSheet() {
    if (_items.isEmpty) return;

    final firstItem = _items.first;
    final parsed = _parseServing(firstItem.servingDescription);
    double currentQty = firstItem.quantity != null && firstItem.quantity! > 0
        ? firstItem.quantity!
        : (parsed['quantity'] as num).toDouble();
    String unit = (firstItem.unit != null && firstItem.unit!.trim().isNotEmpty)
        ? firstItem.unit!.trim()
        : ((parsed['unit'] as String?) ?? 'serving');
    if (currentQty <= 0) currentQty = 1.0;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            void updateQuantity(double newQty) {
              if (newQty <= 0.05 || (newQty - currentQty).abs() < 0.001) return;
              HapticFeedback.selectionClick();
              final ratio = newQty / currentQty;
              setState(() {
                for (int i = 0; i < _items.length; i++) {
                  final item = _items[i];
                  _items[i] = NutritionFoodItem(
                    id: item.id,
                    name: item.name,
                    calories: (item.calories * ratio),
                    protein: (item.protein * ratio),
                    carbs: (item.carbs * ratio),
                    fat: (item.fat * ratio),
                    fiber: (item.fiber * ratio),
                    quantity: newQty > 0 ? newQty : null,
                    unit: unit,
                    servingDescription: '${_formatQty(newQty)} $unit',
                    icon: item.icon,
                    source: item.source,
                  );
                }
              });
              setSheetState(() {
                currentQty = newQty;
              });
            }

            return Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.grey[300],
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Adjust Serving Size',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF1E293B),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Calories and macros will update automatically.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        onPressed: currentQty > 0.5
                            ? () => updateQuantity(currentQty - 0.5)
                            : null,
                        icon: const Icon(
                          Icons.remove_circle_outline,
                          size: 32,
                          color: Color(0xFF14AE5C),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Text(
                          '${_formatQty(currentQty)} $unit',
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF1E293B),
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => updateQuantity(currentQty + 0.5),
                        icon: const Icon(
                          Icons.add_circle_outline,
                          size: 32,
                          color: Color(0xFF14AE5C),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    children: [0.5, 1.0, 1.5, 2.0, 3.0].map((mult) {
                      final isSelected = (currentQty - mult).abs() < 0.05;
                      return ChoiceChip(
                        label: Text('${mult}x'),
                        selected: isSelected,
                        selectedColor: const Color(0xFF14AE5C),
                        labelStyle: TextStyle(
                          color: isSelected ? Colors.white : Colors.black87,
                          fontWeight: FontWeight.w600,
                        ),
                        backgroundColor: const Color(0xFFF1F5F9),
                        onSelected: (_) => updateQuantity(mult),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 16),
                  TextButton(
                    onPressed: () {
                      Navigator.pop(sheetCtx);
                      _showAddEditItemDialog(index: 0);
                    },
                    child: const Text(
                      'Custom quantities & nutrients...',
                      style: TextStyle(
                        color: Color(0xFF14AE5C),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  ElevatedButton(
                    onPressed: () {
                      HapticFeedback.mediumImpact();
                      Navigator.pop(sheetCtx);
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF14AE5C),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    child: const Text(
                      'Done',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _openVoiceLoggingMealCorrection() async {
    final corrected = await Navigator.push<NutritionCorrectionResult>(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => VoiceLoggingSheet(
          captureMode: CaptureMode.nutrition,
          initialMealImage: widget.imageFile,
          initialMealName: _combinedFoodName,
          defaultMealType: _selectedMeal,
          initialInferenceId: _currentInferenceId,
        ),
      ),
    );

    if (!mounted || corrected == null) return;

    setState(() {
      _items = List<NutritionFoodItem>.from(corrected.result.items);

      _currentSessionId = corrected.metadata.sessionId ?? _currentSessionId;

      _currentInferenceId =
          corrected.metadata.inferenceId ?? _currentInferenceId;

      _currentEventId = corrected.metadata.eventId ?? _currentEventId;

      _currentImageUrl =
          corrected.metadata.imageUrl ??
          corrected.result.imageUrl ??
          _currentImageUrl;
    });

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Meal updated with your correction.')),
    );
  }

  void _showAiCorrectionSheet() {
    final controller = TextEditingController();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            Future<void> submitCorrection() async {
              final correction = controller.text.trim();
              if (correction.isEmpty || _isCorrecting) return;

              final inferenceId = _currentInferenceId;
              if (inferenceId == null || inferenceId.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'This scan cannot be corrected. Please rescan the meal.',
                    ),
                  ),
                );
                return;
              }

              final correctionSession = KlikSessionGuard.capture();
              setSheetState(() => _isCorrecting = true);
              if (mounted) setState(() => _isCorrecting = true);

              try {
                final corrected = await NutritionService.correctInference(
                  inferenceId: inferenceId,
                  correctionText: correction,
                );

                if (!mounted ||
                    !KlikSessionGuard.isStillValid(correctionSession)) {
                  return;
                }

                if (!corrected.result.isFood) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        corrected.result.message ??
                            'The corrected analysis still did not detect food.',
                      ),
                    ),
                  );
                  return;
                }

                setState(() {
                  _items = List<NutritionFoodItem>.from(corrected.result.items);
                  _currentSessionId =
                      corrected.metadata.sessionId ?? _currentSessionId;
                  _currentInferenceId = corrected.metadata.inferenceId;
                  _currentEventId = corrected.metadata.eventId;
                  _currentImageUrl =
                      corrected.metadata.imageUrl ??
                      corrected.result.imageUrl ??
                      _currentImageUrl;
                });

                if (Navigator.of(sheetCtx).canPop()) {
                  Navigator.of(sheetCtx).pop();
                }

                HapticFeedback.mediumImpact();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Meal re-analyzed with your correction.'),
                  ),
                );
              } catch (error) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      'Unable to correct meal: ${_normalizeInlineError(error)}',
                    ),
                  ),
                );
              } finally {
                if (mounted) setState(() => _isCorrecting = false);
                setSheetState(() => _isCorrecting = false);
              }
            }

            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 20,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Correct this meal',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Tell AI what was wrong. The original photo will be re-analyzed with this correction.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: controller,
                    autofocus: true,
                    minLines: 2,
                    maxLines: 4,
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      hintText:
                          'Example: This is paneer tikka, not chicken tikka.',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    onSubmitted: (_) => submitCorrection(),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _isCorrecting ? null : submitCorrection,
                    child: _isCorrecting
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Re-analyze meal'),
                  ),
                ],
              ),
            );
          },
        );
      },
    ).whenComplete(controller.dispose);
  }

  void _showIncorrectMealSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetCtx) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey[300],
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Incorrect meal detected?',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF1E293B),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Choose how you would like to correct this entry:',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: Colors.grey[600]),
              ),
              const SizedBox(height: 20),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEDF8F2),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.mic_none_rounded,
                    color: Color(0xFF14AE5C),
                  ),
                ),
                title: const Text(
                  'Correct with AI',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
                subtitle: const Text(
                  'Re-analyze the original photo using your correction',
                  style: TextStyle(fontSize: 12),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  HapticFeedback.lightImpact();
                  Navigator.pop(sheetCtx);
                  _openVoiceLoggingMealCorrection();
                },
              ),
              const Divider(height: 1),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEDF8F2),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.search, color: Color(0xFF14AE5C)),
                ),
                title: const Text(
                  'Search & replace food',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
                subtitle: const Text(
                  'Search from database with automatic macros',
                  style: TextStyle(fontSize: 12),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  HapticFeedback.lightImpact();
                  Navigator.pop(sheetCtx);
                  _showSearchAndReplaceDialog();
                },
              ),
              const Divider(height: 1),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF7ED),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.edit_outlined,
                    color: Color(0xFFF97316),
                  ),
                ),
                title: const Text(
                  'Edit food name & nutrients',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
                subtitle: const Text(
                  'Manually modify name, calories, or macros',
                  style: TextStyle(fontSize: 12),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  HapticFeedback.lightImpact();
                  Navigator.pop(sheetCtx);
                  _showAddEditItemDialog(index: 0);
                },
              ),
              const Divider(height: 1),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Image.asset(
                    'assets/images/Camera_Shutter.png',
                    width: 22,
                    height: 22,
                    color: const Color(0xFF3B82F6),
                    colorBlendMode: BlendMode.srcIn,
                  ),
                ),
                title: const Text(
                  'Retake photo',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
                subtitle: const Text(
                  'Go back to camera to snap another picture',
                  style: TextStyle(fontSize: 12),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  HapticFeedback.lightImpact();
                  Navigator.pop(sheetCtx);
                  Navigator.pop(context);
                },
              ),
            ],
          ),
        );
      },
    );
  }

  void _showSearchAndReplaceDialog() {
    final searchController = TextEditingController();
    bool isSearching = false;
    List<NutritionFoodItem> searchResults = [];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            Future<void> performSearch(String q) async {
              final clean = q.trim();
              if (clean.isEmpty) return;
              setDialogState(() => isSearching = true);
              try {
                final res = await NutritionService.searchFood(clean);
                setDialogState(() {
                  searchResults = res;
                  isSearching = false;
                });
              } catch (_) {
                setDialogState(() => isSearching = false);
              }
            }

            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 20,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.grey[300],
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Search Correct Food',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: searchController,
                    autofocus: true,
                    decoration: InputDecoration(
                      hintText: 'e.g. Avocado Toast, Oatmeal...',
                      prefixIcon: const Icon(
                        Icons.search,
                        color: Color(0xFF14AE5C),
                      ),
                      suffixIcon: IconButton(
                        icon: const Icon(Icons.arrow_forward),
                        onPressed: () => performSearch(searchController.text),
                      ),
                      filled: true,
                      fillColor: const Color(0xFFF8FAFC),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                    ),
                    onSubmitted: performSearch,
                  ),
                  const SizedBox(height: 12),
                  if (isSearching)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(16),
                        child: CircularProgressIndicator(),
                      ),
                    )
                  else if (searchResults.isNotEmpty)
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 260),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: searchResults.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (ctx, i) {
                          final item = searchResults[i];
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              item.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: Text(
                              '${item.calories.round()} kcal • P: ${item.protein.round()}g C: ${item.carbs.round()}g F: ${item.fat.round()}g',
                            ),
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() {
                                _items = [item];
                              });
                              Navigator.pop(dialogCtx);
                            },
                          );
                        },
                      ),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _handleAddToDiary() async {
    if (_isSubmittingDiary || _isLogged || _items.isEmpty) return;

    HapticFeedback.mediumImpact();
    setState(() => _isSubmittingDiary = true);
    try {
      _frozenSaveDate ??= DateTime.now();
      _clientKey ??= const Uuid().v4();

      final sessionSnapshot = KlikSessionGuard.capture();
      final coordinator = ref.read(challengesCoordinatorProvider);
      final capturedAccountId = coordinator.currentAccountId;

      final inferenceId = _currentInferenceId?.trim();
      if (inferenceId != null && OfficialChallengesService.isValidUuid(inferenceId)) {
        final receipt = await NutritionService.createGroupedMeal(
          clientKey: _clientKey!,
          inferenceId: inferenceId,
          date: _frozenSaveDate!,
          mealType: _selectedMeal,
          items: _items,
          accountId: capturedAccountId,
          localImagePath: widget.imageFile.path,
        );
        if (!mounted || !KlikSessionGuard.isStillValid(sessionSnapshot)) return;
        if (!receipt.isPendingSync) {
          await refreshAfterConfirmedMealMutation(
            ref,
            challengeId: widget.activeChallengeId,
          );
          widget.onMealSaved?.call(receipt);
        }
        if (!mounted) return;
        HapticFeedback.heavyImpact();
        setState(() {
          _savedMealReceipt = receipt;
          _isLogged = true;
        });
        return;
      }

      final sessionSeed = widget.sessionId?.isNotEmpty == true
          ? widget.sessionId
          : (widget.inferenceId?.isNotEmpty == true ? widget.inferenceId : null);
      _saveGroupId ??= sessionSeed != null
          ? 'grp_${sessionSeed}'
          : 'grp_${_frozenSaveDate!.millisecondsSinceEpoch}_${_items.length}';
      _stableEntryIds ??= List<String>.generate(
        _items.length,
        (i) => '${_saveGroupId}_item_$i',
      );

      final preferredChallengeId = widget.activeChallengeId?.trim();
      ChallengeEnrollment? activeEnrollment;
      if (preferredChallengeId != null && preferredChallengeId.isNotEmpty) {
        activeEnrollment = coordinator.getEnrollment(preferredChallengeId);
      }
      activeEnrollment ??= coordinator.getEnrollment('challenge_snap_meal') ??
          coordinator.enrollments.values
              .where(
                (e) =>
                    e.isActive &&
                    ChallengeTaskConfig.isMealText(
                      e.challengeId,
                      title: e.challenge.title,
                      category: e.challenge.category,
                      tags: e.challenge.tags,
                    ),
              )
              .firstOrNull;
      final String? enrollmentChallengeId = activeEnrollment?.challengeId;
      final String? enrollmentId = (activeEnrollment != null && activeEnrollment.isActive)
          ? activeEnrollment.id
          : null;

      final entryIds = await NutritionService.saveMealBatch(
        date: _frozenSaveDate!,
        mealType: _selectedMeal,
        foodItems: _items,
        source: 'ai_scan',
        saveGroupId: _saveGroupId!,
        preGeneratedEntryIds: _stableEntryIds!,
        imageUrl: _currentImageUrl ?? widget.scanResult.imageUrl,
        inferenceId: _currentInferenceId,
        accountId: capturedAccountId,
        challengeId: enrollmentId != null ? enrollmentChallengeId : null,
        enrollmentId: enrollmentId,
      );

      if (capturedAccountId != null &&
          coordinator.currentAccountId == capturedAccountId &&
          enrollmentId != null &&
          enrollmentChallengeId != null) {
        await coordinator.recordConfirmedMealSave(
          originatingAccountId: capturedAccountId,
          challengeId: enrollmentChallengeId,
          enrollmentId: enrollmentId,
          mealDate: _frozenSaveDate!,
          source: 'ai_scan',
          saveGroupId: _saveGroupId!,
          diaryEntryIds: entryIds,
          mealType: _selectedMeal,
          requireDailyMealTriplet: widget.returnOnMealLogged,
          context: mounted ? context : null,
        );
      }

      if (!mounted) return;
      HapticFeedback.heavyImpact();

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Added to nutrition diary!'),
          backgroundColor: Color(0xFF14AE5C),
          duration: Duration(seconds: 2),
        ),
      );

      setState(() {
        _isLogged = true;
      });
    } catch (error) {
      debugPrint('Error adding to diary: $error');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Unable to add diary entry: ${_normalizeInlineError(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isSubmittingDiary = false);
      }
    }
  }

  Future<void> _retryPendingGroupedSave() async {
    final pending = _savedMealReceipt;
    final inferenceId = _currentInferenceId?.trim();
    if (_isSubmittingDiary ||
        pending == null ||
        !pending.isPendingSync ||
        _clientKey == null ||
        inferenceId == null ||
        !OfficialChallengesService.isValidUuid(inferenceId)) {
      return;
    }
    setState(() => _isSubmittingDiary = true);
    try {
      final receipt = await NutritionService.createGroupedMeal(
        clientKey: _clientKey!,
        inferenceId: inferenceId,
        date: _frozenSaveDate ?? DateTime.now(),
        mealType: _selectedMeal,
        items: _items,
        accountId: ref.read(challengesCoordinatorProvider).currentAccountId,
        localImagePath: widget.imageFile.path,
      );
      if (!mounted) return;
      if (!receipt.isPendingSync) {
        await refreshAfterConfirmedMealMutation(
          ref,
          challengeId: widget.activeChallengeId,
        );
        widget.onMealSaved?.call(receipt);
      }
      if (!mounted) return;
      setState(() => _savedMealReceipt = receipt);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Sync retry failed: ${_normalizeInlineError(error)}')),
      );
    } finally {
      if (mounted) setState(() => _isSubmittingDiary = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final screenHeight = mediaQuery.size.height;
    final keyboardOpen = mediaQuery.viewInsets.bottom > 0;

    final scaledCalories = _items.fold<int>(
      0,
      (sum, item) => sum + item.calories.round(),
    );
    final scaledProtein = _items.fold<int>(
      0,
      (sum, item) => sum + item.protein.round(),
    );
    final scaledCarbs = _items.fold<int>(
      0,
      (sum, item) => sum + item.carbs.round(),
    );
    final scaledFat = _items.fold<int>(
      0,
      (sum, item) => sum + item.fat.round(),
    );
    final scaledFiber = _items.fold<int>(
      0,
      (sum, item) => sum + item.fiber.round(),
    );

    final totalMacros = (scaledProtein + scaledCarbs + scaledFat + scaledFiber)
        .toDouble();

    if (_isLogged) {
      return _buildLoggedSuccessScreen(
        context,
        scaledCalories: scaledCalories,
        scaledProtein: scaledProtein,
        scaledCarbs: scaledCarbs,
        scaledFat: scaledFat,
        scaledFiber: scaledFiber,
        totalMacros: totalMacros,
      );
    }

    // Spacing configuration to fit nicely on short screen form factors without scrolling
    final isShortScreen = screenHeight < 680;
    final titleToPillsSpacing = isShortScreen ? 6.0 : 8.0;
    final pillsToMacrosSpacing = isShortScreen ? 6.0 : 8.0;
    final macrosToLogLabelSpacing = isShortScreen ? 8.0 : 10.0;
    final logLabelToGridSpacing = isShortScreen ? 4.0 : 6.0;

    // Proportional dimensions to scale automatically on all screen sizes
    final imageHeight = isShortScreen
        ? screenHeight * 0.32
        : screenHeight * 0.40;
    final cardOverlapOffset = isShortScreen
        ? screenHeight * 0.27
        : screenHeight * 0.35;

    return Scaffold(
      backgroundColor: Colors.white,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios_new,
            color: Colors.black87,
            size: 20,
          ),
          onPressed: () {
            HapticFeedback.lightImpact();
            Navigator.of(context).pop();
          },
        ),
        centerTitle: true,
        title: const Text(
          'Kliked Food',
          style: TextStyle(
            color: Colors.black87,
            fontSize: 20,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 1. Top Food Image (Full width, extends behind transparent AppBar)
          Positioned(
            key: const ValueKey('top_food_image_layer'),
            top: 0,
            left: 0,
            right: 0,
            height: keyboardOpen
                ? 0
                : screenHeight * (1.0 - _currentSheetSize) + 20,
            child: keyboardOpen
                ? const SizedBox.shrink()
                : Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.file(widget.imageFile, fit: BoxFit.cover),
                      // Floating action buttons on top right (Edit serving & Incorrect meal?)
                      Positioned(
                        top: mediaQuery.padding.top > 0
                            ? (mediaQuery.padding.top + kToolbarHeight + 8)
                            : 118.0,
                        right: 16,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            GestureDetector(
                              onTap: () {
                                HapticFeedback.lightImpact();
                                _showServingAdjusterSheet();
                              },
                              child: Container(
                                height: 44,
                                padding: const EdgeInsets.only(
                                  left: 12,
                                  top: 8,
                                  bottom: 8,
                                  right: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(22),
                                  border: Border.all(
                                    color: Colors.black.withValues(alpha: 0.06),
                                    width: 1,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                        alpha: 0.10,
                                      ),
                                      blurRadius: 10,
                                      offset: const Offset(0, 3),
                                    ),
                                  ],
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Text(
                                      'Edit serving',
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.black,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Container(
                                      width: 28,
                                      height: 28,
                                      decoration: const BoxDecoration(
                                        color: Color(0xFFF1F5F9),
                                        shape: BoxShape.circle,
                                      ),
                                      child: Center(
                                        child: SvgPicture.asset(
                                          'assets/images/edit_icon.svg',
                                          width: 13,
                                          height: 13,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            GestureDetector(
                              onTap: () {
                                HapticFeedback.lightImpact();
                                _openVoiceLoggingMealCorrection();
                              },
                              child: Container(
                                height: 40,
                                padding: const EdgeInsets.only(
                                  left: 14,
                                  top: 6,
                                  bottom: 6,
                                  right: 12,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: Colors.black.withValues(alpha: 0.08),
                                    width: 1,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                        alpha: 0.10,
                                      ),
                                      blurRadius: 10,
                                      offset: const Offset(0, 3),
                                    ),
                                  ],
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Text(
                                      'Incorrect meal?',
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.black,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Image.asset(
                                      'assets/images/Camera_Shutter.png',
                                      width: 24,
                                      height: 24,
                                      color: const Color(0xFF2D2D2D),
                                      colorBlendMode: BlendMode.srcIn,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
          ),

          // 2. Bottom Details Card (Draggable Sliding Sheet)
          Positioned.fill(
            child: NotificationListener<DraggableScrollableNotification>(
              onNotification: (notification) {
                if ((_currentSheetSize - notification.extent).abs() > 0.005) {
                  setState(() {
                    _currentSheetSize = notification.extent;
                  });
                }
                return true;
              },
              child: DraggableScrollableSheet(
                key: const ValueKey('nutrition_result_draggable_sheet'),
                initialChildSize: keyboardOpen
                    ? 1.0
                    : _currentSheetSize.clamp(0.38, 1.0),
                minChildSize: keyboardOpen ? 1.0 : 0.38,
                maxChildSize: 1.0,
                snap: !keyboardOpen,
                snapSizes: keyboardOpen ? null : const [0.60],
                builder: (context, scrollController) {
                  return Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(keyboardOpen ? 0 : 40),
                      ),
                      boxShadow: keyboardOpen
                          ? null
                          : [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.05),
                                blurRadius: 10,
                                offset: const Offset(0, -5),
                              ),
                            ],
                    ),
                    child: SafeArea(
                      top: false,
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          20,
                          isShortScreen ? 8 : 12,
                          20,
                          isShortScreen ? 4 : 8,
                        ),
                        child: SingleChildScrollView(
                          controller: scrollController,
                          physics: const ClampingScrollPhysics(),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // Drag Handle
                              if (!keyboardOpen) ...[
                                Align(
                                  alignment: Alignment.center,
                                  child: Container(
                                    width: 40,
                                    height: 4,
                                    decoration: BoxDecoration(
                                      color: Colors.grey[300],
                                      borderRadius: BorderRadius.circular(2),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 8),
                              ],
                              // A. Food Name & Close Button
                              Row(
                                children: [
                                  const SizedBox(width: 32),
                                  Expanded(
                                    child: Text(
                                      _combinedFoodName,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: isShortScreen ? 18 : 22,
                                        fontWeight: FontWeight.w800,
                                        color: Colors.black87,
                                      ),
                                    ),
                                  ),
                                  GestureDetector(
                                    onTap: () {
                                      HapticFeedback.lightImpact();
                                      Navigator.of(context).pop();
                                    },
                                    child: Container(
                                      width: 32,
                                      height: 32,
                                      decoration: BoxDecoration(
                                        color: Colors.grey.shade100,
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(
                                        Icons.close,
                                        size: 18,
                                        color: Colors.black54,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              SizedBox(height: titleToPillsSpacing),

                              // B. Badges Row: Calories & Serving (Centered)
                              Center(
                                child: SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  physics: const BouncingScrollPhysics(),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _buildBadge(
                                        svgAsset: 'assets/images/kcal_icon.svg',
                                        svgWidth: 12,
                                        svgHeight: 15,
                                        text: '$scaledCalories kcal',
                                        bgColor: const Color(0xFFF8FAFC),
                                        textColor: const Color(0xFF1E293B),
                                      ),
                                      const SizedBox(width: 8),
                                      _buildBadge(
                                        svgAsset:
                                            'assets/images/serving_icon.svg',
                                        svgWidth: 16,
                                        svgHeight: 11,
                                        text: _servingText,
                                        bgColor: const Color(0xFFF8FAFC),
                                        textColor: const Color(0xFF1E293B),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              SizedBox(height: pillsToMacrosSpacing),

                              // C. Macro Row
                              Row(
                                children: [
                                  Expanded(
                                    child: _buildLinearMacroCard(
                                      'Pro',
                                      scaledProtein,
                                      totalMacros,
                                      const Color(0xFFF29C38),
                                      const Color(0xFFFFF7EE),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: _buildLinearMacroCard(
                                      'Carb',
                                      scaledCarbs,
                                      totalMacros,
                                      const Color(0xFF14AE5C),
                                      const Color(0xFFEDF8F2),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: _buildLinearMacroCard(
                                      'Fat',
                                      scaledFat,
                                      totalMacros,
                                      const Color(0xFFA056F3),
                                      const Color(0xFFF6F0FE),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: _buildLinearMacroCard(
                                      'Fibr',
                                      scaledFiber,
                                      totalMacros,
                                      const Color(0xFF3B82F6),
                                      const Color(0xFFEEF5FF),
                                    ),
                                  ),
                                ],
                              ),
                              SizedBox(height: macrosToLogLabelSpacing),

                              // D. Log To Section
                              const Text(
                                'Log meal to:',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.black54,
                                ),
                              ),
                              SizedBox(height: logLabelToGridSpacing),
                              Row(
                                children: [
                                  Expanded(
                                    child: _buildMealSelectButton(
                                      NutritionMealType.breakfast,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: _buildMealSelectButton(
                                      NutritionMealType.lunch,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: _buildMealSelectButton(
                                      NutritionMealType.dinner,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: _buildMealSelectButton(
                                      NutritionMealType.snacks,
                                    ),
                                  ),
                                ],
                              ),
                              SizedBox(height: isShortScreen ? 10 : 14),
                              // E. Pinned Bottom Log Button
                              SizedBox(
                                width: double.infinity,
                                height: isShortScreen ? 44 : 50,
                                child: ElevatedButton(
                                  onPressed: _isSubmittingDiary
                                      ? null
                                      : _handleAddToDiary,
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF14AE5C),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(25),
                                    ),
                                    elevation: 0,
                                  ),
                                  child: Text(
                                    _isSubmittingDiary ? 'Logging...' : 'Log',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMealSelectButton(NutritionMealType meal) {
    final selected = _selectedMeal == meal;
    final isShortScreen = MediaQuery.of(context).size.height < 680;
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() => _selectedMeal = meal);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        height: isShortScreen ? 38 : 44,
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF14AE5C) : const Color(0xFFF8F9FA),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected
                ? const Color(0xFF14AE5C)
                : const Color(0xFFE2E8F0).withValues(alpha: 0.6),
            width: 1,
          ),
        ),
        child: Center(
          child: Text(
            _mealLabel(meal).toUpperCase(),
            style: TextStyle(
              fontSize: isShortScreen ? 11 : 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
              color: selected ? Colors.white : const Color(0xFF64748B),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBadge({
    IconData? icon,
    String? svgAsset,
    double? svgWidth,
    double? svgHeight,
    required String text,
    Color? iconColor,
    Color bgColor = const Color(0xFFF8FAFC),
    Color? textColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.grey[200]!),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (svgAsset != null)
            SvgPicture.asset(
              svgAsset,
              width: svgWidth ?? 14,
              height: svgHeight ?? 14,
              fit: BoxFit.contain,
              colorFilter: iconColor != null
                  ? ColorFilter.mode(iconColor, BlendMode.srcIn)
                  : null,
            )
          else if (icon != null)
            Icon(icon, size: 16, color: iconColor),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: textColor ?? const Color(0xFF1E293B),
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLinearMacroCard(
    String label,
    int value,
    double total,
    Color color,
    Color bgTint,
  ) {
    final percent = total > 0 ? value / total : 0.0;
    final isShortScreen = MediaQuery.of(context).size.height < 680;
    return Container(
      padding: EdgeInsets.symmetric(
        vertical: isShortScreen ? 8 : 12,
        horizontal: 4,
      ),
      decoration: BoxDecoration(
        color: bgTint,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.6)),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 5,
                height: 5,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 3),
              Flexible(
                child: Text(
                  label.toUpperCase(),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: color,
                    fontSize: 8.5,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: Text(
                  value.toString(),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: isShortScreen ? 15 : 17,
                    fontWeight: FontWeight.w900,
                    color: Colors.black87,
                  ),
                ),
              ),
              const SizedBox(width: 1),
              const Text(
                'g',
                style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.bold,
                  color: Colors.grey,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: LinearProgressIndicator(
              minHeight: 5,
              value: percent.clamp(0.0, 1.0),
              backgroundColor: Colors.white.withValues(alpha: 0.7),
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
        ],
      ),
    );
  }

  String _mealLabel(NutritionMealType meal) => switch (meal) {
    NutritionMealType.breakfast => 'Breakfast',
    NutritionMealType.lunch => 'Lunch',
    NutritionMealType.dinner => 'Dinner',
    NutritionMealType.snacks => 'Snacks',
  };

  String _normalizeInlineError(Object error) {
    return error.toString().replaceFirst('Exception: ', '').trim();
  }

  Future<void> _openShareSheet({
    required int scaledCalories,
    required int scaledProtein,
    required int scaledCarbs,
    required int scaledFat,
    required int scaledFiber,
  }) async {
    File shareImage = widget.imageFile;
    try {
      if (_shareSnapshotKey.currentContext != null) {
        shareImage = await StoryMediaPipeline.compositeAndRasterizeImage(
          boundaryKey: _shareSnapshotKey,
        );
      }
    } catch (e) {
      debugPrint('Story rasterization fallback: $e');
      shareImage = widget.imageFile;
    }

    if (!mounted) return;

    MealShareSheet.show(
      context,
      imageFile: shareImage,
      cleanImageFile: widget.imageFile,
      foodName: _combinedFoodName,
      calories: scaledCalories,
      protein: scaledProtein,
      carbs: scaledCarbs,
      fat: scaledFat,
      fiber: scaledFiber,
      mealId: _savedMealReceipt?.mealId ?? _saveGroupId,
    );
  }

  Widget _buildLoggedSuccessScreen(
    BuildContext context, {
    required int scaledCalories,
    required int scaledProtein,
    required int scaledCarbs,
    required int scaledFat,
    required int scaledFiber,
    required double totalMacros,
  }) {
    final mediaQuery = MediaQuery.of(context);
    Future<void> openShareSheet() => _openShareSheet(
      scaledCalories: scaledCalories,
      scaledProtein: scaledProtein,
      scaledCarbs: scaledCarbs,
      scaledFat: scaledFat,
      scaledFiber: scaledFiber,
    );

    final isKlikChallenge =
        _savedMealReceipt != null && widget.activeChallengeId != null;
    final macroBottom = mediaQuery.viewPadding.bottom + 235;
    const macroOverlayHeight = 185.0;
    final maxMacroLift = (mediaQuery.size.height -
            macroBottom -
            mediaQuery.viewPadding.top -
            macroOverlayHeight)
        .clamp(0.0, double.infinity);
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 1. Food Photo Background + Floating Nutrition Badges (Captured for Stories/Posts sharing)
          RepaintBoundary(
            key: _shareSnapshotKey,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image.file(
                  widget.imageFile,
                  fit: BoxFit.cover,
                  alignment: Alignment.center,
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: macroBottom,
                  child: Transform.translate(
                    offset: _macroPanOffset,
                    child: GestureDetector(
                      onPanUpdate: (details) {
                        setState(() {
                          final next = _macroPanOffset + details.delta;
                          _macroPanOffset = isKlikChallenge
                              ? Offset(
                                  0,
                                  next.dy.clamp(-maxMacroLift, 0.0).toDouble(),
                                )
                              : next;
                        });
                      },
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Floating Calories Pill
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 21),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(20),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withOpacity(0.12),
                                    blurRadius: 10,
                                    offset: const Offset(0, 4),
                                  ),
                                ],
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  SvgPicture.asset(
                                    'assets/images/flame.svg',
                                    width: 18,
                                    height: 18,
                                    fit: BoxFit.contain,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    '$scaledCalories kcal',
                                    style: GoogleFonts.dmSans(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w800,
                                      color: const Color(0xFF1E293B),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 20),

                          // Floating Frosted Macro Cards
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Row(
                              children: [
                                Expanded(child: _buildFrostedMacroCard('PRO', scaledProtein, totalMacros, const Color(0xFFF29C38))),
                                const SizedBox(width: 8),
                                Expanded(child: _buildFrostedMacroCard('CARB', scaledCarbs, totalMacros, const Color(0xFF14AE5C))),
                                const SizedBox(width: 8),
                                Expanded(child: _buildFrostedMacroCard('FAT', scaledFat, totalMacros, const Color(0xFFA056F3))),
                                const SizedBox(width: 8),
                                Expanded(child: _buildFrostedMacroCard('FIBR', scaledFiber, totalMacros, const Color(0xFF3B82F6))),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // 2. Top Bar with Back Navigation to Diary (or Challenge Check-In)
          SafeArea(
            child: Align(
              alignment: Alignment.topLeft,
              child: Padding(
                padding: const EdgeInsets.only(left: 16, top: 8),
                child: GestureDetector(
                  onTap: () => Navigator.of(context).pop(
                    widget.returnOnMealLogged
                        ? 'meal_logged:${_selectedMeal.apiValue}'
                        : 'go_to_diary:$_combinedFoodName',
                  ),
                  child: Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.3),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.arrow_back_ios_new, color: Colors.white, size: 18),
                  ),
                ),
              ),
            ),
          ),

          // 3. Mint Green Bottom Sheet Card (Screen 1 Success Panel - flat without top border radius)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              width: double.infinity,
              padding: EdgeInsets.fromLTRB(24, 24, 24, mediaQuery.viewPadding.bottom + 20),
              decoration: const BoxDecoration(
                color: Color(0xFFEAF5EE),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Header: Star + "Yu-hoo! Logged!" + Quick Share Buttons
                  Row(
                    children: [
                      const Icon(
                        Icons.star_rounded,
                        color: Color(0xFF14AE5C),
                        size: 30,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Yu-hoo! Logged!',
                          style: GoogleFonts.dmSans(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            color: const Color(0xFF13321E),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Share meal',
                        onPressed: openShareSheet,
                        icon: SvgPicture.asset(
                          'assets/images/klik_share.svg',
                          width: 20,
                          height: 20,
                        ),
                      ),
                      IconButton(
                        tooltip: 'More sharing options',
                        onPressed: openShareSheet,
                        icon: const Icon(
                          Icons.ios_share_rounded,
                          color: Color(0xFF14AE5C),
                          size: 20,
                        ),
                      ),
                    ],
                  ),
                  if (_savedMealReceipt case final receipt?) ...[
                    if (receipt.isPendingSync)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Column(
                          children: [
                            const Text(
                              'Saved on device · Pending sync',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Color(0xFFB45309),
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            TextButton(
                              onPressed:
                                  _isSubmittingDiary ? null : _retryPendingGroupedSave,
                              child: const Text('Retry sync'),
                            ),
                          ],
                        ),
                      )
                    else ...[
                      Builder(
                        builder: (_) {
                          final rewardText = formatKlikReward(
                            totalSilver: receipt.netSilverAwarded,
                            xp: receipt.netXpAwarded,
                          );
                          return Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              rewardText.isNotEmpty
                                  ? 'Confirmed reward: $rewardText'
                                  : 'Saved to your nutrition diary',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Color(0xFF0D6636),
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ],
                  const SizedBox(height: 16),
                  if (!_savedAsRegularMeal && !_dismissedSaveMealPrompt)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () async {
                                final saved =
                                    await SavedMealDialogs.showSaveAsMealDialog(
                                      context,
                                      items: _items,
                                      defaultMealType: _selectedMeal,
                                      suggestedName: _combinedFoodName,
                                      imageRef:
                                          _currentImageUrl ??
                                          _savedMealReceipt?.imageUrl,
                                    );
                                if (saved != null && mounted) {
                                  setState(() => _savedAsRegularMeal = true);
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        'Saved "${saved.name}" to My Meals',
                                      ),
                                    ),
                                  );
                                }
                              },
                              icon: const Icon(
                                Icons.bookmark_add_outlined,
                                size: 18,
                              ),
                              label: const Text('Save as meal'),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFF0D6636),
                                side: const BorderSide(
                                  color: Color(0xFF14AE5C),
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(22),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          TextButton(
                            onPressed: () => setState(
                              () => _dismissedSaveMealPrompt = true,
                            ),
                            child: const Text(
                              'Not now',
                              style: TextStyle(color: Color(0xFF475569)),
                            ),
                          ),
                        ],
                      ),
                    )
                  else if (_savedAsRegularMeal)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 10),
                      child: Text(
                        'Saved to My Meals',
                        style: TextStyle(
                          color: Color(0xFF0D6636),
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                    ),

                  // Primary CTA: "Back to Challenge" when launched from challenge, else "Continue"
                  SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: ElevatedButton(
                      onPressed: () {
                        Navigator.of(context).pop(
                          widget.returnOnMealLogged
                              ? 'meal_logged:${_selectedMeal.apiValue}'
                              : 'return_to_caller:$_combinedFoodName',
                        );
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF14AE5C),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(26),
                        ),
                      ),
                      child: Text(
                        widget.returnOnMealLogged
                            ? 'Back to Challenge'
                            : 'Continue',
                        style: GoogleFonts.dmSans(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFrostedMacroCard(String label, int value, double total, Color color) {
    final percent = total > 0 ? (value / total).clamp(0.05, 1.0) : 0.05;
    return Container(
      height: 110,
      padding: const EdgeInsets.fromLTRB(8, 12, 8, 12),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.92),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.08),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(width: 7, height: 7, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.dmSans(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
              ),
            ],
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: Text(
                  '$value',
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.dmSans(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    color: const Color(0xFF1E293B),
                  ),
                ),
              ),
              const SizedBox(width: 2),
              Text(
                'g',
                style: GoogleFonts.dmSans(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: Colors.grey.shade600,
                ),
              ),
            ],
          ),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              minHeight: 4,
              value: percent,
              backgroundColor: const Color(0xFFF1F5F9),
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
        ],
      ),
    );
  }
}
