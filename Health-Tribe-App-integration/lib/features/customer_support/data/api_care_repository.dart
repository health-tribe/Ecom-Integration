import 'package:crypto/crypto.dart';
import '../domain/models/care_models.dart';
import 'care_repository.dart';

/// Final Customer Support customer-facing OpenAPI binding (no admin/internal/partner calls).
class ApiCareRepository implements CareRepository {
  ApiCareRepository({
    required this.transport,
    this.uploader,
    this.callbackAdapter,
  });

  final CareTransport transport;
  final CareSignedUploader? uploader;
  final CareCallbackAdapter? callbackAdapter;

  static const base = '/api/v1/support';

  String _id(String value) => Uri.encodeComponent(value);

  @override
  bool get isDemo => false;

  Future<Json> _get(String p, {Json? query}) async =>
      objectOf(await transport.get('$base$p', query: query));

  Future<Json> _post(String p, Json body) async =>
      objectOf(await transport.post('$base$p', body: body));

  @override
  Future<CareCapabilities> capabilities({bool isSafetyUrgent = false}) async {
    final override = callbackAdapter;
    if (override != null) {
      return override.capabilities(isSafetyUrgent: isSafetyUrgent);
    }
    final data = await _get(
      '/customer/human-channels',
      query: {'is_safety_urgent': isSafetyUrgent},
    );
    return CareCapabilities.fromHumanChannelsJson(data);
  }

  @override
  Future<CareBootstrap> bootstrap({bool requireLiveOrders = false}) async {
    final data = await _get(
      '/customer/bootstrap',
      query: {'recent_limit': 10, 'require_live_orders': requireLiveOrders},
    );
    return CareBootstrap.fromJson(data);
  }

  @override
  Future<List<CareContext>> recentOrders() async {
    final b = await bootstrap();
    return b.recentOrders;
  }

  @override
  Future<List<CareContext>> contexts({
    String? domain,
    String? entityType,
  }) async {
    final q = <String, dynamic>{'limit': 25};
    if (domain != null && domain.isNotEmpty) q['domain'] = domain;
    if (entityType != null && entityType.isNotEmpty)
      q['entity_type'] = entityType;
    final data = await _get('/customer/contexts', query: q);
    final rawItems = data['items'];
    if (rawItems is! List) return const [];
    return objectsOf(rawItems)
        .where((row) => (optionalString(row, 'entity_id') ?? '').isNotEmpty)
        .map(CareContext.fromJson)
        .toList(growable: false);
  }

  @override
  Future<List<CareCategory>> categories() async {
    final rows = await transport.get('$base/customer/categories');
    return objectsOf(rows).map(CareCategory.fromJson).toList(growable: false);
  }

  @override
  Future<CareSelfServiceResult> selfServiceCheck(
    String categoryCode,
    List<CareContext> entityLinks,
  ) async {
    final data = await _post('/customer/self-service/check', {
      'category_code': categoryCode,
      'entity_links': entityLinks.map((e) => e.link).toList(growable: false),
    });
    return CareSelfServiceResult.fromJson(data);
  }

  @override
  Future<List<CareTicket>> tickets({int limit = 50, int offset = 0}) async =>
      objectsOf(
        await transport.get(
          '$base/customer/tickets',
          query: {'limit': limit, 'offset': offset},
        ),
      ).map(CareTicket.fromJson).toList(growable: false);

  @override
  Future<CareTicket> ticket(String id) async =>
      CareTicket.fromJson(await _get('/customer/tickets/${_id(id)}'));

  @override
  Future<List<CareMessage>> ticketMessages(String ticketId) async =>
      objectsOf(await transport.get('$base/tickets/${_id(ticketId)}/messages'))
          .where((j) => j['visibility'] == 'CUSTOMER_PUBLIC')
          .map(CareMessage.ticket)
          .toList(growable: false);

