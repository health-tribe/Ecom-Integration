import 'package:dio/dio.dart';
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

  /// Builds an adapter bound directly to the standalone/canonical
  /// `GET /api/v1/support/customer/suppression-summary` projection endpoint.
  factory HostSupportSuppressionAdapter.fromSupportDio(
    Dio dio, {
    String? Function()? currentAccountProvider,
    DateTime Function()? clock,
    Duration freshnessWindow = const Duration(minutes: 15),
    bool supportIntegrationAvailable = true,
  }) {
    final accountProvider =
        currentAccountProvider ?? (() => DioClient.instance.activeAccountId);
    final nowFn = clock ?? (() => DateTime.now().toUtc());
    return HostSupportSuppressionAdapter(
      currentAccountProvider: accountProvider,
      clock: nowFn,
      freshnessWindow: freshnessWindow,
      supportIntegrationAvailable: supportIntegrationAvailable,
      signalFetcher: (accountId) async {
        final resp = await dio.get<Map<String, dynamic>>(
          '/api/v1/support/customer/suppression-summary',
          options: Options(
            extra: const {
              'sensitive': true,
              'cachePolicy': 'never',
              'requiresAuth': true,
            },
            headers: const {'Cache-Control': 'no-store'},
          ),
        );
        final data = resp.data;
        if (data == null) {
          throw StateError('Empty suppression summary response');
        }
        return parseSummaryPayload(data, expectedAccountId: accountId, now: nowFn());
      },
    );
  }

  /// Parses & validates the sanitized backend suppression summary envelope.
  static List<SupportSignalSummary> parseSummaryPayload(
    Map<String, dynamic> data, {
    required String expectedAccountId,
    required DateTime now,
  }) {
    final owner = data['customer_id']?.toString().trim();
    if (owner == null || owner != expectedAccountId) {
      throw StateError('Suppression summary owner mismatch');
    }
    final expiresRaw = data['expires_at']?.toString();
    final expiresAt = expiresRaw == null ? null : DateTime.tryParse(expiresRaw)?.toUtc();
    if (expiresAt != null && !expiresAt.isAfter(now.toUtc().subtract(const Duration(seconds: 1)))) {
      throw StateError('Suppression summary already expired');
    }
    final rawItems = (data['items'] as List?) ?? const [];
    final out = <SupportSignalSummary>[];
    for (final raw in rawItems) {
      if (raw is! Map) continue;
      final entities = <String>{
        for (final e in ((raw['entity_ids'] as List?) ?? const []))
          if (e != null && e.toString().isNotEmpty) e.toString(),
      };
      out.add(
        SupportSignalSummary(
          id: raw['id']?.toString() ?? '',
          status: raw['status']?.toString() ?? 'OPEN',
          domain: raw['domain']?.toString() ?? 'GENERAL',
          priority: raw['priority']?.toString(),
          financialStatus: raw['financial_status']?.toString(),
          entityIds: entities,
          updatedAt: raw['updated_at'] == null
              ? null
              : DateTime.tryParse(raw['updated_at'].toString())?.toUtc(),
        ),
      );
    }
    if (out.isEmpty && data['has_unresolved_complaint'] == true) {
      out.add(
        SupportSignalSummary(
          id: 'summary-flag',
          status: 'OPEN',
          domain: data['has_safety_escalation'] == true
              ? 'FOOD_SAFETY'
              : (data['has_pending_payment_dispute'] == true ||
                      data['has_pending_refund'] == true
                  ? 'PAYMENTS'
                  : 'GENERAL'),
          priority: data['has_safety_escalation'] == true ? 'P0' : null,
        ),
      );
    }
    return out;
  }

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
