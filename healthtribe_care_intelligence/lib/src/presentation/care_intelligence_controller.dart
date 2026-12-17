import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../models/analysis_status.dart';
import '../models/confidence.dart';
import '../models/context_models.dart';
import '../models/entity_models.dart';
import '../models/intelligence_result.dart';
import '../models/intent_models.dart';
import '../orchestration/care_intelligence_coordinator.dart';

/// Presentation-layer state controller bridging [CareIntelligenceCoordinator]
/// into Health Tribe Customer Care screens without replacing existing screens,
/// blocking evidence previews, binding authentication sessions, or performing
/// automatic submissions.
class CareIntelligenceController extends ChangeNotifier {
  CareIntelligenceController({
    required CareIntelligenceCoordinator coordinator,
    required CareSessionScope initialScope,
    String? initialScreenTag,
    String? initialChatSessionId,
  }) : _coordinator = coordinator,
       _scope = initialScope,
       _activeScreenTag = initialScreenTag,
       _activeChatSessionId = initialChatSessionId;

  final CareIntelligenceCoordinator _coordinator;
  CareSessionScope _scope;

  bool _isAnalyzing = false;
  bool _mlAssistDismissed = false;
  String? _activeJobId;
  CareCancellationToken? _activeCancellationToken;
  Timer? _chatDebounceTimer;
  String _lastDraftText = '';
  String? _activeAttachmentId;
  String? _activeScreenTag;
  String? _activeChatSessionId;
  String? _activeCategoryCode;
  int _requestSequence = 0;
  int _messageRevision = 0;
  int _attachmentSequence = 0;
  int? _resultRevision;
  String? _resultAttachmentId;
  CareIntelligenceResult? _latestResult;

  final Set<String> _confirmedEntityKeys = {};
  AuthorizedContextRecord? _confirmedContextRecord;
  CategorySuggestion? _confirmedCategory;
  bool _disposed = false;

  bool get isMasterEnabled => _coordinator.config.flags.masterEnabled;
  bool get isAnalyzing => isMasterEnabled && _isAnalyzing;
  bool get mlAssistDismissed => _mlAssistDismissed;
  CareSessionScope get scope => _scope;
  String? get activeAttachmentId => _activeAttachmentId;
  String? get activeScreenTag => _activeScreenTag;
  String? get activeChatSessionId => _activeChatSessionId;
  String? get activeCategoryCode => _activeCategoryCode;
  int get messageRevision => _messageRevision;
  int? get resultRevision => _resultRevision;
  CareIntelligenceResult? get latestResult =>
      isMasterEnabled ? _latestResult : null;
  AuthorizedContextRecord? get confirmedContextRecord =>
      _confirmedContextRecord;
  CategorySuggestion? get confirmedCategory => _confirmedCategory;

  bool isEntityConfirmed(CandidateEntity entity) =>
      _confirmedEntityKeys.contains(_entityKey(entity));

  /// Generates a collision-resistant, per-instance attachment identifier using
  /// SHA-256 of the content (or path) combined with a monotonic instance counter.
  String createAttachmentInstanceId({
    String? filename,
    Uint8List? bytes,
    String? filePath,
  }) {
    final seq = ++_attachmentSequence;
    final digest = bytes != null && bytes.isNotEmpty
        ? sha256.convert(bytes).toString().substring(0, 12)
        : sha256
              .convert(utf8.encode('${filePath ?? ''}:${filename ?? ''}:$seq'))
              .toString()
              .substring(0, 12);
    return 'att_${seq}_$digest';
  }

