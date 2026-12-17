# HEALTH SYNC, DEDUPLICATION & CONNECTED SOURCES REPORT (PART E + UX POLISH)

**Primary Files:**
- `canonical_repositories/app/lib/core/services/health_sync_service.dart`
- `canonical_repositories/app/lib/core/services/health_provider.dart`
- `canonical_repositories/app/lib/features/health_vitals/presentation/widgets/health_data_sources_sheet.dart`
- `canonical_repositories/app/lib/features/health_vitals/domain/insight_card_resolver.dart`
- `canonical_repositories/app/lib/features/health_vitals/presentation/screens/klik_insight_page.dart`
- `canonical_repositories/app/lib/features/health_vitals/presentation/screens/klik_fitness_combined_screen.dart`
- `canonical_repositories/app/lib/features/health_vitals/presentation/screens/klik_vitals_health_combined_screen.dart`
- `canonical_repositories/app/lib/features/health_vitals/presentation/screens/klik_health_page.dart`
- `canonical_repositories/app/lib/features/health_vitals/presentation/screens/klik_vitals_page.dart`
- `canonical_repositories/app/lib/features/health_vitals/presentation/screens/health_dashboard_screen.dart`
- `Health-Tribe-App-device-qa/qa_server/unified_qa_extensions.py`
- `Health-Tribe-App-device-qa/qa_server/discover_health_qa.py`

---

## 1. Platform Query & Metric Calculation Fixes

1. **iOS vs Android Split Read Types (`platformReadTypes`):** Removed Android-only `SLEEP_SESSION` from iOS HealthKit queries (preventing silent iOS query failures) and enabled platform-correct HRV (`HEART_RATE_VARIABILITY_SDNN` on iOS; `HEART_RATE_VARIABILITY_RMSSD` on Android) plus sleep stages (`SLEEP_ASLEEP`, `SLEEP_DEEP`, `SLEEP_REM`, `SLEEP_LIGHT`, `SLEEP_AWAKE`, `SLEEP_IN_BED`).
2. **Sleep Parsing Order Fix (`fetchTodaySummary`):** Handled `SLEEP_*` types **before** generic `NumericHealthValue` branching so Apple HealthKit sleep samples wrapped in `NumericHealthValue` are no longer silently discarded.
3. **Watch + iPhone Overlap Deduplication:** `_deduplicateCumulativePoints` removes overlapping cumulative step/distance/energy intervals across Watch & iPhone, while `_computeDeduplicatedSleep` merges overlapping sleep intervals into total duration + `sleepSessionCount` + stage breakdown (`sleepStageMinutes`).
4. **Calorie & Resting HR/HRV Accuracy:** Restored `dedup.excludedWorkouts` calorie deduction so workouts aren't double-counted against daily energy, and sorted Resting HR / HRV samples chronologically by timestamp rather than relying on insertion order.
5. **Honest Empty & Error Semantics (`MetricDataState`):** Replaced misleading hardcoded numeric defaults (`0`, `56`, `65`, `120`, `80`, `90`, `12000`, `98`, `36.5`, `'7'`) with `--` / `'No data'`, `'Permission needed'`, or `'Sync failed'`, and switched initial authorization request to `requestPermissions(stepsOnly: false)`.

---

## 2. Founder Connected Data Sources UX & Write Protection

- **Card Layout Cleanup:** Removed `"Apple Health synced"` from appearing above Fitness & Health insight cards (`_InsightFitnessCard`, `_InsightHealthCard`) and combined detail cards (`KlikFitnessCombinedScreen`, `KlikVitalsHealthCombinedScreen`), placing `Source:` / `Input:` cleanly inside each card alongside `MetricDataState` guidance.
- **Floating Frosted Bottom `Data Sources` Dock (`HealthDataSourceFloatingButton`):** Added translucent glass pill floating at the bottom (with `92px` scroll clearance) that opens `_ConnectedDataSourcesSheetContent`. Only **actually connected sources** render, one per line with 3 parts: `[1] App Icon`, `[2] App Name`, `[3] Green/grey interactive connected <-> deactivate switch` persisted per account in `_disabledSources`.
- **Detail Provenance & Read-Only Enforcement:** `HealthMetricProvenanceSection` inside metric detail sheets shows synced source provenance, last sync timestamp, and sleep stages; `syncedReadOnlySourceFor` hides manual Edit/Save/Delete controls for synced records, mirrored by HTTP `403` enforcement in `discover_health_qa.py`.

---

## 3. KliK 3D Circular Floating Wheel Polish (`_KlikFloatingActionDock`)

- Backside/outer translucent glass ring transparency set to `10%` (`alpha: 0.10`).
- Center action circle darkened (`#4B5563 -> #334155 -> #1E293B`) with multi-layer subtle 3D drop shadows and radial highlight depth while retaining all 5 thumb-scroll items (`Run`, `Trek`, `Ping`, `Gulp`, `Poke`).
