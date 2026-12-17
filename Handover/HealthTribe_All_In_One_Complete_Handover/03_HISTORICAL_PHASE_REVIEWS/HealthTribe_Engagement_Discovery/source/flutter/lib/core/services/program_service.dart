import 'api_service.dart';

class ProgramsListData {
  final ProgramListItem? featuredItem;
  final List<ProgramListItem> items;
  final Map<String, ProgramEnrollment> enrollmentsByProgramId;
  final Map<String, ProgramProgressSummary> progressByProgramId;

  const ProgramsListData({
    required this.featuredItem,
    required this.items,
    required this.enrollmentsByProgramId,
    required this.progressByProgramId,
  });

  bool isEnrolled(String programId) =>
      enrollmentsByProgramId[programId]?.isActive ?? false;

  ProgramProgressSummary? progressFor(String programId) =>
      progressByProgramId[programId];
}

class ProgramListItem {
  final String id;
  final String title;
  final String subtitle;
  final String description;
  final String imageUrl;
  final String badgeText;
  final double price;
  final double gstPercent;
  final bool isPublished;
  final DateTime? createdAt;
  final Map<String, dynamic> raw;

  const ProgramListItem({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.description,
    required this.imageUrl,
    required this.badgeText,
    required this.price,
    required this.gstPercent,
    required this.isPublished,
    required this.createdAt,
    required this.raw,
  });

  String get displaySubtitle => subtitle.isNotEmpty ? subtitle : description;
}

class ProgramEnrollment {
  final String id;
  final String programId;
  final bool isPaid;
  final String status;
  final String paymentStatus;
  final Map<String, dynamic> raw;

  const ProgramEnrollment({
    required this.id,
    required this.programId,
    required this.isPaid,
    required this.status,
    required this.paymentStatus,
    required this.raw,
  });

  bool get isActive {
    final normalizedStatus = status.toLowerCase();
    final normalizedPayment = paymentStatus.toLowerCase();

    return isPaid ||
        normalizedPayment == 'paid' ||
        normalizedPayment == 'success' ||
        normalizedStatus == 'active' ||
        normalizedStatus == 'enrolled' ||
        normalizedStatus == 'completed' ||
        raw['enrolled_at'] != null ||
        raw['started_at'] != null;
  }
}

class ProgramProgressSummary {
  final String programId;
  final int total;
  final int completed;
  final int percentage;

  const ProgramProgressSummary({
    required this.programId,
    required this.total,
    required this.completed,
    required this.percentage,
  });
}

class ProgramService {
  static Future<ProgramsListData> listPrograms({
    required bool includeUserData,
  }) async {
    final response = await ApiService.get('api/programs/list');

    if (!response.success) {
      throw response.error ?? 'Failed to fetch programs';
    }

    final programs = _extractMapList(
      response.data,
      preferredKeys: const ['programs', 'items', 'results', 'data'],
    ).map(_programFromJson).toList();

    ProgramListItem? featured;
    if (programs.isNotEmpty) {
      featured = programs.firstWhere(
        (item) => item.badgeText.isNotEmpty,
        orElse: () => programs.first,
      );
    }

    final enrollmentsByProgramId = <String, ProgramEnrollment>{};
    final progressByProgramId = <String, ProgramProgressSummary>{};

    if (includeUserData) {
      final enrollmentsResponse = await ApiService.authGet(
        'api/programs/enrollments',
      );
      if (enrollmentsResponse.success) {
        final enrollments = _extractMapList(
          enrollmentsResponse.data,
          preferredKeys: const ['enrollments', 'items', 'results', 'data'],
        ).map(_enrollmentFromJson);

        for (final enrollment in enrollments) {
          if (enrollment.programId.isEmpty) {
            continue;
          }
          enrollmentsByProgramId[enrollment.programId] = enrollment;
        }
      }

      final enrolledProgramIds = enrollmentsByProgramId.values
          .where((enrollment) => enrollment.isActive)
          .map((enrollment) => enrollment.programId)
          .where((programId) => programId.isNotEmpty)
          .toSet()
          .toList();

      if (enrolledProgramIds.isNotEmpty) {
        final progressResponses = await Future.wait(
          enrolledProgramIds.map(
            (programId) =>
                ApiService.authGet('api/programs/progress-summary/$programId'),
          ),
        );

        for (var i = 0; i < enrolledProgramIds.length; i++) {
          final response = progressResponses[i];
          if (!response.success || response.data is! Map) {
            continue;
          }
          final programId = enrolledProgramIds[i];
          final data = Map<String, dynamic>.from(response.data as Map);
          progressByProgramId[programId] =
              _progressFromJson(programId: programId, json: data);
        }
      }
    }

    return ProgramsListData(
      featuredItem: featured,
      items: programs.where((item) => item.id != featured?.id).toList(),
      enrollmentsByProgramId: enrollmentsByProgramId,
      progressByProgramId: progressByProgramId,
    );
  }

  static Future<Map<String, dynamic>> getEnrollments() async {
    final response = await ApiService.authGet('api/programs/enrollments');
    if (response.success) {
      return {'enrollments': response.data};
    }
    return {'enrollments': []};
  }

  static ProgramListItem _programFromJson(Map<String, dynamic> json) {
    return ProgramListItem(
      id: _stringValue(json['id']),
      title: _stringValue(json['title']),
      subtitle: _stringValue(json['subtitle']),
      description: _stringValue(json['description']),
      imageUrl: _stringValue(json['image_url']),
      badgeText: _stringValue(json['badge_text']),
      price: _doubleValue(json['price']),
      gstPercent: _doubleValue(json['gst_percent']),
      isPublished: _boolValue(json['is_published']),
      createdAt: DateTime.tryParse(_stringValue(json['created_at'])),
      raw: json,
    );
  }

  static ProgramEnrollment _enrollmentFromJson(Map<String, dynamic> json) {
    return ProgramEnrollment(
      id: _stringValue(json['id']),
      programId: _stringValue(
        json['program_id'] ?? json['programId'] ?? json['id'],
      ),
      isPaid: _boolValue(json['is_paid']),
      status: _stringValue(json['status']),
      paymentStatus: _stringValue(json['payment_status']),
      raw: json,
    );
  }

  static ProgramProgressSummary _progressFromJson({
    required String programId,
    required Map<String, dynamic> json,
  }) {
    return ProgramProgressSummary(
      programId: programId,
      total: _intValue(json['total']),
      completed: _intValue(json['completed']),
      percentage: _intValue(json['percentage']),
    );
  }

  static List<Map<String, dynamic>> _extractMapList(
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

  static String _stringValue(dynamic value) => value?.toString().trim() ?? '';

  static bool _boolValue(dynamic value) {
    if (value is bool) {
      return value;
    }
    final normalized = _stringValue(value).toLowerCase();
    return normalized == 'true' || normalized == '1' || normalized == 'yes';
  }

  static int _intValue(dynamic value) {
    if (value is num) {
      return value.toInt();
    }
    return int.tryParse(_stringValue(value)) ?? 0;
  }

  static double _doubleValue(dynamic value) {
    if (value is num) {
      return value.toDouble();
    }
    return double.tryParse(_stringValue(value)) ?? 0;
  }
}
