# Running Challenge — Backend Posting & R01 Contract Gaps (Read-Only Handoff)

**Date:** 2026-12-15  
**Backend Inspected (Read-Only):** `C:\Project\HealthTribe\htt-flutter\routers\stories.py`  
**Status:** Backend and Admin untouched.

---

## 1. Verified Static Contracts (`stories.py`)

- `POST /api/stories/upload` (`201`): Multipart field `file`, `Depends(get_current_user)`, returns `{"url", "image_url", "filename"}`. Matches `StoryService.uploadMediaWithProgress`.
- `POST /api/stories/` (`201`): `StoryCreate` (`caption`, `audience` in `friends`/`discover`/`challenges`, `image_urls` `1..5`, optional `location`, UUID `challenge_id`, `idempotency_key`, `client_id`).

## 2. Backend Dependencies & Runtime Verification Required

| Item | Classification | Notes |
|---|---|---|
| Sponsored product offer config & pricing for Running Challenge | `BACKEND_DEPENDENCY` | No active sponsored running offer endpoint wired; `RunProductOfferCard` hides financial offers in production (`offer == null`). |
| Running financial rewards / cashback / Gold coin credit | `BACKEND_DEPENDENCY` | Blocked by current backend configuration; `Commit Now` remains gated. |
| Official `20 Joined` participant count & `15 km` / admin goal | `BACKEND_DEPENDENCY` | Local testing maintains `runChallengeGoalMeters = 1` (`1 m`) as requested. |
| Live S3/API multipart upload latency & 307 proxy behavior | `BACKEND_RUNTIME_VERIFICATION_REQUIRED` | Requires founder live device test with updated APK. |
