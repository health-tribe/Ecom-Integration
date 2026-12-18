# GIT CHECKPOINTS AND ROLLBACK INSTRUCTIONS — PHASE 6A

## 1. Repository & Branch Topology
- **Canonical Baseline (Unmodified):**
  - Repo: `/Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/app`
  - Branch: `fix/p0-ai-quality-regression`
  - Commit: `a9fdd5355e7f70d32244267f798bf0dcb9752479`
  - Tag: `rc/final-application-consolidation-20261218`
- **Isolated Phase 6A Worktree (Clean Working Tree):**
  - Path: `/Users/nirmalapanchole/health-tribe-phase6-app`
  - Branch: `feature/phase6-app-personalisation-commerce`
- **Other Canonical Repos (Strictly Untouched):**
  - `canonical_repositories/backend` -> clean
  - `canonical_repositories/admin` -> clean

## 2. Checkpoints (`a9fdd5355..HEAD`)
1. `eb95f52` — `Add Phase 6 personalisation and recommendations features` (Saved Nutrition libraries/sync, KliK + Diary bottom cards, recommendation contracts/models/screens, placements A–E).
2. `de50fd0` — `Refine Phase 6 recommendation preferences, feedback sheet, and tests` (Material wrappers on ListTile cards, comprehensive Phase 6A test suite).
3. `db84171` — `Update Phase 6 recommendation card, golden image, and screenshot test` (`RecommendationCard` header `Wrap` overflow fix, Stage 1B `02_saved_meals_library.png` golden refresh, 15 AFTER screenshot suite).
4. `f0b7b62` — `Align Phase 6A recommendation client with Agent B Shared Contract v2.0.0` (uppercase `Placement`/`RecommendationEventType` wire mapping, strict `additionalProperties=false` payloads, server `decision_id` propagation, v2.0.0 parity unit tests).

## 3. Rollback Procedures
- **Revert full Phase 6A worktree back to consolidated baseline:**
  ```bash
  git -C /Users/nirmalapanchole/health-tribe-phase6-app reset --hard a9fdd5355e7f70d32244267f798bf0dcb9752479
  ```
- **Revert only Contract v2.0.0 commit (`f0b7b62`):**
  ```bash
  git -C /Users/nirmalapanchole/health-tribe-phase6-app revert f0b7b62
  ```
- **Disable recommendations immediately at runtime without code rollback:**
  - Set `master_enabled = false` or toggle kill switch in Stage 3 Web Admin / Backend (`GET /api/recommendations/config`) — Flutter fails closed and hides all contextual recommendation UI cleanly.
