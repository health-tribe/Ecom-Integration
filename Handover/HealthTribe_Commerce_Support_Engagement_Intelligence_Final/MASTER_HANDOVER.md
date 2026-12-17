# Health Tribe — Master Engineering Handover (`Commerce · Support · Engagement · Intelligence`)

Welcome to the final consolidated, reconciled, and frozen handover bundle covering Health Tribe's **Shopify Connector (`shopify/`)**, **Customer Support Backend (`customer_support/`)**, **Flutter Customer Care + Top-5 CTA Reconciliation (`Health-Tribe-App-integration/`)**, **Engagement Package (`healthtribe_engagement/`)**, **Modular Web Admin UI Feature (`web_admin_customer_support/`)**, **Canonical Backend Integration Kit (`canonical_integration_kit/`)**, and **Care Intelligence + Shared ML Package (`healthtribe_care_intelligence/`)**.

## 1. Included Package Modules (`packages/`)
Every archive excludes `.dart_tool/`, `build/`, `Pods/`, `node_modules/`, `.venv/`, `__pycache__/`, runtime databases, and secrets, and is checksummed in `HANDOVER_MANIFEST.json`:

| # | Package Archive | Verified Scope |
|---|---|---|
| 01 | `01_Shopify_Connector_Source.zip` | Untouched Shopify `2026-10` connector (`51` endpoints, `364/364` regression, `281/281` SHA-256 preserved) |
| 02 | `02_Customer_Support_Backend_Source.zip` | Standalone Python 3.9 Customer Support module (`189` HTTP ops across `162` Support paths, `52` tables, `80` indexes, `29` triggers, `199/199` tests across `35` modules, `0` Pyrefly errors; includes ML-05..07 safety/privacy, durable automatic P0 escalation & recovery, `PRODUCT_DISCOVERY` `marketplace.search`, IST `09:00–18:00` 3-slot callbacks, centralized `/admin/callbacks/queue`, bulk assign OCC, audited manual `tel:` reveal, `13` outcomes & `link-ticket`) |
| 03 | `03_Flutter_Customer_Care_Source_and_Host_Patches.zip` | Integrated `lib/features/customer_support/` & `lib/features/commerce/` discovery (`CommerceShopScreen` + `"Find a product"`), Top-5 CTA guards & `PRODUCT_DISCOVERY` `marketplace.search`, backend-driven 3-slot callback flows, customer callback tracking privacy redaction (`internalNotes`/`CONTACT_REVEALED` hidden), UCGE `1000:1` currency fallback update, Care/ML/E2E/Phase7/UCGE/OfflineSync tests, `portable_host_integration.patch` |
| 04 | `04_Engagement_Package_and_Host_Integration.zip` | Standalone `healthtribe_engagement/` (`80/80`) + host `EngagementCoordinator` (`isMasterEnabled = false`) & `HostSupportSuppressionAdapter` |
| 05 | `05_Customer_Support_Web_Admin_Plugin.zip` | Modular React 18 / TypeScript Web Admin feature (`CustomerSupportAdminPlugin` w/ Intelligence Dashboard + Callback KPIs, 5 Bucket Tabs, 19-dim Filters, 15 Structured Reports incl. rich `callbacks`, 14 Data Exports, Centralized Callback Operations Queue + 13-outcome attempt modal + audited `tel:` reveal + link/enquiry/P0 escalate + IST 3-Window Capacity config; Vitest `8/8`, Vite build `0`) |
| 06 | `06_Canonical_Backend_Integration_Kit.zip` | PostgreSQL 17 UP/DOWN SQL (`52` tables, `80` indexes, `29` triggers validated live on local PG 17), `wallet_service` & Flutter UCGE `1000:1` patches, `189`-op canonical mount adapter (incl. `admin_ops_service`) |
| 07 | `07_Technical_Resources_and_Architecture.zip` | Mermaid ERDs & P0/Callback sequence diagrams, OpenAPI JSON (`162` paths / `189` ops), PG 17 SQL, `RBAC_MATRIX.csv`, `portable_host_integration.patch`, Chrome UI screenshots (`13` PNGs + report, `0` errors) |
| 08 | `08_QA_Fixtures_Tests_and_Runbooks.zip` | Portable `qa_tools/` (`local_support_ref_server.py`, `run_integrated_e2e.py`, shell scripts), golden `qa_support_reference_v1.db` |
| 09 | `09_Care_Intelligence_and_Shared_ML_Source.zip` | Standalone `healthtribe_care_intelligence/` (`62/62` tests, `0` analyzer issues, `PRODUCT_DISCOVERY` EN/HI/Hinglish classifier rules, `CareIntelligenceFeatureFlags.masterEnabled = false` at launch) + `SharedMlService` runtime, benchmarks & multilingual challenge fixtures |

## 2. Launch Safety & Production Controls (Verified Disabled / Guarded)
- `CareIntelligenceFeatureFlags.masterEnabled == false` at launch until physical device native release gates pass.
- `EngagementCoordinator.isMasterEnabled == false` at launch until product sign-off.
- `LIVE_AGENT_CHAT.enabled == false` (`Launch Policy Locked`) routing cleanly to `CALLBACK_REQUEST` (`Asia/Kolkata`, Mon–Fri `09:00–18:00`, Sat/Sun off, 3 windows + advisory `Any available window`, P0 safety unblocked 24x7).
- `customer_support/` reference adapters & `DevPreviewHarness` remain strictly isolated from staging/production (`require_sla=True`, `allow_isolated_reference_mode=False`).

## 3. Recommended Tech-Team Cutover Sequence
1. Apply `canonical_integration_kit/patches/wallet_service_default_1000_silver_per_gold.patch` in canonical backend & verify via `wallet_currency_contract_test.py`.
2. Review & apply `canonical_integration_kit/migrations/0001_create_support_schema_up.sql` in PostgreSQL `support` schema.
3. Implement `CanonicalBackendBindings` using `canonical_support_router_mount_and_adapters.py` (Cognito auth, `verify_contact_ref`, S3+KMS, OneSignal/MSG91, DPDP `erasure-hold`, Shopify mirror bridge).
4. Mount `<CustomerSupportAdminPlugin adapter={hostAdapter} />` inside existing Web Admin portal per `ADMIN_HOST_INTEGRATION_GUIDE.md`.
5. Follow `FLUTTER_HOST_INTEGRATION_GUIDE.md`, `SHARED_ML_ARCHITECTURE.md`, and `NATIVE_DEVICE_TEST_RUNBOOK.md` to complete physical Android/iOS native ML Kit verification and wire remaining opt-in contextual buttons before enabling launch switches.
