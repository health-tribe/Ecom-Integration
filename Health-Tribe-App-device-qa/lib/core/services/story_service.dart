import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:health_tribe_app/core/config/env.dart';
import 'package:health_tribe_app/core/constants/api_endpoints.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/story_content_validator.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

class UploadCancelledException implements Exception {
  final String message;
  UploadCancelledException([this.message = 'Upload cancelled by user']);
  @override
  String toString() => message;
}

class StoryService {
  static MediaType _resolveMediaType(String path) {
    final ext = path.split('.').last.toLowerCase();
    switch (ext) {
      case 'mp4':
        return MediaType('video', 'mp4');
      case 'mov':
        return MediaType('video', 'quicktime');
      case 'webm':
        return MediaType('video', 'webm');
      case 'avi':
        return MediaType('video', 'x-msvideo');
      case 'm4v':
        return MediaType('video', 'x-m4v');
      case 'mkv':
        return MediaType('video', 'x-matroska');
      case '3gp':
        return MediaType('video', '3gpp');
      case 'png':
        return MediaType('image', 'png');
      case 'webp':
        return MediaType('image', 'webp');
      case 'gif':
        return MediaType('image', 'gif');
      case 'heic':
        return MediaType('image', 'heic');
      case 'heif':
        return MediaType('image', 'heif');
      case 'jpg':
      case 'jpeg':
      default:
        return MediaType('image', 'jpeg');
    }
  }

  static Future<String> uploadImage(File image) => uploadMedia(image);

  static Future<String> uploadMedia(File file) => uploadMediaWithProgress(file);

