import 'dart:io';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:health_tribe_app/core/config/env.dart';
import 'package:health_tribe_app/core/database/local_cache_store.dart';
import 'package:health_tribe_app/core/services/app_permission_service.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import '../domain/models/care_models.dart';
import 'care_repository.dart';

/// Authenticated host transport using the app's session-aware Dio client.
/// Enforces explicit HTTP method + route-template allowlisting from the frozen
/// customer/public OpenAPI contract (CARE-03). Never accesses admin, internal, or
/// partner routes, and rejects encoded path traversal or malformed routes.
class HostCareTransport implements CareTransport {
  HostCareTransport(this._dio);

  final Dio _dio;

  static const String _idPattern = r'[A-Za-z0-9._-]+';

  static final List<RegExp> _allowedGetRoutes = [
    RegExp(r'^/api/v1/support/customer/human-channels$'),
    RegExp(r'^/api/v1/support/customer/contact-references$'),
    RegExp(r'^/api/v1/support/customer/suppression-summary$'),
    RegExp(r'^/api/v1/support/customer/callbacks$'),
    RegExp('^/api/v1/support/customer/callbacks/$_idPattern\$'),
    RegExp(r'^/api/v1/support/customer/bootstrap$'),
    RegExp(r'^/api/v1/support/customer/contexts$'),
    RegExp(r'^/api/v1/support/customer/categories$'),
    RegExp(r'^/api/v1/support/customer/tickets$'),
    RegExp('^/api/v1/support/customer/tickets/$_idPattern\$'),
    RegExp('^/api/v1/support/customer/tickets/$_idPattern/feedback\$'),
    RegExp('^/api/v1/support/customer/chat/sessions/$_idPattern\$'),
    RegExp('^/api/v1/support/customer/chat/sessions/$_idPattern/history\$'),
    RegExp(r'^/api/v1/support/kb/articles$'),
    RegExp('^/api/v1/support/kb/articles/$_idPattern\$'),
    RegExp('^/api/v1/support/notifications/deep-link/$_idPattern\$'),
    RegExp('^/api/v1/support/tickets/$_idPattern/messages\$'),
    RegExp(
      '^/api/v1/support/tickets/$_idPattern/attachments/$_idPattern/download-url\$',
    ),
  ];

  static final List<RegExp> _allowedPostRoutes = [
    RegExp(r'^/api/v1/support/customer/callbacks$'),
    RegExp('^/api/v1/support/customer/callbacks/$_idPattern/reschedule\$'),
    RegExp('^/api/v1/support/customer/callbacks/$_idPattern/cancel\$'),
    RegExp(r'^/api/v1/support/customer/live-agent-chat/sessions$'),
    RegExp(r'^/api/v1/support/customer/self-service/check$'),
    RegExp(r'^/api/v1/support/customer/tickets$'),
    RegExp('^/api/v1/support/customer/tickets/$_idPattern/dispute\$'),
    RegExp('^/api/v1/support/customer/tickets/$_idPattern/cancel-request\$'),
    RegExp('^/api/v1/support/customer/tickets/$_idPattern/feedback\$'),
    RegExp(r'^/api/v1/support/customer/attachments/staging/upload-url$'),
    RegExp(
      '^/api/v1/support/customer/attachments/staging/$_idPattern/confirm\$',
    ),
    RegExp(r'^/api/v1/support/customer/chat/sessions$'),
    RegExp('^/api/v1/support/customer/chat/sessions/$_idPattern/messages\$'),
    RegExp('^/api/v1/support/customer/chat/sessions/$_idPattern/context\$'),
    RegExp('^/api/v1/support/customer/chat/sessions/$_idPattern/confirm\$'),
    RegExp('^/api/v1/support/customer/chat/sessions/$_idPattern/escalate\$'),
    RegExp('^/api/v1/support/customer/chat/sessions/$_idPattern/ticket\$'),
    RegExp('^/api/v1/support/tickets/$_idPattern/messages\$'),
    RegExp('^/api/v1/support/tickets/$_idPattern/attachments/upload-url\$'),
    RegExp(
      '^/api/v1/support/tickets/$_idPattern/attachments/$_idPattern/confirm\$',
    ),
  ];

  Options _options() => Options(
    extra: const {
      'sensitive': true,
      'cachePolicy': 'never',
      'requiresAuth': true,
    },
    headers: const {'Cache-Control': 'no-store'},
  );

