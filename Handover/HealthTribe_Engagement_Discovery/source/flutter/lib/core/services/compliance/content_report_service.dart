import 'package:flutter/foundation.dart';

enum ContentReportReason {
  harassment('Harassment'),
  bullying('Bullying'),
  hateSpeech('Hate Speech'),
  spam('Spam'),
  misinformation('Misinformation'),
  impersonation('Impersonation'),
  privacyViolation('Privacy Violation');

  final String label;
  const ContentReportReason(this.label);
}

enum ContentReportType {
  storyPost('Community Post'),
  comment('Comment'),
  userProfile('User Profile'),
  boardMemory('Board Memory'),
  transformation('Shared Progress');

  final String label;
  const ContentReportType(this.label);
}

class ContentReportRequest {
  final String reportedUserId;
  final String? contentId;
  final ContentReportType contentType;
  final ContentReportReason reason;
  final String? details;
  final DateTime timestamp;
  final String? clientRequestId;

  ContentReportRequest({
    required this.reportedUserId,
    this.contentId,
    required this.contentType,
    required this.reason,
    this.clientRequestId,
    this.details,
    DateTime? timestamp,
  }) : timestamp = timestamp ?? DateTime.now().toUtc();

  Map<String, dynamic> toJson() => {
    'reported_user_id': reportedUserId,
    'content_id': contentId,
    'content_type': contentType.name,
    'reason': reason.name,
    'reason_label': reason.label,
    'details': details,
    'client_request_id': clientRequestId,
    'timestamp': timestamp.toIso8601String(),
  };
}

class ContentReportResult {
  final bool success;
  final String? reportId;
  final String? message;
  final String? errorMessage;
  final bool isServerConfirmed;

  const ContentReportResult({
    required this.success,
    this.reportId,
    this.message,
    this.errorMessage,
    this.isServerConfirmed = false,
  });

  factory ContentReportResult.success({
    required String reportId,
    String? message,
    bool isServerConfirmed = false,
  }) {
    return ContentReportResult(
      success: true,
      reportId: reportId,
      message:
          message ??
          'Report submitted. Our moderation team reviews all reports within 24 hours.',
      isServerConfirmed: isServerConfirmed,
    );
  }

  factory ContentReportResult.failure(String errorMessage) {
    return ContentReportResult(
      success: false,
      errorMessage: errorMessage,
      isServerConfirmed: false,
    );
  }
}

/// Service interface for reporting user-generated content or users.
abstract class IContentReportService {
  Future<ContentReportResult> submitReport(ContentReportRequest request);
}

/// Replaceable Mock / Client-side implementation of [IContentReportService].
///
/// NOTE: Until the backend moderation API is available, this logs the report
/// to an in-memory client audit trail and returns a validated mock success response.
/// Never represent this as verified server-side intake.
class MockContentReportService implements IContentReportService {
  final List<ContentReportRequest> _submittedReports = [];

  List<ContentReportRequest> get submittedReports =>
      List.unmodifiable(_submittedReports);

  @override
  Future<ContentReportResult> submitReport(ContentReportRequest request) async {
    // Validate required fields
    if (request.reportedUserId.trim().isEmpty) {
      return ContentReportResult.failure('Reported user ID cannot be empty.');
    }

    if (request.details != null && request.details!.length > 500) {
      return ContentReportResult.failure(
        'Details must not exceed 500 characters.',
      );
    }

    // Simulate standard network roundtrip latency
    await Future.delayed(const Duration(milliseconds: 400));

    final reportId =
        'rep_${DateTime.now().millisecondsSinceEpoch}_${request.reason.name}';
    _submittedReports.add(request);

    debugPrint(
      '[Compliance][MockContentReportService] Report $reportId recorded locally: '
      'type=${request.contentType.name}, reason=${request.reason.label}, '
      'user=${request.reportedUserId}, content=${request.contentId}. '
      '(Note: Backend moderation API pending; not sent to server).',
    );

    return ContentReportResult.success(
      reportId: reportId,
      isServerConfirmed: false,
    );
  }
}
