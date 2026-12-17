# HEALTH DATA INTEGRITY & PROVENANCE REPORT

**Primary Files Audited & Hardened:**
- `canonical_repositories/app/lib/core/services/health_sync_service.dart`
- `canonical_repositories/app/lib/core/services/health_provider.dart`
- `canonical_repositories/app/lib/features/health_vitals/presentation/widgets/health_data_sources_sheet.dart`
- `Health-Tribe-App-device-qa/qa_server/discover_health_qa.py`

---

## 1. Specific Audit Findings Fixed

| Defect Found in Source Patches | Hardening Fix Implemented |
|---|---|
| **`aggregate_steps` blindly stamped `isManual: false` & sample `STEPS` points ignored** (`health_sync_service.dart:787`) | Added `HealthDataType.STEPS` point handling separating `RecordingMethod.manual` (`manualSteps`) from automatic samples (`verifiedAutomaticSteps`, deduplicated across sources); labeled sample-less OS totals honestly as `recordingMethod: 'unknown_aggregate'`. |
| **Missing device, source ID, recording method & interval fields on `HealthSourceContribution`** | Added `sourceId`, `sourceDeviceId`, `deviceModel`, `recordingMethod`, `recordedAt`, `endAt`, `isDeduplicatedExcluded`, and `dayKey`. |
| **Multi-source aggregate collapsed to `source_apps[0]` / first active source** (`discover_health_qa.py:624`, `health_provider.dart:339`) | `HealthProvider.inputSourceLabelFor` & `syncedReadOnlySourceFor` collect all distinct active synced sources (`Apple Watch + iPhone`); `discover_health_qa.py` preserves `source_apps`, `is_multi_source`, and per-metric `contributions`. |
| **Meaningful `0` values dropped** (`<= 0` checks in `discover_health_qa.py` & `> 0` fallback checks in `health_sync_service.dart`) | Preserved `0` values whenever `has_steps`, `has_active_calories`, `has_active_minutes`, `has_distance`, or `has_sleep` is true; distinct from absent (`null` / `No data`). |
| **Source contributions conflated with deduplicated totals & missing day-wise map** | Retained both deduplicated `contributionsByMetric` and full `rawContributionsByMetric` (marking overlap-excluded entries `isDeduplicatedExcluded: true`), plus added `HealthProvider.dayWiseContributionsForMetric(...)`. |
| **Toggling off primary health hub wiped `_todaySteps` & `_latestSummary`** (`health_provider.dart:312`) | `toggleDataSource(hub, false)` pauses active sync (`_healthSyncStatus = 'paused'`, persists `_disabledSources` per account) **without** deleting stored vitals or altering previously earned rewards/challenges. |
| **Synced records vs manual tampering** | Preserved UI read-only lock (`syncedReadOnlySourceFor`), QA HTTP `403` immutability on `POST`/`DELETE /api/health/vitals`, and challenge exclusion of `'manual'`/`'fitness_manual'` entries. |

---

## 2. Documented Provenance Limitations & Canonical Backend Dependencies

1. **Apple Health OS Aggregate Steps API (`getTotalStepsInInterval`)**: When HealthKit only returns an aggregated scalar step total without underlying `HealthDataType.STEPS` sample objects (e.g., unit tests overriding aggregate steps or restricted granular read states), iOS does not expose which proportion was manually entered in the Apple Health app vs step-counted by Watch/iPhone sensors. Our pipeline explicitly tags scalar-only totals as `unknown_aggregate` rather than fabricating `automatic` provenance.
2. **Canonical Backend Dependencies (`BACKEND_WRITE_OWNERSHIP_RELEASED`)**: PostgreSQL columns on `public.user_vitals` (`source_name`, `source_id`, `device_model`, `recording_method`, `is_manual`, `source_apps`, `contributions_by_metric`, `sleep_stages`, `day_key`), `POST /api/health/sync-hub`, HTTP `403` immutability in `routers/health.py`, and `USER_VITAL` `source_filter` in `services/activity_adapters.py` remain queued for the canonical backend agent per [BACKEND_OWNERSHIP_HANDOFF.md](file:///Users/nirmalapanchole/health-tribe-integrations/BACKEND_OWNERSHIP_HANDOFF.md).
