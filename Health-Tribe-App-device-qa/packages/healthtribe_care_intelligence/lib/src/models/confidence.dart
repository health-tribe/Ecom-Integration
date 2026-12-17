/// Separates native SDK model confidence from deterministic rule scores.
///
/// [nativeModelConfidence] MUST remain `null` when the underlying native SDK
/// (for example ML Kit Text Recognition blocks or Barcode Scanning) does not
/// supply a calibrated confidence value.
class ConfidenceBreakdown {
  const ConfidenceBreakdown({
    this.nativeModelConfidence,
    this.deterministicScore,
    this.provenanceNote,
  });

  final double? nativeModelConfidence;
  final double? deterministicScore;
  final String? provenanceNote;

  /// Best available numeric signal for ranking only (never fabricated).
  double get rankingScore => deterministicScore ?? nativeModelConfidence ?? 0.0;

  Map<String, dynamic> toJson() => {
    'native_model_confidence': nativeModelConfidence,
    'deterministic_score': deterministicScore,
    if (provenanceNote != null) 'provenance_note': provenanceNote,
  };
}

/// Account- and session-epoch-bound execution context for any analysis request.
class CareSessionScope {
  const CareSessionScope({
    required this.accountId,
    required this.sessionEpoch,
    this.supportSessionId,
    this.screenEntityType,
    this.screenEntityId,
    this.preferredLocale,
  });

  final String accountId;
  final int sessionEpoch;
  final String? supportSessionId;
  final String? screenEntityType;
  final String? screenEntityId;
  final String? preferredLocale;

  bool get isValidAccount => accountId.trim().isNotEmpty && sessionEpoch > 0;

  bool matches(CareSessionScope other) =>
      accountId == other.accountId && sessionEpoch == other.sessionEpoch;

  Map<String, dynamic> toJson() => {
    'account_id_present': accountId.isNotEmpty,
    'session_epoch': sessionEpoch,
    if (supportSessionId != null) 'support_session_id': supportSessionId,
    if (screenEntityType != null) 'screen_entity_type': screenEntityType,
    if (screenEntityId != null) 'screen_entity_id': screenEntityId,
    if (preferredLocale != null) 'preferred_locale': preferredLocale,
  };
}

/// Cooperative cancellation token checked across async orchestration steps.
class CareCancellationToken {
  CareCancellationToken({required this.jobId});

  final String jobId;
  bool _cancelled = false;
  String? _reason;

  bool get isCancelled => _cancelled;
  String? get reason => _reason;

  void cancel([String reason = 'Cancelled by caller']) {
    _cancelled = true;
    _reason = reason;
  }
}
