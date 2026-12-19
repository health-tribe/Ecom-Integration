# Health Tribe Unified Commerce — Consolidated Release Candidate & Staging Deployment Plan

- **Date:** 2026-12-19
- **Decision Status:** **BACKEND + PG17 + STANDALONE + LIVE HTTP E2E GREEN; CHROME DEVTOOLS BROWSER E2E BLOCKED (`DevToolsActivePort` ENOENT); LIVE PROVIDER WRITES & FLAGS REMAIN OFF UNTIL DEPLOYMENT APPROVAL**

---

## 1. Consolidated Release Candidate Branches & Patches (Canonical Repositories Untouched)

| Workstream | Isolated Branch & Worktree | Base Commit | Candidate HEAD | Additive Patch (`docs/`) | Clean `git apply --check` |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Backend H2B (RC4.3 — Latest)** | `rc/h2b-rc4.3-unified-commerce-backend` (`/Users/nirmalapanchole/health-tribe-h2b-rc-backend`) | `7cd1caec5e8e3dfaf2d700769f78b09084feaa0a` (ancestor `fb1f9d76123b8f05c08be1532f13708ad0da5c79`) | `ba905676fde7207068c7d51b8ddadb60e9c90ba2` | `H2B_RC4_3_BACKEND_CANDIDATE.patch` (`810,483 B`) | **PASS** |
| **Web Admin H3 (`CI01–CI15`+)** | `rc/h3-unified-commerce-admin` (`/Users/nirmalapanchole/health-tribe-h3-rc-admin`) | `fbbffd0a53db60695bc1d663074471847f42c3e4` | `30286c46afb0dc7b72b600006a2a84b9096d748a` | `H3_ADMIN_RC_ADDITIVE.patch` (`243,066 B`) | **PASS** |
| **Flutter App H4 (`CM01–CM09`)** | `rc/h4-unified-commerce-app` (`/Users/nirmalapanchole/health-tribe-h4-rc-app`) | `bc3c771f597c9c10db67d2299e58ea710f238f29` | `d6cc0681e8ac783032b4f9098ea2565efaeb29cb` | `H4_FLUTTER_RC_ADDITIVE.patch` (`176,827 B`) | **PASS** |
| **Backend H2A.3 (RC4.1 Reference)** | `review/h2a-unified-commerce-backend` (`/Users/nirmalapanchole/health-tribe-h2a-backend`) | `5ab2b1927b811e09fba83ae7669d445ffc242688` | `67b670b3570a13df8e63f61417c9c235b6127562` | `H2A_3_BACKEND_ADDITIVE.patch` (`829,529 B`) | **PASS** |
| **Backend RC4.2 Candidate Patch** | Detached clean apply over `14130ab6` (`20261219_11` delta) | `14130ab696d3ddb96108d947c452e7e2c2bae64d` | Synthetic verified tree | `H2B_RC4_2_BACKEND_CANDIDATE.patch` (`770,645 B`) | **PASS** |

---

## 2. Exact Canonical Merge Strategy (Post-Approval Only)

1. Verify canonical RC4.3 consolidation HEADs match `7cd1caec` (backend), `fbbffd0a` (admin), `bc3c771f` (app) before fast-forward/merge.
2. Take an RDS automated/manual snapshot prior to schema execution.
3. Land Backend first (`rc/h2b-rc4.3-unified-commerce-backend -> ba905676fde7207068c7d51b8ddadb60e9c90ba2`) with all 5 runtime flags OFF (`0`).
4. Land Web Admin (`rc/h3-unified-commerce-admin -> 30286c46afb0dc7b72b600006a2a84b9096d748a`) with `VITE_COMMERCE_OPS_UI_ENABLED=false` (hidden from operators while verifying host Admin/Support routes).
5. Land Flutter App (`rc/h4-unified-commerce-app -> d6cc0681e8ac783032b4f9098ea2565efaeb29cb`) — backward-compatible against Flags-OFF digital/legacy backend behavior.

---

## 3. Staging Migration & Rollback Plan

