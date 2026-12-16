/// Deterministic P0 safety escalation guidance.
///
/// Safety escalation NEVER depends on ML Kit confidence, never blocks on image
/// quality or missing evidence, and never offers medical diagnosis or treatment.
class SafetyEscalationHint {
  const SafetyEscalationHint({
    required this.triggered,
    required this.priority,
    required this.severity,
    required this.recommendedCategoryCode,
    required this.recommendedHandler,
    required this.matchedSignals,
    required this.evidenceOptional,
    required this.requiresManualFallbackAlwaysAvailable,
    this.medicalDisclaimer =
        'If anyone is experiencing severe symptoms or a medical emergency, '
        'please seek immediate medical attention from a qualified healthcare '
        'professional or local emergency services.',
  });

  const SafetyEscalationHint.none()
    : triggered = false,
      priority = 'NORMAL',
      severity = 'NONE',
      recommendedCategoryCode = '',
      recommendedHandler = '',
      matchedSignals = const [],
      evidenceOptional = true,
      requiresManualFallbackAlwaysAvailable = true,
      medicalDisclaimer = '';

  final bool triggered;
  final String priority;
  final String severity;
  final String recommendedCategoryCode;
  final String recommendedHandler;
  final List<String> matchedSignals;
  final bool evidenceOptional;
  final bool requiresManualFallbackAlwaysAvailable;
  final String medicalDisclaimer;

  Map<String, dynamic> toJson() => {
    'triggered': triggered,
    'priority': priority,
    'severity': severity,
    'recommended_category_code': recommendedCategoryCode,
    'recommended_handler': recommendedHandler,
    'matched_signals': matchedSignals,
    'evidence_optional': evidenceOptional,
    'requires_manual_fallback_always_available':
        requiresManualFallbackAlwaysAvailable,
    if (medicalDisclaimer.isNotEmpty) 'medical_disclaimer': medicalDisclaimer,
  };
}
