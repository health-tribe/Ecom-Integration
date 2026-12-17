# Parallel Run Optimization Agent — Customer Support Context Contract

**Target Worktree / Branch:** `/Users/nirmalapanchole/health-tribe-run-optimization` (`feature/stage1a-run-optimization`, commit `7276cfd`)  
**Coordinator Worktree / Branch:** `/Users/nirmalapanchole/health-tribe-integrations` (`integrate/healthtribe-unified-e2e` / `main`)

Per the non-interference boundary, the Run Optimization worktree was **not modified** directly.

---

## Integration Rules for `run_challenge_page.dart` and `run_tracking_page.dart`

1. **Do NOT fabricate `challenge_id` for a general Run session:**
   - When `hasChallenge == true` (user is inside an active UCGE-qualified challenge), pass `challengeId: activeChallengeId` and `sessionId: latestRunId`.
   - When `hasChallenge == false` (general outdoor run / GPS tracking without an active challenge), **MUST pass `challengeId: null`** and only pass an authoritative `sessionId` when a recorded/active run session ID exists (`sessionId: _runs.isNotEmpty ? _runs.last.id : ''`).
2. **Reuse Shared `CustomerSupportNavigator.openFromRunningChallenge`:**
   `lib/features/customer_support/presentation/support_navigation.dart` already handles `challengeId == null`:
   - Sets `entityType: 'CHALLENGE'` + `challenge_id` **only** when `challengeId` is non-empty and valid.
   - Otherwise sets `entityType: 'GENERAL'` and forwards `run_session_id` (if non-empty) in `metadata`, or opens `entryContext: null` without fabricating any identifier.

## Minimal Conflict-Free Hook (Add inside `RunPage.actions` in `run_challenge_page.dart` / `run_tracking_page.dart`)

```dart
IconButton(
  tooltip: 'Running support',
  onPressed: () => CustomerSupportNavigator.openFromRunningChallenge(
    context,
    ref,
    sessionId: _runs.isNotEmpty ? _runs.last.id : '',
    challengeId: hasChallenge ? activeChallengeId : null,
    status: hasChallenge
        ? (completed ? 'COMPLETED' : (expired ? 'EXPIRED' : 'ACTIVE'))
        : 'GENERAL_RUN',
  ),
  icon: const Icon(Icons.help_outline_rounded, size: 21),
),
```
