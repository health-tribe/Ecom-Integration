import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:health_tribe_app/core/database/nutrition_local_store.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/models/saved_meal_model.dart';
import 'package:health_tribe_app/core/services/klik/saved_meals_service.dart';
import 'package:health_tribe_app/core/services/nutrition_service.dart';
import 'package:health_tribe_app/features/nutrition/presentation/widgets/saved_meal_dialogs.dart';
import 'package:lottie/lottie.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/full_camera_screen.dart';

class SearchMealsPage extends StatefulWidget {
  final NutritionMealType? initialMealType;

  const SearchMealsPage({super.key, this.initialMealType});

  @override
  State<SearchMealsPage> createState() => _SearchMealsPageState();
}

class _SearchMealsPageState extends State<SearchMealsPage> {
  final TextEditingController _searchCtrl = TextEditingController();
  List<NutritionFoodItem> _searchResults = [];
  bool _isSearching = false;
  Timer? _searchDebounce;
  String _activeTab = 'All'; // 'All', 'My Meals', 'History'
  final Set<String> _loggedFoods = {};
  List<NutritionFoodItem> _recentMeals = [];
  List<SavedMeal> _savedMeals = [];
  bool _loadingRecent = false;

  List<NutritionFoodItem> _dynamicSuggestions = [];
  bool _loadingSuggestions = true;

  NutritionMealType _resolveMealContext() {
    if (widget.initialMealType != null) {
      return widget.initialMealType!;
    }
    final hour = DateTime.now().hour;
    if (hour >= 5 && hour < 11) {
      return NutritionMealType.breakfast;
    } else if (hour >= 11 && hour < 16) {
      return NutritionMealType.lunch;
    } else if (hour >= 16 && hour < 22) {
      return NutritionMealType.dinner;
    } else {
      return NutritionMealType.snacks;
    }
  }

  Future<void> _loadDynamicSuggestions() async {
    final mealContext = _resolveMealContext();
    final recommended =
        NutritionService.getRecommendedFoods(mealType: mealContext);

    try {
      final frequent = await NutritionLocalStore.getFrequentFoodsByMealType(
        mealType: mealContext,
        limit: 8,
      );

      final seen = <String>{};
      final blended = <NutritionFoodItem>[];

      for (final food in frequent) {
        if (seen.add(food.name.toLowerCase())) {
          blended.add(food);
        }
      }

      for (final food in recommended) {
        if (seen.add(food.name.toLowerCase())) {
          blended.add(food);
        }
      }

      if (mounted) {
        setState(() {
          _dynamicSuggestions = blended;
          _loadingSuggestions = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _dynamicSuggestions = recommended;
          _loadingSuggestions = false;
        });
      }
    }
  }

  @override
  void initState() {
    super.initState();
    SavedMealsService.revision.addListener(_onSavedMealsChanged);
    _loadRecentMeals();
    _loadSavedMeals();
    _loadDynamicSuggestions();
  }

  void _onSavedMealsChanged() {
    if (mounted) {
      unawaited(_loadSavedMeals());
    }
  }

  Future<void> _loadSavedMeals() async {
    try {
      final meals = await SavedMealsService.listSavedMeals();
      if (mounted) {
        setState(() => _savedMeals = meals);
      }
    } catch (_) {}
  }

  Future<void> _loadRecentMeals() async {
    setState(() {
      _loadingRecent = true;
    });

    try {
      final cachedRecent = await NutritionLocalStore.getRecentLoggedFoods(limit: 30);
      if (mounted) {
        setState(() {
          _recentMeals = cachedRecent;
        });
      }
    } catch (_) {
      // Keep existing list on failure
    } finally {
      if (mounted) {
        setState(() {
          _loadingRecent = false;
        });
      }
    }
  }

  @override
  void dispose() {
    SavedMealsService.revision.removeListener(_onSavedMealsChanged);
    _searchCtrl.dispose();
    _searchDebounce?.cancel();
    super.dispose();
  }