  void _allow(String method, String path) {
    final lower = path.toLowerCase();
    if (path.isEmpty ||
        path.contains('?') ||
        path.contains('#') ||
        path.contains('\\') ||
        path.contains('//') ||
        path.contains('..') ||
        path.contains(' ') ||
        lower.contains('%2e') ||
        lower.contains('%2f') ||
        lower.contains('%5c')) {
      throw const CareException(
        'Malformed or unsafe Customer Care route.',
        code: 'FORBIDDEN_ROUTE',
      );
    }
    if (path.contains('/admin/') ||
        path.endsWith('/admin') ||
        path.contains('/internal/') ||
        path.contains('/partners/')) {
      throw const CareException(
        'Unsupported Customer Care route.',
        code: 'FORBIDDEN_ROUTE',
      );
    }
    final routes = switch (method.toUpperCase()) {
      'GET' => _allowedGetRoutes,
      'POST' => _allowedPostRoutes,
      _ => const <RegExp>[],
    };
    final matched = routes.any((re) => re.hasMatch(path));
    if (!matched) {
      throw const CareException(
        'Unsupported Customer Care route.',
        code: 'FORBIDDEN_ROUTE',
      );
    }
  }

  CareException _mapDioError(DioException err) {
    if (err.type == DioExceptionType.cancel) {
      return const CareException(
        'Your account session has ended.',
        code: 'SESSION_CHANGED',
        httpStatus: 401,
      );
    }
    final status = err.response?.statusCode;
    final data = err.response?.data;
    String message = 'Unable to complete support request.';
    String code = status == null ? 'NETWORK_ERROR' : 'HTTP_$status';
    if (data is Map) {
      final detail = data['detail'];
      if (detail is Map) {
        message = detail['message']?.toString() ?? message;
        code = detail['code']?.toString() ?? code;
      } else if (detail is String && detail.trim().isNotEmpty) {
        message = detail.trim();
      } else if (data['message'] is String) {
        message = data['message'] as String;
      }
    }
    if (status == 401) {
      code = 'SESSION_EXPIRED';
    } else if (status == 409) {
      code = code.startsWith('HTTP_') ? 'CONFLICT' : code;
    }
    return CareException(message, code: code, httpStatus: status);
  }

  CareException _mapStatusFailure(int? status, Object? data) {
    String message = 'Support request failed ($status).';
    String code = 'HTTP_${status ?? 0}';
    if (data is Map) {
      final detail = data['detail'];
      if (detail is Map) {
        message = detail['message']?.toString() ?? message;
        code = detail['code']?.toString() ?? code;
      } else if (detail is String && detail.trim().isNotEmpty) {
        message = detail.trim();
      }
    }
    return CareException(message, code: code, httpStatus: status);
  }

  @override
  Future<Object?> get(String path, {Json? query}) async {
    _allow('GET', path);
    try {
      final r = await _dio.get<Object?>(
        path,
        queryParameters: query,
        options: _options(),
      );
      final sc = r.statusCode ?? 0;
      if (sc < 200 || sc >= 300) {
        throw _mapStatusFailure(sc, r.data);
      }
      return r.data;
    } on DioException catch (err) {
      throw _mapDioError(err);
    }
  }

  @override
  Future<Object?> post(String path, {Json? body}) async {
    _allow('POST', path);
    try {
      final r = await _dio.post<Object?>(path, data: body, options: _options());
      final sc = r.statusCode ?? 0;
      if (sc < 200 || sc >= 300) {
        throw _mapStatusFailure(sc, r.data);
      }
      return r.data;
    } on DioException catch (err) {
      throw _mapDioError(err);
    }
  }
}

/// Separate bare Dio uploader for presigned storage contracts (CARE-02).
/// Restricts uploads strictly to trusted storage hosts or approved local reference
/// origins, disables redirects, validates object identity, and NEVER forwards
/// Authorization or Cookie credentials.
class HostCareSignedUploader implements CareSignedUploader {
  HostCareSignedUploader({
    Dio? bareDio,
    Set<String>? trustedStorageHosts,
    List<Uri> approvedLocalOrigins = const [],
  }) : _dio = bareDio ?? Dio(),
       _trustedStorageHosts = trustedStorageHosts ?? defaultTrustedStorageHosts,
       _approvedLocalOrigins = approvedLocalOrigins;

  static const Set<String> defaultTrustedStorageHosts = {
    'storage.healthtribe.co.in',
    'media.healthtribe.co.in',
    'r2.healthtribe.co.in',
    'uploads.healthtribe.co.in',
  };

