import 'dart:typed_data';

typedef Json = Map<String, dynamic>;

class CareException implements Exception {
  const CareException(
    this.message, {
    this.code = 'CARE_ERROR',
    this.httpStatus,
  });

  final String message;
  final String code;
  final int? httpStatus;

  bool get isSessionExpired =>
      code == 'SESSION_CHANGED' ||
      code == 'SESSION_EXPIRED' ||
      httpStatus == 401;

  bool get isConflict => httpStatus == 409 || code == 'STALE_VERSION';

  bool get isServiceUnavailable => httpStatus == 503;

  @override
  String toString() => message;
}

Json objectOf(Object? value) {
  if (value is Map) return Map<String, dynamic>.from(value);
  throw const CareException('Unexpected support response.', code: 'CONTRACT');
}

List<Json> objectsOf(Object? value) {
  if (value is! List) {
    throw const CareException('Unexpected support list.', code: 'CONTRACT');
  }
  return value.map(objectOf).toList(growable: false);
}

String requiredString(Json j, String key) {
  final value = j[key];
  if (value is! String || value.trim().isEmpty) {
    throw const CareException('Incomplete support response.', code: 'CONTRACT');
  }
  return value;
}

String? optionalString(Json j, String key) {
  final value = j[key];
  if (value is String && value.trim().isNotEmpty) return value;
  return null;
}

/// Local client guard, NOT a substitute for backend-verified session identity.
class CareScope {
  const CareScope(this.accountId, this.epoch);

  final String accountId;
  final int epoch;

  @override
  bool operator ==(Object other) =>
      other is CareScope &&
      other.accountId == accountId &&
      other.epoch == epoch;

  @override
  int get hashCode => Object.hash(accountId, epoch);
}

class CareContext {
  const CareContext({
    required this.entityType,
    required this.entityId,
    this.label,
    this.status,
    this.partnerId,
    this.lineId,
    this.metadata = const {},
  });

  final String entityType;
  final String entityId;
  final String? label;
  final String? status;
  final String? partnerId;
  final String? lineId;
  final Json metadata;

  String get display => label ?? '$entityType · $entityId';

  Json get link => {
    'entity_type': entityType,
    'entity_id': entityId,
    if (partnerId != null && partnerId!.isNotEmpty) 'partner_id': partnerId,
    if (lineId != null && lineId!.isNotEmpty) 'line_id': lineId,
  };

  factory CareContext.fromJson(Json j) {
    final type = optionalString(j, 'entity_type') ?? 'GENERAL';
    final id =
        optionalString(j, 'entity_id') ?? optionalString(j, 'order_id') ?? '';
    if (id.isEmpty) {
      throw const CareException(
        'Incomplete context response.',
        code: 'CONTRACT',
      );
    }
    return CareContext(
      entityType: type,
      entityId: id,
      label:
          optionalString(j, 'label') ??
          optionalString(j, 'order_number') ??
          optionalString(j, 'title'),
      status: optionalString(j, 'status'),
      partnerId: optionalString(j, 'partner_id'),
      lineId: optionalString(j, 'line_id'),
      metadata: j,
    );
  }
}

class CareBootstrap {
  const CareBootstrap({
    required this.orderContextAvailable,
    required this.orderlessIntakeSupported,
    required this.activeTicketCount,
    required this.recentOrders,
    this.unavailableBridges = const [],
  });

  final bool orderContextAvailable;
  final bool orderlessIntakeSupported;
  final int activeTicketCount;
  final List<CareContext> recentOrders;
  final List<String> unavailableBridges;

  factory CareBootstrap.fromJson(Json j) {
    final rawOrders = j['recent_orders'];
    final orders = rawOrders is List
        ? objectsOf(rawOrders)
              .where(
                (row) =>
                    (optionalString(row, 'order_id') ??
                            optionalString(row, 'entity_id') ??
                            '')
                        .isNotEmpty,
              )
              .map(
                (row) => CareContext(
                  entityType: optionalString(row, 'entity_type') ?? 'ORDER',
                  entityId:
                      optionalString(row, 'order_id') ??
                      requiredString(row, 'entity_id'),
                  label:
                      optionalString(row, 'order_number') ??
                      optionalString(row, 'label'),
                  status: optionalString(row, 'status'),
                  partnerId: optionalString(row, 'partner_id'),
                  metadata: row,
                ),
              )
              .toList(growable: false)
        : const <CareContext>[];
    final bridges = j['unavailable_bridges'] is List
        ? (j['unavailable_bridges'] as List).map((e) => e.toString()).toList()
        : const <String>[];
    return CareBootstrap(
      orderContextAvailable: j['order_context_available'] != false,
      orderlessIntakeSupported: j['orderless_intake_supported'] != false,
      activeTicketCount: j['active_ticket_count'] is int
          ? j['active_ticket_count'] as int
          : 0,
      recentOrders: orders,
      unavailableBridges: bridges,
    );
  }
}