- **RC4.3 Staging Migration Slot:** Execute post-manifest order `100` (`migrations/CANONICAL_POST_MANIFEST_ORDER.json`):
  - **UP:** `migrations/sql/20261219_13_unified_oms_h2a3_closures.sql` (following untouched `_08`..`_12`, copy preserved in `uniware_shiprocket/migrations/rc4_3/`).
  - **DOWN (Guarded):** `migrations/sql/20261219_13_unified_oms_h2a3_closures_down.sql` refuses destructive drop if `PROVIDER_VERIFIED` routes or live manual/reservation rows exist; clean teardown works on pre-activation staging databases (`test_evidence/h2b_rc43_pg17_lifecycle.log`).
- **Pre-Activation Rollback:** Before enabling runtime flags (`HT_COMMERCE_OPS_ENABLED=1`), flip ECS task definition env vars back to `0` (`HT_COMMERCE_OPS_ENABLED=0`, `HT_UNIWARE_ENABLED=0`), wait for drain, and optionally run `_13_down.sql` on empty unified tables.

---

## 4. AWS Staging Path, Private S3/KMS, Feature Flags & Sandbox Checklist

### A. Feature Flag Rollout Sequence (Default All OFF in Code & Task Definitions)
| Env Flag | Deploy Stage (Step 0) | Staging Smoke / Sandbox Read (Step 1) | Controlled Sandbox UAT (Step 2) | Production Gate |
| :--- | :---: | :---: | :---: | :--- |
| `HT_COMMERCE_OPS_ENABLED` | `0` | `1` (Admin Ops + Unified Checkout) | `1` | Enable after staging smoke + Chrome UI sign-off |
| `HT_UNIWARE_ENABLED` | `0` | `1` (Webhook inbox + mock/sandbox) | `1` (Sandbox tenant only) | Enable after Unicommerce Model A UAT |
| `HT_SHIPROCKET_WRITES_ENABLED` | `0` | `0` (Read-only pickup/courier verify) | `1` (Sandbox account only) | Requires explicit Logistics + Founder sign-off |
| `HT_SHIPROCKET_COD_ENABLED` | `0` | `0` | `0` | **Must remain `0` until Finance/Risk sign-off** |
| `HT_UNIFIED_WORKERS_ENABLED` | `0` | `0` (Manual/on-demand worker only) | `1` | Enable after EventBridge schedule & DLQ alarm check |
| `VITE_COMMERCE_OPS_UI_ENABLED` | `false` | `true` (Staging Admin only) | `true` | Enable in Admin CI/CD alongside backend `HT_COMMERCE_OPS_ENABLED=1` |

### B. Private S3 Storage & KMS Verification (`ap-south-1`)
- Confirm private bucket (`PRIVATE_S3_BUCKET`) has **Block Public Access = ON**, bucket policy denies unencrypted `s3:PutObject`, and default encryption uses KMS (`SSE-KMS` with staging CMK).
- Verify IAM ECS Task Role grants `s3:PutObject`, `s3:GetObject`, `kms:GenerateDataKey`, `kms:Decrypt` strictly scoped to prefixes `commerce-labels/*` and `commerce-reports/*` (`integrations/storage.py`).
- Verify `GET /api/v1/commerce-ops/partners/{partner_id}/packages/{package_id}/documents/{doc_kind}` streams private bytes directly via backend RBAC + `SHA-256` digest check — never issuing public S3 URLs.

### C. Sandbox Credentials & Secrets Manager Checklist (Dry-Run Only Before UAT)
- Store Unicommerce sandbox `facility`, `tenant`, `client_id`, `client_secret` and Shiprocket sandbox API user email/password/webhook secret strictly in AWS Secrets Manager (`kms:arn` reference in `commerce_integration_connections.credential_reference`, zero plaintext secrets in RDS/logs/responses).
- Configure partner allowlisted hosts for `PrivateDocumentLoader` (PDF SSRF pinning over HTTPS `:443` only).
- Point Razorpay staging webhook to `/api/commerce/webhooks/razorpay` using test mode (`rzp_test_*`) and `RAZORPAY_WEBHOOK_SECRET`.