  void _onSearchChanged(String query) async {
    _searchDebounce?.cancel();
    final term = query.trim();

    if (term.isEmpty) {
      setState(() {
        _searchResults = [];
        _isSearching = false;
      });
      return;
    }

    // Immediate cached search response if present
    final cached = await NutritionLocalStore.getCachedSearchResults(term);
    if (cached != null && cached.isNotEmpty && mounted && _searchCtrl.text.trim() == term) {
      setState(() {
        _searchResults = cached;
      });
    }

    setState(() {
      _isSearching = true;
    });

    _searchDebounce = Timer(const Duration(milliseconds: 300), () async {
      try {
        final results = await NutritionService.searchFood(term);
        if (!mounted || _searchCtrl.text.trim() != term) return;
        setState(() {
          _searchResults = results;
          _isSearching = false;
        });
      } catch (_) {
        if (!mounted || _searchCtrl.text.trim() != term) return;
        setState(() {
          _isSearching = false;
        });
      }
    });
  }



  void _openScanner() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const FullCameraScreen(
          initToHealth: false,
        ),
      ),
    );
  }

  Widget _buildAddOrCheckButton(NutritionFoodItem food) {
    final hasBeenLogged = _loggedFoods.contains(food.name);

    if (hasBeenLogged) {
      return Container(
        width: 24,
        height: 24,
        decoration: const BoxDecoration(
          color: Color(0xFF2C2C2C),
          shape: BoxShape.circle,
        ),
        child: const Icon(
          Icons.check,
          color: Colors.white,
          size: 14,
        ),
      );
    }

    return InkWell(
      onTap: () async {
        if (widget.initialMealType != null) {
          setState(() {
            _loggedFoods.add(food.name);
            _recentMeals.removeWhere((f) => f.name == food.name);
            _recentMeals.insert(0, food);
            if (!_dynamicSuggestions.any(
              (f) => f.name.toLowerCase() == food.name.toLowerCase(),
            )) {
              _dynamicSuggestions.insert(0, food);
            }
          });
          try {
            await NutritionService.addDiaryEntry(
              date: DateTime.now(),
              mealType: widget.initialMealType!,
              foodItem: food,
              source: 'search',
            );
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Added ${food.name} to ${widget.initialMealType!.label}!'),
                  duration: const Duration(seconds: 1),
                ),
              );
            }
          } catch (e) {
            if (mounted) {
              setState(() {
                _loggedFoods.remove(food.name);
                _recentMeals.removeWhere((f) => f.name == food.name);
              });
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Failed to add: $e')),
              );
            }
          }
        } else {
          _showConfirmLogBottomSheet(food);
        }
      },
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: 24,
        height: 24,
        decoration: const BoxDecoration(
          color: Color(0xFFF1F5F9),
          shape: BoxShape.circle,
        ),
        child: const Icon(
          Icons.add,
          color: Color(0xFF64748B),
          size: 16,
        ),
      ),
    );
  }

  String _formatMacro(double val) {
    final formatted = val.toStringAsFixed(1);
    if (formatted.endsWith('.0')) {
      return formatted.substring(0, formatted.length - 2);
    }
    return formatted;
  }

  void _showUnitSelectionSheet(
    BuildContext context,
    String currentUnit,
    ValueChanged<String> onSelected,
  ) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      elevation: 0,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (dialogCtx) {
        final options = [
          {'value': 'small', 'label': 'Small'},
          {'value': 'medium', 'label': 'Medium'},
          {'value': 'large', 'label': 'Large'},
          {'value': 'extra large', 'label': 'Extra large'},
        ];

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Select Unit',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF1E293B),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Color(0xFF64748B)),
                      onPressed: () => Navigator.pop(dialogCtx),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                ...options.map((opt) {
                  final isSelected = currentUnit == opt['value'];
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: InkWell(
                      onTap: () {
                        onSelected(opt['value']!);
                        Navigator.pop(dialogCtx);
                      },
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                        decoration: BoxDecoration(
                          color: isSelected ? const Color(0xFFF8FAFC) : Colors.transparent,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              opt['label']!,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                                color: isSelected ? const Color(0xFF1E293B) : const Color(0xFF64748B),
                              ),
                            ),
                            if (isSelected)
                              Container(
                                width: 20,
                                height: 20,
                                decoration: const BoxDecoration(
                                  color: Color(0xFF2C2C2C),
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.check,
                                  color: Colors.white,
                                  size: 12,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildMealGridButton(
    NutritionMealType meal,
    NutritionMealType? selectedMeal,
    ValueChanged<NutritionMealType> onTap,
  ) {
    final isSelected = selectedMeal == meal;
    return InkWell(
      onTap: () => onTap(meal),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF14AE5C) : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Center(
          child: Text(
            meal.label.toUpperCase(),
            style: TextStyle(
              color: isSelected ? Colors.white : const Color(0xFF64748B),
              fontWeight: FontWeight.bold,
              fontSize: 13,
              letterSpacing: 0.5,
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showConfirmLogBottomSheet(NutritionFoodItem food) async {
    double amount = 1;
    String selectedUnit = 'medium';

    final amountText = amount == amount.roundToDouble()
        ? amount.round().toString()
        : amount.toString();
    final TextEditingController amountCtrl = TextEditingController(text: amountText);

    NutritionMealType? selectedMeal = widget.initialMealType;
    bool isSaving = false;

    final bool? didLog = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      elevation: 0,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (builderContext, setSheetState) {
            double multiplier = 1.0;
            if (selectedUnit == 'small') {
              multiplier = amount * 0.5;
            } else if (selectedUnit == 'medium') {
              multiplier = amount * 1.0;
            } else if (selectedUnit == 'large') {
              multiplier = amount * 1.5;
            } else if (selectedUnit == 'extra large') {
              multiplier = amount * 2.0;
            }

            final displayCalories = (food.calories * multiplier).round();
            final displayProtein = _formatMacro(food.protein * multiplier);
            final displayCarbs = _formatMacro(food.carbs * multiplier);
            final displayFat = _formatMacro(food.fat * multiplier);
            final displayFiber = _formatMacro(food.fiber * multiplier);

            final totalText = amountCtrl.text.isEmpty ? '0' : amountCtrl.text;

            return Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                24,
                16,
                MediaQuery.of(builderContext).viewInsets.bottom + 24,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 48,
                        height: 5,
                        decoration: BoxDecoration(
                          color: Colors.grey[300],
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Center(
                      child: Text(
                        food.name,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF1E293B),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    
                    // Cream Highlights box
                    Container(
                      height: 96,
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFBEB),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          // Left block (Calories)
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'Total $totalText $selectedUnit',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFF64748B),
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  Text(
                                    '$displayCalories',
                                    style: const TextStyle(
                                      fontSize: 32,
                                      fontWeight: FontWeight.w900,
                                      color: Color(0xFF1E293B),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  const Text(
                                    'kcal',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.normal,
                                      color: Color(0xFF1E293B),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                          // Right block (4 Macros: PRO, CARB, FAT, FIBR)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _buildMacroBadge('PRO', '${displayProtein}g', const Color(0xFFFE7900)),
                              const SizedBox(width: 14),
                              _buildMacroBadge('CARB', '${displayCarbs}g', const Color(0xFF23B177)),
                              const SizedBox(width: 14),
                              _buildMacroBadge('FAT', '${displayFat}g', const Color(0xFF9B5DE5)),
                              const SizedBox(width: 14),
                              _buildMacroBadge('FIBR', '${displayFiber}g', const Color(0xFF2C79F9)),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),
                    const Text(
                      'Amount Eaten',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF1E293B),
                      ),
                    ),
                     const SizedBox(height: 4),
                    
                    // Custom input field with selected unit on the right
                    Container(
                      width: double.infinity,
                      height: 52,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(28),
                        border: Border.all(color: const Color(0xFF1E293B), width: 1.2),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              onChanged: (val) {
                                setSheetState(() {
                                  amount = double.tryParse(val) ?? 0.0;
                                });
                              },
                              controller: amountCtrl,
                              cursorColor: const Color(0xFF14AE5C),
                              decoration: const InputDecoration(
                                border: InputBorder.none,
                                hintText: 'Enter amount',
                                hintStyle: TextStyle(
                                  fontSize: 16,
                                  color: Color(0xFF94A3B8),
                                ),
                              ),
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF1E293B),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          GestureDetector(
                            onTap: () {
                              _showUnitSelectionSheet(
                                builderContext,
                                selectedUnit,
                                (newUnit) {
                                  setSheetState(() {
                                    selectedUnit = newUnit;
                                    if (newUnit == 'small') amount = 1;
                                    if (newUnit == 'medium') amount = 1;
                                    if (newUnit == 'large') amount = 1;
                                    if (newUnit == 'extra large') amount = 1;

                                    final newText = amount == amount.roundToDouble()
                                        ? amount.round().toString()
                                        : amount.toString();
                                    amountCtrl.text = newText;
                                    amountCtrl.selection = TextSelection.fromPosition(
                                      TextPosition(offset: newText.length),
                                    );
                                  });
                                },
                              );
                            },
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  selectedUnit,
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w500,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                const Icon(
                                  Icons.keyboard_arrow_down,
                                  color: Color(0xFF64748B),
                                  size: 20,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),
                    const Text(
                      'Log meal to:',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF1E293B),
                      ),
                    ),
                    const SizedBox(height: 12),
                    
                    // 2x2 grid for meal type selection
                    Column(
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: _buildMealGridButton(
                                NutritionMealType.breakfast,
                                selectedMeal,
                                (m) => setSheetState(() => selectedMeal = m),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: _buildMealGridButton(
                                NutritionMealType.lunch,
                                selectedMeal,
                                (m) => setSheetState(() => selectedMeal = m),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: _buildMealGridButton(
                                NutritionMealType.dinner,
                                selectedMeal,
                                (m) => setSheetState(() => selectedMeal = m),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: _buildMealGridButton(
                                NutritionMealType.snacks,
                                selectedMeal,
                                (m) => setSheetState(() => selectedMeal = m),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 28),
                    
                    GestureDetector(
                      onTap: isSaving
                          ? null
                          : () async {
                              if (selectedMeal == null) {
                                ScaffoldMessenger.of(builderContext).showSnackBar(
                                  const SnackBar(
                                    content: Text('Please select a meal type first (Breakfast, Lunch, etc.)'),
                                  ),
                                );
                                return;
                              }

                              setSheetState(() {
                                isSaving = true;
                              });

                              try {
                                final servingDesc = '$amount $selectedUnit${amount == 1 ? '' : 's'}';

                                await NutritionService.addDiaryEntry(
                                  date: DateTime.now(),
                                  mealType: selectedMeal!,
                                  foodItem: NutritionFoodItem(
                                    name: food.name,
                                    calories: food.calories,
                                    protein: food.protein,
                                    carbs: food.carbs,
                                    fat: food.fat,
                                    fiber: food.fiber,
                                    icon: food.icon.isNotEmpty ? food.icon : '🍲',
                                    servingDescription: servingDesc,
                                  ),
                                  source: 'search',
                                );

                                if (mounted) {
                                  setState(() {
                                    _loggedFoods.add(food.name);
                                    final updatedFood = NutritionFoodItem(
                                      name: food.name,
                                      calories: food.calories,
                                      protein: food.protein,
                                      carbs: food.carbs,
                                      fat: food.fat,
                                      fiber: food.fiber,
                                      icon: food.icon.isNotEmpty ? food.icon : '🍲',
                                      servingDescription: servingDesc,
                                    );
                                    _recentMeals.removeWhere((f) => f.name == food.name);
                                    _recentMeals.insert(0, updatedFood);
                                  });
                                }

                                if (sheetContext.mounted) {
                                  Navigator.of(sheetContext).pop(true);
                                }
                              } catch (e) {
                                setSheetState(() {
                                  isSaving = false;
                                });
                                if (builderContext.mounted) {
                                  ScaffoldMessenger.of(builderContext).showSnackBar(
                                    SnackBar(content: Text('Failed to add: $e')),
                                  );
                                }
                              }
                            },
                      child: Container(
                        width: double.infinity,
                        height: 52,
                        decoration: BoxDecoration(
                          color: const Color(0xFF14AE5C),
                          borderRadius: BorderRadius.circular(26),
                        ),
                        child: Center(
                          child: isSaving
                              ? const CircularProgressIndicator(color: Colors.white)
                              : const Text(
                                  'Log Food +',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.white,
                                  ),
                                ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    amountCtrl.dispose();
    if (didLog == true && mounted) {
      Navigator.of(context).pop();
    }
  }

  Widget _buildMacroBadge(String label, String value, Color color) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          value,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.bold,
            color: color,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            color: Colors.grey[500],
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final query = _searchCtrl.text.trim().toLowerCase();
    final filteredSavedMeals = query.isEmpty
        ? _savedMeals
        : _savedMeals
              .where(
                (m) =>
                    m.name.toLowerCase().contains(query) ||
                    m.items.any((i) => i.name.toLowerCase().contains(query)),
              )
              .toList();

    final List<NutritionFoodItem> displayList;
    if (_activeTab == 'My Meals') {
      final myMeals = _recentMeals
          .where((f) => f.source == 'custom' || f.source == 'voice')
          .toList();
      if (query.isEmpty) {
        displayList = myMeals;
      } else {
        displayList = myMeals
            .where((f) => f.name.toLowerCase().contains(query))
            .toList();
      }
    } else if (_activeTab == 'History') {
      if (query.isEmpty) {
        displayList = _recentMeals;
      } else {
        displayList = _recentMeals
            .where((f) => f.name.toLowerCase().contains(query))
            .toList();
      }
    } else {
      displayList = query.isEmpty ? _dynamicSuggestions : _searchResults;
    }

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: SafeArea(
        top: true,
        bottom: false,
        child: CustomScrollView(
          slivers: [
            SliverAppBar(
              backgroundColor: const Color(0xFFF8FAFC),
              elevation: 0,
              scrolledUnderElevation: 0,
              floating: false,
              pinned: false,
              leading: IconButton(
                icon: const Icon(Icons.chevron_left, color: Color(0xFF1E293B), size: 30),
                onPressed: () => Navigator.pop(context),
              ),
              title: const Text(
                'Search Meals',
                style: TextStyle(
                  color: Color(0xFF1E293B),
                  fontWeight: FontWeight.bold,
                  fontSize: 22,
                ),
              ),
              centerTitle: true,
            ),

            // Search Input with rounded border and green cursor
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _searchCtrl,
                          onChanged: _onSearchChanged,
                          cursorColor: const Color(0xFF14AE5C),
                          cursorWidth: 2,
                          decoration: const InputDecoration(
                            hintText: 'Search Food',
                            hintStyle: TextStyle(
                              color: Color(0xFF94A3B8),
                              fontSize: 16,
                              fontWeight: FontWeight.w400,
                            ),
                            border: InputBorder.none,
                          ),
                          style: const TextStyle(
                            color: Color(0xFF1E293B),
                            fontSize: 16,
                          ),
                        ),
                      ),
                      const Icon(
                        Icons.search,
                        color: Color(0xFF94A3B8),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // Cards Row (Voice Log, Scan)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        onTap: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const FullCameraScreen(
                                initToHealth: false,
                                startVoice: true,
                              ),
                            ),
                          );
                        },
                        borderRadius: BorderRadius.circular(16),
                        child: Container(
                          height: 116,
                          padding: const EdgeInsets.only(top: 25),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Column(
                            children: [
                              SvgPicture.asset(
                                'assets/images/mic.svg',
                                width: 42,
                                height: 42,
                              ),
                              const SizedBox(height: 12),
                              const Text(
                                'YAP Voice',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF1E293B),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: InkWell(
                        onTap: _openScanner,
                        borderRadius: BorderRadius.circular(16),
                        child: Container(
                          height: 116,
                          padding: const EdgeInsets.only(top: 25),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Column(
                            children: [
                              Lottie.asset(
                                'shutter-lens.json',
                                width: 42,
                                height: 42,
                                fit: BoxFit.contain,
                              ),
                              const SizedBox(height: 12),
                              const Text(
                                'Scan',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF1E293B),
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
            ),

            const SliverToBoxAdapter(
              child: SizedBox(height: 16),
            ),

            // Tabs row as a Sticky persistent header!
            SliverPersistentHeader(
              pinned: true,
              delegate: _TabsHeaderDelegate(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    children: [
                      GestureDetector(
                        onTap: () => setState(() => _activeTab = 'All'),
                        child: Text(
                          'All',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: _activeTab == 'All' ? const Color(0xFF1E293B) : const Color(0xFF94A3B8),
                          ),
                        ),
                      ),
                      const SizedBox(width: 20),
                      GestureDetector(
                        onTap: () => setState(() => _activeTab = 'My Meals'),
                        child: Text(
                          'My Meals',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: _activeTab == 'My Meals' ? const Color(0xFF1E293B) : const Color(0xFF94A3B8),
                          ),
                        ),
                      ),
                      const Spacer(),
                      GestureDetector(
                        onTap: () => setState(() => _activeTab = 'History'),
                        child: Text(
                          'History',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: _activeTab == 'History' ? const Color(0xFF1E293B) : const Color(0xFF94A3B8),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // Results / Food list
            if (_isSearching ||
                (_loadingSuggestions &&
                    _activeTab == 'All' &&
                    _searchCtrl.text.trim().isEmpty) ||
                (_loadingRecent &&
                    (_activeTab == 'My Meals' || _activeTab == 'History') &&
                    _searchCtrl.text.trim().isEmpty))
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: CircularProgressIndicator(
                    valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF14AE5C)),
                  ),
                ),
              )
            else if (_activeTab == 'My Meals' &&
                filteredSavedMeals.isEmpty &&
                displayList.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Text(
                    _searchCtrl.text.trim().isEmpty
                        ? 'No saved meals yet. Track a meal and tap "Save as meal"!'
                        : 'No saved meals match your search',
                    style: const TextStyle(color: Color(0xFF94A3B8)),
                  ),
                ),
              )
            else if (_activeTab != 'My Meals' && displayList.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Text(
                    _searchCtrl.text.trim().isEmpty
                        ? (_activeTab == 'History'
                                ? 'No meal history yet'
                                : 'No food items found')
                        : 'No results found',
                    style: const TextStyle(color: Color(0xFF94A3B8)),
                  ),
                ),
              )
            else ...[
              if (_activeTab == 'My Meals' && filteredSavedMeals.isNotEmpty)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate((context, index) {
                      final meal = filteredSavedMeals[index];
                      final totals = meal.totals;
                      final itemSummary = meal.items
                          .map((e) => e.name)
                          .take(3)
                          .join(', ');
                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        elevation: 0,
                        color: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(18),
                          side: const BorderSide(color: Color(0xFFE2E8F0)),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      meal.name,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 16,
                                        color: Color(0xFF1E293B),
                                      ),
                                    ),
                                  ),
                                  Text(
                                    '${totals.calories.round()} kcal',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 14,
                                      color: Color(0xFF14AE5C),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '$itemSummary • ${meal.defaultMealType.label}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF64748B),
                                ),
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  FilledButton.tonal(
                                    onPressed: () async {
                                      final tracked =
                                          await SavedMealDialogs.showTrackSavedMealSheet(
                                            context,
                                            meal: meal,
                                            initialMealType:
                                                widget.initialMealType,
                                          );
                                      if (tracked && mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              'Tracked "${meal.name}"!',
                                            ),
                                          ),
                                        );
                                        unawaited(_loadSavedMeals());
                                      }
                                    },
                                    child: const Text('Track again'),
                                  ),
                                  const SizedBox(width: 8),
                                  IconButton(
                                    tooltip: 'Edit saved meal',
                                    icon: const Icon(
                                      Icons.edit_outlined,
                                      size: 20,
                                    ),
                                    onPressed: () async {
                                      await SavedMealDialogs.showEditSavedMealDialog(
                                        context,
                                        meal: meal,
                                      );
                                    },
                                  ),
                                  IconButton(
                                    tooltip: 'Remove saved meal',
                                    icon: const Icon(
                                      Icons.delete_outline,
                                      size: 20,
                                      color: Color(0xFFEF4444),
                                    ),
                                    onPressed: () async {
                                      await SavedMealsService.deleteSavedMeal(
                                        accountId: meal.accountId,
                                        mealId: meal.id,
                                      );
                                    },
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    }, childCount: filteredSavedMeals.length),
                  ),
                ),
              if (displayList.isNotEmpty)
                SliverPadding(
                  padding: const EdgeInsets.only(top: 8, bottom: 8),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        final food = displayList[index];
                        final isFirst = index == 0;
                        final isLast = index == displayList.length - 1;

                        return Container(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: displayList.length == 1
                                ? BorderRadius.circular(24)
                                : isFirst
                                    ? const BorderRadius.vertical(top: Radius.circular(24))
                                    : isLast
                                        ? const BorderRadius.vertical(bottom: Radius.circular(24))
                                        : BorderRadius.zero,
                          ),
                          clipBehavior: Clip.antiAlias,
                          padding: EdgeInsets.only(
                            top: isFirst ? 12 : 4,
                            bottom: isLast ? 12 : 4,
                          ),
                          child: Material(
                            color: Colors.transparent,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ListTile(
                                  contentPadding: const EdgeInsets.symmetric(vertical: 4, horizontal: 16),
                                  title: Text(
                                    food.name,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16,
                                      color: Color(0xFF1E293B),
                                    ),
                                  ),
                                  subtitle: Text(
                                    food.servingDescription ?? '1 serving',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      color: Color(0xFF64748B),
                                    ),
                                  ),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Column(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        crossAxisAlignment: CrossAxisAlignment.end,
                                        children: [
                                          Text(
                                            '${food.calories.round()} kcal',
                                            style: const TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 15,
                                              color: Color(0xFF1E293B),
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            '${food.protein.round()}p • ${food.carbs.round()}c • ${food.fat.round()}f',
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: Colors.grey[500],
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(width: 12),
                                      _buildAddOrCheckButton(food),
                                    ],
                                  ),
                                  onTap: () => _showConfirmLogBottomSheet(food),
                                ),
                                if (!isLast)
                                  const Divider(
                                    height: 1,
                                    color: Color(0xFFF1F5F9),
                                    indent: 16,
                                    endIndent: 16,
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                      childCount: displayList.length,
                    ),
                  ),
                ),
            ],

            // Fill remaining bottom space with a white background card continuation
            if (displayList.isNotEmpty && !_isSearching)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Container(
                  color: Colors.white,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TabsHeaderDelegate extends SliverPersistentHeaderDelegate {
  final Widget child;
  _TabsHeaderDelegate({required this.child});

  @override
  double get minExtent => 48.0;
  @override
  double get maxExtent => 48.0;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    return Container(
      color: const Color(0xFFF8FAFC),
      child: Center(
        child: child,
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _TabsHeaderDelegate oldDelegate) {
    return oldDelegate.child != child;
  }
}