class CareFormField {
  const CareFormField({
    required this.key,
    required this.label,
    required this.fieldType,
    this.required = false,
    this.options = const [],
    this.hint,
  });

  final String key;
  final String label;
  final String fieldType; // TEXT, LONG_TEXT, SELECT, NUMBER, BOOLEAN
  final bool required;
  final List<String> options;
  final String? hint;

  factory CareFormField.fromJson(Json j, {String? fallbackKey}) {
    final key =
        optionalString(j, 'key') ??
        optionalString(j, 'name') ??
        fallbackKey ??
        'detail';
    final opts = j['options'] is List
        ? (j['options'] as List)
              .map((e) => e.toString())
              .toList(growable: false)
        : const <String>[];
    return CareFormField(
      key: key,
      label: optionalString(j, 'label') ?? key,
      fieldType:
          (optionalString(j, 'field_type') ??
                  optionalString(j, 'type') ??
                  'TEXT')
              .toUpperCase(),
      required: j['required'] == true,
      options: opts,
      hint: optionalString(j, 'hint'),
    );
  }
}

class CareCategory {
  const CareCategory({
    required this.id,
    required this.code,
    required this.label,
    required this.domain,
    this.parentId,
    this.description,
    this.evidenceRequired = false,
    this.isSafetyCritical = false,
    this.formFields = const [],
  });

  final String id;
  final String code;
  final String label;
  final String domain;
  final String? parentId;
  final String? description;
  final bool evidenceRequired;
  final bool isSafetyCritical;
  final List<CareFormField> formFields;

  bool get safety => isSafetyCritical || domain == 'FOOD_SAFETY';

  factory CareCategory.fromJson(Json j) {
    final parsedFields = <CareFormField>[];
    final schema = j['form_schema'];
    if (schema is Map) {
      final rawFields = schema['fields'];
      if (rawFields is List) {
        for (final f in rawFields) {
          if (f is Map) {
            parsedFields.add(CareFormField.fromJson(objectOf(f)));
          }
        }
      } else if (schema['required_fields'] is List) {
        for (final rf in schema['required_fields'] as List) {
          parsedFields.add(
            CareFormField(
              key: rf.toString(),
              label: rf.toString(),
              fieldType: 'TEXT',
              required: true,
            ),
          );
        }
      }
    }
    final domain = requiredString(
      j,
      j.containsKey('domain_category') ? 'domain_category' : 'domain',
    );
    return CareCategory(
      id: requiredString(j, 'id'),
      code: requiredString(j, 'code'),
      label: requiredString(j, 'name'),
      domain: domain,
      parentId: optionalString(j, 'parent_id'),
      description: optionalString(j, 'description'),
      evidenceRequired: j['evidence_required'] == true,
      isSafetyCritical:
          j['is_safety_critical'] == true || domain == 'FOOD_SAFETY',
      formFields: parsedFields,
    );
  }
}

class CareSelfServiceResult {
  const CareSelfServiceResult({
    required this.categoryCode,
    required this.safetyBypassed,
    required this.selfServiceEligible,
    required this.advisoryMessage,
    this.liveStatuses = const [],
    this.activeMatchingTickets = const [],
    this.unavailableBridges = const [],
  });

  final String categoryCode;
  final bool safetyBypassed;
  final bool selfServiceEligible;
  final String advisoryMessage;
  final List<Json> liveStatuses;
  final List<Json> activeMatchingTickets;
  final List<String> unavailableBridges;

