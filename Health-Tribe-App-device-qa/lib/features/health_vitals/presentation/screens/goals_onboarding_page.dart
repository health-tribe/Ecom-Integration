import 'dart:math' as math;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/models/tribe_match_model.dart';
import 'package:health_tribe_app/core/models/user_profile_extended_model.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/health_sync_service.dart';
import 'package:health_tribe_app/core/services/nutrition_service.dart';
import 'package:health_tribe_app/core/services/onboarding_service.dart';
import 'package:health_tribe_app/core/services/user_alias_service.dart';
import 'package:health_tribe_app/core/utils/calorie_plan_calculator.dart';
import 'package:health_tribe_app/app/scaffold/bottomnavigation.dart';
import 'package:health_tribe_app/features/matching/screens/buddy_matching_screen.dart';
import 'package:health_tribe_app/features/matching/screens/tribe_selection_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/features/auth/presentation/auth_switch_gate.dart';
import 'package:health_tribe_app/features/nutrition/presentation/widgets/nutrition_goals_editor_sheet.dart';

enum GoalsOnboardingMode { full, goalsOnly }

class GoalsOnboardingPage extends ConsumerStatefulWidget {
  final VoidCallback? onComplete;
  final VoidCallback? onBack;
  final GoalsOnboardingMode mode;

  const GoalsOnboardingPage({
    super.key,
    this.onComplete,
    this.onBack,
    this.mode = GoalsOnboardingMode.full,
  });

  @override
  ConsumerState<GoalsOnboardingPage> createState() => _GoalsOnboardingPageState();
}

class _GoalsOnboardingPageState extends ConsumerState<GoalsOnboardingPage> {
  int _currentStep = 1;
  static const int _totalSteps = 12;
  static const int _lastInputStep = 11;
  static const List<int> _goalsOnlySteps = [3, 4, 5];

  // Step 1: Gender
  UserGender? _selectedGender;

  // Step 2: Age Category
  String _selectedAgeCategory = '18-25';
  int _selectedYear = 2003;
  int _selectedMonth = 1;
  int _selectedDay = 1;

  // Step 3: Current Weight
  bool _isWeightKg = true;
  double _weightKg = 70.0;

  // Step 4: Height
  bool _isHeightCm = true;
  double _heightCm = 170.0;

  // Target weight for internal calculations
  double _targetWeightKg = 70.0;

  // Step 5: Fitness Goal
  String _selectedFitnessGoalTitle = 'Weight Loss';
  final TextEditingController _customGoalController = TextEditingController();

  // Step 6: Objective
  final Set<String> _selectedObjectives = {'Get Inspired'};
  final TextEditingController _customObjectiveController = TextEditingController();

  // Step 7: Health Issues
  final Set<String> _selectedHealthIssues = {'No Issues'};
  final TextEditingController _customHealthIssueController = TextEditingController();

  // Step 8: Fitness - Workout Frequency
  String _selectedWorkoutDays = '3–4 days';

  // Step 9: Fitness Interest - Workout Form
  final Set<String> _selectedWorkoutForms = {'Running'};
  final TextEditingController _customWorkoutFormController = TextEditingController();

  // Step 10: Nutrition - Food Preference
  String _selectedFoodPreference = 'Pure Vegetarian';

  // Step 11: Health & CGM Data Access
  bool _healthKitAccessGranted = false;
  bool _cgmDataEnabled = false;

