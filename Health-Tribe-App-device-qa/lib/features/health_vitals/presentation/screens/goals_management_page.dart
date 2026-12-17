import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/models/user_profile_extended_model.dart';
import 'package:health_tribe_app/core/services/nutrition_service.dart';
import 'package:health_tribe_app/core/services/onboarding_service.dart';
import 'package:health_tribe_app/core/services/user_alias_service.dart';
import 'package:health_tribe_app/core/utils/calorie_plan_calculator.dart';
import 'package:health_tribe_app/features/nutrition/presentation/widgets/nutrition_goals_editor_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Unified Settings → Goals screen for updating fitness metrics, preferences,
/// and personalized daily calorie & macro targets from one place.
class GoalsManagementPage extends StatefulWidget {
  final Future<UserProfileExtended> Function()? profileLoader;
  final Future<OnboardingResult> Function()? onboardingLoader;
  final Future<NutritionGoals> Function()? goalsLoader;

  const GoalsManagementPage({
    super.key,
    this.profileLoader,
    this.onboardingLoader,
    this.goalsLoader,
  });

  @override
  State<GoalsManagementPage> createState() => _GoalsManagementPageState();
}

class _GoalsManagementPageState extends State<GoalsManagementPage> {
  static const List<String> _goalOptions = [
    'Weight Loss',
    'Muscle Gain',
    'Maintain Weight',
    'Weight Gain',
    'Endurance',
    'Improve Nutrition',
  ];

  static const List<String> _workoutDayOptions = [
    '0 days',
    '1–2 days',
    '3–4 days',
    '5+ days',
  ];

  static const List<String> _foodPrefOptions = [
    'Pure Vegetarian',
    'Eggetarian (With Eggs)',
    'Non-Vegetarian (Meat & Poultry)',
    'Vegan',
  ];

  bool _isLoading = true;
  bool _isSaving = false;

  UserGender _gender = UserGender.male;
  String _ageCategory = '26-35';
  String _dateOfBirth = '';
  int? _explicitAge;
  double _weightKg = 70.0;
  double _heightCm = 170.0;
  bool _useKg = true;
  bool _useCm = true;

  String _selectedGoalTitle = 'Maintain Weight';
  String _selectedWorkoutDays = '3–4 days';
  String _selectedFoodPreference = 'Pure Vegetarian';

  NutritionGoals? _customNutritionGoals;

  @override
  void initState() {
    super.initState();
    _loadInitialState();
  }

