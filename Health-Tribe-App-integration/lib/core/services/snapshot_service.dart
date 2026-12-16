import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;

import 'package:health_tribe_app/core/constants/api_endpoints.dart';
import 'package:health_tribe_app/core/models/snapshot_model.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/perf_logger.dart';

class SnapshotUploadUrl {
  final String uploadUrl;
  final String fileUrl;

  const SnapshotUploadUrl({
    required this.uploadUrl,
    required this.fileUrl,
  });
}

class SnapshotService {
  static Future<SnapshotUploadUrl> requestUploadUrl(String filename) async {
    final res = await ApiService.authPost(
      'api/snapshots/upload-url',
      body: {
        'filename': filename,
      },
    );
    if (!res.success) throw res.error ?? 'Failed to get snapshot upload URL';

    final data = _extractMap(res.data) ?? const <String, dynamic>{};
    final storagePath = _stringValue(data['path']);
    final uploadUrl = _stringValue(
      data['signed_url'] ?? data['upload_url'] ?? data['uploadUrl'],
    );
    final directFileUrl = _stringValue(
      data['public_url'] ??
          data['file_url'] ??
          data['fileUrl'] ??
          data['url'],
    );
    final fileUrl = directFileUrl.isNotEmpty
        ? directFileUrl
        : (storagePath.isNotEmpty
            ? ApiConstants.buildLegacyStoragePublicUrl(storagePath)
            : '');

    if (uploadUrl.isEmpty) {
      throw 'Snapshot upload URL is missing';
    }

    return SnapshotUploadUrl(
      uploadUrl: uploadUrl,
      fileUrl: fileUrl.isNotEmpty
          ? fileUrl
          : uploadUrl.split('?').first,
    );
  }

