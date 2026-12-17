# Running Challenge — Step 3B.3 & Step 3B.5 Completion Report

**Date:** 2026-12-15  
**Repository:** `C:\Project\HealthTribe\Health-Tribe-App` (`aws-production-migration` @ `9aeb192139366793f27b0522c55996dbfd46330c`)  
**Backup Location:** `C:\Project\HealthTribe\_backups\Health-Tribe-App_step3b3_3b5_baseline_20261215_163120`  
**Status:** `IMPLEMENTED` + `AUTOMATED_TEST_VERIFIED` (`68/68` tests); `DEVICE_VERIFICATION_PENDING` (ADB device disconnected during this run).

---

## 1. Summary of Corrections & Implementation

- **Stuck Posting Root-Cause Fix (`FLUTTER_CONFIRMED_DEFECT`):**
  - Bounded `sendTimeout` (`45s`) and `responseTimeout` (`25s`) on `http.Response.fromStream` in `StoryService.uploadMediaWithProgress`, closed `http.Client` on exit/cancel/timeout, added `x-user-id` to `_multipartHeaders()`, added trailing slash to `'api/stories/'` in `createStory` (avoiding FastAPI 307 redirect), and gated `challenge_id` to valid UUIDs only.
  - Replaced indefinite `Posting…` with `RunPostProgressCard` (`Preparing your run…`, `Uploading activity card…`, `Uploading selfie…`, `Publishing to Discover…`, `Checking publication status…`, `Successfully posted!`, `Unable to publish`), real byte progress, `Cancel`, `Retry Posting`, and `Save and Exit`.
- **Post-Run Selfie & Independent Privacy (`IMPLEMENTED` / `AUTOMATED_TEST_VERIFIED`):**
  - Added `RunSelfiePromptSheet` after saving an eligible run (`Take Selfie` / `Skip`), front-camera default (`CameraDevice.front`) in `_RunPhotoReviewState`, missing-file checks, 5 independent `RunShareOption` choices (`statsOnly`, `statsAndRoute`, `statsAndSelfie`, `statsSelfieAndRoute`, `privateOnly`), and `RunPostPreviewCard`.
- **R01 Figma Completion (`IMPLEMENTED` / `AUTOMATED_TEST_VERIFIED`):**
  - Added `RunOverviewHero`, inline-expandable `RunProductOfferCard` (with `offer == null` production fallback hiding unconfirmed financial offers), `RunChallengeStatusCard` (`Local progress` vs `Confirmed` + segmented bar), and enhanced day history (`_openHistory`) showing all runs, selfies, route previews, publication status, and retry.
  - Maintained `runChallengeGoalMeters = 1` (`1 m`) for initial founder testing as requested.

---

## 2. Exact Modified & Created Files

- **Modified:** `lib/core/services/story_service.dart`, `lib/features/challenges/presentation/screens/run_challenge_page.dart`, `lib/features/challenges/presentation/widgets/run_r01_widgets.dart`
- **Created:** `lib/features/challenges/presentation/widgets/run_post_flow.dart`, `lib/features/challenges/presentation/widgets/run_r01_widgets.dart`, `test/running_step3b3_3b5_test.dart`, `test/goldens/step3b3/*.png`, `docs/app_upgrade/64`–`68`

---

## 3. Verification

- **`flutter analyze --no-pub`:** `No issues found!` on all modified/created files.
- **Automated Tests (`--dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://127.0.0.1:8000`):** **68/68 passed** across all 9 running/GPS/sync/auth/storage/perf/UI/posting suites.
- **Android Debug APK:** `build/app/outputs/flutter-apk/app-debug.apk` (not installed automatically).

---

## 4. Founder Manual Testing Instructions

1. Install `build/app/outputs/flutter-apk/app-debug.apk` on your test Android device.
2. Open **Run your way** → verify R01 hero (`10 days`, `1 m daily`), non-promotional challenge card (no fake prices/cashback), timeline, and **CHALLENGE STATUS** card.
3. Complete a `>= 1 m` run → tap **End run** → **Save & Finish**.
4. Verify **Add a post-run selfie?** prompt appears → tap **Take Selfie** (front camera opens) → **Use this photo** (or **Retake photo** / **Skip**).
5. Test **Statistics & selfie (map hidden)** and **Statistics, selfie & privacy-trimmed route** → review **POST PREVIEW** → tap **Post to Discover**.
6. Verify staged progress (`Preparing your run…` → `Uploading activity card…` → `Uploading selfie…` → `Publishing to Discover…`) and clean error/retry if offline/timed out.
