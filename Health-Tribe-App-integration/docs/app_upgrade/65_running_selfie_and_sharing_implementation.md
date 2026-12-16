# Running Challenge — Post-Run Selfie & Independent Privacy Implementation

**Date:** 2026-12-15  
**Files:** `lib/features/challenges/presentation/widgets/run_post_flow.dart`, `lib/features/challenges/presentation/screens/run_challenge_page.dart`.

---

## 1. Post-Run Selfie Flow (`IMPLEMENTED` / `AUTOMATED_TEST_VERIFIED`)

```text
End Run → Save Activity → Nice Run!
  → RunSelfiePromptSheet ("Add a post-run selfie?" → Take Selfie | Skip)
  → _RunPhotoReview (CameraDevice.front, duplicate-launch guard, permission/cancel handling)
  → Review Selfie (Use this photo | Retake photo)
  → Sharing Preferences (5 independent RunShareOption choices)
  → RunPostPreviewCard (exact pre-publication preview)
  → Post to Discover (RunPostProgressCard) OR Save privately & Done
```

- Camera permission is requested **only** after explicit user tap (`Take Selfie` or `Add selfie`).
- Basic GPS activity saving is never blocked by selfie capture, cancellation, or permission denial.

## 2. Independent Photo & Map Privacy (`RunShareOption`)

Previously, `_publish()` only uploaded selfies when `RunVisibility.standard` was selected. `RunShareOption` now separates route visibility from selfie inclusion:
1. `statsOnly` — Statistics only (`RunVisibility.statsOnly`, `includePhoto: false`)
2. `statsAndRoute` — Statistics & privacy-trimmed route (`RunVisibility.standard`, `includePhoto: false`)
3. `statsAndSelfie` — Statistics & selfie with route hidden (`RunVisibility.statsOnly`, `includePhoto: true`)
4. `statsSelfieAndRoute` — Statistics, selfie & privacy-trimmed route (`RunVisibility.standard`, `includePhoto: true`)
5. `privateOnly` — Saved privately on device (`RunVisibility.privateOnly`, no publication)
