import 'api_service.dart';

class ExpertCategory {
  final String id;
  final String name;
  final String icon;
  final Map<String, dynamic> raw;

  const ExpertCategory({
    required this.id,
    required this.name,
    required this.icon,
    required this.raw,
  });

  factory ExpertCategory.fromJson(Map<String, dynamic> json) {
    return ExpertCategory(
      id: _stringValue(json['id']),
      name: _stringValue(json['name']),
      icon: _stringValue(json['icon'] ?? json['category_icon']),
      raw: json,
    );
  }
}

class ExpertSummary {
  final String id;
  final String fullName;
  final String avatarUrl;
  final String bio;
  final List<String> specializations;
  final List<String> certifications;
  final String categoryId;
  final String categoryName;
  final String categoryIcon;
  final Map<String, dynamic> raw;

  const ExpertSummary({
    required this.id,
    required this.fullName,
    required this.avatarUrl,
    required this.bio,
    required this.specializations,
    required this.certifications,
    required this.categoryId,
    required this.categoryName,
    required this.categoryIcon,
    required this.raw,
  });

  factory ExpertSummary.fromJson(Map<String, dynamic> json) {
    final nestedCategory = _asMap(json['category']);

    return ExpertSummary(
      id: _stringValue(json['id']),
      fullName: _stringValue(
        json['full_name'] ?? json['name'] ?? json['expert_name'],
      ),
      avatarUrl: _stringValue(
        json['avatar_url'] ??
            json['expert_avatar'] ??
            json['profile_image_url'] ??
            json['image_url'],
      ),
      bio: _stringValue(json['bio'] ?? json['about']),
      specializations: _stringList(
        json['specializations'] ??
            json['specialization'] ??
            json['expertise'] ??
            json['skills'],
      ),
      certifications: _stringList(json['certifications'] ?? json['licenses']),
      categoryId: _stringValue(
        json['category_id'] ??
            nestedCategory['id'] ??
            json['expert_category_id'],
      ),
      categoryName: _stringValue(
        json['category_name'] ??
            nestedCategory['name'] ??
            json['expert_category_name'],
      ),
      categoryIcon: _stringValue(
        json['category_icon'] ?? nestedCategory['icon'],
      ),
      raw: json,
    );
  }
}

class ExpertDetail extends ExpertSummary {
  final List<Map<String, dynamic>> availability;

  const ExpertDetail({
    required super.id,
    required super.fullName,
    required super.avatarUrl,
    required super.bio,
    required super.specializations,
    required super.certifications,
    required super.categoryId,
    required super.categoryName,
    required super.categoryIcon,
    required super.raw,
    required this.availability,
  });

  factory ExpertDetail.fromJson(Map<String, dynamic> json) {
    final base = ExpertSummary.fromJson(json);
    final availability = _extractMapList(
      json['availability'],
      preferredKeys: const ['availability', 'slots', 'items', 'data'],
    );

    return ExpertDetail(
      id: base.id,
      fullName: base.fullName,
      avatarUrl: base.avatarUrl,
      bio: base.bio,
      specializations: base.specializations,
      certifications: base.certifications,
      categoryId: base.categoryId,
      categoryName: base.categoryName,
      categoryIcon: base.categoryIcon,
      raw: base.raw,
      availability: availability,
    );
  }
}

class ExpertAppointment {
  final String id;
  final String expertId;
  final String expertName;
  final String expertAvatar;
  final String status;
  final DateTime? scheduledAt;
  final int durationMinutes;
  final String notes;
  final String meetingLink;
  final Map<String, dynamic> raw;

  const ExpertAppointment({
    required this.id,
    required this.expertId,
    required this.expertName,
    required this.expertAvatar,
    required this.status,
    required this.scheduledAt,
    required this.durationMinutes,
    required this.notes,
    required this.meetingLink,
    required this.raw,
  });

