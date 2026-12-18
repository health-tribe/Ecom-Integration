# GULP IMPLEMENTATION STATUS MATRIX

| Workstream / Capability | Classification | Verification Evidence |
| :--- | :--- | :--- |
| PostgreSQL Gulp schema (`5` tables + `v1` seed) & reversible `_down.sql` | `IMPLEMENTED_AND_VERIFIED` | Applied to `healthtribe_canonical_final_test`; down->up verified in isolated PG17 DB `healthtribe_gulp_mig_test` |
| Backend `/api/hydration/*` & `/api/admin/stage3/gulp/*` APIs (`19` OpenAPI paths / `20` operations) | `IMPLEMENTED_AND_VERIFIED` | Mounted in live FastAPI (`8891`, `984` total OpenAPI paths); Pytest `test_gulp_hydration_closure.py` (`4/4` PASS) + live LAN smoke test (`200 OK`, unauthenticated `401`) |
| 48h Server-Clock Reward State Machine, Concurrent Settlement & Failed Settlement Retry | `IMPLEMENTED_AND_VERIFIED` | Pytest `test_48h_reward_settlement_concurrency_retry_and_maker_checker` & `test_failed_settlement_and_retry_recovery` (`4`-thread race safe, `1 Gold = 1,000 Silver = INR 1`) |
| Existing Canonical Hydration, Stage 4A Widget, Time State, UCGE & Wallet Foundations | `VERIFIED_ALREADY_EXISTING` | `HydrationTrackingService`, `WidgetSharedSnapshotV3`, `wallet_service.credit_wallet`, `reconcile_user_vital_challenges`, `Stage3` RBAC (`test_stage3_dynamic_configuration.py` `9/9`, `test_canonical_final_closure.py` `6/6`) |
| Flutter Gulp UI (`GS0..GS8`), 9 Figma SVGs, Bottle/Dial Controls, Offline Queue & Entry Points | `IMPLEMENTED_AND_VERIFIED` | `flutter analyze` (`0` issues) + `flutter test` (`58/58` PASS across Gulp + Stage 4A + UAT + P0 AI suites) |
| Web Admin `Stage3GulpRewardsPanel` (Settings + Challenges tabs, Maker-Checker & Liability Dashboard) | `IMPLEMENTED_AND_VERIFIED` | `npx tsc --noEmit` (`0`), `npm run build` (`vite` success), `vitest` (`13` files, `85/85` PASS incl. `gulp-admin.test.tsx`) |
| Rewards Payout Activation & Notification Permission Reward Task (`alerts`) | `PENDING_POLICY_APPROVAL` | `rewards_payout_enabled = false`, `tasks_config.alerts.enabled = false` in `v1` seed awaiting governance/compliance approval |
| iOS WidgetKit Pinning, Android Native Widget/Health Connect, & OS Notification Delivery | `PENDING_NATIVE_VERIFICATION` | iOS SWIFT/Android Kotlin updated & unit-tested; live OS widget extension & Android device tests require hardware UAT |
| Physical iPhone Founder End-to-End Walkthrough & Web Admin Interactive Browser Session | `PENDING_FOUNDER_UAT` | Consolidated iOS build step runs on `Admin’s iPhone`; Chrome DevTools session requires user browser remote debugging (`DevToolsActivePort`) |
