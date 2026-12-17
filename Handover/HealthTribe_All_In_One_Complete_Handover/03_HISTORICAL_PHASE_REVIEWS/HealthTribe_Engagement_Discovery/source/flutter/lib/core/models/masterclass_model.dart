class MasterclassProgressSummary {
  final int total;
  final int completed;
  final int percentage;

  const MasterclassProgressSummary({
    required this.total,
    required this.completed,
    required this.percentage,
  });

  factory MasterclassProgressSummary.fromJson(Map<String, dynamic> json) {
    return MasterclassProgressSummary(
      total: _intValue(json['total']),
      completed: _intValue(json['completed']),
      percentage: _intValue(json['percentage']),
    );
  }
}

class MasterclassHubItem {
  final String id;
  final String title;
  final String description;
  final String thumbnailUrl;
  final int moduleCount;
  final bool isPublished;
  final bool hasAccess;
  final MasterclassProgressSummary? progress;

  const MasterclassHubItem({
    required this.id,
    required this.title,
    required this.description,
    required this.thumbnailUrl,
    required this.moduleCount,
    required this.isPublished,
    this.hasAccess = false,
    this.progress,
  });

  factory MasterclassHubItem.fromJson(Map<String, dynamic> json) {
    final modules = json['modules'];
    final fallbackModuleCount = modules is List ? modules.length : null;

    return MasterclassHubItem(
      id: _firstNonEmptyString([
        json['id'],
        json['masterclass_id'],
        json['masterclassId'],
        json['uuid'],
      ]),
      title: _firstNonEmptyString([json['title'], json['name'], json['label']]),
      description: _firstNonEmptyString([
        json['description'],
        json['subtitle'],
        json['summary'],
      ]),
      thumbnailUrl: _firstNonEmptyString([
        json['thumbnail_url'],
        json['thumbnailUrl'],
        json['image_url'],
        json['imageUrl'],
        json['hero_image_url'],
        json['heroImageUrl'],
      ]),
      moduleCount: _intValue(
        json['modules_count'] ?? json['module_count'] ?? fallbackModuleCount,
      ),
      isPublished: _boolValue(json['is_published'] ?? json['isPublished']),
    );
  }

  MasterclassHubItem copyWith({
    bool? hasAccess,
    MasterclassProgressSummary? progress,
  }) {
    return MasterclassHubItem(
      id: id,
      title: title,
      description: description,
      thumbnailUrl: thumbnailUrl,
      moduleCount: moduleCount,
      isPublished: isPublished,
      hasAccess: hasAccess ?? this.hasAccess,
      progress: progress ?? this.progress,
    );
  }
}

String _firstNonEmptyString(List<dynamic> values) {
  for (final value in values) {
    if (value == null) continue;
    final normalized = value.toString().trim();
    if (normalized.isNotEmpty) {
      return normalized;
    }
  }
  return '';
}

int _intValue(dynamic value) {
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

bool _boolValue(dynamic value) {
  if (value is bool) return value;
  final normalized = value?.toString().trim().toLowerCase();
  return normalized == 'true' || normalized == '1' || normalized == 'yes';
}
