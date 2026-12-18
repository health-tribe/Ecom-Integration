# GIT COMMIT & BRANCH REGISTRY

**Workspace Root:** `/Users/nirmalapanchole/health-tribe-integrations`  
**Release Candidate Tag (All 3 Canonical Repos):** `rc/gulp-security-uat-closure-20261218`  
**Remote Pushes:** **None** (zero unauthorized pushes performed)

---

| Repository | Branch | Pre-Gulp Checkpoint (`backup/pre-gulp-integration-20261218`) | Accepted Gulp Baseline (`rc/gulp-hydration-20261218`) | Final Security Closure HEAD (`rc/gulp-security-uat-closure-20261218`) | Patch Artifacts (`patches/`) |
|---|---|---|---|---|---|
| `canonical_repositories/backend` | `integrate/canonical-full-stack-closure` | `0b60d24` | `20dc606` | **`6fa79e0`** | `backend_gulp_security_closure.patch` (`20dc606..6fa79e0`), `backend_gulp_cumulative.patch` (`0b60d24..6fa79e0`) |
| `canonical_repositories/app` | `fix/p0-ai-quality-regression` | `9e46930` | `fb24e34` | **`6435a47`** | `app_gulp_security_closure.patch` (`fb24e34..6435a47`), `app_gulp_cumulative.patch` (`9e46930..6435a47`) |
| `canonical_repositories/admin` | `integrate/stage5-final-admin` | `4644516` | `9effac2` | **`a0397e4`** | `admin_gulp_security_closure.patch` (`9effac2..a0397e4`), `admin_gulp_cumulative.patch` (`4644516..a0397e4`) |

---

## Database Schema Migrations Included (`migrations/`)

1. `20261218_01_gulp_hydration_closure.sql` (+ `_down.sql`) — Base Gulp profiles, water logs, reward campaigns, task qualifications, and settlement ledger linkage.
2. `20261218_02_gulp_security_hardening.sql` (+ `_down.sql`) — Security hardening columns:
   - `public.gulp_hydration_profiles`: `clinician_limit_authoritative`, `clinician_limit_set_by`, `clinician_limit_updated_at`, `widget_verified_device_id`, `widget_evidence_meta`
   - `public.gulp_task_qualifications`: `is_simulated`, `simulated_at`, `last_revalidated_at`
   - Verified rollback -> upgrade roundtrip cleanly in isolated PG17 `healthtribe_gulp_mig_test` (exit `0`).