  @override
  Future<void> sendTicketMessage(
    String ticketId,
    String body,
    String clientId,
  ) async {
    await _post('/tickets/${_id(ticketId)}/messages', {
      'body': body,
      'client_message_id': clientId,
      'visibility': 'CUSTOMER_PUBLIC',
      'channel': 'APP',
    });
  }

  @override
  Future<CareTicket> createTicket(CareTicketDraft draft) async {
    final evidenceIds = draft.evidence.map((e) => e.id).toList(growable: false);
    final attribution = _extractAuthoritativeAttribution(draft.context);
    return CareTicket.fromJson(
      await _post('/customer/tickets', {
        'category_id': draft.category.id,
        if (draft.subcategoryId != null && draft.subcategoryId!.isNotEmpty)
          'subcategory_id': draft.subcategoryId,
        'domain_category': draft.category.domain,
        'subject': draft.category.label,
        'description': draft.description,
        'source_channel': 'FLUTTER_APP',
        if (draft.category.safety) 'priority': 'P0',
        'idempotency_key': draft.idempotencyKey,
        'entity_links': [if (draft.context != null) draft.context!.link],
        'metadata': {
          'staged_attachment_ids': evidenceIds,
          if (evidenceIds.isNotEmpty) 'evidence_refs': evidenceIds,
          if (draft.formData.isNotEmpty) 'form_data': draft.formData,
          if (attribution.isNotEmpty) 'context_attribution': attribution,
        },
      }),
    );
  }

  static Map<String, dynamic> _extractAuthoritativeAttribution(
    CareContext? context,
  ) {
    if (context == null) return const {};
    const keys = [
      'order_id',
      'order_line_id',
      'product_id',
      'sku_id',
      'payment_id',
      'challenge_id',
      'run_session_id',
      'ticket_id',
      'brand_id',
      'brand_name',
      'partner_id',
      'checkout_session_id',
      'return_id',
    ];
    final out = <String, dynamic>{};
    for (final k in keys) {
      final raw = context.metadata[k];
      if (raw is String && raw.trim().isNotEmpty) {
        out[k] = raw.trim();
      }
    }
    if (!out.containsKey('partner_id') &&
        context.partnerId != null &&
        context.partnerId!.trim().isNotEmpty) {
      out['partner_id'] = context.partnerId!.trim();
    }
    if (!out.containsKey('order_line_id') &&
        context.lineId != null &&
        context.lineId!.trim().isNotEmpty) {
      out['order_line_id'] = context.lineId!.trim();
    }
    return out;
  }

  @override
  Future<CareTicket> resolution(
    CareTicket ticket, {
    required bool accept,
    String? reason,
  }) async {
    final current = await this.ticket(ticket.id);
    if (ticket.rowVersion == null || current.rowVersion != ticket.rowVersion) {
      throw const CareException(
        'Request changed. Refresh before responding.',
        code: 'STALE_VERSION',
        httpStatus: 409,
      );
    }
    return CareTicket.fromJson(
      await _post('/customer/tickets/${_id(ticket.id)}/dispute', {
        'action': accept ? 'CONFIRM_CLOSURE' : 'DISPUTE_REOPEN',
        'expected_row_version': ticket.rowVersion,
        if (reason != null && reason.isNotEmpty) 'reason': reason,
      }),
    );
  }

  @override
  Future<Json> requestCancellation(CareCancelRequestDraft draft) async {
    return _post('/customer/tickets/${_id(draft.ticketId)}/cancel-request', {
      'order_id': draft.orderId,
      if (draft.lineId != null && draft.lineId!.isNotEmpty)
        'line_id': draft.lineId,
      'quantity': draft.quantity,
      'reason': draft.reason,
      'command_key': draft.commandKey,
    });
  }

  @override
  Future<List<CareFeedbackEntry>> getFeedback(String ticketId) async {
    final rows = await transport.get(
      '$base/customer/tickets/${_id(ticketId)}/feedback',
    );
    return objectsOf(
      rows,
    ).map(CareFeedbackEntry.fromJson).toList(growable: false);
  }