  factory CareSelfServiceResult.fromJson(Json j) {
    return CareSelfServiceResult(
      categoryCode: optionalString(j, 'category_code') ?? '',
      safetyBypassed: j['safety_bypassed'] == true,
      selfServiceEligible: j['self_service_eligible'] == true,
      advisoryMessage: optionalString(j, 'advisory_message') ?? '',
      liveStatuses: j['live_statuses'] is List
          ? objectsOf(j['live_statuses'])
          : const [],
      activeMatchingTickets: j['active_matching_tickets'] is List
          ? objectsOf(j['active_matching_tickets'])
          : const [],
      unavailableBridges: j['unavailable_bridges'] is List
          ? (j['unavailable_bridges'] as List).map((e) => e.toString()).toList()
          : const [],
    );
  }
}

class CareTicket {
  const CareTicket({
    required this.id,
    required this.number,
    required this.subject,
    required this.status,
    required this.statusLabel,
    required this.domain,
    required this.updatedAt,
    this.priority,
    this.policyVersionId,
    this.rowVersion,
    this.context,
    this.entityLinks = const [],
    this.financialStatus,
    this.canCancelOrder = false,
  });

  final String id;
  final String number;
  final String subject;
  final String status;
  final String statusLabel;
  final String domain;
  final String updatedAt;
  final String? priority;
  final String? policyVersionId;
  final int? rowVersion;
  final CareContext? context;
  final List<CareContext> entityLinks;
  final String? financialStatus;
  final bool canCancelOrder;

  bool get resolved => status == 'RESOLVED' || status == 'CLOSED';

  factory CareTicket.fromJson(Json j) {
    final links = j['entity_links'] is List
        ? objectsOf(j['entity_links'])
              .where((l) => (optionalString(l, 'entity_id') ?? '').isNotEmpty)
              .map(CareContext.fromJson)
              .toList(growable: false)
        : const <CareContext>[];
    final primaryOrder = links
        .where((l) => l.entityType == 'ORDER')
        .firstOrNull;
    final st = requiredString(j, 'status');
    return CareTicket(
      id: requiredString(j, 'id'),
      number: requiredString(j, 'ticket_number'),
      subject: requiredString(j, 'subject'),
      status: st,
      statusLabel: requiredString(j, 'status_label'),
      domain: requiredString(j, 'domain_category'),
      updatedAt: requiredString(j, 'updated_at'),
      priority: optionalString(j, 'priority'),
      policyVersionId: optionalString(j, 'policy_version_id'),
      rowVersion: j['row_version'] is int ? j['row_version'] as int : null,
      context: links.isNotEmpty ? links.first : null,
      entityLinks: links,
      financialStatus: optionalString(j, 'financial_status'),
      canCancelOrder:
          primaryOrder != null && st != 'CLOSED' && st != 'RESOLVED',
    );
  }

  CareTicket withStatus(String next, String label) => CareTicket(
    id: id,
    number: number,
    subject: subject,
    status: next,
    statusLabel: label,
    domain: domain,
    updatedAt: DateTime.now().toUtc().toIso8601String(),
    priority: priority,
    policyVersionId: policyVersionId,
    rowVersion: (rowVersion ?? 0) + 1,
    context: context,
    entityLinks: entityLinks,
    financialStatus: financialStatus,
    canCancelOrder:
        entityLinks.any((l) => l.entityType == 'ORDER') &&
        next != 'CLOSED' &&
        next != 'RESOLVED',
  );
}

class CareMessage {
  const CareMessage({
    required this.id,
    required this.text,
    required this.fromCustomer,
    this.responseType,
    this.structured = const {},
    this.createdAt,
  });

  final String id;
  final String text;
  final bool fromCustomer;
  final String? responseType;
  final Json structured;
  final String? createdAt;

  factory CareMessage.chat(Json j) => CareMessage(
    id: requiredString(j, 'id'),
    text: requiredString(j, 'raw_text'),
    fromCustomer: j['sender_type'] == 'CUSTOMER',
    responseType: optionalString(j, 'response_type'),
    structured: j['structured_response'] is Map
        ? objectOf(j['structured_response'])
        : const {},
    createdAt: optionalString(j, 'created_at'),
  );

  factory CareMessage.ticket(Json j) => CareMessage(
    id: requiredString(j, 'id'),
    text: requiredString(j, 'body'),
    fromCustomer: j['sender_type'] == 'CUSTOMER',
    createdAt: optionalString(j, 'created_at'),
  );
}

