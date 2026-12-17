import 'package:uuid/uuid.dart';
import '../domain/models/care_models.dart';
import 'care_repository.dart';

/// In-memory, synthetic-only repository. NEVER use as a fallback for API errors.
class DemoCareRepository implements CareRepository {
  DemoCareRepository();

  static const _uuid = Uuid();
  static const orders = [
    CareContext(
      entityType: 'ORDER',
      entityId: 'demo-order-1',
      label: 'Everyday sipper · #HT10248',
      status: 'ORDER PLACED',
    ),
    CareContext(
      entityType: 'ORDER',
      entityId: 'demo-order-2',
      label: 'Purefuel whey · #HT10186',
      status: 'DELIVERED',
    ),
  ];

  static const _extraContexts = [
    ...orders,
    CareContext(
      entityType: 'WALLET',
      entityId: 'demo-wallet-1',
      label: 'Health Tribe Wallet · 500 COINS',
      status: 'ACTIVE',
    ),
    CareContext(
      entityType: 'PAYMENT',
      entityId: 'demo-pay-1',
      label: 'UPI Payment · #PAY-8812',
      status: 'CAPTURED',
    ),
    CareContext(
      entityType: 'CHALLENGE',
      entityId: 'demo-chal-1',
      label: '30-Day Step Challenge',
      status: 'IN_PROGRESS',
    ),
  ];

  static const _categories = [
    CareCategory(
      id: 'demo-damaged',
      code: 'DAMAGED',
      label: 'Item damaged or defective',
      domain: 'PRODUCT',
      evidenceRequired: true,
      formFields: [
        CareFormField(
          key: 'damage_type',
          label: 'Type of damage',
          fieldType: 'SELECT',
          required: true,
          options: ['Broken seal', 'Leaked', 'Cracked container'],
        ),
      ],
    ),
    CareCategory(
      id: 'demo-missing',
      code: 'WRONG_MISSING',
      label: 'Wrong or missing item',
      domain: 'COMMERCE',
    ),
    CareCategory(
      id: 'demo-delivery',
      code: 'DELIVERY',
      label: 'Delivered but not received',
      domain: 'DELIVERY',
    ),
    CareCategory(
      id: 'demo-payment',
      code: 'PAYMENT',
      label: 'Payment or refund issue',
      domain: 'PAYMENTS',
    ),
    CareCategory(
      id: 'demo-safety',
      code: 'FOOD_SAFETY',
      label: 'Food safety / expired product',
      domain: 'FOOD_SAFETY',
      isSafetyCritical: true,
    ),
    CareCategory(
      id: 'demo-reward',
      code: 'REWARD',
      label: 'Rewards or challenge issue',
      domain: 'REWARDS',
    ),
    CareCategory(
      id: 'demo-other',
      code: 'OTHER',
      label: 'Other issue',
      domain: 'GENERAL',
    ),
  ];

  final Map<String, CareTicket> _tickets = {};
  final Map<String, CareTicket> _ticketKeys = {};
  final Map<String, List<CareMessage>> _messages = {};
  final Map<String, CareChat> _chats = {};
  final Map<String, CareChat> _chatKeys = {};
  final Map<String, CareCallback> _callbacks = {};
  final Map<String, CareCallback> _callbackKeys = {};
  final Map<String, CareFeedbackEntry> _feedback = {};
  final Set<String> _sent = {};

  @override
  bool get isDemo => true;

