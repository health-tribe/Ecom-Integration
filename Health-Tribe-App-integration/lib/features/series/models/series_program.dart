class SeriesActivity {
  final String id;
  final String name;
  final int durationMinutes;
  final String? exerciseId;
  final String? exerciseName;
  final String? exerciseThumbnailUrl;
  final int? sets;
  final int? reps;
  final String? muscleGroup;
  final int sortOrder;

  SeriesActivity({
    required this.id,
    required this.name,
    this.durationMinutes = 15,
    this.exerciseId,
    this.exerciseName,
    this.exerciseThumbnailUrl,
    this.sets,
    this.reps,
    this.muscleGroup,
    this.sortOrder = 0,
  });

  factory SeriesActivity.fromJson(Map<String, dynamic> json) {
    return SeriesActivity(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? 'Activity',
      durationMinutes: json['durationMinutes'] ?? json['duration_minutes'] ?? 15,
      exerciseId: json['exerciseId'] ?? json['exercise_id'],
      exerciseName: json['exerciseName'] ?? json['exercise_name'],
      exerciseThumbnailUrl: json['exerciseThumbnailUri'] ?? json['exercise_thumbnail_url'],
      sets: json['sets'],
      reps: json['reps'],
      muscleGroup: json['muscleGroup'] ?? json['muscle_group'],
      sortOrder: json['sortOrder'] ?? json['sort_order'] ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'duration_minutes': durationMinutes,
    'exercise_id': exerciseId,
    'exercise_name': exerciseName,
    'exercise_thumbnail_url': exerciseThumbnailUrl,
    'sets': sets,
    'reps': reps,
    'muscle_group': muscleGroup,
    'sort_order': sortOrder,
  };
}

class SeriesDay {
  final String id;
  final int dayNumber;
  final int totalDurationMinutes;
  final bool isUnlockedByDefault;
  final int sortOrder;
  final List<SeriesActivity> activities;

  SeriesDay({
    required this.id,
    required this.dayNumber,
    this.totalDurationMinutes = 30,
    this.isUnlockedByDefault = false,
    this.sortOrder = 0,
    this.activities = const [],
  });

  factory SeriesDay.fromJson(Map<String, dynamic> json) {
    final rawActs = (json['activities'] ?? json['series_activities']) as List<dynamic>? ?? [];
    return SeriesDay(
      id: json['id']?.toString() ?? '',
      dayNumber: json['dayNumber'] ?? json['day_number'] ?? 1,
      totalDurationMinutes: json['totalDurationMinutes'] ?? json['total_duration_minutes'] ?? 30,
      isUnlockedByDefault: json['isUnlockedByDefault'] ?? json['is_unlocked_by_default'] ?? false,
      sortOrder: json['sortOrder'] ?? json['sort_order'] ?? 0,
      activities: rawActs.map((a) => SeriesActivity.fromJson(a as Map<String, dynamic>)).toList(),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'day_number': dayNumber,
    'total_duration_minutes': totalDurationMinutes,
    'is_unlocked_by_default': isUnlockedByDefault,
    'sort_order': sortOrder,
    'activities': activities.map((a) => a.toJson()).toList(),
  };
}

class SeriesWeek {
  final String id;
  final int weekNumber;
  final String difficulty;
  final int daysCount;
  final String durationRange;
  final int sortOrder;
  final List<SeriesDay> days;

  SeriesWeek({
    required this.id,
    required this.weekNumber,
    this.difficulty = 'Beginner',
    this.daysCount = 5,
    this.durationRange = '30–60 min',
    this.sortOrder = 0,
    this.days = const [],
  });

  factory SeriesWeek.fromJson(Map<String, dynamic> json) {
    final rawDays = (json['days'] ?? json['series_days']) as List<dynamic>? ?? [];
    return SeriesWeek(
      id: json['id']?.toString() ?? '',
      weekNumber: json['weekNumber'] ?? json['week_number'] ?? 1,
      difficulty: json['difficulty']?.toString() ?? 'Beginner',
      daysCount: json['daysCount'] ?? json['days_count'] ?? 5,
      durationRange: json['durationRange']?.toString() ?? json['duration_range']?.toString() ?? '30–60 min',
      sortOrder: json['sortOrder'] ?? json['sort_order'] ?? 0,
      days: rawDays.map((d) => SeriesDay.fromJson(d as Map<String, dynamic>)).toList(),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'week_number': weekNumber,
    'difficulty': difficulty,
    'days_count': daysCount,
    'duration_range': durationRange,
    'sort_order': sortOrder,
    'days': days.map((d) => d.toJson()).toList(),
  };
}

class SeriesEnrollment {
  final String? id;
  final int currentWeek;
  final int currentDay;
  final bool isCompleted;

  SeriesEnrollment({
    this.id,
    this.currentWeek = 1,
    this.currentDay = 1,
    this.isCompleted = false,
  });

  factory SeriesEnrollment.fromJson(Map<String, dynamic> json) {
    return SeriesEnrollment(
      id: json['id']?.toString(),
      currentWeek: json['current_week'] ?? json['currentWeek'] ?? 1,
      currentDay: json['current_day'] ?? json['currentDay'] ?? 1,
      isCompleted: json['is_completed'] ?? json['isCompleted'] ?? false,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'current_week': currentWeek,
    'current_day': currentDay,
    'is_completed': isCompleted,
  };
}

class SeriesProgram {
  final String id;
  final String title;
  final String difficulty;
  final int totalWeeks;
  final String description;
  final String? iconUrl;
  final bool isActive;
  final int sortOrder;
  final List<SeriesWeek> weeks;
  final SeriesEnrollment? enrollment;
  final Set<String> completedDayIds;

  SeriesProgram({
    required this.id,
    required this.title,
    this.difficulty = 'Beginner',
    this.totalWeeks = 4,
    this.description = '',
    this.iconUrl,
    this.isActive = true,
    this.sortOrder = 0,
    this.weeks = const [],
    this.enrollment,
    this.completedDayIds = const {},
  });

  factory SeriesProgram.fromJson(Map<String, dynamic> json) {
    final rawWeeks = (json['weeks'] ?? json['series_weeks']) as List<dynamic>? ?? [];
    final rawEnroll = json['enrollment'] as Map<String, dynamic>?;
    final rawProgress = json['progress'] as List<dynamic>? ?? [];

    final completedIds = <String>{};
    for (final p in rawProgress) {
      if (p is Map<String, dynamic> && p['day_id'] != null) {
        completedIds.add(p['day_id'].toString());
      }
    }

    return SeriesProgram(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? 'Series Program',
      difficulty: json['difficulty']?.toString() ?? 'Beginner',
      totalWeeks: json['totalWeeks'] ?? json['total_weeks'] ?? 4,
      description: json['description']?.toString() ?? '',
      iconUrl: json['iconUrl'] ?? json['icon_url'],
      isActive: json['isActive'] ?? json['is_active'] ?? true,
      sortOrder: json['sortOrder'] ?? json['sort_order'] ?? 0,
      weeks: rawWeeks.map((w) => SeriesWeek.fromJson(w as Map<String, dynamic>)).toList(),
      enrollment: rawEnroll != null ? SeriesEnrollment.fromJson(rawEnroll) : null,
      completedDayIds: completedIds,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'difficulty': difficulty,
    'total_weeks': totalWeeks,
    'description': description,
    'icon_url': iconUrl,
    'is_active': isActive,
    'sort_order': sortOrder,
    'weeks': weeks.map((w) => w.toJson()).toList(),
    'enrollment': enrollment?.toJson(),
    'progress': completedDayIds.map((dayId) => {'day_id': dayId}).toList(),
  };

  SeriesProgram copyWith({
    String? id,
    String? title,
    String? difficulty,
    int? totalWeeks,
    String? description,
    String? iconUrl,
    bool? isActive,
    int? sortOrder,
    List<SeriesWeek>? weeks,
    SeriesEnrollment? enrollment,
    Set<String>? completedDayIds,
  }) {
    return SeriesProgram(
      id: id ?? this.id,
      title: title ?? this.title,
      difficulty: difficulty ?? this.difficulty,
      totalWeeks: totalWeeks ?? this.totalWeeks,
      description: description ?? this.description,
      iconUrl: iconUrl ?? this.iconUrl,
      isActive: isActive ?? this.isActive,
      sortOrder: sortOrder ?? this.sortOrder,
      weeks: weeks ?? this.weeks,
      enrollment: enrollment ?? this.enrollment,
      completedDayIds: completedDayIds ?? this.completedDayIds,
    );
  }
}