class CareQuickAction {
  const CareQuickAction({
    required this.id,
    required this.label,
    required this.availability,
    this.requiresConfirmation = false,
  });

  final String id;
  final String label;
  final String availability;
  final bool requiresConfirmation;

  bool get enabled => availability == 'AVAILABLE';

  factory CareQuickAction.fromJson(Json j) => CareQuickAction(
    id: requiredString(j, 'action_id'),
    label: requiredString(j, 'label'),
    availability: requiredString(j, 'availability'),
    requiresConfirmation: j['requires_confirmation'] == true,
  );
}

class CareChat {
  const CareChat({
    required this.id,
    required this.rowVersion,
    this.status = 'ACTIVE',
    this.context,
    this.linkedTicketId,
    this.suggestions = const [],
    this.actions = const [],
    this.messages = const [],
    this.pendingAction,
    this.confirmationState,
  });

  final String id;
  final String status;
  final int rowVersion;
  final CareContext? context;
  final String? linkedTicketId;
  final List<CareContext> suggestions;
  final List<CareQuickAction> actions;
  final List<CareMessage> messages;
  final Json? pendingAction;
  final Json? confirmationState;

  bool get awaitsConfirmation =>
      status == 'AWAITING_CONFIRMATION' &&
      confirmationState?['confirmation_nonce'] is String;

  factory CareChat.fromJson(
    Json j, {
    List<CareMessage>? messages,
    List<CareContext> previousSuggestions = const [],
  }) {
    final context = j['validated_context'] is Map
        ? objectOf(j['validated_context'])
        : <String, dynamic>{};
    if (j['row_version'] is! int) {
      throw const CareException('Missing chat version.', code: 'CONTRACT');
    }
    return CareChat(
      id: requiredString(j, 'id'),
      rowVersion: j['row_version'] as int,
      status: requiredString(j, 'status'),
      context:
          context['entity_type'] is String &&
              context['entity_id'] is String &&
              (context['entity_id'] as String).isNotEmpty
          ? CareContext.fromJson(context)
          : null,
      linkedTicketId: optionalString(j, 'linked_ticket_id'),
      suggestions: j['recent_suggestions'] is List
          ? objectsOf(j['recent_suggestions'])
                .where(
                  (v) =>
                      v['entity_type'] is String &&
                      v['entity_id'] is String &&
                      (v['entity_id'] as String).isNotEmpty,
                )
                .map(CareContext.fromJson)
                .toList(growable: false)
          : previousSuggestions,
      actions: j['quick_actions'] is List
          ? objectsOf(j['quick_actions']).map(CareQuickAction.fromJson).toList()
          : const [],
      messages:
          messages ??
          (j['messages'] is List
              ? objectsOf(j['messages']).map(CareMessage.chat).toList()
              : const []),
      pendingAction: j['pending_action'] is Map
          ? objectOf(j['pending_action'])
          : null,
      confirmationState: j['confirmation_state'] is Map
          ? objectOf(j['confirmation_state'])
          : null,
    );
  }
}

class CareArticle {
  const CareArticle(
    this.slug,
    this.title,
    this.summary,
    this.body, {
    this.domainCategory,
  });

  final String slug;
  final String title;
  final String summary;
  final String body;
  final String? domainCategory;

  factory CareArticle.fromJson(Json j) => CareArticle(
    requiredString(j, 'slug'),
    requiredString(j, 'title'),
    j['summary'] as String? ?? '',
    j['body'] as String? ?? '',
    domainCategory: optionalString(j, 'domain_category'),
  );
}

class CareEvidenceFile {
  CareEvidenceFile({
    required this.name,
    required this.mimeType,
    required this.bytes,
  });

  final String name;
  final String mimeType;
  final Uint8List bytes;

  void validate() {
    if (name.isEmpty ||
        name.length > 120 ||
        name.contains('/') ||
        name.contains('\\') ||
        name.contains('..') ||
        bytes.isEmpty ||
        bytes.length > 26214400 ||
        !{
          'image/jpeg',
          'image/png',
          'image/webp',
          'application/pdf',
        }.contains(mimeType)) {
      throw const CareException(
        'Choose a JPEG, PNG, WebP or PDF file up to 25 MB.',
      );
    }
  }
}

