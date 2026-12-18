import 'package:health_tribe_app/core/network/api_client.dart';
import 'package:health_tribe_app/core/services/compliance/content_report_service.dart';
import 'package:flutter/foundation.dart';

class ApiContentReportService implements IContentReportService {
  ApiContentReportService(this._api);

  final ApiClient _api;

  static String? targetType(ContentReportType type) {
    switch (type) {
      case ContentReportType.storyPost:
        return 'STORY';
      case ContentReportType.userProfile:
        return 'USER';
      case ContentReportType.boardMemory:
        return 'BOARD_POST';
      case ContentReportType.transformation:
      case ContentReportType.comment:
        return null;
    }
    return null;
  }

  static String? categoryCode(ContentReportReason reason) {
    switch (reason) {
      case ContentReportReason.harassment:
        return 'HARASSMENT';
      case ContentReportReason.hateSpeech:
        return 'HATE_SPEECH';
      case ContentReportReason.spam:
        return 'SPAM';
      case ContentReportReason.bullying:
        return 'BULLYING';
      case ContentReportReason.misinformation:
        return 'MISINFORMATION';
      case ContentReportReason.impersonation:
        return 'IMPERSONATION';
      case ContentReportReason.privacyViolation:
        return 'PRIVACY_VIOLATION';
    }
    return null;
  }
  
  @override
  Future<ContentReportResult> submitReport(ContentReportRequest request) async {
    assert((){
      debugPrint('[ModerationUAT] submitReport INVOKED');
      return true;
    }());
    final type = targetType(request.contentType);
    final category = categoryCode(request.reason);

    if (type == null) {
      return ContentReportResult.failure(
        'Reporting this content type is not yet available.',
      );
    }

    if (category == null) {
      return ContentReportResult.failure(
        'Please select a supported reporting reason.',
      );
    }

    final targetId = type == 'USER'
        ? request.reportedUserId.trim()
        : request.contentId?.trim();

    if (targetId == null || targetId.isEmpty) {
      return ContentReportResult.failure('A valid report target is required.');
    }

    final uuidPattern = RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-'
      r'[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
      r'[0-9a-fA-F]{12}$',
    );

    if (!uuidPattern.hasMatch(targetId)) {
      return ContentReportResult.failure('Invalid report target identifier.');
    }

    final clientRequestId = request.clientRequestId?.trim();

    if (clientRequestId != null &&
        clientRequestId.isNotEmpty &&
        !uuidPattern.hasMatch(clientRequestId)) {
      return ContentReportResult.failure('Invalid report request identifier.');
    }

    try {
      final response = await _api.post<Map<String, dynamic>>(
        '/moderation/reports',
        body: {
          'target_type': type,
          'target_id': targetId,
          'category_code': category,
          if (request.details != null && request.details!.trim().isNotEmpty)
            'details': request.details!.trim(),
          if (clientRequestId != null && clientRequestId.isNotEmpty)
            'client_request_id': clientRequestId,
        },
      );

      if (kDebugMode) {
        debugPrint('[ModerationUAT] POST /moderation/reports completed');
        debugPrint('[ModerationUAT] response keys: ${response.keys.toList()}');
        debugPrint('[ModerationUAT] report_id: ${response['report_id']}');
        debugPrint('[ModerationUAT] duplicate: ${response['duplicate']}');
      }

      final reportId = response['report_id']?.toString();

      if (reportId == null || !uuidPattern.hasMatch(reportId)) {
        return ContentReportResult.failure(
          'Report confirmation could not be verified.',
        );
      }

      return ContentReportResult.success(
        reportId: reportId,
        message: 'Your report has been received.',
        isServerConfirmed: true,
      );
    } on ApiException catch (error) {
      if (kDebugMode) {
        debugPrint(
          '[ModerationUAT] API error: '
          'status=${error.status}, code=${error.code}',
        );
      }
      return ContentReportResult.failure(error.message);
    } catch (error) {
      if (kDebugMode) {
        debugPrint(
          '[ModerationUAT] Transport or parsing error: ${error.runtimeType}',
        );
      }
      return ContentReportResult.failure(
        'Unable to submit your report. Please try again.',
      );
    }
  }
}