  factory ExpertAppointment.fromJson(Map<String, dynamic> json) {
    final nestedExpert = _asMap(
      json['expert'] ?? json['experts'] ?? json['expert_profile'],
    );

    return ExpertAppointment(
      id: _stringValue(json['id']),
      expertId: _stringValue(
        json['expert_id'] ?? nestedExpert['id'] ?? json['doctor_id'],
      ),
      expertName: _stringValue(
        json['expert_name'] ??
            nestedExpert['full_name'] ??
            nestedExpert['name'] ??
            json['full_name'],
      ),
      expertAvatar: _stringValue(
        json['expert_avatar'] ??
            nestedExpert['avatar_url'] ??
            json['avatar_url'],
      ),
      status: _stringValue(json['status']).toLowerCase(),
      scheduledAt: DateTime.tryParse(_stringValue(json['scheduled_at'])),
      durationMinutes: _intValue(json['duration_minutes']),
      notes: _stringValue(json['notes']),
      meetingLink: _stringValue(json['meeting_link']),
      raw: json,
    );
  }

  bool get canCancel {
    if (status == 'cancelled' || status == 'completed') {
      return false;
    }
    if (scheduledAt == null) {
      return true;
    }
    return scheduledAt!.isAfter(DateTime.now());
  }

  String get statusLabel {
    if (status.isEmpty) return 'unknown';
    return status[0].toUpperCase() + status.substring(1);
  }
}

class ExpertService {
  const ExpertService._();

  static Future<List<ExpertCategory>> getCategories() async {
    final response = await ApiService.get('api/experts/categories');
    if (!response.success) {
      throw response.error ?? 'Failed to fetch expert categories.';
    }

    return _extractMapList(
      response.data,
      preferredKeys: const ['categories', 'items', 'results', 'data'],
    ).map(ExpertCategory.fromJson).toList();
  }

  static Future<List<ExpertSummary>> getExperts({
    String? categoryId,
    String? search,
  }) async {
    final trimmedCategory = categoryId?.trim() ?? '';
    final trimmedSearch = search?.trim() ?? '';

    final params = <String, String>{
      if (trimmedCategory.isNotEmpty && trimmedCategory.toLowerCase() != 'all')
        'category_id': trimmedCategory,
      if (trimmedSearch.isNotEmpty) 'search': trimmedSearch,
    };

    final response = await ApiService.get(
      'api/experts/list',
      params: params.isEmpty ? null : params,
    );
    if (!response.success) {
      throw response.error ?? 'Failed to fetch experts.';
    }

    return _extractMapList(
      response.data,
      preferredKeys: const ['experts', 'items', 'results', 'data'],
    ).map(ExpertSummary.fromJson).toList();
  }

  static Future<ExpertDetail> getExpertDetail(String expertId) async {
    final response = await ApiService.get('api/experts/detail/$expertId');
    if (!response.success) {
      throw response.error ?? 'Failed to fetch expert details.';
    }

    if (response.data is Map<String, dynamic>) {
      return ExpertDetail.fromJson(response.data as Map<String, dynamic>);
    }
    if (response.data is Map) {
      return ExpertDetail.fromJson(
        Map<String, dynamic>.from(response.data as Map),
      );
    }

    throw 'Expert details are unavailable right now.';
  }

  static Future<List<Map<String, dynamic>>> getAvailability(
    String expertId,
  ) async {
    final response = await ApiService.get('api/experts/availability/$expertId');
    if (!response.success) {
      throw response.error ?? 'Failed to fetch expert availability.';
    }

    final availability = _extractMapList(
      response.data,
      preferredKeys: const ['availability', 'slots', 'items', 'data'],
    );
    if (availability.isNotEmpty) {
      return availability;
    }

    if (response.data is Map) {
      return [Map<String, dynamic>.from(response.data as Map)];
    }

    return const [];
  }

