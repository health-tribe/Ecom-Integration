import 'dart:io';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/core/models/workout_model.dart';
import 'package:health_tribe_app/core/services/app_permission_service.dart';
import 'package:health_tribe_app/features/transformation/create_plan/exercise_picker_sheet.dart';
import 'package:health_tribe_app/features/transformation/create_plan/plan_overview_page.dart';

class CreatePlanPage extends StatefulWidget {
  final WorkoutPlan? planToEdit;
  const CreatePlanPage({super.key, this.planToEdit});

  @override
  State<CreatePlanPage> createState() => _CreatePlanPageState();
}

class _CreatePlanPageState extends State<CreatePlanPage> {
  final _titleController = TextEditingController();
  File? _posterImage;
  final ImagePicker _picker = ImagePicker();

  String _selectedDuration = '30 Days';
  bool _isCustomDuration = false;
  final TextEditingController _customDurationController =
      TextEditingController();
  int _selectedWorkoutDurationMins = 30;

  String _selectedReminder = 'Afternoon';
  int _frequencyDays = 2;
  int? _expandedDayIndex = 1;

  // Local state holding the list of exercises per day
  // Structure: Day index (1-based) -> List of Selected Exercises
  final Map<int, List<Exercise>> _dayRoutine = {};
  // Structure: Day index -> Is it a Rest Day?
  final Map<int, bool> _isRestDay = {};

  final ScrollController _scrollController = ScrollController();
  bool _isScrolled = false;

  final List<String> _durationOptions = [
    '15 Days',
    '30 Days',
    '45 Days',
    '90 Days',
    '180 Days',
    '365 Days',
    'Custom',
  ];

  final List<int> _workoutDurationOptions = [30, 45, 60];

  final List<Map<String, dynamic>> _reminderOptions = [
    {'label': 'Morning', 'asset': 'assets/images/sunrise-morning-glow.svg'},
    {'label': 'Afternoon', 'asset': 'assets/images/day.svg'},
    {'label': 'Evening', 'asset': 'assets/images/night.svg'},
  ];

  @override
  void initState() {
    super.initState();
    print(
      'DEBUG: CreatePlanPage initState called. planToEdit: ${widget.planToEdit?.id}, title: ${widget.planToEdit?.title}',
    );
    if (widget.planToEdit != null) {
      _titleController.text = widget.planToEdit!.title;
      _frequencyDays = widget.planToEdit!.days.length.clamp(2, 7);

      // Load days and exercises
      final plan = widget.planToEdit!;
      _selectedDuration = '${plan.durationDays} Days';
      _isCustomDuration = !_durationOptions.contains(_selectedDuration);
      if (_isCustomDuration) {
        _selectedDuration = '';
        _customDurationController.text = plan.durationDays.toString();
      }

      for (final day in plan.days) {
        if (!day.isRestDay && day.durationMins > 0) {
          _selectedWorkoutDurationMins = _workoutDurationOptions.contains(
            day.durationMins,
          )
              ? day.durationMins
              : 30;
          break;
        }
      }

      // Initialize routine map
      for (int i = 1; i <= 7; i++) {
        _dayRoutine[i] = [];
        _isRestDay[i] = false;
      }

      for (var day in plan.days) {
        final dNum = day.dayNumber;
        if (dNum >= 1 && dNum <= 7) {
          _dayRoutine[dNum] = List<Exercise>.from(day.exercises);
          _isRestDay[dNum] = day.isRestDay;
        }
      }
    } else {
      _initializeDefaultRoutine();
    }
  }

