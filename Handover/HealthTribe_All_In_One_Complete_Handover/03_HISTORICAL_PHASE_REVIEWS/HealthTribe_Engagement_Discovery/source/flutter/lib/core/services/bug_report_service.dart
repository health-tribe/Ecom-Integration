import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;
import 'package:health_tribe_app/core/models/bug_report_model.dart';
import 'package:health_tribe_app/core/services/api_service.dart';

class BugReportService {
  static const String _basePath = 'api/bug-reports';
  static const String _adminBasePath = 'api/bug-reports/admin';

  static Future<BugReport> createReport({
    required String title,
    required String description,
    required BugReportCategory category,
    required BugReportPriority priority,
    required String deviceInfo,
    String? apiEndpoint,
    String? errorMessage,
    int? errorStatusCode,
    List<File> screenshots = const [],
  }) async {
    final normalizedDeviceInfo = _normalizeDeviceInfo(deviceInfo);
    final fileFieldCandidates = <String>[
      'screenshots',
      'screenshots[]',
      'screenshots[index]',
    ];
    String? lastError;

    for (final fieldName in fileFieldCandidates) {
      final response = await _sendMultipartReport(
        fieldName: fieldName,
        title: title,
        description: description,
        category: category,
        priority: priority,
        normalizedDeviceInfo: normalizedDeviceInfo,
        apiEndpoint: apiEndpoint,
        errorMessage: errorMessage,
        errorStatusCode: errorStatusCode,
        screenshots: screenshots,
      );
      final body = _decodeBody(response.body);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        lastError = _extractError(body, response.body);
        if (response.statusCode != 422 && response.statusCode != 400) {
          throw lastError;
        }
        continue;
      }
      final map = _extractMap(body);
      if (map == null || map.isEmpty) {
        throw 'Issue report response was empty';
      }
      return BugReport.fromJson(map);
    }

