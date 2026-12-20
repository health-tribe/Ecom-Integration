# HEALTH TRIBE — DEVELOPMENT & RELEASE STANDARD OPERATING PROCEDURE

**Last Verified:** 2026-12-20  
**Target Audience:** Human engineers and AI coding agents working from the integration repository root (`$WORKSPACE_ROOT`).

---

## 1. Mandatory Pre-Task Checklist (Every Session)

1. Read [`memory.md`](./memory.md), [`DESIGN_AND_METHODOLOGY_HANDOVER.md`](./DESIGN_AND_METHODOLOGY_HANDOVER.md) (including Master FigJam `coxhDtMBHHY7pvY0rfvIg9?node-id=40-4098` & Figma `G4mbhkDGnL0x50vlNR5MmI`), and component `memory.md` / `AGENTS.md` files (`canonical_repositories/backend/memory.md`, `canonical_repositories/admin/AGENTS.md`, `canonical_repositories/admin/memory.md`, `canonical_repositories/app/memory.md`).
2. Verify active branch & clean state in each canonical repo (never clone duplicate copies or spin up ad-hoc worktrees):
   - Backend (`canonical_repositories/backend`) -> `local-testing`
   - Admin (`canonical_repositories/admin`) -> `local_testing`
   - Flutter App (`canonical_repositories/app`) -> `aws-production-migration`
3. Run safe fetch (`git fetch origin --prune`) and inspect upstream commits before coding (`git log --oneline HEAD..origin/<branch>`).
4. Identify cross-component contracts across Backend, Admin, and Flutter App (`API_AND_ROUTER_INVENTORY.csv`) before editing routes or request/response DTOs.

---

## 2. Development & Verification Workflow

```
Production-aligned existing dev branches
  (backend: local-testing | admin: local_testing | app: aws-production-migration)
    -> Focused feature/fix implementation (1 cohesive task per commit)
    -> Local verification & regression suites (TEST_BASELINE.md)
    -> Commit to existing dev branch (do NOT create per-session branches)
    -> Approved push to existing remote dev branch on GitHub
    -> Approved UAT integration -> UAT acceptance
    -> Approved Production release
```

### Component Release-Separation Guardrails (CRITICAL)
- **Web Admin (`learn-hub`):** `local_testing` and UAT (`uat/moderation-portal`) use `"build": "vite build"` + full `index.html`. Production (`release/admin-production-33`) carries the **Class C** isolated portal build (`PRODUCTION-ADMIN.md`, `production.config.ts`, `scripts/build-production-admin.mjs`, `src/ProductionApp.tsx`, `src/pages/ProductionAuth.tsx`, `src/production.tsx`, stripped `index.html`). **Never overwrite `local_testing` or UAT with Production's stripped `index.html`, and never merge dev login shells onto `release/admin-production-33`.**
- **Flutter App (`Health-Tribe-App`):** `lib/core/constants/api_endpoints.dart` must stay **gitignored** (`api_endpoints.example.dart` is tracked). Release builds use GitHub workflows (`sign-uat-26.yml` for UAT, `sign-production-33.yml` for Production Play Store signing).
- **Backend (`htt-flutter`):** Do not let feature PRs drop `routers/series.py` mount in `main.py` or bypass `auth_deps._legacy_owner()` (`APP_ENV == "production"` only). Validate `main.app.openapi()` and `tests/conftest.py` safety guards before pushing.

---

## 3. Executed Synchronization Sequence & Ongoing Push Rules

Consolidation synchronization pushed **submodules before parent `Ecom-Integration/main`** after verifying zero UAT/Production deployment triggers (`.github/workflows/*` & read-only AWS Amplify `dioz40hpm5w12` inspection) and zero unpushed secrets/backups:
1. **Backend:** `origin/local-testing` synchronized (`cba761f -> 15227de -> 5cad837`).
2. **Web Admin:** `origin/local_testing` synchronized (`4b017b5 -> 273c5f1 -> 5091211`).
3. **Flutter App:** `origin/aws-production-migration` synchronized (`091ea8c -> edfdfb4 -> ee33271`).
4. **Root `Ecom-Integration/main`:** Approved cleanup `1e48ff8d` + consolidated `qa_tools/qa_server/`, `.gitmodules`, & updated submodule pointers (`d8642d88`) + final handover documentation commit synchronized to `origin/main` (keeping local handover `.zip` untracked).

**For Future Tasks:** Push changes only to the existing development branches (`local-testing`, `local_testing`, `aws-production-migration`, and `main` for submodule/doc updates). Do not create per-task feature branches or push to UAT/Production branches.

---

## 4. Hard Safety Prohibitions & Rollback Guidelines

Strictly **FORBIDDEN** without explicit authorization:
- Direct pushes or merges to UAT (`aws-staging-migration-uat`, `uat/moderation-portal`, `uat/android-sign-26`) or Production (`aws-staging-migration`, `release/admin-production-33`, `release/android-sign-33`).
- Force pushes, hard resets discarding unpushed commits, or `git clean -fdx` destroying gitignored configs (`.env`, `.venv`, `api_endpoints.dart`).
- Connecting tests/local dev to UAT/PROD RDS, AWS Secrets Manager production secrets, live payment/commerce APIs, or running unapproved migrations on `healthtribe_test`.

**Rollback:** Use `git revert <commit>` on shared dev branches (`local-testing`, `local_testing`, `aws-production-migration`, `main`). Pre-reconciliation SHAs are `cba761f` (Backend), `4b017b5` (Admin), `091ea8c` (App), and `1bcfbef4` (Root); Production release rollbacks revert via tagged release commits (`20303f7`, `8ff1b39`, `a97afd0`) per [`ROLLBACK_GUIDE.md`](./ROLLBACK_GUIDE.md).
