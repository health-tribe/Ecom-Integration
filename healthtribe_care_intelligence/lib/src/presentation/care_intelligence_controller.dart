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
/// blocking evidence previews, or performing automatic submissions.
class CareIntelligenceController extends ChangeNotifier {
  CareIntelligenceController({
    required CareIntelligenceCoordinator coordinator,
    required CareSessionScope initialScope,
  }) : _coordinator = coordinator,
       _scope = initialScope;

  final CareIntelligenceCoordinator _coordinator;
  CareSessionScope _scope;

  bool _isAnalyzing = false;
  bool _mlAssistDismissed = false;
  String? _activeJobId;
  CareCancellationToken? _activeCancellationToken;
  String? _activeAttachmentId;
  String? _activeScreenTag;
  int _requestSequence = 0;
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
  CareIntelligenceResult? get latestResult => _latestResult;
  AuthorizedContextRecord? get confirmedContextRecord =>
      _confirmedContextRecord;
  CategorySuggestion? get confirmedCategory => _confirmedCategory;

  bool isEntityConfirmed(CandidateEntity entity) =>
      _confirmedEntityKeys.contains(_entityKey(entity));

  /// Updates active attachment/screen fence and discards stale suggestions
  /// when the user navigates away, changes context, or replaces an attachment.
  void updateContextFence({
    String? attachmentId,
    String? screenTag,
    CareSessionScope? updatedScope,
  }) {
    if (_disposed) return;
    final attachmentChanged =
        attachmentId != null && attachmentId != _activeAttachmentId;
    final screenChanged = screenTag != null && screenTag != _activeScreenTag;
    final contextEntityChanged =
        updatedScope != null &&
        (updatedScope.screenEntityId != _scope.screenEntityId ||
            updatedScope.screenEntityType != _scope.screenEntityType);

    if (updatedScope != null &&
        updatedScope.accountId == _scope.accountId &&
        updatedScope.sessionEpoch == _scope.sessionEpoch) {
      _scope = updatedScope;
    }

    if (attachmentChanged || screenChanged || contextEntityChanged) {
      _cancelInFlightUiJob();
      _activeAttachmentId = attachmentId;
      _activeScreenTag = screenTag;
      _resetState();
      _notifySafely();
    }
  }

  /// Syncs controller UI state with host auth session updates.
  Future<void> onHostSessionChanged(CareSessionScope? nextScope) async {
    if (_disposed) return;
    _cancelInFlightUiJob();
    if (nextScope == null) {
      await _coordinator.clearSession(
        accountId: _scope.accountId,
        sessionEpoch: _scope.sessionEpoch,
      );
      _resetState();
      _notifySafely();
      return;
    }
    if (_scope.accountId != nextScope.accountId ||
        _scope.sessionEpoch != nextScope.sessionEpoch) {
      _scope = nextScope;
      _resetState();
      _notifySafely();
    } else {
      _scope = nextScope;
    }
  }

  /// Legacy compatibility helper delegating strictly to [onHostSessionChanged].
  Future<void> updateSessionScope(CareSessionScope nextScope) async {
    await _coordinator.setAuthenticatedSession(nextScope);
    await onHostSessionChanged(nextScope);
  }

  Future<CareIntelligenceResult?> analyzeText(
    String text, {
    String? screenTag,
    String? explicitSelectedEntityId,
    String? explicitSelectedEntityType,
  }) async {
    if (_disposed || _mlAssistDismissed || !isMasterEnabled) return null;
    final seq = ++_requestSequence;
    if (screenTag != null) _activeScreenTag = screenTag;
    final capturedScope = _scope;
    final capturedScreen = _activeScreenTag;
    _cancelInFlightUiJob();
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
      capturedScope: capturedScope,
      capturedAttachmentId: _activeAttachmentId,
      capturedScreen: capturedScreen,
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
    if (_disposed || _mlAssistDismissed || !isMasterEnabled) return null;
    final seq = ++_requestSequence;
    if (attachmentId != null) _activeAttachmentId = attachmentId;
    if (screenTag != null) _activeScreenTag = screenTag;
    final capturedScope = _scope;
    final capturedAttachment = _activeAttachmentId;
    final capturedScreen = _activeScreenTag;
    _cancelInFlightUiJob();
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
      capturedScope: capturedScope,
      capturedAttachmentId: capturedAttachment,
      capturedScreen: capturedScreen,
      result: result,
    );
  }

  /// Non-blocking document/attachment analysis fenced by [attachmentId] and
  /// [screenTag]. Safe to fire with `unawaited(...)` immediately after rendering
  /// the normal manual evidence preview.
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
    if (_disposed || _mlAssistDismissed || !isMasterEnabled) return null;
    final seq = ++_requestSequence;
    _activeAttachmentId = attachmentId ?? filename ?? 'att_$seq';
    if (screenTag != null) _activeScreenTag = screenTag;
    final capturedScope = _scope;
    final capturedAttachment = _activeAttachmentId;
    final capturedScreen = _activeScreenTag;
    _cancelInFlightUiJob();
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
      capturedScope: capturedScope,
      capturedAttachmentId: capturedAttachment,
      capturedScreen: capturedScreen,
      result: result,
    );
  }

  CareIntelligenceResult? _acceptIfUnfenced({
    required int seq,
    required CareSessionScope capturedScope,
    required String? capturedAttachmentId,
    required String? capturedScreen,
    required CareIntelligenceResult result,
  }) {
    if (_disposed ||
        seq != _requestSequence ||
        !_scope.matches(capturedScope) ||
        _activeAttachmentId != capturedAttachmentId ||
        _activeScreenTag != capturedScreen ||
        result.status == AnalysisStatus.cancelled) {
      return null;
    }
    _activeJobId = result.jobId;
    _isAnalyzing = false;
    _latestResult = result;
    _notifySafely();
    return result;
  }

  /// Produces minimal backend-approved `ml_kit_candidates` payload strictly
  /// omitting raw OCR text and unconfirmed/forbidden fields.
  Map<String, dynamic>? buildMinimalBackendCandidatePayload() {
    final res = _latestResult;
    if (res == null || _mlAssistDismissed || !isMasterEnabled) return null;
    final confirmedEntities = (res.entityResult?.entities ?? const [])
        .where(isEntityConfirmed)
        .toList(growable: false);
    return res.toBackendCandidatePayload(
      customerConfirmed:
          confirmedEntities.isNotEmpty ||
          _confirmedContextRecord != null ||
          _confirmedCategory != null,
      onlyConfirmedEntities: confirmedEntities.isNotEmpty
          ? confirmedEntities
          : null,
      selectedContext: _confirmedContextRecord,
      selectedCategory: _confirmedCategory,
    );
  }

  void confirmEntity(CandidateEntity entity) {
    _confirmedEntityKeys.add(_entityKey(entity));
    _notifySafely();
  }

  void rejectEntity(CandidateEntity entity) {
    _confirmedEntityKeys.remove(_entityKey(entity));
    _notifySafely();
  }

  void selectContextRecord(AuthorizedContextRecord record) {
    _confirmedContextRecord = record;
    _notifySafely();
  }

  void selectCategory(CategorySuggestion category) {
    _confirmedCategory = category;
    _notifySafely();
  }

  void continueWithoutMlAssistance() {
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
    _cancelInFlightUiJob();
    super.dispose();
  }
}
