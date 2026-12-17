# Privacy & Security Review

## 1. Secret Management Audit & Remediation
- **Critical Finding Remediated:** `Health-Tribe-App-integration/lib/features/wellness/reset/focusswitchpage.dart` previously hardcoded a Gemini key (`kApiKey` = `AIzaSy...`) and posted directly to `generativelanguage.googleapis.com`.
- **Verification:** Removed embedded key & direct endpoint; routed through authenticated backend proxy `ApiService.authPost('api/pattern-break/ai/chat')` backed server-side by AWS Secrets Manager (`healthtribe/staging/api-BaJV2e:GEMINI_API_KEY::` & `healthtribe/production/api-sjWCFG:GEMINI_API_KEY::`).
- **Grep Proof:** `grep -rn "AIza" Health-Tribe-App-integration/lib/` returns **0 matches**. Zero secrets exist in Dart code, assets, tests, or handover artifacts (even removed diff lines in `.patch` files are scrubbed).
- **Separate Authorized Backend / Security Dependency — Key Rotation Required:** Because that hardcoded Google Gemini key existed in pre-Stage1B Git history (`0b824e1` / `main`), rotating/revoking the exposed Google credential inside AWS Secrets Manager (`healthtribe/staging/api-BaJV2e` and `healthtribe/production/api-sjWCFG`) and Google AI Studio MUST be performed as a separate, explicitly authorized DevOps/Security action. **Stage 1B did NOT touch AWS Secrets Manager, Google credentials, or canonical server secrets.**

## 2. Account Isolation, Guest Fencing & Session-Epoch Hardening
- `KlikSessionGuard` binds async AI/ML/UI callbacks (`FocusSwitchPage`, `FullCameraScreen`, `NutritionCaptureResultScreen`, `VoiceLoggingSheet`, `KlikInsightPage`, `KlikUserPreferencesService`) to `(accountId, sessionEpoch)`.
- **KlikInsightPage Hardening:** `KlikInsightPage._refreshNutritionData` captures `KlikSessionGuard.capture()` before loading nutrition summaries, trends, patterns, goals, and health summary, and re-verifies `guard.isStillValid()` after every `await` (including error paths) so account switches/logout drop stale results immediately.
- **Guest Mode Isolation (`local_guest`):**
  - `KlikUserPreferencesService` stores unauthenticated guest preferences purely in ephemeral memory (`clearGuestState()` called on `NutritionService.resetSessionState()` and logout), never writing guest diet data to persisted SQLite keys.
  - `SavedMealsService` and `MealPatternEngine` explicitly reject writes for empty or `'local_guest'` accounts (`StateError`) so guest sessions cannot mutate persistent caches or pollute authenticated accounts.
- **Account-Scoped Storage & Retry Idempotency:**
  - `NutritionChatLocalStore` (`nutrition_chat_active_session:<accountId>`), `SavedMealsService` (`klik_saved_meals_v1:<accountId>` + `saved_meal_submissions:<accountId>`), `MealPatternEngine` (`klik_personalization_prefs_v1_<accountId>`), `MealPlanningEngine` (`klik_meal_plan_v1_<accountId>`), and `KlikUserPreferencesService` (`klik_user_diet_prefs:<accountId>`) isolate per authenticated account.
  - Saved-meal tracking confirmation allocates one stable `submissionId` per user confirmation (`SavedMealsService.newSubmissionId`) paired with an in-flight lock and persisted submission ledger so rapid double-taps or network retries cannot duplicate diary entries.
  - Seven-day meal plan confirmation/cancellation binds to `(planId, version)` and awaits verified persistence read-back before reporting confirmation in UI.
- Logout (`AuthController`) invokes `NutritionService.resetSessionState()` -> clears guest state, disposes `SharedMlHub` ML Kit detectors, clears notification actions, and bumps session epoch via `DioClient` / `KlikSessionGuard`.

## 3. Input Sanitization, Allergen Safety & Clinical Guardrails
- `KlikPromptOptimizer.sanitizeUserInput` strips control characters and neutralizes prompt-injection markers before backend AI forwarding.
- Voice speech transcripts and customer health data are not logged to debug logs or handover fixtures (`PerfLogger` logs anonymized step durations only).
- **Dietary & Allergy Safety:** `UserDietaryPreferences.dietType` defaults to `'unspecified'` (never assuming omnivore). `KlikChatRouter` prompts users for diet preference if unconfigured and enforces dual structured `AllergenGroup` + word-boundary exclusions across chat, suggestions, 7-day plans, and grocery lists, alongside honest non-clinical / non-allergen-guarantee disclosures.
- Customer Care safety escalation rules and KliK personalization stay strictly segregated (no cross-module data sharing).
- Nutrition observations never infer medical diagnoses, clinical causation, skipped meals from unlogged entries, zero intake from missing data, or unsafe deficits.
