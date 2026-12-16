import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:health_tribe_app/core/constants/api_endpoints.dart';
import 'package:health_tribe_app/core/models/board_model.dart';
import 'package:health_tribe_app/core/services/api_service.dart';

class BoardService {
  static const _myBoardCacheKeyPrefix = 'my_board_cache_v1';
  static const _preferredBoardPathKey = 'preferred_board_path_v1';
  static const List<String> _basePaths = [
    'api/v1/board',
    'api/board',
    'board',
  ];

  static Future<BoardData> getMyBoard() async {
    final res = await _withBoardPathFallback(
      (boardPath) => ApiService.authGet('$boardPath/me'),
    );
    if (!res.success) {
      throw res.error ?? 'Failed to load board';
    }

    final map = _extractMap(res.data);
    if (map == null || map.isEmpty) {
      throw 'Board response is invalid';
    }
    final board = BoardData.fromJson(map);
    await cacheMyBoard(board);
    return board;
  }

  static Future<BoardData?> getCachedMyBoard() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(await _myBoardCacheKey());
    if (raw == null || raw.isEmpty) return null;

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return BoardData.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      await clearMyBoardCache();
      return null;
    }
  }

  static Future<void> cacheMyBoard(BoardData board) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      await _myBoardCacheKey(),
      jsonEncode(_serializeBoardData(board)),
    );
  }

  static Future<void> clearMyBoardCache() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(await _myBoardCacheKey());
  }

  static Future<String> _myBoardCacheKey() async {
    final userId = (await ApiService.userId)?.trim();
    final suffix = userId == null || userId.isEmpty ? 'unknown' : userId;
    return '$_myBoardCacheKeyPrefix:$suffix';
  }

  static Future<List<String>> _orderedBasePaths() async {
    final prefs = await SharedPreferences.getInstance();
    final preferred = prefs.getString(_preferredBoardPathKey)?.trim();
    if (preferred == null ||
        preferred.isEmpty ||
        !_basePaths.contains(preferred)) {
      return _basePaths;
    }

    return [
      preferred,
      ..._basePaths.where((path) => path != preferred),
    ];
  }

  static Future<void> _rememberBoardPath(String boardPath) async {
    if (!_basePaths.contains(boardPath)) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_preferredBoardPathKey, boardPath);
  }

  static Map<String, dynamic> _serializeBoardData(BoardData board) {
    return {
      'profile': {
        'user_id': board.profile.userId,
        'profile_name': board.profile.name,
        'user_year': board.profile.year,
        'progress_tracker': board.profile.progress,
        'achievement_badge': board.profile.achievementBadge,
        'avatar_url': board.profile.avatarUrl,
      },
      'config': {
        'user_id': board.config.userId,
        'theme': board.config.theme,
        'header_bg_image_url': board.config.headerBgImageUrl,
        'background_image_url': board.config.backgroundImageUrl,
        'card_shape': board.config.cardShape,
        'profile_shape': board.config.profileShape,
        'name_font': board.config.nameFont,
        'floating_effect': board.config.floatingEffect,
        'name_effect': board.config.nameEffect,
        'effect_color': board.config.effectColor,
        'interactive_fx': board.config.interactiveFx,
        'active_badge': board.config.activeBadge,
      },
      'posts': board.posts
          .map(
            (post) => <String, dynamic>{
              'id': post.id,
              'user_id': post.userId,
              'image_url': post.imageUrl,
              'title': post.title,
              'caption': post.caption,
              'display_order': post.order,
              'likes_count': post.likesCount,
              'comments_count': post.commentsCount,
              'created_at': post.createdAt?.toIso8601String(),
              'updated_at': post.updatedAt?.toIso8601String(),
            },
          )
          .toList(),
    };
  }

  static Future<BoardData> getBoardView(String targetUserId) async {
    final trimmedId = targetUserId.trim();
    if (trimmedId.isEmpty) {
      throw 'Target user ID is invalid';
    }

    final res = await _withBoardPathFallback(
      (boardPath) => ApiService.authGet('$boardPath/$trimmedId/view'),
    );
    if (!res.success) {
      throw res.error ?? 'Failed to load board view';
    }

    final map = _extractMap(res.data);
    if (map == null || map.isEmpty) {
      throw 'Board view response is invalid';
    }
    return BoardData.fromJson(map);
  }

  static Future<BoardProfile> updateProfile({
    required String name,
    required int year,
    required int progress,
    required String achievementBadge,
  }) async {
    final clampedProgress = progress.clamp(0, 100);
    final res = await _withBoardJsonVariantFallback(
      method: 'PUT',
      subPath: 'profile',
      bodies: [
        <String, dynamic>{
          'profile_name': name.trim(),
          'user_year': year.toString(),
          'progress_tracker': '$clampedProgress%',
          'achievement_badge': achievementBadge,
        },
        <String, dynamic>{
          'profile_name': name.trim(),
          'user_year': year,
          'progress_tracker': clampedProgress,
          'achievement_badge': achievementBadge,
        },
      ],
    );
    if (!res.success) {
      throw res.error ?? 'Failed to update board profile';
    }

    final map = _extractMap(res.data);
    return BoardProfile.fromJson(map);
  }

  static Future<BoardConfig> updateConfig({
    String? theme,
    String? headerBgImageUrl,
    String? cardShape,
    String? profileShape,
    String? nameFont,
    String? nameEffect,
    String? floatingEffect,
    String? effectColor,
    String? interactiveFx,
    String? activeBadge,
  }) async {
    final body = <String, dynamic>{
      if (theme != null && theme.trim().isNotEmpty) 'theme': theme.trim(),
      if (headerBgImageUrl != null && headerBgImageUrl.trim().isNotEmpty)
        'header_bg_image_url': headerBgImageUrl.trim(),
      if (cardShape != null && cardShape.trim().isNotEmpty)
        'card_shape': cardShape.trim(),
      if (profileShape != null && profileShape.trim().isNotEmpty)
        'profile_shape': profileShape.trim(),
      if (nameFont != null && nameFont.trim().isNotEmpty)
        'name_font': nameFont.trim(),
      if (nameEffect != null && nameEffect.trim().isNotEmpty)
        'name_effect': nameEffect.trim(),
      if (floatingEffect != null && floatingEffect.trim().isNotEmpty)
        'floating_effect': floatingEffect.trim(),
      if (effectColor != null && effectColor.trim().isNotEmpty)
        'effect_color': effectColor.trim(),
      if (interactiveFx != null && interactiveFx.trim().isNotEmpty)
        'interactive_fx': interactiveFx.trim(),
      if (activeBadge != null && activeBadge.trim().isNotEmpty)
        'active_badge': activeBadge.trim(),
    };

    final res = await _withBoardPathFallback(
      (boardPath) => ApiService.authPut('$boardPath/config', body: body),
    );
    if (!res.success) {
      throw res.error ?? 'Failed to update board config';
    }

    final map = _extractMap(res.data);
    return BoardConfig.fromJson(map);
  }

  static Future<String> uploadBackground(File file) async {
    try {
      final response = await _multipart(
        subPath: 'config/background',
        fields: const {},
        file: file,
      );
      final url = response['url']?.toString() ??
          response['header_bg_image_url']?.toString() ??
          response['background_image_url']?.toString() ??
          response['public_url']?.toString() ??
          '';

      if (url.isEmpty) {
        throw 'Background upload did not return an image URL';
      }
      return url;
    } catch (error) {
      if (!_shouldFallbackToSignedUpload(error)) rethrow;

      final uploadedUrl = await _uploadFileThroughSignedUrl(file);
      await updateConfig(headerBgImageUrl: uploadedUrl);
      return uploadedUrl;
    }
  }

  static Future<List<BoardPost>> listPosts() async {
    final res = await _withBoardPathFallback(
      (boardPath) => ApiService.authGet('$boardPath/posts'),
    );
    if (!res.success) {
      throw res.error ?? 'Failed to fetch board posts';
    }

    return _extractList(res.data)
        .map(BoardPost.fromJson)
        .toList()
      ..sort((a, b) {
        final orderCompare = a.order.compareTo(b.order);
        if (orderCompare != 0) return orderCompare;
        final aTime = a.createdAt;
        final bTime = b.createdAt;
        if (aTime == null && bTime == null) return 0;
        if (aTime == null) return 1;
        if (bTime == null) return -1;
        return bTime.compareTo(aTime);
      });
  }

  static Future<BoardPost> createPost({
    required String imageUrl,
    String title = '',
    String caption = '',
  }) async {
    final cleanedImageUrl = imageUrl.trim();
    if (cleanedImageUrl.isEmpty) {
      throw 'Image URL is required';
    }

    final body = <String, dynamic>{
      'image_url': cleanedImageUrl,
      'title': title.trim(),
      'caption': caption.trim(),
    };

    final res = await _withBoardPathFallback(
      (boardPath) => ApiService.authPost('$boardPath/posts', body: body),
    );
    if (!res.success) {
      throw res.error ?? 'Failed to create board post';
    }

    return BoardPost.fromJson(_extractMap(res.data) ?? const <String, dynamic>{});
  }

  static Future<BoardPost> uploadPost({
    required File file,
    String title = '',
    String caption = '',
  }) async {
    try {
      final response = await _multipart(
        subPath: 'posts/upload',
        fields: {
          'title': title.trim(),
          'caption': caption.trim(),
        },
        file: file,
      );
      return BoardPost.fromJson(response);
    } catch (error) {
      if (!_shouldFallbackToSignedUpload(error)) rethrow;

      final uploadedUrl = await _uploadFileThroughSignedUrl(file);
      return createPost(
        imageUrl: uploadedUrl,
        title: title,
        caption: caption,
      );
    }
  }

  static Future<BoardPost> updatePost(
    String postId, {
    String? title,
    String? caption,
    int? displayOrder,
  }) async {
    final trimmedId = postId.trim();
    if (trimmedId.isEmpty) {
      throw 'Post ID is invalid';
    }

    final baseBody = <String, dynamic>{
      if (title != null) 'title': title.trim(),
      if (caption != null) 'caption': caption.trim(),
    };

    final bodies = <Map<String, dynamic>>[
      <String, dynamic>{
        ...baseBody,
        if (displayOrder != null) 'display_order': displayOrder,
      },
      if (displayOrder != null)
        <String, dynamic>{...baseBody, 'order': displayOrder},
    ];

    final res = await _withBoardJsonVariantFallback(
      method: 'PUT',
      subPath: 'posts/$trimmedId',
      bodies: bodies,
    );
    if (!res.success) {
      throw res.error ?? 'Failed to update board post';
    }

    return BoardPost.fromJson(_extractMap(res.data) ?? const <String, dynamic>{});
  }

  static Future<void> reorderPosts(List<String> postIds) async {
    final cleanedIds = postIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toList();

    if (cleanedIds.isEmpty) return;

    final res = await _withBoardJsonVariantFallback(
      method: 'PUT',
      subPath: 'posts/reorder',
      bodies: [
        <String, dynamic>{'post_ids': cleanedIds},
        <String, dynamic>{'ordered_post_ids': cleanedIds},
        <String, dynamic>{'posts': cleanedIds},
        cleanedIds,
      ],
    );
    if (!res.success) {
      throw res.error ?? 'Failed to reorder board posts';
    }
  }

  static Future<void> deletePost(String postId) async {
    final trimmedId = postId.trim();
    if (trimmedId.isEmpty) {
      throw 'Post ID is invalid';
    }

    final res = await _withBoardPathFallback(
      (boardPath) => ApiService.authDelete('$boardPath/posts/$trimmedId'),
    );
    if (!res.success) {
      throw res.error ?? 'Failed to delete board post';
    }
  }

  static Future<BoardUploadUrl> requestPostUploadUrl({
    String filename = '',
  }) async {
    final body = <String, dynamic>{
      if (filename.trim().isNotEmpty) 'filename': filename.trim(),
    };

    final res = await _withBoardPathFallback(
      (boardPath) =>
          ApiService.authPost('$boardPath/posts/upload-url', body: body),
    );
    if (!res.success) {
      throw res.error ?? 'Failed to get post upload URL';
    }

    return BoardUploadUrl.fromJson(_extractMap(res.data));
  }

  static bool _shouldFallbackToSignedUpload(Object error) {
    final message = error.toString().toLowerCase();
    return message.contains('board upload endpoint not found') ||
        message.contains('endpoint not found') ||
        message.contains('not found') ||
        message.contains('method not allowed') ||
        message.contains('status 404') ||
        message.contains('status 405') ||
        message.contains('(404)') ||
        message.contains('(405)');
  }

  static Future<String> _uploadFileThroughSignedUrl(File file) async {
    final filename = path.basename(file.path);
    final uploadUrlData = await requestPostUploadUrl(filename: filename);
    final signedUrl = uploadUrlData.signedUrl.trim();
    if (signedUrl.isEmpty) {
      throw 'Board signed upload URL is missing';
    }

    await _putFileToSignedUrl(file: file, signedUrl: signedUrl);

    final resolvedPublicUrl = _resolvePublicUploadUrl(uploadUrlData);
    if (resolvedPublicUrl.isEmpty) {
      throw 'Board upload did not return a public image URL';
    }

    return resolvedPublicUrl;
  }

  static Future<void> _putFileToSignedUrl({
    required File file,
    required String signedUrl,
  }) async {
    final bytes = await file.readAsBytes();
    final contentType = _detectImageContentType(bytes, file.path);
    if (contentType == null) {
      throw 'Selected image format is not supported. '
          'Please use JPEG, PNG, WEBP, or GIF.';
    }

    final response = await http.put(
      Uri.parse(signedUrl),
      body: bytes,
      headers: {'Content-Type': '${contentType.type}/${contentType.subtype}'},
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw 'Board file upload failed (${response.statusCode})';
    }
  }

  static String _resolvePublicUploadUrl(BoardUploadUrl data) {
    final direct = data.publicUrl.trim();
    if (direct.isNotEmpty) return direct;

    final storagePath = data.path.trim();
    if (storagePath.isNotEmpty) {
      return ApiConstants.buildLegacyStoragePublicUrl(storagePath);
    }

    final signed = data.signedUrl.trim();
    if (signed.isNotEmpty) {
      return signed.split('?').first;
    }

    return '';
  }

  static Future<Map<String, dynamic>> _multipart({
    required String subPath,
    required Map<String, String> fields,
    required File file,
  }) async {
    String? lastError;
    for (final boardPath in await _orderedBasePaths()) {
      final response = await _sendMultipartRequest(
        endpoint: '$boardPath/$subPath',
        fields: fields,
        file: file,
      );

      if (response.success) {
        await _rememberBoardPath(boardPath);
        return _extractMap(response.data) ?? const <String, dynamic>{};
      }

      lastError = response.error;
      if (response.statusCode != 404) {
        throw response.error ?? 'Multipart upload failed';
      }
    }

    throw lastError ?? 'Board upload endpoint not found';
  }

  static Future<ApiResponse> _sendMultipartRequest({
    required String endpoint,
    required Map<String, String> fields,
    required File file,
  }) async {
    Future<ApiResponse> sendOnce() async {
      final uri = Uri.parse('${ApiService.defaultBaseUrl}/$endpoint');
      final request = http.MultipartRequest('POST', uri);
      final token = await ApiService.accessToken;
      final userId = await ApiService.userId;

      if (ApiService.defaultApiKey.isNotEmpty) {
        request.headers['apikey'] = ApiService.defaultApiKey;
      }
      if (token?.isNotEmpty == true) {
        request.headers['Authorization'] = 'Bearer $token';
      }
      if (userId?.isNotEmpty == true) {
        request.headers['x-user-id'] = userId!;
      }

      request.fields.addAll(fields);
      request.files.add(await _buildImageMultipartFile(file));

      final streamed = await request.send();
      final body = await streamed.stream.bytesToString();
      final decoded = _decodeBody(body);

      return ApiResponse(
        success: streamed.statusCode >= 200 && streamed.statusCode < 300,
        data: decoded,
        error: streamed.statusCode >= 200 && streamed.statusCode < 300
            ? null
            : _extractError(decoded, body, streamed.statusCode),
        statusCode: streamed.statusCode,
      );
    }

    var response = await sendOnce();
    if (response.statusCode == 401) {
      final refreshed = await ApiService.refreshAccessToken();
      if (refreshed) {
        response = await sendOnce();
      }
    }
    return response;
  }

  static Future<ApiResponse> _withBoardPathFallback(
    Future<ApiResponse> Function(String boardPath) request,
  ) async {
    String? lastError;
    for (final boardPath in await _orderedBasePaths()) {
      final res = await request(boardPath);
      if (res.success) {
        await _rememberBoardPath(boardPath);
        return res;
      }
      lastError = res.error;
      if (res.statusCode != 404) {
        return res;
      }
    }

    return ApiResponse(
      success: false,
      error: lastError ?? 'Board endpoint not found',
      statusCode: 404,
    );
  }

  static Future<ApiResponse> _withBoardJsonFallback({
    required String method,
    required String subPath,
    required dynamic body,
  }) async {
    String? lastError;
    for (final boardPath in await _orderedBasePaths()) {
      final res = await _sendJsonRequest(
        method: method,
        endpoint: '$boardPath/$subPath',
        body: body,
      );
      if (res.success) {
        await _rememberBoardPath(boardPath);
        return res;
      }
      lastError = res.error;
      if (res.statusCode != 404) {
        return res;
      }
    }

    return ApiResponse(
      success: false,
      error: lastError ?? 'Board endpoint not found',
      statusCode: 404,
    );
  }

  static Future<ApiResponse> _withBoardJsonVariantFallback({
    required String method,
    required String subPath,
    required List<dynamic> bodies,
  }) async {
    ApiResponse? lastResponse;
    for (final body in bodies) {
      final res = await _withBoardJsonFallback(
        method: method,
        subPath: subPath,
        body: body,
      );
      if (res.success) return res;
      lastResponse = res;
      if (!_isValidationFailure(res.statusCode)) return res;
    }

    return lastResponse ??
        ApiResponse(
          success: false,
          error: 'Board endpoint not found',
          statusCode: 404,
        );
  }

  static Future<ApiResponse> _sendJsonRequest({
    required String method,
    required String endpoint,
    required dynamic body,
  }) async {
    Future<ApiResponse> sendOnce() async {
      final uri = Uri.parse('${ApiService.defaultBaseUrl}/$endpoint');
      final request = http.Request(method, uri);
      final token = await ApiService.accessToken;
      final userId = await ApiService.userId;

      request.headers['Content-Type'] = 'application/json';
      if (ApiService.defaultApiKey.isNotEmpty) {
        request.headers['apikey'] = ApiService.defaultApiKey;
      }
      if (token?.isNotEmpty == true) {
        request.headers['Authorization'] = 'Bearer $token';
      }
      if (userId?.isNotEmpty == true) {
        request.headers['x-user-id'] = userId!;
      }
      request.body = jsonEncode(body);

      final streamed = await request.send();
      final rawBody = await streamed.stream.bytesToString();
      final decoded = _decodeBody(rawBody);

      return ApiResponse(
        success: streamed.statusCode >= 200 && streamed.statusCode < 300,
        data: decoded,
        error: streamed.statusCode >= 200 && streamed.statusCode < 300
            ? null
            : _extractError(decoded, rawBody, streamed.statusCode),
        statusCode: streamed.statusCode,
      );
    }

    var response = await sendOnce();
    if (response.statusCode == 401) {
      final refreshed = await ApiService.refreshAccessToken();
      if (refreshed) {
        response = await sendOnce();
      }
    }
    return response;
  }

  static Map<String, dynamic>? _extractMap(dynamic data) {
    if (data is Map<String, dynamic>) {
      if (data['data'] is Map<String, dynamic>) {
        return data['data'] as Map<String, dynamic>;
      }
      if (data['result'] is Map<String, dynamic>) {
        return data['result'] as Map<String, dynamic>;
      }
      if (data['item'] is Map<String, dynamic>) {
        return data['item'] as Map<String, dynamic>;
      }
      if (data['post'] is Map<String, dynamic>) {
        return data['post'] as Map<String, dynamic>;
      }
      if (data['profile'] is Map<String, dynamic> &&
          data['config'] is Map<String, dynamic>) {
        return data;
      }
      return data;
    }
    if (data is Map) {
      return Map<String, dynamic>.from(data);
    }
    return null;
  }

  static List<Map<String, dynamic>> _extractList(dynamic data) {
    final raw = switch (data) {
      {'data': final List<dynamic> items} => items,
      {'items': final List<dynamic> items} => items,
      {'results': final List<dynamic> items} => items,
      {'posts': final List<dynamic> items} => items,
      {'board_posts': final List<dynamic> items} => items,
      _ when data is List<dynamic> => data,
      _ => const <dynamic>[],
    };

    return raw
        .map((item) => item is Map<String, dynamic> ? item : null)
        .whereType<Map<String, dynamic>>()
        .toList();
  }

  static String _extractError(dynamic decoded, String rawBody, int statusCode) {
    if (decoded is Map<String, dynamic>) {
      final detail = decoded['detail'];
      if (detail is String && detail.isNotEmpty) return detail;
      if (detail is List && detail.isNotEmpty) return detail.join(', ');

      final error = decoded['error'];
      if (error is String && error.isNotEmpty) return error;

      final message = decoded['message'];
      if (message is String && message.isNotEmpty) return message;
    }

    if (rawBody.trim().isNotEmpty) return rawBody;
    return 'Request failed ($statusCode)';
  }

  static dynamic _decodeBody(String body) {
    if (body.trim().isEmpty) return null;
    try {
      return jsonDecode(body);
    } catch (_) {
      return body;
    }
  }

  static Future<http.MultipartFile> _buildImageMultipartFile(File file) async {
    final bytes = await file.readAsBytes();
    final contentType = _detectImageContentType(bytes, file.path);

    if (contentType == null) {
      throw 'Selected image format is not supported. '
          'Please use JPEG, PNG, WEBP, or GIF.';
    }

    return http.MultipartFile.fromBytes(
      'file',
      bytes,
      filename: _normalizedFilename(file.path, contentType),
      contentType: contentType,
    );
  }

  static MediaType? _detectImageContentType(List<int> bytes, String filePath) {
    if (_isJpeg(bytes)) return MediaType('image', 'jpeg');
    if (_isPng(bytes)) return MediaType('image', 'png');
    if (_isGif(bytes)) return MediaType('image', 'gif');
    if (_isWebp(bytes)) return MediaType('image', 'webp');

    final lowerPath = filePath.toLowerCase();
    if (lowerPath.endsWith('.jpg') || lowerPath.endsWith('.jpeg')) {
      return MediaType('image', 'jpeg');
    }
    if (lowerPath.endsWith('.png')) return MediaType('image', 'png');
    if (lowerPath.endsWith('.gif')) return MediaType('image', 'gif');
    if (lowerPath.endsWith('.webp')) return MediaType('image', 'webp');

    return null;
  }

  static String _normalizedFilename(String filePath, MediaType contentType) {
    final originalName = path.basename(filePath);
    final basename = path.basenameWithoutExtension(originalName);
    final safeBasename = basename.isEmpty ? 'board_image' : basename;
    final originalExtension = path.extension(originalName).toLowerCase();
    final expectedExtensions = _extensionsForContentType(contentType);

    if (expectedExtensions.contains(originalExtension)) {
      return originalName;
    }

    return '$safeBasename${expectedExtensions.first}';
  }

  static List<String> _extensionsForContentType(MediaType contentType) {
    if (contentType.type == 'image' && contentType.subtype == 'jpeg') {
      return const ['.jpg', '.jpeg'];
    }
    if (contentType.type == 'image' && contentType.subtype == 'png') {
      return const ['.png'];
    }
    if (contentType.type == 'image' && contentType.subtype == 'gif') {
      return const ['.gif'];
    }
    if (contentType.type == 'image' && contentType.subtype == 'webp') {
      return const ['.webp'];
    }
    return const ['.jpg'];
  }

  static bool _isJpeg(List<int> bytes) =>
      bytes.length >= 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF;

  static bool _isPng(List<int> bytes) =>
      bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47 &&
      bytes[4] == 0x0D &&
      bytes[5] == 0x0A &&
      bytes[6] == 0x1A &&
      bytes[7] == 0x0A;

  static bool _isGif(List<int> bytes) =>
      bytes.length >= 6 &&
      bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x38 &&
      (bytes[4] == 0x37 || bytes[4] == 0x39) &&
      bytes[5] == 0x61;

  static bool _isWebp(List<int> bytes) =>
      bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50;

  static bool _isValidationFailure(int? statusCode) =>
      statusCode == 400 || statusCode == 422;
}
