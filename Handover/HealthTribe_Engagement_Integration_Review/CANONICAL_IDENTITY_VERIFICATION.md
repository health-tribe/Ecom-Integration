# Canonical Identity & Ownership Verification (`CANONICAL_IDENTITY_VERIFICATION.md`)

## Canonical Backend Identity Contract (`Customer_Support_Canonical_Backend_Extraction`)
- Verified in `source/backend/core/auth_deps.py` and `source/backend/core/canonical_identity.py`:
  - `get_authenticated_account_user()` validates either Local HS256 or Cognito RS256 Bearer JWT tokens, resolves `canonical_user_id` strictly via `public.user_identity_links` (`WHERE auth_user_id = %s::uuid AND is_active = true`), which references `public.profiles.id`.
  - Comment in `auth_deps.py:45`: `# X-User-ID is untrusted caller input; it is never authentication proof.`
  - `_enforce_account_access()` enforces `public.account_lifecycle` (`status == 'active'`), blocking `deletion_pending` or inactive accounts (`403`).

## Flutter Host Verification
1. **Single Authoritative Account Source:**
   - `AuthController` exposes verified `AuthTokens.userId` (`Authenticated(userId)`), synchronized into `DioClient.instance.setAuthSession(accountId: t.userId)` and forwarded to `EngagementCoordinator.instance.onAuthenticated(t.userId)`.
   - `AccountLifecycleGate` forwards server `/api/v1/account/status` to `EngagementCoordinator.instance.onAccountLifecycleStatus(accountId: ..., status: ...)`.
2. **Host Guard (`EngagementIdentity` in `lib/core/services/engagement/engagement_identity.dart`):**
   - Explicitly rejects blanks, email strings (containing `@`), phone numbers (`^\+?[0-9\-\s]{7,18}$`), `cognito:`, `sub:`, `phone:`, and `email:` aliases.
   - Provides strict UUID validation (`EngagementIdentity.isUuid`) matching `public.profiles.id`.
3. **Async Race & Cross-Account Isolation:**
   - Every async call in `EngagementCoordinator` and `HostDioReadTransport` captures `_sessionEpoch` and normalized `activeAccountId` **before** awaiting I/O or network calls, and re-verifies equality **after** completion.
   - Account logout (`logout()`, `forceLogout()`) or account switch increments `_sessionEpoch`, cancels engagement-owned notifications `[900000..999000]` for the ending account, and prevents queued tap dispatch for a previous account.
4. **Notification ID Ownership Coexistence:**
   - Verified in source (`MealReminderService`: deterministic IDs `<= 12314` + `testId = 999999`; `ChallengeReminderService`: `[800000..899999]`).
   - Enforced via `HostExternalNotificationInventory` disjoint range assertions (`[900000..999000]` for engagement), throwing `ArgumentError` if any external range overlaps.