  static Future<String> uploadMediaWithProgress(
    File file, {
    void Function(int sentBytes, int totalBytes)? onProgress,
    bool Function()? isCancelled,
    Duration sendTimeout = const Duration(seconds: 45),
    Duration responseTimeout = const Duration(seconds: 25),
    http.Client? client,
    Map<String, String>? headers,
  }) async {
    if (isCancelled?.call() == true) {
      throw UploadCancelledException('Upload cancelled before starting');
    }

    if (!await file.exists()) {
      throw 'Media file does not exist at ${file.path}';
    }

    final fileLength = await file.length();
    if (fileLength == 0) {
      throw 'Media file is empty (0 bytes)';
    }

    final resolvedHeaders = headers ?? await _multipartHeaders();
    final initialUri = _buildUri('api/stories/upload');
    Env.requireApiOrigin(initialUri);

    final mediaType = _resolveMediaType(file.path);
    final httpClient = client ?? http.Client();
    final ownsClient = client == null;

    try {
      var uri = initialUri;
      http.Response? response;
      for (var redirectAttempt = 0; redirectAttempt < 3; redirectAttempt++) {
        if (isCancelled?.call() == true) {
          throw UploadCancelledException('Upload cancelled by user');
        }

        final request = http.MultipartRequest('POST', uri)
          ..followRedirects = false
          ..headers.addAll(resolvedHeaders);

        var bytesSent = 0;
        final fileStream = file.openRead().transform<List<int>>(
          StreamTransformer.fromHandlers(
            handleData: (data, sink) {
              if (isCancelled?.call() == true) {
                sink.addError(
                  UploadCancelledException('Upload cancelled by user'),
                );
                return;
              }
              bytesSent += data.length;
              onProgress?.call(bytesSent, fileLength);
              sink.add(data);
            },
          ),
        );

        final multipartFile = http.MultipartFile(
          'file',
          fileStream,
          fileLength,
          filename: file.path.split(Platform.pathSeparator).last,
          contentType: mediaType,
        );
        request.files.add(multipartFile);

        final streamed = await httpClient
            .send(request)
            .timeout(
              sendTimeout,
              onTimeout: () => throw TimeoutException(
                'Media upload timed out after ${sendTimeout.inSeconds}s.',
                sendTimeout,
              ),
            );
        final res = await http.Response.fromStream(streamed).timeout(
          responseTimeout,
          onTimeout: () => throw TimeoutException(
            'Server response timed out after ${responseTimeout.inSeconds}s.',
            responseTimeout,
          ),
        );

        if ((res.statusCode == 307 || res.statusCode == 308) &&
            res.headers['location'] != null) {
          final nextUri = uri.resolve(res.headers['location']!);
          Env.requireApiOrigin(nextUri);
          uri = nextUri;
          continue;
        }
        response = res;
        break;
      }

      if (response == null) {
        throw 'Too many redirects while uploading media.';
      }

      final decoded = _decode(response.body);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw _extractError(decoded, response.body, response.statusCode);
      }

      if (decoded is Map<String, dynamic>) {
        final url =
            (decoded['url'] ?? decoded['image_url'] ?? decoded['media_url'])
                ?.toString() ??
            '';
        if (url.isNotEmpty) return url;
      }

      throw 'Media upload did not return a URL';
    } finally {
      if (ownsClient) {
        httpClient.close();
      }
    }
  }

  static Future<StoryPost> createStory({
    required String caption,
    required List<String> imageUrls,
    required String audience,
    String? location,
    String? idempotencyKey,
    String? challengeId,
    String? challengeTitle,
  }) async {
    final sanitizedAudience = StoryContentValidator.sanitizeAudience(audience);
    if (!StoryContentValidator.isValidAudience(audience)) {
      throw 'Invalid audience "$audience". Allowed audiences are "friends" or "discover".';
    }

    final validChallengeId =
        challengeId != null &&
            RegExp(
              r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
              caseSensitive: false,
            ).hasMatch(challengeId.trim())
        ? challengeId.trim()
        : null;

    final body = <String, dynamic>{
      'caption': caption,
      'image_urls': imageUrls,
      'audience': sanitizedAudience,
      if (location != null && location.trim().isNotEmpty)
        'location': location.trim(),
      if (validChallengeId != null) 'challenge_id': validChallengeId,
      if (challengeTitle != null && challengeTitle.trim().isNotEmpty)
        'challenge_title': challengeTitle.trim(),
      if (idempotencyKey != null && idempotencyKey.trim().isNotEmpty) ...{
        'idempotency_key': idempotencyKey.trim(),
        'client_id': idempotencyKey.trim(),
      },
    };

    final res = await ApiService.authPost('api/stories/', body: body);
    if (!res.success) throw res.error ?? 'Failed to create story';
    final map = _extractMap(res.data);
    if (map == null) throw 'Invalid story response';
    final parsed = StoryPost.fromJson(map);
    return parsed.copyWith(
      challengeId: parsed.challengeId ?? challengeId,
      challengeTitle: parsed.challengeTitle ?? challengeTitle,
    );
  }

  /// Recovers from ambiguous network timeouts during story creation: checks recent stories
  /// to verify whether a story matching [imageUrls], [caption], or [idempotencyKey]
  /// was actually received and committed by the backend.
  static Future<StoryPost?> findExistingStory({
    String? idempotencyKey,
    required List<String> imageUrls,
    String? caption,
  }) async {
    if (imageUrls.isEmpty &&
        (idempotencyKey == null || idempotencyKey.isEmpty)) {
      return null;
    }

    try {
      final results = await Future.wait([
        getFriendsStories(page: 1, limit: 15).catchError((_) => <StoryPost>[]),
        getDiscoverStories(page: 1, limit: 15).catchError((_) => <StoryPost>[]),
      ]);

      final allRecent = <StoryPost>{...results[0], ...results[1]}.toList();
      final targetUrls = imageUrls.toSet();

      for (final post in allRecent) {
        final postUrls = post.imageUrls.toSet();
        if (targetUrls.isNotEmpty && postUrls.containsAll(targetUrls)) {
          return post;
        }

        if (caption != null &&
            caption.trim().isNotEmpty &&
            post.caption.trim() == caption.trim() &&
            DateTime.now().difference(post.createdAt).inMinutes < 5) {
          return post;
        }
      }
    } catch (e) {
      debugPrint('StoryService.findExistingStory recovery check failed: $e');
    }
    return null;
  }

  /// Attempts to clean up orphaned media files from the backend storage when
  /// a post upload succeeds but story publishing is permanently cancelled or failed.
  /// Fails silently if the backend does not implement media cleanup.
  static Future<bool> deleteUploadedMedia(String mediaUrl) async {
    final cleanUrl = mediaUrl.trim();
    if (cleanUrl.isEmpty) return false;

    try {
      final res = await ApiService.authDelete(
        'api/stories/upload',
        body: {'url': cleanUrl, 'media_url': cleanUrl},
      );
      return res.success;
    } catch (e) {
      debugPrint(
        'StoryService.deleteUploadedMedia warning (safe to ignore): $e',
      );
      return false;
    }
  }

  static Future<StoryPost?> getStoryById(String storyId) async {
    final cleanId = storyId.trim();
    if (cleanId.isEmpty) return null;
    final res = await ApiService.authGet('api/stories/$cleanId');
    if (!res.success || res.data == null) return null;
    final map = _extractMap(res.data);
    if (map == null) return null;
    return StoryPost.fromJson(map);
  }

  static Future<List<StoryPost>> getUserStories(String userId) async {
    final response = await ApiService.authGet(
      'api/stories/user/${Uri.encodeComponent(userId)}',
      baseUrl: ApiConstants.tribeBaseUrl,
    );
    if (!response.success)
      throw response.error ?? 'Failed to fetch user stories';
    return _extractList(response.data).map(StoryPost.fromJson).toList();
  }

  static Future<List<StoryPost>> getFriendsStories({
    int page = 1,
    int limit = 30,
  }) {
    return _getStoryList('api/stories/friends', page: page, limit: limit);
  }

  static Future<List<StoryPost>> getDiscoverStories({
    int page = 1,
    int limit = 30,
  }) {
    return _getStoryList('api/stories/discover', page: page, limit: limit);
  }

  static Future<List<StoryPost>> getChallengesStories({
    int page = 1,
    int limit = 30,
  }) {
    return _getStoryList('api/stories/challenges', page: page, limit: limit);
  }

  static Future<StoryReactionUpdate> toggleLike(String storyId) async {
    final res = await ApiService.authPost('api/stories/$storyId/like');
    if (!res.success) throw res.error ?? 'Failed to update like';
    final map = _extractMap(res.data) ?? const <String, dynamic>{};
    return StoryReactionUpdate(
      isActive: map['isLiked'] == true || map['is_liked'] == true,
      count: _asInt(map['likesCount'] ?? map['likes_count']),
    );
  }

  static Future<StoryReactionUpdate> toggleFire(String storyId) async {
    final res = await ApiService.authPost('api/stories/$storyId/fire');
    if (!res.success) throw res.error ?? 'Failed to update fire';
    final map = _extractMap(res.data) ?? const <String, dynamic>{};
    return StoryReactionUpdate(
      isActive: map['isFired'] == true || map['is_fired'] == true,
      count: _asInt(map['fireCount'] ?? map['fire_count']),
    );
  }

  static Future<StoryReactionUpdate> setCommentLike(
    String storyId,
    String commentId,
    bool liked,
  ) async {
    final response = await ApiService.authPut(
      'api/stories/${Uri.encodeComponent(storyId)}/comments/${Uri.encodeComponent(commentId)}/like',
      body: {'liked': liked},
    );
    final data = _extractMap(response.data);
    if (!response.success ||
        data == null ||
        data['isLiked'] is! bool ||
        data['likesCount'] is! num) {
      throw StateError('Could not update comment like');
    }
    return StoryReactionUpdate(
      isActive: data['isLiked'] as bool,
      count: _asInt(data['likesCount']),
    );
  }

  static Future<StoryComment> addComment(String storyId, String text) async {
    final res = await ApiService.authPost(
      'api/stories/$storyId/comments',
      body: {'text': text},
    );
    if (!res.success) throw res.error ?? 'Failed to add comment';
    final map = _extractMap(res.data);
    if (map == null) throw 'Invalid comment response';
    return StoryComment.fromJson(map);
  }

  static Future<void> deleteStory(String storyId) async {
    final cleanId = storyId.trim();
    if (cleanId.isEmpty) return;

    final res = await ApiService.authDelete('api/stories/$cleanId');

    if (!res.success) {
      throw res.error ?? 'Failed to delete story';
    }
  }

  static Future<void> updateStory(
    String storyId, {
    required String caption,
  }) async {
    final cleanId = storyId.trim();
    if (cleanId.isEmpty) {
      throw 'Cannot update story: missing or invalid story ID.';
    }

    final normalizedCaption = StoryContentValidator.normalizeCaption(caption);
    final words = StoryContentValidator.countWords(normalizedCaption);
    if (words > StoryContentValidator.maxWordLimit) {
      throw 'Caption exceeds ${StoryContentValidator.maxWordLimit} words (currently $words words).';
    }

    final res = await ApiService.authPatch(
      'api/stories/$cleanId',
      body: {'caption': normalizedCaption},
    );
    if (!res.success) {
      final fallbackRes = await ApiService.authPut(
        'api/stories/$cleanId',
        body: {'caption': normalizedCaption},
      );
      if (!fallbackRes.success) {
        throw fallbackRes.error ?? 'Failed to update story';
      }
    }
  }

  static Future<bool> toggleComments(String storyId) async {
    final res = await ApiService.authPost(
      'api/stories/$storyId/toggle-comments',
    );
    if (!res.success) throw res.error ?? 'Failed to update comments setting';
    final map = _extractMap(res.data) ?? const <String, dynamic>{};
    return map['commentsDisabled'] == true || map['comments_disabled'] == true;
  }

  static Future<bool> toggleHideLikes(String storyId) async {
    final res = await ApiService.authPost('api/stories/$storyId/toggle-likes');
    if (!res.success) throw res.error ?? 'Failed to update likes setting';
    final map = _extractMap(res.data) ?? const <String, dynamic>{};
    return map['isLikesHidden'] == true || map['hide_likes'] == true;
  }

  static final Map<String, Future<List<StoryPost>>> _inFlightStoryLists = {};

  static Future<List<StoryPost>> _getStoryList(
    String path, {
    required int page,
    required int limit,
  }) {
    final key = '$path?page=$page&limit=$limit';
    final existing = _inFlightStoryLists[key];
    if (existing != null) {
      return existing;
    }

    final future = _fetchStoryList(
      path,
      page: page,
      limit: limit,
    ).whenComplete(() => _inFlightStoryLists.remove(key));
    _inFlightStoryLists[key] = future;
    return future;
  }

  static Future<List<StoryPost>> _fetchStoryList(
    String path, {
    required int page,
    required int limit,
  }) async {
    final res = await ApiService.authGet(
      path,
      params: {'page': page.toString(), 'limit': limit.toString()},
    );
    if (!res.success) throw res.error ?? 'Failed to fetch stories';
    return _extractList(res.data).map(StoryPost.fromJson).toList();
  }

  static Future<Map<String, String>> _multipartHeaders() async {
    final headers = <String, String>{};
    if (ApiService.defaultApiKey.isNotEmpty) {
      headers['apikey'] = ApiService.defaultApiKey;
    }

    final token = await ApiService.accessToken;
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }

    final uid = await ApiService.userId;
    if (uid != null && uid.isNotEmpty) {
      headers['x-user-id'] = uid;
    }

    return headers;
  }

  static Uri _buildUri(String path) {
    final base = ApiService.defaultBaseUrl.replaceAll(RegExp(r'/$'), '');
    final normalizedPath = path.replaceFirst(RegExp(r'^/'), '');
    return Uri.parse('$base/$normalizedPath');
  }

  static dynamic _decode(String body) {
    if (body.trim().isEmpty) return null;
    try {
      return jsonDecode(body);
    } catch (_) {
      return body;
    }
  }

  static String _extractError(dynamic decoded, String raw, int statusCode) {
    if (decoded is Map<String, dynamic>) {
      final detail = decoded['detail'];
      if (detail is String && detail.isNotEmpty) return detail;
      final error = decoded['error'];
      if (error is String && error.isNotEmpty) return error;
      final message = decoded['message'];
      if (message is String && message.isNotEmpty) return message;
    }
    if (raw.trim().isNotEmpty) return raw;
    return 'Request failed ($statusCode)';
  }

  static Map<String, dynamic>? _extractMap(dynamic data) {
    if (data is Map<String, dynamic>) {
      final nested = data['data'] ?? data['story'] ?? data['comment'];
      if (nested is Map<String, dynamic>) return nested;
      return data;
    }
    return null;
  }

  static List<Map<String, dynamic>> _extractList(dynamic data) {
    final raw = switch (data) {
      {'data': final List<dynamic> items} => items,
      {'stories': final List<dynamic> items} => items,
      {'items': final List<dynamic> items} => items,
      _ when data is List<dynamic> => data,
      _ => const <dynamic>[],
    };

    return raw
        .map((item) => item is Map<String, dynamic> ? item : null)
        .whereType<Map<String, dynamic>>()
        .toList();
  }

  static int _asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }
}

class StoryReactionUpdate {
  final bool isActive;
  final int count;

  StoryReactionUpdate({required this.isActive, required this.count});
}