class CareEvidence {
  const CareEvidence(
    this.id,
    this.name,
    this.scanStatus, {
    this.mimeType,
    this.sizeBytes,
  });

  final String id;
  final String name;
  final String scanStatus;
  final String? mimeType;
  final int? sizeBytes;

  bool get isClean => scanStatus == 'CLEAN';

  factory CareEvidence.fromJson(Json j) => CareEvidence(
    requiredString(j, 'id'),
    requiredString(j, 'filename'),
    requiredString(j, 'scan_status'),
    mimeType: optionalString(j, 'mime_type'),
    sizeBytes: j['size_bytes'] is int ? j['size_bytes'] as int : null,
  );
}

enum CarePickerSource { camera, gallery, document }

/// Contact reference is supplied by the host from a verified canonical account.
/// Never send or store an unverified raw phone number in Customer Support.
class CareContact {
  const CareContact({required this.reference, required this.maskedNumber});

  final String reference;
  final String maskedNumber;
}

enum CallbackPreference { anyTime, morning, afternoon, evening }

extension CallbackPreferenceWindow on CallbackPreference {
  String get label => switch (this) {
    CallbackPreference.anyTime => 'Any time',
    CallbackPreference.morning => 'Morning · 09–12',
    CallbackPreference.afternoon => 'Afternoon · 12–16',
    CallbackPreference.evening => 'Evening · 16–20',
  };

  /// Computes concrete future ISO-8601 UTC window timestamps for advisory request submission.
  (String startIso, String endIso) toIsoWindow({DateTime? nowUtc}) {
    final base = (nowUtc ?? DateTime.now().toUtc()).add(
      const Duration(hours: 1),
    );
    final day = DateTime.utc(base.year, base.month, base.day + 1);
    final (startHour, endHour) = switch (this) {
      CallbackPreference.anyTime => (9, 20),
      CallbackPreference.morning => (9, 12),
      CallbackPreference.afternoon => (12, 16),
      CallbackPreference.evening => (16, 20),
    };
    return (
      day.add(Duration(hours: startHour)).toIso8601String(),
      day.add(Duration(hours: endHour)).toIso8601String(),
    );
  }
}

class CareCallbackHistoryEntry {
  const CareCallbackHistoryEntry({
    required this.id,
    required this.eventType,
    required this.occurredAt,
    this.fromStatus,
    this.toStatus,
    this.attemptNumber,
    this.attemptOutcome,
    this.notesSanitized,
  });

  final String id;
  final String eventType;
  final String occurredAt;
  final String? fromStatus;
  final String? toStatus;
  final int? attemptNumber;
  final String? attemptOutcome;
  final String? notesSanitized;

  factory CareCallbackHistoryEntry.fromJson(Json j) => CareCallbackHistoryEntry(
    id: requiredString(j, 'id'),
    eventType: requiredString(j, 'event_type'),
    occurredAt: requiredString(j, 'occurred_at'),
    fromStatus: optionalString(j, 'from_status'),
    toStatus: optionalString(j, 'to_status'),
    attemptNumber: j['attempt_number'] is int
        ? j['attempt_number'] as int
        : null,
    attemptOutcome: optionalString(j, 'attempt_outcome'),
    notesSanitized: optionalString(j, 'notes_sanitized'),
  );
}

class CareCallbackDraft {
  const CareCallbackDraft({
    required this.contact,
    required this.preference,
    required this.consent,
    required this.details,
    required this.idempotencyKey,
    this.timezone = 'Asia/Kolkata',
    this.ticketId,
    this.chatId,
    this.context,
    this.domainCategory = 'GENERAL',
    this.priority = 'P2',
    this.isSafetyUrgent = false,
  });

  final CareContact contact;
  final CallbackPreference preference;
  final bool consent;
  final String details;
  final String idempotencyKey;
  final String timezone;
  final String? ticketId;
  final String? chatId;
  final CareContext? context;
  final String domainCategory;
  final String priority;
  final bool isSafetyUrgent;
}