  /// Updates active attachment, screen, category, chat session, or verified
  /// context fence, discarding stale suggestions and confirmations immediately
  /// whenever any relevant fence dimension changes.
  void updateContextFence({
    String? attachmentId,
    String? screenTag,
    String? chatSessionId,
    String? hostCategoryCode,
    bool clearCategory = false,
    CareSessionScope? updatedScope,
    bool clearScreenContext = false,
  }) {
    if (_disposed) return;
    final attachmentChanged =
        attachmentId != null && attachmentId != _activeAttachmentId;
    final screenChanged = screenTag != null && screenTag != _activeScreenTag;
    final chatSessionChanged =
        chatSessionId != null && chatSessionId != _activeChatSessionId;
    final nextCategory = clearCategory
        ? null
        : (hostCategoryCode ?? _activeCategoryCode);
    final categoryChanged = nextCategory != _activeCategoryCode;

    final currentEntityKey =
        '${_scope.screenEntityType ?? ''}::${_scope.screenEntityId ?? ''}';
    var nextScope = _scope;
    if (clearScreenContext) {
      nextScope = CareSessionScope(
        accountId: _scope.accountId,
        sessionEpoch: _scope.sessionEpoch,
        preferredLocale: _scope.preferredLocale,
      );
    } else if (updatedScope != null &&
        updatedScope.accountId == _scope.accountId &&
        updatedScope.sessionEpoch == _scope.sessionEpoch) {
      nextScope = updatedScope;
    }
    final nextEntityKey =
        '${nextScope.screenEntityType ?? ''}::${nextScope.screenEntityId ?? ''}';
    final contextEntityChanged = nextEntityKey != currentEntityKey;

    _scope = nextScope;
    _activeCategoryCode = nextCategory;

    if (attachmentChanged ||
        screenChanged ||
        chatSessionChanged ||
        categoryChanged ||
        contextEntityChanged) {
      _chatDebounceTimer?.cancel();
      _chatDebounceTimer = null;
      _messageRevision++;
      _cancelInFlightUiJob();
      if (attachmentId != null) _activeAttachmentId = attachmentId;
      if (screenTag != null) _activeScreenTag = screenTag;
      if (chatSessionId != null) _activeChatSessionId = chatSessionId;
      _resetState();
      _notifySafely();
    }
  }

  /// Syncs controller UI state ONLY by observing host auth lifecycle updates.
  ///
  /// UI controllers must NEVER establish or mutate coordinator session binding
  /// directly; host auth providers call `setAuthenticatedSession`/`clearSession`.
  Future<void> onHostSessionChanged(CareSessionScope? nextScope) async {
    if (_disposed) return;
    _chatDebounceTimer?.cancel();
    _chatDebounceTimer = null;
    _messageRevision++;
    _cancelInFlightUiJob();
    if (nextScope == null) {
      _activeAttachmentId = null;
      _resetState();
      _notifySafely();
      return;
    }
    if (_scope.accountId != nextScope.accountId ||
        _scope.sessionEpoch != nextScope.sessionEpoch) {
      _scope = nextScope;
      _activeAttachmentId = null;
      _resetState();
      _notifySafely();
    } else {
      _scope = nextScope;
    }
  }

  /// Debounced handler wired to host chat text input.
  ///
  /// Cancels any stale timer/analysis + clears previous confirmations immediately
  /// whenever the customer edits the message so candidates cannot leak between
  /// revisions, while keeping keystrokes cheap via [debounce].
  void onChatDraftChanged(
    String text, {
    String? screenTag,
    Duration debounce = const Duration(milliseconds: 250),
  }) {
    if (_disposed) return;
    if (text == _lastDraftText) return;
    _lastDraftText = text;
    _messageRevision++;
    _chatDebounceTimer?.cancel();
    _chatDebounceTimer = null;
    _cancelInFlightUiJob();
    _resetState();
    _notifySafely();

    if (_mlAssistDismissed || !isMasterEnabled || text.trim().isEmpty) {
      return;
    }

    final scheduledRev = _messageRevision;
    final targetScreen = screenTag ?? _activeScreenTag;
    _chatDebounceTimer = Timer(debounce, () {
      if (_disposed ||
          _mlAssistDismissed ||
          !isMasterEnabled ||
          scheduledRev != _messageRevision) {
        return;
      }
      unawaited(
        _runAnalyzeText(text, screenTag: targetScreen, revision: scheduledRev),
      );
    });
  }

  /// Resets draft-specific analysis and confirmations immediately when the user
  /// submits a chat message, without delaying submission.
  void onChatMessageSubmitted() {
    if (_disposed) return;
    _lastDraftText = '';
    _messageRevision++;
    _chatDebounceTimer?.cancel();
    _chatDebounceTimer = null;
    _cancelInFlightUiJob();
    _resetState();
    _notifySafely();
  }