  @override
  Future<CareCapabilities> capabilities({bool isSafetyUrgent = false}) async {
    final nextDay = _nextWorkingDayIso();
    return CareCapabilities(
      callbackEnabled: true,
      callbackOperatingTimezone: 'Asia/Kolkata',
      callbackOpeningTime: '09:00',
      callbackClosingTime: '18:00',
      nextWorkingDayIso: nextDay,
      eligibleSlots: [
        CareCallbackSlot(
          slotId: '$nextDay:09_12',
          slotCode: '09_12',
          label: '9 AM–12 PM',
          dateLocal: nextDay,
          startLocal: '09:00',
          endLocal: '12:00',
          startIso: CallbackPreference.morning.toIsoWindow().$1,
          endIso: CallbackPreference.morning.toIsoWindow().$2,
          capacity: 20,
          remainingCapacity: 20,
          available: true,
        ),
        CareCallbackSlot(
          slotId: '$nextDay:12_15',
          slotCode: '12_15',
          label: '12 PM–3 PM',
          dateLocal: nextDay,
          startLocal: '12:00',
          endLocal: '15:00',
          startIso: CallbackPreference.afternoon.toIsoWindow().$1,
          endIso: CallbackPreference.afternoon.toIsoWindow().$2,
          capacity: 20,
          remainingCapacity: 20,
          available: true,
        ),
        CareCallbackSlot(
          slotId: '$nextDay:15_18',
          slotCode: '15_18',
          label: '3 PM–6 PM',
          dateLocal: nextDay,
          startLocal: '15:00',
          endLocal: '18:00',
          startIso: CallbackPreference.evening.toIsoWindow().$1,
          endIso: CallbackPreference.evening.toIsoWindow().$2,
          capacity: 20,
          remainingCapacity: 20,
          available: true,
        ),
      ],
      anyAvailableOptions: [
        CareCallbackSlot(
          slotId: '$nextDay:ANY_AVAILABLE',
          slotCode: 'ANY_AVAILABLE',
          label: 'Any available window',
          dateLocal: nextDay,
          startLocal: '09:00',
          endLocal: '18:00',
          startIso: CallbackPreference.anyTime.toIsoWindow().$1,
          endIso: CallbackPreference.anyTime.toIsoWindow().$2,
          available: true,
          advisoryOnly: true,
          isSchedulingSlot: false,
        ),
      ],
      liveAgentEnabled: false,
      liveAgentAvailable: false,
    );
  }

  static String _nextWorkingDayIso() {
    final istNow = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    var d = DateTime.utc(istNow.year, istNow.month, istNow.day + 1);
    while (d.weekday == DateTime.saturday || d.weekday == DateTime.sunday) {
      d = d.add(const Duration(days: 1));
    }
    return d.toIso8601String().split('T').first;
  }

  @override
  Future<CareBootstrap> bootstrap({bool requireLiveOrders = false}) async =>
      CareBootstrap(
        orderContextAvailable: true,
        orderlessIntakeSupported: true,
        activeTicketCount: _tickets.values.where((t) => !t.resolved).length,
        recentOrders: orders,
      );

  @override
  Future<List<CareContext>> contexts({
    String? domain,
    String? entityType,
  }) async {
    return _extraContexts
        .where((c) => entityType == null || c.entityType == entityType)
        .toList(growable: false);
  }

  @override
  Future<List<CareContext>> recentOrders() async => orders;

  @override
  Future<List<CareCategory>> categories() async => _categories;

  @override
  Future<CareSelfServiceResult> selfServiceCheck(
    String categoryCode,
    List<CareContext> entityLinks,
  ) async {
    final matching = _tickets.values
        .where(
          (t) =>
              !t.resolved &&
              entityLinks.any((l) => t.context?.entityId == l.entityId),
        )
        .map((t) => {'id': t.id, 'ticket_number': t.number, 'status': t.status})
        .toList(growable: false);
    return CareSelfServiceResult(
      categoryCode: categoryCode,
      safetyBypassed: categoryCode == 'FOOD_SAFETY',
      selfServiceEligible: entityLinks.isNotEmpty && matching.isEmpty,
      advisoryMessage: matching.isNotEmpty
          ? 'You already have an open request for this item.'
          : 'You can track status in chat or submit a request.',
      activeMatchingTickets: matching,
    );
  }

  @override
  Future<List<CareTicket>> tickets({int limit = 50, int offset = 0}) async =>
      _tickets.values.toList().reversed.skip(offset).take(limit).toList();

  @override
  Future<CareTicket> ticket(String id) async =>
      _tickets[id] ?? (throw const CareException('Request not found.'));

  @override
  Future<List<CareMessage>> ticketMessages(String ticketId) async {
    await ticket(ticketId);
    return List.of(_messages[ticketId] ?? []);
  }

  @override
  Future<void> sendTicketMessage(
    String ticketId,
    String body,
    String clientId,
  ) async {
    await ticket(ticketId);
    if (!_sent.add('$ticketId:$clientId')) return;
    (_messages[ticketId] ??= []).add(
      CareMessage(id: _uuid.v4(), text: body, fromCustomer: true),
    );
  }

