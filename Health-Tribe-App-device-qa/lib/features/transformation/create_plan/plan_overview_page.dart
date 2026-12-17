import 'dart:io';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/core/models/workout_model.dart';
import 'package:health_tribe_app/features/transformation/create_plan/plan_created_success_page.dart';
import 'package:health_tribe_app/core/services/transformation_service.dart';

class PlanOverviewPage extends StatefulWidget {
  final WorkoutPlan plan;
  final String reminderTime;
  final String duration;
  final int totalExercises;

  const PlanOverviewPage({
    super.key,
    required this.plan,
    required this.reminderTime,
    required this.duration,
    required this.totalExercises,
  });

  @override
  State<PlanOverviewPage> createState() => _PlanOverviewPageState();
}

class _PlanOverviewPageState extends State<PlanOverviewPage> {
  final Set<int> _expandedDays = {};
  late WorkoutPlan _localPlan;
  late int _totalExercises;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    // Create a mutable copy of the workout plan
    _localPlan = widget.plan.copyWith(
      days: widget.plan.days.map((day) => day.copyWith(
        exercises: List<Exercise>.from(day.exercises),
      )).toList(),
    );
    _calculateTotalExercises();
  }

  void _calculateTotalExercises() {
    int total = 0;
    for (final day in _localPlan.days) {
      if (!day.isRestDay) {
        total += day.exercises.length;
      }
    }
    _totalExercises = total;
  }

  int _workoutDurationMins() {
    for (final day in _localPlan.days) {
      if (!day.isRestDay && day.durationMins > 0) {
        return day.durationMins;
      }
    }
    return 30;
  }

  void _showEditExerciseSheet(BuildContext context, int dayIdx, int exIdx, Exercise ex) {
    int localSets = ex.sets;
    int localReps = ex.reps;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setModalState) {
            return Container(
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
              ),
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Handle indicator
                  Align(
                    alignment: Alignment.center,
                    child: Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(
                        color: AppColors.neutral300,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  
                  // Title and Subtitle Row
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              ex.name,
                              style: GoogleFonts.dmSans(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                color: AppColors.pblack500,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '${ex.targetMuscle.isNotEmpty ? ex.targetMuscle : 'Strength'} Focus',
                              style: GoogleFonts.dmSans(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: AppColors.green200,
                              ),
                            ),
                          ],
                        ),
                      ),
                      // Trash delete button
                      GestureDetector(
                        onTap: () {
                          Navigator.pop(ctx);
                          _deleteExercise(dayIdx, exIdx);
                        },
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppColors.red10,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.delete_outline_rounded,
                            color: AppColors.red100,
                            size: 22,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 28),

                  // Sets and Reps Stepper Controls
                  Row(
                    children: [
                      // Sets Column
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'SETS',
                              style: GoogleFonts.dmSans(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: AppColors.neutral500,
                                letterSpacing: 0.5,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF7F7F7),
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  // Minus Button
                                  GestureDetector(
                                    onTap: () {
                                      if (localSets > 1) {
                                        setModalState(() => localSets--);
                                      }
                                    },
                                    child: Container(
                                      width: 36,
                                      height: 36,
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        shape: BoxShape.circle,
                                        border: Border.all(color: const Color(0xFFEAEAEA)),
                                      ),
                                      child: const Icon(
                                        Icons.remove,
                                        color: AppColors.neutral600,
                                        size: 18,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    '$localSets',
                                    style: GoogleFonts.dmSans(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.pblack500,
                                    ),
                                  ),
                                  // Plus Button
                                  GestureDetector(
                                    onTap: () {
                                      setModalState(() => localSets++);
                                    },
                                    child: Container(
                                      width: 36,
                                      height: 36,
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        shape: BoxShape.circle,
                                        border: Border.all(color: const Color(0xFFEAEAEA)),
                                      ),
                                      child: const Icon(
                                        Icons.add,
                                        color: AppColors.neutral600,
                                        size: 18,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 16),
                      // Reps Column
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'REPS',
                              style: GoogleFonts.dmSans(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: AppColors.neutral500,
                                letterSpacing: 0.5,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF7F7F7),
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  // Minus Button
                                  GestureDetector(
                                    onTap: () {
                                      if (localReps > 1) {
                                        setModalState(() => localReps--);
                                      }
                                    },
                                    child: Container(
                                      width: 36,
                                      height: 36,
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        shape: BoxShape.circle,
                                        border: Border.all(color: const Color(0xFFEAEAEA)),
                                      ),
                                      child: const Icon(
                                        Icons.remove,
                                        color: AppColors.neutral600,
                                        size: 18,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    '$localReps',
                                    style: GoogleFonts.dmSans(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.pblack500,
                                    ),
                                  ),
                                  // Plus Button
                                  GestureDetector(
                                    onTap: () {
                                      setModalState(() => localReps++);
                                    },
                                    child: Container(
                                      width: 36,
                                      height: 36,
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        shape: BoxShape.circle,
                                        border: Border.all(color: const Color(0xFFEAEAEA)),
                                      ),
                                      child: const Icon(
                                        Icons.add,
                                        color: AppColors.neutral600,
                                        size: 18,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 32),

                  // Bottom Save Changes pill button
                  SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: ElevatedButton(
                      onPressed: () {
                        setState(() {
                          _localPlan.days[dayIdx].exercises[exIdx] = ex.copyWith(
                            sets: localSets,
                            reps: localReps,
                          );
                          _calculateTotalExercises();
                        });
                        Navigator.pop(ctx);
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.green200,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: const StadiumBorder(),
                      ),
                      child: Text(
                        'Save Changes',
                        style: GoogleFonts.dmSans(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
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

  void _deleteExercise(int dayIdx, int exIdx) {
    final removedExercise = _localPlan.days[dayIdx].exercises[exIdx];

    setState(() {
      _localPlan.days[dayIdx].exercises.removeAt(exIdx);
      _calculateTotalExercises();
    });

    // Proactively clear any active snack bars to avoid queue stacking
    ScaffoldMessenger.of(context).clearSnackBars();

    // Show high-fidelity floating SnackBar with Undo action
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: const Color(0xFF1E293B),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        margin: EdgeInsets.fromLTRB(
          18,
          0,
          18,
          84 + MediaQuery.of(context).padding.bottom + 12,
        ),
        duration: const Duration(seconds: 4),
        content: Text(
          'Exercise removed',
          style: GoogleFonts.dmSans(
            color: Colors.white,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
        action: SnackBarAction(
          label: 'Undo',
          textColor: AppColors.green200,
          onPressed: () {
            setState(() {
              _localPlan.days[dayIdx].exercises.insert(exIdx, removedExercise);
              _calculateTotalExercises();
            });
          },
        ),
      ),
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
          centerTitle: false,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _localPlan.title,
                style: GoogleFonts.dmSans(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: AppColors.pblack500,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Review your custom workout schedule',
                style: GoogleFonts.dmSans(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: AppColors.neutral600,
                ),
              ),
            ],
          ),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 24),
              children: [
                _buildSummarySection(context),
                const SizedBox(height: 24),
                Text(
                  'Your ${_localPlan.days.length}-Day Plan',
                  style: GoogleFonts.dmSans(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppColors.pblack500,
                  ),
                ),
                const SizedBox(height: 12),
                _buildScheduleList(),
              ],
            ),
          ),
          _buildBottomActionbar(context),
        ],
      ),
    );
  }

  Widget _buildSummarySection(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final cardWidth = (screenWidth - 36 - 12) / 2;

    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        _buildSummaryCard(
          width: cardWidth,
          title: 'Duration',
          value: widget.duration.toUpperCase(),
        ),
        _buildSummaryCard(
          width: cardWidth,
          title: 'Reminder',
          value: widget.reminderTime,
        ),
        _buildSummaryCard(
          width: cardWidth,
          title: 'Workout',
          value: '${_workoutDurationMins()} Min',
        ),
        _buildSummaryCard(
          width: cardWidth,
          title: 'Frequency',
          value: '${_localPlan.days.length} Days/Wk',
        ),
        _buildSummaryCard(
          width: cardWidth,
          title: 'Total',
          value: '$_totalExercises Exercises.',
        ),
      ],
    );
  }

  Widget _buildSummaryCard({
    required double width,
    required String title,
    required String value,
  }) {
    return Container(
      width: width,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      decoration: BoxDecoration(
        color: AppColors.green10,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.green200.withOpacity(0.15)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title.toUpperCase(),
            style: GoogleFonts.dmSans(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: AppColors.green200,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: GoogleFonts.dmSans(
              fontSize: 19,
              fontWeight: FontWeight.w800,
              color: AppColors.pblack500,
              letterSpacing: -0.2,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildScheduleList() {
    return Column(
      children: List.generate(_localPlan.days.length, (dayIdx) {
        final day = _localPlan.days[dayIdx];
        final isExpanded = _expandedDays.contains(day.dayNumber);

        return Container(
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.neutral200),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GestureDetector(
                onTap: () {
                  setState(() {
                    if (isExpanded) {
                      _expandedDays.remove(day.dayNumber);
                    } else {
                      _expandedDays.add(day.dayNumber);
                    }
                  });
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  color: Colors.transparent, // make entire row tappable
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        day.label,
                        style: GoogleFonts.dmSans(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: AppColors.pblack500,
                        ),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (day.isRestDay)
                            Text(
                              'Recovery Day',
                              style: GoogleFonts.dmSans(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: AppColors.green200,
                              ),
                            )
                          else
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF7F7F7),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '${day.exercises.length} Exercises - ${day.durationMins} Min',
                                style: GoogleFonts.dmSans(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.neutral600,
                                ),
                              ),
                            ),
                          const SizedBox(width: 8),
                          Icon(
                            isExpanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                            color: AppColors.neutral500,
                            size: 20,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              if (isExpanded) ...[
                const Divider(color: AppColors.neutral200, height: 1),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: day.isRestDay
                      ? _buildRestDayPlaceholder()
                      : day.exercises.isEmpty
                          ? Text(
                              'No exercises added yet',
                              style: GoogleFonts.dmSans(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                color: AppColors.neutral500,
                              ),
                            )
                          : ListView.separated(
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              itemCount: day.exercises.length,
                              separatorBuilder: (_, __) => const SizedBox(height: 10),
                              itemBuilder: (context, idx) {
                                final ex = day.exercises[idx];
                                return Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(color: const Color(0xFFF1F5F9)),
                                  ),
                                  child: Row(
                                    children: [
                                      // Drag Handle (six-dot drag indicator)
                                      const Icon(
                                        Icons.drag_indicator_rounded,
                                        color: AppColors.neutral400,
                                        size: 20,
                                      ),
                                      const SizedBox(width: 12),
                                      // Main clickable body to open sets/reps edit modal
                                      Expanded(
                                        child: GestureDetector(
                                          onTap: () => _showEditExerciseSheet(context, dayIdx, idx, ex),
                                          behavior: HitTestBehavior.translucent,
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
                                              const SizedBox(height: 4),
                                              Text(
                                                '${ex.sets} sets x ${ex.reps} reps',
                                                style: GoogleFonts.dmSans(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w500,
                                                  color: AppColors.neutral500,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      // Delete Cross Button
                                      GestureDetector(
                                        onTap: () => _deleteExercise(dayIdx, idx),
                                        child: Container(
                                          padding: const EdgeInsets.all(6),
                                          decoration: BoxDecoration(
                                            color: Colors.white,
                                            shape: BoxShape.circle,
                                            border: Border.all(color: const Color(0xFFEAEAEA)),
                                          ),
                                          child: const Icon(
                                            Icons.close_rounded,
                                            color: AppColors.neutral500,
                                            size: 14,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                ),
              ],
            ],
          ),
        );
      }),
    );
  }

  Widget _buildBottomActionbar(BuildContext context) {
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
            onPressed: _saving
                ? null
                : () async {
                    setState(() => _saving = true);
                    try {
                      final savedPlan = await TransformationService.saveCustomPlan(_localPlan);
                      TransformationService.userPlans.clear();
                      TransformationService.userPlans.add(savedPlan);

                      if (mounted) {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => PlanCreatedSuccessPage(plan: savedPlan),
                          ),
                        );
                      }
                    } catch (e) {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Failed to save plan: ${e.toString().replaceAll('Exception: ', '')}',
                            ),
                          ),
                        );
                      }
                    } finally {
                      if (mounted) {
                        setState(() => _saving = false);
                      }
                    }
                  },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.green200,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: const StadiumBorder(),
            ),
            child: _saving
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      color: Colors.white,
                      strokeWidth: 2.5,
                    ),
                  )
                : Text(
                    'Save Plan',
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
