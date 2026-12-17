# HEALTH SOURCE INTEGRITY & UCGE AUDIT REPORT

---

## 1. Provenance & Aggregation Hardening (`routers/health.py`) (**IMPLEMENTED / LOCALLY_VERIFIED**)

1. **Removed Unverified Auto-Promotion Fallback:**
   - Defaulted `HealthSyncHubRequest.recording_method` to `"unknown"` instead of auto-promoting missing metadata to `"automatic"`.
   - Removed fallback promotion in `sync_health_hub` and `build_guarded_vital_record` so missing recording-method or sample provenance never qualifies aggregate activity as verified.
2. **Exact Bucket Reconciliation & Bounds Enforcement:**
   - Enforces `verified + manual <= total` (`HTTP 422` on violation).
   - Reconciles buckets strictly: `verified + manual + unknown_aggregate == total`.
   - Preserves zero readings, day-wise and source-wise breakdown, and read-only protection against manual overwrites of externally synced metrics (`HTTP 403` confirmed on live `/api/health/vitals` overwrite attempt against synced steps).

---

## 2. Ingestion & Challenge Path Audit (**LOCALLY_VERIFIED**)

Verified across `test_canonical_final_closure.py`, `test_step_challenges.py`, `test_ucge_phase1/2/10*`, `test_running_integrity.py` (`59/59` core suite pass) and live E2E (`J5`, `J6`, `J7`):
- **`/api/health/sync-hub`**: Strict provenance separation (`verified` vs `manual` vs `unknown_aggregate`), idempotency, and read-only external sync protection verified.
- **`/api/health/vitals` & `/api/users-v2/vitals`**: Audited for manual bypass; manual overwrite of externally synced metrics fails with `HTTP 403`.
- **`/api/v1/activity/steps/sync`**: Verified via `test_step_challenges.py` for idempotency, stale timestamp conflict rejection, and multi-source concurrency.
- **`/api/challenges-v2/*` (UCGE)**: Consumes eligible verified activity only (`source_filter.verified_only = true`); official running rewards remain disabled; `1 Gold = 1,000 Silver = INR 1` active invariant preserved.

---

## 3. Known Trust Boundary & Limitations (**TRANSPARENT DISCLOSURE**)

- **No Hardware Attestation Implemented:** The backend distinguishes device-reported `"automatic"` vs `"manual"` vs `"unknown"` recording metadata from client SDKs (Apple HealthKit / Health Connect) and enforces server-side reconciliation and read-only protections, **but it does NOT perform cryptographic hardware/platform attestation (such as Apple App Attest or Google Play Integrity)**. A compromised or forged client sending spoofed `"automatic"` metadata cannot be cryptographically disproven until hardware attestation is added.
- **Physical Sensor Check:** End-to-end Apple HealthKit step/sleep/HR/workout sync from `Admin’s iPhone` remains **PENDING_FOUNDER_UAT**.