  @override
  Future<CareTicket> createTicket(CareTicketDraft draft) async {
    final old = _ticketKeys[draft.idempotencyKey];
    if (old != null) return old;
    if (draft.description.trim().isEmpty) {
      throw const CareException('Describe your issue.');
    }
    final t = CareTicket(
      id: _uuid.v4(),
      number: 'DEMO-${1001 + _tickets.length}',
      subject: draft.category.label,
      status: 'NEW',
      statusLabel: 'Received',
      domain: draft.category.domain,
      updatedAt: DateTime.now().toUtc().toIso8601String(),
      priority: draft.category.safety ? 'P0' : 'P2',
      rowVersion: 1,
      context: draft.context,
      entityLinks: draft.context != null ? [draft.context!] : const [],
    );
    _tickets[t.id] = t;
    _ticketKeys[draft.idempotencyKey] = t;
    _messages[t.id] = [
      CareMessage(id: _uuid.v4(), text: draft.description, fromCustomer: true),
    ];
    return t;
  }

  /// Test/demo operator only; absent from the real API repository and UI.
  void demoResolve(String id) {
    final t = _tickets[id];
    if (t != null) _tickets[id] = t.withStatus('RESOLVED', 'Resolved');
  }

  @override
  Future<CareTicket> resolution(
    CareTicket t, {
    required bool accept,
    String? reason,
  }) async {
    final current = await ticket(t.id);
    if (!current.resolved || current.rowVersion != t.rowVersion) {
      throw const CareException('Refresh the request.');
    }
    final next = current.withStatus(
      accept ? 'CLOSED' : 'IN_PROGRESS',
      accept ? 'Closed' : 'Reopened',
    );
    _tickets[t.id] = next;
    return next;
  }

  @override
  Future<Json> requestCancellation(CareCancelRequestDraft draft) async {
    await ticket(draft.ticketId);
    return {
      'id': _uuid.v4(),
      'ticket_id': draft.ticketId,
      'action_type': 'CANCEL_ORDER',
      'execution_state': 'PROPOSED',
    };
  }

  @override
  Future<List<CareFeedbackEntry>> getFeedback(String ticketId) async {
    final existing = _feedback[ticketId];
    return existing == null ? const [] : [existing];
  }

  @override
  Future<void> feedback(
    String ticketId,
    int score,
    String idempotencyKey, {
    String? comment,
  }) async {
    final t = await ticket(ticketId);
    if (!t.resolved || score < 1 || score > 5) {
      throw const CareException('Feedback is not available.');
    }
    _feedback[ticketId] = CareFeedbackEntry(
      id: _uuid.v4(),
      score: score,
      comment: comment,
    );
  }

  static const _articles = [
    CareArticle(
      'tracking',
      'Where can I track my order?',
      'View order status from My orders.',
      'Open My orders and select the order. If the status is unavailable, raise a support request.',
    ),
    CareArticle(
      'callback',
      'How do I request a callback?',
      'Request a call through Talk to Human.',
      'Choose a preferred time and confirm contact consent. Your preference is not a confirmed appointment.',
    ),
  ];

  @override
  Future<List<CareArticle>> articles(String q) async => _articles
      .where(
        (a) =>
            '${a.title} ${a.summary}'.toLowerCase().contains(q.toLowerCase()),
      )
      .toList();

  @override
  Future<CareArticle> article(String slug) async => _articles.firstWhere(
    (a) => a.slug == slug,
    orElse: () => throw const CareException('Article not found.'),
  );

  List<CareQuickAction> _actions(CareContext? c) => [
    if (c != null)
      const CareQuickAction(
        id: 'order.status',
        label: 'Track my order',
        availability: 'AVAILABLE',
      ),
    const CareQuickAction(
      id: 'wallet.status',
      label: 'Check wallet & coins',
      availability: 'AVAILABLE',
    ),
  ];

  @override
  Future<CareChat> startChat(String key, {CareContext? context}) async {
    if (_chatKeys.containsKey(key)) return _chatKeys[key]!;
    final c = CareChat(
      id: _uuid.v4(),
      rowVersion: 1,
      context: context,
      suggestions: orders,
      actions: _actions(context),
    );
    _chats[c.id] = c;
    _chatKeys[key] = c;
    return c;
  }

  @override
  Future<CareChat> chat(String id) async =>
      _chats[id] ?? (throw const CareException('Conversation not found.'));

