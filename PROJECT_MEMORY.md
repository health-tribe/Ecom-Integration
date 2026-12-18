# PROJECT MEMORY — HEALTH TRIBE TRIBE PERSONALISATION, YAP MASCOT & WIDGET CLOSURE

**Updated:** 2026-12-18T16:22+05:30  
**Release Candidate Tag:** `rc/tribe-personalisation-yap-mascot-20261218`  
**Prior Baseline:** `rc/run-v2-final-klik-closure-20261218` (`6af93e9` backend, `bdfa8c1` app, `73a0a39` admin)  

## Canonical Repositories (Local Only — Zero Remote Pushes)
- **Backend** (`canonical_repositories/backend`, branch `integrate/canonical-full-stack-closure`): Base `6af93e9` -> `0209f44` (+ updated `memory.md`).
- **Flutter App** (`canonical_repositories/app`, branch `fix/p0-ai-quality-regression`): Base `bdfa8c1` -> `42d3091` -> `461e720` -> `9a49760`; `build/ios/iphoneos/Runner.app` (`217.7MB`, `FLAVOR=dev`, `API_BASE_URL=http://192.168.1.16:8891`) installed in-place on `Admin’s iPhone` (`43922FE0-1D3C-56AE-921E-F9B285256AD8`, `com.healthtribe.app`, preserving existing device data).
- **Web Admin** (`canonical_repositories/admin`, branch `integrate/stage5-final-admin`): Base `73a0a39` -> `035216f` (+ updated `memory.md`).
- **Live Local Stack:** FastAPI on `0.0.0.0:8891` (`http://192.168.1.16:8891`) backed by PG17 `healthtribe_canonical_final_test` (`1,070` OpenAPI paths verified in `OPENAPI_IMPLEMENTED.json`); Admin Vite on `http://127.0.0.1:4176/` (`VITE_API_BASE_URL=http://127.0.0.1:8891`); zero AWS/staging/prod writes and zero interference with Agent 1 services (`8765`, `4173`, `4175`, `healthtribe_test`) or Shopify branches.

## Implemented & Verified Additions

1. **Tribe Onboarding Seeding, Personal Profile Persistence & Discovery Filters:**
   - Added idempotent migration `migrations/sql/20261218_05_tribe_archetypes_seed_and_profile_personalisation.sql` (+ `_down.sql`), seeding all 5 approved archetypes (`metabolic_rebuilder`, `super_movers`, `yoga_harmonizer`, `recomp_rebel`, `mystic_hybrids`) into `public.tribes`, `public.tribe_archetypes`, and `public.tribe_archetype_configs`, plus `profiles.personal_tribe_*` columns. Verified idempotency (2x run on `healthtribe_canonical_final_test`) and full up/down rollback on disposable PG17 DB.
   - Separated personal wellness archetype from social membership / entitlements: `GET /api/tribes/archetypes`, `GET /api/tribes/personal`, `POST /api/tribes/personal/confirm` (one-time confirmation; returns `409` on Tribe switching), `GET /api/tribes/personal/members` (enforces `is_hidden_from_search`, `user_blocks`, `is_deleted`, `is_deactivated`, safe public fields only), `GET /api/tribes/personal/stories`, plus optional `tribe_key` filtering on `/api/challenges-v2/official/available` & `/api/stories`. Fixed `Join Tribe` CTA in Flutter without granting joining rewards or restricting general content.

2. **KliK Floating Tribe Mascot & Simplified My Tribe Screen:**
   - Created `TribePersonalisationProvider`, `TribeArchetypeAvatar`, `KlikTribeFloatingMascot` (bottom-left peek above nav, ~3s collapse to `42x42` circular dot, state preserved across rebuilds/navigation, hidden during camera/YAP/Run/Trek, cleared on logout/account switch; `Find my Tribe` entry point if unassigned), and `MyTribeScreen`.
   - Authentic Figma SVGs used for Metabolic Rebuilder, Super Movers, Yoga Harmonizer; clean Figma monograms (`RR`, `MH`) used for Recomp Rebel & Mystic Hybrids because original SVGs do not exist in repo or Figma (`MASCOT_ASSET_INVENTORY.md`).