  @override
  Future<void> feedback(
    String ticketId,
    int score,
    String idempotencyKey, {
    String? comment,
  }) async {
    if (score < 1 || score > 5) {
      throw const CareException('Select a rating from 1 to 5.');
    }
    await _post('/customer/tickets/${_id(ticketId)}/feedback', {
      'score': score,
      'idempotency_key': idempotencyKey,
      'feedback_category': 'OVERALL',
      'resolved_confirmed': false,
      if (comment != null && comment.isNotEmpty) 'comment': comment,
    });
  }

  @override
  Future<List<CareArticle>> articles(String query) async => objectsOf(
    await transport.get(
      '$base/kb/articles',
      query: {'q': query, 'locale': 'en-IN', 'limit': 20},
    ),
  ).map(CareArticle.fromJson).toList(growable: false);

  @override
  Future<CareArticle> article(String slug) async => CareArticle.fromJson(
    await _get('/kb/articles/${_id(slug)}', query: {'locale': 'en-IN'}),
  );

  @override
  Future<CareChat> startChat(
    String idempotencyKey, {
    CareContext? context,
  }) async {
    final reply = await _post('/customer/chat/sessions', {
      'idempotency_key': idempotencyKey,
      'locale': 'en',
      if (context != null) ...{
        'entry_entity_type': context.entityType,
        'entry_entity_id': context.entityId,
      },
    });
    return CareChat.fromJson(objectOf(reply['session']));
  }

  @override
  Future<CareChat> chat(String id) async =>
      CareChat.fromJson(await _get('/customer/chat/sessions/${_id(id)}'));

  Future<CareChat> _history(CareChat previous, Json session) async {
    final id = requiredString(session, 'id');
    final history = await _get(
      '/customer/chat/sessions/${_id(id)}/history',
      query: {'limit': 200},
    );
    return CareChat.fromJson(
      session,
      messages: objectsOf(history['messages']).map(CareMessage.chat).toList(),
      previousSuggestions: previous.suggestions,
    );
  }

  @override
  Future<CareChat> sendChat(
    CareChat session,
    String text,
    String clientId, {
    String? actionId,
    Map<String, dynamic>? mlKitCandidates,
  }) async {
    final data =
        await _post('/customer/chat/sessions/${_id(session.id)}/messages', {
          'raw_text': text,
          'client_message_id': clientId,
          'expected_row_version': session.rowVersion,
          if (actionId != null) 'selected_quick_action': actionId,
          if (mlKitCandidates != null) 'ml_kit_candidates': mlKitCandidates,
        });
    return _history(session, objectOf(data['session']));
  }

  @override
  Future<CareChat> selectContext(CareChat session, CareContext context) async =>
      _history(
        session,
        await _post('/customer/chat/sessions/${_id(session.id)}/context', {
          'entity_type': context.entityType,
          'entity_id': context.entityId,
          'expected_row_version': session.rowVersion,
        }),
      );

  @override
  Future<CareChat> confirmChat(
    CareChat session, {
    required bool confirmed,
  }) async {
    if (!session.awaitsConfirmation) {
      throw const CareException('No active confirmation.');
    }
    await _post('/customer/chat/sessions/${_id(session.id)}/confirm', {
      'confirmation_nonce': session.confirmationState!['confirmation_nonce'],
      'confirmed': confirmed,
      'expected_row_version': session.rowVersion,
    });
    return chat(session.id);
  }

  @override
  Future<CareTicket> escalateChat(
    CareChat session, {
    required String idempotencyKey,
    String reason = 'Customer requested human support',
  }) async {
    final res = await _post(
      '/customer/chat/sessions/${_id(session.id)}/escalate',
      {'reason': reason, 'idempotency_key': idempotencyKey},
    );
    final ticketId = requiredString(objectOf(res['ticket']), 'id');
    return ticket(ticketId);
  }

  Json _fileBody(CareEvidenceFile f) {
    f.validate();
    return {
      'filename': f.name,
      'mime_type': f.mimeType,
      'size_bytes': f.bytes.length,
      'sha256': sha256.convert(f.bytes).toString(),
      'visibility': 'CUSTOMER_PUBLIC',
    };
  }