  Future<void> _loadInitialState() async {
    UserProfileExtended? profile;
    Map<String, dynamic>? onboardingData;
    NutritionGoals savedGoals = const NutritionGoals.empty();

    try {
      final results = await Future.wait<Object?>([
        (widget.profileLoader ?? UserAliasService.getProfile)()
            .then<Object?>((v) => v)
            .catchError((_) => null),
        (widget.onboardingLoader ?? OnboardingService.getOnboarding)()
            .then<Object?>((v) => v)
            .catchError((_) => null),
        (widget.goalsLoader ?? NutritionService.getGoals)()
            .then<Object?>((v) => v)
            .catchError((_) async {
          return NutritionService.getCachedGoals();
        }),
      ]);

      profile = results[0] as UserProfileExtended?;
      final onboardingRes = results[1] as OnboardingResult?;
      if (onboardingRes != null && onboardingRes.success) {
        onboardingData = onboardingRes.data;
      }
      savedGoals = (results[2] as NutritionGoals?) ?? const NutritionGoals.empty();
    } catch (_) {}

    final prefs = await SharedPreferences.getInstance();

    if (!mounted) return;
    setState(() {
      final demo = onboardingData?['demographics'] as Map<String, dynamic>?;
      final goalsMap = onboardingData?['goals'] as Map<String, dynamic>?;
      final fitnessMap = onboardingData?['fitness'] as Map<String, dynamic>?;
      final nutritionMap = onboardingData?['nutrition'] as Map<String, dynamic>?;

      final onboardingGen = UserGender.fromApi(demo?['gen']?.toString());
      if (onboardingGen != UserGender.unknown) {
        _gender = onboardingGen;
      } else if (profile != null && profile.gender != UserGender.unknown) {
        _gender = profile.gender;
      }

      final ageCat = demo?['age_cat']?.toString() ??
          prefs.getString('user_age_category');
      if (ageCat != null && ageCat.isNotEmpty) {
        _ageCategory = ageCat;
      }
      if (profile != null) {
        _dateOfBirth = profile.dateOfBirth;
        _explicitAge = profile.age;
      }

      final rawWt = demo?['wt'];
      if (rawWt is num && rawWt > 0) {
        _weightKg = rawWt.toDouble();
      } else if (profile?.weightKg != null && profile!.weightKg! > 0) {
        _weightKg = profile.weightKg!;
      }

      final rawHt = demo?['ht'];
      if (rawHt is num && rawHt > 0) {
        _heightCm = rawHt.toDouble();
      } else if (profile?.heightCm != null && profile!.heightCm! > 0) {
        _heightCm = profile.heightCm!;
      }

      final fitGoalCode = goalsMap?['fit_goal']?.toString();
      if (fitGoalCode != null && fitGoalCode.isNotEmpty) {
        final (uiTitle, _) = OnboardingService.decodeFitnessGoal(fitGoalCode);
        if (_goalOptions.contains(uiTitle)) {
          _selectedGoalTitle = uiTitle;
        }
      } else if (profile != null && profile.fitnessGoal != FitnessGoal.unknown) {
        _selectedGoalTitle = _titleForGoal(profile.fitnessGoal);
      } else {
        final prefGoal = prefs.getString('user_fitness_goal');
        if (prefGoal != null && _goalOptions.contains(prefGoal)) {
          _selectedGoalTitle = prefGoal;
        }
      }

      final woFreq = fitnessMap?['wo_freq']?.toString();
      if (woFreq != null && woFreq.isNotEmpty) {
        final decoded = OnboardingService.decodeWorkoutFrequency(woFreq);
        if (_workoutDayOptions.contains(decoded)) {
          _selectedWorkoutDays = decoded;
        }
      } else {
        final prefWo = prefs.getString('user_workout_days');
        if (prefWo != null && _workoutDayOptions.contains(prefWo)) {
          _selectedWorkoutDays = prefWo;
        }
      }

      final foodCode = nutritionMap?['food_pref']?.toString();
      if (foodCode != null && foodCode.isNotEmpty) {
        final decoded = OnboardingService.decodeFoodPreference(foodCode);
        if (_foodPrefOptions.contains(decoded)) {
          _selectedFoodPreference = decoded;
        }
      } else {
        final prefFood = prefs.getString('user_food_preference');
        if (prefFood != null && _foodPrefOptions.contains(prefFood)) {
          _selectedFoodPreference = prefFood;
        }
      }

      final autoPlan = _calculateCurrentPlan();
      if (savedGoals.hasAnyTarget) {
        final calDiff =
            ((savedGoals.dailyCalories ?? autoPlan.calories) - autoPlan.calories)
                .abs();
        final proDiff =
            ((savedGoals.dailyProtein ?? autoPlan.protein) - autoPlan.protein)
                .abs();
        if (calDiff > 25 || proDiff > 5) {
          _customNutritionGoals = savedGoals;
        }
      }

      _isLoading = false;
    });
  }

  String _titleForGoal(FitnessGoal goal) {
    switch (goal) {
      case FitnessGoal.weightLoss:
        return 'Weight Loss';
      case FitnessGoal.muscleGain:
        return 'Muscle Gain';
      case FitnessGoal.maintenance:
        return 'Maintain Weight';
      case FitnessGoal.weightGain:
        return 'Weight Gain';
      case FitnessGoal.endurance:
        return 'Endurance';
      case FitnessGoal.improveNutrition:
        return 'Improve Nutrition';
      case FitnessGoal.unknown:
        return 'Maintain Weight';
    }
  }

