import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/core/models/workout_model.dart';

class ExercisePickerSheet extends StatefulWidget {
  final List<Exercise> alreadySelected;

  const ExercisePickerSheet({
    super.key,
    required this.alreadySelected,
  });

  @override
  State<ExercisePickerSheet> createState() => _ExercisePickerSheetState();
}

class _ExercisePickerSheetState extends State<ExercisePickerSheet> {
  String _searchQuery = '';
  String _selectedCategory = 'ALL';

  // List of mock exercises
  final List<Exercise> _mockExercises = [
    // Chest
    Exercise(
      id: 'ex_chest_press',
      name: 'Chest Press',
      reps: 12,
      sets: 3,
      thumbnailUri: '',
      targetMuscle: 'Chest',
      equipment: 'Bench & Barbell',
    ),
    Exercise(
      id: 'ex_pushups',
      name: 'Standard Pushups',
      reps: 15,
      sets: 3,
      thumbnailUri: '',
      targetMuscle: 'Chest',
      equipment: 'Bodyweight',
    ),
    Exercise(
      id: 'ex_chest_fly',
      name: 'Dumbbell Chest Fly',
      reps: 12,
      sets: 3,
      thumbnailUri: '',
      targetMuscle: 'Chest',
      equipment: 'Dumbbells',
    ),
    // Legs
    Exercise(
      id: 'ex_squats',
      name: 'Barbell Squats',
      reps: 10,
      sets: 4,
      thumbnailUri: '',
      targetMuscle: 'Legs',
      equipment: 'Barbell & Rack',
    ),
    Exercise(
      id: 'ex_lunges',
      name: 'Walking Lunges',
      reps: 12,
      sets: 3,
      thumbnailUri: '',
      targetMuscle: 'Legs',
      equipment: 'Dumbbells',
    ),
    Exercise(
      id: 'ex_leg_press',
      name: 'Leg Press Machine',
      reps: 12,
      sets: 3,
      thumbnailUri: '',
      targetMuscle: 'Legs',
      equipment: 'Machine',
    ),
    // Back
    Exercise(
      id: 'ex_deadlift',
      name: 'Barbell Deadlift',
      reps: 8,
      sets: 4,
      thumbnailUri: '',
      targetMuscle: 'Back',
      equipment: 'Barbell',
    ),
    Exercise(
      id: 'ex_pullups',
      name: 'Wide Grip Pullups',
      reps: 8,
      sets: 3,
      thumbnailUri: '',
      targetMuscle: 'Back',
      equipment: 'Pull-up Bar',
    ),
    Exercise(
      id: 'ex_lat_pulldown',
      name: 'Lat Pulldown',
      reps: 12,
      sets: 3,
      thumbnailUri: '',
      targetMuscle: 'Back',
      equipment: 'Cable Machine',
    ),
    // Shoulders
    Exercise(
      id: 'ex_shoulder_press',
      name: 'Dumbbell Shoulder Press',
      reps: 10,
      sets: 3,
      thumbnailUri: '',
      targetMuscle: 'Shoulders',
      equipment: 'Dumbbells',
    ),
    Exercise(
      id: 'ex_lateral_raise',
      name: 'Dumbbell Lateral Raise',
      reps: 12,
      sets: 3,
      thumbnailUri: '',
      targetMuscle: 'Shoulders',
      equipment: 'Dumbbells',
    ),
    // Arms
    Exercise(
      id: 'ex_bicep_curl',
      name: 'Incline Dumbbell Bicep Curl',
      reps: 12,
      sets: 3,
      thumbnailUri: '',
      targetMuscle: 'Arms',
      equipment: 'Dumbbells',
    ),
    Exercise(
      id: 'ex_tricep_dips',
      name: 'Bench Tricep Dips',
      reps: 15,
      sets: 3,
      thumbnailUri: '',
      targetMuscle: 'Arms',
      equipment: 'Bench',
    ),
  ];

  final List<String> _categories = ['ALL', 'Chest', 'Legs', 'Back', 'Shoulders', 'Arms'];

  // Current selections
  final List<Exercise> _selectedExercises = [];

  @override
  void initState() {
    super.initState();
    // Pre-populate with already selected exercises
    for (final ex in widget.alreadySelected) {
      _selectedExercises.add(ex);
    }
  }

  void _toggleSelection(Exercise exercise) {
    setState(() {
      final existingIndex = _selectedExercises.indexWhere((e) => e.id == exercise.id);
      if (existingIndex != -1) {
        _selectedExercises.removeAt(existingIndex);
      } else {
        _selectedExercises.add(exercise);
      }
    });
  }

  bool _isExerciseSelected(String id) {
    return _selectedExercises.any((e) => e.id == id);
  }

  void _updateSets(String id, int setsChange) {
    setState(() {
      final index = _selectedExercises.indexWhere((e) => e.id == id);
      if (index != -1) {
        final current = _selectedExercises[index];
        final newSets = (current.sets + setsChange).clamp(1, 10);
        _selectedExercises[index] = current.copyWith(sets: newSets);
      }
    });
  }

