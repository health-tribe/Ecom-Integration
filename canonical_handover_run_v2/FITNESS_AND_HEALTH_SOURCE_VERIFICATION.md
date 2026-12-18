# Fitness & Health Source Verification

## 1. KliK Overview Card Cleanup
- Removed the redundant `'Source: ${model.dataSourceLabel}'` chip render inside `_InsightFitnessCard` (`lib/features/health_vitals/presentation/screens/klik_insight_page.dart`).
- Preserved `InsightFitnessViewModel.dataSourceLabel` in `InsightCardResolver` (`founder_uat_closure_test.dart:472` verified unchanged), and verified via `test/run_v2_closure_and_screenshots_test.dart` (`Fitness overview omits redundant Source badge even when dataSourceLabel is populated`).

## 2. Combined Fitness Activity & Source Attribution (`KlikFitnessCombinedScreen`)
- Updated `lib/features/health_vitals/presentation/screens/klik_fitness_combined_screen.dart` (`_loadLocalActivities`, `_buildRunActivityCard`, `_trekSummarySubtitle`) to display account-scoped recorded **Run** (`ValueKey('fitness_run_activity_card')`) and **Trek** (`ValueKey('fitness_trek_history_card')`) workouts alongside synced HealthKit / Health Connect records.
- Inside detailed metric views, source attribution remains explicit (`Health Tribe GPS · recorded route and metrics are read-only.`, connected health sources toggle in `HealthDataSourceFloatingButton`, external workout deduplication via `RunHealthDeduplication.filterExternalWorkouts`).

## 3. Verified Telemetry & Health Data Invariants
- `health_sync_test.dart`, `founder_uat_closure_test.dart` (`Part E`), `trek_feature_test.dart` (`HealthKit dedup parity`), and `test_canonical_final_closure.py` (`test_04`, `test_05`) all passed:
  - Missing altitude/elevation renders `'—'` rather than hardcoded `+12 m`.
  - Genuine zero readings render as `'0'`, distinguished from missing/permission-denied states.
  - Externally synced health records remain read-only against manual edits.
  - Overlapping HealthKit/Health Connect workouts deduplicate against locally recorded Health Tribe GPS Run/Trek windows.
