import 'package:healthtribe_engagement/healthtribe_engagement.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';

import 'engagement_identity.dart';

/// Privacy-safe summary projection of a customer support case for suppression decisions.
/// Deliberately excludes raw complaint text, descriptions, clinical notes, and financial amounts.
class SupportSignalSummary {
  const SupportSignalSummary({
    required this.id,
    required this.status,
    required this.domain,
    this.priority,
    this.financialStatus,
    this.entityIds = const {},
    this.updatedAt,
  });

  final String id;
  final String status;
  final String domain;
  final String? priority;
  final String? financialStatus;
  final Set<String> entityIds;
  final DateTime? updatedAt;
}

class SupportSuppressionSnapshot {
  const SupportSuppressionSnapshot({
    required this.accountId,
    required this.status,
    required this.checkedAt,
    required this.freshnessWindow,
    required this.reasonCode,
    this.entityId,
  });

  final String accountId;
  final SupportStatus status;
  final DateTime checkedAt;
  final Duration freshnessWindow;
  final String reasonCode;
  final String? entityId;

  bool isFresh(DateTime now) {
    final nowUtc = now.toUtc();
    if (checkedAt.isAfter(nowUtc.add(const Duration(minutes: 1)))) return false;
    return nowUtc.difference(checkedAt) <= freshnessWindow;
  }

  bool get suppressesPromotionalNudges =>
      status == SupportStatus.unresolvedComplaint ||
      status == SupportStatus.lookupFailed ||
      status == SupportStatus.unknown;
}

/// Minimal, account-scoped Customer Support suppression adapter (ENG-07).
///
/// Maps sanitized support state into V0.4.2 [SupportStatus] with explicit freshness
/// metadata and clear separation of:
/// - `unavailable`: Customer Support lookup integration not enabled/available
/// - `unknown`: Account mismatch or expired freshness cache
/// - `lookupFailed`: Network, timeout, or schema lookup failure
/// - `unresolvedComplaint`: Open safety escalation, payment dispute, pending refund, or ticket
/// - `clear`: Freshly verified clear
class HostSupportSuppressionAdapter {
  HostSupportSuppressionAdapter({
    Future<List<SupportSignalSummary>> Function(String accountId)?
        signalFetcher,
    String? Function()? currentAccountProvider,
    DateTime Function()? clock,
    this.freshnessWindow = const Duration(minutes: 15),
    this.supportIntegrationAvailable = true,
  })  : _signalFetcher = signalFetcher,
        _currentAccountProvider = currentAccountProvider ??
            (() => DioClient.instance.activeAccountId),
        _clock = clock ?? (() => DateTime.now().toUtc());

  final Future<List<SupportSignalSummary>> Function(String accountId)?
      _signalFetcher;
  final String? Function() _currentAccountProvider;
  final DateTime Function() _clock;
  final Duration freshnessWindow;
  final bool supportIntegrationAvailable;

  final Map<String, SupportSuppressionSnapshot> _cache = {};

  static const Set<String> _terminalTicketStatuses = {
    'CLOSED',
    'RESOLVED',
    'REJECTED',
    'CANCELLED',
  };

  static const Set<String> _pendingOrDisputedFinancialStatuses = {
    'PROPOSED',
    'APPROVED',
    'SUBMITTED',
    'DISPATCHING',
    'UNCERTAIN',
    'DISPUTED',
    'RECOVERY_PENDING',
  };

  Future<SupportStatus> call(String accountId, String? entityId) async {
    final decision = await evaluate(accountId, entityId: entityId);
    return decision.status;
  }

  Future<SupportSuppressionSnapshot> evaluate(
    String accountId, {
    String? entityId,
    bool allowCached = false,
  }) async {
    final now = _clock().toUtc();
    final normalized =
        EngagementIdentity.normalizeCanonicalProfileId(accountId);
    final active = EngagementIdentity.normalizeCanonicalProfileId(
      _currentAccountProvider(),
    );
    if (normalized == null || active != normalized) {
      return SupportSuppressionSnapshot(
        accountId: accountId,
        entityId: entityId,
        status: SupportStatus.unknown,
        checkedAt: now,
        freshnessWindow: freshnessWindow,
        reasonCode: 'account_mismatch',
      );
    }

    final cacheKey = '$normalized:${entityId ?? '*'}';
    final cached = _cache[cacheKey];
    if (allowCached && cached != null) {
      if (cached.isFresh(now)) {
        return cached;
      }
      return SupportSuppressionSnapshot(
        accountId: normalized,
        entityId: entityId,
        status: SupportStatus.unknown,
        checkedAt: cached.checkedAt,
        freshnessWindow: freshnessWindow,
        reasonCode: 'stale_support_status',
      );
    }

    final fetcher = _signalFetcher;
    if (!supportIntegrationAvailable || fetcher == null) {
      final unavailable = SupportSuppressionSnapshot(
        accountId: normalized,
        entityId: entityId,
        status: SupportStatus.unavailable,
        checkedAt: now,
        freshnessWindow: freshnessWindow,
        reasonCode: 'support_unavailable',
      );
      _cache[cacheKey] = unavailable;
      return unavailable;
    }

    try {
      final summaries = await fetcher(normalized);
      final postActive = EngagementIdentity.normalizeCanonicalProfileId(
        _currentAccountProvider(),
      );
      if (postActive != normalized) {
        return SupportSuppressionSnapshot(
          accountId: normalized,
          entityId: entityId,
          status: SupportStatus.unknown,
          checkedAt: now,
          freshnessWindow: freshnessWindow,
          reasonCode: 'account_changed_during_lookup',
        );
      }

      final reason = _classifySuppressionReason(summaries, entityId: entityId);
      final snap = SupportSuppressionSnapshot(
        accountId: normalized,
        entityId: entityId,
        status: reason == null
            ? SupportStatus.clear
            : SupportStatus.unresolvedComplaint,
        checkedAt: _clock().toUtc(),
        freshnessWindow: freshnessWindow,
        reasonCode: reason ?? 'clear',
      );
      _cache[cacheKey] = snap;
      return snap;
    } catch (_) {
      return SupportSuppressionSnapshot(
        accountId: normalized,
        entityId: entityId,
        status: SupportStatus.lookupFailed,
        checkedAt: now,
        freshnessWindow: freshnessWindow,
        reasonCode: 'lookup_failed',
      );
    }
  }

  String? _classifySuppressionReason(
    List<SupportSignalSummary> summaries, {
    String? entityId,
  }) {
    final openTickets = summaries.where(
      (s) => !_terminalTicketStatuses.contains(s.status.toUpperCase()),
    );
    for (final t in openTickets) {
      final prio = (t.priority ?? '').toUpperCase();
      final dom = t.domain.toUpperCase();
      final fin = (t.financialStatus ?? '').toUpperCase();
      if (prio == 'P0' || dom == 'FOOD_SAFETY') {
        return 'safety_escalation';
      }
      if (dom == 'PAYMENTS' || fin == 'DISPUTED' || fin == 'UNCERTAIN') {
        return 'payment_dispute';
      }
      if (_pendingOrDisputedFinancialStatuses.contains(fin)) {
        return 'pending_refund';
      }
      if (entityId == null ||
          entityId.trim().isEmpty ||
          t.entityIds.contains(entityId)) {
        return 'unresolved_complaint';
      }
    }
    return null;
  }

  void clearAccount(String accountId) {
    final normalized =
        EngagementIdentity.normalizeCanonicalProfileId(accountId) ?? accountId;
    _cache.removeWhere((k, _) => k.startsWith('$normalized:'));
  }
}