class CareCallback {
  const CareCallback({
    required this.id,
    required this.reference,
    required this.status,
    required this.statusLabel,
    required this.preference,
    required this.maskedContact,
    required this.timezone,
    this.contactRef,
    this.ticketId,
    this.chatSessionId,
    this.preferredWindowStart,
    this.preferredWindowEnd,
    this.preferredWindowIsAdvisory = true,
    this.explicitConsentConfirmed = true,
    this.assignedAgentId,
    this.assignedQueueId,
    this.attemptCount = 0,
    this.lastAttemptOutcome,
    this.rowVersion = 1,
    this.confirmedAppointment,
    this.nextUpdate,
    this.cancelReason,
    this.history = const [],
  });

  final String id;
  final String reference;
  final String status;
  final String statusLabel;
  final CallbackPreference preference;
  final String maskedContact;
  final String timezone;
  final String? contactRef;
  final String? ticketId;
  final String? chatSessionId;
  final String? preferredWindowStart;
  final String? preferredWindowEnd;
  final bool preferredWindowIsAdvisory;
  final bool explicitConsentConfirmed;
  final String? assignedAgentId;
  final String? assignedQueueId;
  final int attemptCount;
  final String? lastAttemptOutcome;
  final int rowVersion;
  final String? confirmedAppointment;
  final String? nextUpdate;
  final String? cancelReason;
  final List<CareCallbackHistoryEntry> history;

  bool get canModify => status != 'COMPLETED' && status != 'CANCELLED';

  static String statusDisplayLabel(String rawStatus) => switch (rawStatus) {
    'REQUESTED' => 'Awaiting follow-up',
    'ASSIGNED' => 'Assigned to team',
    'SCHEDULED' => 'Callback window noted',
    'ATTEMPTED' => 'Callback attempted',
    'COMPLETED' => 'Completed',
    'CANCELLED' => 'Cancelled',
    _ => rawStatus,
  };

  factory CareCallback.fromJson(Json j) {
    final status = requiredString(j, 'status');
    final start = optionalString(j, 'preferred_window_start');
    final end = optionalString(j, 'preferred_window_end');
    final histList = j['history'] is List
        ? objectsOf(
            j['history'],
          ).map(CareCallbackHistoryEntry.fromJson).toList(growable: false)
        : const <CareCallbackHistoryEntry>[];
    final pref = _inferPreference(start);
    return CareCallback(
      id: requiredString(j, 'id'),
      reference: requiredString(j, 'callback_number'),
      status: status,
      statusLabel:
          optionalString(j, 'status_label') ?? statusDisplayLabel(status),
      preference: pref,
      maskedContact:
          optionalString(j, 'contact_masked') ??
          optionalString(j, 'contact_masked_hint') ??
          'Verified account contact',
      contactRef: optionalString(j, 'contact_ref'),
      timezone: optionalString(j, 'customer_timezone') ?? 'Asia/Kolkata',
      ticketId: optionalString(j, 'ticket_id'),
      chatSessionId: optionalString(j, 'chat_session_id'),
      preferredWindowStart: start,
      preferredWindowEnd: end,
      preferredWindowIsAdvisory: j['preferred_window_is_advisory'] != false,
      assignedAgentId: optionalString(j, 'assigned_agent_id'),
      assignedQueueId: optionalString(j, 'assigned_queue_id'),
      attemptCount: j['attempt_count'] is int ? j['attempt_count'] as int : 0,
      lastAttemptOutcome: optionalString(j, 'last_attempt_outcome'),
      rowVersion: j['row_version'] is int ? j['row_version'] as int : 1,
      confirmedAppointment: optionalString(j, 'confirmed_appointment'),
      nextUpdate: optionalString(j, 'sla_due_at'),
      cancelReason: optionalString(j, 'cancel_reason'),
      history: histList,
    );
  }

  static CallbackPreference _inferPreference(String? startIso) {
    if (startIso == null) return CallbackPreference.anyTime;
    final dt = DateTime.tryParse(startIso)?.toUtc();
    if (dt == null) return CallbackPreference.anyTime;
    if (dt.hour >= 9 && dt.hour < 12) return CallbackPreference.morning;
    if (dt.hour >= 12 && dt.hour < 16) return CallbackPreference.afternoon;
    if (dt.hour >= 16 && dt.hour <= 20) return CallbackPreference.evening;
    return CallbackPreference.anyTime;
  }
}

class CareTicketDraft {
  const CareTicketDraft({
    required this.category,
    required this.description,
    required this.idempotencyKey,
    this.subcategoryId,
    this.context,
    this.evidence = const [],
    this.formData = const {},
  });

