import 'dart:convert';
import 'package:health_tribe_app/core/services/story_content_validator.dart';

/// Represents an offline story draft stored locally (Hive / SQLite).
/// Supports error recovery, upload resumption, and schema version migrations.
class StoryDraft {
  final String id;
  final List<String> originalMediaPaths;
  final String? renderedMediaPath;
  final Map<int, String> renderedMediaByIndex;
  final String? overlaysJson;
  final String caption;
  final List<String> hashtags;
  final String audience; // 'discover' | 'friends'
  final String? location;
  final String status; // 'draft' | 'uploading' | 'failed_upload' | 'published'
  final double uploadProgress;
  final String? uploadError;
  final int renderVersion; // Default: 1 (for future migrations)
  final List<String> uploadedMediaUrls;
  final String? idempotencyKey;
  final String mediaType;
  final String? challengeTitle;
  final String? challengeId;
  final bool? mapToChallenges;
  final bool? mapToFeed;
  final bool? mapToFriends;
  final DateTime createdAt;
  final DateTime updatedAt;

  StoryDraft({
    required this.id,
    required this.originalMediaPaths,
    this.renderedMediaPath,
    this.renderedMediaByIndex = const {},
    this.overlaysJson,
    required this.caption,
    this.hashtags = const [],
    required this.audience,
    this.location,
    this.status = 'draft',
    this.uploadProgress = 0.0,
    this.uploadError,
    this.renderVersion = 1,
    this.uploadedMediaUrls = const [],
    this.idempotencyKey,
    this.mediaType = 'image',
    this.challengeTitle,
    this.challengeId,
    this.mapToChallenges,
    this.mapToFeed,
    this.mapToFriends,
    required this.createdAt,
    required this.updatedAt,
  });

  bool matchesMedia(List<String> paths, Map<int, String> renders, String? legacyRender) {
    if (renderedMediaPath != legacyRender ||
        originalMediaPaths.length != paths.length ||
        renderedMediaByIndex.length != renders.length) return false;
    for (var index = 0; index < paths.length; index++) {
      if (originalMediaPaths[index] != paths[index]) return false;
    }
    return renders.entries.every(
      (entry) => renderedMediaByIndex[entry.key] == entry.value,
    );
  }

  bool get isVideo => mediaType == 'video';
  bool get isUploading => status == 'uploading';
  bool get isFailed => status == 'failed_upload';
  bool get isPublished => status == 'published';

