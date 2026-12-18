# Health Tribe Consolidated Project Memory (`memory.md`)

See [PROJECT_MEMORY.md](file:///Users/nirmalapanchole/health-tribe-integrations/PROJECT_MEMORY.md) for the full release-candidate state, and [canonical_repositories/backend/memory.md](file:///Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/backend/memory.md) / [canonical_repositories/admin/memory.md](file:///Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/admin/memory.md) for repository logs.

## Quick Pointer Summary (2026-12-18 Final Consolidation)
- **Active Release Candidate:** `rc/final-application-consolidation-20261218`
- **Backend (`canonical_repositories/backend` @ `integrate/canonical-full-stack-closure`):** Consolidated from `4bda390` (currency advisory-lock timestamp fix + moderation/W1 test closures, PG17 `61/61` passed)
- **Flutter App (`canonical_repositories/app` @ `fix/p0-ai-quality-regression`):** Merged Agent 2 `0476fb4` at `8521b51` + Meal Planning & Grocery V2 Figma UI + YAP Start Chat / Meal Ideas + iOS `CFBundleVersion=23` extension sync (`133/133` cross-module tests passed; Android compilation blocked pending SDK/Gradle)
- **Web Admin (`canonical_repositories/admin` @ `integrate/stage5-final-admin`):** `cf701a2` (`npx tsc --noEmit` `0` errors, `16` Vitest suites `88/88` passed, `vite build` `10.45s`)
- **Invariants Preserved:** `1 Gold = 1,000 Silver = INR 1`; official Run & Trek rewards disabled; `gemini-flash-latest` & production AI prompts retained; `live_activities_enabled: false` fail-closed; `Stretch Reminder` disabled; zero remote pushes or AWS/Shopify writes.
- **Phase 6B Recommendation Engine (`~/health-tribe-phase6-backend` @ `feature/phase6-recommendation-intelligence`):** Shared contract in [phase6_contracts/SHARED_PHASE6_API_CONTRACT.json](file:///Users/nirmalapanchole/health-tribe-integrations/phase6_contracts/SHARED_PHASE6_API_CONTRACT.json); reversible migration `20261218_06`; saved nutrition hardening + 5-layer recommendation engine + Stage 3 governance & attribution analytics verified on `healthtribe_phase6_backend_test` (`99 passed, 8 DB-gated skips, 0 failed`).
