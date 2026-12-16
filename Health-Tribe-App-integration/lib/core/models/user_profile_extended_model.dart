/// Model for `GET /api/user/profile` (the extended profile).
///
/// Wraps the same fields as `/api/users-v2/profile` plus the new fitness and
/// demographic fields (DOB, age, gender, weight, height, fitness goal).
/// Named `UserProfileExtended` to avoid conflicts with any existing
/// user/profile model in the app.
enum FitnessGoal {
  weightLoss('weight_loss'),
  muscleGain('muscle_gain'),
  maintenance('maintenance'),
  endurance('endurance'),
  weightGain('weight_gain'),
  improveNutrition('improve_nutrition'),
  unknown('');

  const FitnessGoal(this.apiValue);

  final String apiValue;

  static FitnessGoal fromApi(dynamic value) {
    final normalized = value?.toString().trim().toLowerCase() ?? '';
    for (final goal in FitnessGoal.values) {
      if (goal.apiValue == normalized) {
        return goal;
      }
    }
    return FitnessGoal.unknown;
  }
}

enum UserGender {
  male('male'),
  female('female'),
  other('other'),
  unknown('');

  const UserGender(this.apiValue);

  final String apiValue;

  static UserGender fromApi(dynamic value) {
    final normalized = value?.toString().trim().toLowerCase() ?? '';
    for (final gender in UserGender.values) {
      if (gender.apiValue == normalized) {
        return gender;
      }
    }
    return UserGender.unknown;
  }
}

class UserProfileExtended {
  final String id;
  final String name;
  final String fullName;
  final String email;
  final String mobileNo;
  final String avatarUrl;
  final String dateOfBirth; // ISO YYYY-MM-DD; '' if not set
  final int? age;
  final UserGender gender;
  final double? weightKg;
  final double? heightCm;
  final FitnessGoal fitnessGoal;
  final DateTime? createdAt;

  const UserProfileExtended({
    required this.id,
    required this.name,
    required this.fullName,
    required this.email,
    required this.mobileNo,
    required this.avatarUrl,
    required this.dateOfBirth,
    required this.age,
    required this.gender,
    required this.weightKg,
    required this.heightCm,
    required this.fitnessGoal,
    required this.createdAt,
  });

  factory UserProfileExtended.fromJson(Map<String, dynamic> json) {
    return UserProfileExtended(
      id: _stringValue(json['id'] ?? json['user_id'] ?? json['uuid']),
      name: _stringValue(json['name'] ?? json['full_name']),
      fullName: _stringValue(json['full_name'] ?? json['name']),
      email: _stringValue(json['email']),
      mobileNo: _stringValue(json['mobile_no'] ?? json['mobileNo']),
      avatarUrl: _stringValue(json['avatar_url'] ?? json['avatarUrl']),
      dateOfBirth: _stringValue(json['date_of_birth'] ?? json['dateOfBirth']),
      age: _intOrNull(json['age']),
      gender: UserGender.fromApi(json['gender']),
      weightKg: _doubleOrNull(json['weight_kg'] ?? json['weight']),
      heightCm: _doubleOrNull(json['height_cm'] ?? json['height']),
      fitnessGoal: FitnessGoal.fromApi(
        json['fitness_goal'] ?? json['goal'],
      ),
      createdAt: _dateTimeOrNull(json['created_at'] ?? json['createdAt']),
    );
  }
}

/// Result of `PUT /api/user/fitness`.
class UserFitnessUpdate {
  final double? weightKg;
  final double? heightCm;
  final FitnessGoal fitnessGoal;
  final DateTime? updatedAt;

  const UserFitnessUpdate({
    required this.weightKg,
    required this.heightCm,
    required this.fitnessGoal,
    required this.updatedAt,
  });

  factory UserFitnessUpdate.fromJson(Map<String, dynamic> json) {
    return UserFitnessUpdate(
      weightKg: _doubleOrNull(json['weight_kg'] ?? json['weight']),
      heightCm: _doubleOrNull(json['height_cm'] ?? json['height']),
      fitnessGoal: FitnessGoal.fromApi(
        json['fitness_goal'] ?? json['goal'],
      ),
      updatedAt: _dateTimeOrNull(json['updated_at'] ?? json['updatedAt']),
    );
  }
}

/// Result of `POST /api/user/profile/image`.
class ProfileImageUploadResult {
  final String avatarUrl;
  final int sizeBytes;
  final String contentType;

  const ProfileImageUploadResult({
    required this.avatarUrl,
    required this.sizeBytes,
    required this.contentType,
  });

  factory ProfileImageUploadResult.fromJson(Map<String, dynamic> json) {
    return ProfileImageUploadResult(
      avatarUrl: _stringValue(json['avatar_url'] ?? json['avatarUrl']),
      sizeBytes: _intValue(json['size_bytes'] ?? json['sizeBytes']),
      contentType: _stringValue(json['content_type'] ?? json['contentType']),
    );
  }
}

/// Result of `POST /api/user/changepassword/request-otp`.
class PasswordChangeOtpRequest {
  final bool otpSent;
  final String mobileMasked;
  final int expiresIn;

  const PasswordChangeOtpRequest({
    required this.otpSent,
    required this.mobileMasked,
    required this.expiresIn,
  });

  factory PasswordChangeOtpRequest.fromJson(Map<String, dynamic> json) {
    return PasswordChangeOtpRequest(
      otpSent: _boolValue(json['otp_sent'] ?? json['otpSent']),
      mobileMasked: _stringValue(
        json['mobile_masked'] ?? json['mobileMasked'],
      ),
      expiresIn: _intValue(json['expires_in'] ?? json['expiresIn']),
    );
  }
}

/// Result of `GET /api/user/stats`.
class UserFitnessStats {
  final int totalWorkouts;
  final double caloriesToday;
  final int weeklyMinutes;
  final int streakDays;
  final int activeChallenges;

  const UserFitnessStats({
    required this.totalWorkouts,
    required this.caloriesToday,
    required this.weeklyMinutes,
    required this.streakDays,
    required this.activeChallenges,
  });

  factory UserFitnessStats.fromJson(Map<String, dynamic> json) {
    return UserFitnessStats(
      totalWorkouts: _intValue(
        json['total_workouts'] ?? json['totalWorkouts'],
      ),
      caloriesToday: _doubleValue(
        json['calories_today'] ?? json['caloriesToday'],
      ),
      weeklyMinutes: _intValue(
        json['weekly_minutes'] ?? json['weeklyMinutes'],
      ),
      streakDays: _intValue(json['streak_days'] ?? json['streakDays']),
      activeChallenges: _intValue(
        json['active_challenges'] ?? json['activeChallenges'],
      ),
    );
  }
}

String _stringValue(dynamic value) => value?.toString().trim() ?? '';

int _intValue(dynamic value) {
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

int? _intOrNull(dynamic value) {
  if (value == null) return null;
  if (value is num) return value.toInt();
  return int.tryParse(value.toString());
}

double _doubleValue(dynamic value) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '') ?? 0;
}

double? _doubleOrNull(dynamic value) {
  if (value == null) return null;
  if (value is num) return value.toDouble();
  return double.tryParse(value.toString());
}

bool _boolValue(dynamic value) {
  if (value is bool) return value;
  final normalized = value?.toString().trim().toLowerCase();
  return normalized == 'true' || normalized == '1' || normalized == 'yes';
}

DateTime? _dateTimeOrNull(dynamic value) {
  if (value == null) return null;
  final text = value.toString().trim();
  if (text.isEmpty) return null;
  return DateTime.tryParse(text);
}
