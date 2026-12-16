class ErrorPageContent {
  final String id;
  final String? title;
  final String message;
  final String imageUrl;
  final String actionLabel;
  final bool isActive;

  const ErrorPageContent({
    required this.id,
    this.title,
    required this.message,
    required this.imageUrl,
    this.actionLabel = 'Retry',
    this.isActive = true,
  });

  factory ErrorPageContent.fromJson(Map<String, dynamic> json) {
    final source = json['data'] is Map<String, dynamic>
        ? json['data'] as Map<String, dynamic>
        : json;

    return ErrorPageContent(
      id: _stringValue(source['id']),
      title: _nullableString(source['title']),
      message: _stringValue(source['message']),
      imageUrl: _stringValue(source['image_url'] ?? source['imageUrl']),
      actionLabel: _stringValue(
        source['action_label'] ?? source['actionLabel'],
        fallback: 'Retry',
      ),
      isActive: source['is_active'] != false && source['isActive'] != false,
    );
  }

  bool get isUsable => message.trim().isNotEmpty && imageUrl.trim().isNotEmpty;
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
