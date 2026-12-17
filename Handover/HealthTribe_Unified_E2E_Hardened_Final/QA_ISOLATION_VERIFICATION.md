# QA State Isolation, Fail-Loud Persistence & Security Boundary Verification

Verified by `qa_tools/tests/test_hardening_boundaries.py::test_isolation_fail_loud_corrupt_state_and_prod_guard` and `qa_tools/run_unified_e2e_acceptance.py` at commit `48a3afb`.

## 1. Interactive Device QA State Preservation

- Pre-hardening backup created at `backups/pre_hardening_c336827_20261217T050744Z/`.
- `commerce_qa.py`, `discover_health_qa.py`, `seed_forme_demo.py`, and `run_qa_backend.py` now dynamically resolve:
  - `HT_QA_COMMERCE_STATE_PATH`
  - `HT_QA_HEALTH_STATE_PATH`
  - `HT_QA_FORME_DEMO_PATH`
  - `HT_SUPPORT_REF_DB`
  - `HT_SUPPORT_SANDBOX_DIR`
- `qa_tools/run_unified_e2e_acceptance.py` executes inside an isolated `TemporaryDirectory` on ports `8799` / `4177` (separate from interactive `8765` / `4173`), asserting byte-for-byte identical SHA-256 checksums before and after execution:
  - `qa_commerce_state.json`: `8cac814d88232e5cf13f5b4adb09afb3be637380d7964293b52a19164eae7439` (unchanged)
  - `qa_health_state.json`: `f71b0f65fafb7746311ad1e1e5bdada7e54aa2233eaf8fc5f535b4b24e8f71fc` (unchanged)
  - `qa_device_uat.db`: `82e8f090cdd28d963ea34e2588a0966e032b3f689268e85537c387d6eeac33da` (unchanged)

## 2. Fail-Loud Corrupt Persistence

- `_load_all_state()` (`commerce_qa.py`), `_load_health_state()` (`discover_health_qa.py`), and `load_forme_demo()` (`seed_forme_demo.py`) raise `RuntimeError` visibly on invalid JSON or non-object roots instead of silently resetting user financial/order state to `{}`.

## 3. QA Access & Environment Boundaries

- **Fail-closed production/staging guard**: `build_local_reference_app`, `run_qa_backend.py`, and `register_qa_commerce_routes` refuse to start (`RuntimeError`) when `HT_ENV`, `APP_ENV`, `FLAVOR`, or `ENVIRONMENT` is `prod`, `production`, `staging`, or `stage`.
- **Tightened CORS**: Removed blanket private-LAN regex in `local_support_ref_server.py`; restricted origins strictly to `HT_QA_ALLOWED_ORIGINS` (defaulting to `127.0.0.1:4173`, `localhost:4173`, `192.168.1.16:4173`, `127.0.0.1:5173`, `localhost:5173`) with explicit `allow_headers` including `Cache-Control`.
- **Role- & partner-scoped commerce admin**: Replaced flat `ADMIN_QA_TOKENS` allowlist with `QA_ADMIN_TOKEN_ROLES` (`OPERATIONS_ADMIN`, `SUPER_ADMIN`, `FINANCE_ADMIN`, `CUSTOMER_CARE`, `SUPPORT_SUPERVISOR`, `PARTNER_ADMIN` scoped to `partner-1` vs `partner-forme`). Care/Finance tokens return HTTP `403` on fulfilment/inventory mutations; cross-partner mutations return HTTP `403`.
