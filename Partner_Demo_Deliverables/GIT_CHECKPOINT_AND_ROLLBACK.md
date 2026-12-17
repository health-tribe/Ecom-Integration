# Git Checkpoints & Rollback Guide

## 1. Repository State & Baseline Reference Checkpoints

| Workspace / Branch | Commit SHA | Role |
|---|---|---|
| `~/health-tribe-integrations` (`main` baseline before demo) | `adb67cfb24e495ab1632704712bc6be25b5a3dfb` | Preserved untouched (+ signed fallback `Runner.app` intact) |
| `~/health-tribe-run-optimization` (Run/GPS `feature/stage1a-run-optimization`) | `2f882702b08e9487b7b6ca789848b435992a2cc8` | Preserved untouched |
| `~/health-tribe-klik-optimization` (KliK AI/ML `feat/klik-ai-optimization-stage1b`) | `1d08992db2815880bd83a426647a0a2cbfea9536` | Preserved untouched |
| `~/health-tribe-admin-host` (`integrate/customer-support-admin-host`) | `38dd05bf102b235f3440abf07684e7a37d9da749` | Preserved untouched |
| **`~/health-tribe-partner-demo` (`demo/partner-iphone-ready`)** | **`9971e4e2fab6c06a735e7b4c22199fb9a297427a`** | **Final isolated Partner Demo branch & worktree** |

---

## 2. Commit History on `demo/partner-iphone-ready`

1. `8fc59c0` — Merge Run/GPS (`2f88270`) onto `adb67cfb` cleanly, preserving Stage 1A Run tab + Support entry point in `run_challenge_page.dart`.
2. `0b0029e` — Integrate KliK AI/ML (`1d08992`) code, shared ML adapters, and stage1b tests cleanly onto Run+Main (`flutter analyze lib/`: 0 issues).
3. `9e1a4ad` — Apply minimal user-facing **YAP** conversational labels & **`KliK it. YAP it. Track it.`** tagline in `voice_logging_sheet.dart`, `search_meals_page.dart`, and `klik_insight_page.dart`.
4. `9971e4e` — Add isolated Partner Demo backend (`partner_demo_qa.py`, `run_partner_demo_backend.py`, `smoke_test_partner_demo.py`), synthetic OTP user in `run_qa_backend.py`, `PartnerDemoSeeder`, overflow guards, and verification test (`partner_demo_smoke_and_capture_test.dart`).

---

## 3. Clean Rollback Instructions

### Option A — Revert Back to Original Untouched Baseline Repo
Because all Partner Demo work lives strictly inside the separate git worktree `/Users/nirmalapanchole/health-tribe-partner-demo`, original `main`, Run, KliK, and Web Admin directories require **zero rollback**. Simply reinstall the preserved fallback build:
```bash
xcrun devicectl device install app \
  --device 00008120-000A4D2036C3A01E \
  /Users/nirmalapanchole/health-tribe-integrations/Health-Tribe-App-integration/build/ios/iphoneos/Runner.app
```

### Option B — Remove the Demo Worktree After Partner Presentation (Optional)
```bash
git -C /Users/nirmalapanchole/health-tribe-integrations worktree remove /Users/nirmalapanchole/health-tribe-partner-demo
git -C /Users/nirmalapanchole/health-tribe-integrations branch -D demo/partner-iphone-ready
```

### Option C — Portable Diff Patches
Included inside `07_PORTABLE_PATCHES/` of `HealthTribe_Partner_Demo_Ready.zip`:
- `01_demo_vs_main_baseline.patch` (`git diff adb67cfb..9971e4e`)
- `02_yap_and_demo_seeder_only.patch` (`git diff 0b0029e..9971e4e`)