  bool _showCuratingScreen = false;
  bool _isSaving = false;
  bool _isSavingStep = false;
  bool _onboardingCompletedOnServer = false;
  List<TribeMatch> _completedTribeMatches = const [];
  NutritionGoals? _customNutritionGoals;

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message, style: GoogleFonts.dmSans()),
        backgroundColor: Colors.red.shade700,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  bool get _isGoalsOnly => widget.mode == GoalsOnboardingMode.goalsOnly;
  int get _visibleTotalSteps => _isGoalsOnly ? _goalsOnlySteps.length : _totalSteps;

  int get _visibleStep {
    if (!_isGoalsOnly) return _currentStep;
    final index = _goalsOnlySteps.indexOf(_currentStep);
    return index < 0 ? 1 : index + 1;
  }

  bool get _isFinalVisibleStep => _visibleStep == _visibleTotalSteps;
  bool get _canGoBackWithinFlow => _isGoalsOnly
      ? _visibleStep > 1
      : (_currentStep > 1 && _currentStep <= _lastInputStep);

  @override
  void initState() {
    super.initState();
    if (_isGoalsOnly) {
      _currentStep = _goalsOnlySteps.first;
    }
    _prefillExistingProfile();
  }

  @override
  void dispose() {
    _customGoalController.dispose();
    _customObjectiveController.dispose();
    _customHealthIssueController.dispose();
    _customWorkoutFormController.dispose();
    super.dispose();
  }

  Future<void> _prefillExistingProfile() async {
    try {
      final onboardingRes = await OnboardingService.getOnboarding();
      if (!mounted) return;

      if (onboardingRes.success && onboardingRes.data != null) {
        final data = onboardingRes.data!;
        final demo = data['demographics'] as Map<String, dynamic>?;
        final goals = data['goals'] as Map<String, dynamic>?;
        final health = data['health'] as Map<String, dynamic>?;
        final fitness = data['fitness'] as Map<String, dynamic>?;
        final nutrition = data['nutrition'] as Map<String, dynamic>?;
        final integrations = data['integrations'] as Map<String, dynamic>?;

        setState(() {
          if (demo != null) {
            final gen = demo['gen']?.toString().toLowerCase();
            if (gen == 'male') _selectedGender = UserGender.male;
            if (gen == 'female') _selectedGender = UserGender.female;
            if (gen == 'other') _selectedGender = UserGender.other;

            final ageCat = demo['age_cat']?.toString();
            if (ageCat != null && ageCat.isNotEmpty) {
              _selectedAgeCategory = ageCat;
              _selectedYear =
                  DateTime.now().year -
                  CaloriePlanCalculator.ageFromCategory(ageCat);
            }

            final wt = demo['wt'];
            if (wt is num && wt > 0) {
              _weightKg = wt.toDouble();
              _targetWeightKg = wt.toDouble();
            }

            final ht = demo['ht'];
            if (ht is num && ht > 0) {
              _heightCm = ht.toDouble();
            }
          }

          if (goals != null) {
            final fitGoal = goals['fit_goal']?.toString();
            if (fitGoal != null && fitGoal.isNotEmpty) {
              final (uiTitle, custom) = OnboardingService.decodeFitnessGoal(fitGoal);
              _selectedFitnessGoalTitle = uiTitle;
              if (custom != null) _customGoalController.text = custom;
            }

            final joinGoals = goals['join_goals'];
            if (joinGoals is List && joinGoals.isNotEmpty) {
              final (uiList, custom) = OnboardingService.decodeObjectives(joinGoals);
              _selectedObjectives..clear()..addAll(uiList);
              if (custom != null) _customObjectiveController.text = custom;
            }
          }

          if (health != null) {
            final issues = health['hlth_issues'];
            if (issues is List && issues.isNotEmpty) {
              final (uiList, custom) = OnboardingService.decodeHealthIssues(issues);
              _selectedHealthIssues..clear()..addAll(uiList);
              if (custom != null) _customHealthIssueController.text = custom;
            }
          }

          if (fitness != null) {
            final freq = fitness['wo_freq']?.toString();
            if (freq != null && freq.isNotEmpty) {
              _selectedWorkoutDays = OnboardingService.decodeWorkoutFrequency(freq);
            }

            final prefs = fitness['wo_pref'];
            if (prefs is List && prefs.isNotEmpty) {
              final (uiList, custom) = OnboardingService.decodeWorkoutPrefs(prefs);
              _selectedWorkoutForms..clear()..addAll(uiList);
              if (custom != null) _customWorkoutFormController.text = custom;
            }
          }

          if (nutrition != null) {
            final food = nutrition['food_pref']?.toString();
            if (food != null && food.isNotEmpty) {
              _selectedFoodPreference = OnboardingService.decodeFoodPreference(food);
            }
          }

          if (integrations != null) {
            final hlth = integrations['hlth_data'];
            if (hlth is bool) {
              _healthKitAccessGranted = hlth;
            }
          }
        });

        if (onboardingRes.progress?.completed == true) {
          final officialTribeId = await OnboardingService.checkOfficialTribeMembership();
          if (!mounted) return;
          if (officialTribeId != null) {
            ref.read(goalsOnboardingCompletedProvider.notifier).state = true;
            try {
              final prefs = await SharedPreferences.getInstance();
              await prefs.setBool('has_completed_goals_onboarding', true);
            } catch (_) {}

            if (widget.onComplete != null) {
              widget.onComplete!();
            } else {
              Navigator.pushAndRemoveUntil(
                context,
                MaterialPageRoute(builder: (_) => const BottomNavShell()),
                (route) => false,
              );
            }
            return;
          } else {
            final matches = onboardingRes.tribeMatches.isNotEmpty
                ? onboardingRes.tribeMatches
                : await OnboardingService.getTribeMatches();
            if (!mounted) return;
            Navigator.pushReplacement(
              context,
              MaterialPageRoute(
                builder: (_) => TribeSelectionScreen(
                  tribeMatches: matches,
                  onExplore: () {
                    if (widget.onComplete != null) {
                      widget.onComplete!();
                    } else {
                      Navigator.pushAndRemoveUntil(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const BottomNavShell(
                            initialIndex: ShellPageIndex.discover,
                          ),
                        ),
                        (route) => false,
                      );
                    }
                  },
                ),
              ),
            );
            return;
          }
        }
        return;
      }
    } catch (_) {}

    try {
      final prefs = await SharedPreferences.getInstance();
      final savedAgeCategory = prefs.getString('user_age_category');
      final savedGoal = prefs.getString('user_fitness_goal');
      final savedObjectives = prefs.getStringList('user_objectives');
      final savedHealthIssues = prefs.getStringList('user_health_issues');
      final savedWorkoutDays = prefs.getString('user_workout_days');
      final savedWorkoutForms = prefs.getStringList('user_workout_forms');
      final savedFoodPref = prefs.getString('user_food_preference');
      final savedCgm = prefs.getBool('user_cgm_enabled');
      final savedHealthGranted = prefs.getBool('user_health_data_granted');
      final savedCustomGoal = prefs.getString('user_custom_fitness_goal');
      final savedCustomObjective = prefs.getString('user_custom_objective');
      final savedCustomHealthIssue = prefs.getString('user_custom_health_issue');
      final savedCustomWorkoutForm = prefs.getString('user_custom_workout_form');

      final profile = await UserAliasService.getProfile();
      if (!mounted) return;
      setState(() {
        if (profile.weightKg != null && profile.weightKg! > 0) {
          _weightKg = profile.weightKg!;
          _targetWeightKg = profile.weightKg!;
        }
        if (profile.heightCm != null && profile.heightCm! > 0) {
          _heightCm = profile.heightCm!;
        }
        if (profile.gender != UserGender.unknown) {
          _selectedGender = profile.gender;
        }
        final dob = DateTime.tryParse(profile.dateOfBirth);
        if (dob != null) {
          _selectedYear = dob.year;
          _selectedMonth = dob.month;
          _selectedDay = dob.day;
        }
        if (savedAgeCategory != null && savedAgeCategory.isNotEmpty) {
          if (savedAgeCategory.contains('18')) {
            _selectedAgeCategory = '18-25';
          } else if (savedAgeCategory.contains('26')) {
            _selectedAgeCategory = '26-35';
          } else if (savedAgeCategory.contains('36') || savedAgeCategory.contains('43')) {
            _selectedAgeCategory = '36-45';
          } else if (savedAgeCategory.contains('46') || savedAgeCategory.contains('50')) {
            _selectedAgeCategory = '46-55';
          } else if (savedAgeCategory.contains('55')) {
            _selectedAgeCategory = '55+';
          } else {
            _selectedAgeCategory = savedAgeCategory;
          }
        }
        if (savedGoal != null && savedGoal.isNotEmpty) {
          final lower = savedGoal.toLowerCase();
          if (lower.contains('loss')) {
            _selectedFitnessGoalTitle = 'Weight Loss';
          } else if (lower.contains('muscle') || lower.contains('grain')) {
            _selectedFitnessGoalTitle = 'Muscle Gain';
          } else if (lower.contains('maintain')) {
            _selectedFitnessGoalTitle = 'Maintain Weight';
          } else if (lower.contains('endurance')) {
            _selectedFitnessGoalTitle = 'Endurance';
          } else if (lower.contains('nutrition')) {
            _selectedFitnessGoalTitle = 'Improve Nutrition';
          } else if (lower.contains('gain')) {
            _selectedFitnessGoalTitle = 'Weight Gain';
          } else if (lower.contains('other')) {
            _selectedFitnessGoalTitle = 'Other';
          } else {
            _selectedFitnessGoalTitle = savedGoal;
          }
        } else {
          final title = _titleForFitnessGoal(profile.fitnessGoal);
          if (title != null) _selectedFitnessGoalTitle = title;
        }
        if (savedObjectives != null && savedObjectives.isNotEmpty) {
          _selectedObjectives.clear();
          for (final obj in savedObjectives) {
            final l = obj.toLowerCase();
            if (l.contains('inspired')) {
              _selectedObjectives.add('Get Inspired');
            } else if (l.contains('connect') || l.contains('like me')) {
              _selectedObjectives.add('Connect with Like-Minded People');
            } else if (l.contains('motivation')) {
              _selectedObjectives.add('Get Motivation');
            } else if (l.contains('update')) {
              _selectedObjectives.add('Share Updates');
            } else if (l.contains('other')) {
              _selectedObjectives.add('Other');
            } else {
              _selectedObjectives.add(obj);
            }
          }
        }
        if (savedHealthIssues != null && savedHealthIssues.isNotEmpty) {
          _selectedHealthIssues.clear();
          for (final issue in savedHealthIssues) {
            final l = issue.toLowerCase();
            if (l.contains('no issue')) {
              _selectedHealthIssues.add('No Issues');
            } else if (l.contains('fatty')) {
              _selectedHealthIssues.add('Fatty Liver');
            } else if (l.contains('heart')) {
              _selectedHealthIssues.add('Heart-Related Condition');
            } else if (l.contains('other')) {
              _selectedHealthIssues.add('Other');
            } else {
              _selectedHealthIssues.add(issue);
            }
          }
        }
        if (savedWorkoutDays != null && savedWorkoutDays.isNotEmpty) {
          if (savedWorkoutDays.startsWith('0')) {
            _selectedWorkoutDays = '0 days';
          } else if (savedWorkoutDays.contains('1') || savedWorkoutDays.contains('2')) {
            _selectedWorkoutDays = '1–2 days';
          } else if (savedWorkoutDays.contains('3') || savedWorkoutDays.contains('4')) {
            _selectedWorkoutDays = '3–4 days';
          } else if (savedWorkoutDays.contains('5') || savedWorkoutDays.contains('6') || savedWorkoutDays.contains('7')) {
            _selectedWorkoutDays = '5+ days';
          } else {
            _selectedWorkoutDays = savedWorkoutDays;
          }
        }
        if (savedWorkoutForms != null && savedWorkoutForms.isNotEmpty) {
          _selectedWorkoutForms.clear();
          for (final form in savedWorkoutForms) {
            final l = form.toLowerCase();
            if (l.contains('weight') || l.contains('lifting')) {
              _selectedWorkoutForms.add('Weight Lifting');
            } else if (l.contains('yoga')) {
              _selectedWorkoutForms.add('Yoga');
            } else if (l.contains('other')) {
              _selectedWorkoutForms.add('Other');
            } else {
              _selectedWorkoutForms.add(form);
            }
          }
        }
        if (savedFoodPref != null && savedFoodPref.isNotEmpty) {
          final l = savedFoodPref.toLowerCase();
          if (l.contains('pure') || l.contains('veget')) {
            _selectedFoodPreference = 'Pure Vegetarian';
          } else if (l.contains('egg')) {
            _selectedFoodPreference = 'Eggetarian (With Eggs)';
          } else if (l.contains('meat') || l.contains('pultry') || l.contains('poultry')) {
            _selectedFoodPreference = 'Non-Vegetarian (Meat & Poultry)';
          } else if (l.contains('vegan')) {
            _selectedFoodPreference = 'Vegan';
          } else {
            _selectedFoodPreference = savedFoodPref;
          }
        }
        if (savedCgm != null) {
          _cgmDataEnabled = savedCgm;
        }
        if (savedHealthGranted != null) {
          _healthKitAccessGranted = savedHealthGranted;
        }
        if (savedCustomGoal != null) _customGoalController.text = savedCustomGoal;
        if (savedCustomObjective != null) _customObjectiveController.text = savedCustomObjective;
        if (savedCustomHealthIssue != null) _customHealthIssueController.text = savedCustomHealthIssue;
        if (savedCustomWorkoutForm != null) _customWorkoutFormController.text = savedCustomWorkoutForm;
      });
    } catch (_) {
      // Keep default values if profile loading fails.
    }
  }

  bool _validateCurrentStep() {
    switch (_currentStep) {
      case 1:
        if (_selectedGender == null || _selectedGender == UserGender.unknown) {
          _showError('Please select your gender');
          return false;
        }
        break;
      case 2:
        if (_selectedAgeCategory.isEmpty) {
          _showError('Please select your age category');
          return false;
        }
        break;
      case 3:
        if (_weightKg <= 0 || _weightKg >= 1000) {
          _showError('Please enter a valid weight');
          return false;
        }
        break;
      case 4:
        if (_heightCm <= 0 || _heightCm >= 300) {
          _showError('Please enter a valid height');
          return false;
        }
        break;
      case 5:
        if (_selectedFitnessGoalTitle.isEmpty) {
          _showError('Please select a fitness goal');
          return false;
        }
        if (_selectedFitnessGoalTitle == 'Other' && _customGoalController.text.trim().isEmpty) {
          _showError('Please specify your goal for Other');
          return false;
        }
        break;
      case 6:
        if (_selectedObjectives.isEmpty) {
          _showError('Please select at least one objective');
          return false;
        }
        if (_selectedObjectives.contains('Other') && _customObjectiveController.text.trim().isEmpty) {
          _showError('Please specify your objective for Other');
          return false;
        }
        break;
      case 7:
        if (_selectedHealthIssues.isEmpty) {
          _showError('Please select a health issue or No Issues');
          return false;
        }
        if (_selectedHealthIssues.contains('Other') && _customHealthIssueController.text.trim().isEmpty) {
          _showError('Please specify your health issue for Other');
          return false;
        }
        break;
      case 8:
        if (_selectedWorkoutDays.isEmpty) {
          _showError('Please select your workout frequency');
          return false;
        }
        break;
      case 9:
        if (_selectedWorkoutForms.isEmpty) {
          _showError('Please select at least one workout style');
          return false;
        }
        if (_selectedWorkoutForms.contains('Other') && _customWorkoutFormController.text.trim().isEmpty) {
          _showError('Please specify your workout style for Other');
          return false;
        }
        break;
      case 10:
        if (_selectedFoodPreference.isEmpty) {
          _showError('Please select your food preference');
          return false;
        }
        break;
    }
    return true;
  }

  Map<String, dynamic>? _payloadForCurrentStep() {
    switch (_currentStep) {
      case 1:
        final gen = _selectedGender == UserGender.female
            ? 'female'
            : _selectedGender == UserGender.other
                ? 'other'
                : 'male';
        return {
          'demographics': {'gen': gen}
        };
      case 2:
        return {
          'demographics': {'age_cat': _selectedAgeCategory}
        };
      case 3:
        return {
          'demographics': {'wt': double.parse(_weightKg.toStringAsFixed(1))}
        };
      case 4:
        return {
          'demographics': {'ht': double.parse(_heightCm.toStringAsFixed(1))}
        };
      case 5:
        return {
          'goals': {
            'fit_goal': OnboardingService.encodeFitnessGoal(
              _selectedFitnessGoalTitle,
              _customGoalController.text,
            ),
          }
        };
      case 6:
        return {
          'goals': {
            'join_goals': OnboardingService.encodeObjectives(
              _selectedObjectives.toList(),
              _customObjectiveController.text,
            ),
          }
        };
      case 7:
        return {
          'health': {
            'hlth_issues': OnboardingService.encodeHealthIssues(
              _selectedHealthIssues.toList(),
              _customHealthIssueController.text,
            ),
          }
        };
      case 8:
        return {
          'fitness': {
            'wo_freq': OnboardingService.encodeWorkoutFrequency(_selectedWorkoutDays),
          }
        };
      case 9:
        return {
          'fitness': {
            'wo_pref': OnboardingService.encodeWorkoutPrefs(
              _selectedWorkoutForms.toList(),
              _customWorkoutFormController.text,
            ),
          }
        };
      case 10:
        return {
          'nutrition': {
            'food_pref': OnboardingService.encodeFoodPreference(_selectedFoodPreference),
          }
        };
      case 11:
        return {
          'integrations': {
            'hlth_data': _healthKitAccessGranted ? true : null,
          }
        };
      default:
        return null;
    }
  }

  Future<void> _nextStep() async {
    HapticFeedback.lightImpact();
    if (!_isGoalsOnly && _currentStep == _totalSteps) {
      await _finishAfterPlanReveal();
      return;
    }
    if (!_validateCurrentStep()) return;

    if (_isGoalsOnly) {
      final index = _goalsOnlySteps.indexOf(_currentStep);
      if (index >= 0 && index < _goalsOnlySteps.length - 1) {
        setState(() {
          _currentStep = _goalsOnlySteps[index + 1];
        });
      } else {
        await _saveData();
      }
      return;
    }

    if (_currentStep < _lastInputStep) {
      final payload = _payloadForCurrentStep();
      if (payload != null) {
        setState(() => _isSavingStep = true);
        final patchRes = await OnboardingService.patchStep(payload);
        if (!mounted) return;
        setState(() => _isSavingStep = false);
        if (!patchRes.success) {
          _showError(patchRes.error ?? 'Failed to save answer. Please try again.');
          return;
        }
      }
      setState(() {
        _currentStep++;
      });
    } else {
      // Step 11 is the final questionnaire input; curate & reveal Calorie Plan (Step 12)
      await _completeAndShowPlan();
    }
  }

  void _prevStep() {
    HapticFeedback.lightImpact();
    if (_isGoalsOnly) {
      final index = _goalsOnlySteps.indexOf(_currentStep);
      if (index > 0) {
        setState(() {
          _currentStep = _goalsOnlySteps[index - 1];
        });
      }
      return;
    }

    if (_currentStep > 1 && _currentStep <= _lastInputStep) {
      setState(() {
        _currentStep--;
      });
    }
  }

  void _skipStep() {
    HapticFeedback.lightImpact();
    if (_currentStep == _lastInputStep) {
      _healthKitAccessGranted = false;
      _completeAndShowPlan();
    } else if (_currentStep < _lastInputStep) {
      _nextStep();
    }
  }

  FitnessGoal _selectedFitnessGoal() {
    final lower = _selectedFitnessGoalTitle.toLowerCase();
    if (lower.contains('loss')) return FitnessGoal.weightLoss;
    if (lower.contains('grain') || (lower.contains('gain') && lower.contains('muscle'))) {
      return FitnessGoal.muscleGain;
    }
    if (lower.contains('weight gain')) return FitnessGoal.weightGain;
    if (lower.contains('nutrition')) return FitnessGoal.improveNutrition;
    if (lower.contains('endurance')) {
      return FitnessGoal.endurance;
    }
    if (lower.contains('maintain')) return FitnessGoal.maintenance;
    return FitnessGoal.maintenance;
  }

  /// `/api/user/fitness` only accepts `weight_loss`, `muscle_gain`, `maintenance`, `endurance`.
  FitnessGoal _aliasFitnessGoal() {
    final goal = _selectedFitnessGoal();
    switch (goal) {
      case FitnessGoal.weightLoss:
      case FitnessGoal.muscleGain:
      case FitnessGoal.maintenance:
      case FitnessGoal.endurance:
        return goal;
      case FitnessGoal.weightGain:
      case FitnessGoal.improveNutrition:
      case FitnessGoal.unknown:
        return FitnessGoal.maintenance;
    }
  }

  String? _titleForFitnessGoal(FitnessGoal goal) {
    switch (goal) {
      case FitnessGoal.weightLoss:
        return 'Weight Loss';
      case FitnessGoal.muscleGain:
        return 'Muscle Gain';
      case FitnessGoal.maintenance:
        return 'Maintain Weight';
      case FitnessGoal.endurance:
        return 'Endurance';
      case FitnessGoal.weightGain:
        return 'Weight Gain';
      case FitnessGoal.improveNutrition:
        return 'Improve Nutrition';
      default:
        return null;
    }
  }

  int getAge() {
    final now = DateTime.now();
    int age = now.year - _selectedYear;
    if (now.month < _selectedMonth ||
        (now.month == _selectedMonth && now.day < _selectedDay)) {
      age--;
    }
    return age.clamp(18, 120);
  }

  Future<void> _persistLocalProfileAndGoals({
    required bool markOnboardingDone,
  }) async {
    // Fallback compatibility updates for legacy/profile readers
    try {
      await UserAliasService.updateFitness(
        weight: _weightKg,
        height: _heightCm,
        goal: _aliasFitnessGoal(),
      );
    } catch (_) {}

    if (markOnboardingDone &&
        _selectedGender != null &&
        _selectedGender != UserGender.unknown) {
      try {
        await UserAliasService.updateProfile(gender: _selectedGender);
      } catch (_) {}
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('user_age_category', _selectedAgeCategory);
      await prefs.setString('user_fitness_goal', _selectedFitnessGoalTitle);
      await prefs.setStringList('user_objectives', _selectedObjectives.toList());
      await prefs.setStringList('user_health_issues', _selectedHealthIssues.toList());
      await prefs.setString('user_workout_days', _selectedWorkoutDays);
      await prefs.setStringList('user_workout_forms', _selectedWorkoutForms.toList());
      await prefs.setString('user_food_preference', _selectedFoodPreference);
      await prefs.setBool('user_health_data_granted', _healthKitAccessGranted);
      await prefs.setBool('has_completed_goals_onboarding', true);
      await prefs.setBool('has_seen_goals_form', true);
      if (_customGoalController.text.trim().isNotEmpty) {
        await prefs.setString('user_custom_fitness_goal', _customGoalController.text.trim());
      }
      if (_customObjectiveController.text.trim().isNotEmpty) {
        await prefs.setString('user_custom_objective', _customObjectiveController.text.trim());
      }
      if (_customHealthIssueController.text.trim().isNotEmpty) {
        await prefs.setString('user_custom_health_issue', _customHealthIssueController.text.trim());
      }
      if (_customWorkoutFormController.text.trim().isNotEmpty) {
        await prefs.setString('user_custom_workout_form', _customWorkoutFormController.text.trim());
      }
    } catch (e) {
      debugPrint('Failed to save questionnaire prefs: $e');
    }

    try {
      final calculatedGoals =
          _customNutritionGoals ?? _computePlanResult().toNutritionGoals();
      await NutritionService.updateGoals(calculatedGoals);
    } catch (e) {
      debugPrint('Failed to save nutrition goals: $e');
    }
  }

  /// Completes backend onboarding after Step 11, animates the curating screen,
  /// saves personalized NutritionGoals, and reveals Step 12.
  Future<void> _completeAndShowPlan() async {
    setState(() {
      _showCuratingScreen = true;
      _isSaving = true;
    });

    final startedAt = DateTime.now();

    try {
      if (!_onboardingCompletedOnServer) {
        if (_healthKitAccessGranted) {
          await OnboardingService.patchStep({
            'integrations': {'hlth_data': true},
          });
        }

        final completeRes = await OnboardingService.complete();
        if (!completeRes.success && completeRes.progress?.completed != true) {
          if (!mounted) return;
          setState(() {
            _showCuratingScreen = false;
            _isSaving = false;
          });
          final errMsg = completeRes.error ??
              (completeRes.errorFields.isNotEmpty
                  ? 'Please complete required fields: ${completeRes.errorFields.join(", ")}'
                  : 'Failed to complete onboarding.');
          _showError(errMsg);
          return;
        }

        _onboardingCompletedOnServer = true;
        _completedTribeMatches = completeRes.tribeMatches;
      }

      await _persistLocalProfileAndGoals(markOnboardingDone: true);

      const minCuratingDuration = Duration(milliseconds: 1800);
      final elapsed = DateTime.now().difference(startedAt);
      if (elapsed < minCuratingDuration) {
        await Future.delayed(minCuratingDuration - elapsed);
      }

      if (!mounted) return;
      setState(() {
        _showCuratingScreen = false;
        _isSaving = false;
        _currentStep = _totalSteps;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _showCuratingScreen = false;
        _isSaving = false;
      });
      _showError('Failed to finalize onboarding: ${error.toString()}');
    }
  }

  Future<void> _finishAfterPlanReveal() async {
    ref.read(goalsOnboardingCompletedProvider.notifier).state = true;
    final currentUserId = await ApiService.userId;
    if (currentUserId != null && currentUserId.isNotEmpty) {
      ref.invalidate(onboardingStageProvider(currentUserId));
    }

    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => BuddyMatchingScreen(
          tribeMatches: _completedTribeMatches,
          onExplore: () {
            if (widget.onComplete != null) {
              widget.onComplete!();
            } else {
              Navigator.pushAndRemoveUntil(
                context,
                MaterialPageRoute(
                  builder: (_) => const BottomNavShell(
                    initialIndex: ShellPageIndex.discover,
                  ),
                ),
                (route) => false,
              );
            }
          },
        ),
      ),
    );
  }

  Future<void> _saveData() async {
    setState(() => _isSaving = true);

    try {
      if (!_isGoalsOnly) {
        if (_healthKitAccessGranted) {
          await OnboardingService.patchStep({
            'integrations': {'hlth_data': true}
          });
        }

        final completeRes = await OnboardingService.complete();
        if (!completeRes.success && completeRes.progress?.completed != true) {
          if (!mounted) return;
          final errMsg = completeRes.error ??
              (completeRes.errorFields.isNotEmpty
                  ? 'Please complete required fields: ${completeRes.errorFields.join(", ")}'
                  : 'Failed to complete onboarding.');
          _showError(errMsg);
          return;
        }
        _completedTribeMatches = completeRes.tribeMatches;
      }

      await _persistLocalProfileAndGoals(markOnboardingDone: !_isGoalsOnly);

      // Mark onboarding completed in provider using this widget's own alive ref
      ref.read(goalsOnboardingCompletedProvider.notifier).state = true;
      final currentUserId = await ApiService.userId;
      if (currentUserId != null && currentUserId.isNotEmpty) {
        ref.invalidate(onboardingStageProvider(currentUserId));
      }

      if (_isGoalsOnly) {
        if (widget.onComplete != null) {
          widget.onComplete!();
        } else {
          if (!mounted) return;
          Navigator.pushAndRemoveUntil(
            context,
            MaterialPageRoute(builder: (_) => const BottomNavShell()),
            (route) => false,
          );
        }
      } else {
        if (!mounted) return;
        await _finishAfterPlanReveal();
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to save profile: ${error.toString()}'),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  void _exitFlow() {
    ref.read(goalsOnboardingCompletedProvider.notifier).state = true;
    if (widget.onBack != null) {
      widget.onBack!();
    } else {
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => const BottomNavShell()),
        (route) => false,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_showCuratingScreen) {
      return const PopScope(
        canPop: false,
        child: Scaffold(
          backgroundColor: Color(0xFFF9F9F9),
          body: SafeArea(child: _CuratingScreenAnimation()),
        ),
      );
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (!_isGoalsOnly && _currentStep == _totalSteps) {
          _finishAfterPlanReveal();
        } else if (_canGoBackWithinFlow) {
          _prevStep();
        } else {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              _exitFlow();
            }
          });
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFF9F9F9),
        body: SafeArea(
          child: _isSaving
              ? const Center(child: CircularProgressIndicator(color: Color(0xFF1CB162)))
              : Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Column(
                    children: [
                      const SizedBox(height: 12),
                      _buildTopBar(),
                      const SizedBox(height: 12),
                      _buildProgressBar(),
                      const SizedBox(height: 24),
                      Expanded(
                        child: SingleChildScrollView(
                          physics: const BouncingScrollPhysics(),
                          child: _buildStepContent(),
                        ),
                      ),
                      _buildNextButton(),
                      const SizedBox(height: 20),
                    ],
                  ),
                ),
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    final isFinalStep = !_isGoalsOnly && _currentStep == _totalSteps;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        if (isFinalStep)
          const SizedBox(width: 48)
        else
          IconButton(
            icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Color(0xFF24262D), size: 22),
            onPressed: () {
              HapticFeedback.lightImpact();
              _canGoBackWithinFlow ? _prevStep() : _exitFlow();
            },
          ),
        if (isFinalStep)
          Column(
            children: [
              Text(
                'Step $_totalSteps/$_totalSteps',
                style: GoogleFonts.dmSans(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: const Color(0xFF1CB162),
                ),
              ),
              const SizedBox(height: 6),
              Container(
                width: 20,
                height: 20,
                decoration: const BoxDecoration(
                  color: Color(0xFF1CB162),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.check,
                  color: Colors.white,
                  size: 13,
                ),
              ),
            ],
          )
        else
          Text(
            'Step $_visibleStep/$_visibleTotalSteps',
            style: GoogleFonts.dmSans(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: const Color(0xFFA2A8B0),
            ),
          ),
        if (isFinalStep)
          const SizedBox(width: 48)
        else if (_isGoalsOnly)
          const SizedBox(width: 48)
        else
          TextButton(
            onPressed: _skipStep,
            child: Text(
              'Skip',
              style: GoogleFonts.dmSans(
                color: const Color(0xFF1CB162),
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildProgressBar() {
    return Row(
      children: List.generate(_visibleTotalSteps, (index) {
        final stepNum = index + 1;
        final isActive = stepNum <= _visibleStep;
        return Expanded(
          child: Container(
            margin: EdgeInsets.only(
              right: index == _visibleTotalSteps - 1 ? 0 : 6,
            ),
            height: 4,
            decoration: BoxDecoration(
              color: isActive ? const Color(0xFF1CB162) : const Color(0xFFE2E8F0),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        );
      }),
    );
  }

  Widget _buildStepContent() {
    switch (_currentStep) {
      case 1:
        return _buildGenderStep();
      case 2:
        return _buildAgeCategoryStep();
      case 3:
        return _buildCurrentWeightStep();
      case 4:
        return _buildHeightStep();
      case 5:
        return _buildFitnessGoalStep();
      case 6:
        return _buildObjectiveStep();
      case 7:
        return _buildHealthIssuesStep();
      case 8:
        return _buildWorkoutFrequencyStep();
      case 9:
        return _buildWorkoutInterestStep();
      case 10:
        return _buildFoodPreferenceStep();
      case 11:
        return _buildHealthDataAccessStep();
      case 12:
        return _buildCaloriePlanStep();
      default:
        return const SizedBox.shrink();
    }
  }

  // ==========================================
  // STEP 1: GENDER
  // ==========================================
  Widget _buildGenderStep() {
    final isMaleSelected = _selectedGender == UserGender.male;
    final isFemaleSelected = _selectedGender == UserGender.female;
    final isOtherSelected = _selectedGender == UserGender.other;

    return Column(
      children: [
        const SizedBox(height: 10),
        Text(
          "What is your gender?",
          style: GoogleFonts.dmSans(
            fontSize: 26,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF0F172A),
            letterSpacing: -0.5,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 50),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            GestureDetector(
              onTap: () {
                HapticFeedback.lightImpact();
                setState(() {
                  _selectedGender = UserGender.male;
                });
              },
              child: Column(
                children: [
                  Container(
                    width: 140,
                    height: 140,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isMaleSelected ? const Color(0xFF1CB162) : Colors.white,
                      border: Border.all(
                        color: isMaleSelected ? Colors.transparent : const Color(0xFFE2E8F0),
                        width: 1.5,
                      ),
                      boxShadow: isMaleSelected
                          ? [
                              BoxShadow(
                                color: const Color(0xFF1CB162).withValues(alpha: 0.25),
                                blurRadius: 15,
                                offset: const Offset(0, 8),
                              )
                            ]
                          : null,
                    ),
                    padding: const EdgeInsets.all(32),
                    child: SvgPicture.asset('assets/images/gym_boy.svg'),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Male',
                    style: GoogleFonts.dmSans(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: isMaleSelected ? const Color(0xFF1CB162) : const Color(0xFF808893),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 30),
            GestureDetector(
              onTap: () {
                HapticFeedback.lightImpact();
                setState(() {
                  _selectedGender = UserGender.female;
                });
              },
              child: Column(
                children: [
                  Container(
                    width: 140,
                    height: 140,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isFemaleSelected ? const Color(0xFF1CB162) : Colors.white,
                      border: Border.all(
                        color: isFemaleSelected ? Colors.transparent : const Color(0xFFE2E8F0),
                        width: 1.5,
                      ),
                      boxShadow: isFemaleSelected
                          ? [
                              BoxShadow(
                                color: const Color(0xFF1CB162).withValues(alpha: 0.25),
                                blurRadius: 15,
                                offset: const Offset(0, 8),
                              )
                            ]
                          : null,
                    ),
                    padding: const EdgeInsets.all(32),
                    child: SvgPicture.asset('assets/images/gym_girl.svg'),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Female',
                    style: GoogleFonts.dmSans(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: isFemaleSelected ? const Color(0xFF1CB162) : const Color(0xFF808893),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 40),
        GestureDetector(
          onTap: () {
            HapticFeedback.lightImpact();
            setState(() {
              _selectedGender = UserGender.other;
            });
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
            decoration: BoxDecoration(
              color: isOtherSelected ? const Color(0xFF1CB162) : Colors.white,
              borderRadius: BorderRadius.circular(30),
              border: Border.all(
                color: isOtherSelected ? Colors.transparent : const Color(0xFF1CB162),
                width: 1.2,
              ),
            ),
            child: Text(
              'Prefer not to say',
              style: GoogleFonts.dmSans(
                color: isOtherSelected ? Colors.white : const Color(0xFF1CB162),
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ==========================================
  // STEP 2: AGE CATEGORY
  // ==========================================
  Widget _buildAgeCategoryStep() {
    final categories = [
      {'title': '18-25', 'age': 21},
      {'title': '26-35', 'age': 30},
      {'title': '36-45', 'age': 40},
      {'title': '46-55', 'age': 50},
      {'title': '55+', 'age': 60},
    ];

    return Column(
      children: [
        const SizedBox(height: 10),
        Text(
          "What is your age category?",
          style: GoogleFonts.dmSans(
            fontSize: 26,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF0F172A),
            letterSpacing: -0.5,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 32),
        ...categories.map((cat) {
          final title = cat['title'] as String;
          final age = cat['age'] as int;
          final isSelected = _selectedAgeCategory == title;

          return GestureDetector(
            onTap: () {
              HapticFeedback.lightImpact();
              setState(() {
                _selectedAgeCategory = title;
                _selectedYear = DateTime.now().year - age;
              });
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
              decoration: BoxDecoration(
                color: isSelected
                    ? const Color(0xFF1CB162).withValues(alpha: 0.10)
                    : Colors.white,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: GoogleFonts.dmSans(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: isSelected ? const Color(0xFF1CB162) : const Color(0xFF0F172A),
                      ),
                    ),
                  ),
                  Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isSelected ? const Color(0xFF1CB162) : Colors.transparent,
                      border: Border.all(
                        color: isSelected ? const Color(0xFF1CB162) : const Color(0xFFCBD5E1),
                        width: 2,
                      ),
                    ),
                    child: isSelected
                        ? const Icon(Icons.check, size: 16, color: Colors.white)
                        : null,
                  ),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }

  // ==========================================
  // STEP 3: CURRENT WEIGHT
  // ==========================================
  Widget _buildCurrentWeightStep() {
    return Column(
      children: [
        const SizedBox(height: 10),
        Text(
          "What is your current weight?",
          style: GoogleFonts.dmSans(
            fontSize: 26,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF0F172A),
            letterSpacing: -0.5,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 30),
        _buildHeightWeightUnitToggle(
          labelLeft: 'Lb',
          labelRight: 'Kg',
          isSelectedLeft: !_isWeightKg,
          onToggle: (isLeft) {
            setState(() {
              _isWeightKg = !isLeft;
            });
          },
        ),
        const SizedBox(height: 40),
        _buildWeightValueDisplay(isKg: _isWeightKg, weight: _weightKg),
        const SizedBox(height: 40),
        RulerSlider(
          minValue: _isWeightKg ? 30 : 66,
          maxValue: _isWeightKg ? 200 : 440,
          initialValue: _isWeightKg ? _weightKg : (_weightKg * 2.20462),
          unitLabel: _isWeightKg ? 'kg' : 'lbs',
          onChanged: (val) {
            setState(() {
              if (_isWeightKg) {
                _weightKg = val;
              } else {
                _weightKg = val / 2.20462;
              }
            });
          },
        ),
        const SizedBox(height: 20),
      ],
    );
  }

  Widget _buildWeightValueDisplay({required bool isKg, required double weight}) {
    final displayWeight = isKg ? weight : (weight * 2.20462);
    final whole = displayWeight.floor();
    final fraction = ((displayWeight - whole) * 10).round();

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          '$whole.$fraction',
          style: GoogleFonts.dmSans(
            fontSize: 54,
            fontWeight: FontWeight.w800,
            color: const Color(0xFF0F172A),
            letterSpacing: -1.0,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          isKg ? 'kg' : 'lbs',
          style: GoogleFonts.dmSans(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF808893),
          ),
        ),
      ],
    );
  }

  // ==========================================
  // STEP 4: HEIGHT
  // ==========================================
  Widget _buildHeightStep() {
    return Column(
      children: [
        const SizedBox(height: 10),
        Text(
          "What is your height?",
          style: GoogleFonts.dmSans(
            fontSize: 26,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF0F172A),
            letterSpacing: -0.5,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 30),
        _buildHeightWeightUnitToggle(
          labelLeft: 'Ft',
          labelRight: 'Cm',
          isSelectedLeft: !_isHeightCm,
          onToggle: (isLeft) {
            setState(() {
              _isHeightCm = !isLeft;
            });
          },
        ),
        const SizedBox(height: 40),
        _buildHeightValueDisplay(),
        const SizedBox(height: 40),
        RulerSlider(
          minValue: _isHeightCm ? 100 : 39,
          maxValue: _isHeightCm ? 230 : 90,
          initialValue: _isHeightCm ? _heightCm : (_heightCm / 2.54),
          unitLabel: _isHeightCm ? 'cm' : 'in',
          onChanged: (val) {
            setState(() {
              if (_isHeightCm) {
                _heightCm = val;
              } else {
                _heightCm = val * 2.54;
              }
            });
          },
        ),
        const SizedBox(height: 20),
      ],
    );
  }

  Widget _buildHeightValueDisplay() {
    if (_isHeightCm) {
      final whole = _heightCm.floor();
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(
            '$whole',
            style: GoogleFonts.dmSans(
              fontSize: 54,
              fontWeight: FontWeight.w800,
              color: const Color(0xFF0F172A),
              letterSpacing: -1.0,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            'cm',
            style: GoogleFonts.dmSans(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF808893),
            ),
          ),
        ],
      );
    } else {
      final totalInches = _heightCm / 2.54;
      final feet = (totalInches / 12).floor();
      final inches = (totalInches % 12).round();

      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(
            "$feet'$inches\"",
            style: GoogleFonts.dmSans(
              fontSize: 54,
              fontWeight: FontWeight.w800,
              color: const Color(0xFF0F172A),
              letterSpacing: -1.0,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            'ft',
            style: GoogleFonts.dmSans(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF808893),
            ),
          ),
        ],
      );
    }
  }

  Widget _buildOtherInputField({
    required TextEditingController controller,
    required String hintText,
  }) {
    return Container(
      margin: const EdgeInsets.only(top: 2, bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: const Color(0xFF1CB162),
          width: 1.5,
        ),
      ),
      child: TextField(
        controller: controller,
        onTap: () => HapticFeedback.lightImpact(),
        style: GoogleFonts.dmSans(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: const Color(0xFF0F172A),
        ),
        decoration: InputDecoration(
          border: InputBorder.none,
          hintText: hintText,
          hintStyle: GoogleFonts.dmSans(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: const Color(0xFF94A3B8),
          ),
        ),
      ),
    );
  }

  // ==========================================
  // STEP 5: FITNESS GOAL
  // ==========================================
  Widget _buildFitnessGoalStep() {
    final goals = [
      {'title': 'Weight Loss', 'svg': 'weight_loss.svg'},
      {'title': 'Muscle Gain', 'svg': 'muscle_gain.svg'},
      {'title': 'Maintain Weight', 'svg': 'maintain_weight.svg'},
      {'title': 'Weight Gain', 'svg': 'weight_gain.svg'},
      {'title': 'Improve Nutrition', 'svg': 'improve_nutrition.svg'},
      {'title': 'Endurance', 'svg': 'endurance.svg'},
      {'title': 'Other', 'svg': 'others.svg'},
    ];

    return Column(
      children: [
        const SizedBox(height: 10),
        Text(
          "What is your fitness goal?",
          style: GoogleFonts.dmSans(
            fontSize: 26,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF0F172A),
            letterSpacing: -0.5,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 30),
        ...goals.map((g) {
          final title = g['title']!;
          final svg = g['svg']!;
          final isSelected = _selectedFitnessGoalTitle.toLowerCase() == title.toLowerCase() ||
              (_selectedFitnessGoalTitle.toLowerCase() == 'weight loss' && title.toLowerCase() == 'weight loss') ||
              (_selectedFitnessGoalTitle.toLowerCase().contains('grain') && title == 'Muscle Gain') ||
              (_selectedFitnessGoalTitle.toLowerCase() == 'others' && title == 'Other');
          final isOther = title == 'Other';

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GestureDetector(
                onTap: () {
                  HapticFeedback.lightImpact();
                  setState(() {
                    _selectedFitnessGoalTitle = title;
                  });
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  margin: EdgeInsets.only(bottom: isOther && isSelected ? 8 : 12),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? const Color(0xFF1CB162).withValues(alpha: 0.10)
                        : Colors.white,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: isSelected
                              ? const Color(0xFF1CB162).withValues(alpha: 0.15)
                              : Colors.white,
                          shape: BoxShape.circle,
                        ),
                        padding: const EdgeInsets.all(8),
                        child: SvgPicture.asset(
                          'assets/images/$svg',
                          colorFilter: ColorFilter.mode(
                            isSelected ? const Color(0xFF1CB162) : const Color(0xFF475569),
                            BlendMode.srcIn,
                          ),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Text(
                          title,
                          style: GoogleFonts.dmSans(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: isSelected ? const Color(0xFF1CB162) : const Color(0xFF0F172A),
                          ),
                        ),
                      ),
                      Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: isSelected ? const Color(0xFF1CB162) : Colors.transparent,
                          border: Border.all(
                            color: isSelected ? const Color(0xFF1CB162) : const Color(0xFFCBD5E1),
                            width: 2,
                          ),
                        ),
                        child: isSelected
                            ? const Icon(Icons.check, size: 14, color: Colors.white)
                            : null,
                      ),
                    ],
                  ),
                ),
              ),
              if (isOther && isSelected)
                _buildOtherInputField(
                  controller: _customGoalController,
                  hintText: 'Please specify your goal',
                ),
            ],
          );
        }),
      ],
    );
  }

  // ==========================================
  // STEP 6: OBJECTIVE
  // ==========================================
  Widget _buildObjectiveStep() {
    final objectives = [
      'Get Inspired',
      'Connect with Like-Minded People',
      'Get Motivation',
      'Share Updates',
      'Other',
    ];

    return Column(
      children: [
        const SizedBox(height: 10),
        Text(
          "What is your objective?",
          style: GoogleFonts.dmSans(
            fontSize: 26,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF0F172A),
            letterSpacing: -0.5,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 30),
        ...objectives.map((title) {
          final isSelected = _selectedObjectives.contains(title) ||
              (_selectedObjectives.contains('Get inspired') && title == 'Get Inspired') ||
              (_selectedObjectives.contains('Connect with people like me') && title == 'Connect with Like-Minded People') ||
              (_selectedObjectives.contains('get motivation') && title == 'Get Motivation') ||
              (_selectedObjectives.contains('post my updates') && title == 'Share Updates') ||
              (_selectedObjectives.contains('Others') && title == 'Other');
          final isOther = title == 'Other';

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GestureDetector(
                onTap: () {
                  HapticFeedback.lightImpact();
                  setState(() {
                    if (isSelected) {
                      if (_selectedObjectives.length > 1) {
                        _selectedObjectives.remove(title);
                        _selectedObjectives.remove('Get inspired');
                        _selectedObjectives.remove('Connect with people like me');
                        _selectedObjectives.remove('get motivation');
                        _selectedObjectives.remove('post my updates');
                        _selectedObjectives.remove('Others');
                      }
                    } else {
                      _selectedObjectives.add(title);
                    }
                  });
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  margin: EdgeInsets.only(bottom: isOther && isSelected ? 8 : 12),
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? const Color(0xFF1CB162).withValues(alpha: 0.10)
                        : Colors.white,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: GoogleFonts.dmSans(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: isSelected ? const Color(0xFF1CB162) : const Color(0xFF0F172A),
                          ),
                        ),
                      ),
                      Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: isSelected ? const Color(0xFF1CB162) : Colors.transparent,
                          border: Border.all(
                            color: isSelected ? const Color(0xFF1CB162) : const Color(0xFFCBD5E1),
                            width: 2,
                          ),
                        ),
                        child: isSelected
                            ? const Icon(Icons.check, size: 14, color: Colors.white)
                            : null,
                      ),
                    ],
                  ),
                ),
              ),
              if (isOther && isSelected)
                _buildOtherInputField(
                  controller: _customObjectiveController,
                  hintText: 'Please specify your objective',
                ),
            ],
          );
        }),
      ],
    );
  }

  // ==========================================
  // STEP 7: HEALTH ISSUES
  // ==========================================
  Widget _buildHealthIssuesStep() {
    final issues = [
      'Diabetes',
      'High Blood Pressure',
      'Fatty Liver',
      'High Cholesterol',
      'Heart-Related Condition',
      'No Issues',
      'Other',
    ];

    return Column(
      children: [
        const SizedBox(height: 10),
        Text(
          "Do you have any health issues?",
          style: GoogleFonts.dmSans(
            fontSize: 26,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF0F172A),
            letterSpacing: -0.5,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 30),
        ...issues.map((title) {
          final isNoIssues = title == 'No Issues' || title == 'No issues';
          final isSelected = _selectedHealthIssues.contains(title) ||
              (_selectedHealthIssues.contains('Fatty liver') && title == 'Fatty Liver') ||
              (_selectedHealthIssues.contains('Heart related problem') && title == 'Heart-Related Condition') ||
              (_selectedHealthIssues.contains('No issues') && title == 'No Issues') ||
              (_selectedHealthIssues.contains('Others') && title == 'Other');
          final isOther = title == 'Other';

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GestureDetector(
                onTap: () {
                  HapticFeedback.lightImpact();
                  setState(() {
                    if (isNoIssues) {
                      _selectedHealthIssues.clear();
                      _selectedHealthIssues.add('No Issues');
                    } else {
                      _selectedHealthIssues.remove('No Issues');
                      _selectedHealthIssues.remove('No issues');
                      if (_selectedHealthIssues.contains(title)) {
                        _selectedHealthIssues.remove(title);
                        if (_selectedHealthIssues.isEmpty) {
                          _selectedHealthIssues.add('No Issues');
                        }
                      } else {
                        _selectedHealthIssues.add(title);
                      }
                    }
                  });
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  margin: EdgeInsets.only(bottom: isOther && isSelected ? 8 : 12),
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? const Color(0xFF1CB162).withValues(alpha: 0.10)
                        : Colors.white,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: GoogleFonts.dmSans(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: isSelected ? const Color(0xFF1CB162) : const Color(0xFF0F172A),
                          ),
                        ),
                      ),
                      Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: isSelected ? const Color(0xFF1CB162) : Colors.transparent,
                          border: Border.all(
                            color: isSelected ? const Color(0xFF1CB162) : const Color(0xFFCBD5E1),
                            width: 2,
                          ),
                        ),
                        child: isSelected
                            ? const Icon(Icons.check, size: 14, color: Colors.white)
                            : null,
                      ),
                    ],
                  ),
                ),
              ),
              if (isOther && isSelected)
                _buildOtherInputField(
                  controller: _customHealthIssueController,
                  hintText: 'Please specify other health issue',
                ),
            ],
          );
        }),
      ],
    );
  }

  // ==========================================
  // STEP 8: FITNESS - WORKOUT FREQUENCY
  // ==========================================
  Widget _buildWorkoutFrequencyStep() {
    final frequencies = [
      {'title': '0 days', 'subtitle': 'Just starting out'},
      {'title': '1–2 days', 'subtitle': 'Light activity'},
      {'title': '3–4 days', 'subtitle': 'Consistent routine'},
      {'title': '5+ days', 'subtitle': 'Heavy training'},
    ];

    return Column(
      children: [
        const SizedBox(height: 10),
        Text(
          "How many days do you work out?",
          style: GoogleFonts.dmSans(
            fontSize: 26,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF0F172A),
            letterSpacing: -0.5,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 30),
        ...frequencies.map((item) {
          final title = item['title']!;
          final subtitle = item['subtitle']!;
          final isSelected = _selectedWorkoutDays == title ||
              (_selectedWorkoutDays.startsWith('0') && title.startsWith('0')) ||
              ((_selectedWorkoutDays.contains('1') || _selectedWorkoutDays.contains('2')) && title.startsWith('1')) ||
              ((_selectedWorkoutDays.contains('3') || _selectedWorkoutDays.contains('4')) && title.startsWith('3')) ||
              ((_selectedWorkoutDays.contains('5') || _selectedWorkoutDays.contains('6') || _selectedWorkoutDays.contains('7')) && title.startsWith('5'));

          return GestureDetector(
            onTap: () {
              HapticFeedback.lightImpact();
              setState(() {
                _selectedWorkoutDays = title;
              });
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              decoration: BoxDecoration(
                color: isSelected
                    ? const Color(0xFF1CB162).withValues(alpha: 0.10)
                    : Colors.white,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: GoogleFonts.dmSans(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: isSelected ? const Color(0xFF1CB162) : const Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          subtitle,
                          style: GoogleFonts.dmSans(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: isSelected ? const Color(0xFF1CB162).withValues(alpha: 0.85) : const Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isSelected ? const Color(0xFF1CB162) : Colors.transparent,
                      border: Border.all(
                        color: isSelected ? const Color(0xFF1CB162) : const Color(0xFFCBD5E1),
                        width: 2,
                      ),
                    ),
                    child: isSelected
                        ? const Icon(Icons.check, size: 14, color: Colors.white)
                        : null,
                  ),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }

  // ==========================================
  // STEP 9: FITNESS INTEREST - WORKOUT FORM
  // ==========================================
  Widget _buildWorkoutInterestStep() {
    final forms = [
      'Running',
      'Walking',
      'Weight Lifting',
      'Yoga',
      'Other',
    ];

    return Column(
      children: [
        const SizedBox(height: 10),
        Text(
          "What is your primary workout style?",
          style: GoogleFonts.dmSans(
            fontSize: 26,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF0F172A),
            letterSpacing: -0.5,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 30),
        ...forms.map((title) {
          final isSelected = _selectedWorkoutForms.contains(title) ||
              (_selectedWorkoutForms.contains('weight lifting') && title == 'Weight Lifting') ||
              (_selectedWorkoutForms.contains('Others') && title == 'Other');
          final isOther = title == 'Other';

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GestureDetector(
                onTap: () {
                  HapticFeedback.lightImpact();
                  setState(() {
                    if (isSelected) {
                      if (_selectedWorkoutForms.length > 1) {
                        _selectedWorkoutForms.remove(title);
                        _selectedWorkoutForms.remove('weight lifting');
                        _selectedWorkoutForms.remove('Others');
                      }
                    } else {
                      _selectedWorkoutForms.add(title);
                    }
                  });
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  margin: EdgeInsets.only(bottom: isOther && isSelected ? 8 : 12),
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? const Color(0xFF1CB162).withValues(alpha: 0.10)
                        : Colors.white,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: GoogleFonts.dmSans(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: isSelected ? const Color(0xFF1CB162) : const Color(0xFF0F172A),
                          ),
                        ),
                      ),
                      Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: isSelected ? const Color(0xFF1CB162) : Colors.transparent,
                          border: Border.all(
                            color: isSelected ? const Color(0xFF1CB162) : const Color(0xFFCBD5E1),
                            width: 2,
                          ),
                        ),
                        child: isSelected
                            ? const Icon(Icons.check, size: 14, color: Colors.white)
                            : null,
                      ),
                    ],
                  ),
                ),
              ),
              if (isOther && isSelected)
                _buildOtherInputField(
                  controller: _customWorkoutFormController,
                  hintText: 'Please specify other workout style',
                ),
            ],
          );
        }),
      ],
    );
  }
  // ==========================================
  // STEP 10: NUTRITION - FOOD PREFERENCE
  // ==========================================
  Widget _buildFoodPreferenceStep() {
    final diets = [
      'Pure Vegetarian',
      'Eggetarian (With Eggs)',
      'Non-Vegetarian (Meat & Poultry)',
      'Vegan',
    ];

    return Column(
      children: [
        const SizedBox(height: 10),
        Text(
          "What is your dietary preference?",
          style: GoogleFonts.dmSans(
            fontSize: 26,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF0F172A),
            letterSpacing: -0.5,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 30),
        ...diets.map((title) {
          final isSelected = _selectedFoodPreference == title ||
              (_selectedFoodPreference == 'Pure Veget' && title == 'Pure Vegetarian') ||
              (_selectedFoodPreference == 'I eat eggs as well' && title == 'Eggetarian (With Eggs)') ||
              (_selectedFoodPreference == 'I eat meat and pultry' && title == 'Non-Vegetarian (Meat & Poultry)');

          return GestureDetector(
            onTap: () {
              HapticFeedback.lightImpact();
              setState(() {
                _selectedFoodPreference = title;
              });
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
              decoration: BoxDecoration(
                color: isSelected
                    ? const Color(0xFF1CB162).withValues(alpha: 0.10)
                    : Colors.white,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: GoogleFonts.dmSans(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: isSelected ? const Color(0xFF1CB162) : const Color(0xFF0F172A),
                      ),
                    ),
                  ),
                  Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isSelected ? const Color(0xFF1CB162) : Colors.transparent,
                      border: Border.all(
                        color: isSelected ? const Color(0xFF1CB162) : const Color(0xFFCBD5E1),
                        width: 2,
                      ),
                    ),
                    child: isSelected
                        ? const Icon(Icons.check, size: 14, color: Colors.white)
                        : null,
                  ),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }

  // ==========================================
  // STEP 11: HEALTH / FITNESS DATA ACCESS (OPTIONAL)
  // ==========================================
  Widget _buildHealthDataAccessStep() {
    return Column(
      children: [
        const SizedBox(height: 10),
        Text(
          "Health & Fitness Data",
          style: GoogleFonts.dmSans(
            fontSize: 26,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF0F172A),
            letterSpacing: -0.5,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        Text(
          "Sync your daily steps and workouts automatically (Optional)",
          style: GoogleFonts.dmSans(
            fontSize: 15,
            fontWeight: FontWeight.w500,
            color: const Color(0xFF64748B),
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 30),

        // Provide Access to Apple Health / Health Connect
        Container(
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
          decoration: BoxDecoration(
            color: _healthKitAccessGranted
                ? const Color(0xFF1CB162).withValues(alpha: 0.10)
                : Colors.white,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Provide access to Apple Health / Health Connect',
                  style: GoogleFonts.dmSans(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF0F172A),
                  ),
                ),
              ),
              Switch.adaptive(
                value: _healthKitAccessGranted,
                activeColor: const Color(0xFF1CB162),
                onChanged: (val) async {
                  HapticFeedback.lightImpact();
                  if (val) {
                    try {
                      await HealthSyncService.instance.requestPermissions();
                    } catch (_) {}
                  }
                  setState(() {
                    _healthKitAccessGranted = val;
                  });
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ==========================================
  // STEP 12: CALORIE & MACRO PLAN
  // ==========================================
  CaloriePlanResult _computePlanResult() {
    final resolvedAge = CaloriePlanCalculator.resolveAge(
      explicitAge: getAge(),
      ageCategory: _selectedAgeCategory,
    );
    return CaloriePlanCalculator.calculate(
      weightKg: _weightKg,
      heightCm: _heightCm,
      age: resolvedAge,
      gender: _selectedGender,
      fitnessGoal: _selectedFitnessGoal(),
      workoutFrequency: _selectedWorkoutDays,
      dietPreference: _selectedFoodPreference,
      targetWeightKg: _targetWeightKg,
    );
  }

  Map<String, dynamic> calculatePlan() {
    final plan = _computePlanResult();
    return {
      'calories': plan.calories,
      'protein': plan.protein,
      'fats': plan.fats,
      'carbs': plan.carbs,
      'fiber': plan.fiber,
      'bmi': plan.bmi,
      'bmiCategory': plan.bmiCategory,
      'bmr': plan.bmr,
      'tdee': plan.tdee,
      'waterMl': plan.waterMl,
      'expectedWeeklyWeightChange': plan.expectedWeeklyWeightChange,
      'estimatedGoalDate': plan.estimatedGoalDate,
      'daysToGoal': plan.daysToGoal,
      'weeksToGoal': plan.weeksToGoal,
    };
  }

  Future<void> _openPlanCustomizationSheet(CaloriePlanResult recommendedPlan) async {
    final recommendedGoals = recommendedPlan.toNutritionGoals();
    final initialGoals = _customNutritionGoals ?? recommendedGoals;
    await NutritionGoalsEditorSheet.show(
      context,
      initialGoals: initialGoals,
      recommendedGoals: recommendedGoals,
      title: 'Adjust Daily Plan',
      subtitle:
          'Fine-tune your calculated calorie and macro targets if needed.',
      persistImmediately: true,
      onSaved: (saved) async {
        if (!mounted) return;
        setState(() {
          _customNutritionGoals = saved;
        });
      },
    );
  }

  Widget _buildCaloriePlanStep() {
    final plan = _computePlanResult();
    final calories =
        _customNutritionGoals?.dailyCalories?.round() ?? plan.calories;
    final protein = _customNutritionGoals?.dailyProtein?.round() ?? plan.protein;
    final fats = _customNutritionGoals?.dailyFat?.round() ?? plan.fats;
    final fiber = _customNutritionGoals?.dailyFiber?.round() ?? plan.fiber;
    final carbs = _customNutritionGoals?.dailyCarbs?.round() ?? plan.carbs;

    final goalDate = plan.estimatedGoalDate;
    final goalDateStr = '${goalDate.year}-${goalDate.month.toString().padLeft(2, '0')}-${goalDate.day.toString().padLeft(2, '0')}';

    return Column(
      children: [
        const SizedBox(height: 10),
        Text(
          "Personalized Calorie Plan\nJust for You",
          style: GoogleFonts.dmSans(
            fontSize: 26,
            fontWeight: FontWeight.w800,
            color: const Color(0xFF0F172A),
            height: 1.3,
            letterSpacing: -0.5,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 30),
        SizedBox(
          width: 300,
          height: 300,
          child: Stack(
            alignment: Alignment.center,
            children: [
              SizedBox(
                width: 210,
                height: 210,
                child: CustomPaint(
                  painter: _CaloriePlanPainter(
                    proteinG: protein.toDouble(),
                    fatsG: fats.toDouble(),
                    fiberG: fiber.toDouble(),
                    carbsG: carbs.toDouble(),
                  ),
                ),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Daily Target',
                    style: GoogleFonts.dmSans(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFF808893),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '$calories',
                    style: GoogleFonts.dmSans(
                      fontSize: 40,
                      fontWeight: FontWeight.w800,
                      color: const Color(0xFF0F172A),
                      letterSpacing: -0.5,
                    ),
                  ),
                  Text(
                    'kcal',
                    style: GoogleFonts.dmSans(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF1CB162),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _buildMacroPill('Protein', '${protein}g', const Color(0xFFFF8A00)),
            const SizedBox(width: 8),
            _buildMacroPill('Fats', '${fats}g', const Color(0xFF9B51E0)),
            const SizedBox(width: 8),
            _buildMacroPill('Fiber', '${fiber}g', const Color(0xFF2F80ED)),
            const SizedBox(width: 8),
            _buildMacroPill('Carbs', '${carbs}g', const Color(0xFF1CB162)),
          ],
        ),
        const SizedBox(height: 14),
        TextButton.icon(
          onPressed: () => _openPlanCustomizationSheet(plan),
          icon: const Icon(
            Icons.tune_rounded,
            size: 16,
            color: Color(0xFF1CB162),
          ),
          label: Text(
            'Adjust Calories & Macros',
            style: GoogleFonts.dmSans(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF1CB162),
            ),
          ),
          style: TextButton.styleFrom(
            backgroundColor: const Color(0xFF1CB162).withValues(alpha: 0.10),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
          ),
        ),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            children: [
              _buildSummaryRow('Age Group', _selectedAgeCategory, Icons.cake_outlined),
              const Divider(color: Color(0xFFF1F5F9), height: 20),
              _buildSummaryRow('Fitness Goal', _selectedFitnessGoalTitle, Icons.flag_outlined),
              const Divider(color: Color(0xFFF1F5F9), height: 20),
              _buildSummaryRow('Diet Style', _selectedFoodPreference, Icons.restaurant_menu_rounded),
              const Divider(color: Color(0xFFF1F5F9), height: 20),
              _buildSummaryRow(
                'Daily Water',
                '${(plan.waterMl / 1000.0).toStringAsFixed(1)} L/day',
                Icons.water_drop_outlined,
              ),
              const Divider(color: Color(0xFFF1F5F9), height: 20),
              _buildSummaryRow('Est. Completion', goalDateStr, Icons.event_available_rounded),
            ],
          ),
        ),
        const SizedBox(height: 20),
      ],
    );
  }

  Widget _buildSummaryRow(String label, String value, IconData icon) {
    return Row(
      children: [
        Icon(icon, size: 20, color: const Color(0xFF64748B)),
        const SizedBox(width: 10),
        Text(
          label,
          style: GoogleFonts.dmSans(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: const Color(0xFF64748B),
          ),
        ),
        const Spacer(),
        Text(
          value,
          style: GoogleFonts.dmSans(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF0F172A),
          ),
        ),
      ],
    );
  }

  Widget _buildMacroPill(String name, String value, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(width: 6, height: 6, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
              const SizedBox(width: 4),
              Text(name, style: GoogleFonts.dmSans(fontSize: 11, fontWeight: FontWeight.w600, color: color)),
            ],
          ),
          const SizedBox(height: 2),
          Text(value, style: GoogleFonts.dmSans(fontSize: 13, fontWeight: FontWeight.w700, color: color)),
        ],
      ),
    );
  }

  Widget _buildHeightWeightUnitToggle({
    required String labelLeft,
    required String labelRight,
    required bool isSelectedLeft,
    required Function(bool) onToggle,
  }) {
    return Container(
      width: 140,
      height: 44,
      decoration: BoxDecoration(
        color: const Color(0xFFE2E8F0).withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(22),
      ),
      padding: const EdgeInsets.all(3),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: () {
                HapticFeedback.lightImpact();
                onToggle(true);
              },
              child: Container(
                decoration: BoxDecoration(
                  color: isSelectedLeft ? const Color(0xFF1CB162) : Colors.transparent,
                  borderRadius: BorderRadius.circular(20),
                ),
                alignment: Alignment.center,
                child: Text(
                  labelLeft,
                  style: GoogleFonts.dmSans(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: isSelectedLeft ? Colors.white : const Color(0xFF808893),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: GestureDetector(
              onTap: () {
                HapticFeedback.lightImpact();
                onToggle(false);
              },
              child: Container(
                decoration: BoxDecoration(
                  color: !isSelectedLeft ? const Color(0xFF1CB162) : Colors.transparent,
                  borderRadius: BorderRadius.circular(20),
                ),
                alignment: Alignment.center,
                child: Text(
                  labelRight,
                  style: GoogleFonts.dmSans(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: !isSelectedLeft ? Colors.white : const Color(0xFF808893),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNextButton() {
    final isBusy = _isSaving || _isSavingStep;
    return SizedBox(
      width: double.infinity,
      height: 56,
      child: ElevatedButton(
        onPressed: isBusy ? null : _nextStep,
        style: ElevatedButton.styleFrom(
          backgroundColor: const Color(0xFF1CB162),
          foregroundColor: Colors.white,
          disabledBackgroundColor: const Color(0xFF1CB162).withValues(alpha: 0.6),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(28),
          ),
        ),
        child: isBusy
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: Colors.white,
                ),
              )
            : Text(
                _isGoalsOnly
                    ? (_isFinalVisibleStep ? 'Save' : 'Next')
                    : _currentStep == _totalSteps
                        ? 'Find My Tribe'
                        : _currentStep == _lastInputStep
                            ? 'Curate My Plan'
                            : 'Next',
                style: GoogleFonts.dmSans(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.2,
                ),
              ),
      ),
    );
  }
}

// ==========================================
// RULER SLIDER & PAINTERS
// ==========================================
class RulerSlider extends StatefulWidget {
  final double minValue;
  final double maxValue;
  final double initialValue;
  final String unitLabel;
  final ValueChanged<double> onChanged;

  const RulerSlider({
    super.key,
    required this.minValue,
    required this.maxValue,
    required this.initialValue,
    required this.unitLabel,
    required this.onChanged,
  });

  @override
  State<RulerSlider> createState() => _RulerSliderState();
}

class _RulerSliderState extends State<RulerSlider> {
  late ScrollController _scrollController;
  final double _tickSpacing = 10.0;
  int? _lastHapticTick;
  int _lastHapticTimeMs = 0;

  @override
  void initState() {
    super.initState();
    final clamped = widget.initialValue.clamp(widget.minValue, widget.maxValue);
    final initialOffset = (clamped - widget.minValue) * _tickSpacing;
    _scrollController = ScrollController(initialScrollOffset: initialOffset);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final paddingWidth = width / 2;

        return SizedBox(
          height: 120,
          child: Stack(
            alignment: Alignment.center,
            children: [
              NotificationListener<ScrollNotification>(
                onNotification: (notification) {
                  if (notification is ScrollUpdateNotification) {
                    final offset = _scrollController.offset;
                    final rawValue = widget.minValue + (offset / _tickSpacing);
                    final clampedValue = rawValue.clamp(widget.minValue, widget.maxValue);
                    final currentTick = (clampedValue * 2).round();
                    if (_lastHapticTick != currentTick) {
                      _lastHapticTick = currentTick;
                      final now = DateTime.now().millisecondsSinceEpoch;
                      if (now - _lastHapticTimeMs >= 30) {
                        _lastHapticTimeMs = now;
                        HapticFeedback.lightImpact();
                      }
                    }
                    widget.onChanged(clampedValue);
                  }
                  return true;
                },
                child: SingleChildScrollView(
                  controller: _scrollController,
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: paddingWidth),
                    child: CustomPaint(
                      size: Size((widget.maxValue - widget.minValue) * _tickSpacing, 90),
                      painter: _RulerPainter(
                        minValue: widget.minValue,
                        maxValue: widget.maxValue,
                        tickSpacing: _tickSpacing,
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 0,
                bottom: 30,
                child: Container(
                  width: 3.0,
                  height: 60,
                  decoration: BoxDecoration(
                    color: const Color(0xFF1CB162),
                    borderRadius: BorderRadius.circular(1.5),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _RulerPainter extends CustomPainter {
  final double minValue;
  final double maxValue;
  final double tickSpacing;

  _RulerPainter({
    required this.minValue,
    required this.maxValue,
    required this.tickSpacing,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final majorPaint = Paint()
      ..color = const Color(0xFF808893)
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;

    final minorPaint = Paint()
      ..color = const Color(0xFFCBD5E1)
      ..strokeWidth = 1.0
      ..strokeCap = StrokeCap.round;

    final totalTicks = (maxValue - minValue).toInt();

    for (int i = 0; i <= totalTicks; i++) {
      final x = i * tickSpacing;
      final isMajor = i % 10 == 0;
      final isMedium = i % 5 == 0;

      final double height;
      if (isMajor) {
        height = 45;
      } else if (isMedium) {
        height = 30;
      } else {
        height = 18;
      }

      final paintToUse = isMajor ? majorPaint : minorPaint;
      canvas.drawLine(Offset(x, 0), Offset(x, height), paintToUse);

      if (isMajor) {
        final value = (minValue + i).toInt();
        final textPainter = TextPainter(
          text: TextSpan(
            text: '$value',
            style: GoogleFonts.dmSans(
              color: const Color(0xFF808893),
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();

        textPainter.paint(
          canvas,
          Offset(x - (textPainter.width / 2), height + 8),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _RulerPainter oldDelegate) {
    return oldDelegate.minValue != minValue ||
        oldDelegate.maxValue != maxValue ||
        oldDelegate.tickSpacing != tickSpacing;
  }
}

// ==========================================
// CURATING SCREEN ANIMATION
// ==========================================
class _CuratingScreenAnimation extends StatefulWidget {
  const _CuratingScreenAnimation();

  @override
  State<_CuratingScreenAnimation> createState() => _CuratingScreenAnimationState();
}

class _CuratingScreenAnimationState extends State<_CuratingScreenAnimation>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  int _textIndex = 0;
  final List<String> _loadingTexts = [
    'Analyzing your physical profile...',
    'Reviewing health conditions...',
    'Fine-tuning nutrition preferences...',
    'Curating your daily caloric targets...',
  ];

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat();

    _startTextCycle();
  }

  void _startTextCycle() {
    Future.delayed(const Duration(milliseconds: 600), () {
      if (mounted) setState(() => _textIndex = 1);
    });
    Future.delayed(const Duration(milliseconds: 1300), () {
      if (mounted) setState(() => _textIndex = 2);
    });
    Future.delayed(const Duration(milliseconds: 1900), () {
      if (mounted) setState(() => _textIndex = 3);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFFF9F9F9),
      width: double.infinity,
      height: double.infinity,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Spacer(flex: 3),
          Text(
            'We are curating best plan\nonly for you',
            style: GoogleFonts.dmSans(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: const Color(0xFF0F172A),
              height: 1.3,
            ),
            textAlign: TextAlign.center,
          ),
          const Spacer(flex: 2),
          SizedBox(
            width: 220,
            height: 220,
            child: RotationTransition(
              turns: _controller,
              child: CustomPaint(
                painter: _CuratingLoaderPainter(),
              ),
            ),
          ),
          const SizedBox(height: 40),
          Text(
            _loadingTexts[_textIndex],
            style: GoogleFonts.dmSans(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF1E2430),
            ),
            textAlign: TextAlign.center,
          ),
          const Spacer(flex: 4),
        ],
      ),
    );
  }
}

class _CuratingLoaderPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;

    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 14.0
      ..strokeCap = StrokeCap.round;

    paint.color = const Color(0xFF1CB162);
    canvas.drawArc(Rect.fromCircle(center: center, radius: radius), 0, math.pi * 0.7, false, paint);

    paint.color = const Color(0xFFFF8A00);
    canvas.drawArc(Rect.fromCircle(center: center, radius: radius), math.pi * 0.85, math.pi * 0.5, false, paint);

    paint.color = const Color(0xFF9B51E0);
    canvas.drawArc(Rect.fromCircle(center: center, radius: radius), math.pi * 1.5, math.pi * 0.4, false, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

// ==========================================
// CALORIE PLAN PAINTER
// ==========================================
class _CaloriePlanPainter extends CustomPainter {
  final double proteinG;
  final double fatsG;
  final double fiberG;
  final double carbsG;

  _CaloriePlanPainter({
    required this.proteinG,
    required this.fatsG,
    required this.fiberG,
    required this.carbsG,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;

    final basePaint = Paint()
      ..color = const Color(0xFFE2E8F0)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 18.0;

    canvas.drawCircle(center, radius, basePaint);

    final totalG = proteinG + fatsG + fiberG + carbsG;
    if (totalG <= 0) return;

    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 18.0
      ..strokeCap = StrokeCap.butt;

    final double proteinAngle = (proteinG / totalG) * 2 * math.pi;
    final double fatsAngle = (fatsG / totalG) * 2 * math.pi;
    final double fiberAngle = (fiberG / totalG) * 2 * math.pi;
    final double carbsAngle = (carbsG / totalG) * 2 * math.pi;

    double startAngle = -math.pi / 2;

    paint.color = const Color(0xFFFF8A00);
    canvas.drawArc(Rect.fromCircle(center: center, radius: radius), startAngle, proteinAngle, false, paint);
    startAngle += proteinAngle;

    paint.color = const Color(0xFF9B51E0);
    canvas.drawArc(Rect.fromCircle(center: center, radius: radius), startAngle, fatsAngle, false, paint);
    startAngle += fatsAngle;

    paint.color = const Color(0xFF2F80ED);
    canvas.drawArc(Rect.fromCircle(center: center, radius: radius), startAngle, fiberAngle, false, paint);
    startAngle += fiberAngle;

    paint.color = const Color(0xFF1CB162);
    canvas.drawArc(Rect.fromCircle(center: center, radius: radius), startAngle, carbsAngle, false, paint);
  }

  @override
  bool shouldRepaint(covariant _CaloriePlanPainter oldDelegate) {
    return oldDelegate.proteinG != proteinG ||
        oldDelegate.fatsG != fatsG ||
        oldDelegate.fiberG != fiberG ||
        oldDelegate.carbsG != carbsG;
  }
}
