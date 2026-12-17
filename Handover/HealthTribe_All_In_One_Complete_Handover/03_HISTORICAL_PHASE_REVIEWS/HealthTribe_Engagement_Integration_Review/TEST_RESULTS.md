# Automated Test & Static Analysis Results (`TEST_RESULTS.md`)

Executed on `/Users/nirmalapanchole/health-tribe-integrations/Health-Tribe-App-integration` (`feat/engagement-v042-integration`, Flutter `3.44.6`, Dart `3.12.2`).

## 1. Static Analysis Comparison

| Scope | Baseline (`148e1ac`) | Final (`feat/engagement-v042-integration`) | Verdict |
|---|---|---|---|
| **Full Repo (`flutter analyze`)** | **5 issues** (`run_route_preview.dart:215` info; `test/api_environment_test.dart:187-188` 4 errors) | **5 issues** (exact same 5 pre-existing issues) | **0 new issues** |
| **Engagement Host + Tests (`flutter analyze test/engagement_integration/ lib/core/services/engagement/`)** | N/A | **0 issues** | Clean |
| **Frozen Standalone V0.4.2 (`core` + `flutter_bridge` + `example`)** | 0 issues | **0 issues** | Clean |

## 2. Test Suite Counts & Baseline Diff (INT-04)

| Suite | Passed | Skipped | Failed / Errors | Notes |
|---|---|---|---|---|
| **Standalone V0.4.2 (`core`)** | **80** | 0 | **0** | Frozen (`93/93` SHA-256 intact) |
| **Standalone V0.4.2 (`flutter_bridge`)** | **4** | 0 | **0** | DST / timezone / platform driver |
| **Standalone V0.4.2 (`example`)** | **1** | 0 | **0** | Excluded from production app |
| **Engagement Host Integration (`test/engagement_integration/`)** | **16** | 0 | **0** | Includes INT-01..08, I6, I7, I8, I9 |
| **Full Repo Run — Baseline (`148e1ac`, pre-integration)** | **548** | 0 | **39 (+1 compile-error file)** | Captured in `backups/baseline_148e1ac_test.txt` (`test/api_environment_test.dart` compile error + 39 baseline failures) |
| **Full Repo Run (Post INT-06, prior to INT-07/08 host test addition)** | **578** | 1 | **39 (+1 compile-error file)** | Captured in `backups/final_regression_test.txt`; Python diff confirms **`EXACT_NEW_FAILURES: []`** vs `148e1ac` baseline (`+30` passing = `15` Engagement + concurrent CS tests) |
| **Post-INT-08 Targeted & Repo Analyzer Verification** | **16 host integration + 85 standalone** | 0 | **0 (5 pre-existing repo analyzer issues unchanged)** | Latest runs executed after final INT-07/INT-08 edits (`contract_verification_test.dart`, `notification_and_navigation_test.dart`, `e2e_regression_i8_i9_test.dart`, V0.4.2 core/bridge/example, full `flutter analyze`) |