  @override
  Future<CareEvidence> stageEvidence(CareEvidenceFile file) async {
    final up = uploader;
    if (up == null) {
      throw const CareException('Evidence upload is not configured.');
    }
    final data = await _post(
      '/customer/attachments/staging/upload-url',
      _fileBody(file),
    );
    final staged = CareEvidence.fromJson(objectOf(data['staged']));
    await up.upload(objectOf(data['upload']), file);
    return CareEvidence.fromJson(
      await _post(
        '/customer/attachments/staging/${_id(staged.id)}/confirm',
        {},
      ),
    );
  }

  @override
  Future<CareEvidence> attachEvidence(
    String ticketId,
    CareEvidenceFile file,
  ) async {
    final up = uploader;
    if (up == null) {
      throw const CareException('Evidence upload is not configured.');
    }
    final data = await _post(
      '/tickets/${_id(ticketId)}/attachments/upload-url',
      _fileBody(file),
    );
    final a = CareEvidence.fromJson(objectOf(data['attachment']));
    await up.upload(objectOf(data['upload']), file);
    return CareEvidence.fromJson(
      await _post(
        '/tickets/${_id(ticketId)}/attachments/${_id(a.id)}/confirm',
        {},
      ),
    );
  }

  @override
  Future<String> evidenceDownloadUrl(
    String ticketId,
    String attachmentId,
  ) async {
    final data = await _get(
      '/tickets/${_id(ticketId)}/attachments/${_id(attachmentId)}/download-url',
      query: {'ttl_seconds': 120},
    );
    return requiredString(data, 'download_url');
  }

  @override
  Future<Json> requestLiveAgentChat({
    String? chatSessionId,
    String? ticketId,
    String reason = 'Customer requested live agent',
    bool isSafetyUrgent = false,
  }) async {
    return _post('/customer/live-agent-chat/sessions', {
      if (chatSessionId != null && chatSessionId.isNotEmpty)
        'chat_session_id': chatSessionId,
      if (ticketId != null && ticketId.isNotEmpty) 'ticket_id': ticketId,
      'reason': reason,
      'is_safety_urgent': isSafetyUrgent,
    });
  }

  @override
  Future<CareCallback> requestCallback(CareCallbackDraft draft) async {
    if (!draft.consent) {
      throw const CareException('Please confirm your consent to be contacted.');
    }
    final override = callbackAdapter;
    if (override != null) {
      if (!(await override.capabilities(
        isSafetyUrgent: draft.isSafetyUrgent,
      )).callbackEnabled) {
        throw const CareException('Callback service is currently unavailable.');
      }
      return override.request(draft);
    }
    final caps = await capabilities(isSafetyUrgent: draft.isSafetyUrgent);
    if (!caps.callbackEnabled && !draft.isSafetyUrgent) {
      throw const CareException('Callback service is currently unavailable.');
    }
    var chosenSlotId = draft.slotId;
    var startIso = draft.windowStartIso;
    var endIso = draft.windowEndIso;
    if (chosenSlotId == null && (startIso == null || endIso == null)) {
      final pool = draft.preference == CallbackPreference.anyTime
          ? caps.anyAvailableOptions
          : caps.eligibleSlots
                .where((s) => s.slotCode == draft.preference.slotCode)
                .toList();
      final avail = pool.where((s) => s.available).firstOrNull;
      if (avail != null) {
        chosenSlotId = avail.slotId;
        startIso = avail.startIso;
        endIso = avail.endIso;
      } else if (!draft.isSafetyUrgent && caps.eligibleSlots.isNotEmpty) {
        throw const CareException(
          'No eligible callback windows are available for your selection. Choose another date or time.',
        );
      } else if (draft.isSafetyUrgent) {
        // Urgent P0 safety intake proceeds unblocked even if no normal slot is open.
        startIso = null;
        endIso = null;
      } else {
        final fallback = draft.preference.toIsoWindow();
        startIso = fallback.$1;
        endIso = fallback.$2;
      }
    }
    final res = await _post('/customer/callbacks', {
      'contact_ref': draft.contact.reference,
      'contact_masked_hint': draft.contact.maskedNumber,
      'explicit_consent_confirmed': draft.consent,
      if (chosenSlotId != null) 'preferred_slot_id': chosenSlotId,
      if (startIso != null) 'preferred_window_start': startIso,
      if (endIso != null) 'preferred_window_end': endIso,
      'customer_timezone': draft.timezone,
      if (draft.ticketId != null && draft.ticketId!.isNotEmpty)
        'ticket_id': draft.ticketId,
      if (draft.chatId != null && draft.chatId!.isNotEmpty)
        'chat_session_id': draft.chatId,
      'domain_category': draft.domainCategory,
      'priority': draft.priority,
      'is_safety_urgent': draft.isSafetyUrgent,
      if (draft.details.trim().isNotEmpty)
        'issue_summary': draft.details.trim(),
      'idempotency_key': draft.idempotencyKey,
    });
    return CareCallback.fromJson(objectOf(res['callback']));
  }