  void _updateReps(String id, int repsChange) {
    setState(() {
      final index = _selectedExercises.indexWhere((e) => e.id == id);
      if (index != -1) {
        final current = _selectedExercises[index];
        final newReps = (current.reps + repsChange).clamp(1, 100);
        _selectedExercises[index] = current.copyWith(reps: newReps);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _mockExercises.where((ex) {
      final matchesSearch = ex.name.toLowerCase().contains(_searchQuery.toLowerCase());
      final matchesCategory = _selectedCategory == 'ALL' || ex.targetMuscle == _selectedCategory;
      return matchesSearch && matchesCategory;
    }).toList();

    final screenHeight = MediaQuery.of(context).size.height;

    return Container(
      height: screenHeight * 0.85,
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        children: [
          _buildHeader(),
          _buildSearchField(),
          _buildCategoryFilters(),
          Expanded(
            child: filtered.isEmpty
                ? _buildEmptyState()
                : ListView.separated(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 12),
                    itemBuilder: (context, index) {
                      final ex = filtered[index];
                      final isSelected = _isExerciseSelected(ex.id);
                      // If selected, get the dynamic copied version with sets/reps edits
                      final displayEx = isSelected
                          ? _selectedExercises.firstWhere((e) => e.id == ex.id)
                          : ex;

                      return _buildExerciseListItem(displayEx, isSelected);
                    },
                  ),
          ),
          _buildBottomActionbar(),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    return Column(
      children: [
        const SizedBox(height: 10),
        Container(
          width: 42,
          height: 5,
          decoration: BoxDecoration(
            color: AppColors.neutral200,
            borderRadius: BorderRadius.circular(999),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Add Exercise',
                style: GoogleFonts.dmSans(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: AppColors.pblack500,
                ),
              ),
              GestureDetector(
                onTap: () => Navigator.pop(context),
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: const BoxDecoration(
                    color: AppColors.grey20100,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.close,
                    size: 16,
                    color: AppColors.neutral800,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSearchField() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
      child: TextField(
        onChanged: (val) => setState(() => _searchQuery = val),
        style: GoogleFonts.dmSans(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: AppColors.pblack500,
        ),
        decoration: InputDecoration(
          prefixIcon: const Icon(Icons.search, color: AppColors.neutral500),
          hintText: 'Search movements...',
          hintStyle: GoogleFonts.dmSans(color: AppColors.neutral500),
          filled: true,
          fillColor: AppColors.grey20100,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        ),
      ),
    );
  }

  Widget _buildCategoryFilters() {
    return SizedBox(
      height: 56,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        itemCount: _categories.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final cat = _categories[index];
          final isSelected = cat == _selectedCategory;

          return GestureDetector(
            onTap: () => setState(() => _selectedCategory = cat),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: isSelected ? AppColors.pblack500 : AppColors.grey20100,
                borderRadius: BorderRadius.circular(999),
              ),
              alignment: Alignment.center,
              child: Text(
                cat,
                style: GoogleFonts.dmSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: isSelected ? Colors.white : AppColors.neutral800,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(
            Icons.fitness_center_outlined,
            color: AppColors.neutral400,
            size: 40,
          ),
          const SizedBox(height: 10),
          Text(
            'No matching exercises found',
            style: GoogleFonts.dmSans(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: AppColors.neutral600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildExerciseListItem(Exercise ex, bool isSelected) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isSelected ? AppColors.green200 : AppColors.neutral200,
          width: isSelected ? 1.5 : 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Checkbox(
                value: isSelected,
                activeColor: AppColors.green200,
                onChanged: (_) => _toggleSelection(ex),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      ex.name,
                      style: GoogleFonts.dmSans(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: AppColors.pblack500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppColors.neutral200.withOpacity(0.5),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            ex.targetMuscle.toUpperCase(),
                            style: GoogleFonts.dmSans(
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                              color: AppColors.neutral700,
                            ),
                          ),
                        ),
                        if (ex.equipment.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Text(
                            ex.equipment,
                            style: GoogleFonts.dmSans(
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              color: AppColors.neutral600,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (isSelected) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.grey20100.withOpacity(0.5),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          'Sets',
                          style: GoogleFonts.dmSans(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppColors.neutral800,
                          ),
                        ),
                        const SizedBox(width: 10),
                        GestureDetector(
                          onTap: () => _updateSets(ex.id, -1),
                          child: const Icon(Icons.remove_circle_outline, size: 20, color: AppColors.neutral700),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          '${ex.sets}',
                          style: GoogleFonts.dmSans(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppColors.pblack500,
                          ),
                        ),
                        const SizedBox(width: 10),
                        GestureDetector(
                          onTap: () => _updateSets(ex.id, 1),
                          child: const Icon(Icons.add_circle_outline, size: 20, color: AppColors.neutral700),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    width: 1.5,
                    height: 24,
                    color: AppColors.neutral300,
                  ),
                  Expanded(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          'Reps',
                          style: GoogleFonts.dmSans(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppColors.neutral800,
                          ),
                        ),
                        const SizedBox(width: 10),
                        GestureDetector(
                          onTap: () => _updateReps(ex.id, -1),
                          child: const Icon(Icons.remove_circle_outline, size: 20, color: AppColors.neutral700),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          '${ex.reps}',
                          style: GoogleFonts.dmSans(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppColors.pblack500,
                          ),
                        ),
                        const SizedBox(width: 10),
                        GestureDetector(
                          onTap: () => _updateReps(ex.id, 1),
                          child: const Icon(Icons.add_circle_outline, size: 20, color: AppColors.neutral700),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBottomActionbar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: AppColors.neutral200, width: 0.5)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          width: double.infinity,
          height: 52,
          child: ElevatedButton(
            onPressed: () {
              Navigator.pop(context, _selectedExercises);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.pblack500,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: Text(
              'Add Selected (${_selectedExercises.length})',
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