  @override
  Future<CareChat> sendChat(
    CareChat session,
    String text,
    String clientId, {
    String? actionId,
    Map<String, dynamic>? mlKitCandidates,
  }) async {
    final current = await chat(session.id);
    if (!_sent.add('${session.id}:$clientId')) return current;
    final isSafety = RegExp(
      r'food safety|contaminat|expired|poison',
      caseSensitive: false,
    ).hasMatch(text);
    final isOrder =
        actionId == 'order.status' ||
        RegExp(r'order|deliver|track', caseSensitive: false).hasMatch(text);
    final response = isSafety
        ? 'Please stop using the product if you suspect it is unsafe. Submit a safety concern now.'
        : isOrder && current.context != null
        ? 'Demo status: ${current.context!.status ?? 'Status unavailable'}. Courier details are not available.'
        : isOrder
        ? 'Which order do you need help with?'
        : 'I can help you submit a request. Choose a relevant action or describe your concern.';
    final next = CareChat(
      id: current.id,
      rowVersion: current.rowVersion + 1,
      context: current.context,
      suggestions: orders,
      actions: _actions(current.context),
      messages: [
        ...current.messages,
        CareMessage(id: clientId, text: text, fromCustomer: true),
        CareMessage(
          id: _uuid.v4(),
          text: response,
          fromCustomer: false,
          responseType: isSafety ? 'SAFETY_ESCALATION' : null,
        ),
      ],
    );
    _chats[next.id] = next;
    return next;
  }

  @override
  Future<CareChat> selectContext(CareChat session, CareContext context) async {
    final current = await chat(session.id);
    final next = CareChat(
      id: current.id,
      rowVersion: current.rowVersion + 1,
      context: context,
      suggestions: orders,
      actions: _actions(context),
      messages: current.messages,
    );
    _chats[next.id] = next;
    return next;
  }

  @override
  Future<CareChat> confirmChat(
    CareChat session, {
    required bool confirmed,
  }) async =>
      throw const CareException('No live consequential actions in demo mode.');

  @override
  Future<CareTicket> escalateChat(
    CareChat session, {
    required String idempotencyKey,
    String reason = 'Customer requested human support',
  }) async {
    final cat = _categories.firstWhere((c) => c.code == 'OTHER');
    return createTicket(
      CareTicketDraft(
        category: cat,
        description: reason,
        idempotencyKey: idempotencyKey,
        context: session.context,
      ),
    );
  }

  @override
  Future<CareEvidence> stageEvidence(CareEvidenceFile file) async {
    file.validate();
    return CareEvidence(
      _uuid.v4(),
      file.name,
      'QUARANTINED',
      mimeType: file.mimeType,
      sizeBytes: file.bytes.length,
    );
  }

  @override
  Future<CareEvidence> attachEvidence(
    String ticketId,
    CareEvidenceFile file,
  ) async {
    await ticket(ticketId);
    return stageEvidence(file);
  }

  @override
  Future<String> evidenceDownloadUrl(
    String ticketId,
    String attachmentId,
  ) async => throw const CareException(
    'Attachment download requires backend CLEAN verification.',
  );

  @override
  Future<Json> requestLiveAgentChat({
    String? chatSessionId,
    String? ticketId,
    String reason = 'Customer requested live agent',
    bool isSafetyUrgent = false,
  }) async => {
    'channel_type': 'LIVE_AGENT_CHAT',
    'status': 'DISABLED',
    'immediate_connection_available': false,
    'context_preserved': true,
    'chat_session_id': chatSessionId,
    'ticket_id': ticketId,
    'recommended_channel': 'CALLBACK_REQUEST',
    'callback_enabled': true,
  };

