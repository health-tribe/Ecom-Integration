import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:health_tribe_app/core/storage/secure_store.dart';

/// Versioned, account-scoped routing snapshot stored in protected storage.
///
/// Never stores questionnaire answers, medical data, or auth tokens.
class OnboardingRoutingSnapshot {
  static const int currentSchemaVersion = 1;
  static const Duration defaultTtl = Duration(days: 7);
  static const Duration maxClockSkew = Duration(minutes: 5);

  final int schemaVersion;
  final String accountId;
  final bool profileCompleted;
  final bool onboardingCompleted;
  final bool tribeMembershipVerified;
  final String resolvedStage;
  final int verifiedAtMillis;
  final String? policyVersion;

  const OnboardingRoutingSnapshot({
    required this.schemaVersion,
    required this.accountId,
    required this.profileCompleted,
    required this.onboardingCompleted,
    required this.tribeMembershipVerified,
    required this.resolvedStage,
    required this.verifiedAtMillis,
    this.policyVersion,
  });

  bool isTrustworthyFor(String expectedAccountId, {DateTime? now}) {
    final cleanExpected = expectedAccountId.trim();
    if (cleanExpected.isEmpty) return false;
    if (schemaVersion != currentSchemaVersion) return false;
    if (accountId.trim() != cleanExpected) return false;
    if (!profileCompleted || !onboardingCompleted || !tribeMembershipVerified) {
      return false;
    }
    if (resolvedStage != 'home') return false;
    if (verifiedAtMillis <= 0) return false;

    final current = (now ?? DateTime.now().toUtc()).millisecondsSinceEpoch;
    if (verifiedAtMillis > current + maxClockSkew.inMilliseconds) {
      return false;
    }
    if (current - verifiedAtMillis > defaultTtl.inMilliseconds) {
      return false;
    }
    return true;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'schemaVersion': schemaVersion,
        'accountId': accountId,
        'profileCompleted': profileCompleted,
        'onboardingCompleted': onboardingCompleted,
        'tribeMembershipVerified': tribeMembershipVerified,
        'resolvedStage': resolvedStage,
        'verifiedAtMillis': verifiedAtMillis,
        if (policyVersion != null) 'policyVersion': policyVersion,
      };

  static OnboardingRoutingSnapshot? tryParse(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final map = Map<String, dynamic>.from(decoded);
      final schema = map['schemaVersion'];
      final accountId = map['accountId'];
      final profileCompleted = map['profileCompleted'];
      final onboardingCompleted = map['onboardingCompleted'];
      final tribeVerified = map['tribeMembershipVerified'];
      final stage = map['resolvedStage'];
      final verifiedAt = map['verifiedAtMillis'];

      if (schema is! int ||
          accountId is! String ||
          profileCompleted is! bool ||
          onboardingCompleted is! bool ||
          tribeVerified is! bool ||
          stage is! String ||
          verifiedAt is! int) {
        return null;
      }

      return OnboardingRoutingSnapshot(
        schemaVersion: schema,
        accountId: accountId,
        profileCompleted: profileCompleted,
        onboardingCompleted: onboardingCompleted,
        tribeMembershipVerified: tribeVerified,
        resolvedStage: stage,
        verifiedAtMillis: verifiedAt,
        policyVersion: map['policyVersion']?.toString(),
      );
    } catch (_) {
      return null;
    }
  }
}

abstract class SnapshotKeyValueAdapter {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class _SecureStoreSnapshotAdapter implements SnapshotKeyValueAdapter {
  @override
  Future<String?> read(String key) => SecureStore.instance.read(key);

  @override
  Future<void> write(String key, String value) =>
      SecureStore.instance.write(key, value);

  @override
  Future<void> delete(String key) => SecureStore.instance.delete(key);
}

/// Protected, account-isolated storage for [OnboardingRoutingSnapshot].
class OnboardingSnapshotStore {
  OnboardingSnapshotStore._();
  static final OnboardingSnapshotStore instance = OnboardingSnapshotStore._();

  static const String _keyPrefix = 'ht.onboarding_snapshot_v1.';
  SnapshotKeyValueAdapter _adapter = _SecureStoreSnapshotAdapter();
  final Map<String, int> _invalidationEpochs = <String, int>{};

  @visibleForTesting
  void setAdapterForTesting(SnapshotKeyValueAdapter? adapter) {
    _adapter = adapter ?? _SecureStoreSnapshotAdapter();
    _invalidationEpochs.clear();
  }

  int captureMutationEpoch(String accountId) {
    final cleanId = accountId.trim();
    if (cleanId.isEmpty) return 0;
    return _invalidationEpochs[cleanId] ?? 0;
  }

  String _keyFor(String accountId) => '$_keyPrefix${accountId.trim()}';

  Future<OnboardingRoutingSnapshot?> readTrustworthyHomeSnapshot(
    String accountId, {
    DateTime? now,
  }) async {
    final cleanId = accountId.trim();
    if (cleanId.isEmpty) return null;
    try {
      final raw = await _adapter.read(_keyFor(cleanId));
      final snapshot = OnboardingRoutingSnapshot.tryParse(raw);
      if (snapshot == null) return null;
      if (!snapshot.isTrustworthyFor(cleanId, now: now)) {
        return null;
      }
      return snapshot;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveVerifiedHomeSnapshot({
    required String accountId,
    String? policyVersion,
    DateTime? now,
    int? expectedMutationEpoch,
  }) async {
    final cleanId = accountId.trim();
    if (cleanId.isEmpty) return;
    final currentEpoch = captureMutationEpoch(cleanId);
    if (expectedMutationEpoch != null && expectedMutationEpoch != currentEpoch) {
      return;
    }
    final snapshot = OnboardingRoutingSnapshot(
      schemaVersion: OnboardingRoutingSnapshot.currentSchemaVersion,
      accountId: cleanId,
      profileCompleted: true,
      onboardingCompleted: true,
      tribeMembershipVerified: true,
      resolvedStage: 'home',
      verifiedAtMillis: (now ?? DateTime.now().toUtc()).millisecondsSinceEpoch,
      policyVersion: policyVersion,
    );
    try {
      await _adapter.write(_keyFor(cleanId), jsonEncode(snapshot.toJson()));
      if (captureMutationEpoch(cleanId) != currentEpoch) {
        await _adapter.delete(_keyFor(cleanId));
      }
    } catch (_) {}
  }

  Future<void> clearForAccount(String? accountId) async {
    final cleanId = accountId?.trim();
    if (cleanId == null || cleanId.isEmpty) return;
    _invalidationEpochs[cleanId] = (_invalidationEpochs[cleanId] ?? 0) + 1;
    try {
      await _adapter.delete(_keyFor(cleanId));
    } catch (_) {}
  }
}
