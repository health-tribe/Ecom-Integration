import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:healthtribe_care_intelligence/healthtribe_care_intelligence.dart';
import 'package:uuid/uuid.dart';
import '../data/care_repository.dart';
import '../domain/models/care_models.dart';

enum CareScreen {
  home,
  orderHelp,
  chat,
  chooseContext,
  categories,
  details,
  review,
  received,
  requests,
  ticket,
  resolution,
  feedback,
  feedbackDone,
  safety,
  evidence,
  evidencePreview,
  human,
  callbackForm,
  callbackReceived,
  callbackTracking,
  knowledge,
  article,
  ticketConversation,
}

/// Account- and epoch-isolated Customer Care state controller covering F01-F27,
/// C01-C06, and CS19-CS23.
class CareController extends ChangeNotifier {
  CareController({
    required this.repository,
    required this.scope,
    required this.currentScope,
    this.contact,
    this.picker,
    this.draftPersistence,
    CareContext? context,
    this.intelligenceController,
    this.onOpenMarketplace,
  }) : selectedContext = context;

  final CareRepository repository;
  final CareScope scope;
  final ValueListenable<CareScope?> currentScope;
  final CareContact? contact;
  final Future<CareEvidenceFile?> Function(CarePickerSource)? picker;
  final CareDraftPersistence? draftPersistence;
  final CareIntelligenceController? intelligenceController;
  final Future<void> Function({
    String? query,
    String? brand,
    String? category,
  })? onOpenMarketplace;

  static const _uuid = Uuid();
  bool _disposed = false;
  bool busy = false;
  String? error;
  String? advisory;
  CareScreen screen = CareScreen.home;
  final List<CareScreen> _back = [];

  bool get canGoBack => _back.isNotEmpty && !busy;
  bool get valid => !_disposed && currentScope.value == scope;

  CareBootstrap? bootstrap;
  List<CareContext> orders = [];
  List<CareContext> domainContexts = [];
  List<CareCategory> categories = [];
  CareSelfServiceResult? selfServiceResult;
  List<CareTicket> tickets = [];
  List<CareCallback> callbacks = [];
  List<CareArticle> articles = [];
  List<CareMessage> ticketMessages = [];
  List<CareEvidence> evidence = [];
  List<CareFeedbackEntry> existingFeedback = [];
  String? cancellationStatusMessage;

  CareEvidenceFile? selectedFile;
  CareContext? selectedContext;
  CareCategory? selectedCategory;
  CareTicket? activeTicket;
  CareChat? chat;
  CareCallback? activeCallback;
  CareArticle? activeArticle;
  CareCapabilities capabilities = const CareCapabilities(
    callbackEnabled: false,
  );

  String description = '';
  final Map<String, String> dynamicFormValues = {};
  String callbackDetails = '';
  CallbackPreference callbackPreference = CallbackPreference.anyTime;
  bool callbackConsent = false;
  String callbackTimezone = 'Asia/Kolkata';
  int feedbackScore = 5;
  String feedbackComment = '';
  String query = '';
  String? draftChatQuery;
  String? selectedParentCategoryId;

  String? _chatStartKey;
  String? _escalateKey;
  String? _callbackTicketId;
  String? _callbackChatId;
  CareContext? _callbackContext;
  CareTicketDraft? _pendingTicket;
  CareCallbackDraft? _pendingCallback;
  CareCallbackSlot? selectedCallbackSlot;
  String? selectedCallbackDate;
  bool capabilitiesLoadFailed = false;
  CandidateIntent? _pendingIntentContinuation;
  String? _pendingIntentQuery;
  String? _pendingIntentRequiredEntity;
  String? _pendingChatText;
  String? _pendingChatKey;
  String? _pendingChatAction;
  Map<String, dynamic>? _pendingChatCandidates;
  String? _pendingTicketMessage;
  String? _pendingTicketMessageKey;
  String? _pendingTicketMessageId;
  String? _feedbackKey;
  int? _pendingScore;
  String? _pendingFeedbackComment;
  String? _pendingFeedbackTicket;

  bool get ticketPending => _pendingTicket != null;
  bool get callbackPending => _pendingCallback != null;
  bool get feedbackPending => _feedbackKey != null;
  bool get chatMessagePending => _pendingChatKey != null;
  bool get ticketMessagePending => _pendingTicketMessageKey != null;
  String? get pendingChatText => _pendingChatText;
  String? get pendingChatKey => _pendingChatKey;
  String? get pendingTicketMessage => _pendingTicketMessage;
  Map<String, dynamic>? get pendingChatCandidates => _pendingChatCandidates == null ? null : Map<String, dynamic>.unmodifiable(_pendingChatCandidates!);

  bool _evidenceForTicket = false;
  CareScreen _evidenceReturn = CareScreen.details;