  Future<CareIntelligenceResult?> analyzeText(
    String text, {
    String? screenTag,
    String? explicitSelectedEntityId,
    String? explicitSelectedEntityType,
  }) async {
    if (_disposed || _mlAssistDismissed || !isMasterEnabled) {
      _resetState();
      _notifySafely();
      return null;
    }
    _chatDebounceTimer?.cancel();
    _chatDebounceTimer = null;
    _lastDraftText = text;
    final rev = ++_messageRevision;
    return _runAnalyzeText(
      text,
      screenTag: screenTag,
      revision: rev,
      explicitSelectedEntityId: explicitSelectedEntityId,
      explicitSelectedEntityType: explicitSelectedEntityType,
    );
  }

  Future<CareIntelligenceResult?> _runAnalyzeText(
    String text, {
    String? screenTag,
    required int revision,
    String? explicitSelectedEntityId,
    String? explicitSelectedEntityType,
  }) async {
    if (_disposed || _mlAssistDismissed || !isMasterEnabled) return null;
    final seq = ++_requestSequence;
    if (screenTag != null) _activeScreenTag = screenTag;
    final capturedScope = _scope;
    final capturedScreen = _activeScreenTag;
    final capturedAttachment = _activeAttachmentId;
    final capturedChatSession = _activeChatSessionId;
    final capturedCategory = _activeCategoryCode;

    _cancelInFlightUiJob();
    _resetState();
    final token = CareCancellationToken(jobId: 'ui_text_$seq');
    _activeCancellationToken = token;

    _isAnalyzing = true;
    _notifySafely();

    final result = await _coordinator.analyzeText(
      CareTextAnalysisRequest(
        text: text,
        scope: capturedScope,
        cancellationToken: token,
        explicitSelectedEntityId: explicitSelectedEntityId,
        explicitSelectedEntityType: explicitSelectedEntityType,
      ),
    );
    return _acceptIfUnfenced(
      seq: seq,
      capturedRevision: revision,
      capturedScope: capturedScope,
      capturedAttachmentId: capturedAttachment,
      capturedScreen: capturedScreen,
      capturedChatSession: capturedChatSession,
      capturedCategory: capturedCategory,
      result: result,
    );
  }

  Future<CareIntelligenceResult?> analyzeImage({
    String? filePath,
    Uint8List? bytes,
    String? mimeType,
    String? filename,
    String? attachmentId,
    String? screenTag,
    int exifOrientationDegrees = 0,
    String? explicitSelectedEntityId,
    String? explicitSelectedEntityType,
  }) async {
    if (_disposed || _mlAssistDismissed || !isMasterEnabled) {
      _resetState();
      _notifySafely();
      return null;
    }
    _chatDebounceTimer?.cancel();
    _chatDebounceTimer = null;
    final rev = ++_messageRevision;
    final seq = ++_requestSequence;
    _activeAttachmentId =
        attachmentId ??
        createAttachmentInstanceId(
          filename: filename,
          bytes: bytes,
          filePath: filePath,
        );
    if (screenTag != null) _activeScreenTag = screenTag;
    final capturedScope = _scope;
    final capturedAttachment = _activeAttachmentId;
    final capturedScreen = _activeScreenTag;
    final capturedChatSession = _activeChatSessionId;
    final capturedCategory = _activeCategoryCode;

    _cancelInFlightUiJob();
    _resetState();
    final token = CareCancellationToken(jobId: 'ui_img_$seq');
    _activeCancellationToken = token;

    _isAnalyzing = true;
    _notifySafely();

    final result = await _coordinator.analyzeImage(
      CareImageAnalysisRequest(
        scope: capturedScope,
        filePath: filePath,
        bytes: bytes,
        mimeType: mimeType,
        filename: filename,
        exifOrientationDegrees: exifOrientationDegrees,
        cancellationToken: token,
        explicitSelectedEntityId: explicitSelectedEntityId,
        explicitSelectedEntityType: explicitSelectedEntityType,
      ),
    );
    return _acceptIfUnfenced(
      seq: seq,
      capturedRevision: rev,
      capturedScope: capturedScope,
      capturedAttachmentId: capturedAttachment,
      capturedScreen: capturedScreen,
      capturedChatSession: capturedChatSession,
      capturedCategory: capturedCategory,
      result: result,
    );
  }