  final Dio _dio;
  final Set<String> _trustedStorageHosts;
  final List<Uri> _approvedLocalOrigins;

  bool _isSafePath(Uri uri, String? expectedObjectKey) {
    final lower = uri.path.toLowerCase();
    if (uri.path.isEmpty ||
        uri.path.contains('..') ||
        uri.path.contains('\\') ||
        lower.contains('%2e') ||
        lower.contains('%5c')) {
      return false;
    }
    if (expectedObjectKey != null && expectedObjectKey.trim().isNotEmpty) {
      final key = expectedObjectKey.trim().replaceFirst(RegExp(r'^/+'), '');
      if (key.contains('..') || key.contains('\\')) return false;
      final decodedPath = Uri.decodeComponent(
        uri.path,
      ).replaceFirst(RegExp(r'^/+'), '');
      if (decodedPath != key && !decodedPath.endsWith('/$key')) {
        return false;
      }
    }
    return true;
  }

  bool _isApprovedUploadUri(Uri uri, {String? expectedObjectKey}) {
    if (!uri.hasScheme ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment) {
      return false;
    }
    if (!_isSafePath(uri, expectedObjectKey)) return false;

    final host = uri.host.toLowerCase();
    if (uri.scheme == 'https') {
      if (uri.hasPort && uri.port != 443) return false;
      return _trustedStorageHosts.contains(host);
    }

    // Cleartext loopback HTTP allowed ONLY during debug/dev local reference tests,
    // restricted to strict loopback hosts or exact approvedLocalOrigins.
    if (uri.scheme == 'http' && (kDebugMode || Env.isDev)) {
      if (_approvedLocalOrigins.isNotEmpty) {
        final port = uri.hasPort ? uri.port : 80;
        return _approvedLocalOrigins.any(
          (allowed) =>
              allowed.scheme == 'http' &&
              allowed.host.toLowerCase() == host &&
              (allowed.hasPort ? allowed.port : 80) == port,
        );
      }
      final isStrictLoopback =
          host == '127.0.0.1' || host == 'localhost' || host == '::1';
      return isStrictLoopback &&
          uri.hasPort &&
          uri.port > 0 &&
          uri.path.startsWith('/local-storage/');
    }
    return false;
  }

  @override
  Future<void> upload(Json signedContract, CareEvidenceFile file) async {
    file.validate();
    final rawUrl =
        optionalString(signedContract, 'upload_url') ??
        optionalString(signedContract, 'url');
    if (rawUrl == null) {
      throw const CareException(
        'Storage upload contract is missing an upload URL.',
        code: 'CONTRACT',
      );
    }
    final rawLower = rawUrl.toLowerCase();
    if (rawUrl.contains('..') ||
        rawUrl.contains('\\') ||
        rawLower.contains('%2e') ||
        rawLower.contains('%5c')) {
      throw const CareException(
        'Storage upload URL failed origin safety validation.',
        code: 'UNSAFE_ORIGIN',
      );
    }
    final expectedKey = optionalString(signedContract, 'object_key');
    final uri = Uri.tryParse(rawUrl);
    if (uri == null ||
        !_isApprovedUploadUri(uri, expectedObjectKey: expectedKey)) {
      throw const CareException(
        'Storage upload URL failed origin safety validation.',
        code: 'UNSAFE_ORIGIN',
      );
    }
    final method = (optionalString(signedContract, 'method') ?? 'PUT')
        .toUpperCase();
    if (method != 'PUT' && method != 'POST') {
      throw CareException(
        'Unsupported upload HTTP method: $method',
        code: 'CONTRACT',
      );
    }
    final headers = <String, dynamic>{};
    if (signedContract['headers'] is Map) {
      for (final entry in (signedContract['headers'] as Map).entries) {
        final k = entry.key.toString();
        final kl = k.toLowerCase();
        if (kl == 'authorization' || kl == 'cookie') continue;
        headers[k] = entry.value;
      }
    }
    headers.putIfAbsent('Content-Type', () => file.mimeType);

    try {
      final resp = await _dio.requestUri<Object?>(
        uri,
        data: Stream.fromIterable([file.bytes]),
        options: Options(
          method: method,
          headers: headers,
          contentType: file.mimeType,
          followRedirects: false,
          maxRedirects: 0,
          validateStatus: (sc) => sc != null && sc >= 200 && sc < 300,
          extra: const {'skipAuth': true, 'sensitive': true},
        ),
      );
      final sc = resp.statusCode ?? 0;
      if (sc < 200 || sc >= 300) {
        throw CareException(
          'Evidence storage rejected upload ($sc).',
          code: 'UPLOAD_FAILED',
          httpStatus: sc,
        );
      }
    } on DioException catch (e) {
      final sc = e.response?.statusCode;
      if (sc != null && sc >= 300 && sc < 400) {
        throw CareException(
          'Storage upload redirect blocked for security ($sc).',
          code: 'UNSAFE_REDIRECT',
          httpStatus: sc,
        );
      }
      throw CareException(
        e.message ?? 'Evidence upload failed.',
        code: 'UPLOAD_FAILED',
        httpStatus: sc,
      );
    }
  }
}