  FitnessGoal _goalFromTitle(String title) {
    switch (title) {
      case 'Weight Loss':
        return FitnessGoal.weightLoss;
      case 'Muscle Gain':
        return FitnessGoal.muscleGain;
      case 'Maintain Weight':
        return FitnessGoal.maintenance;
      case 'Weight Gain':
        return FitnessGoal.weightGain;
      case 'Endurance':
        return FitnessGoal.endurance;
      case 'Improve Nutrition':
        return FitnessGoal.improveNutrition;
      default:
        return FitnessGoal.maintenance;
    }
  }

  FitnessGoal _aliasGoal() {
    final g = _goalFromTitle(_selectedGoalTitle);
    switch (g) {
      case FitnessGoal.weightLoss:
      case FitnessGoal.muscleGain:
      case FitnessGoal.maintenance:
      case FitnessGoal.endurance:
        return g;
      case FitnessGoal.weightGain:
      case FitnessGoal.improveNutrition:
      case FitnessGoal.unknown:
        return FitnessGoal.maintenance;
    }
  }

  CaloriePlanResult _calculateCurrentPlan() {
    final age = CaloriePlanCalculator.resolveAge(
      explicitAge: _explicitAge,
      dateOfBirth: _dateOfBirth,
      ageCategory: _ageCategory,
    );
    return CaloriePlanCalculator.calculate(
      weightKg: _weightKg,
      heightCm: _heightCm,
      age: age,
      gender: _gender,
      fitnessGoal: _goalFromTitle(_selectedGoalTitle),
      workoutFrequency: _selectedWorkoutDays,
      dietPreference: _selectedFoodPreference,
    );
  }

