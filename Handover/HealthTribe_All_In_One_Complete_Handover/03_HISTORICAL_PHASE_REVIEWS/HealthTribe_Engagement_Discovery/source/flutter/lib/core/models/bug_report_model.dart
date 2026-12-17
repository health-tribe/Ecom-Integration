enum BugReportStatus {
  open('OPEN'),
  inProgress('IN_PROGRESS'),
  fixed('FIXED'),
  notFixed('NOT_FIXED'),
  closed('CLOSED'),
  duplicate('DUPLICATE');

  final String apiValue;
  const BugReportStatus(this.apiValue);

  static BugReportStatus? fromValue(dynamic value) {
    final normalized = value?.toString().trim().toUpperCase();
    for (final item in values) {
      if (item.apiValue == normalized) return item;
    }
    return null;
  }
}

enum BugReportCategory {
  bug('BUG'),
  uiIssue('UI_ISSUE'),
  crash('CRASH'),
  performance('PERFORMANCE'),
  featureRequest('FEATURE_REQUEST'),
  other('OTHER');

  final String apiValue;
  const BugReportCategory(this.apiValue);

  static BugReportCategory fromValue(dynamic value) {
    final normalized = value?.toString().trim().toUpperCase();
    for (final item in values) {
      if (item.apiValue == normalized) return item;
    }
    return BugReportCategory.other;
  }
}

enum BugReportPriority {
  low('LOW'),
  medium('MEDIUM'),
  high('HIGH'),
  critical('CRITICAL');

  final String apiValue;
  const BugReportPriority(this.apiValue);

  static BugReportPriority? fromValue(dynamic value) {
    final normalized = value?.toString().trim().toUpperCase();
    for (final item in values) {
      if (item.apiValue == normalized) return item;
    }
    return null;
  }
}

class BugReport {
  final String id;
  final String title;
  final String description;
  final BugReportCategory category;
  final BugReportStatus? status;
  final BugReportPriority? priority;
  final List<String> screenshots;
  final String? adminNotes;
  final String? deviceInfo;
  final String? apiEndpoint;
  final String? errorMessage;
  final int? errorStatusCode;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const BugReport({
    required this.id,
    required this.title,
    required this.description,
    required this.category,
    this.status,
    this.priority,
    this.screenshots = const [],
    this.adminNotes,
    this.deviceInfo,
    this.apiEndpoint,
    this.errorMessage,
    this.errorStatusCode,
    this.createdAt,
    this.updatedAt,
  });

  factory BugReport.fromJson(Map<String, dynamic> json) {
    final report = _mapOrNull(json['report']);
    final source = report ?? json;

    return BugReport(
      id: _stringValue(source['id'] ?? source['uuid'] ?? source['report_id']),
      title: _stringValue(source['title'], fallback: 'Untitled report'),
      description: _stringValue(source['description']),
      category: BugReportCategory.fromValue(source['category']),
      status: BugReportStatus.fromValue(source['status']),
      priority: BugReportPriority.fromValue(source['priority']),
      screenshots: _stringList(
        source['screenshots'] ?? source['image_urls'] ?? source['imageUrls'],
      ),
      adminNotes: _nullableString(
        source['admin_notes'] ?? source['adminNotes'] ?? source['notes'],
      ),
      deviceInfo: _nullableString(
        source['device_info'] ?? source['deviceInfo'],
      ),
      apiEndpoint: _nullableString(
        source['api_endpoint'] ?? source['apiEndpoint'],
      ),
      errorMessage: _nullableString(
        source['error_message'] ?? source['errorMessage'],
      ),
      errorStatusCode: _intValue(
        source['error_status_code'] ?? source['errorStatusCode'],
      ),
      createdAt: _dateValue(source['created_at'] ?? source['createdAt']),
      updatedAt: _dateValue(source['updated_at'] ?? source['updatedAt']),
    );
  }

  bool get canEdit => status == null || status == BugReportStatus.open;
}

class BugReportSummary {
  final int total;
  final int open;
  final int inProgress;
  final int fixed;
  final int notFixed;
  final int closed;
  final int critical;

  const BugReportSummary({
    this.total = 0,
    this.open = 0,
    this.inProgress = 0,
    this.fixed = 0,
    this.notFixed = 0,
    this.closed = 0,
    this.critical = 0,
  });

  factory BugReportSummary.fromJson(Map<String, dynamic> json) {
    return BugReportSummary(
      total: _intValue(json['total']) ?? 0,
      open: _intValue(json['open']) ?? 0,
      inProgress: _intValue(json['in_progress'] ?? json['inProgress']) ?? 0,
      fixed: _intValue(json['fixed']) ?? 0,
      notFixed: _intValue(json['not_fixed'] ?? json['notFixed']) ?? 0,
      closed: _intValue(json['closed']) ?? 0,
      critical: _intValue(json['critical']) ?? 0,
    );
  }
}

Map<String, dynamic>? _mapOrNull(dynamic value) {
  return value is Map<String, dynamic> ? value : null;
}

String _stringValue(dynamic value, {String fallback = ''}) {
  final text = value?.toString().trim();
  if (text == null || text.isEmpty || text == 'null') return fallback;
  return text;
}

String? _nullableString(dynamic value) {
  final text = value?.toString().trim();
  if (text == null || text.isEmpty || text == 'null') return null;
  return text;
}

List<String> _stringList(dynamic value) {
  if (value is List) {
    return value
        .map((item) => item?.toString().trim())
        .whereType<String>()
        .where((item) => item.isNotEmpty)
        .toList();
  }
  return const [];
}

DateTime? _dateValue(dynamic value) {
  return DateTime.tryParse(value?.toString() ?? '');
}

int? _intValue(dynamic value) {
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '');
}
