import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:path/path.dart' as path;

import 'api_service.dart';

class HealthDocumentUploadResult {
  final String documentId;
  final String fileUrl;
  final Map<String, dynamic> document;
  final bool parseTriggered;

  const HealthDocumentUploadResult({
    required this.documentId,
    required this.fileUrl,
    required this.document,
    required this.parseTriggered,
  });
}

class HealthDocumentService {
  HealthDocumentService._();

  static const String _documentsPath = 'api/health/documents';
  static const String _uploadPath = 'api/health/documents/upload';
  static const String _parsePath = 'api/health/parse-lab-report';

  /// Notifier triggered whenever a lab document is uploaded or OCR parsed
  static final ValueNotifier<int> ocrUpdateNotifier = ValueNotifier<int>(0);

  static Future<HealthDocumentUploadResult> uploadDocumentFile({
    required File file,
    String? title,
    String? fileType,
    bool parseAfterCreate = true,
  }) async {
    final normalizedTitle = _normalizeTitle(
      title,
      fallback: path.basename(file.path),
    );

    final normalizedType = _normalizeFileType(
      fileType ?? _inferFileType(file.path),
    );

    final fileUrl = await _uploadFile(file, fileType: normalizedType);

    return createDocumentRecord(
      fileUrl: fileUrl,
      title: normalizedTitle,
      fileType: normalizedType,
      parseAfterCreate: parseAfterCreate,
    );
  }

  static Future<HealthDocumentUploadResult> createDocumentRecord({
    required String fileUrl,
    required String title,
    required String fileType,
    bool parseAfterCreate = true,
  }) async {
    final normalizedUrl = fileUrl.trim();

    if (normalizedUrl.isEmpty) {
      throw 'A valid file URL is required before saving the document.';
    }

    final normalizedTitle = _normalizeTitle(title);
    final normalizedType = _normalizeFileType(fileType);

    final saveRes = await ApiService.authPost(
      _documentsPath,
      body: {
        'title': normalizedTitle,
        'file_url': normalizedUrl,
        'file_type': normalizedType,
      },
    );

    if (!saveRes.success) {
      throw saveRes.error ?? 'Failed to save document metadata.';
    }

    final document = _extractMap(saveRes.data);
    final documentId = document['id']?.toString() ?? '';

    var parseTriggered = false;

    if (parseAfterCreate && documentId.isNotEmpty) {
      await parseDocument(documentId);
      parseTriggered = true;
      ocrUpdateNotifier.value++;
    }

    return HealthDocumentUploadResult(
      documentId: documentId,
      fileUrl: normalizedUrl,
      document: document,
      parseTriggered: parseTriggered,
    );
  }

  static Future<void> parseDocument(String documentId) async {
    final cleanId = documentId.trim();
    if (cleanId.isEmpty) return;

    final response = await ApiService.authPost(
      _parsePath,
      body: {
        'document_ids': [cleanId],
      },
    );

    if (!response.success) {
      throw response.error ?? 'AI parsing failed.';
    }
  }

  static Future<String> _uploadFile(
    File file, {
    required String fileType,
  }) async {
    final mediaType = _documentMediaType(file.path, fileType);

    var response = await _sendUpload(file, mediaType);

    if (response.statusCode == 401) {
      final refreshed = await ApiService.refreshAccessToken();

      if (refreshed) {
        response = await _sendUpload(file, mediaType);
      }
    }

    final decoded = _decode(response.body);

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _uploadError(decoded, response.body, response.statusCode);
    }

    if (decoded is Map) {
      final map = Map<String, dynamic>.from(decoded);
      final url =
          (map['file_url'] ?? map['url'] ?? map['public_url'])?.toString() ??
          '';

      if (url.isNotEmpty) {
        return url;
      }
    }

    throw 'Health document upload did not return a URL.';
  }

  static Future<http.Response> _sendUpload(
    File file,
    MediaType mediaType,
  ) async {
    final uri = _buildUri(_uploadPath);
    final headers = await _multipartHeaders();

    final request = http.MultipartRequest('POST', uri)
      ..headers.addAll(headers)
      ..files.add(
        await http.MultipartFile.fromPath(
          'file',
          file.path,
          filename: path.basename(file.path),
          contentType: mediaType,
        ),
      );

    final streamed = await request.send().timeout(const Duration(seconds: 180));

    return http.Response.fromStream(streamed);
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

    return headers;
  }

  static Uri _buildUri(String endpoint) {
    final base = ApiService.defaultBaseUrl.replaceAll(RegExp(r'/$'), '');

    final normalized = endpoint.replaceFirst(RegExp(r'^/'), '');

    return Uri.parse('$base/$normalized');
  }

  static MediaType _documentMediaType(String filePath, String fileType) {
    final lower = filePath.toLowerCase();

    if (fileType == 'pdf' || lower.endsWith('.pdf')) {
      return MediaType('application', 'pdf');
    }

    if (lower.endsWith('.png')) {
      return MediaType('image', 'png');
    }

    if (lower.endsWith('.webp')) {
      return MediaType('image', 'webp');
    }

    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
      return MediaType('image', 'jpeg');
    }

    throw 'Unsupported health document format. '
        'Use PDF, JPEG, PNG, or WebP.';
  }

  static dynamic _decode(String body) {
    if (body.trim().isEmpty) return null;

    try {
      return jsonDecode(body);
    } catch (_) {
      return body;
    }
  }

  static String _uploadError(dynamic decoded, String raw, int statusCode) {
    if (decoded is Map) {
      final map = Map<String, dynamic>.from(decoded);

      final detail = map['detail'];
      if (detail is String && detail.isNotEmpty) {
        return detail;
      }

      final error = map['error'];

      if (error is String && error.isNotEmpty) {
        return error;
      }

      if (error is Map) {
        final message = error['message']?.toString() ?? '';

        if (message.isNotEmpty) {
          return message;
        }
      }
    }

    final clean = raw.trim();

    if (clean.isNotEmpty) {
      return 'Health document upload failed '
          '($statusCode): $clean';
    }

    return 'Health document upload failed '
        '($statusCode).';
  }

  static Map<String, dynamic> _extractMap(dynamic value) {
    if (value is Map<String, dynamic>) {
      return value;
    }

    if (value is Map) {
      return Map<String, dynamic>.from(value);
    }

    return <String, dynamic>{};
  }

  static String _normalizeTitle(String? value, {String? fallback}) {
    final trimmed = value?.trim() ?? '';

    if (trimmed.isNotEmpty) {
      return trimmed;
    }

    final fallbackTrimmed = fallback?.trim() ?? '';

    if (fallbackTrimmed.isNotEmpty) {
      return fallbackTrimmed;
    }

    return 'Untitled Document';
  }

  static String _normalizeFileType(String value) {
    final normalized = value.trim().toLowerCase();

    switch (normalized) {
      case 'pdf':
        return 'pdf';

      case 'image':
      case 'png':
      case 'jpg':
      case 'jpeg':
      case 'webp':
        return 'image';

      case 'lab_report':
        return 'lab_report';

      default:
        return normalized.isEmpty ? 'lab_report' : normalized;
    }
  }

  static String _inferFileType(String filePath) {
    final lower = filePath.toLowerCase();

    if (lower.endsWith('.pdf')) {
      return 'pdf';
    }

    if (lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.webp')) {
      return 'image';
    }

    return 'lab_report';
  }
}
