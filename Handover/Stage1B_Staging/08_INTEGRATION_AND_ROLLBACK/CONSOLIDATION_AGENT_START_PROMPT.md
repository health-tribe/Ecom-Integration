# Consolidation Agent Start Prompt (Stage 1B Integration)

Copy/paste this briefing when consolidating Stage 1B (`feature/stage1b-klik-ai-optimization`) into the main unified branch:

> You are consolidating **Stage 1B (KliK AI, Shared ML, Nutrition Intelligence & Personalization)** from worktree `/Users/nirmalapanchole/health-tribe-klik-optimization` (branch `feature/stage1b-klik-ai-optimization`) alongside Agent 1 (Customer Care / Web Admin / Commerce) and Agent 2 (Stage 1A Run / HealthSync dedup).
>
> 1. Read `00_START_HERE/MASTER_HANDOVER.md`, `08_INTEGRATION_AND_ROLLBACK/SHARED_FILE_OWNERSHIP_MATRIX.csv`, and `08_INTEGRATION_AND_ROLLBACK/INTEGRATION_AND_MERGE_GUIDE.md`.
> 2. Preserve:
>    - `GEMINI_MODEL = "gemini-flash-latest"` (no upgrade or hardcoded keys)
>    - `healthtribe_care_intelligence` package intact (already verified `61/61` package tests + `10/10` host ML integration tests)
>    - `healthtribe_engagement` master-disabled defaults & complaint suppression (`80/80` tests)
>    - `klik_insight_page.dart` Stage 1A `_Header` entry (`~line 431`) alongside Stage 1B's `KlikNutritionInsightsCard` (`~line 484+`)
>    - `HealthSyncService` GPS dedup wiring from Stage 1A
> 3. Ensure `focusswitchpage.dart`'s hardcoded Gemini API key remediation (`POST /api/pattern-break/ai/chat`) and `KlikSessionGuard` land cleanly.
> 4. Run full `flutter analyze --no-pub lib/` + `flutter test` with `--dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://127.0.0.1:8000` (with local `api_endpoints.dart` in place), plus hand over `06_ADMIN_AND_API_CONTRACTS/` contracts to the Windows backend (`htt-flutter`) and Admin (`learn-hub`) owners.
