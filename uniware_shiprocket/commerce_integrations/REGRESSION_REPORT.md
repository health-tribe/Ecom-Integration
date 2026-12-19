# Offline Verification Report

## 1. H1 Closure, Residual QA27-B/C & Full PG17 Baseline (19 December 2026)

Source: `uniware_shiprocket/commerce_integrations/` + `uniware_shiprocket/migrations/20261219_08_unified_oms_logistics*.sql` + unchanged `shopify/` and `customer_support/` allowlists on `health-tribe/Ecom-Integration` (`main @ 14424733`).
No remote pushes, live API traffic, real customer data, external mutations, or existing Health Tribe database changes.

| Verification | Environment | Result |
|---|---|---|
| H1 Residual Isolation, `HG-02..07`, CAS & `IX` Register (`test_h1_qa27_and_pg17_contracts.py`) | Python 3.12.16 (`MockTransport` + strict `Scope` validation + FastAPI `TestClient`) | **Red reproduced -> 11/11 passed, 0 failed, 0 skipped** (`test_evidence/h1_corrective_red_repro.log` -> `test_evidence/h1_corrective_qa27_green.log`) |
| Combined `uniware_shiprocket` suite (`commerce_integrations/tests`) | Python 3.12.16 (`health-tribe-stage3-backend/.venv/bin/python`, FastAPI 0.168.1, Pydantic 2.14.4, HTTPX 0.29.0) | **132 passed, 0 failed, 0 skipped** (`test_evidence/uniware_shiprocket_tests.log`) |
| Full Canonical PG 17.11 Verification (`20261219_08_unified_oms_logistics.sql`) | Isolated local PG 17.11 cluster (`127.0.0.1:55432`) with `full_schema_migration.sql` + 14 pre-manifest DDL scripts (`challenges_buddy_migration.sql` DDL-only) + 67 `manifest.json` + 30 post-manifest through `20261219_07_rc4_1` & `recover_20261219_02` | **PASS**: 18 new tables + 3 altered tables + 4 provider enums verified; UP -> Clean DOWN -> RE-UP preserves 23 baseline tables 100%; 37 negative SQL checks + 8 concurrency/expiry/late-payment/CAS races PASS; Guarded DOWN blocks live data (`test_evidence/h1_pg17_verification.log`) |
| Clean-worktree additive patch check (`14424733`) | `git apply` on detached clean checkout + `shasum -a 256` comparison + `132` suite run | **PASS** (`test_evidence/h1_patch_verification.log`) |
| Existing Shopify explicit allowlist (unchanged) | `shopify/.venv/bin/python` (Python 3.9.6, FastAPI 0.128.8) | **364 passed, 0 failed, 0 skipped** (`test_evidence/shopify_regression.log`) |
| Existing Customer Support explicit allowlist (unchanged) | `shopify/.venv/bin/python` (Python 3.9.6) | **200 passed, 0 failed, 0 skipped** (`test_evidence/customer_support_regression.log`) |

## 2. Historical Phase 6C Closure Baseline (19 December 2026 — Retained)

## 2. Historical Phase 6B Closure Baseline (19 December 2026 — Retained)

| Verification | Environment | Result |
|---|---|---|
| Phase 6B Pinned Transport, DNS Deadline, IPv4-Mapped IPv6 & Gate Suite (`test_phase6b_document_loader.py`) | Python 3.12.16 (`FakeAsyncNetworkBackend` driving real `_PinnedPoolTransport` + `MockTransport` + SQLite) | **3/3 findings reproduced Red -> 9/9 passed, 0 failed, 0 skipped** (`test_evidence/phase6b_red_repro.log` -> `test_evidence/phase6b_tests.log`) |
| Combined `uniware_shiprocket` suite (`commerce_integrations/tests`) | Python 3.12.16 (`health-tribe-stage3-backend/.venv/bin/python`, FastAPI 0.168.1, Pydantic 2.14.4, HTTPX 0.29.0) | **116 passed, 0 failed, 0 skipped** (`test_evidence/uniware_shiprocket_tests.log`) |
| Existing Shopify explicit allowlist (unchanged) | `shopify/.venv/bin/python` (Python 3.9.6, FastAPI 0.128.8) | **364 passed, 0 failed, 0 skipped** (`test_evidence/shopify_regression.log`) |
| Existing Customer Support explicit allowlist (unchanged) | `shopify/.venv/bin/python` (Python 3.9.6) | **200 passed, 0 failed, 0 skipped** (`test_evidence/customer_support_regression.log`) |
| Disposable PostgreSQL 17.11 Migration (`RV-03/04/21/22` — Phase 6A SQL unchanged in 6B) | Local ephemeral PG 17.11 cluster in `/tmp` with canonical `20261203..20261217` + legacy Shopify rows | **PASS** (`test_evidence/pg17_migration_verification.log`) |

