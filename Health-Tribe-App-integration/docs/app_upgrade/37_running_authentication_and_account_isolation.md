# Running Step 2A — Authentication and Account Isolation

**Date:** 2026-12-15  
**Files Modified:** `lib/core/network/auth_interceptor.dart`, `lib/core/storage/token_vault.dart`

## 1. Confirmed Original Vulnerability

1. **`AuthInterceptor.onRequest` (`lib/core/network/auth_interceptor.dart:20-75`):** Did not bind the outgoing `RequestOptions` to `vault.sessionEpoch` or `tokens.userId`, and did not re-check `vault.sessionEpoch` after `vault.refreshTokens()`.
2. **`AuthInterceptor.onError` (`lib/core/network/auth_interceptor.dart:77-135`):** On HTTP 401, did not verify that the current `vault.sessionEpoch` matched the epoch when the original request was issued. A delayed 401 from User A arriving after User B signed in could refresh and replay User A's request using User B's token, or trigger `onAuthFailure('REFRESH_REJECTED')` against User B.
3. **`TokenVault.refreshTokens` (`lib/core/storage/token_vault.dart:245-307`):** On 401/403 refresh rejection, called `await clear()` without checking `_sessionEpoch != startEpoch`, risking clearing a newly signed-in User B's vault. On transient refresh failure, checked `_cache!.userId == startUserId` without `_sessionEpoch == startEpoch`.

## 2. Implemented Corrections

- **`AuthInterceptor.onRequest`:** Captures `requestEpoch = vault.sessionEpoch` and `requestUserId = tokens.userId` in `options.extra['_authSessionEpoch']` and `options.extra['_authUserId']`. Rejects with `SESSION_CHANGED` if `vault.sessionEpoch != requestEpoch` after `read()` or `refreshTokens()`, and only calls `onAuthFailure('REFRESH_REJECTED')` if `vault.sessionEpoch == requestEpoch`.
- **`AuthInterceptor.onError`:** Verifies `requestEpoch != null && vault.sessionEpoch == requestEpoch` before calling `refreshTokens()`, re-verifies `vault.sessionEpoch == requestEpoch && tokens.userId == requestUserId` after refresh, and only calls `onAuthFailure('REFRESH_REJECTED')` if `vault.sessionEpoch == requestEpoch`.
- **`TokenVault.refreshTokens`:** Guards `await clear()` on 401/403 with `if (_sessionEpoch != startEpoch)` and guards transient cooldown `_cache` update with `_sessionEpoch == startEpoch`. Exposed `sessionEpoch` without `@visibleForTesting` so `AuthInterceptor` consumes it cleanly.

## 3. Regression Evidence

- `test/running_auth_session_isolation_test.dart`: Verified F06 (401 refresh + replay for unchanged session), F07/F08/F11/F12 (account switch during 401 and mid-refresh never replays A with B's token, never clears C's vault, never logs out B), F09/F10 (same-account logout + re-login prevents stale replay), and F13 (concurrent 401s share 1 refresh).
- `test/challenges_p0_session_isolation_test.dart` + `test/challenges_p1_reactive_owner_test.dart`: `15/15` passed.
