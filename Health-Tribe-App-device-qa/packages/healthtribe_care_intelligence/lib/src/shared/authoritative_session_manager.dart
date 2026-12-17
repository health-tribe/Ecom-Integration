import '../models/confidence.dart';

/// Authoritative session authority controlled EXCLUSIVELY by the host
/// authentication lifecycle (`AuthController`, `TokenVault`, `DioClient`).
///
/// Analysis requests MUST NEVER call [setAuthenticatedSession] or rotate the
/// active scope; they are fenced against [isScopeAuthorized].
class AuthoritativeSessionManager {
  AuthoritativeSessionManager({CareSessionScope? initialScope})
    : _activeScope = initialScope;

  CareSessionScope? _activeScope;
  int _generation = 0;

  CareSessionScope? get activeScope => _activeScope;
  int get generation => _generation;

  /// Called ONLY by trusted host authentication lifecycle when a session
  /// starts, refreshes, or switches account.
  ///
  /// Returns `true` if the active session changed (account switch or epoch
  /// advancement), signalling that prior in-flight work and caches must purge.
  bool setAuthenticatedSession(CareSessionScope nextScope) {
    if (!nextScope.isValidAccount) {
      return clearSession();
    }
    final prev = _activeScope;
    if (prev == null) {
      _activeScope = nextScope;
      _generation++;
      return true;
    }
    if (prev.accountId == nextScope.accountId) {
      // Reject stale epoch regression for the same account.
      if (nextScope.sessionEpoch < prev.sessionEpoch) {
        return false;
      }
      if (nextScope.sessionEpoch == prev.sessionEpoch &&
          prev.preferredLocale == nextScope.preferredLocale &&
          prev.supportSessionId == nextScope.supportSessionId &&
          prev.screenEntityType == nextScope.screenEntityType &&
          prev.screenEntityId == nextScope.screenEntityId) {
        return false;
      }
      final epochChanged = nextScope.sessionEpoch > prev.sessionEpoch;
      _activeScope = nextScope;
      if (epochChanged) _generation++;
      return epochChanged;
    }

    // Account switched: atomically advance generation and replace scope.
    _activeScope = nextScope;
    _generation++;
    return true;
  }

  /// Atomically invalidates the active session on logout or forced session end.
  bool clearSession({String? expectedAccountId, int? expectedEpoch}) {
    final prev = _activeScope;
    if (prev == null) return false;
    if (expectedAccountId != null && prev.accountId != expectedAccountId) {
      return false;
    }
    if (expectedEpoch != null && prev.sessionEpoch != expectedEpoch) {
      return false;
    }
    _activeScope = null;
    _generation++;
    return true;
  }

  /// Returns `true` strictly when [scope] matches the currently active
  /// authenticated account and session epoch (screen/entity context may vary).
  bool isScopeAuthorized(CareSessionScope scope) {
    final active = _activeScope;
    if (active == null || !scope.isValidAccount) return false;
    return active.accountId == scope.accountId &&
        active.sessionEpoch == scope.sessionEpoch;
  }
}
