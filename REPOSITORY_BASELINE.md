# HEALTH TRIBE — CANONICAL REPOSITORY BASELINE

**Last Verified:** 2026-12-20  
**Workspace Layout:** Single integration root (`https://github.com/health-tribe/Ecom-Integration.git`, branch `main` @ `d8642d88` + final handover commit)  
**Rule:** Production is the canonical functional baseline. Maintain **one** canonical working repository per component inside [`canonical_repositories/`](./canonical_repositories/). Do **not** create separate local UAT/Production clones, extra worktrees, or ad-hoc feature branches.

---

## 1. Authoritative Component Repositories

| Component | Canonical Relative Path | GitHub Remote (`origin`) | Development Branch | Local Dev HEAD | Remote Dev HEAD (`origin`) | Authoritative UAT Ref & Hash | Authoritative PROD Ref & Hash | Sync Status (`git fetch origin --prune`, 2026-12-20) |
|---|---|---|---|---|---|---|---|---|
| **Workspace / Integration Root** | `.` (`Ecom-Integration`) | `https://github.com/health-tribe/Ecom-Integration.git` | `main` | **`d8642d88`** + final doc closure commit | Matching `origin/main` after push | — | — | **SYNCHRONIZED (`local == remote`)** — contains approved `1e48ff8d` cleanup, `d8642d88` submodule/QA sync, & handover docs |
| **Backend (FastAPI)** | `canonical_repositories/backend` | `https://github.com/health-tribe/htt-flutter.git` | `local-testing` | **`5cad837`** *(parent `15227de`)* | **`5cad837`** | `aws-staging-migration-uat` @ `13f0183` | `aws-staging-migration` @ `20303f7` | **SYNCHRONIZED (`local == remote`)**; working tree **clean** |
| **Web Admin (React/Vite)** | `canonical_repositories/admin` | `https://github.com/health-tribe/learn-hub.git` | `local_testing` | **`5091211`** *(parent `273c5f1`)* | **`5091211`** | `uat/moderation-portal` @ `1cc0f84` | `release/admin-production-33` @ `8ff1b39` | **SYNCHRONIZED (`local == remote`)**; Amplify (`dioz40hpm5w12`) verified `0` triggers on `local_testing` |
| **Flutter App** | `canonical_repositories/app` | `https://github.com/health-tribe/Health-Tribe-App.git` | `aws-production-migration` | **`ee33271`** *(parent `edfdfb4`)* | **`ee33271`** | `uat/android-sign-26` @ `336dc80` | `release/android-sign-33` @ `a97afd0` | **SYNCHRONIZED (`local == remote`)**; `pubspec.lock` clean |

> **Submodule Gitlink Synchronization Status (`git ls-files --stage` on root `main` @ `d8642d88`):**
> All three submodule pointers match the synchronized remote commits on GitHub (`backend` `5cad837`, `admin` `5091211`, `app` `ee33271`), and `.gitmodules` tracks `local-testing`, `local_testing`, and `aws-production-migration`.

> **Fresh Developer Reconstruction from GitHub:**
> ```bash
> git clone --recurse-submodules https://github.com/health-tribe/Ecom-Integration.git health-tribe-integrations
> cd health-tribe-integrations
> git -C canonical_repositories/backend checkout local-testing
> git -C canonical_repositories/admin checkout local_testing
> git -C canonical_repositories/app checkout aws-production-migration
> ```

---

## 2. Submodule & Retained Supporting Directories

Declared in [`.gitmodules`](./.gitmodules):
- `canonical_repositories/admin`
- `canonical_repositories/app`
- `canonical_repositories/backend`

All retained top-level directories are required and verified (do **not** delete):

| Directory | Size (`du -sh`) | Runtime / Dev Role & Necessity | Status |
|---|---|---|---|
| `shopify/` | `45M` | Upstream Shopify connector source & offline regression suite (`148` verified tests). Backend runtime installs vendored wheel `./vendor/healthtribe_shopify_connector-0.1.0-py3-none-any.whl` via `requirements.txt`. | **KEEP** |
| `customer_support/` | `11M` | Upstream Customer Support package & `200`-test suite. Backend runtime installs `./vendor/healthtribe_customer_support-0.1.0-py3-none-any.whl` via `requirements.txt` (`routers/support.py`). | **KEEP** |
| `uniware_shiprocket/` | `15M` | Upstream Uniware & Shiprocket contract/patch reference + standalone `132`-test suite (`commerce_integrations/tests/`). Runtime code merged into `backend/commerce_integrations/`. | **KEEP** |
| `healthtribe_care_intelligence/` | `545M` | Upstream Care Intelligence Flutter plugin repository; `canonical_repositories/app/pubspec.yaml` uses embedded `path: packages/healthtribe_care_intelligence`. | **KEEP** |
| `healthtribe_engagement/` | `138M` | Upstream Engagement Flutter plugin repository; `canonical_repositories/app/pubspec.yaml` uses embedded `path: packages/healthtribe_engagement`. | **KEEP** |
| `web_admin_customer_support/` | `3.0M` | Upstream Support Web Admin React source feeding `canonical_repositories/admin/packages/customer-support-web-admin` (`node_modules` purged). | **KEEP** |
| `canonical_integration_kit/`, `qa_tools/`, `phase6_contracts/`, `patches/` | `< 2M` | Local QA harness (`:8765`), API contract baselines, and host integration patches. | **KEEP** |

*[Historical / Founder Mac Only]:* Small non-git safety archives (`384 KB` total) exist outside the repo on the founder's workstation (`~/HealthTribe-LocalBackups`, `~/healthtribe-cognito-backups`, `~/healthtribe-db-migration-audit`, `~/healthtribe-uat-safety-20261024-205446`). They are not required by the development team to reconstruct or run the workspace.

---

## 3. CI/CD Deployment Trigger Audit (Verified from Repo Workflows)

| Repo / Branch to Push | Workflow / Deployment Config Inspected | Triggers Deployment on Dev Branch Push? |
|---|---|---|
| **Backend `local-testing`** | `deploy-production.yml` (`workflow_dispatch` only); `aws.yml` (`push` restricted to `aws-staging-migration-uat`, `release/stage5-shopify-uat-review`, `release/wallet-silver-club-uat-review`, `deploy` job `if: aws-staging-migration-uat` only) | **No** *(GitHub Actions will not fire on `local-testing`)* |
| **Web Admin `local_testing`** | `amplify.yml` + read-only `aws amplify list-branches` (`ap-south-1`, app `dioz40hpm5w12`) | **Verified `0` triggers** *(only `aws-production-migration` & `uat/moderation-portal` are wired in Amplify)* |
| **Flutter App `aws-production-migration`** | `sign-uat-26.yml` (`uat/android-sign-26` only); `ios_release.yml` (`workflow_dispatch` / tags `ios-v*` only); `play_store_release.yml` (`main` only); Production `sign-production-33.yml` (exists on `release/android-sign-33` only) | **No** *(GitHub Actions will not fire on `aws-production-migration`)* |
| **Root `Ecom-Integration/main`** | No `.github/workflows/`, no `amplify.yml`, no `buildspec`, no ECS config | **No** |
