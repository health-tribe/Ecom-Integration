import 'analysis_status.dart';
import 'entity_models.dart';

/// Strict 5-tier context resolution priority from Phase 2B/4C contracts.
enum ContextPriorityTier {
  verifiedScreenContext(1, 'VERIFIED_SCREEN_CONTEXT'),
  activeSupportSession(2, 'ACTIVE_SUPPORT_SESSION'),
  explicitCustomerSelected(3, 'EXPLICIT_CUSTOMER_SELECTED'),
  extractedCandidate(4, 'EXTRACTED_CANDIDATE'),
  authorizedRecentRecord(5, 'AUTHORIZED_RECENT_RECORD');

  const ContextPriorityTier(this.rank, this.wireValue);
  final int rank;
  final String wireValue;
}

enum ContextValidationOutcome {
  matched('MATCHED'),
  unknownCandidate('UNKNOWN_CANDIDATE'),
  multipleMatches('MULTIPLE_MATCHES'),
  conflictingContext('CONFLICTING_CONTEXT'),
  foreignAccountRejected('FOREIGN_ACCOUNT_REJECTED'),
  capabilityMissing('CAPABILITY_MISSING'),
  sessionExpired('SESSION_EXPIRED'),
  accountSwitched('ACCOUNT_SWITCHED'),
  noCandidates('NO_CANDIDATES');

  const ContextValidationOutcome(this.wireValue);
  final String wireValue;
}

class AuthorizedContextRecord {
  const AuthorizedContextRecord({
    required this.entityType,
    required this.entityId,
    required this.accountId,
    required this.displayLabel,
    this.externalRef,
    this.awbNumber,
    this.paymentRef,
    this.sku,
    this.statusLabel,
    this.priorityTier = ContextPriorityTier.authorizedRecentRecord,
  });

  final String entityType;
  final String entityId;
  final String accountId;
  final String displayLabel;
  final String? externalRef;
  final String? awbNumber;
  final String? paymentRef;
  final String? sku;
  final String? statusLabel;
  final ContextPriorityTier priorityTier;

  Map<String, dynamic> toJson() => {
    'entity_type': entityType,
    'entity_id': entityId,
    'display_label': displayLabel,
    if (externalRef != null) 'external_ref': externalRef,
    if (statusLabel != null) 'status_label': statusLabel,
    'priority_tier': priorityTier.wireValue,
  };
}

class ContextValidationMatch {
  const ContextValidationMatch({
    required this.candidate,
    required this.record,
    required this.priorityTier,
    required this.requiresCustomerConfirmation,
  });

  final CandidateEntity candidate;
  final AuthorizedContextRecord record;
  final ContextPriorityTier priorityTier;
  final bool requiresCustomerConfirmation;

  Map<String, dynamic> toJson() => {
    'candidate': candidate.toJson(),
    'record': record.toJson(),
    'priority_tier': priorityTier.wireValue,
    'requires_customer_confirmation': requiresCustomerConfirmation,
  };
}

class ContextValidationResult {
  const ContextValidationResult({
    required this.status,
    required this.outcome,
    required this.authoritativeContext,
    required this.matches,
    required this.rejectedForeignCount,
    required this.requiresCustomerSelection,
    this.conflictDetails,
    this.missingCapabilityName,
    this.advisoryMessage,
  });

  final AnalysisStatus status;
  final ContextValidationOutcome outcome;
  final AuthorizedContextRecord? authoritativeContext;
  final List<ContextValidationMatch> matches;
  final int rejectedForeignCount;
  final bool requiresCustomerSelection;
  final String? conflictDetails;
  final String? missingCapabilityName;
  final String? advisoryMessage;

  Map<String, dynamic> toJson() => {
    'status': status.wireValue,
    'outcome': outcome.wireValue,
    if (authoritativeContext != null)
      'authoritative_context': authoritativeContext!.toJson(),
    'matches': matches.map((m) => m.toJson()).toList(growable: false),
    'rejected_foreign_count': rejectedForeignCount,
    'requires_customer_selection': requiresCustomerSelection,
    if (conflictDetails != null) 'conflict_details': conflictDetails,
    if (missingCapabilityName != null)
      'missing_capability_name': missingCapabilityName,
    if (advisoryMessage != null) 'advisory_message': advisoryMessage,
  };
}
