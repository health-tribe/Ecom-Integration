import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/models/workout_model.dart';
import 'package:health_tribe_app/features/rewards/services/tribe_rewards_coordinator.dart';
import 'package:health_tribe_app/features/series/models/series_program.dart';
import 'package:health_tribe_app/features/series/services/series_service.dart';
import 'package:health_tribe_app/features/transformation/transformpage.dart';
import 'package:health_tribe_app/shared/widgets/horizontal_filter_bar.dart';

class SeriesDetailScreen extends StatefulWidget {
  final String programId;

  const SeriesDetailScreen({
    super.key,
    required this.programId,
  });

  @override
  State<SeriesDetailScreen> createState() => _SeriesDetailScreenState();
}

class _SeriesDetailScreenState extends State<SeriesDetailScreen> {
  SeriesProgram? _program;
  bool _isLoading = true;
  String? _error;
  int _selectedWeekIndex = 0;

  @override
  void initState() {
    super.initState();
    // 1. Immediately render from memory cache for 0ms transition
    final cached = SeriesService.getCachedProgramDetail(widget.programId);
    if (cached != null) {
      _program = cached;
      _isLoading = false;
    }
    _loadDetail();
  }

  Future<void> _loadDetail({bool forceRefresh = false}) async {
    if (_program == null) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }

    final prog = await SeriesService.getProgramDetail(
      widget.programId,
      forceRefresh: forceRefresh,
      onRevalidated: (fresh) {
        if (mounted) {
          setState(() {
            _program = fresh;
            _isLoading = false;
          });
        }
      },
    );
    if (!mounted) return;