  static Future<ExpertAppointment> bookAppointment({
    required String expertId,
    required DateTime scheduledAtUtc,
    required int durationMinutes,
    String? notes,
  }) async {
    final response = await ApiService.authPost(
      'api/experts/book',
      body: {
        'expert_id': expertId,
        'scheduled_at': scheduledAtUtc.toIso8601String(),
        'duration_minutes': durationMinutes,
        if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
      },
    );

    if (!response.success) {
      throw response.error ?? 'Failed to book appointment.';
    }

    if (response.data is Map<String, dynamic>) {
      return ExpertAppointment.fromJson(response.data as Map<String, dynamic>);
    }
    if (response.data is Map) {
      return ExpertAppointment.fromJson(
        Map<String, dynamic>.from(response.data as Map),
      );
    }

    return ExpertAppointment(
      id: '',
      expertId: expertId,
      expertName: '',
      expertAvatar: '',
      status: 'pending',
      scheduledAt: scheduledAtUtc,
      durationMinutes: durationMinutes,
      notes: notes?.trim() ?? '',
      meetingLink: '',
      raw: const {},
    );
  }

  static Future<List<ExpertAppointment>> getAppointments({
    String? status,
  }) async {
    final trimmedStatus = status?.trim().toLowerCase() ?? '';
    final params = <String, String>{
      if (trimmedStatus.isNotEmpty && trimmedStatus != 'all')
        'status': trimmedStatus,
    };

    final response = await ApiService.authGet(
      'api/experts/appointments',
      params: params.isEmpty ? null : params,
    );
    if (!response.success) {
      throw response.error ?? 'Failed to fetch appointments.';
    }

    return _extractMapList(
      response.data,
      preferredKeys: const ['appointments', 'items', 'results', 'data'],
    ).map(ExpertAppointment.fromJson).toList();
  }

  static Future<void> cancelAppointment(String appointmentId) async {
    final response = await ApiService.authPut(
      'api/experts/appointments/$appointmentId/cancel',
      body: const {},
    );
    if (!response.success) {
      throw response.error ?? 'Failed to cancel appointment.';
    }
  }

  static Future<List<ExpertSummary>> getMyExperts() async {
    final response = await ApiService.authGet('api/experts/my-experts');
    if (!response.success) {
      throw response.error ?? 'Failed to fetch your experts.';
    }

    return _extractMapList(
      response.data,
      preferredKeys: const ['experts', 'items', 'results', 'data'],
    ).map(ExpertSummary.fromJson).toList();
  }
}

List<Map<String, dynamic>> _extractMapList(
  dynamic data, {
  List<String> preferredKeys = const [],
}) {
  if (data is List) {
    return data
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  if (data is Map) {
    final map = Map<String, dynamic>.from(data);

    for (final key in preferredKeys) {
      final nested = map[key];
      final extracted = _extractMapList(nested, preferredKeys: preferredKeys);
      if (extracted.isNotEmpty) {
        return extracted;
      }
    }

    for (final key in const ['data', 'payload', 'result']) {
      final nested = map[key];
      final extracted = _extractMapList(nested, preferredKeys: preferredKeys);
      if (extracted.isNotEmpty) {
        return extracted;
      }
    }
  }

  return const [];
}

Map<String, dynamic> _asMap(dynamic value) {
  if (value is Map<String, dynamic>) {
    return value;
  }
  if (value is Map) {
    return Map<String, dynamic>.from(value);
  }
  return {};
}

List<String> _stringList(dynamic value) {
  if (value is List) {
    return value
        .map((item) => item.toString().trim())
        .where((item) => item.isNotEmpty)
        .toList();
  }
  final single = _stringValue(value);
  return single.isEmpty ? const [] : [single];
}

String _stringValue(dynamic value) => value?.toString().trim() ?? '';

int _intValue(dynamic value) {
  if (value is num) {
    return value.toInt();
  }
  return int.tryParse(_stringValue(value)) ?? 0;
}