    throw lastError ?? 'Failed to submit issue report';
  }

  static Future<http.Response> _sendMultipartReport({
    required String fieldName,
    required String title,
    required String description,
    required BugReportCategory category,
    required BugReportPriority priority,
    required String normalizedDeviceInfo,
    required List<File> screenshots,
    String? apiEndpoint,
    String? errorMessage,
    int? errorStatusCode,
  }) async {
    Future<http.Response> sendOnce() async {
      final request = http.MultipartRequest(
        'POST',
        Uri.parse(
          '${ApiService.defaultBaseUrl}/${_basePath.replaceFirst(RegExp(r'^/'), '')}/',
        ),
      );

      final token = await ApiService.accessToken;
      final userId = await ApiService.userId;
      if (ApiService.defaultApiKey.isNotEmpty) {
        request.headers['apikey'] = ApiService.defaultApiKey;
      }
      if (token != null && token.isNotEmpty) {
        request.headers['Authorization'] = 'Bearer $token';
      }
      if (userId != null && userId.isNotEmpty) {
        request.headers['x-user-id'] = userId;
      }

      request.fields.addAll({
        'title': title.trim(),
        'description': description.trim(),
        if (apiEndpoint != null && apiEndpoint.trim().isNotEmpty)
          'api_endpoint': apiEndpoint.trim(),
        if (errorMessage != null && errorMessage.trim().isNotEmpty)
          'error_message': errorMessage.trim(),
        if (errorStatusCode != null) 'error_status_code': '$errorStatusCode',
        'category': category.apiValue,
        'priority': priority.apiValue,
        'device_info': normalizedDeviceInfo,
      });

      for (var i = 0; i < screenshots.length; i++) {
        final field = switch (fieldName) {
          'screenshots[index]' => 'screenshots[$i]',
          _ => fieldName,
        };
        request.files.add(
          await http.MultipartFile.fromPath(
            field,
            screenshots[i].path,
            filename: path.basename(screenshots[i].path),
          ),
        );
      }

      final streamed = await request.send();
      return http.Response.fromStream(streamed);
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

  static Future<List<BugReport>> getMyReports({BugReportStatus? status}) async {
    final response = await ApiService.authGet(
      '$_basePath/my',
      params: {if (status != null) 'status': status.apiValue},
    );
    if (!response.success)
      throw response.error ?? 'Failed to load issue reports';
    return _extractList(response.data).map(BugReport.fromJson).toList();
  }

  static Future<BugReport> getMyReportDetail(String id) async {
    final response = await ApiService.authGet('$_basePath/my/$id');
    if (!response.success)
      throw response.error ?? 'Failed to load issue report';
    final map = _extractMap(response.data);
    if (map == null || map.isEmpty) throw 'Issue report not found';
    return BugReport.fromJson(map);
  }

  static Future<BugReport> updateMyReport({
    required String id,
    required String title,
    required String description,
    required BugReportCategory category,
    required String deviceInfo,
    String? apiEndpoint,
    String? errorMessage,
    int? errorStatusCode,
    List<String> screenshots = const [],
  }) async {
    final response = await ApiService.authPut(
      '$_basePath/my/$id',
      body: {
        'title': title.trim(),
        'description': description.trim(),
        if (apiEndpoint != null && apiEndpoint.trim().isNotEmpty)
          'api_endpoint': apiEndpoint.trim(),
        if (errorMessage != null && errorMessage.trim().isNotEmpty)
          'error_message': errorMessage.trim(),
        if (errorStatusCode != null) 'error_status_code': errorStatusCode,
        'category': category.apiValue,
        'device_info': deviceInfo.trim(),
        'screenshots': screenshots,
      },
    );
    if (!response.success)
      throw response.error ?? 'Failed to update issue report';
    final map = _extractMap(response.data);
    if (map == null || map.isEmpty) throw 'Issue report response was empty';
    return BugReport.fromJson(map);
  }

  static Future<void> deleteMyReport(String id) async {
    final response = await ApiService.authDelete('$_basePath/my/$id');
    if (!response.success)
      throw response.error ?? 'Failed to delete issue report';
  }

  static Future<List<BugReport>> getAllReports({
    BugReportStatus? status,
    BugReportPriority? priority,
    BugReportCategory? category,
  }) async {
    final response = await ApiService.authGet(
      '$_adminBasePath/all',
      params: {
        if (status != null) 'status': status.apiValue,
        if (priority != null) 'priority': priority.apiValue,
        if (category != null) 'category': category.apiValue,
      },
    );
    if (!response.success) {
      throw response.error ?? 'Failed to load admin issue reports';
    }
    return _extractList(response.data).map(BugReport.fromJson).toList();
  }

  static Future<BugReport> getAdminReportDetail(String id) async {
    final response = await ApiService.authGet('$_adminBasePath/$id');
    if (!response.success)
      throw response.error ?? 'Failed to load admin issue report';
    final map = _extractMap(response.data);
    if (map == null || map.isEmpty) throw 'Issue report not found';
    return BugReport.fromJson(map);
  }

  static Future<void> updateAdminStatus({
    required String id,
    required BugReportStatus status,
    String? adminNotes,
  }) async {
    final response = await ApiService.authPut(
      '$_adminBasePath/$id/status',
      body: {
        'status': status.apiValue,
        if (adminNotes != null && adminNotes.trim().isNotEmpty)
          'admin_notes': adminNotes.trim(),
      },
    );
    if (!response.success)
      throw response.error ?? 'Failed to update issue status';
  }

  static Future<void> updateAdminPriority({
    required String id,
    required BugReportPriority priority,
  }) async {
    final response = await ApiService.authPut(
      '$_adminBasePath/$id/priority',
      body: {'priority': priority.apiValue},
    );
    if (!response.success)
      throw response.error ?? 'Failed to update issue priority';
  }

  static Future<void> deleteAdminReport(String id) async {
    final response = await ApiService.authDelete('$_adminBasePath/$id');
    if (!response.success)
      throw response.error ?? 'Failed to delete issue report';
  }

  static Future<BugReportSummary> getAdminSummary() async {
    final response = await ApiService.authGet('$_adminBasePath/stats/summary');
    if (!response.success)
      throw response.error ?? 'Failed to load issue summary';
    final map = _extractMap(response.data);
    return BugReportSummary.fromJson(map ?? const {});
  }

  static Map<String, dynamic>? _extractMap(dynamic data) {
    if (data is Map<String, dynamic>) {
      if (data['data'] is Map<String, dynamic>) {
        return data['data'] as Map<String, dynamic>;
      }
      if (data['report'] is Map<String, dynamic>) {
        return data['report'] as Map<String, dynamic>;
      }
      return data;
    }
    return null;
  }

  static List<Map<String, dynamic>> _extractList(dynamic data) {
    final raw = switch (data) {
      {'data': final List<dynamic> items} => items,
      {'reports': final List<dynamic> items} => items,
      _ when data is List<dynamic> => data,
      _ => const <dynamic>[],
    };
    return raw
        .map((item) => item is Map<String, dynamic> ? item : null)
        .whereType<Map<String, dynamic>>()
        .toList();
  }

  static String _extractError(dynamic body, String rawBody) {
    if (body is Map<String, dynamic>) {
      final detail = body['detail'];
      if (detail is String && detail.isNotEmpty) return detail;
      if (detail is List && detail.isNotEmpty) return detail.join(', ');
      final error = body['error'];
      if (error is String && error.isNotEmpty) return error;
      final message = body['message'];
      if (message is String && message.isNotEmpty) return message;
    }
    return rawBody.isNotEmpty ? rawBody : 'Unknown error';
  }

  static dynamic _decodeBody(String body) {
    if (body.trim().isEmpty) return null;
    try {
      return jsonDecode(body);
    } catch (_) {
      return body;
    }
  }

  static String _normalizeDeviceInfo(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '{}';
    if ((trimmed.startsWith('{') && trimmed.endsWith('}')) ||
        (trimmed.startsWith('[') && trimmed.endsWith(']'))) {
      return trimmed;
    }
    return jsonEncode({'details': trimmed});
  }
}