3. **YAP Animated Talking Mascot (`Ai Assistant (1).lottie` & `(2).lottie`):**
   - Packaged both 75-frame / 25fps / `1500x1500` DotLottie v2 assets (`ai_assistant_v1.lottie` wavy scallop with ignored AE expressions vs `ai_assistant_v2.lottie` clean beveled hexagon with pure keyframes; Stage 3 Admin config default `variant_2`) inside `YapMascotWidget`, driven strictly by real speech/chat states (`idle`, `listening`, `processing`, `responding`, `clarification`, `error`) inside `VoiceLoggingSheet` without extra Gemini requests, mic overlap, or parent `KlikInsightPage` rebuilds. Retained `gemini-flash-latest` and production prompts.

4. **Original Figma Widget Mascots & Design Gap Closure:**
   - Audited Figma `G4mbhkDGnL0x50vlNR5MmI` widget boards (`9896:18387`, `12284:22428` / `12681:5180`, `12004:4053`, `12004:6105`, `12206:5376`, `12287:4833`, `12557:11451`).
   - Extracted & optimized transparent Figma mascot SVGs/PNGs (`5–33 KB` @3x PNGs; `run_your_way_widget_mascot.png` optimized `890 KB -> 112 KB`) and integrated into iOS WidgetKit + ActivityKit (`NutritionWidgetExtension`), Android `Stage4AdvancedWidgetProviders.kt` / `nutrition_widget_layout.xml`, and `Stage4VisualComparisonSheet` with dynamic metrics/redaction/CTAs (zero hardcoded sample values; experimental `Stretch Reminder`, `Reset`, `Meal Time`, `Up For A Challenge?`, `Run Run Run` kept disconnected per scope).

5. **Web Admin (`TribesManager.tsx` & Stage 3 `personalization` Config):**
   - Added `/api/admin/tribes/archetypes*` and Stage 3 toggles (`tribe_discovery_filters_enabled`, `tribe_floating_mascot_enabled`, `tribe_floating_mascot_peek_seconds`, `yap_mascot_variant`) in `TribesManager.tsx`.

## Verified Checks & Known Exceptions
- **Backend PG17:** `47/47` (`test_tribe_personalisation_and_seeding`, social/buddy/discovery, Stage 3) + `36/36` (`gulp`, `trek`, `running`, `klik`, `phase4`) passed. Pre-existing exceptions unchanged: `test_w1_currency_valuation.py` requires `healthtribe_test` by safety guard; `test_moderation_1d_stage3.py::test_story_media_guard_resolves_legacy_evidence_before_s3_signature` pre-existing ordering mismatch (`trek-pins/`).
- **Live Gemini Hinglish Probe:** `POST /api/nutrition/parse-voice` (`Besan ki roti, dahi, 1 katori daal aur gavar sabji`) hit upstream `504 DEADLINE_EXCEEDED` twice -> truthful `HTTP 503` (`simulated_inference: false`, `source_mode: live_gemini_error`, `retryable: true`) -> live AI accuracy marked `PENDING_LIVE_PROVIDER_VERIFICATION`.
- **Flutter:** `flutter analyze` `0 issues`; AI/YAP BEFORE (`45/45` in `9s`) vs AFTER (`49/49` in `11s`); Stage 4 / Gulp / Tribe (`41/41` in `3s`); broader 14-suite sweep (`125 passed, 1 pre-existing onboarding_unification_test.dart:256` two `"kcal"` widgets in Run V2 `IndexedStack`). `running_meal_widget_w2_test.dart` macOS/Linux Skia golden variance unchanged.
- **Web Admin:** `npx tsc --noEmit` `0 errors`; full `vitest run` **`16 files / 88 tests passed`**; `npm run build` (`vite build`) clean.
- **Pending:** Physical `Admin’s iPhone` founder UAT (`PENDING_FOUNDER_UAT`).
