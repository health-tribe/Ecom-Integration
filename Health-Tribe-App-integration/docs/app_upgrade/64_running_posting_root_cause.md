# Running Challenge — Posting Root Cause Analysis (Step 3B.3)

**Date:** 2026-12-15  
**Scope:** Flutter Running Challenge posting flow (`run_challenge_page.dart`, `story_service.dart`, `api_service.dart`, `run_route_preview.dart`) and read-only backend contract verification (`htt-flutter/routers/stories.py`).

---

## 1. Confirmed Root Causes (`FLUTTER_CONFIRMED_DEFECT`)

1. **Unbounded Multipart Response Stream (`story_service.dart`):**
   - `StoryService.uploadMediaWithProgress` previously called `request.send().timeout(Duration(seconds: 180))` (3 minutes!) followed by `await http.Response.fromStream(streamed)` with **no timeout at all**. If a mobile socket stalled after headers, the UI remained on `Posting…` indefinitely.
   - **Fix:** Bounded `sendTimeout` (`45s`), bounded `responseTimeout` (`25s`) on `http.Response.fromStream`, dedicated `http.Client` closed on completion/cancel/timeout, `Env.requireApiOrigin` validation, and clean 307/308 redirect handling.
2. **Missing Trailing Slash on `POST /api/stories/` (`story_service.dart` vs `stories.py:857`):**
   - `stories.py` defines `@router.post("/", status_code=201)` under `/api/stories`. Calling `ApiService.authPost('api/stories')` without a trailing slash triggered a `307 Temporary Redirect` in FastAPI, consuming 1 of `ApiService._send`'s 3 retry attempts.
   - **Fix:** Updated `StoryService.createStory` to call `'api/stories/'`.
3. **Missing `x-user-id` Header on Multipart Upload (`story_service.dart`):**
   - `_multipartHeaders()` previously omitted `x-user-id` (which `ApiService._headers` includes).
   - **Fix:** Added `x-user-id` from `ApiService.userId`.
4. **Heavy PNG Re-Encoding of Selfie & Unhandled Missing File (`run_challenge_page.dart`):**
   - `_publish()` previously re-encoded JPEGs into large uncompressed PNGs at `targetWidth: 900` and read `File(photoPath)` without an existence check.
   - **Fix:** Reduced target width to `720` for faster upload and added explicit `exists()` check with user-friendly error message.
5. **Indefinite Generic `Posting…` UI with No Stages, Cancel, or Save-and-Exit (`run_challenge_page.dart`):**
   - Replaced with `RunPostProgressCard` showing real stages (`Preparing your run…`, `Uploading activity card…`, `Uploading selfie…`, `Publishing to Discover…`, `Checking publication status…`, `Successfully posted!`, `Unable to publish`), real byte upload progress, `Cancel`, `Retry Posting`, and `Save and Exit`.

---

## 2. Backend Contract & Local Challenge ID Guard

- `stories.py:115` enforces UUID format on `challenge_id` and checks `challenges` + `challenge_participants`. Local `"Run your way"` (`local_run_your_way`) is not a backend UUID.
- `StoryService.createStory` now validates `challengeId` against UUID format before including `challenge_id` in the payload, preventing 422/404/403 rejections.
