# NUTRITION DIARY & SAVED MEALS PERSISTENCE E2E REPORT (PART C)

**Flutter Commit:** `04073b01103e14dba60c3db45a353168c9f317f6`  
**QA Backend Commit:** `adaca5484c8f8900f162a8f9389c5fe27db5e456`

---

## 1. Founder-Reported Issue & Exact Root Causes

**Symptom:** Clicking **Save as Meal** in KliK/YAP showed a save state, yet **My Meals** remained missing/stale or daily calorie/macro totals did not reflect updates immediately.

**Root Causes Found Across Flutter & QA API:**
1. `POST /api/nutrition/diary` payload format inconsistency between nested `food_item` envelopes and flat entries, plus missing `client_entry_id` idempotency guard on double-taps/retries.
2. Missing QA backend endpoints for `/api/nutrition/saved-meals` (`GET`/`POST`/`DELETE`) and account-scoped persistence verification.
3. Missing reactivity signals (`diaryRevision`, `pendingMealsRevision`) to trigger immediate UI recomputation across KliK Insights / Diary widgets after logging or saving a meal.
4. `SavedMealsService` needed `_resolveOrHydrateAccountId` to bind reusable templates strictly to the active authenticated account and fail honestly when `ApiService.accessToken` is absent rather than pretending remote persistence succeeded.
5. `NutritionService.saveMealBatch` previously kicked off a duplicate unawaited `OfficialChallengesService.instance.refreshActiveProgresses()` call; removed.
6. Headless Flutter tests leaked `HiveError` inside `dio_client.dart` and `hive_service.dart` whenever `Hive.homePath` was uninitialized — hardened via `_isHiveHomePathMissing()` and safe `try/catch` guards.

---

## 2. Implemented Fixes & Data Flow Separation

- **Diary Entries vs. Reusable Templates:** Saving an already-logged diary entry as a reusable Saved Meal template calls `/api/nutrition/saved-meals` without duplicating the diary entry (`POST /api/nutrition/diary`).
- **Idempotency:** `addDiaryEntry` and `syncPendingDiaryOperations` include a deterministic `client_entry_id`; `unified_qa_extensions.py` deduplicates retries with the same `client_entry_id` so repeated taps do not double-count daily calories.
- **Immediate UI Propagation:** `NutritionService.diaryRevision` and `pendingMealsRevision` update `KlikInsightPage`, `VoiceLoggingSheet`, and `SavedMealDialogs` immediately upon confirmed write, and `_mergeAndSaveRemoteDiary` preserves remote-truth hydration across restarts.
- **Verification:** Covered in `founder_uat_closure_test.dart`, `klik_stage1b_closure_verification_test.dart`, and `test_founder_uat_closure.py` (`91/91` Flutter + `6/6` targeted Pytest). Real device persistence across force-quit on `Admin’s iPhone` stays `PENDING_FOUNDER_UAT`.
