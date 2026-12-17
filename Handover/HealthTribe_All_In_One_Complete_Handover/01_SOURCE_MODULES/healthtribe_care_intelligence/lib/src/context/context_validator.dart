import '../contracts/adapter_contracts.dart';
import '../models/analysis_status.dart';
import '../models/confidence.dart';
import '../models/context_models.dart';
import '../models/entity_models.dart';

/// In-memory / authorized-record backed implementation of [CareContextValidationAdapter]
/// enforcing Phase ML-G's 5-tier context priority and strict account/epoch isolation.
class AuthorizedRecordContextValidator implements CareContextValidationAdapter {
  AuthorizedRecordContextValidator({
    required Future<List<AuthorizedContextRecord>> Function(
      CareSessionScope scope,
    )
    fetchCustomerRecords,
    Future<bool> Function(String candidateValue)? isForeignOwnedRecord,
    this.missingCapabilities = const {},
    this.isSessionExpired,
  }) : _fetchCustomerRecords = fetchCustomerRecords,
       _isForeignOwnedRecord = isForeignOwnedRecord;

  final Future<List<AuthorizedContextRecord>> Function(CareSessionScope scope)
  _fetchCustomerRecords;

  /// Optional test/local-reference oracle to simulate backend 404 ownership
  /// rejection without disclosing foreign record data.
  final Future<bool> Function(String candidateValue)? _isForeignOwnedRecord;
  final Set<String> missingCapabilities;
  final bool Function(CareSessionScope scope)? isSessionExpired;