  /// Non-blocking document/attachment analysis fenced by unique [attachmentId]
  /// (content SHA-256 + instance sequence) and [screenTag]. Safe to fire with
  /// `unawaited(...)` immediately after rendering the manual evidence preview.
  Future<CareIntelligenceResult?> analyzeDocument({
    String? filePath,
    Uint8List? bytes,
    required String mimeType,
    String? filename,
    String? attachmentId,
    String? screenTag,
    String? explicitSelectedEntityId,
    String? explicitSelectedEntityType,
  }) async {
    if (_disposed || _mlAssistDismissed || !isMasterEnabled) {
      _resetState();
      _notifySafely();
      return null;
    }
    _chatDebounceTimer?.cancel();
    _chatDebounceTimer = null;
    final rev = ++_messageRevision;
    final seq = ++_requestSequence;
    _activeAttachmentId =
        attachmentId ??
        createAttachmentInstanceId(
          filename: filename,
          bytes: bytes,
          filePath: filePath,
        );
    if (screenTag != null) _activeScreenTag = screenTag;
    final capturedScope = _scope;
    final capturedAttachment = _activeAttachmentId;
    final capturedScreen = _activeScreenTag;
    final capturedChatSession = _activeChatSessionId;
    final capturedCategory = _activeCategoryCode;

    _cancelInFlightUiJob();
    _resetState();
    final token = CareCancellationToken(jobId: 'ui_doc_$seq');
    _activeCancellationToken = token;

    _isAnalyzing = true;
    _notifySafely();

    final result = await _coordinator.analyzeDocument(
      CareDocumentAnalysisRequest(
        scope: capturedScope,
        filePath: filePath,
        bytes: bytes,
        mimeType: mimeType,
        filename: filename,
        cancellationToken: token,
        explicitSelectedEntityId: explicitSelectedEntityId,
        explicitSelectedEntityType: explicitSelectedEntityType,
      ),
    );
    return _acceptIfUnfenced(
      seq: seq,
      capturedRevision: rev,
      capturedScope: capturedScope,
      capturedAttachmentId: capturedAttachment,
      capturedScreen: capturedScreen,
      capturedChatSession: capturedChatSession,
      capturedCategory: capturedCategory,
      result: result,
    );
  }

  CareIntelligenceResult? _acceptIfUnfenced({
    required int seq,
    required int capturedRevision,
    required CareSessionScope capturedScope,
    required String? capturedAttachmentId,
    required String? capturedScreen,
    required String? capturedChatSession,
    required String? capturedCategory,
    required CareIntelligenceResult result,
  }) {
    if (_disposed ||
        !isMasterEnabled ||
        _mlAssistDismissed ||
        seq != _requestSequence ||
        capturedRevision != _messageRevision ||
        !_scope.matches(capturedScope) ||
        _activeAttachmentId != capturedAttachmentId ||
        _activeScreenTag != capturedScreen ||
        _activeChatSessionId != capturedChatSession ||
        _activeCategoryCode != capturedCategory ||
        result.status == AnalysisStatus.cancelled) {
      if (!_disposed && seq == _requestSequence) {
        _isAnalyzing = false;
        if (!isMasterEnabled) _resetState();
        _notifySafely();
      }
      return null;
    }
    _activeJobId = result.jobId;
    _isAnalyzing = false;
    _resultRevision = capturedRevision;
    _resultAttachmentId = capturedAttachmentId;
    _latestResult = result;
    _notifySafely();
    return result;
  }

