# Git Checkpoints & Rollback Instructions

## Git Checkpoints (`~/health-tribe-phase6-admin`)
- **Authoritative Local Baseline:** `integrate/stage5-final-admin` (`cf701a2ec7fc7fe3368974a303dcc3e12d6af1cd`, tag `rc/final-application-consolidation-20261218`)
- **Branch:** `feature/phase6-admin-recommendation-controls`
- **Foundation UI Commit:** `c5828ffcbed7ec7fe3368974a303dcc3e12d6af1cd`
- **Live Contract Reconciliation Commit:** `5da25ea628b3d0746df533c51b6a9319029627fd`
- **Final Live E2E & Test Closure Commit:** `6e82502b31d6c944a3756c944e32af77f`

## Rollback Instructions
- To revert Web Admin cleanly to `cf701a2`:
  ```bash
  cd ~/health-tribe-phase6-admin
  git checkout integrate/stage5-final-admin
  ```
- To revert only the live-contract reconciliation back to `c5828ff`:
  ```bash
  cd ~/health-tribe-phase6-admin
  git checkout c5828ffcbed7ec7fe3368974a303dcc3e12d6af1cd
  ```
- No production database migrations, remote git pushes, or AWS changes were executed. Canonical `canonical_repositories/admin` (`integrate/stage5-final-admin` at `cf701a2`) and running host services on `:4176` / `:8891` remain untouched.