  final CareCategory category;
  final String description;
  final String idempotencyKey;
  final String? subcategoryId;
  final CareContext? context;
  final List<CareEvidence> evidence;
  final Json formData;
}

class CareCancelRequestDraft {
  const CareCancelRequestDraft({
    required this.ticketId,
    required this.orderId,
    required this.reason,
    required this.commandKey,
    this.lineId,
    this.quantity = 1,
  });

  final String ticketId;
  final String orderId;
  final String? lineId;
  final int quantity;
  final String reason;
  final String commandKey;
}

class CareFeedbackEntry {
  const CareFeedbackEntry({
    required this.id,
    required this.score,
    this.comment,
    this.resolutionCycle = 1,
  });

  final String id;
  final int score;
  final String? comment;
  final int resolutionCycle;

  factory CareFeedbackEntry.fromJson(Json j) => CareFeedbackEntry(
    id: requiredString(j, 'id'),
    score: j['score'] is int ? j['score'] as int : 0,
    comment: optionalString(j, 'comment'),
    resolutionCycle: j['resolution_cycle'] is int
        ? j['resolution_cycle'] as int
        : 1,
  );
}

class CareCapabilities {
  const CareCapabilities({
    required this.callbackEnabled,
    this.callbackWithinOperatingHours = true,
    this.callbackOperatingTimezone = 'Asia/Kolkata',
    this.callbackSlaTargetSeconds,
    this.preferredWindowIsAdvisory = true,
    this.confirmedAppointmentGuaranteed = false,
    this.safetyIntakeUnblocked = true,
    this.liveAgentEnabled = false,
    this.liveAgentAvailable = false,
    this.liveAgentFallbackChannel = 'CALLBACK_REQUEST',
  });

  final bool callbackEnabled;
  final bool callbackWithinOperatingHours;
  final String callbackOperatingTimezone;
  final int? callbackSlaTargetSeconds;
  final bool preferredWindowIsAdvisory;
  final bool confirmedAppointmentGuaranteed;
  final bool safetyIntakeUnblocked;
  final bool liveAgentEnabled;
  final bool liveAgentAvailable;
  final String liveAgentFallbackChannel;

  factory CareCapabilities.fromHumanChannelsJson(Json j) {
    final channels = j['channels'] is Map
        ? objectOf(j['channels'])
        : const <String, dynamic>{};
    final cb = channels['CALLBACK_REQUEST'] is Map
        ? objectOf(channels['CALLBACK_REQUEST'])
        : const <String, dynamic>{};
    final live = channels['LIVE_AGENT_CHAT'] is Map
        ? objectOf(channels['LIVE_AGENT_CHAT'])
        : const <String, dynamic>{};
    return CareCapabilities(
      callbackEnabled: cb['enabled'] == true,
      callbackWithinOperatingHours: cb['within_operating_hours'] != false,
      callbackOperatingTimezone:
          optionalString(cb, 'operating_timezone') ?? 'Asia/Kolkata',
      callbackSlaTargetSeconds: cb['sla_target_seconds'] is int
          ? cb['sla_target_seconds'] as int
          : null,
      preferredWindowIsAdvisory: cb['preferred_window_is_advisory'] != false,
      confirmedAppointmentGuaranteed:
          cb['confirmed_appointment_guaranteed'] == true,
      safetyIntakeUnblocked: j['safety_intake_unblocked'] != false,
      liveAgentEnabled: live['enabled'] == true,
      liveAgentAvailable: live['immediate_connection_available'] == true,
      liveAgentFallbackChannel:
          optionalString(live, 'fallback_channel') ?? 'CALLBACK_REQUEST',
    );
  }
}

class CareDeepLinkResolution {
  const CareDeepLinkResolution({
    this.ticketId,
    this.callbackId,
    this.targetScreen,
  });

  final String? ticketId;
  final String? callbackId;
  final String? targetScreen;

  factory CareDeepLinkResolution.fromJson(Json j) => CareDeepLinkResolution(
    ticketId: optionalString(j, 'ticket_id'),
    callbackId: optionalString(j, 'callback_id'),
    targetScreen:
        optionalString(j, 'target_screen') ?? optionalString(j, 'action'),
  );
}
