# PARALLEL AGENT CONSOLIDATION & MERGE PLAN

**Date:** 2026-12-17  
**Common Verified Baseline for Agent 2 & Agent 3:**
- **Mac Main Consolidation Code + Checkpoints:** `0b824e113605c03b35d07f55d443cb39cb192ebf` *(plus final security/safety/QA closure commit recorded on `main`)*
- **Agent 2 (Run / GPS Optimization):** Worktree `/Users/nirmalapanchole/health-tribe-run-optimization`, branch `feature/stage1a-run-optimization` (HEAD `7276cfd`, branched from `fb6fbc5` — `14` changed files, GPS/offline sync/20k-pt optimization). **Not merged here (pending Stage 1A handover review).**
- **Agent 3 (KliK AI & Shared ML):** Worktree `/Users/nirmalapanchole/health-tribe-klik-optimization`, branch `feature/stage1b-klik-ai-optimization` (HEAD `0b824e1`, branched from our latest `main`). **Not merged here (pending Stage 1B handover review).**

---

## 1. Strict Merge Ordering (After Independent Handover Reviews Pass)

1. **Step 1 — Land Mac Host Closure on `main`:** Already contains all `17/17` Customer Support entrypoints, `OrderHistoryScreen` multi-order/line picker, `CustomerSupportNavigator.openFromRunningSessionSelection` (no latest-run blind fallback & no `challenge_id` fabrication), and `P0` safety consistency.
2. **Step 2 — Merge Agent 2 (`feature/stage1a-run-optimization` -> `main`):**
   - Expected conflict: **`run_challenge_page.dart`** (lines ~966-985 where Mac adds the single `IconButton` calling `CustomerSupportNavigator.openFromRunningSessionSelection(...)` inside `RunPage.actions`).
   - Resolution rule: Keep **all** of Agent 2's GPS accuracy, offline sync, `run_history_section.dart`, `run_tracker.dart`, `run_challenge_store.dart`, and `dynamic_widget_snapshot.dart` changes; preserve our single `IconButton` in `RunPage.actions` passing `_runs` to `openFromRunningSessionSelection(...)`.
   - Zero other overlapping Support files (`run_tracking_page.dart`, `health_sync_service.dart`).
3. **Step 3 — Merge Agent 3 (`feature/stage1b-klik-ai-optimization` -> `main`):**
   - Since Agent 3 ALREADY branched cleanly from `0b824e1`, trivial rebase onto final `main` closure commit is expected.
   - Verify shared ML dependency compatibility (`google_mlkit_commons`, `text_recognition`, `barcode_scanning`, `language_id`, plus KliK image/pose plugins) in `pubspec.lock` and verify **single shared CareIntelligence/ML runtime** (zero duplicate ML singletons) + **no changes to `dynamic_widget_snapshot.dart` Run fields** landed in Step 2.
4. **Step 4 — Post-Merge Gate:**
   - Re-run `flutter analyze`, `customer_support_host_integration_test.dart`, `customer_support_care_ml_integration_test.dart`, Stage 1A Run benchmark tests, Stage 1B KliK tests, and `run_unified_e2e_acceptance.py` before cutting a release branch.

See [SHARED_FILE_OWNERSHIP_MATRIX.csv](file:///Users/nirmalapanchole/health-tribe-integrations/SHARED_FILE_OWNERSHIP_MATRIX.csv) and [RUN_AGENT_SUPPORT_CONTRACT.md](file:///Users/nirmalapanchole/health-tribe-integrations/patches/RUN_AGENT_SUPPORT_CONTRACT.md).