  static Future<void> uploadFile({
    required File file,
    required String uploadUrl,
    String? contentType,
  }) async {
    final bytes = await PerfLogger.track<List<int>>('Snapshot', 'Read Image Bytes', () async {
      return await file.readAsBytes();
    });
    final response = await PerfLogger.track<http.Response>('Snapshot', 'Upload To Storage', () async {
      return await http.put(
        Uri.parse(uploadUrl),
        body: bytes,
        headers: {
          'Content-Type': contentType ?? _contentTypeForFile(file.path),
        },
      );
    });

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw 'Snapshot upload failed (${response.statusCode})';
    }
  }

  static Future<SnapshotItem> createSnapshot({
    required String imageUrl,
    required String target,
    String? targetId,
    String? caption,
  }) async {
    final normalizedTarget = target.trim().toUpperCase();
    final cleanedTargetId = targetId?.trim();
    final payloads = <Map<String, dynamic>>[
      {
        'image_url': imageUrl,
        'target': normalizedTarget,
        if (cleanedTargetId != null && cleanedTargetId.isNotEmpty)
          'target_id': cleanedTargetId,
        if (caption != null && caption.trim().isNotEmpty) 'caption': caption.trim(),
      },
      {
        'image_url': imageUrl,
        'target': normalizedTarget.toLowerCase(),
        if (cleanedTargetId != null && cleanedTargetId.isNotEmpty)
          'target_id': cleanedTargetId,
        if (caption != null && caption.trim().isNotEmpty) 'caption': caption.trim(),
      },
      {
        'file_url': imageUrl,
        'target': normalizedTarget,
        if (cleanedTargetId != null && cleanedTargetId.isNotEmpty)
          'target_id': cleanedTargetId,
        if (caption != null && caption.trim().isNotEmpty) 'caption': caption.trim(),
      },
    ];

    String? lastError;
    for (final body in payloads) {
      final res = await _postSnapshot(body);
      if (!res.success) {
        lastError = res.error;
        if (res.statusCode != 404 && res.statusCode != 422) {
          throw res.error ?? 'Failed to create snapshot';
        }
        continue;
      }

      final data = _extractMap(res.data);
      if (data != null) {
        return SnapshotItem.fromJson(data);
      }
    }

    throw lastError ?? 'Failed to create snapshot';
  }

  static Future<List<SnapshotItem>> listSnapshots({
    String? target,
    String? targetId,
    int page = 1,
    int limit = 20,
  }) async {
    final res = await ApiService.authGet(
      'api/snapshots',
      params: {
        if (target != null && target.isNotEmpty) 'target': target,
        if (targetId != null && targetId.isNotEmpty) 'target_id': targetId,
        'page': '$page',
        'limit': '$limit',
      },
    );
    if (!res.success) throw res.error ?? 'Failed to fetch snapshots';
    return _extractList(res.data).map(SnapshotItem.fromJson).toList();
  }

  static Future<SnapshotItem> getSnapshot(String snapshotId) async {
    final res = await ApiService.authGet('api/snapshots/$snapshotId');
    if (!res.success) throw res.error ?? 'Failed to fetch snapshot';
    final data = _extractMap(res.data);
    if (data == null) throw 'Snapshot detail response is invalid';
    return SnapshotItem.fromJson(data);
  }

  static Future<void> deleteSnapshot(String snapshotId) async {
    final res = await ApiService.authDelete('api/snapshots/$snapshotId');
    if (!res.success) throw res.error ?? 'Failed to delete snapshot';
  }

  static Future<SnapshotItem?> updateSnapshotCaption({
    required String snapshotId,
    required String caption,
  }) async {
    final cleanedSnapshotId = snapshotId.trim();
    if (cleanedSnapshotId.isEmpty) {
      throw 'Invalid snapshot id';
    }

    final cleanedCaption = caption.trim();
    if (cleanedCaption.isEmpty) {
      throw 'Caption cannot be empty';
    }

    if (cleanedCaption.length > 500) {
      throw 'Caption must be 500 characters or fewer';
    }

    SnapshotItem? currentSnapshot;
    try {
      currentSnapshot = await getSnapshot(cleanedSnapshotId);
    } catch (_) {
      // Some backends may not expose detail endpoint consistently.
    }

    final existingImageUrl = currentSnapshot?.imageUrl.trim() ?? '';
    final existingTarget = currentSnapshot?.target.trim() ?? '';
    final existingTargetId = currentSnapshot?.targetId?.trim();

    final endpointsByMethod = <String, List<String>>{
      'PATCH': [
        'api/snapshots/$cleanedSnapshotId',
        'api/snapshots/$cleanedSnapshotId/',
        'api/snapshots/$cleanedSnapshotId/caption',
      ],
      'PUT': [
        'api/snapshots/$cleanedSnapshotId',
        'api/snapshots/$cleanedSnapshotId/',
        'api/snapshots/$cleanedSnapshotId/caption',
      ],
      'POST': [
        'api/snapshots/$cleanedSnapshotId/edit',
      ],
    };

    final bodyVariants = <Map<String, dynamic>>[
      {'caption': cleanedCaption},
      {'text': cleanedCaption},
      {'description': cleanedCaption},
      {'caption': cleanedCaption, 'text': cleanedCaption},
      if (existingImageUrl.isNotEmpty)
        {
          'image_url': existingImageUrl,
          'caption': cleanedCaption,
          if (existingTarget.isNotEmpty) 'target': existingTarget.toUpperCase(),
          if (existingTargetId != null && existingTargetId.isNotEmpty)
            'target_id': existingTargetId,
        },
      if (existingImageUrl.isNotEmpty)
        {
          'image_url': existingImageUrl,
          'caption': cleanedCaption,
          if (existingTarget.isNotEmpty) 'target': existingTarget.toLowerCase(),
          if (existingTargetId != null && existingTargetId.isNotEmpty)
            'target_id': existingTargetId,
        },
    ];

    String? lastError;
    for (final entry in endpointsByMethod.entries) {
      final method = entry.key;
      final endpoints = entry.value;

      for (final endpoint in endpoints) {
        for (final body in bodyVariants) {
          final res = await _updateSnapshot(method, endpoint, body);

          if (res.success) {
            final map = _extractMap(res.data);
            if (map != null) {
              return SnapshotItem.fromJson(map);
            }
            try {
              return await getSnapshot(cleanedSnapshotId);
            } catch (_) {
              return null;
            }
          }

          lastError = res.error;
          if (!_isRetriableSnapshotUpdateStatus(res.statusCode)) {
            throw lastError ?? 'Failed to update snapshot caption';
          }
        }
      }
    }

    if (existingImageUrl.isNotEmpty && existingTarget.isNotEmpty) {
      try {
        final replacement = await createSnapshot(
          imageUrl: existingImageUrl,
          target: existingTarget,
          targetId: existingTargetId,
          caption: cleanedCaption,
        );
        try {
          await deleteSnapshot(cleanedSnapshotId);
        } catch (_) {
          // Caption update succeeded via replacement even if old snapshot cleanup failed.
        }
        return replacement;
      } catch (_) {
        // Keep the original update error as the surfaced failure.
      }
    }

    throw lastError ?? 'Failed to update snapshot caption';
  }

  static Future<List<SnapshotItem>> getPersonalFeed({
    int page = 1,
    int limit = 20,
  }) async {
    final res = await ApiService.authGet(
      'api/snapshots/feed/personal',
      params: {
        'page': '$page',
        'limit': '$limit',
      },
    );
    if (!res.success) throw res.error ?? 'Failed to fetch personal snapshots';
    return _extractList(res.data).map(SnapshotItem.fromJson).toList();
  }

  static Future<List<SnapshotItem>> getCommunityFeed({
    int page = 1,
    int limit = 20,
  }) async {
    final res = await ApiService.authGet(
      'api/snapshots/feed/community',
      params: {
        'page': '$page',
        'limit': '$limit',
      },
    );
    if (!res.success) throw res.error ?? 'Failed to fetch community snapshots';
    return _extractList(res.data).map(SnapshotItem.fromJson).toList();
  }

  static Future<List<SnapshotItem>> getTribeFeed(
    String tribeId, {
    int page = 1,
    int limit = 20,
  }) async {
    final res = await ApiService.authGet(
      'api/snapshots/feed/tribe/$tribeId',
      params: {
        'page': '$page',
        'limit': '$limit',
      },
    );
    if (!res.success) throw res.error ?? 'Failed to fetch tribe snapshots';
    return _extractList(res.data).map(SnapshotItem.fromJson).toList();
  }

  static Future<SnapshotItem> captureAndCreate({
    required File file,
    required String target,
    String? targetId,
    String? caption,
  }) async {
    final filename = path.basename(file.path);
    final upload = await PerfLogger.track<SnapshotUploadUrl>('Snapshot', 'Request Upload URL', () async {
      return await requestUploadUrl(filename);
    });
    await uploadFile(file: file, uploadUrl: upload.uploadUrl);
    return await PerfLogger.track<SnapshotItem>('Snapshot', 'Create Snapshot API', () async {
      return await createSnapshot(
        imageUrl: upload.fileUrl,
        target: target,
        targetId: targetId,
        caption: caption,
      );
    });
  }

  static Map<String, dynamic>? _extractMap(dynamic data) {
    if (data is Map<String, dynamic>) {
      if (data['data'] is Map<String, dynamic>) {
        return data['data'] as Map<String, dynamic>;
      }
      if (data['snapshot'] is Map<String, dynamic>) {
        return data['snapshot'] as Map<String, dynamic>;
      }
      return data;
    }
    return null;
  }

  static List<Map<String, dynamic>> _extractList(dynamic data) {
    final raw = switch (data) {
      {'data': final List<dynamic> items} => items,
      {'items': final List<dynamic> items} => items,
      {'results': final List<dynamic> items} => items,
      {'snapshots': final List<dynamic> items} => items,
      _ when data is List<dynamic> => data,
      _ => const <dynamic>[],
    };

    return raw
        .map((item) => item is Map<String, dynamic> ? item : null)
        .whereType<Map<String, dynamic>>()
        .toList();
  }

  static String _stringValue(dynamic value, {String fallback = ''}) {
    final text = value?.toString().trim();
    if (text == null || text.isEmpty || text == 'null') {
      return fallback;
    }
    return text;
  }

  static String _contentTypeForFile(String filePath) {
    final lower = filePath.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    return 'image/jpeg';
  }

  static Future<ApiResponse> _postSnapshot(Map<String, dynamic> body) async {
    final candidates = <String>[
      'api/snapshots',
      'api/snapshots/',
    ];

    String? lastError;
    for (final path in candidates) {
      final res = await ApiService.authPost(path, body: body);
      if (res.success) return res;
      lastError = res.error;
      if (res.statusCode != 404) {
        return res;
      }
    }

    return ApiResponse(
      success: false,
      error: lastError ?? 'Snapshot endpoint not found',
      statusCode: 404,
    );
  }

  static Future<ApiResponse> _updateSnapshot(
    String method,
    String endpoint,
    Map<String, dynamic> body,
  ) {
    switch (method) {
      case 'PATCH':
        return ApiService.authPatch(endpoint, body: body);
      case 'PUT':
        return ApiService.authPut(endpoint, body: body);
      default:
        return ApiService.authPost(endpoint, body: body);
    }
  }

  static bool _isRetriableSnapshotUpdateStatus(int? statusCode) {
    return statusCode == 400 ||
        statusCode == 404 ||
        statusCode == 405 ||
        statusCode == 422;
  }
}
