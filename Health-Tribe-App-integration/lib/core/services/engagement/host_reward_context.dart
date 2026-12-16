import 'dart:convert';

import 'package:healthtribe_engagement/healthtribe_engagement.dart';

import 'engagement_identity.dart';

/// Persisted distinct reward context keeping [challengeId] strictly separate
/// from reward rule / claim / eligibility identifiers across scheduling, payload
/// persistence, restart, dispatch, and revalidation (INT-08).
class HostRewardContext {
  final String challengeId;
  final String eligibilityId;
  final String? rewardRuleId;
  final String? rewardClaimId;

  const HostRewardContext({
    required this.challengeId,
    required this.eligibilityId,
    this.rewardRuleId,
    this.rewardClaimId,
  });

  bool get isValid =>
      EngagementIdentity.isUuid(challengeId) &&
      eligibilityId.trim().isNotEmpty &&
      eligibilityId != challengeId;

  Map<String, dynamic> toJson() => {
        'challengeId': challengeId,
        'eligibilityId': eligibilityId,
        if (rewardRuleId != null) 'rewardRuleId': rewardRuleId,
        if (rewardClaimId != null) 'rewardClaimId': rewardClaimId,
      };

  factory HostRewardContext.fromJson(Map<String, dynamic> json) =>
      HostRewardContext(
        challengeId: (json['challengeId'] ?? '').toString(),
        eligibilityId: (json['eligibilityId'] ?? '').toString(),
        rewardRuleId: json['rewardRuleId']?.toString(),
        rewardClaimId: json['rewardClaimId']?.toString(),
      );
}

/// Account-scoped durable store mapping `eligibilityId` -> [HostRewardContext].
class HostRewardContextStore {
  HostRewardContextStore(this._port);

  final KeyValuePort _port;
  static const int _maxEntries = 64;

  static String storageKey(String accountId) =>
      'ht_engagement_reward_ctx_v1_${base64Url.encode(utf8.encode(accountId))}';

  Future<Map<String, HostRewardContext>> _readAll(String accountId) async {
    final raw = await _port.read(storageKey(accountId));
    if (raw == null || raw.isEmpty) return <String, HostRewardContext>{};
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return <String, HostRewardContext>{};
    final out = <String, HostRewardContext>{};
    decoded.forEach((k, v) {
      if (k is String && v is Map) {
        final ctx = HostRewardContext.fromJson(Map<String, dynamic>.from(v));
        if (ctx.isValid) out[k] = ctx;
      }
    });
    return out;
  }

  Future<void> save(String accountId, HostRewardContext ctx) async {
    if (!ctx.isValid) return;
    final all = await _readAll(accountId);
    all.remove(ctx.eligibilityId);
    all[ctx.eligibilityId] = ctx;
    while (all.length > _maxEntries) {
      all.remove(all.keys.first);
    }
    await _port.write(
      storageKey(accountId),
      jsonEncode(all.map((k, v) => MapEntry(k, v.toJson()))),
    );
  }

  /// Resolves stored context using candidate [key] (`reward_available:<eligibilityId>`)
  /// or explicit [eligibilityId].
  Future<HostRewardContext?> lookup(
    String accountId, {
    String? key,
    String? eligibilityId,
  }) async {
    final all = await _readAll(accountId);
    if (eligibilityId != null && all.containsKey(eligibilityId)) {
      return all[eligibilityId];
    }
    if (key != null && key.startsWith('reward_available:')) {
      final extracted = key.substring('reward_available:'.length);
      if (all.containsKey(extracted)) return all[extracted];
    }
    return null;
  }

  Future<void> removeByEligibilityId(
    String accountId,
    String eligibilityId,
  ) async {
    final all = await _readAll(accountId);
    if (all.remove(eligibilityId) != null) {
      await _port.write(
        storageKey(accountId),
        jsonEncode(all.map((k, v) => MapEntry(k, v.toJson()))),
      );
    }
  }
}

/// Wraps a [LocalNotificationDriver] so engagement reward notifications
/// persist explicit distinct `challengeId` and `entityId` inside OS payloads
/// without modifying the frozen V0.4.2 package.
class HostPayloadEnrichingDriver implements LocalNotificationDriver {
  HostPayloadEnrichingDriver(this._inner, this._contextStore);

  final LocalNotificationDriver _inner;
  final HostRewardContextStore _contextStore;

  @override
  Future<bool> permitted() => _inner.permitted();

  @override
  Future<Set<int>> pendingIds() => _inner.pendingIds();

  @override
  Future<void> cancel(int id) => _inner.cancel(id);

  @override
  Future<void> upsert(
    int id,
    String channel,
    String title,
    String body,
    DateTime utc,
    String payload,
  ) async {
    var enrichedPayload = payload;
    try {
      final decoded = jsonDecode(payload);
      if (decoded is Map<String, dynamic>) {
        final route = decoded['route']?.toString();
        if (route == RouteTarget.rewards.name) {
          final account = decoded['account']?.toString() ?? '';
          final key = decoded['key']?.toString() ?? '';
          final ctx = account.isEmpty
              ? null
              : await _contextStore.lookup(account, key: key);
          if (ctx == null || !ctx.isValid) {
            throw StateError(
              'Reward notification suppressed: missing distinct challengeId/eligibilityId',
            );
          }
          decoded['entityId'] = ctx.eligibilityId;
          decoded['challengeId'] = ctx.challengeId;
          if (ctx.rewardRuleId != null) decoded['rewardRuleId'] = ctx.rewardRuleId;
          if (ctx.rewardClaimId != null) decoded['rewardClaimId'] = ctx.rewardClaimId;
          enrichedPayload = jsonEncode(decoded);
        }
      }
    } on FormatException {
      // Non-JSON payload passed directly; forward unchanged.
    }
    await _inner.upsert(id, channel, title, body, utc, enrichedPayload);
  }
}
