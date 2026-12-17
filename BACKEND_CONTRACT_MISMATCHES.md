# BACKEND CONTRACT MISMATCHES & GAPS REGISTER

**Middleware Reference Audited (Read-Only):** `https://github.com/health-tribe/htt-flutter.git` (`local-testing`, HEAD `07817b3f14ae55ba731e7a1c8f42a157667495cd`, Dec 17 12:51 IST)  
**Comparison Targets:** `UPDATED_API_CONTRACT_REGISTRY.json` (`260` local QA routes), `~/health-tribe-admin-host` (`learn-hub`), `Health-Tribe-App-integration/`  
**Important Ownership Note:** Canonical backend work is actively maintained by the Windows backend agent; missing routes on `local-testing` may be in-flight on unpushed Windows branches and must not be overwritten from Mac.

---

## 1. Critical Integration & Schema Mismatches Observed in `htt-flutter/local-testing`

| ID | Area | Status Classification | Observed Mismatch / Gap in `local-testing` (`07817b3f`) | Impact & Mitigation Applied on Mac |
|---|---|---|---|---|
| **MW-01** | Customer Support Router (`/api/v1/support/*`) | `IMPLEMENTED_IN_LOCAL_QA_ONLY` | `0` `/api/v1/support/*` routes mounted in `htt-flutter/main.py` (`local-testing`). | All `189` routes live in `customer_support/` + PostgreSQL kit in `canonical_integration_kit/`. Windows backend agent owns mounting with live Cognito, PostgreSQL, S3 KMS, Notifications & Shopify adapters. |
| **MW-02** | Wallet Currency Default (`services/wallet_service.py:19`) | `CONTRACT_MISMATCH` | Line 19 still defines `DEFAULT_SILVER_PER_GOLD = 100` (used in omitted fallback lines 102, 109) despite `SILVER_PER_GOLD = 1000`. | Patch already packaged at `canonical_integration_kit/patches/wallet_service_default_1000_silver_per_gold.patch`; Flutter side (`flutter_ucge_default_1000_silver_per_gold.patch`) already applied. |
| **MW-03** | Order & Catalog Partner Fields (`services/commerce_orders.py`, `schemas/commerce.py`) | `CONTRACT_MISMATCH` | Canonical order/product payloads emit `seller_id`, not `partner_id`, `partner_ids`, or `is_multi_partner`. | Updated Flutter `commerce_models.dart` to accept `partner_id ?? seller_id` safely without fabrication; canonical orders API should also emit `partner_id`, `partner_ids[]`, and `is_multi_partner` explicitly. |
| **MW-04** | Shopify Connector Router (`routers/commerce_shopify.py`) | `CONTRACT_MISMATCH` | `routers/commerce_shopify.py` exists in `htt-flutter` (`07817b3f`) defining `POST /webhooks/shopify` + Admin router, but is **not mounted in `main.py`**. | Windows backend agent to mount under feature gates preserving Shopify Admin API `2026-10` & HMAC verification. |
| **MW-05** | Discovery & Product Feature Flags (`GET /api/config/features`) | `MISSING_CANONICAL_IMPLEMENTATION` | Flutter `FeatureFlagsNotifier` (`feature_flags.dart:242`) requests `GET /api/config/features`; route is absent (`404`) in `htt-flutter/local-testing`. | Flutter safely falls back to compile-time defaults (`discoverProductsEnabled = false` in prod). Canonical middleware needs `GET /api/config/features` (or aligned discovery flags endpoint). |
| **MW-06** | Entity Ownership Bridges (`PAYMENT`, `WALLET`, `CHALLENGE`, `RETURN`) | `IMPLEMENTED_IN_LOCAL_QA_ONLY` | Local QA registers ownership for `ORDER`, `WALLET`, pending/failed `PAYMENT`, and QA `CHALLENGE` IDs (`commerce_qa.py`). Canonical `CustomerIdentityProvider.verify_entity_ownership` must index these atomically before support ticket links are enabled in prod. | Fail-closed `403`/`404` behavior verified; contract documented in `CANONICAL_BACKEND_DEPENDENCIES.md`. |
| **MW-07** | Account Deletion Hold (`routers/account.py`) | `IMPLEMENTED_IN_LOCAL_QA_ONLY` | `POST /api/v1/account/request-delete` exists in canonical source (`routers/account.py`), but `erasure-hold` (`GET /api/v1/support/admin/customers/{id}/erasure-hold`) is not invoked yet. | Canonical deletion lifecycle must consult `/erasure-hold` (`RETAIN_IF_HOLD`). |
| **MW-08** | Engagement Suppression (`GET /api/v1/support/customer/suppression-summary`) | `IMPLEMENTED_IN_LOCAL_QA_ONLY` | Endpoint absent in `htt-flutter/local-testing`; consumed by Flutter `EngagementCoordinator`. | Windows backend agent to expose alongside `customer_support` mount. |
| **MW-09** | Admin `/api/auth/session` Support Claims (`routers/auth.py:889`) | `CONTRACT_MISMATCH` | Canonical `/api/auth/session` returns `roles: [...]` from `user_roles`; verify it includes support roles (`operations_admin`, `finance_admin`, `customer_care`, `support_supervisor`, `partner_admin`, etc.) and `partner_ids[]` when applicable. | `learn-hub` `mapHostUserToSupportActor` fails closed when roles/partnerIds are missing. |
| **MW-10** | OpenAPI Snapshot Staleness (`htt-flutter/openapi.json`) | `CONTRACT_MISMATCH` | `openapi.json` contains `266` paths while `main.py` mounts `64` routers totaling **`938` extracted routes**. | Reconciled directly from AST/source in `MIDDLEWARE_API_REGISTRY.json` & `MIDDLEWARE_API_RECONCILIATION.csv`. |

---

## 2. Legacy / Disconnected Calls Observed in `learn-hub` (`~/health-tribe-admin-host`)

| Client Location (`learn-hub`) | Endpoint Called | Status in `htt-flutter` (`07817b3f`) | Recommendation |
|---|---|---|---|
| `src/services/metadata.ts` | `GET /api/metadata/goals` | `LEGACY_OR_DISCONNECTED` (0 hits) | Confirm whether goals/levels moved to `/api/onboarding/*` or `/api/platform/*`; outside Customer Support scope. |
| `src/services/metadata.ts` | `GET /api/metadata/levels` | `LEGACY_OR_DISCONNECTED` (0 hits) | Same as above. |
| `src/lib/mascot-presets.tsx` | `GET /api/v1/series/admin/all` | `LEGACY_OR_DISCONNECTED` (0 hits) | Verify Discovery/Programs admin endpoint naming. |
| `src/components/expert/ProgramSessionManager.tsx` | `POST /api/programs/mark-complete/{participantId}` | `LEGACY_OR_DISCONNECTED` (0 hits) | Verify Expert program completion endpoint in `routers/programs.py`. |
