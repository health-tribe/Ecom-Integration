import '../domain/models/care_models.dart';

/// All operations must execute under the authenticated host account.
abstract interface class CareRepository {
  bool get isDemo;
  Future<CareCapabilities> capabilities({bool isSafetyUrgent = false});
  Future<CareBootstrap> bootstrap({bool requireLiveOrders = false});
  Future<List<CareContext>> contexts({String? domain, String? entityType});
  Future<List<CareContext>> recentOrders();
  Future<List<CareCategory>> categories();
  Future<CareSelfServiceResult> selfServiceCheck(
    String categoryCode,
    List<CareContext> entityLinks,
  );
  Future<List<CareTicket>> tickets({int limit = 50, int offset = 0});
  Future<CareTicket> ticket(String id);
  Future<List<CareMessage>> ticketMessages(String ticketId);
  Future<void> sendTicketMessage(String ticketId, String body, String clientId);
  Future<CareTicket> createTicket(CareTicketDraft draft);
  Future<CareTicket> resolution(
    CareTicket ticket, {
    required bool accept,
    String? reason,
  });
  Future<Json> requestCancellation(CareCancelRequestDraft draft);
  Future<List<CareFeedbackEntry>> getFeedback(String ticketId);
  Future<void> feedback(
    String ticketId,
    int score,
    String idempotencyKey, {
    String? comment,
  });
  Future<List<CareArticle>> articles(String query);
  Future<CareArticle> article(String slug);
  Future<CareChat> startChat(String idempotencyKey, {CareContext? context});
  Future<CareChat> chat(String id);
  Future<CareChat> sendChat(
    CareChat session,
    String text,
    String clientId, {
    String? actionId,
    Map<String, dynamic>? mlKitCandidates,
  });
  Future<CareChat> selectContext(CareChat session, CareContext context);
  Future<CareChat> confirmChat(CareChat session, {required bool confirmed});
  Future<CareTicket> escalateChat(
    CareChat session, {
    required String idempotencyKey,
    String reason = 'Customer requested human support',
  });
  Future<CareEvidence> stageEvidence(CareEvidenceFile file);
  Future<CareEvidence> attachEvidence(String ticketId, CareEvidenceFile file);
  Future<String> evidenceDownloadUrl(String ticketId, String attachmentId);
  Future<Json> requestLiveAgentChat({
    String? chatSessionId,
    String? ticketId,
    String reason = 'Customer requested live agent',
    bool isSafetyUrgent = false,
  });
  Future<CareCallback> requestCallback(CareCallbackDraft draft);
  Future<List<CareCallback>> callbacks();
  Future<CareCallback> callback(String id);
  Future<CareCallback> rescheduleCallback(
    CareCallback callback, {
    required CallbackPreference preference,
    CareCallbackSlot? slot,
    String? reason,
  });
  Future<CareCallback> cancelCallback(
    CareCallback callback, {
    String reason = 'Cancelled by customer',
  });
  Future<CareDeepLinkResolution> resolveDeepLink(String token);
}

/// Optional adapter hook if tests override callback transport independently.
abstract interface class CareCallbackAdapter {
  Future<CareCapabilities> capabilities({bool isSafetyUrgent = false});
  Future<CareCallback> request(CareCallbackDraft draft);
  Future<List<CareCallback>> list();
  Future<CareCallback> get(String id);
  Future<CareCallback> reschedule(
    CareCallback callback, {
    required CallbackPreference preference,
    CareCallbackSlot? slot,
    String? reason,
  });
  Future<CareCallback> cancel(
    CareCallback callback, {
    String reason = 'Cancelled by customer',
  });
}

/// Authenticated host transport. Must preserve response status errors, avoid
/// persistent caching and never trust customer IDs supplied by UI.
abstract interface class CareTransport {
  Future<Object?> get(String path, {Json? query});
  Future<Object?> post(String path, {Json? body});
}

/// Signed upload transport must NOT use the authenticated API client's bearer
/// token. Restrict to approved storage origins and exact signed headers/method.
abstract interface class CareSignedUploader {
  Future<void> upload(Json signedContract, CareEvidenceFile file);
}

/// Account-scoped durable draft cache for safe idempotent retry.
abstract interface class CareDraftPersistence {
  Future<Json?> readDraft(String accountId);
  Future<void> saveDraft(String accountId, Json draft);
  Future<void> clearDraft(String accountId);
}

/// Enforces session epoch verification before and after every network call.
class ScopedCareTransport implements CareTransport {
  ScopedCareTransport(this.inner, this.scope, this.readScope);

  final CareTransport inner;
  final CareScope scope;
  final CareScope? Function() readScope;

  void _guard() {
    if (readScope() != scope) {
      throw const CareException(
        'Your account session has ended.',
        code: 'SESSION_CHANGED',
        httpStatus: 401,
      );
    }
  }

  @override
  Future<Object?> get(String path, {Json? query}) async {
    _guard();
    final result = await inner.get(path, query: query);
    _guard();
    return result;
  }

  @override
  Future<Object?> post(String path, {Json? body}) async {
    _guard();
    final result = await inner.post(path, body: body);
    _guard();
    return result;
  }
}

class ScopedCareUploader implements CareSignedUploader {
  ScopedCareUploader(this.inner, this.scope, this.readScope);

  final CareSignedUploader inner;
  final CareScope scope;
  final CareScope? Function() readScope;

  @override
  Future<void> upload(Json signedContract, CareEvidenceFile file) async {
    if (readScope() != scope) {
      throw const CareException(
        'Your account session has ended.',
        code: 'SESSION_CHANGED',
        httpStatus: 401,
      );
    }
    await inner.upload(signedContract, file);
    if (readScope() != scope) {
      throw const CareException(
        'Your account session has ended.',
        code: 'SESSION_CHANGED',
        httpStatus: 401,
      );
    }
  }
}
