# GIT CHECKPOINTS & ROLLBACK GUIDE

**Date:** 2026-12-17  
**Workspace:** `/Users/nirmalapanchole/health-tribe-integrations`

---

## 1. Repository State Table

| Repository | Branch | HEAD Commit | Prior Checkpoint | Patch / Status |
|---|---|---|---|---|
| Flutter App (`canonical_repositories/app`) | `fix/p0-ai-quality-regression` | `8f0eb6da1c2a5f5403f096730bc0d07d8146ab72` (`11 files, +1912/-298`) | `04073b01103e14dba60c3db45a353168c9f317f6` | `patches/0001-flutter-founder-uat-hardening.patch` |
| Main QA Integration (`/Users/nirmalapanchole/health-tribe-integrations`) | `main` | `b4fa7424a00a10f19e70ed72fe31ac953ef763ca` (`5 files, +331/-27`) | `adaca5484c8f8900f162a8f9389c5fe27db5e456` | `patches/0002-qa-and-test-clock-hardening.patch` |
| Canonical Backend (`canonical_repositories/backend`) | `integrate/canonical-full-stack-closure` | `4185520d35f8d259a369d310f7f3d9469daf1bac` | `e3af7e2b` + `origin/local-testing` `612d7dc` | **`BACKEND_WRITE_OWNERSHIP_RELEASED`** (`BACKEND_OWNERSHIP_HANDOFF.md`) |
| Consolidated Web Admin (`canonical_repositories/admin`) | `integrate/stage5-final-admin` | `4644516b43c99921f8167951c7b0d19ba218e88a` | `6e75ea3` | Unmodified |

No remote pushes were performed in any repository.

---

## 2. Rollback Commands

```bash
# Rollback Flutter hardening commit (keep prior 04073b0)
cd /Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/app
git checkout -b rollback/pre-final-hardening-04073b0 04073b01103e14dba60c3db45a353168c9f317f6

# Rollback Main QA hardening commit (keep prior adaca54)
cd /Users/nirmalapanchole/health-tribe-integrations
git checkout -b rollback/pre-final-hardening-adaca54 adaca5484c8f8900f162a8f9389c5fe27db5e456
```