  void _initializeDefaultRoutine() {
    for (int i = 1; i <= 7; i++) {
      _dayRoutine[i] = [];
      _isRestDay[i] = (i == 3); // Make Day 3 default to recovery day
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _scrollController.dispose();
    _customDurationController.dispose();
    super.dispose();
  }

  Future<void> _pickPosterImage() async {
    try {
      // Try launching the picker directly first to leverage native out-of-process pickers (which require no permissions)
      final XFile? image = await _picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 85,
      );
      if (image != null) {
        setState(() {
          _posterImage = File(image.path);
        });
      }
    } catch (e) {
      // Fallback to requesting permission explicitly if the direct call throws a permission-related exception
      try {
        if (await AppPermissionService.requestGalleryImages()) {
          final XFile? image = await _picker.pickImage(
            source: ImageSource.gallery,
            imageQuality: 85,
          );
          if (image != null) {
            setState(() {
              _posterImage = File(image.path);
            });
          }
        }
      } catch (innerEx) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to pick image: $innerEx')),
        );
      }
    }
  }

  void _increaseDays() {
    if (_frequencyDays < 7) {
      setState(() {
        _frequencyDays++;
        if (_dayRoutine[_frequencyDays] == null) {
          _dayRoutine[_frequencyDays] = [];
          _isRestDay[_frequencyDays] = false;
        }
      });
    }
  }

  void _decreaseDays() {
    if (_frequencyDays > 2) {
      setState(() {
        _frequencyDays--;
      });
    }
  }

  void _openExercisePicker(int dayIndex) async {
    final List<Exercise>? selected = await showModalBottomSheet<List<Exercise>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) =>
          ExercisePickerSheet(alreadySelected: _dayRoutine[dayIndex] ?? []),
    );

    if (selected != null) {
      setState(() {
        _dayRoutine[dayIndex] = selected;
      });
    }
  }

  void _removeExercise(int dayIndex, int exerciseIndex) {
    setState(() {
      _dayRoutine[dayIndex]?.removeAt(exerciseIndex);
    });
  }

  int _calculateTotalExercises() {
    int count = 0;
    for (int i = 1; i <= _frequencyDays; i++) {
      if (_isRestDay[i] != true) {
        count += (_dayRoutine[i]?.length ?? 0);
      }
    }
    return count;
  }

  void _navigateToOverview() {
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a Plan Title')),
      );
      return;
    }

    // Build the WorkoutPlan model object containing dynamic details
    final List<WorkoutDay> workoutDays = [];
    for (int i = 1; i <= _frequencyDays; i++) {
      final isRest = _isRestDay[i] ?? false;
      workoutDays.add(
        WorkoutDay(
          id: 'day_$i',
          dayNumber: i,
          label: 'Day $i',
          muscleGroup: isRest
              ? 'REST'
              : (_dayRoutine[i]?.isNotEmpty == true
                    ? _dayRoutine[i]!.first.targetMuscle
                    : 'Focus'),
          durationMins: isRest ? 0 : _selectedWorkoutDurationMins,
          isRestDay: isRest,
          exercises: isRest ? [] : (_dayRoutine[i] ?? []),
        ),
      );
    }

    int totalPlanDays = 30; // default
    final durationStr = _isCustomDuration ? _customDurationController.text.trim() : _selectedDuration;
    final numMatch = RegExp(r'\d+').firstMatch(durationStr);
    if (numMatch != null) {
      totalPlanDays = int.tryParse(numMatch.group(0) ?? '30') ?? 30;
    }

    final customPlan = WorkoutPlan(
      id:
          widget.planToEdit?.id ??
          'custom_plan_${DateTime.now().millisecondsSinceEpoch}',
      title: title,
      description:
          widget.planToEdit?.description ??
          'Custom workout routine created by you.',
      splitType: widget.planToEdit?.splitType ?? 'CUSTOM',
      heroImageUri: _posterImage?.path ?? widget.planToEdit?.heroImageUri ?? '',
      durationDays: totalPlanDays,
      days: workoutDays,
    );

    String finalDuration = _selectedDuration;
    if (_isCustomDuration) {
      final customDays = _customDurationController.text.trim();
      if (customDays.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please enter a custom duration')),
        );
        return;
      }
      finalDuration = '$customDays Days';
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PlanOverviewPage(
          plan: customPlan,
          reminderTime: _selectedReminder,
          duration: finalDuration,
          totalExercises: _calculateTotalExercises(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.neutral100,
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(66),
        child: AppBar(
          backgroundColor: AppColors.neutral100,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          leading: IconButton(
            icon: const Icon(
              Icons.arrow_back_ios_new_rounded,
              color: AppColors.pblack500,
              size: 18,
            ),
            onPressed: () => Navigator.pop(context),
          ),
          centerTitle: true,
          title: Text(
            'Create your plan',
            style: GoogleFonts.dmSans(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: AppColors.pblack500,
            ),
          ),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              controller: _scrollController,
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 24),
              children: [
                _buildPosterUploadWidget(),
                const SizedBox(height: 20),
                _buildTitleTextField(),
                const SizedBox(height: 24),
                _buildDurationSelector(),
                const SizedBox(height: 24),
                _buildWorkoutDurationSelector(),
                const SizedBox(height: 24),
                _buildReminderSelector(),
                const SizedBox(height: 24),
                _buildFrequencySelector(),
                const SizedBox(height: 24),
                Text(
                  'Build your routine',
                  style: GoogleFonts.dmSans(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppColors.pblack500,
                  ),
                ),
                const SizedBox(height: 12),
                _buildRoutineBuilderList(),
              ],
            ),
          ),
          _buildBottomActionbar(),
        ],
      ),
    );
  }

  Widget _buildPosterUploadWidget() {
    final hasImage =
        _posterImage != null ||
        (widget.planToEdit?.heroImageUri.isNotEmpty == true);
    final isNetworkUrl =
        _posterImage == null &&
        widget.planToEdit?.heroImageUri.startsWith('http') == true;

    return GestureDetector(
      onTap: _pickPosterImage,
      child: Container(
        height: 150,
        decoration: BoxDecoration(
          color: AppColors.neutral200.withOpacity(0.3),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: AppColors.neutral200,
            width: 1.5,
            style: BorderStyle.solid,
          ),
          image: hasImage
              ? (isNetworkUrl
                    ? DecorationImage(
                        image: NetworkImage(widget.planToEdit!.heroImageUri),
                        fit: BoxFit.cover,
                      )
                    : DecorationImage(
                        image: FileImage(
                          _posterImage ?? File(widget.planToEdit!.heroImageUri),
                        ),
                        fit: BoxFit.cover,
                      ))
              : null,
        ),
        child: !hasImage
            ? Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(
                      Icons.add_a_photo_outlined,
                      color: AppColors.neutral600,
                      size: 28,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Add your plan poster',
                      style: GoogleFonts.dmSans(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.neutral600,
                      ),
                    ),
                  ],
                ),
              )
            : null,
      ),
    );
  }

  Widget _buildTitleTextField() {
    return TextField(
      controller: _titleController,
      style: GoogleFonts.dmSans(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: AppColors.pblack500,
      ),
      decoration: InputDecoration(
        labelText: 'Plan Title',
        labelStyle: GoogleFonts.dmSans(
          color: AppColors.neutral500,
          fontWeight: FontWeight.w500,
        ),
        floatingLabelStyle: GoogleFonts.dmSans(
          color: AppColors.green200,
          fontWeight: FontWeight.w600,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.neutral200),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.green200, width: 1.5),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 16,
        ),
      ),
    );
  }

  Widget _buildDurationSelector() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Plan duration',
          style: GoogleFonts.dmSans(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: AppColors.pblack500,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _durationOptions.map((option) {
            final isSelected =
                option == _selectedDuration ||
                (_isCustomDuration && option == 'Custom');
            return GestureDetector(
              onTap: () {
                setState(() {
                  if (option == 'Custom') {
                    _isCustomDuration = true;
                    _selectedDuration = '';
                  } else {
                    _isCustomDuration = false;
                    _selectedDuration = option;
                  }
                });
              },
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: isSelected
                      ? AppColors.green200
                      : AppColors.neutral200.withOpacity(0.3),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: isSelected
                        ? AppColors.green200
                        : AppColors.neutral200,
                  ),
                ),
                child: Text(
                  option,
                  style: GoogleFonts.dmSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: isSelected ? Colors.white : AppColors.neutral800,
                  ),
                ),
              ),
            );
          }).toList(),
        ),
        if (_isCustomDuration) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _customDurationController,
            keyboardType: TextInputType.number,
            style: GoogleFonts.dmSans(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: AppColors.pblack500,
            ),
            decoration: InputDecoration(
              hintText: 'Enter duration in days (e.g. 20)',
              hintStyle: GoogleFonts.dmSans(
                color: AppColors.neutral500,
                fontWeight: FontWeight.w500,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: AppColors.neutral200),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(
                  color: AppColors.green200,
                  width: 1.5,
                ),
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 14,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildWorkoutDurationSelector() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Workout duration',
          style: GoogleFonts.dmSans(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: AppColors.pblack500,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _workoutDurationOptions.map((durationMins) {
            final isSelected = _selectedWorkoutDurationMins == durationMins;
            return GestureDetector(
              onTap: () {
                setState(() {
                  _selectedWorkoutDurationMins = durationMins;
                });
              },
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: isSelected
                      ? AppColors.green200
                      : AppColors.neutral200.withOpacity(0.3),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: isSelected
                        ? AppColors.green200
                        : AppColors.neutral200,
                  ),
                ),
                child: Text(
                  '$durationMins Min',
                  style: GoogleFonts.dmSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: isSelected ? Colors.white : AppColors.neutral800,
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildReminderSelector() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Daily reminder',
          style: GoogleFonts.dmSans(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: AppColors.pblack500,
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: _reminderOptions.map((opt) {
            final isSelected = opt['label'] == _selectedReminder;
            return Expanded(
              child: GestureDetector(
                onTap: () => setState(() => _selectedReminder = opt['label']),
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  decoration: BoxDecoration(
                    color: isSelected ? AppColors.green10 : Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: isSelected
                          ? AppColors.green200
                          : AppColors.neutral200,
                      width: isSelected ? 1.5 : 1.0,
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SvgPicture.asset(
                        opt['asset'],
                        colorFilter: ColorFilter.mode(
                          isSelected
                              ? AppColors.green200
                              : AppColors.neutral800,
                          BlendMode.srcIn,
                        ),
                        width: 38,
                        height: 38,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        opt['label'],
                        style: GoogleFonts.dmSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: isSelected
                              ? AppColors.green200
                              : AppColors.neutral800,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildFrequencySelector() {
    final canAdd = _frequencyDays < 7;
    final canRemove = _frequencyDays > 2;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Workout frequency',
              style: GoogleFonts.dmSans(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppColors.neutral600,
              ),
            ),
            Text(
              '${_frequencyDays}days/week',
              style: GoogleFonts.dmSans(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: AppColors.green200,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        // Day selection capsules wrapping layout
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: List.generate(_frequencyDays - 1, (index) {
            final d = index + 2; // starts from 2 Days
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: AppColors.green10,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                '$d Days',
                style: GoogleFonts.dmSans(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.green200,
                ),
              ),
            );
          }),
        ),
        const SizedBox(height: 12),
        // Add / Remove buttons placed cleanly below the day list
        Row(
          children: [
            // + Add day button
            GestureDetector(
              onTap: canAdd ? _increaseDays : null,
              child: Opacity(
                opacity: canAdd ? 1.0 : 0.4,
                child: CustomPaint(
                  painter: DashedBorderPainter(
                    color: AppColors.pblack500.withOpacity(0.8),
                    borderRadius: 20,
                  ),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.add,
                          size: 16,
                          color: AppColors.pblack500,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'Add day',
                          style: GoogleFonts.dmSans(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppColors.pblack500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),

            // x Remove button
            GestureDetector(
              onTap: canRemove ? _decreaseDays : null,
              child: Opacity(
                opacity: canRemove ? 1.0 : 0.4,
                child: CustomPaint(
                  painter: DashedBorderPainter(
                    color: AppColors.red100.withOpacity(0.4),
                    borderRadius: 20,
                  ),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.close,
                          size: 16,
                          color: AppColors.red100,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'Remove',
                          style: GoogleFonts.dmSans(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppColors.red100,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildRoutineBuilderList() {
    return Column(
      children: List.generate(_frequencyDays, (index) {
        final dayNum = index + 1;
        final isRest = _isRestDay[dayNum] ?? false;
        final exercises = _dayRoutine[dayNum] ?? [];
        final isExpanded = _expandedDayIndex == dayNum;

        return Container(
          margin: const EdgeInsets.only(bottom: 14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.neutral200),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header Row (Always visible, expands/collapses on tap)
              GestureDetector(
                onTap: () {
                  setState(() {
                    _expandedDayIndex = isExpanded ? null : dayNum;
                  });
                },
                child: Container(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  color: Colors.transparent, // ensuring whole row is clickable
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Day $dayNum',
                              style: GoogleFonts.dmSans(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: AppColors.pblack500,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              isRest
                                  ? 'Recovery Day'
                                  : (exercises.isEmpty
                                        ? 'No exercises added yet'
                                        : '${exercises.length} Exercise${exercises.length > 1 ? 's' : ''} added'),
                              style: GoogleFonts.dmSans(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: isRest
                                    ? AppColors.green200
                                    : AppColors.neutral500,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Rest',
                            style: GoogleFonts.dmSans(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: isRest
                                  ? AppColors.green200
                                  : AppColors.neutral600,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Switch.adaptive(
                            value: isRest,
                            activeColor: AppColors.green200,
                            onChanged: (val) {
                              setState(() {
                                _isRestDay[dayNum] = val;
                              });
                            },
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            isExpanded
                                ? Icons.keyboard_arrow_up
                                : Icons.keyboard_arrow_down,
                            color: AppColors.neutral500,
                            size: 24,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              // Expanded Body Row
              if (isExpanded) ...[
                const Divider(color: AppColors.neutral200, height: 1),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: isRest
                      ? _buildRestDayPlaceholder()
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (exercises.isNotEmpty) ...[
                              ...List.generate(exercises.length, (idx) {
                                final ex = exercises[idx];
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 38,
                                        height: 38,
                                        decoration: BoxDecoration(
                                          color: AppColors.neutral200
                                              .withOpacity(0.5),
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                        ),
                                        child: const Icon(
                                          Icons.fitness_center_rounded,
                                          color: AppColors.neutral800,
                                          size: 18,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              ex.name,
                                              style: GoogleFonts.dmSans(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w700,
                                                color: AppColors.pblack500,
                                              ),
                                            ),
                                            Text(
                                              '${ex.sets} Sets x ${ex.reps} Reps',
                                              style: GoogleFonts.dmSans(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w500,
                                                color: AppColors.neutral600,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      IconButton(
                                        icon: const Icon(
                                          Icons.cancel_rounded,
                                          color: AppColors.neutral400,
                                          size: 20,
                                        ),
                                        onPressed: () =>
                                            _removeExercise(dayNum, idx),
                                      ),
                                    ],
                                  ),
                                );
                              }),
                              const SizedBox(height: 8),
                            ],
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                onPressed: () => _openExercisePicker(dayNum),
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 14,
                                  ),
                                  backgroundColor: Colors.white,
                                  foregroundColor: AppColors.green200,
                                  side: const BorderSide(
                                    color: AppColors.green200,
                                    width: 1.5,
                                  ),
                                  shape: const StadiumBorder(),
                                  elevation: 0,
                                ),
                                icon: const Icon(Icons.add, size: 18),
                                label: Text(
                                  exercises.isEmpty
                                      ? 'Add Exercise'
                                      : 'Add Another',
                                  style: GoogleFonts.dmSans(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                ),
              ],
            ],
          ),
        );
      }),
    );
  }

  Widget _buildRestDayPlaceholder() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
      decoration: BoxDecoration(
        color: AppColors.green10,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SvgPicture.asset(
            'assets/images/sleeping_cat_1.svg',
            width: 100,
            height: 100,
            fit: BoxFit.contain,
          ),
          const SizedBox(height: 12),
          Text(
            'Recovery day',
            style: GoogleFonts.dmSans(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: AppColors.green200,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Resting tend to boost performance and muscle growth',
            textAlign: TextAlign.center,
            style: GoogleFonts.dmSans(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: AppColors.neutral700,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomActionbar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border(
          top: BorderSide(color: AppColors.neutral200, width: 0.5),
        ),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          width: double.infinity,
          height: 52,
          child: ElevatedButton(
            onPressed: _navigateToOverview,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.green200,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: Text(
              'Finish plan',
              style: GoogleFonts.dmSans(
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class DashedBorderPainter extends CustomPainter {
  final Color color;
  final double strokeWidth;
  final double gap;
  final double dash;
  final double borderRadius;

  DashedBorderPainter({
    required this.color,
    this.strokeWidth = 1.5,
    this.gap = 4.0,
    this.dash = 6.0,
    required this.borderRadius,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke;

    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(0, 0, size.width, size.height),
          Radius.circular(borderRadius),
        ),
      );

    final Path dashedPath = Path();
    for (final PathMetric metric in path.computeMetrics()) {
      double distance = 0.0;
      while (distance < metric.length) {
        dashedPath.addPath(
          metric.extractPath(distance, distance + dash),
          Offset.zero,
        );
        distance += dash + gap;
      }
    }
    canvas.drawPath(dashedPath, paint);
  }

  @override
  bool shouldRepaint(DashedBorderPainter oldDelegate) =>
      color != oldDelegate.color ||
      strokeWidth != oldDelegate.strokeWidth ||
      gap != oldDelegate.gap ||
      dash != oldDelegate.dash ||
      borderRadius != oldDelegate.borderRadius;
}
