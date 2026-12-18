# PROJECT MEMORY — HEALTH TRIBE FINAL APPLICATION CONSOLIDATION

**Updated:** 2026-12-18T18:22+05:30  
**Release Candidate Tag:** `rc/final-application-consolidation-20261218`  
**Prior Baseline:** `4bda390` (backend), `06f0fdd` (app), `cf701a2` (admin), Agent 2 `0476fb47bcdb6152eee8f243ee5e136a069c7496`

## Canonical Repositories (Local Only — Zero Remote Pushes)
- **Backend** (`canonical_repositories/backend`, branch `integrate/canonical-full-stack-closure`): Base `4bda390` + currency lock fix & moderation/W1 test closures (`61/61` PG17 `pytest` passed). Live FastAPI running on `:8891` (`healthtribe_canonical_final_test`).
- **Flutter App** (`canonical_repositories/app`, branch `fix/p0-ai-quality-regression`): Merged Agent 2 V2 Widget & Live Activities (`0476fb4` -> `8521b51`) + approved Figma Meal Planning & Grocery V2 UI + YAP Start Chat / Meal Ideas (`12729:5657`) + iOS `CFBundleVersion=23` extension sync + `onboarding_unification_test` closure.
  - Built `build/ios/iphoneos/Runner.app` (`217.4MB`, `--release --no-codesign`, `FLAVOR=dev`, `API_BASE_URL=http://192.168.1.16:8891`) with `CFBundleVersion=23` across `Runner`, `NutritionWidgetExtension`, and `OneSignalNotificationServiceExtension`.
  - Physical iPhone installation on `Admin’s iPhone` (`43922FE0-1D3C-56AE-921E-F9B285256AD8`) held pending founder coordination to preserve existing device data.
- **Web Admin** (`canonical_repositories/admin`, branch `integrate/stage5-final-admin`): `cf701a2` (live Vite dev `:4176`, `npx tsc --noEmit` `0` errors, `16` files / `88/88` Vitest passed, `vite build` clean in `10.45s`).

## Key Closures Verified (2026-12-18)
1. **Widgets, Notifications & Live Activities V2 Consolidation:**
   - Integrated `0476fb47` at `8521b51` with zero Agent 1 overlap (`48/48` widget/Live Activity/notification/tribe tests passed immediately post-merge; included in `133/133` final run).
   - Verified `WidgetMascotKettlebell` on Personal Run, `ChallengeStreakWidget`, and `HealthTribeLiveActivity`; `WidgetMascotTrekHiker` restricted to Trek; `Stage4LinearProgressBar` preserved; `live_activities_enabled: false` fail-closed on backend.
2. **Meal Planning & Grocery List Figma V2 UI (`12719-12994..15406` & `12729-5657`):**
   - Replaced cramped inline dark cards in `VoiceLoggingSheet` with `YAP — Start chat` (`yap_start_*`), `YAP — Meal ideas` white card, compact `MP · 00A` white entry card, Cheese+Bowl Figma SVGs (`cheese_character_12719_13073.svg`, `foodbowl_12719_13093.svg`), dedicated full-screen `SevenDayMealPlanScreen` (`DAY 1..7` tabs + `All 7 days` toggle, `Swap` on every day/slot), `MealReplacementScreen`, `MealPreferencesAndTargetSheet`, `MealPlanSaveConfirmationScreen`, `SavedMealPlansScreen`, `GroceryListScreen` (categorized persistent checklist + `Recalculated` tags + stale-version export guard), and `MealPlanShareSheet` (WhatsApp UTF-8, native Share sheet, Unicode/Devanagari PDF preview & export, zero PII).
3. **4 Documented Regression Exceptions Closed/Classified:**
   - `test/onboarding_unification_test.dart:256`: Scoped `'kcal'` assertion cleanly to Nutrition card (`10/10` passed).
   - `tests/test_moderation_1d_stage3.py:40`: Split AST ordering checks cleanly across `trek-pins/` and legacy story branches + added behavioral unauth blocking test (`7/7` passed).
   - `tests/test_w1_currency_valuation.py`: Fixed `wallet_service.py::update_currency_config()` pre-lock `now_utc` concurrency bug & isolated test setup on `healthtribe_canonical_final_test` (`61/61` passed).
   - `test/running_meal_widget_w2_test.dart`: `8/8` functional tests passed; 9/14 `DESIGN_PREVIEW_ONLY` goldens remain `PRE_EXISTING_EXCEPTION` (`0.94%–2.43%` macOS vs Linux Skia font variance; tolerance not relaxed).
4. **Live Gemini (`gemini-flash-latest`) & Toolchain Gates:**
   - Live Gemini verified `200 OK` on Hinglish (`"Besan ki roti, dahi, 1 katori daal aur gavar sabji"` -> all 4 items preserved), Hindi Devanagari, English (with `503` retry recovery), multi-turn chat correction (`488 kcal`), and non-food PNG rejection.
   - Android native build (`Gradle`/`ADB`) classified `BLOCKED_WITH_REASON` (`ANDROID_HOME=unset`, `gradle`/`adb` absent; Android XMLs pass `xmllint --noout`).

5. **Phase 6B Backend Recommendation Intelligence (`feature/phase6-recommendation-intelligence` @ `~/health-tribe-phase6-backend`):**
   - Published authoritative shared contract & fixtures in [phase6_contracts/SHARED_PHASE6_API_CONTRACT.json](file:///Users/nirmalapanchole/health-tribe-integrations/phase6_contracts/SHARED_PHASE6_API_CONTRACT.json) for Agent A & Agent C.
   - Hardened saved meals, meal plans, and grocery lists (`version`/`expected_version` 409 conflicts, idempotent retries, persistent checklist patching, meal-swap grocery recalculation, and preference reset/opt-out).
   - Implemented 5-layer contextual recommendation engine (`GET /api/recommendations/config`, `POST /api/recommendations/context`, `POST /api/recommendations/events`) + Stage 3 governance (`/api/admin/stage3/recommendations/*`), verified on isolated DB `healthtribe_phase6_backend_test` & port `:8896` (`99 passed, 8 DB-gated skips, 0 failed` across 22 suites; `POST /api/recommendations/context` `p50=44.65ms`, `p95=64.72ms`, constant `15` DB queries).