  @override
  Future<ContextValidationResult> validateCandidates({
    required CareSessionScope scope,
    required List<CandidateEntity> candidates,
    String? explicitSelectedEntityId,
    String? explicitSelectedEntityType,
    CareCancellationToken? cancellationToken,
  }) async {
    if (cancellationToken?.isCancelled == true) {
      return const ContextValidationResult(
        status: AnalysisStatus.cancelled,
        outcome: ContextValidationOutcome.noCandidates,
        authoritativeContext: null,
        matches: [],
        rejectedForeignCount: 0,
        requiresCustomerSelection: false,
      );
    }

    if (!scope.isValidAccount || (isSessionExpired?.call(scope) ?? false)) {
      return const ContextValidationResult(
        status: AnalysisStatus.error,
        outcome: ContextValidationOutcome.sessionExpired,
        authoritativeContext: null,
        matches: [],
        rejectedForeignCount: 0,
        requiresCustomerSelection: false,
        advisoryMessage: 'Session is expired or unauthenticated.',
      );
    }

    final records = await _fetchCustomerRecords(scope);
    if (cancellationToken?.isCancelled == true) {
      return const ContextValidationResult(
        status: AnalysisStatus.cancelled,
        outcome: ContextValidationOutcome.accountSwitched,
        authoritativeContext: null,
        matches: [],
        rejectedForeignCount: 0,
        requiresCustomerSelection: false,
      );
    }

    // Strict ownership filter: never accept records belonging to another account.
    final ownedRecords = records
        .where((r) => r.accountId == scope.accountId)
        .toList(growable: false);

    // Priority 1: Existing verified screen context (never silently replaced by OCR).
    AuthorizedContextRecord? screenRecord;
    if (scope.screenEntityId != null && scope.screenEntityId!.isNotEmpty) {
      screenRecord = _findOwnedById(
        ownedRecords,
        scope.screenEntityId!,
        entityType: scope.screenEntityType,
      );
    }

    // Priority 2: Active verified support session context.
    AuthorizedContextRecord? sessionRecord;
    if (scope.supportSessionId != null && scope.supportSessionId!.isNotEmpty) {
      sessionRecord = _findOwnedById(ownedRecords, scope.supportSessionId!);
    }

    // Priority 3: Explicit customer-selected context.
    AuthorizedContextRecord? explicitRecord;
    if (explicitSelectedEntityId != null &&
        explicitSelectedEntityId.isNotEmpty) {
      explicitRecord = _findOwnedById(
        ownedRecords,
        explicitSelectedEntityId,
        entityType: explicitSelectedEntityType,
      );
    }

    // Match extracted candidate entities against customer's authorized records ONLY.
    final linkableCandidates = candidates
        .where(
          (c) =>
              c.entityType == CareEntityType.healthTribeOrderId ||
              c.entityType == CareEntityType.partnerOrderId ||
              c.entityType == CareEntityType.shipmentId ||
              c.entityType == CareEntityType.awbTrackingRef ||
              c.entityType == CareEntityType.paymentId ||
              c.entityType == CareEntityType.refundId ||
              c.entityType == CareEntityType.supportTicketRef ||
              c.entityType == CareEntityType.callbackRef ||
              c.entityType == CareEntityType.sku,
        )
        .toList(growable: false);

    final matches = <ContextValidationMatch>[];
    var rejectedForeign = 0;

    for (final cand in linkableCandidates) {
      // Check capability boundary (e.g., if SKU or AWB lookup capability is disabled).
      if (cand.entityType == CareEntityType.sku &&
          missingCapabilities.contains('catalog.sku_lookup')) {
        return ContextValidationResult(
          status: AnalysisStatus.partialResult,
          outcome: ContextValidationOutcome.capabilityMissing,
          authoritativeContext: screenRecord ?? explicitRecord ?? sessionRecord,
          matches: matches,
          rejectedForeignCount: rejectedForeign,
          requiresCustomerSelection: false,
          missingCapabilityName: 'catalog.sku_lookup',
          advisoryMessage:
              'SKU verification capability is currently unavailable; candidate retained for manual review.',
        );
      }

      final matchedOwned = _matchCandidateToOwned(cand, ownedRecords);
      if (matchedOwned != null) {
        matches.add(
          ContextValidationMatch(
            candidate: cand.copyWith(
              validationStatus: ValidationStatus.verifiedOwned,
            ),
            record: matchedOwned,
            priorityTier: ContextPriorityTier.extractedCandidate,
            requiresCustomerConfirmation: true,
          ),
        );
        continue;
      }

      // Check if candidate matches a foreign record without leaking foreign data.
      final foreignHit =
          records.any(
            (r) =>
                r.accountId != scope.accountId &&
                _recordMatchesValue(r, cand.normalizedValue),
          ) ||
          (await _isForeignOwnedRecord?.call(cand.normalizedValue) ?? false);

      if (foreignHit) {
        rejectedForeign++;
      }
    }

    final authoritative = screenRecord ?? sessionRecord ?? explicitRecord;

    // Conflict guard: if verified screen context exists and OCR found a DIFFERENT order/entity,
    // keep screen context authoritative and flag conflict for explicit user choice.
    if (screenRecord != null && matches.isNotEmpty) {
      final conflicting = matches.where(
        (m) => m.record.entityId != screenRecord!.entityId,
      );
      if (conflicting.isNotEmpty) {
        return ContextValidationResult(
          status: AnalysisStatus.ambiguous,
          outcome: ContextValidationOutcome.conflictingContext,
          authoritativeContext: screenRecord,
          matches: matches,
          rejectedForeignCount: rejectedForeign,
          requiresCustomerSelection: true,
          conflictDetails:
              'Current screen context (${screenRecord.displayLabel}) differs from detected reference (${conflicting.first.record.displayLabel}).',
          advisoryMessage:
              'Screen order stays selected unless you choose the detected reference.',
        );
      }
    }

    if (rejectedForeign > 0 && matches.isEmpty) {
      return ContextValidationResult(
        status: AnalysisStatus.error,
        outcome: ContextValidationOutcome.foreignAccountRejected,
        authoritativeContext: authoritative,
        matches: const [],
        rejectedForeignCount: rejectedForeign,
        requiresCustomerSelection: false,
        advisoryMessage:
            'The detected reference could not be verified for your active account.',
      );
    }

    // Multiple distinct matching records require explicit user selection.
    final uniqueRecordIds = matches.map((m) => m.record.entityId).toSet();
    if (uniqueRecordIds.length > 1) {
      return ContextValidationResult(
        status: AnalysisStatus.ambiguous,
        outcome: ContextValidationOutcome.multipleMatches,
        authoritativeContext: authoritative,
        matches: matches,
        rejectedForeignCount: rejectedForeign,
        requiresCustomerSelection: true,
        advisoryMessage:
            'Multiple matching records were found. Please select the one you need help with.',
      );
    }

    if (uniqueRecordIds.length == 1 && matches.isNotEmpty) {
      return ContextValidationResult(
        status: AnalysisStatus.success,
        outcome: ContextValidationOutcome.matched,
        authoritativeContext: authoritative ?? matches.first.record,
        matches: matches,
        rejectedForeignCount: rejectedForeign,
        requiresCustomerSelection: false,
      );
    }

    if (linkableCandidates.isNotEmpty) {
      return ContextValidationResult(
        status: AnalysisStatus.partialResult,
        outcome: ContextValidationOutcome.unknownCandidate,
        authoritativeContext: authoritative,
        matches: const [],
        rejectedForeignCount: rejectedForeign,
        requiresCustomerSelection: false,
        advisoryMessage:
            'No matching record found in your recent activity. You can still submit the reference manually.',
      );
    }

    return ContextValidationResult(
      status: AnalysisStatus.success,
      outcome: ContextValidationOutcome.noCandidates,
      authoritativeContext: authoritative,
      matches: const [],
      rejectedForeignCount: rejectedForeign,
      requiresCustomerSelection: false,
    );
  }

  static AuthorizedContextRecord? _findOwnedById(
    List<AuthorizedContextRecord> records,
    String id, {
    String? entityType,
  }) {
    for (final r in records) {
      if (entityType != null &&
          r.entityType.toUpperCase() != entityType.toUpperCase()) {
        continue;
      }
      if (r.entityId == id || r.externalRef == id) return r;
    }
    return null;
  }

  static AuthorizedContextRecord? _matchCandidateToOwned(
    CandidateEntity cand,
    List<AuthorizedContextRecord> owned,
  ) {
    final val = cand.normalizedValue.toLowerCase();
    for (final r in owned) {
      if (_recordMatchesValue(r, val)) {
        return r;
      }
    }
    return null;
  }

  static bool _recordMatchesValue(AuthorizedContextRecord r, String rawVal) {
    final val = rawVal.toLowerCase();
    return r.entityId.toLowerCase() == val ||
        (r.externalRef?.toLowerCase() == val) ||
        (r.awbNumber?.toLowerCase() == val) ||
        (r.paymentRef?.toLowerCase() == val) ||
        (r.sku?.toLowerCase() == val);
  }
}
