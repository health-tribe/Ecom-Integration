# KNOWN GAPS, PRODUCTION READINESS & OWNERSHIP REGISTER

**Date:** 2026-12-17  
**Summary Verdict:** Mac-side Flutter Host (`17/17` connected entrypoints + order picker + run context separation), Actual Web Admin Host (`learn-hub` `/support-admin/*` mounted & auth-hardened), and Local Automated E2E (Scenarios A–F + `E2E-01..28`) are **complete and verified locally**. Production deployment remains explicitly **gated** on Windows Canonical Backend cutover and Founder Physical iPhone UAT.

---

## 1. Ownership Boundaries & Open Items

| Gap / Dependency | Status Classification | Owning Workstream | Next Action Required |
|---|---|---|---|
| **Customer Support Router Mount & PostgreSQL Cutover (`customer_support/`, `canonical_integration_kit/`)** | `PENDING_CANONICAL_BACKEND` | **Windows Backend Agent** | Apply `0001_create_support_schema_up.sql` (`52` tables), wire `CanonicalBackendBindings` in `htt-flutter/main.py` with Cognito, S3 KMS, Notifications, and `require_sla=True`. |
| **Wallet Default `100` -> `1,000` Silver per Gold (`htt-flutter/services/wallet_service.py:19`)** | `PENDING_CANONICAL_BACKEND` | **Windows Backend Agent** | Apply `canonical_integration_kit/patches/wallet_service_default_1000_silver_per_gold.patch` on canonical backend (preserve historical denominations). |
| **Order & Catalog Partner Attribution Fields (`partner_id`, `partner_ids`, `is_multi_partner`)** | `PENDING_CANONICAL_BACKEND` | **Windows Backend Agent** | Expose `partner_id`, `partner_ids`, `is_multi_partner` alongside existing `seller_id` in `commerce_orders.py` / `commerce_admin_catalog.py`. (Flutter already parses `partner_id ?? seller_id` safely.) |
| **Ownership Validation for `PAYMENT` (incl. failed/pending checkout), `WALLET`, `CHALLENGE`, `RETURN`** | `PENDING_CANONICAL_BACKEND` | **Windows Backend Agent** | Implement `verify_entity_ownership` and bridges (`PaymentFinancialBridge`, `RewardsWalletBridge`) in canonical backend so customer-initiated tickets never 404/403 validly or leak cross-customer entities. |
| **Shopify Connector Mount (`htt-flutter/routers/commerce_shopify.py`)** | `PENDING_CANONICAL_BACKEND` | **Windows Backend Agent** | Mount existing feature-gated `commerce_shopify.py` router in `main.py`; keep API version `2026-10` and HMAC verification intact. |
| **Feature Flags Endpoint (`GET /api/config/features`)** | `PENDING_CANONICAL_BACKEND` | **Windows Backend Agent** | Implement or align `/api/config/features` for `FeatureFlagsNotifier` (`discover_products_enabled`, trending, series). |
| **Account Deletion Erasure Hold & Suppression Summary** | `PENDING_CANONICAL_BACKEND` | **Windows Backend Agent** | Call `GET /api/v1/support/admin/customers/{id}/erasure-hold` from `account.py` deletion flow; expose `/api/v1/support/customer/suppression-summary`. |
| **Admin `/api/auth/session` Support Role & Partner Claims** | `PENDING_CANONICAL_BACKEND` | **Windows Backend Agent** | Ensure Cognito/session `roles[]` returns support roles (`operations_admin`, `finance_admin`, `partner_admin`, etc.) and `partner_ids[]`. |
| **Actual Staging Runtime Verification (Flutter + `learn-hub` against Staging AWS API)** | `PENDING_CANONICAL_RUNTIME_VERIFICATION` | **Joint QA / Windows + Mac** | Validate live Cognito refresh, S3 presigned PUT/GET, Razorpay refund execution, and Push notifications after Windows cutover. |
| **Physical iPhone Interactive UAT (`UAT-DEVICE-01`) & Hardware Camera/Mic/OCR/Voice (`UAT-DEVICE-02`)** | `PENDING_FOUNDER_UAT` | **Founder (iPhone 15)** | Run `IPHONE_UAT_RUNBOOK.md` on `Admin’s iPhone` (`00008120-000A4D2036C3A01E`) against Mac LAN `http://172.20.10.2:8765`. |
| **Parallel Run Optimization Agent Integration** | `IMPLEMENTED_AND_VERIFIED` *(contract ready; non-interfering)* | **Parallel Run Agent** | Apply `patches/RUN_AGENT_SUPPORT_CONTRACT.md` inside `feature/stage1a-run-optimization` (`~/health-tribe-run-optimization`) when merging Stage 1A Run Optimization. |
| **Legacy Non-Support Calls in `learn-hub` (`metadata/goals`, `series/admin/all`, `programs/mark-complete`)** | `LEGACY_OR_DISCONNECTED` | **Learn-Hub Core Maintainers** | Confirm outside Customer Support scope whether to update or retire those 4 legacy callers. |
| **Pre-Existing Unrelated Flutter Test Issues** | `VERIFIED_ALREADY_EXISTING` *(preserved untouched)* | **Core Challenge/Discovery Maintainers** | `test/challenges_integration_regression_test.dart` & `test/discover_challenges_cache_test.dart` (`Pending timers` in `DiscoverPage renders Shimmer skeleton cards during cold load`). |
