import 'package:flutter/foundation.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';

/// Immutable snapshot of the authenticated account and session epoch captured
/// before an async AI, speech, or nutrition persistence operation begins.
class KlikSessionSnapshot {
  const KlikSessionSnapshot({
    required this.accountId,
    required this.sessionEpoch,
  });

  final String? accountId;
  final int sessionEpoch;

  bool get isAuthenticated =>
      accountId != null && accountId!.trim().isNotEmpty;
}

/// Shared session ownership & cancellation guard for KliK AI, voice, image,
/// saved-meal, and focus-switch flows.
///
/// Prevents stale async results from applying to a different account, logged-out
/// state, or superseded chat/capture session.
class KlikSessionGuard {
  const KlikSessionGuard._();

  @visibleForTesting
  static KlikSessionSnapshot Function()? testSnapshotProvider;

  /// Captures the current account ID and monotonic session epoch.
  static KlikSessionSnapshot capture() {
    if (testSnapshotProvider != null) {
      return testSnapshotProvider!();
    }
    try {
      final dio = DioClient.instance;
      return KlikSessionSnapshot(
        accountId: dio.activeAccountId?.trim(),
        sessionEpoch: dio.sessionEpoch,
      );
    } catch (_) {
      return const KlikSessionSnapshot(accountId: null, sessionEpoch: 0);
    }
  }

  /// Returns `true` only if the active session still matches [captured].
  static bool isStillValid(
    KlikSessionSnapshot captured, {
    bool requireAuthenticated = false,
  }) {
    final current = capture();
    if (requireAuthenticated && !current.isAuthenticated) {
      return false;
    }
    if (current.sessionEpoch != captured.sessionEpoch) {
      return false;
    }
    final capAcc = captured.accountId?.trim();
    final curAcc = current.accountId?.trim();
    if (capAcc != null && capAcc.isNotEmpty && curAcc != capAcc) {
      return false;
    }
    return true;
  }
}
