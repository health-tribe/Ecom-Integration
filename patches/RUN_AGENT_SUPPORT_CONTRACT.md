# Parallel Run Optimization Agent — Customer Support Context Contract

**Target Worktree / Branch:** `/Users/nirmalapanchole/health-tribe-run-optimization` (`feature/stage1a-run-optimization`, commit `7276cfd`)  
**Coordinator Worktree / Branch:** `/Users/nirmalapanchole/health-tribe-integrations` (`main` `0b824e1` + closure updates)

Per the non-interference boundary, the Run Optimization worktree (`feature/stage1a-run-optimization`) was **not modified** directly.

---

## Integration Rules for `run_challenge_page.dart` and `run_tracking_page.dart`

1. **Do NOT fabricate `challenge_id` for a general Run session:**
   - When `hasChallenge == true` (user is inside an active UCGE-qualified challenge), pass `challengeId: activeChallengeId`.
   - When `hasChallenge == false` (general outdoor run / GPS tracking without an active challenge), **MUST pass `challengeId: null`**.
2. **Do NOT blindly attach a general complaint to the latest run (`_runs.last.id`) when multiple run sessions exist:**
   - Call `CustomerSupportNavigator.openFromRunningSessionSelection(...)` when multiple `RecordedRun` sessions exist (`sessions.length >= 2`), allowing the user to pick the specific run or explicitly select *"General running help (no specific run)"* (cancelling the sheet aborts navigation safely).
   - For `run_tracking_page.dart` (actively tracking one live/selected session), pass that exact active/selected `sessionId` to `CustomerSupportNavigator.openFromRunningChallenge(..., challengeId: null)`.
3. **Reuse Shared `CustomerSupportNavigator`:**
   - Sets `entityType: 'CHALLENGE'` + `challenge_id` **only** when `challengeId` is non-empty and valid.
   - Otherwise sets `entityType: 'GENERAL'` and forwards `run_session_id` (if non-empty) in `metadata`, or opens `entryContext: null` without fabricating any identifier.

## Minimal Conflict-Free Hook (`run_challenge_page.dart` `RunPage.actions`)

```dart
IconButton(
  tooltip: 'Running challenge support',
  onPressed: () => CustomerSupportNavigator.openFromRunningSessionSelection(
    context,
    ref,
    sessions: _runs
        .map(
          (r) => (
            id: r.id,
            label: '${(r.meters / 1000).toStringAsFixed(2)} km run (${r.elapsed.inMinutes}m)',
            subtitle: '${r.started.toLocal().toString().split('.').first}${r.rejected ? ' · Flagged' : ''}',
          ),
        )
        .toList(growable: false),
    challengeId: _joined != null ? localRunChallengeCard.id : null,
    status: completed
        ? 'COMPLETED'
        : (expired ? 'EXPIRED' : (_joined != null ? 'ACTIVE' : 'GENERAL_RUN')),
  ),
  icon: const Icon(Icons.help_outline_rounded, size: 21),
)
```
