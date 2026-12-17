import 'package:crypto/crypto.dart';

import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Service responsible for disk caching of remote audio and video files.
class MediaCacheManager {
  MediaCacheManager._();
  static final MediaCacheManager instance = MediaCacheManager._();

  static const String _mediaSubDir = 'health_tribe_media_cache';

  /// Gets the local cached file directory for media storage.
  Future<Directory> _getCacheDirectory() async {
    final baseDir = await getTemporaryDirectory();
    final mediaDir = Directory(p.join(baseDir.path, _mediaSubDir));
    if (!await mediaDir.exists()) {
      await mediaDir.create(recursive: true);
    }
    return mediaDir;
  }

  /// Generates a deterministic safe filename from the media URL using SHA256.
  String _generateFileName(String url) {
    final bytes = utf8.encode(url);
    final hash = sha256.convert(bytes).toString();
    final ext = p.extension(Uri.parse(url).path);
    final validExt = ext.isNotEmpty && ext.length <= 5 ? ext : '.mp3';
    return '$hash$validExt';
  }

  /// Checks if media is already cached locally.
  Future<File?> getCachedFile(String url) async {
    if (url.trim().isEmpty ||
        url.startsWith('assets/') ||
        url.startsWith('file://')) {
      return null;
    }
    try {
      final cacheDir = await _getCacheDirectory();
      final fileName = _generateFileName(url);
      final file = File(p.join(cacheDir.path, fileName));
      if (await file.exists() && (await file.length()) > 0) {
        debugPrint(
          '[MediaCacheManager] Cache HIT for URL: $url -> ${file.path}',
        );
        return file;
      }
    } catch (e) {
      debugPrint('[MediaCacheManager] Error checking cache: $e');
    }
    return null;
  }

  /// Returns the local cached File, downloading it if not present.
  Future<File?> getOrDownloadMediaFile(String url) async {
    if (url.trim().isEmpty) return null;
    if (url.startsWith('assets/')) return null;

    final existingFile = await getCachedFile(url);
    if (existingFile != null) {
      return existingFile;
    }

    try {
      debugPrint(
        '[MediaCacheManager] Cache MISS. Downloading media from: $url',
      );
      final response = await http
          .get(Uri.parse(url))
          .timeout(const Duration(seconds: 30));
      if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
        final cacheDir = await _getCacheDirectory();
        final fileName = _generateFileName(url);
        final file = File(p.join(cacheDir.path, fileName));
        await file.writeAsBytes(response.bodyBytes, flush: true);
        debugPrint(
          '[MediaCacheManager] Downloaded & cached media to: ${file.path}',
        );
        return file;
      } else {
        debugPrint(
          '[MediaCacheManager] Download failed with status ${response.statusCode}',
        );
      }
    } catch (e) {
      debugPrint('[MediaCacheManager] Download error for $url: $e');
    }

    return null;
  }

  /// Returns a locally cached media file using a stable cache key while
  /// allowing the actual download URL to change (for example presigned S3 URLs).
  Future<File?> getOrDownloadMediaFileForKey({
    required String cacheKey,
    required String downloadUrl,
    Map<String, String>? headers,
  }) async {
    if (cacheKey.trim().isEmpty || downloadUrl.trim().isEmpty) {
      return null;
    }

    if (downloadUrl.startsWith('assets/')) {
      return null;
    }

    try {
      final cacheDir = await _getCacheDirectory();
      final fileName = _generateFileName(cacheKey);
      final file = File(p.join(cacheDir.path, fileName));

      if (await file.exists() && (await file.length()) > 0) {
        debugPrint(
          '[MediaCacheManager] Stable cache HIT: $cacheKey -> ${file.path}',
        );
        return file;
      }

      debugPrint(
        '[MediaCacheManager] Stable cache MISS. Downloading: $downloadUrl',
      );

      final response = await http
          .get(Uri.parse(downloadUrl), headers: headers)
          .timeout(const Duration(seconds: 30));

      if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
        debugPrint(
          '[MediaCacheManager] Stable download failed with status '
          '${response.statusCode}',
        );
        return null;
      }

      await file.writeAsBytes(response.bodyBytes, flush: true);

      debugPrint('[MediaCacheManager] Stable media cached: ${file.path}');

      return file;
    } catch (e) {
      debugPrint(
        '[MediaCacheManager] Stable cache/download error for $cacheKey: $e',
      );
      return null;
    }
  }

  /// Clears expired or old cached media files older than [maxAge].
  Future<void> clearOldCache({
    Duration maxAge = const Duration(days: 7),
  }) async {
    try {
      final cacheDir = await _getCacheDirectory();
      final now = DateTime.now();
      final files = cacheDir.listSync();
      for (final entity in files) {
        if (entity is File) {
          final stat = await entity.stat();
          if (now.difference(stat.modified) > maxAge) {
            await entity.delete();
            debugPrint(
              '[MediaCacheManager] Evicted stale media cache file: ${entity.path}',
            );
          }
        }
      }
    } catch (e) {
      debugPrint('[MediaCacheManager] Error clearing cache: $e');
    }
  }
}
