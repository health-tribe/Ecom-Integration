# START HERE — HEALTH TRIBE MAC HOST & CANONICAL ADMIN CONSOLIDATION

**Archive Package:** `HealthTribe_Mac_Host_Admin_Final_Checkpoint.zip`  
**Date:** 2026-12-17  

Welcome. This handover consolidates the **completed Mac Flutter Customer Care Host Integration (`17/17` entry surfaces)**, the **actual Health Tribe Web Admin Host integration (`learn-hub` `/support-admin/*`)**, **read-only canonical Middleware (`htt-flutter` `local-testing`) API reconciliation**, **complete local Scenarios A–F E2E proof across both real hosts**, and **physical iPhone UAT preparation**.

## Suggested Reading Order

1. `00_START_HERE/MASTER_HANDOVER.md` — Executive summary, exact git commits, scope, and verified boundaries.
2. `10_MANIFEST_AND_CHECKSUMS/IMPLEMENTATION_STATUS.md` — Full 7-category acceptance classification (`IMPLEMENTED_AND_VERIFIED` down to `BLOCKED_WITH_REASON`).
3. `03_ACTUAL_WEB_ADMIN_HOST/WEB_ADMIN_HOST_INTEGRATION_REPORT.md` & `ADMIN_HOST_AUTHENTICATION_REPORT.md` — How `CustomerSupportAdminPlugin` is mounted in `learn-hub` under `/support-admin/*` with Cognito/backend single-flight refresh and RBAC.
4. `04_MIDDLEWARE_API_RECONCILIATION/BACKEND_CONTRACT_MISMATCHES.md` & `CANONICAL_BACKEND_DEPENDENCIES.md` — Concrete canonical gaps (`htt-flutter` `07817b3f`) owned by the Windows backend agent.
5. `05_TEST_RESULTS_AND_EVIDENCE/MAC_FINAL_REGRESSION_REPORT.md` & `E2E_SCENARIO_TRACEABILITY.csv` — Exact post-edit test counts and E2E evidence.
6. `06_IPHONE_UAT/IPHONE_UAT_RUNBOOK.md` — Ready-to-run commands for Founder UAT on connected `Admin’s iPhone` (`00008120-000A4D2036C3A01E`, LAN `172.20.10.2:8765`).

> **Note on Prior Handover Packs:** Earlier handover packs inside `Handover/` (such as `HealthTribe_All_In_One_Complete_Handover/` and `HealthTribe_Mac_Host_Admin_Deliverables_20261217.zip` written before `learn-hub` & `htt-flutter` became available) are **superseded** by this final checkpoint package.