  /// Produces minimal backend-approved `ml_kit_candidates` payload strictly
  /// restricted to current-revision / current-attachment explicitly confirmed
  /// selections. Zero confirmed entities => zero submitted entity candidates.
  Map<String, dynamic>? buildMinimalBackendCandidatePayload() {
    final res = _latestResult;
    if (res == null ||
        _mlAssistDismissed ||
        !isMasterEnabled ||
        _resultRevision != _messageRevision ||
        _resultAttachmentId != _activeAttachmentId) {
      return null;
    }
    final confirmedEntities = (res.entityResult?.entities ?? const [])
        .where(isEntityConfirmed)
        .toList(growable: false);
    final anyExplicitConfirmation =
        confirmedEntities.isNotEmpty ||
        _confirmedContextRecord != null ||
        _confirmedCategory != null;
    if (!anyExplicitConfirmation && !res.safetyHint.triggered) {
      return null;
    }
    return res.toBackendCandidatePayload(
      customerConfirmed: anyExplicitConfirmation,
      onlyConfirmedEntities: confirmedEntities,
      selectedContext: _confirmedContextRecord,
      selectedCategory: _confirmedCategory,
      messageRevision: _resultRevision,
      attachmentInstanceId: _resultAttachmentId,
    );
  }

  void confirmEntity(CandidateEntity entity) {
    if (_disposed || !isMasterEnabled || _latestResult == null) return;
    _confirmedEntityKeys.add(_entityKey(entity));
    _notifySafely();
  }

  void rejectEntity(CandidateEntity entity) {
    if (_disposed) return;
    _confirmedEntityKeys.remove(_entityKey(entity));
    _notifySafely();
  }

  void selectContextRecord(AuthorizedContextRecord record) {
    if (_disposed || !isMasterEnabled || _latestResult == null) return;
    _confirmedContextRecord = record;
    _notifySafely();
  }

  void selectCategory(CategorySuggestion category) {
    if (_disposed || !isMasterEnabled || _latestResult == null) return;
    if (_resultRevision != _messageRevision ||
        _resultAttachmentId != _activeAttachmentId) {
      return;
    }
    _confirmedCategory = category;
    _notifySafely();
  }

  /// Validates and records a customer-selected ranked intent CTA ONLY when
  /// tied to the current active message revision and attachment fence.
  CandidateIntent? selectIntentCta(CandidateIntent intent) {
    if (_disposed ||
        !isMasterEnabled ||
        _mlAssistDismissed ||
        _latestResult == null) {
      return null;
    }
    if (_resultRevision != _messageRevision ||
        _resultAttachmentId != _activeAttachmentId) {
      return null;
    }
    final catMatch = (_latestResult?.categoryResult?.suggestions ?? const [])
        .where((c) => c.categoryCode == intent.suggestedCategoryCode)
        .toList(growable: false);
    if (catMatch.isNotEmpty) {
      _confirmedCategory = catMatch.first;
      _notifySafely();
    }
    return intent;
  }

  void continueWithoutMlAssistance() {
    _chatDebounceTimer?.cancel();
    _chatDebounceTimer = null;
    _messageRevision++;
    _cancelInFlightUiJob();
    _mlAssistDismissed = true;
    _resetState();
    _notifySafely();
  }

  void reEnableMlAssistance() {
    _mlAssistDismissed = false;
    _notifySafely();
  }

  void clearCurrentSuggestions() {
    _chatDebounceTimer?.cancel();
    _chatDebounceTimer = null;
    _messageRevision++;
    _cancelInFlightUiJob();
    _resetState();
    _notifySafely();
  }

  void _cancelInFlightUiJob() {
    _activeCancellationToken?.cancel('UI context or attachment changed');
    _activeCancellationToken = null;
    if (_activeJobId != null) {
      _coordinator.cancelAnalysis(_activeJobId!);
    }
  }

  void _resetState() {
    _isAnalyzing = false;
    _activeJobId = null;
    _resultRevision = null;
    _resultAttachmentId = null;
    _latestResult = null;
    _confirmedEntityKeys.clear();
    _confirmedContextRecord = null;
    _confirmedCategory = null;
  }

  void _notifySafely() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  static String _entityKey(CandidateEntity e) =>
      '${e.entityType.wireValue}::${e.normalizedValue}';

  @override
  void dispose() {
    _disposed = true;
    _chatDebounceTimer?.cancel();
    _chatDebounceTimer = null;
    _cancelInFlightUiJob();
    _resetState();
    super.dispose();
  }
}