/// Account-scoped durable draft persistence backed by LocalCacheStore.
class HostCareDraftPersistence implements CareDraftPersistence {
  const HostCareDraftPersistence();

  static String _key(String accountId) => 'support:pending_draft:$accountId';

  @override
  Future<Json?> readDraft(String accountId) async {
    if (accountId.trim().isEmpty) return null;
    try {
      return await LocalCacheStore.readMap(_key(accountId.trim()));
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> saveDraft(String accountId, Json draft) async {
    if (accountId.trim().isEmpty) return;
    try {
      await LocalCacheStore.writeMap(_key(accountId.trim()), draft);
    } catch (_) {
      // Ignore if SQLite is uninitialized in headless unit tests.
    }
  }

  @override
  Future<void> clearDraft(String accountId) async {
    if (accountId.trim().isEmpty) return;
    try {
      await LocalCacheStore.deleteByPrefix(_key(accountId.trim()));
    } catch (_) {}
  }
}

/// Native camera, photo picker, and PDF/image document picker reusing host permissions.
class HostCareEvidencePicker {
  HostCareEvidencePicker._();

  static final ImagePicker _imagePicker = ImagePicker();

  static Future<CareEvidenceFile?> pick(CarePickerSource source) async {
    switch (source) {
      case CarePickerSource.camera:
        final allowed = await AppPermissionService.requestCamera();
        if (!allowed) {
          throw const CareException('Camera permission is required.');
        }
        final x = await _imagePicker.pickImage(
          source: ImageSource.camera,
          imageQuality: 88,
        );
        if (x == null) return null;
        return _fromPath(x.path, fallbackName: x.name);

      case CarePickerSource.gallery:
        final allowed = await AppPermissionService.requestGalleryImages();
        if (!allowed) {
          throw const CareException('Photo library permission is required.');
        }
        final x = await _imagePicker.pickImage(
          source: ImageSource.gallery,
          imageQuality: 90,
        );
        if (x == null) return null;
        return _fromPath(x.path, fallbackName: x.name);

      case CarePickerSource.document:
        final res = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png', 'webp'],
          withData: true,
        );
        if (res == null || res.files.isEmpty) return null;
        final pf = res.files.first;
        final bytes =
            pf.bytes ??
            (pf.path != null ? await File(pf.path!).readAsBytes() : null);
        if (bytes == null || bytes.isEmpty) {
          throw const CareException('Selected file is empty or unreadable.');
        }
        final cleanName = _sanitizeFileName(pf.name);
        final mime = _inferMimeType(cleanName);
        final evidence = CareEvidenceFile(
          name: cleanName,
          mimeType: mime,
          bytes: bytes,
        );
        evidence.validate();
        return evidence;
    }
  }

  static Future<CareEvidenceFile> _fromPath(
    String path, {
    String? fallbackName,
  }) async {
    final bytes = await File(path).readAsBytes();
    final name = _sanitizeFileName(fallbackName ?? p.basename(path));
    final mime = _inferMimeType(name);
    final file = CareEvidenceFile(name: name, mimeType: mime, bytes: bytes);
    file.validate();
    return file;
  }

  static String _sanitizeFileName(String raw) {
    final base = p.basename(raw).replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    if (base.isEmpty) return 'evidence.jpg';
    return base.length > 120 ? base.substring(0, 120) : base;
  }

  static String _inferMimeType(String name) {
    final ext = p.extension(name).toLowerCase();
    return switch (ext) {
      '.jpg' || '.jpeg' => 'image/jpeg',
      '.png' => 'image/png',
      '.webp' => 'image/webp',
      '.pdf' => 'application/pdf',
      _ => 'application/octet-stream',
    };
  }
}