  @override
  Future<CareCallback> requestCallback(CareCallbackDraft draft) async {
    if (!draft.consent) {
      throw const CareException('Contact consent is required.');
    }
    final old = _callbackKeys[draft.idempotencyKey];
    if (old != null) return old;
    final (startIso, endIso) =
        (draft.windowStartIso != null && draft.windowEndIso != null)
        ? (draft.windowStartIso!, draft.windowEndIso!)
        : draft.preference.toIsoWindow();
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final c = CareCallback(
      id: _uuid.v4(),
      reference: 'DEMO-CB-${1001 + _callbacks.length}',
      status: 'REQUESTED',
      statusLabel: 'Awaiting follow-up',
      preference: draft.preference,
      maskedContact: draft.contact.maskedNumber,
      contactRef: draft.contact.reference,
      timezone: draft.timezone,
      ticketId: draft.ticketId,
      chatSessionId: draft.chatId,
      preferredWindowStart: startIso,
      preferredWindowEnd: endIso,
      preferredSlotId: draft.slotId,
      preferredSlotCode: draft.preference.slotCode,
      preferredWindowIsAdvisory: true,
      explicitConsentConfirmed: draft.consent,
      rowVersion: 1,
      history: [
        CareCallbackHistoryEntry(
          id: _uuid.v4(),
          eventType: 'CREATED',
          toStatus: 'REQUESTED',
          occurredAt: nowIso,
        ),
      ],
    );
    _callbacks[c.id] = c;
    _callbackKeys[draft.idempotencyKey] = c;
    return c;
  }

  @override
  Future<List<CareCallback>> callbacks() async =>
      _callbacks.values.toList().reversed.toList();

  @override
  Future<CareCallback> callback(String id) async =>
      _callbacks[id] ??
      (throw const CareException('Callback request not found.'));

  @override
  Future<CareCallback> rescheduleCallback(
    CareCallback cb, {
    required CallbackPreference preference,
    CareCallbackSlot? slot,
    String? reason,
  }) async {
    final existing = await callback(cb.id);
    if (!existing.canModify || existing.rowVersion != cb.rowVersion) {
      throw const CareException(
        'Callback changed. Refresh first.',
        code: 'STALE_VERSION',
      );
    }
    final (startIso, endIso) = slot != null
        ? (slot.startIso, slot.endIso)
        : preference.toIsoWindow();
    final updated = CareCallback(
      id: existing.id,
      reference: existing.reference,
      status: existing.status,
      statusLabel: existing.statusLabel,
      preference: slot?.asPreference ?? preference,
      maskedContact: existing.maskedContact,
      contactRef: existing.contactRef,
      timezone: existing.timezone,
      ticketId: existing.ticketId,
      chatSessionId: existing.chatSessionId,
      preferredWindowStart: startIso,
      preferredWindowEnd: endIso,
      preferredSlotId: slot?.slotId,
      preferredSlotCode: slot?.slotCode,
      preferredWindowIsAdvisory: true,
      rowVersion: existing.rowVersion + 1,
      history: [
        ...existing.history,
        CareCallbackHistoryEntry(
          id: _uuid.v4(),
          eventType: 'RESCHEDULED',
          fromStatus: existing.status,
          toStatus: existing.status,
          notesSanitized: reason,
          occurredAt: DateTime.now().toUtc().toIso8601String(),
        ),
      ],
    );
    _callbacks[cb.id] = updated;
    return updated;
  }

  @override
  Future<CareCallback> cancelCallback(
    CareCallback cb, {
    String reason = 'Cancelled by customer',
  }) async {
    final existing = await callback(cb.id);
    if (!existing.canModify || existing.rowVersion != cb.rowVersion) {
      throw const CareException(
        'Callback changed. Refresh first.',
        code: 'STALE_VERSION',
      );
    }
    final updated = CareCallback(
      id: existing.id,
      reference: existing.reference,
      status: 'CANCELLED',
      statusLabel: 'Cancelled',
      preference: existing.preference,
      maskedContact: existing.maskedContact,
      contactRef: existing.contactRef,
      timezone: existing.timezone,
      ticketId: existing.ticketId,
      chatSessionId: existing.chatSessionId,
      preferredWindowStart: existing.preferredWindowStart,
      preferredWindowEnd: existing.preferredWindowEnd,
      rowVersion: existing.rowVersion + 1,
      cancelReason: reason,
      history: [
        ...existing.history,
        CareCallbackHistoryEntry(
          id: _uuid.v4(),
          eventType: 'CANCELLED',
          fromStatus: existing.status,
          toStatus: 'CANCELLED',
          notesSanitized: reason,
          occurredAt: DateTime.now().toUtc().toIso8601String(),
        ),
      ],
    );
    _callbacks[cb.id] = updated;
    return updated;
  }

  @override
  Future<CareDeepLinkResolution> resolveDeepLink(String token) async =>
      const CareDeepLinkResolution();
}
