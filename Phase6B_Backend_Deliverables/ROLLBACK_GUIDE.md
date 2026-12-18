# Phase 6B — Git Checkpoints & Rollback Guide

## 1. Git Checkpoints
- **Authoritative Baseline:** `378ee5faf987f3c05472733107ea18e137638640` (`integrate/canonical-full-stack-closure`, tag `rc/final-application-consolidation-20261218`)
- **Phase 6B Branch:** `feature/phase6-recommendation-intelligence` (`~/health-tribe-phase6-backend`)
- **Phase 6B Commit & Tag:** `e95c37d` (`checkpoint/phase6b-recommendation-intelligence-20261218`)
- **Source Patch:** `patches/phase6b_recommendation_intelligence.patch`

## 2. Instant Runtime Kill Switch (Zero Deployment Rollback)
To disable all recommendation delivery immediately without code/DB rollback:
```bash
# Via Admin API (requires stage3.recommendation.kill_switch):
POST /api/admin/stage3/recommendations/policies/{policy_id}/kill-switch
{"kill_switch_enabled": true, "expected_version_lock": <N>, "reason": "Emergency pause"}
```
Because default baseline has `master_enabled: false` and all 8 placements `enabled: false`, toggling the active policy's kill switch or rolling back to a prior version immediately reverts runtime traffic to suppressed empty responses.

## 3. Database Migration Rollback
Apply reversible down migration:
```bash
psql -v ON_ERROR_STOP=1 -d <target_db> -f migrations/sql/20261218_06_phase6_recommendation_intelligence_down.sql
```
(Verified `UP -> DOWN -> UP -> UP` idempotently on `healthtribe_phase6_backend_test`.)

## 4. Code & Worktree Rollback
```bash
cd ~/health-tribe-phase6-backend
git reset --hard 378ee5faf987f3c05472733107ea18e137638640
# Or remove isolated worktree completely from canonical backend:
git -C /Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/backend worktree remove ~/health-tribe-phase6-backend
```
Note: `canonical_repositories/backend`, `canonical_repositories/app`, `canonical_repositories/admin`, and `healthtribe_canonical_final_test` were never modified.
