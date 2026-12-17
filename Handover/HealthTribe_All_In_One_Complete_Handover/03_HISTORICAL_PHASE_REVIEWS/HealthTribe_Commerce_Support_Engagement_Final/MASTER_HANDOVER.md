# Health Tribe — Master Engineering Handover (`Commerce · Support · Engagement`)

Welcome to the final consolidated handover bundle for Health Tribe's Customer Support, Shopify Commerce Connector, Flutter Customer Care, Engagement Coordinator, Modular Web Admin Feature UI, and Canonical Backend Integration Kit.

## 1. Included Package Modules (`packages/`)
Each package below is self-contained, secret-free, excluded of virtualenvs/caches/`node_modules`, and independently checksummed in `HANDOVER_MANIFEST.json`:

| # | Package Archive | Scope & Purpose |
|---|---|---|
| 01 | `01_Shopify_Connector_Source.zip` | Untouched Shopify `2026-10` connector (`51` endpoints, `364/364` regression, `281/281` SHA-256 preserved) |
| 02 | `02_Customer_Support_Backend_Source.zip` | Standalone Python 3.9 Customer Support module (`184` HTTP ops across `157` Support paths, `52` tables, `177/177` tests w/ complete export `_auth_manifest`, visibility revocation & `BOUNDED_SYNCHRONOUS` streaming) |
| 03 | `03_Flutter_Customer_Care_Source_and_Host_Patches.zip` | Integrated `lib/features/customer_support/`, UCGE `1000:1` currency fallback update (`official_challenge_models.dart`), Care/E2E/Phase7/UCGE tests, `FLUTTER_HOST_INTEGRATION_GUIDE.md` |
| 04 | `04_Engagement_Package_and_Host_Integration.zip` | Standalone `healthtribe_engagement/` (`80/80`) + host `EngagementCoordinator` & `HostSupportSuppressionAdapter` |
| 05 | `05_Customer_Support_Web_Admin_Plugin.zip` | Modular React 18 / TypeScript Web Admin feature (`CustomerSupportAdminPlugin` w/ Intelligence Dashboard, 5 Bucket Tabs, 19-dim Filters, 15 Structured Reports, 14 Data Exports, Vitest `6/6`, `10` Chrome screenshots) |
| 06 | `06_Canonical_Backend_Integration_Kit.zip` | PostgreSQL 17 UP/DOWN SQL (`52` tables, `76` indexes, `29` triggers validated live on local PG 17), `wallet_service` & Flutter UCGE `1000:1` patches, canonical mount adapters |
| 07 | `07_Technical_Resources_and_Architecture.zip` | Mermaid ERDs & sequence diagrams, OpenAPI JSON, PostgreSQL UP/DOWN DDL, `RBAC_MATRIX.csv`, Chrome UI screenshots |
| 08 | `08_QA_Fixtures_Tests_and_Runbooks.zip` | Portable `qa_tools/` (`local_support_ref_server.py`, `run_integrated_e2e.py`, shell scripts), disposable QA SQLite fixture, quickstart |

## 2. Documentation Index
- **Executive & Verification:** [FINAL_ACCEPTANCE_REPORT.md](./FINAL_ACCEPTANCE_REPORT.md), [RELEASE_READINESS_CHECKLIST.md](./RELEASE_READINESS_CHECKLIST.md), [DEPENDENCY_CLOSURE_MATRIX.csv](./DEPENDENCY_CLOSURE_MATRIX.csv), [KNOWN_DEFECTS_AND_OWNERSHIP.md](./KNOWN_DEFECTS_AND_OWNERSHIP.md)
- **Integration Runbooks:** [CANONICAL_INTEGRATION_GUIDE.md](./CANONICAL_INTEGRATION_GUIDE.md), [ADMIN_HOST_INTEGRATION_GUIDE.md](./ADMIN_HOST_INTEGRATION_GUIDE.md), [FLUTTER_HOST_INTEGRATION_GUIDE.md](./FLUTTER_HOST_INTEGRATION_GUIDE.md), [ROLLBACK_GUIDE.md](./ROLLBACK_GUIDE.md)
- **Developer Onboarding:** [DEVELOPER_QUICK_START.md](./DEVELOPER_QUICK_START.md), [CODING_AGENT_START_PROMPT.md](./CODING_AGENT_START_PROMPT.md), [ALL_RELEVANT_PATHS.md](./ALL_RELEVANT_PATHS.md), [resources/ARCHITECTURE_AND_ERDS.md](./resources/ARCHITECTURE_AND_ERDS.md)

## 3. Recommended Tech-Team Cutover Sequence
1. Apply `canonical_integration_kit/patches/wallet_service_default_1000_silver_per_gold.patch` in canonical backend & run `wallet_currency_contract_test.py`.
2. Review & apply `canonical_integration_kit/migrations/0001_create_support_schema_up.sql` in PostgreSQL `support` schema.
3. Implement `CanonicalBackendBindings` in canonical FastAPI using `canonical_support_router_mount_and_adapters.py` (Cognito auth, `verify_contact_ref`, S3+KMS, OneSignal/MSG91, DPDP `erasure-hold`, Shopify mirror bridge).
4. Mount `<CustomerSupportAdminPlugin adapter={hostAdapter} />` inside existing Web Admin portal (`/support-admin/*`) per `ADMIN_HOST_INTEGRATION_GUIDE.md`.
5. Wire remaining opt-in contextual buttons in Flutter (`FLUTTER_HOST_INTEGRATION_GUIDE.md`), point Flutter prod flavor to canonical HTTPS URL, and validate physical mobile builds before enabling Engagement kill switch (`EngagementCoordinator.isMasterEnabled`).