  StoryDraft copyWith({
    String? id,
    List<String>? originalMediaPaths,
    String? renderedMediaPath,
    Map<int, String>? renderedMediaByIndex,
    String? overlaysJson,
    String? caption,
    List<String>? hashtags,
    String? audience,
    String? location,
    String? status,
    double? uploadProgress,
    String? uploadError,
    int? renderVersion,
    List<String>? uploadedMediaUrls,
    String? idempotencyKey,
    String? mediaType,
    String? challengeTitle,
    String? challengeId,
    bool? mapToChallenges,
    bool? mapToFeed,
    bool? mapToFriends,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return StoryDraft(
      id: id ?? this.id,
      originalMediaPaths: originalMediaPaths ?? this.originalMediaPaths,
      renderedMediaPath: renderedMediaPath ?? this.renderedMediaPath,
      renderedMediaByIndex: renderedMediaByIndex ?? this.renderedMediaByIndex,
      overlaysJson: overlaysJson ?? this.overlaysJson,
      caption: caption ?? this.caption,
      hashtags: hashtags ?? this.hashtags,
      audience: audience ?? this.audience,
      location: location ?? this.location,
      status: status ?? this.status,
      uploadProgress: uploadProgress ?? this.uploadProgress,
      uploadError: uploadError ?? this.uploadError,
      renderVersion: renderVersion ?? this.renderVersion,
      uploadedMediaUrls: uploadedMediaUrls ?? this.uploadedMediaUrls,
      idempotencyKey: idempotencyKey ?? this.idempotencyKey,
      mediaType: mediaType ?? this.mediaType,
      challengeTitle: challengeTitle ?? this.challengeTitle,
      challengeId: challengeId ?? this.challengeId,
      mapToChallenges: mapToChallenges ?? this.mapToChallenges,
      mapToFeed: mapToFeed ?? this.mapToFeed,
      mapToFriends: mapToFriends ?? this.mapToFriends,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'originalMediaPaths': originalMediaPaths,
      'renderedMediaPath': renderedMediaPath,
      'renderedMediaByIndex': renderedMediaByIndex.map((index, path) => MapEntry('$index', path)),
      'overlaysJson': overlaysJson,
      'caption': caption,
      'hashtags': hashtags,
      'audience': audience,
      'location': location,
      'status': status,
      'uploadProgress': uploadProgress,
      'uploadError': uploadError,
      'renderVersion': renderVersion,
      'uploadedMediaUrls': uploadedMediaUrls,
      'idempotencyKey': idempotencyKey,
      'mediaType': mediaType,
      'challengeTitle': challengeTitle,
      'challengeId': challengeId,
      'mapToChallenges': mapToChallenges,
      'mapToFeed': mapToFeed,
      'mapToFriends': mapToFriends,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
    };
  }

  factory StoryDraft.fromMap(Map<dynamic, dynamic> map) {
    List<String> parsedOriginalPaths = [];
    if (map['originalMediaPaths'] is List) {
      parsedOriginalPaths = (map['originalMediaPaths'] as List)
          .map((e) => e.toString())
          .toList();
    }

    List<String> parsedHashtags = [];
    if (map['hashtags'] is List) {
      parsedHashtags =
          (map['hashtags'] as List).map((e) => e.toString()).toList();
    }

    List<String> parsedUploadedUrls = [];
    if (map['uploadedMediaUrls'] is List) {
      parsedUploadedUrls = (map['uploadedMediaUrls'] as List)
          .map((e) => e.toString())
          .toList();
    }

    final inferredMediaType = map['mediaType']?.toString() ??
        (parsedOriginalPaths.any((p) {
          final l = p.toLowerCase();
          return l.endsWith('.mp4') ||
              l.endsWith('.mov') ||
              l.endsWith('.avi') ||
              l.endsWith('.webm') ||
              l.endsWith('.mkv');
        })
            ? 'video'
            : 'image');

    return StoryDraft(
      id: map['id']?.toString() ?? '',
      originalMediaPaths: parsedOriginalPaths,
      renderedMediaPath: map['renderedMediaPath']?.toString(),
      renderedMediaByIndex: {
        if (map['renderedMediaByIndex'] case Map renders)
          for (final entry in renders.entries)
            if (int.tryParse(entry.key.toString()) case final int index)
              if (entry.value case final String path) index: path,
      },
      overlaysJson: map['overlaysJson']?.toString(),
      caption: map['caption']?.toString() ?? '',
      hashtags: parsedHashtags,
      audience: StoryContentValidator.sanitizeAudience(map['audience']?.toString()),
      location: map['location']?.toString(),
      status: map['status']?.toString() ?? 'draft',
      uploadProgress: (map['uploadProgress'] is num)
          ? (map['uploadProgress'] as num).toDouble()
          : 0.0,
      uploadError: map['uploadError']?.toString(),
      renderVersion: (map['renderVersion'] is num)
          ? (map['renderVersion'] as num).toInt()
          : 1,
      uploadedMediaUrls: parsedUploadedUrls,
      idempotencyKey: map['idempotencyKey']?.toString() ??
          map['idempotency_key']?.toString(),
      mediaType: inferredMediaType,
      challengeTitle: map['challengeTitle']?.toString() ?? map['challenge_title']?.toString(),
      challengeId: map['challengeId']?.toString() ?? map['challenge_id']?.toString(),
      mapToChallenges: map['mapToChallenges'] is bool ? map['mapToChallenges'] as bool : null,
      mapToFeed: map['mapToFeed'] is bool ? map['mapToFeed'] as bool : null,
      mapToFriends: map['mapToFriends'] is bool ? map['mapToFriends'] as bool : null,
      createdAt: DateTime.tryParse(map['createdAt']?.toString() ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse(map['updatedAt']?.toString() ?? '') ??
          DateTime.now(),
    );
  }

  String toJson() => json.encode(toMap());

  factory StoryDraft.fromJson(String source) =>
      StoryDraft.fromMap(json.decode(source));
}
