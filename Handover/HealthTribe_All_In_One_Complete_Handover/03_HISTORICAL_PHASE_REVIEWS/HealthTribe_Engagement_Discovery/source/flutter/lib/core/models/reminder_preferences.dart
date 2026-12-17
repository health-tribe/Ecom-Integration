class ReminderPreferences {
  final bool dailyReminderEnabled;
  final String dailyReminderTime;
  final bool inactivityNudgeEnabled;
  final int inactivityNudgeDays;
  final bool milestoneReminderEnabled;
  final bool deadlineReminderEnabled;
  final String timezone;

  const ReminderPreferences({
    required this.dailyReminderEnabled,
    required this.dailyReminderTime,
    required this.inactivityNudgeEnabled,
    required this.inactivityNudgeDays,
    required this.milestoneReminderEnabled,
    required this.deadlineReminderEnabled,
    required this.timezone,
  });

  factory ReminderPreferences.defaults() {
    return const ReminderPreferences(
      dailyReminderEnabled: false,
      dailyReminderTime: '09:00',
      inactivityNudgeEnabled: false,
      inactivityNudgeDays: 3,
      milestoneReminderEnabled: true,
      deadlineReminderEnabled: true,
      timezone: 'Asia/Kolkata',
    );
  }

  factory ReminderPreferences.fromJson(Map<String, dynamic> json) {
    return ReminderPreferences(
      dailyReminderEnabled: _readBool(
        json['daily_reminder_enabled'],
        fallback: false,
      ),
      dailyReminderTime:
          _readString(json['daily_reminder_time']) ?? '09:00',
      inactivityNudgeEnabled: _readBool(
        json['inactivity_nudge_enabled'],
        fallback: false,
      ),
      inactivityNudgeDays: _readInt(
        json['inactivity_nudge_days'],
        fallback: 3,
      ),
      milestoneReminderEnabled: _readBool(
        json['milestone_reminder_enabled'],
        fallback: true,
      ),
      deadlineReminderEnabled: _readBool(
        json['deadline_reminder_enabled'],
        fallback: true,
      ),
      timezone: _readString(json['timezone']) ?? 'Asia/Kolkata',
    );
  }

  ReminderPreferences copyWith({
    bool? dailyReminderEnabled,
    String? dailyReminderTime,
    bool? inactivityNudgeEnabled,
    int? inactivityNudgeDays,
    bool? milestoneReminderEnabled,
    bool? deadlineReminderEnabled,
    String? timezone,
  }) {
    return ReminderPreferences(
      dailyReminderEnabled:
          dailyReminderEnabled ?? this.dailyReminderEnabled,
      dailyReminderTime: dailyReminderTime ?? this.dailyReminderTime,
      inactivityNudgeEnabled:
          inactivityNudgeEnabled ?? this.inactivityNudgeEnabled,
      inactivityNudgeDays: inactivityNudgeDays ?? this.inactivityNudgeDays,
      milestoneReminderEnabled:
          milestoneReminderEnabled ?? this.milestoneReminderEnabled,
      deadlineReminderEnabled:
          deadlineReminderEnabled ?? this.deadlineReminderEnabled,
      timezone: timezone ?? this.timezone,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'daily_reminder_enabled': dailyReminderEnabled,
      'daily_reminder_time': dailyReminderTime,
      'inactivity_nudge_enabled': inactivityNudgeEnabled,
      'inactivity_nudge_days': inactivityNudgeDays,
      'milestone_reminder_enabled': milestoneReminderEnabled,
      'deadline_reminder_enabled': deadlineReminderEnabled,
      'timezone': timezone,
    };
  }
}

bool _readBool(dynamic value, {required bool fallback}) {
  if (value is bool) return value;
  if (value is String) {
    final normalized = value.trim().toLowerCase();
    if (normalized == 'true') return true;
    if (normalized == 'false') return false;
  }
  return fallback;
}

int _readInt(dynamic value, {required int fallback}) {
  if (value is int) return value;
  return int.tryParse(value?.toString() ?? '') ?? fallback;
}

String? _readString(dynamic value) {
  final normalized = value?.toString().trim();
  if (normalized == null || normalized.isEmpty || normalized == 'null') {
    return null;
  }
  return normalized;
}
