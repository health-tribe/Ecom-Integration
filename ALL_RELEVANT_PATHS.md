# ALL RELEVANT REPOSITORY PATHS & WORKTREES

**Updated:** 2026-12-17

## 1. Git Workspaces Involved

| Workspace Path | Repository / Role | Branch | Notes |
|---|---|---|---|
| `/Users/nirmalapanchole/health-tribe-integrations` | Mac Consolidation & Integrated Flutter/Support/QA Workspace | `integrate/healthtribe-unified-e2e` (`main`) | Holds integrated Flutter host (`Health-Tribe-App-integration/`), `customer_support/`, `web_admin_customer_support/`, `healthtribe_care_intelligence/`, `healthtribe_engagement/`, `shopify/`, `canonical_integration_kit/`, `qa_tools/`, `patches/`, `backups/`. |
| `/Users/nirmalapanchole/health-tribe-admin-host` | Actual Health Tribe Web Admin Portal (`https://github.com/health-tribe/learn-hub.git`) | `integrate/customer-support-admin-host` (branched from `local_testing`) | Hosts mounted `/support-admin/*` (`SupportAdmin.tsx`, `support-admin-adapter.ts`, `SupportAdminRoute`, `packages/customer-support-web-admin`). Local branch only (never pushed). |
| `/Users/nirmalapanchole/health-tribe-middleware-reference` | Canonical Middleware Contract Reference (`https://github.com/health-tribe/htt-flutter.git`) | `local-testing` | **READ-ONLY** reference for AST/route/schema reconciliation (`MIDDLEWARE_API_REGISTRY.json`, `MIDDLEWARE_API_RECONCILIATION.csv`). |
| `/Users/nirmalapanchole/health-tribe-discover-product-wt` | Discover Product Journey Source Worktree | `feat/discover-product-journey` | Untouched sibling worktree (`27e2a80`). |
| `/Users/nirmalapanchole/health-tribe-run-optimization` | Parallel Run Optimization Agent Worktree | `feature/stage1a-run-optimization` | Untouched parallel agent worktree (`7276cfd`); coordinated via `patches/RUN_AGENT_SUPPORT_CONTRACT.md`. |

## 2. Key Modified / Added Files

### Actual Web Admin Host (`~/health-tribe-admin-host`)
- `package.json`, `package-lock.json`
- `packages/customer-support-web-admin/` (synced hardened plugin source, excluding `DevPreviewHarness`)
- `src/lib/auth-session.ts`
- `src/lib/api-client.ts`
- `src/services/auth.ts`
- `src/contexts/AuthContext.tsx`
- `src/lib/support-admin-adapter.ts`
- `src/components/ProtectedRoute.tsx`
- `src/pages/SupportAdmin.tsx`
- `src/App.tsx`
- `src/components/TopNav.tsx`
- `src/pages/Admin.tsx`
- `src/test/support-admin-host.test.tsx`

### Mac Integration Repo (`~/health-tribe-integrations`)
- Flutter host models, uploader, repository, navigator & 17 entry surfaces under `Health-Tribe-App-integration/lib/`
- `Health-Tribe-App-integration/test/customer_support_host_integration_test.dart`
- `web_admin_customer_support/src/{contracts/hostAdapter.ts,api/supportAdminClient.ts,screens/DownloadsConsoleScreen.tsx,plugin/CustomerSupportAdminPlugin.tsx}` & `tests/supportAdminPlugin.test.tsx`
- `Health-Tribe-App-device-qa/qa_server/commerce_qa.py`
- `qa_tools/run_actual_host_e2e.py`, `qa_tools/run_actual_host_browser_e2e.mjs`
- `Handover/HealthTribe_Actual_Host_E2E_Evidence/` & `Handover/HealthTribe_Unified_E2E_Hardened_Final/`
- Root deliverables, `patches/`, and updated `memory.md` / `PROJECT_MEMORY.md` / `SUPPORT_MEMORY.md`