  Future<void> _openWeightSheet() async {
    var tempWeight = _weightKg.clamp(30.0, 200.0);
    var tempUseKg = _useKg;

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final displayVal = tempUseKg
                ? '${tempWeight.toStringAsFixed(1)} kg'
                : '${(tempWeight * 2.20462).round()} lb';
            return Padding(
              padding: const EdgeInsets.fromLTRB(24, 18, 24, 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 42,
                    height: 5,
                    decoration: BoxDecoration(
                      color: Colors.grey[300],
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Current Weight',
                        style: GoogleFonts.dmSans(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFF0F172A),
                        ),
                      ),
                      _buildUnitToggle(
                        leftLabel: 'Kg',
                        rightLabel: 'Lb',
                        isLeftSelected: tempUseKg,
                        onSelectLeft: (isKg) {
                          setModalState(() => tempUseKg = isKg);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  Text(
                    displayVal,
                    style: GoogleFonts.dmSans(
                      fontSize: 38,
                      fontWeight: FontWeight.w800,
                      color: const Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Slider(
                    value: tempWeight,
                    min: 30,
                    max: 200,
                    divisions: 340,
                    activeColor: const Color(0xFF14AE5C),
                    onChanged: (val) {
                      setModalState(() => tempWeight = val);
                    },
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () {
                        setState(() {
                          _weightKg = tempWeight;
                          _useKg = tempUseKg;
                        });
                        Navigator.pop(ctx);
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF14AE5C),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 15),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(18),
                        ),
                      ),
                      child: Text(
                        'Done',
                        style: GoogleFonts.dmSans(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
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

  Future<void> _openHeightSheet() async {
    var tempHeight = _heightCm.clamp(100.0, 230.0);
    var tempUseCm = _useCm;

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final totalInches = (tempHeight / 2.54).round();
            final ft = totalInches ~/ 12;
            final inches = totalInches % 12;
            final displayVal = tempUseCm
                ? '${tempHeight.round()} cm'
                : "$ft'$inches\" ft";
            return Padding(
              padding: const EdgeInsets.fromLTRB(24, 18, 24, 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 42,
                    height: 5,
                    decoration: BoxDecoration(
                      color: Colors.grey[300],
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Height',
                        style: GoogleFonts.dmSans(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFF0F172A),
                        ),
                      ),
                      _buildUnitToggle(
                        leftLabel: 'Cm',
                        rightLabel: 'Ft',
                        isLeftSelected: tempUseCm,
                        onSelectLeft: (isCm) {
                          setModalState(() => tempUseCm = isCm);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  Text(
                    displayVal,
                    style: GoogleFonts.dmSans(
                      fontSize: 38,
                      fontWeight: FontWeight.w800,
                      color: const Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Slider(
                    value: tempHeight,
                    min: 100,
                    max: 230,
                    divisions: 130,
                    activeColor: const Color(0xFF14AE5C),
                    onChanged: (val) {
                      setModalState(() => tempHeight = val);
                    },
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () {
                        setState(() {
                          _heightCm = tempHeight;
                          _useCm = tempUseCm;
                        });
                        Navigator.pop(ctx);
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF14AE5C),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 15),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(18),
                        ),
                      ),
                      child: Text(
                        'Done',
                        style: GoogleFonts.dmSans(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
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

  Future<void> _openMacroEditor() async {
    final recommended = _calculateCurrentPlan().toNutritionGoals();
    final current = _customNutritionGoals ?? recommended;
    final edited = await NutritionGoalsEditorSheet.show(
      context,
      initialGoals: current,
      recommendedGoals: recommended,
      persistImmediately: false,
    );
    if (edited != null && mounted) {
      setState(() {
        _customNutritionGoals = edited;
      });
    }
  }

  Future<void> _saveAll() async {
    if (_isSaving) return;
    HapticFeedback.mediumImpact();
    setState(() => _isSaving = true);

    try {
      final recommended = _calculateCurrentPlan().toNutritionGoals();
      final goalsToSave = _customNutritionGoals ?? recommended;

      await Future.wait([
        OnboardingService.patchStep({
          'demographics': {
            'wt': double.parse(_weightKg.toStringAsFixed(1)),
            'ht': double.parse(_heightCm.toStringAsFixed(1)),
          },
          'goals': {
            'fit_goal': OnboardingService.encodeFitnessGoal(
              _selectedGoalTitle,
              '',
            ),
          },
          'fitness': {
            'wo_freq': OnboardingService.encodeWorkoutFrequency(
              _selectedWorkoutDays,
            ),
          },
          'nutrition': {
            'food_pref': OnboardingService.encodeFoodPreference(
              _selectedFoodPreference,
            ),
          },
        }).catchError((_) => const OnboardingResult(success: false)),
        UserAliasService.updateFitness(
          weight: _weightKg,
          height: _heightCm,
          goal: _aliasGoal(),
        ).then<void>((_) {}).catchError((_) {}),
      ]);

      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('user_fitness_goal', _selectedGoalTitle);
        await prefs.setString('user_workout_days', _selectedWorkoutDays);
        await prefs.setString('user_food_preference', _selectedFoodPreference);
      } catch (_) {}

      await NutritionService.updateGoals(goalsToSave);

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Goals & daily nutrition targets updated.'),
          backgroundColor: Color(0xFF14AE5C),
        ),
      );
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Unable to save goals: $e'),
          backgroundColor: Colors.red.shade700,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = _calculateCurrentPlan();
    final activeCalories =
        _customNutritionGoals?.dailyCalories?.round() ?? plan.calories;
    final activeProtein =
        _customNutritionGoals?.dailyProtein?.round() ?? plan.protein;
    final activeCarbs =
        _customNutritionGoals?.dailyCarbs?.round() ?? plan.carbs;
    final activeFat = _customNutritionGoals?.dailyFat?.round() ?? plan.fats;
    final activeFiber =
        _customNutritionGoals?.dailyFiber?.round() ?? plan.fiber;
    final hasCustomTargets = _customNutritionGoals != null;

    final weightText = _useKg
        ? '${_weightKg.toStringAsFixed(1)} kg'
        : '${(_weightKg * 2.20462).round()} lb';
    final totalInches = (_heightCm / 2.54).round();
    final heightText = _useCm
        ? '${_heightCm.round()} cm'
        : "${totalInches ~/ 12}'${totalInches % 12}\" ft";

    return Scaffold(
      backgroundColor: const Color(0xFFF9F9F9),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF9F9F9),
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            color: Color(0xFF0F172A),
            size: 20,
          ),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          'My Goals & Targets',
          style: GoogleFonts.dmSans(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: const Color(0xFF0F172A),
          ),
        ),
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: Color(0xFF14AE5C)),
            )
          : Column(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Live Calorie & Macro Card
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(22),
                            border: Border.all(
                              color: const Color(0xFF14AE5C)
                                  .withValues(alpha: 0.25),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: hasCustomTargets
                                          ? const Color(0xFFFFF4E6)
                                          : const Color(0xFFE8F5E9),
                                      borderRadius: BorderRadius.circular(20),
                                    ),
                                    child: Text(
                                      hasCustomTargets
                                          ? 'Custom Target Active'
                                          : 'Recommended Daily Plan',
                                      style: GoogleFonts.dmSans(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: hasCustomTargets
                                            ? const Color(0xFFD97706)
                                            : const Color(0xFF14AE5C),
                                      ),
                                    ),
                                  ),
                                  const Spacer(),
                                  if (hasCustomTargets)
                                    TextButton(
                                      onPressed: () {
                                        setState(() {
                                          _customNutritionGoals = null;
                                        });
                                      },
                                      style: TextButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                        ),
                                        minimumSize: const Size(0, 32),
                                      ),
                                      child: Text(
                                        'Reset',
                                        style: GoogleFonts.dmSans(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: const Color(0xFF64748B),
                                        ),
                                      ),
                                    ),
                                  TextButton.icon(
                                    onPressed: _openMacroEditor,
                                    icon: const Icon(
                                      Icons.tune_rounded,
                                      size: 15,
                                      color: Color(0xFF14AE5C),
                                    ),
                                    label: Text(
                                      'Customize',
                                      style: GoogleFonts.dmSans(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: const Color(0xFF14AE5C),
                                      ),
                                    ),
                                    style: TextButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                      minimumSize: const Size(0, 32),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  Text(
                                    '$activeCalories',
                                    style: GoogleFonts.dmSans(
                                      fontSize: 38,
                                      fontWeight: FontWeight.w800,
                                      color: const Color(0xFF0F172A),
                                      height: 1.0,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    'kcal / day',
                                    style: GoogleFonts.dmSans(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: const Color(0xFF14AE5C),
                                    ),
                                  ),
                                  const Spacer(),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text(
                                        'BMI ${plan.bmi} (${plan.bmiCategory})',
                                        style: GoogleFonts.dmSans(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: const Color(0xFF64748B),
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        'Water ${(plan.waterMl / 1000.0).toStringAsFixed(1)} L/day',
                                        style: GoogleFonts.dmSans(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: const Color(0xFF64748B),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                              const SizedBox(height: 16),
                              Row(
                                children: [
                                  Expanded(
                                    child: _macroTile(
                                      'Protein',
                                      '${activeProtein}g',
                                      const Color(0xFFFF8A00),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: _macroTile(
                                      'Carbs',
                                      '${activeCarbs}g',
                                      const Color(0xFF1CB162),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: _macroTile(
                                      'Fat',
                                      '${activeFat}g',
                                      const Color(0xFF9B51E0),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: _macroTile(
                                      'Fiber',
                                      '${activeFiber}g',
                                      const Color(0xFF2F80ED),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 20),

                        // Body Metrics
                        _sectionTitle('Body Metrics'),
                        const SizedBox(height: 10),
                        Container(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Column(
                            children: [
                              _metricTile(
                                icon: Icons.monitor_weight_outlined,
                                label: 'Current Weight',
                                value: weightText,
                                onTap: _openWeightSheet,
                              ),
                              const Divider(
                                height: 1,
                                indent: 16,
                                endIndent: 16,
                                color: Color(0xFFF1F5F9),
                              ),
                              _metricTile(
                                icon: Icons.height_rounded,
                                label: 'Height',
                                value: heightText,
                                onTap: _openHeightSheet,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 20),

                        // Fitness Goal
                        _sectionTitle('Primary Fitness Goal'),
                        const SizedBox(height: 10),
                        _chipGroup(
                          options: _goalOptions,
                          selected: _selectedGoalTitle,
                          onSelected: (val) {
                            HapticFeedback.selectionClick();
                            setState(() {
                              _selectedGoalTitle = val;
                            });
                          },
                        ),
                        const SizedBox(height: 20),

                        // Workout Frequency
                        _sectionTitle('Weekly Workouts'),
                        const SizedBox(height: 10),
                        _chipGroup(
                          options: _workoutDayOptions,
                          selected: _selectedWorkoutDays,
                          onSelected: (val) {
                            HapticFeedback.selectionClick();
                            setState(() {
                              _selectedWorkoutDays = val;
                            });
                          },
                        ),
                        const SizedBox(height: 20),

                        // Dietary Preference
                        _sectionTitle('Dietary Preference'),
                        const SizedBox(height: 10),
                        _chipGroup(
                          options: _foodPrefOptions,
                          selected: _selectedFoodPreference,
                          onSelected: (val) {
                            HapticFeedback.selectionClick();
                            setState(() {
                              _selectedFoodPreference = val;
                            });
                          },
                        ),
                      ],
                    ),
                  ),
                ),

                // Sticky Save Footer
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 8, 18, 14),
                    child: SizedBox(
                      width: double.infinity,
                      height: 54,
                      child: ElevatedButton(
                        onPressed: _isSaving ? null : _saveAll,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF14AE5C),
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(27),
                          ),
                        ),
                        child: _isSaving
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.2,
                                  color: Colors.white,
                                ),
                              )
                            : Text(
                                'Save Goals',
                                style: GoogleFonts.dmSans(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _sectionTitle(String text) {
    return Text(
      text,
      style: GoogleFonts.dmSans(
        fontSize: 14,
        fontWeight: FontWeight.w700,
        color: const Color(0xFF475569),
      ),
    );
  }

  Widget _macroTile(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          Text(
            label,
            style: GoogleFonts.dmSans(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            style: GoogleFonts.dmSans(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _metricTile({
    required IconData icon,
    required String label,
    required String value,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        child: Row(
          children: [
            Icon(icon, size: 20, color: const Color(0xFF14AE5C)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: GoogleFonts.dmSans(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: const Color(0xFF0F172A),
                ),
              ),
            ),
            Text(
              value,
              style: GoogleFonts.dmSans(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: const Color(0xFF14AE5C),
              ),
            ),
            const SizedBox(width: 6),
            const Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: Color(0xFF94A3B8),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chipGroup({
    required List<String> options,
    required String selected,
    required ValueChanged<String> onSelected,
  }) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: options.map((opt) {
        final isSelected = opt == selected;
        return GestureDetector(
          onTap: () => onSelected(opt),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: isSelected
                  ? const Color(0xFF14AE5C).withValues(alpha: 0.12)
                  : Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isSelected
                    ? const Color(0xFF14AE5C)
                    : const Color(0xFFE2E8F0),
                width: isSelected ? 1.5 : 1.0,
              ),
            ),
            child: Text(
              opt,
              style: GoogleFonts.dmSans(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: isSelected
                    ? const Color(0xFF14AE5C)
                    : const Color(0xFF334155),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildUnitToggle({
    required String leftLabel,
    required String rightLabel,
    required bool isLeftSelected,
    required ValueChanged<bool> onSelectLeft,
  }) {
    return Container(
      width: 110,
      height: 36,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: () => onSelectLeft(true),
              child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: isLeftSelected
                      ? const Color(0xFF14AE5C)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Text(
                  leftLabel,
                  style: GoogleFonts.dmSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: isLeftSelected
                        ? Colors.white
                        : const Color(0xFF64748B),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: GestureDetector(
              onTap: () => onSelectLeft(false),
              child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: !isLeftSelected
                      ? const Color(0xFF14AE5C)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Text(
                  rightLabel,
                  style: GoogleFonts.dmSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: !isLeftSelected
                        ? Colors.white
                        : const Color(0xFF64748B),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