### D. Monitoring, Logs & Reconciliation Instructions
- Monitor `commerce_integration_api_trail` and CloudWatch structured JSON logs for HTTP `409`/`422`/`502`/`503` spikes, ensuring PII/credentials/signed URLs stay redacted.
- Alert on:
  - `commerce_integration_webhook_inbox` rows in `QUARANTINED` or `FAILED` > 0 (`worker_status='DEAD_LETTER'`).
  - `commerce_integration_operations` rows stuck in `UNCERTAIN` (`next_attempt_at` overdue).
  - `commerce_integration_late_payment_exceptions` rows with `resolution_status='OPEN'` (`requires_finance_review=true` / `requires_support_review=true`).
  - `commerce_integration_inventory_reservations` expired holds exceeding SLA prior to worker sweep.
- Recovery procedure: Run read-only reconciliation (`CI11` / `reconciliation.py` lookup-only endpoints) before triggering manual retry; never replay unverified state-mutating Shiprocket/Uniware writes.

---

## 5. Summary of Verified Integrated Testing (`ba90567`)

- **Backend PG17 Flags-OFF (`ba90567`):** `128 passed, 0 failed, 1 skipped` (`h2b_rc43_flags_off.log`, `test_commerce_integration_m4_schema.py:111` sibling directory skip).
- **Backend PG17 Flags-ON (`ba90567`):** `157 passed, 0 failed, 1 skipped` (`h2b_rc43_flags_on.log`).
- **Auth Contract (`ba90567`):** `3 passed` (`h2b_rc43_auth_contract.log`).
- **Local Live Stack Cross-Client HTTP + Loopback Sandbox + PG17 E2E:** PASS (`h2b_rc43_live_stack_e2e.log` + `279` sanitized HTTP trace records in `live_e2e_http_trace.jsonl`).
- **Standalone Suites:** Uniware/Shiprocket `132/132` (`uniware_shiprocket_tests.log`), Shopify `364/364` (`shopify_regression.log`), Customer Support `200/200` (`customer_support_regression.log`).
- **H3 Admin (`30286c4`):** `120/120` Vitest + `tsc --noEmit` + `npm run build` (`h3_admin_vitest_and_build.log`).
- **H4 Flutter (`d6cc068`):** `70/70` Flutter tests + `flutter analyze` + `build/web` (`h4_flutter_analyze_and_test.log`).
- **PG17 Lifecycle Parity:** `_13` UP / repeat-UP / clean DOWN / parity / RE-UP / guarded DOWN PASS (`h2b_rc43_pg17_lifecycle.log`), `CLEANUP_EC=0`.
- **Interactive Chrome Browser DevTools UI E2E:** **BLOCKED (`DevToolsActivePort` ENOENT)** on host; Vite Admin (`:5174`) and Flutter Web (`:8088`) built and served cleanly against `:8010`.

---

## 6. Remaining Gates Requiring Explicit Approval

1. **Chrome Remote Debugging UI Pass (Optional Pre-Merge Visual Gate):** Enable `chrome://inspect/#remote-debugging` in Chrome to capture live browser screenshots of CI01–15 / CM01–09 (all underlying UI/widget/HTTP contracts already passed).
2. **Pre-existing Upstream Canonical Defect:** Pre-existing `tests/test_discovery_phase3_*` / `phase4_phase5_e2e.py` `challenge_templates.intensity` mismatch in untouched RC4.3 codebase (`test_commerce_*` / `club` / `ucge` / `support` unaffected).
3. **Staging Merge, Migration `_13` & Secret Provisioning Approval:** Sign-off to merge isolated RC branches into canonical staging branches, apply `20261219_13_unified_oms_h2a3_closures.sql`, and configure AWS S3/KMS + Secrets Manager sandbox credentials.
4. **Live Provider UAT Sign-Off:** Unicommerce Model A & Shiprocket sandbox API validation after staging smoke verification.