    setState(() {
      _program = prog ?? _program;
      if (_program == null) {
        _error = 'Failed to load series details.';
      }
      _isLoading = false;
    });
  }

  Future<void> _handleStartDay(SeriesDay day) async {
    // Show clean flat bottom routine sheet
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      elevation: 0, // NO SHADOWS
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return Container(
          padding: const EdgeInsets.all(24),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'Day ${day.dayNumber} Routine',
                    style: GoogleFonts.dmSans(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: const Color(0xFF1E293B),
                    ),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '${day.totalDurationMinutes} MINS',
                      style: GoogleFonts.dmSans(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF475569),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                'Activities Included:',
                style: GoogleFonts.dmSans(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF64748B),
                ),
              ),
              const SizedBox(height: 8),
              if (day.activities.isEmpty)
                Text(
                  'No specific exercises scheduled for this day.',
                  style: GoogleFonts.dmSans(fontSize: 13, color: const Color(0xFF94A3B8)),
                )
              else
                ...day.activities.map(
                  (a) => Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFEDEDED), width: 1),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.check_circle_outline, size: 18, color: Color(0xFF0FA958)),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                a.name,
                                style: GoogleFonts.dmSans(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: const Color(0xFF1E293B),
                                ),
                              ),
                              if ((a.sets != null && a.sets! > 0) || (a.reps != null && a.reps! > 0))
                                Text(
                                  '${a.sets != null && a.sets! > 0 ? '${a.sets} sets' : ''}${(a.sets != null && a.sets! > 0 && a.reps != null && a.reps! > 0) ? ' • ' : ''}${a.reps != null && a.reps! > 0 ? '${a.reps} reps' : ''}',
                                  style: GoogleFonts.dmSans(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                    color: const Color(0xFF0FA958),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        Text(
                          '${a.durationMinutes} min',
                          style: GoogleFonts.dmSans(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: const Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0FA958),
                    elevation: 0, // NO SHADOWS
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: () async {
                    Navigator.of(ctx).pop();

                    final exercises = (day.activities.isNotEmpty
                        ? day.activities.map((a) {
                            return Exercise(
                              id: (a.exerciseId != null && a.exerciseId!.isNotEmpty) ? a.exerciseId! : a.id,
                              name: a.name,
                              reps: a.reps ?? 15,
                              sets: a.sets ?? 3,
                              thumbnailUri: a.exerciseThumbnailUrl ?? '',
                              targetMuscle: a.muscleGroup ?? 'Full Body',
                              description: 'Focus on proper form, tempo, and breathing.',
                            );
                          }).toList()
                        : [
                            Exercise(
                              id: 'series-day-${day.id}',
                              name: 'Day ${day.dayNumber} Routine',
                              reps: 15,
                              sets: 3,
                              thumbnailUri: '',
                              targetMuscle: 'Full Body',
                              description: 'Complete all sets with proper form.',
                            ),
                          ]);

                    await Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => ExerciseDetailPage(
                          exercises: exercises,
                          workoutTitle: '${_program?.title ?? 'Series'}: Day ${day.dayNumber}',
                          sourceType: 'series',
                          targetDurationSeconds: (day.totalDurationMinutes > 0 ? day.totalDurationMinutes : 1) * 60,
                          onWorkoutFinished: () async {
                            if (_program != null) {
                              final success = await SeriesService.completeDay(
                                programId: _program!.id,
                                dayId: day.id,
                                durationSeconds: day.totalDurationMinutes * 60,
                              );
                              if (success && mounted) {
                                unawaited(
                                  TribeRewardsCoordinator.claimReward(
                                    context: context,
                                    activityType: 'series',
                                    activityId: '${_program!.id}_${day.id}',
                                    points: 30,
                                    title: '${_program!.title}: Day ${day.dayNumber}',
                                  ),
                                );

                                final totalDays = _program!.weeks.fold<int>(0, (sum, w) => sum + w.days.length);
                                final completedCount = _program!.completedDayIds.length + 1;
                                if (totalDays > 0 && completedCount >= totalDays) {
                                  unawaited(
                                    TribeRewardsCoordinator.claimReward(
                                      context: context,
                                      activityType: 'series_bonus',
                                      activityId: '${_program!.id}_full_completion',
                                      points: 150,
                                      title: 'Full Series Completion Bonus: ${_program!.title}',
                                    ),
                                  );
                                }
                              }
                            }
                          },
                        ),
                      ),
                    );
                    await _loadDetail(forceRefresh: true);
                  },
                  child: Text(
                    'Start Day Routine',
                    style: GoogleFonts.dmSans(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFFFFFFF), // Clean flat white
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0, // NO SHADOWS
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20, color: Color(0xFF1E293B)),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          _program?.title ?? 'Series Program',
          style: GoogleFonts.dmSans(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: const Color(0xFF1E293B),
          ),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(color: const Color(0xFFEDEDED), height: 1),
        ),
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: Color(0xFF0FA958), strokeWidth: 2),
            )
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(_error!, style: GoogleFonts.dmSans(color: const Color(0xFF64748B))),
                      const SizedBox(height: 12),
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(elevation: 0),
                        onPressed: _loadDetail,
                        child: const Text('Try Again'),
                      ),
                    ],
                  ),
                )
              : _buildContent(),
    );
  }

  Widget _buildContent() {
    final prog = _program!;
    final weeks = prog.weeks;
    final selectedWeek = weeks.isNotEmpty && _selectedWeekIndex < weeks.length
        ? weeks[_selectedWeekIndex]
        : null;

    return RefreshIndicator(
      onRefresh: () => _loadDetail(forceRefresh: true),
      color: const Color(0xFF0FA958),
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(20),
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Program Header Card (Flat)
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: const Color(0xFFF7F7F8),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFEDEDED), width: 1),
              // NO SHADOWS
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFFE8F5E9),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        prog.difficulty.toUpperCase(),
                        style: GoogleFonts.dmSans(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFF0FA958),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFFE2E8F0),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '${prog.totalWeeks} WEEKS',
                        style: GoogleFonts.dmSans(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFF475569),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  prog.description,
                  style: GoogleFonts.dmSans(
                    fontSize: 13,
                    height: 1.4,
                    color: const Color(0xFF64748B),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),

          // Multi-Week Selector Tabs (Flat pills, NO SHADOWS)
          if (weeks.isNotEmpty) ...[
            Text(
              'Select Week',
              style: GoogleFonts.dmSans(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: const Color(0xFF1E293B),
              ),
            ),
            const SizedBox(height: 12),
            HorizontalFilterBar<int>(
              height: 40,
              padding: EdgeInsets.zero,
              items: List.generate(weeks.length, (i) => i),
              selectedItem: _selectedWeekIndex,
              labelBuilder: (idx) => 'Week ${weeks[idx].weekNumber}',
              onSelected: (idx) => setState(() => _selectedWeekIndex = idx),
            ),
            const SizedBox(height: 24),
          ],

          // Daily Routines Schedule
          if (selectedWeek != null) ...[
            Row(
              children: [
                Text(
                  'Week ${selectedWeek.weekNumber} Schedule',
                  style: GoogleFonts.dmSans(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: const Color(0xFF1E293B),
                  ),
                ),
                const Spacer(),
                Text(
                  selectedWeek.durationRange,
                  style: GoogleFonts.dmSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFF94A3B8),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (selectedWeek.days.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Text(
                    'No workout days planned for this week.',
                    style: GoogleFonts.dmSans(fontSize: 13, color: const Color(0xFF94A3B8)),
                  ),
                ),
              )
            else
              ...selectedWeek.days.map((day) => _buildDayCard(day, prog)),
          ],
        ],
      ),
    ),
  );
}

  Widget _buildDayCard(SeriesDay day, SeriesProgram prog) {
    final isCompleted = prog.completedDayIds.contains(day.id);
    final isUnlocked = day.isUnlockedByDefault || isCompleted || day.dayNumber == 1;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: isCompleted ? const Color(0xFFF4FBF7) : const Color(0xFFFFFFFF),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isCompleted ? const Color(0xFFC8E6C9) : const Color(0xFFEDEDED),
          width: 1,
        ),
        // NO SHADOWS
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: isUnlocked ? () => _handleStartDay(day) : null,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                // Day Number Pill / Icon
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: isCompleted
                        ? const Color(0xFF0FA958)
                        : (isUnlocked ? const Color(0xFFE8F5E9) : const Color(0xFFF1F5F9)),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  alignment: Alignment.center,
                  child: isCompleted
                      ? const Icon(Icons.check_rounded, color: Colors.white, size: 22)
                      : (isUnlocked
                          ? Text(
                              'D${day.dayNumber}',
                              style: GoogleFonts.dmSans(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: const Color(0xFF0FA958),
                              ),
                            )
                          : const Icon(Icons.lock_outline_rounded, color: Color(0xFF94A3B8), size: 18)),
                ),
                const SizedBox(width: 14),

                // Day Info
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Day ${day.dayNumber} Routine',
                        style: GoogleFonts.dmSans(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: isUnlocked ? const Color(0xFF1E293B) : const Color(0xFF94A3B8),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${day.totalDurationMinutes} min • ${day.activities.length} activities',
                        style: GoogleFonts.dmSans(
                          fontSize: 12,
                          color: const Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),

                // Right Action Arrow or Checkmark
                if (isUnlocked)
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFE2E8F0), width: 0.5),
                    ),
                    child: const Icon(
                      Icons.arrow_forward_ios_rounded,
                      size: 13,
                      color: Color(0xFF0FA958),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
