# GIT CHECKPOINTS & ROLLBACK GUIDE

**Date:** 2026-12-17  
**Working Directory:** `/Users/nirmalapanchole/health-tribe-integrations`

---

## 1. Recorded Repository Checkpoints

| Repository | Branch | HEAD Commit SHA | Prior Checkpoint | Patch File in Archive |
|---|---|---|---|---|
| Flutter Canonical (`canonical_repositories/app`) | `fix/p0-ai-quality-regression` | `04073b01103e14dba60c3db45a353168c9f317f6` (`25 files changed, 5235 insertions(+), 685 deletions(-)`) | `741ef42a17e6b753ee594f220c463da8ea047a00` (Stage 5 `bf5f4ce`) | `patches/0001-Founder-UAT-functional-closure-Parts-A-E-Data-Source.patch` |
| Main QA Integration (`/Users/nirmalapanchole/health-tribe-integrations`) | `main` | `adaca5484c8f8900f162a8f9389c5fe27db5e456` (`4 files changed, 1430 insertions(+), 78 deletions(-)`) | `adb67cfb24e495ab1632704712bc6be25b5a3dfb` | `patches/0001-QA-backend-closure-regional-food-Devanagari-rules-di.patch` |
| Backend Canonical (`canonical_repositories/backend`) | `integrate/stage5-final-backend` | `e3af7e2b709adaacbd90df7d0d2fb7d5d4cd2b4e` (read-only on Mac) | `e0ccb613` (`local-testing`) | Unmodified |
| Admin Canonical (`canonical_repositories/admin`) | `integrate/stage5-final-admin` | `4644516b43c99921f8167951c7b0d19ba218e88a` | `6e75ea3` (`local_testing` `3b9c1316`) | Unmodified |

Zero remote pushes were performed; upstream branches (`aws-production-migration`, `local-testing`, `local_testing`) remain untouched.

---

## 2. Clean Rollback Commands (If Needed)

### Roll back Flutter closure commit to prior AI Regression checkpoint (`741ef42`)
```bash
cd /Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/app
git checkout -b rollback/pre-uat-closure-741ef42 741ef42a17e6b753ee594f220c463da8ea047a00
```

### Roll back QA Server closure commit to prior baseline (`adb67cf`)
```bash
cd /Users/nirmalapanchole/health-tribe-integrations
git checkout -b rollback/pre-uat-closure-adb67cf adb67cfb24e495ab1632704712bc6be25b5a3dfb
```

### Re-apply portable patches onto another clean worktree
```bash
git -C /path/to/app apply --check patches/0001-Founder-UAT-functional-closure-Parts-A-E-Data-Source.patch
git -C /path/to/main apply --check patches/0001-QA-backend-closure-regional-food-Devanagari-rules-di.patch
```
