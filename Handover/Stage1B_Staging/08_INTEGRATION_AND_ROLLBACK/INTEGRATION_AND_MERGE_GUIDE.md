# Integration & Merge Guide (`feature/stage1b-klik-ai-optimization` -> Consolidated Host)

## 1. Pre-Merge Checks
- Confirm baseline commit `0b824e113605c03b35d07f55d443cb39cb192ebf` and Stage 1B final commit recorded in `00_START_HERE/MASTER_HANDOVER.md`.
- Note gitignored local file: `Health-Tribe-App-integration/lib/core/constants/api_endpoints.dart` was excluded from git commits (already present in consolidated workspace). Ensure `api_endpoints.dart` remains in consolidated `lib/core/constants/` before running `flutter test` or builds.

## 2. Coordinating With Stage 1A Run Agent (`klik_insight_page.dart` & `health_sync_service.dart`)
- **Zero Conflict Zone Confirmed:** Stage 1A Run agent's patch (`01_klik_first_tab_run_entry_proposal.patch`) modifies `_Header` / line ~431 in `klik_insight_page.dart` and `health_sync_service.dart` (`260-360`). Stage 1B left `_Header`, `klik_insight_page.dart` lines 1–483, and `health_sync_service.dart` completely untouched, inserting `KlikNutritionInsightsCard` below `_CalorieWeeklyChartCard` (line 484).
- Recommended order: Merge Stage 1A first or Stage 1B first, then apply the non-conflicting portable patches from `01_SOURCE_AND_PATCHES/portable_patches/`.

## 3. Coordinating With Agent 1 (Customer Care, Auth, Commerce, Admin, Backend)
- Verify `app_providers.dart` retains `speechToTextAdapter: HostSpeechToTextAdapter()` inside `sharedMlServiceProvider`.
- Merge `focusswitchpage.dart` patch cleanly to eliminate the pre-existing hardcoded Gemini key on consolidated `main`.
- Ensure Windows backend implements the 4 proposed `/api/nutrition/*` + `/api/config/klik` endpoints in `06_ADMIN_AND_API_CONTRACTS/PROPOSED_BACKEND_CONTRACTS.md` (Flutter client works offline/locally via SQLite & SharedPreferences adapters until backend endpoints go live).

## 4. Post-Merge Verification Commands
```bash
cd Health-Tribe-App-integration
flutter analyze --no-pub lib/
flutter test --no-pub --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://127.0.0.1:8000 \
  test/klik_stage1b_engines_and_security_test.dart \
  test/klik_stage1b_voice_and_camera_lifecycle_test.dart \
  test/klik_stage1b_widgets_and_goldens_test.dart \
  test/customer_support_care_ml_integration_test.dart \
  test/health_sync_test.dart \
  test/ucge_dynamic_challenge_test.dart
```