## 2. Historical Phase 6A Closure Baseline (19 December 2026 — Retained)

| Verification | Environment | Result |
|---|---|---|
| Original Uniware/Shiprocket/Unified Commerce suite | Python 3.12.16 (`health-tribe-stage3-backend/.venv/bin/python`, FastAPI 0.168.1, Pydantic 2.14.4, HTTPX 0.29.0) | **85 passed, 0 failed** (`test_evidence/phase6a_baseline_85.log`) |
| Independent negative acceptance suite (`test_phase6_review_blockers.py`) | Python 3.12.16 (Red before -> Green after) | **11 failed (Red)** -> **11 passed (Green)** (`test_evidence/phase6a_red_repro.log` -> `test_evidence/phase6a_green_blockers.log`) |
| Phase 6A hardening regressions (`test_phase6a_hardening.py`) | Python 3.12.16 (Mocked transport/backend + SQLite) | **11 passed, 0 failed** |
| Combined `uniware_shiprocket` suite (`commerce_integrations/tests`) | Python 3.12.16 | **107 passed, 0 failed** (`test_evidence/uniware_shiprocket_tests.log`) |
| Existing Shopify explicit allowlist (unchanged) | `shopify/.venv/bin/python` (Python 3.9.6, FastAPI 0.128.8) | **364 passed, 0 failed** (`test_evidence/shopify_regression.log`) |
| Existing Customer Support explicit allowlist (unchanged) | `shopify/.venv/bin/python` (Python 3.9.6) | **200 passed, 0 failed** (`test_evidence/customer_support_regression.log`) |
| Disposable PostgreSQL 17.11 Migration (`UP -> DOWN -> RE-UP` + concurrency) | Local ephemeral PG 17.11 cluster in `/tmp` with canonical `20261203..20261217` + legacy Shopify rows | **PASS** (`test_evidence/pg17_migration_verification.log`) |

## 2. Historical M1 Baseline Evidence (18 December 2026 — Retained)

Base commit `6f13b8c5d9007723c1b98c7f2f3e80779aeb3645`:

| Verification | Result |
|---|---|
| New Uniware/Shiprocket suite, Python 3.12.16 / FastAPI 0.141.1 / Starlette 1.6.0 | 51 passed |
| New suite, Python 3.12.16 / FastAPI 0.115.12 / Starlette 0.46.2 | 51 passed |
| Existing Shopify explicit allowlist, unchanged files, compatible environment | 364 passed |
| Unique test cases across the two M1 suites | 415 passed |

The original M1 runtime note on Starlette/FastAPI version sensitivity remains preserved below for dependency lock review before host integration.

The first baseline attempt in the newer runtime was 359 passed / 5 failed.
One failure was a missing reference-checkout test dependency
(final_live_read.py), subsequently fetched at the same pinned commit.
Four failures concerned trace capture and query pagination under the newer
FastAPI/Starlette runtime. The complete baseline was rerun with the pinned
source and the compatible framework pair above; all 364 passed, without
changing Shopify. Do not assume regression success for the newer framework
or blindly downgrade the canonical application. Review the host dependency
lock and rerun tests in the host runtime before release.

The new tests include seller isolation, count/list and order pull,
credential and stale-generation checks, exact SKU and warehouse scope,
durable event replay, callback authentication, mutation authorization,
concurrency and uncertainty fencing, and a mock end-to-end Uniware order >
Shiprocket order > AWB > private PDF label > Uniware retrieval.
Provider traffic is simulated. The 415 cases do not establish vendor
certification, canonical-host compatibility, or readiness for live orders.

See requirements-verification.txt for the tested isolated environment.
