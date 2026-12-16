class SnapshotItem {
  final String id;
  final String authorId;
  final String imageUrl;
  final String? caption;
  final String target;
  final String? targetId;
  final DateTime? createdAt;
  final String? authorName;
  final String? authorAvatar;

  const SnapshotItem({
    required this.id,
    required this.authorId,
    required this.imageUrl,
    this.caption,
    required this.target,
    this.targetId,
    this.createdAt,
    this.authorName,
    this.authorAvatar,
  });

  factory SnapshotItem.fromJson(Map<String, dynamic> json) {
    final author = _asMap(json['author']) ?? _asMap(json['user']);

    return SnapshotItem(
      id: _stringValue(json['id']),
      authorId: _stringValue(json['author_id'] ?? json['authorId']),
      imageUrl: _stringValue(
        json['image_url'] ??
            json['imageUrl'] ??
            json['file_url'] ??
            json['fileUrl'] ??
            json['url'],
      ),
      caption: _nullableString(
        json['caption'] ?? json['text'] ?? json['description'],
      ),
      target: _stringValue(
        json['target'] ?? json['visibility'],
        fallback: 'PERSONAL',
      ),
      targetId: _nullableString(json['target_id'] ?? json['targetId']),
      createdAt: DateTime.tryParse(
        json['created_at']?.toString() ?? json['createdAt']?.toString() ?? '',
      ),
      authorName: _nullableString(
        json['author_name'] ??
            json['authorName'] ??
            author?['name'] ??
            author?['full_name'],
      ),
      authorAvatar: _nullableString(
        json['author_avatar'] ?? json['authorAvatar'] ?? author?['avatar_url'],
      ),
    );
  }

  bool get isPersonal => target.toUpperCase() == 'PERSONAL';
  bool get isCommunity => target.toUpperCase() == 'COMMUNITY';
  bool get isTribe => target.toUpperCase() == 'TRIBE';
}

Map<String, dynamic>? _asMap(dynamic value) {
  return value is Map<String, dynamic> ? value : null;
}

String _stringValue(dynamic value, {String fallback = ''}) {
  final text = value?.toString().trim();
  if (text == null || text.isEmpty || text == 'null') {
    return fallback;
  }
  return text;
}

String? _nullableString(dynamic value) {
  final text = value?.toString().trim();
  if (text == null || text.isEmpty || text == 'null') {
    return null;
  }
  return text;
}