  void _clearPendingChat() {
    _pendingChatText = null;
    _pendingChatAction = null;
    _pendingChatKey = null;
    _pendingChatCandidates = null;
  }

  /// Explicitly abandons a failed pending chat retry payload without mutating session.
  void abandonPendingChat() {
    _clearPendingChat();
    error = null;
    _notify();
  }

  void _check() {
    if (!valid) {
      draftChatQuery = null;
      selectedParentCategoryId = null;
      _clearPendingChat();
      throw const CareException(
        'Your account session has ended.',
        code: 'SESSION_CHANGED',
        httpStatus: 401,
      );
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<bool> run(Future<void> Function() action) async {
    if (busy || !valid) return false;
    busy = true;
    error = null;
    _notify();
    try {
      _check();
      await action();
      _check();
      return true;
    } on CareException catch (e) {
      if (valid) error = e.message;
      return false;
    } catch (_) {
      if (valid) {
        error =
            'Unable to complete the request. Check your connection and try again.';
      }
      return false;
    } finally {
      busy = false;
      _notify();
    }
  }

  void _syncIntelligenceFence() {
    intelligenceController?.updateContextFence(
      screenTag: screen.name,
      chatSessionId: chat?.id,
      clearScreenContext: selectedContext == null,
      updatedScope: selectedContext == null
          ? null
          : CareSessionScope(
              accountId: scope.accountId,
              sessionEpoch: scope.epoch,
              screenEntityType: selectedContext!.entityType,
              screenEntityId: selectedContext!.entityId,
            ),
    );
  }

  void _go(CareScreen next, {bool replace = false}) {
    _check();
    if (screen == next) return;
    if (!replace) _back.add(screen);
    screen = next;
    error = null;
    _syncIntelligenceFence();
    _notify();
  }

  void go(CareScreen next) {
    if (!busy && valid) _go(next);
  }

  void back() {
    if (canGoBack && valid) {
      screen = _back.removeLast();
      _pendingIntentContinuation = null;
      _pendingIntentQuery = null;
      _pendingIntentRequiredEntity = null;
      error = null;
      _syncIntelligenceFence();
      _notify();
    }
  }

  void home() {
    if (!busy && valid) {
      _back.clear();
      selectedParentCategoryId = null;
      draftChatQuery = null;
      _pendingIntentContinuation = null;
      _pendingIntentQuery = null;
      _pendingIntentRequiredEntity = null;
      screen = CareScreen.home;
      error = null;
      _syncIntelligenceFence();
      _notify();
    }
  }

  void clearError() {
    error = null;
    _notify();
  }

  Future<void> initialize() async {
    await run(() async {
      final savedDraft = await draftPersistence?.readDraft(scope.accountId);
      if (savedDraft != null && savedDraft['idempotency_key'] is String) {
        advisory =
            'Recovered an unsubmitted support draft (${savedDraft['category_label'] ?? 'Request'}).';
        description = savedDraft['description']?.toString() ?? '';
      }

      final failures = <String>[];
      try {
        capabilities = await repository.capabilities();
        _check();
      } catch (_) {
        failures.add('human support');
      }
      try {
        final b = await repository.bootstrap();
        bootstrap = b;
        orders = b.recentOrders;
        _check();
      } catch (_) {
        failures.add('recent orders');
      }
      try {
        categories = await repository.categories();
        _check();
      } catch (_) {
        failures.add('help categories');
      }
      if (failures.isNotEmpty) {
        advisory =
            'Some information is unavailable (${failures.join(', ')}). You can still try other support options.';
      }
    });
  }

  Future<void> openOrderHelp() async {
    if (busy) return;
    _go(CareScreen.orderHelp);
    await run(() async {
      if (orders.isEmpty) {
        orders = await repository.recentOrders();
        _check();
      }
      final target =
          selectedContext ?? (orders.isNotEmpty ? orders.first : null);
      if (target != null && categories.isNotEmpty) {
        try {
          selfServiceResult = await repository.selfServiceCheck(
            categories.first.code,
            [target],
          );
          _check();
        } catch (_) {
          // Self-service failures remain explicit in UI without blocking complaints.
        }
      }
    });
  }

  Future<void> openChooseContext({String? requiredEntityType}) async {
    if (busy) return;
    _pendingIntentRequiredEntity = requiredEntityType;
    _go(CareScreen.chooseContext);
    await run(() async {
      final fetched = await repository.contexts(entityType: requiredEntityType);
      _check();
      domainContexts = fetched;
    });
  }

  void clearParentCategory() {
    if (selectedParentCategoryId == null) return;
    selectedParentCategoryId = null;
    _notify();
  }

  Future<void> openCategories({String? preservedDraft}) async {
    if (busy) return;
    final trimmedDraft = preservedDraft?.trim();
    if (trimmedDraft != null && trimmedDraft.isNotEmpty) {
      draftChatQuery = trimmedDraft;
    }
    selectedParentCategoryId = null;
    _go(CareScreen.categories);
    if (categories.isEmpty) {
      await run(() async {
        categories = await repository.categories();
        _check();
      });
    }
  }

  void selectParentCategory(CareCategory category) {
    if (busy || !valid) return;
    final hasChildren = categories.any((c) => c.parentId == category.id);
    if (hasChildren) {
      selectedParentCategoryId = category.id;
      _notify();
      return;
    }
    chooseCategory(category);
  }

  void returnToChatFromFallback() {
    if (busy || !valid) return;
    selectedParentCategoryId = null;
    if (chat != null) {
      _go(CareScreen.chat, replace: true);
    } else {
      openChat();
    }
  }

  void chooseCategory(CareCategory c) {
    if (busy || !valid) return;
    if (_pendingTicket != null) {
      error =
          'A submission may already exist. Retry the same request or check My requests.';
      _notify();
      return;
    }
    selectedParentCategoryId = null;
    if (selectedCategory != null && selectedCategory?.id != c.id) {
      description = '';
      evidence = [];
      dynamicFormValues.clear();
    }
    if (description.trim().isEmpty && (draftChatQuery?.isNotEmpty ?? false)) {
      description = draftChatQuery!;
    }
    selectedCategory = c;
    intelligenceController?.updateContextFence(hostCategoryCode: c.code);
    _go(c.safety ? CareScreen.safety : CareScreen.details);
  }

  Future<void> activateSuggestedIntent(
    CandidateIntent intent, {
    required String currentDraftText,
  }) async {
    if (busy || !valid || chatMessagePending) return;
    final intel = intelligenceController;
    if (intel == null || intel.selectIntentCta(intent) == null) return;
    await _dispatchSuggestedIntent(intent, currentDraftText: currentDraftText);
  }

  Future<void> _dispatchSuggestedIntent(
    CandidateIntent intent, {
    required String currentDraftText,
  }) async {
    if (busy || !valid || chatMessagePending) return;
    final preserved = currentDraftText.trim();
    if (preserved.isNotEmpty) {
      draftChatQuery = preserved;
    }

    // Section 5: Urgent P0 safety always takes precedence; non-safety CTAs cannot bypass pending confirmation.
    if (intent.safetyCritical ||
        intent.allowedHandler == 'safety.immediate_escalate') {
      _pendingIntentContinuation = null;
      _pendingIntentQuery = null;
      _pendingIntentRequiredEntity = null;
      if (preserved.isNotEmpty && description.trim().isEmpty) {
        description = preserved;
      }
      await openSafety();
      return;
    }

    final session = chat;
    if (session != null && session.awaitsConfirmation) {
      error = 'Please confirm or decline the pending action first.';
      _notify();
      return;
    }

    if (intent.intentId == 'REQUEST_CALLBACK' ||
        intent.intentId == 'HUMAN_ESCALATION') {
      _pendingIntentContinuation = null;
      _pendingIntentQuery = null;
      await openHuman(preservedDraft: preserved);
      return;
    }

    if (intent.allowedHandler == 'marketplace.search') {
      _pendingIntentContinuation = null;
      _pendingIntentQuery = null;
      final params = intent.actionParameters;
      final queryText = (params['query'] ?? '').trim().isNotEmpty
          ? params['query']!
          : preserved;
      await openProductDiscovery(
        query: queryText,
        brand: params['brand'],
        category: params['category'],
      );
      return;
    }

    final reqEntity = intent.requiredEntityType;
    final ctx = session?.context ?? selectedContext;
    final entityMismatch =
        reqEntity != null && (ctx == null || ctx.entityType != reqEntity);

    if (entityMismatch) {
      _pendingIntentContinuation = intent;
      _pendingIntentQuery = preserved.isNotEmpty ? preserved : intent.effectiveCtaLabel;
      await openChooseContext(requiredEntityType: reqEntity);
      return;
    }

    if (session != null && !session.awaitsConfirmation) {
      final matchingAction = session.actions
          .where((a) => a.enabled && a.id == intent.allowedHandler)
          .toList(growable: false);
      if (matchingAction.isNotEmpty) {
        final msgText = preserved.isNotEmpty ? preserved : intent.effectiveCtaLabel;
        if (screen != CareScreen.chat) {
          _go(CareScreen.chat, replace: true);
        }
        await sendChat(msgText, actionId: matchingAction.first.id);
        return;
      }
    }

    final matchedCat = _resolveSupportedCategory(intent);
    if (matchedCat != null) {
      if (preserved.isNotEmpty && description.trim().isEmpty) {
        description = preserved;
      }
      chooseCategory(matchedCat);
      return;
    }

    // Section 5: When no exact published category or enabled handler exists, continue in free-text chat
    // or backend category journey rather than silently guessing an unrelated broad domain category.
    if (session != null && !session.awaitsConfirmation) {
      final msgText = preserved.isNotEmpty ? preserved : intent.effectiveCtaLabel;
      if (screen != CareScreen.chat) {
        _go(CareScreen.chat, replace: true);
      }
      await sendChat(msgText);
    } else {
      await openCategories(preservedDraft: preserved);
    }
  }

  CareCategory? _resolveSupportedCategory(CandidateIntent intent) {
    if (categories.isEmpty) return null;
    for (final c in categories) {
      if (c.code == intent.suggestedCategoryCode) return c;
    }
    const exactAliases = <String, List<String>>{
      'DELIVERY_STATUS': ['DELIVERY', 'ORDER_DELAY'],
      'PAYMENT_FAILURE': ['PAYMENT'],
      'REFUND_ENQUIRY': ['PAYMENT', 'REFUND'],
      'PRODUCT_DAMAGED': ['DAMAGED', 'WRONG_MISSING'],
      'ORDER_ISSUE': ['COMMERCE', 'ORDER_ISSUE'],
      'CANCELLATION_REQUEST': ['CANCEL', 'CANCELLATION_REQUEST'],
      'REWARDS_POINTS': ['REWARD', 'WALLET'],
      'CHALLENGE_PROGRESS': ['CHALLENGE', 'REWARD'],
      'FOOD_SAFETY_ALERT': ['FOOD_SAFETY', 'P0-SAFETY'],
      'ACCOUNT_ACCESS': ['ACCOUNT_ACCESS', 'ACCOUNT'],
      'DEVICE_SYNC': ['DEVICE_SYNC'],
      'GENERAL_ENQUIRY': ['GENERAL_ENQUIRY', 'OTHER'],
    };
    final aliases = exactAliases[intent.suggestedCategoryCode] ?? const [];
    for (final alias in aliases) {
      for (final c in categories) {
        if (c.code == alias) return c;
      }
    }
    return null;
  }

  /// Opens the canonical read-only marketplace search without creating a support ticket,
  /// preserving the active conversation and draft text when the customer returns.
  Future<void> openProductDiscovery({
    String? query,
    String? brand,
    String? category,
  }) async {
    if (!valid) return;
    final trimmedQuery = query?.trim();
    if (trimmedQuery != null && trimmedQuery.isNotEmpty) {
      draftChatQuery = trimmedQuery;
    }
    final handler = onOpenMarketplace;
    if (handler != null) {
      await handler(
        query: (trimmedQuery?.isEmpty ?? true) ? null : trimmedQuery,
        brand: (brand?.trim().isEmpty ?? true) ? null : brand!.trim(),
        category: (category?.trim().isEmpty ?? true) ? null : category!.trim(),
      );
      return;
    }
    await openCategories(preservedDraft: trimmedQuery);
  }

  Future<void> openSafety() async {
    if (categories.isEmpty) {
      await run(() async {
        categories = await repository.categories();
        _check();
      });
    }
    if (!valid) return;
    final safety = categories.where((c) => c.safety).toList();
    if (safety.isEmpty) {
      error =
          'Safety category is unavailable. Retry support categories; do not wait for a callback for an urgent concern.';
      _notify();
      return;
    }
    chooseCategory(safety.first);
  }

  void review() {
    if (busy || !valid) return;
    final cat = selectedCategory;
    if (cat == null) {
      error = 'Select a support category.';
      _notify();
      return;
    }
    if (description.trim().isEmpty) {
      error = 'Please describe your concern.';
      _notify();
      return;
    }
    for (final field in cat.formFields) {
      if (field.required &&
          (dynamicFormValues[field.key]?.trim().isEmpty ?? true)) {
        error = 'Please fill required field: ${field.label}.';
        _notify();
        return;
      }
    }
    if (!cat.safety && cat.evidenceRequired && evidence.isEmpty) {
      error = 'Please attach supporting evidence required for ${cat.label}.';
      _notify();
      return;
    }
    _go(CareScreen.review);
  }

  Future<void> submitTicket({bool urgent = false}) async {
    await run(() async {
      final cat = selectedCategory;
      if (cat == null) {
        throw const CareException('Select a support category.');
      }
      final text = description.trim();
      if (text.isEmpty && !urgent) {
        throw const CareException('Please describe your concern.');
      }
      if (!urgent && cat.evidenceRequired && evidence.isEmpty) {
        throw CareException(
          'Please attach supporting evidence required for ${cat.label}.',
        );
      }
      final draft = _pendingTicket ??= CareTicketDraft(
        category: cat,
        subcategoryId: cat.parentId != null ? cat.id : null,
        description: text.isEmpty
            ? 'Customer reported a potential product safety concern.'
            : text,
        idempotencyKey: _uuid.v4(),
        context: selectedContext,
        evidence: List.of(evidence),
        formData: Map.of(dynamicFormValues),
      );
      await draftPersistence?.saveDraft(scope.accountId, {
        'idempotency_key': draft.idempotencyKey,
        'category_label': cat.label,
        'description': draft.description,
      });
      final result = await repository.createTicket(draft);
      _check();
      await draftPersistence?.clearDraft(scope.accountId);
      activeTicket = result;
      _pendingTicket = null;
      description = '';
      evidence = [];
      dynamicFormValues.clear();
      selectedFile = null;
      selectedCategory = null;
      _go(CareScreen.received, replace: true);
    });
  }

  Future<void> openRequests() async {
    if (busy) return;
    _go(CareScreen.requests);
    await refreshRequests();
  }

  Future<void> refreshRequests() async {
    await run(() async {
      tickets = await repository.tickets();
      _check();
      try {
        callbacks = await repository.callbacks();
        _check();
      } catch (_) {
        // Keep existing ticket list visible if callback list fails independently.
      }
    });
  }

  Future<void> openTicket(String id, {bool replace = false}) async {
    await run(() async {
      final result = await repository.ticket(id);
      _check();
      final msgs = await repository.ticketMessages(id);
      _check();
      if (activeTicket?.id != id) {
        _pendingTicketMessage = null;
        _pendingTicketMessageKey = null;
        _pendingTicketMessageId = null;
        cancellationStatusMessage = null;
      }
      activeTicket = result;
      ticketMessages = msgs;
      if (result.resolved) {
        try {
          existingFeedback = await repository.getFeedback(id);
        } catch (_) {
          existingFeedback = [];
        }
      } else {
        existingFeedback = [];
      }
      _go(CareScreen.ticket, replace: replace);
    });
  }

  Future<void> refreshTicket() async {
    final id = activeTicket?.id;
    if (id == null) return;
    await run(() async {
      activeTicket = await repository.ticket(id);
      _check();
      ticketMessages = await repository.ticketMessages(id);
      _check();
    });
  }

  Future<void> sendTicketMessage(String text) async {
    await run(() async {
      final t = activeTicket;
      if (t == null) throw const CareException('Open a request first.');
      final body = text.trim();
      if (body.isEmpty || body.length > 10000) {
        throw const CareException('Enter a message up to 10,000 characters.');
      }
      if (_pendingTicketMessageKey != null &&
          (_pendingTicketMessage != body || _pendingTicketMessageId != t.id)) {
        throw const CareException(
          'Retry the previous message before sending another.',
        );
      }
      _pendingTicketMessage = body;
      _pendingTicketMessageId = t.id;
      _pendingTicketMessageKey ??= _uuid.v4();
      await repository.sendTicketMessage(t.id, body, _pendingTicketMessageKey!);
      _check();
      ticketMessages = await repository.ticketMessages(t.id);
      _check();
      _pendingTicketMessage = null;
      _pendingTicketMessageKey = null;
      _pendingTicketMessageId = null;
    });
  }

  Future<void> submitOrderCancellation(String reason) async {
    await run(() async {
      final t = activeTicket;
      if (t == null) throw const CareException('Open a request first.');
      final orderLink = t.entityLinks
          .where((l) => l.entityType == 'ORDER')
          .firstOrNull;
      if (orderLink == null) {
        throw const CareException('No linked order found on this request.');
      }
      final res = await repository.requestCancellation(
        CareCancelRequestDraft(
          ticketId: t.id,
          orderId: orderLink.entityId,
          lineId: orderLink.lineId,
          reason: reason.trim().isEmpty
              ? 'Customer requested order cancellation'
              : reason.trim(),
          commandKey: _uuid.v4(),
        ),
      );
      _check();
      cancellationStatusMessage =
          'Cancellation request recorded (${res['execution_state'] ?? 'PROPOSED'}).';
      activeTicket = await repository.ticket(t.id);
    });
  }

  Future<void> respondToResolution(bool accept, {String? reason}) async {
    await run(() async {
      final t = activeTicket;
      if (t == null || !t.resolved) {
        throw const CareException('Resolution is not available.');
      }
      if (accept && t.status == 'CLOSED') return;
      activeTicket = await repository.resolution(
        t,
        accept: accept,
        reason: reason,
      );
      _check();
      if (accept) {
        _go(CareScreen.feedback);
      } else {
        _go(CareScreen.ticket, replace: true);
      }
    });
  }

  Future<void> submitFeedback() async {
    await run(() async {
      final t = activeTicket;
      if (t == null || !t.resolved) {
        throw const CareException('Feedback is not available.');
      }
      if (existingFeedback.isNotEmpty) {
        throw const CareException(
          'Feedback was already submitted for this cycle.',
        );
      }
      if (_feedbackKey != null && _pendingFeedbackTicket != t.id) {
        throw const CareException('A previous feedback submission is pending.');
      }
      if (_feedbackKey == null) {
        _feedbackKey = _uuid.v4();
        _pendingScore = feedbackScore;
        _pendingFeedbackComment = feedbackComment.trim();
        _pendingFeedbackTicket = t.id;
      }
      await repository.feedback(
        t.id,
        _pendingScore!,
        _feedbackKey!,
        comment: _pendingFeedbackComment,
      );
      _check();
      _feedbackKey = null;
      _pendingScore = null;
      _pendingFeedbackComment = null;
      _pendingFeedbackTicket = null;
      _go(CareScreen.feedbackDone, replace: true);
    });
  }

  Future<void> openChat({String? initialText}) async {
    if (busy) return;
    _go(CareScreen.chat);
    final ok = await run(() async {
      if (chat == null) {
        _chatStartKey ??= _uuid.v4();
        chat = await repository.startChat(
          _chatStartKey!,
          context: selectedContext,
        );
        _check();
      }
    });
    if (ok && initialText != null) await sendChat(initialText);
  }

  Future<void> refreshChat() async {
    final s = chat;
    if (s == null) {
      await openChat();
      return;
    }
    await run(() async {
      chat = await repository.chat(s.id);
      _check();
    });
  }

  Future<void> chooseContext(CareContext? value) async {
    if (busy || !valid) return;
    if (_pendingTicket != null) {
      error = 'Finish the pending submission first.';
      _notify();
      return;
    }
    if (value == null) {
      if (chatMessagePending) {
        error = 'Retry the pending message before changing context.';
        _notify();
        return;
      }
      selectedContext = null;
      _pendingIntentContinuation = null;
      _pendingIntentQuery = null;
      _pendingIntentRequiredEntity = null;
      chat = null;
      _chatStartKey = null;
      _go(CareScreen.categories);
      return;
    }
    final reqType =
        _pendingIntentContinuation?.requiredEntityType ?? _pendingIntentRequiredEntity;
    if (reqType != null && value.entityType != reqType) {
      error = 'Select a ${reqType.toLowerCase()} item to continue this request.';
      _notify();
      return;
    }
    final pendingIntent = _pendingIntentContinuation;
    final pendingQuery = _pendingIntentQuery;
    final ok = await run(() async {
      if (chat != null) {
        chat = await repository.selectContext(chat!, value);
        _check();
      }
      selectedContext = chat?.context ?? value;
      _pendingIntentRequiredEntity = null;
      if (pendingIntent == null) {
        _go(chat == null ? CareScreen.orderHelp : CareScreen.chat, replace: true);
      }
    });
    if (ok && pendingIntent != null) {
      _pendingIntentContinuation = null;
      _pendingIntentQuery = null;
      _syncIntelligenceFence();
      await _dispatchSuggestedIntent(
        pendingIntent,
        currentDraftText: pendingQuery ?? draftChatQuery ?? '',
      );
    }
  }

  Future<void> sendChat(String text, {String? actionId}) async {
    await run(() async {
      final s = chat;
      if (s == null) throw const CareException('Start a conversation first.');
      if (s.awaitsConfirmation) {
        throw const CareException(
          'Confirm or decline the pending action first.',
        );
      }
      final body = text.trim();
      if (body.isEmpty || body.length > 4000) {
        throw const CareException('Enter a message up to 4,000 characters.');
      }
      if (_pendingChatKey != null &&
          (_pendingChatText != body || _pendingChatAction != actionId)) {
        throw const CareException(
          'Retry the previous message before sending another.',
        );
      }
      final isRetry = _pendingChatKey != null;
      if (!isRetry) {
        _pendingChatCandidates =
            intelligenceController?.buildMinimalBackendCandidatePayload();
        intelligenceController?.onChatMessageSubmitted();
      }
      _pendingChatText = body;
      _pendingChatAction = actionId;
      _pendingChatKey ??= _uuid.v4();
      chat = await repository.sendChat(
        s,
        body,
        _pendingChatKey!,
        actionId: actionId,
        mlKitCandidates: _pendingChatCandidates,
      );
      _check();
      selectedContext = chat?.context ?? selectedContext;
      draftChatQuery = null;
      _clearPendingChat();
    });
  }

  Future<void> retryChat() async {
    final text = _pendingChatText;
    if (text != null) await sendChat(text, actionId: _pendingChatAction);
  }

  Future<void> confirmChat(bool confirmed) async {
    await run(() async {
      final s = chat;
      if (s == null || !s.awaitsConfirmation) {
        throw const CareException('No active confirmation.');
      }
      chat = await repository.confirmChat(s, confirmed: confirmed);
      _check();
    });
  }

  Future<void> escalateChatToTicket({String? reason}) async {
    await run(() async {
      final s = chat;
      if (s == null) throw const CareException('Start a conversation first.');
      _escalateKey ??= _uuid.v4();
      final ticket = await repository.escalateChat(
        s,
        idempotencyKey: _escalateKey!,
        reason: reason ?? 'Customer requested human follow-up',
      );
      _check();
      _escalateKey = null;
      activeTicket = ticket;
      ticketMessages = await repository.ticketMessages(ticket.id);
      _go(CareScreen.ticket, replace: true);
    });
  }

  void openEvidence({bool forTicket = false}) {
    if (busy || !valid) return;
    _evidenceForTicket = forTicket;
    _evidenceReturn = screen;
    selectedFile = null;
    _go(CareScreen.evidence);
  }

  Future<void> pickEvidence(CarePickerSource source) async {
    await run(() async {
      final f = picker;
      if (f == null) {
        throw const CareException(
          'File selection is not configured on this device.',
        );
      }
      final file = await f(source);
      _check();
      if (file == null) return;
      file.validate();
      selectedFile = file;
      final intel = intelligenceController;
      if (intel != null && intel.isMasterEnabled) {
        final attId = intel.createAttachmentInstanceId(
          filename: file.name,
          bytes: file.bytes,
        );
        unawaited(
          intel.analyzeDocument(
            bytes: file.bytes,
            mimeType: file.mimeType,
            filename: file.name,
            attachmentId: attId,
            screenTag: CareScreen.evidencePreview.name,
          ),
        );
      }
      _go(CareScreen.evidencePreview);
    });
  }

  Future<void> uploadEvidence() async {
    await run(() async {
      final file = selectedFile;
      if (file == null) throw const CareException('Choose a file first.');
      if (_evidenceForTicket && activeTicket == null) {
        throw const CareException('Open a request first.');
      }
      final result = _evidenceForTicket
          ? await repository.attachEvidence(activeTicket!.id, file)
          : await repository.stageEvidence(file);
      _check();
      if (!_evidenceForTicket) {
        evidence = [...evidence, result];
      }
      selectedFile = null;
      advisory = 'File received. Scan status: ${result.scanStatus}.';
      _go(_evidenceReturn, replace: true);
    });
  }

  void removeEvidence(String id) {
    if (!busy && !ticketPending) {
      evidence = evidence.where((e) => e.id != id).toList();
      _notify();
    }
  }

  Future<void> openHuman({String? preservedDraft}) async {
    if (busy) return;
    final text = (preservedDraft ?? draftChatQuery)?.trim();
    if (text != null && text.isNotEmpty) {
      draftChatQuery = text;
      if (callbackDetails.trim().isEmpty && !callbackPending) {
        callbackDetails = text;
      }
    }
    if (!callbackPending) {
      final fromTicket =
          screen == CareScreen.ticket ||
          screen == CareScreen.resolution ||
          screen == CareScreen.ticketConversation;
      _callbackTicketId = fromTicket
          ? activeTicket?.id
          : (screen == CareScreen.chat ? chat?.linkedTicketId : null);
      _callbackChatId = screen == CareScreen.chat ? chat?.id : null;
      _callbackContext = fromTicket ? activeTicket?.context : selectedContext;
    }
    capabilitiesLoadFailed = false;
    _go(CareScreen.human);
    final ok = await run(() async {
      capabilities = await repository.capabilities();
      _check();
      _syncDefaultCallbackSelection();
    });
    if (!ok) {
      capabilitiesLoadFailed = true;
      _notify();
    }
  }

  void _syncDefaultCallbackSelection() {
    callbackTimezone = capabilities.callbackOperatingTimezone;
    final availSlots = capabilities.eligibleSlots.where((s) => s.available).toList();
    final availAny = capabilities.anyAvailableOptions.where((s) => s.available).toList();
    final allOpts = [...availSlots, ...availAny];
    if (selectedCallbackSlot != null) {
      final stillValid = allOpts
          .where((s) => s.slotId == selectedCallbackSlot!.slotId)
          .firstOrNull;
      selectedCallbackSlot = stillValid;
    }
    if (selectedCallbackSlot == null && availSlots.isNotEmpty) {
      selectedCallbackSlot = availSlots.first;
    } else if (selectedCallbackSlot == null && availAny.isNotEmpty) {
      selectedCallbackSlot = availAny.first;
    }
    if (selectedCallbackSlot != null) {
      selectedCallbackDate = selectedCallbackSlot!.dateLocal;
      callbackPreference = selectedCallbackSlot!.asPreference;
    } else if (capabilities.availableDates.isNotEmpty) {
      selectedCallbackDate ??= capabilities.nextWorkingDayIso ?? capabilities.availableDates.first;
    }
  }

  void selectCallbackDate(String dateIso) {
    if (busy || !valid || callbackPending) return;
    selectedCallbackDate = dateIso;
    final opts = capabilities.selectableOptionsForDate(dateIso);
    final firstAvail = opts.where((s) => s.available).firstOrNull;
    selectedCallbackSlot = firstAvail;
    if (firstAvail != null) {
      callbackPreference = firstAvail.asPreference;
    }
    _notify();
  }

  void selectCallbackSlot(CareCallbackSlot slot) {
    if (busy || !valid || callbackPending || !slot.available) return;
    selectedCallbackSlot = slot;
    selectedCallbackDate = slot.dateLocal;
    callbackPreference = slot.asPreference;
    _notify();
  }

  String? get callbackTicketId => _callbackTicketId;
  CareContext? get callbackContext => _callbackContext;

  Future<void> tryLiveAgentChat() async {
    await run(() async {
      final res = await repository.requestLiveAgentChat(
        chatSessionId: _callbackChatId ?? chat?.id,
        ticketId: _callbackTicketId ?? activeTicket?.id,
        isSafetyUrgent: selectedCategory?.safety ?? false,
      );
      _check();
      final cbEnabled = res['callback_enabled'] == true;
      advisory = res['immediate_connection_available'] == true
          ? null
          : 'Live-agent chat is not enabled at launch. Your conversation context is preserved${cbEnabled ? '; request a callback below.' : '.'}';
    });
  }

  void openCallbackForm() {
    if (!busy && valid && capabilities.callbackEnabled) {
      _go(CareScreen.callbackForm);
    }
  }

  Future<void> submitCallback() async {
    await run(() async {
      final c = contact;
      if (c == null) {
        throw const CareException(
          'A verified contact number is required. Update your account details first.',
        );
      }
      if (!callbackConsent && _pendingCallback == null) {
        throw const CareException(
          'Confirm that we may contact you about this request.',
        );
      }
      final isUrgent = selectedCategory?.safety ?? false;
      if (!capabilities.callbackEnabled && !isUrgent) {
        throw const CareException(
          'Callback requests are currently unavailable.',
        );
      }
      final chosenSlot = selectedCallbackSlot;
      if (!isUrgent && chosenSlot == null && capabilities.eligibleSlots.isNotEmpty) {
        throw const CareException(
          'Select an available callback time slot first.',
        );
      }
      final draft = _pendingCallback ??= CareCallbackDraft(
        contact: c,
        preference: chosenSlot?.asPreference ?? callbackPreference,
        consent: callbackConsent,
        details: callbackDetails.trim(),
        idempotencyKey: _uuid.v4(),
        slotId: chosenSlot?.slotId,
        windowStartIso: chosenSlot?.startIso,
        windowEndIso: chosenSlot?.endIso,
        timezone: callbackTimezone,
        ticketId: _callbackTicketId,
        chatId: _callbackChatId,
        context: _callbackContext,
        domainCategory:
            selectedCategory?.domain ?? activeTicket?.domain ?? 'GENERAL',
        priority: isUrgent ? 'P0' : 'P2',
        isSafetyUrgent: isUrgent,
      );
      activeCallback = await repository.requestCallback(draft);
      _check();
      _pendingCallback = null;
      callbackConsent = false;
      callbackDetails = '';
      _go(CareScreen.callbackReceived, replace: true);
    });
  }

  Future<void> openCallback(String id) async {
    await run(() async {
      activeCallback = await repository.callback(id);
      try {
        capabilities = await repository.capabilities();
        _syncDefaultCallbackSelection();
      } catch (_) {}
      _check();
      _go(CareScreen.callbackTracking);
    });
  }

  Future<void> rescheduleActiveCallback(
    CallbackPreference nextPref, {
    CareCallbackSlot? slot,
    String? reason,
  }) async {
    final cb = activeCallback;
    if (cb == null) return;
    await run(() async {
      activeCallback = await repository.rescheduleCallback(
        cb,
        preference: slot?.asPreference ?? nextPref,
        slot: slot,
        reason: reason,
      );
      _check();
      advisory = 'Preferred callback window updated.';
    });
  }

  Future<void> cancelActiveCallback({
    String reason = 'Cancelled by customer',
  }) async {
    final cb = activeCallback;
    if (cb == null) return;
    await run(() async {
      activeCallback = await repository.cancelCallback(cb, reason: reason);
      _check();
      advisory = 'Callback request cancelled.';
    });
  }

  Future<void> openKnowledge() async {
    if (busy) return;
    _go(CareScreen.knowledge);
    await searchKnowledge();
  }

  Future<void> searchKnowledge() async {
    await run(() async {
      articles = await repository.articles(query.trim());
      _check();
    });
  }

  Future<void> openArticle(String slug) async {
    await run(() async {
      activeArticle = await repository.article(slug);
      _check();
      _go(CareScreen.article);
    });
  }

  Future<void> openFromDeepLinkToken(String token) async {
    await run(() async {
      final target = await repository.resolveDeepLink(token);
      _check();
      if (target.ticketId != null) {
        await openTicket(target.ticketId!, replace: true);
      } else if (target.callbackId != null) {
        await openCallback(target.callbackId!);
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _clearPendingChat();
    selectedFile = null;
    evidence = [];
    intelligenceController?.dispose();
    super.dispose();
  }
}