  @override
  Future<List<CareCallback>> callbacks() async {
    final override = callbackAdapter;
    if (override != null) return override.list();
    final data = await _get('/customer/callbacks', query: {'limit': 50});
    final items = data['items'];
    if (items is! List) return const [];
    return objectsOf(items).map(CareCallback.fromJson).toList(growable: false);
  }

  @override
  Future<CareCallback> callback(String id) async {
    final override = callbackAdapter;
    if (override != null) return override.get(id);
    return CareCallback.fromJson(await _get('/customer/callbacks/${_id(id)}'));
  }

  @override
  Future<CareCallback> rescheduleCallback(
    CareCallback callback, {
    required CallbackPreference preference,
    CareCallbackSlot? slot,
    String? reason,
  }) async {
    final override = callbackAdapter;
    if (override != null) {
      return override.reschedule(
        callback,
        preference: preference,
        slot: slot,
        reason: reason,
      );
    }
    var chosenSlot = slot;
    if (chosenSlot == null) {
      final caps = await capabilities();
      final pool = preference == CallbackPreference.anyTime
          ? caps.anyAvailableOptions
          : caps.eligibleSlots.where((s) => s.slotCode == preference.slotCode);
      chosenSlot = pool.where((s) => s.available).firstOrNull;
      if (chosenSlot == null && caps.eligibleSlots.isNotEmpty) {
        throw const CareException(
          'No eligible callback windows are available for this selection.',
        );
      }
    }
    final (startIso, endIso) = chosenSlot != null
        ? (chosenSlot.startIso, chosenSlot.endIso)
        : preference.toIsoWindow();
    final res = await _post(
      '/customer/callbacks/${_id(callback.id)}/reschedule',
      {
        if (chosenSlot != null) 'preferred_slot_id': chosenSlot.slotId,
        'preferred_window_start': startIso,
        'preferred_window_end': endIso,
        'customer_timezone': callback.timezone,
        'expected_row_version': callback.rowVersion,
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      },
    );
    return CareCallback.fromJson(res);
  }

  @override
  Future<CareCallback> cancelCallback(
    CareCallback callback, {
    String reason = 'Cancelled by customer',
  }) async {
    final override = callbackAdapter;
    if (override != null) {
      return override.cancel(callback, reason: reason);
    }
    final res = await _post('/customer/callbacks/${_id(callback.id)}/cancel', {
      'expected_row_version': callback.rowVersion,
      'reason': reason.trim().isEmpty ? 'Cancelled by customer' : reason.trim(),
    });
    return CareCallback.fromJson(res);
  }

  @override
  Future<CareDeepLinkResolution> resolveDeepLink(String token) async =>
      CareDeepLinkResolution.fromJson(
        await _get('/notifications/deep-link/${_id(token)}'),
      );
}
