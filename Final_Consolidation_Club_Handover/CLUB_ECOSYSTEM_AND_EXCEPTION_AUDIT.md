# Club Ecosystem Architecture & Cross-Stack Exception Audit

## 1. Admin-Driven Club Ecosystem Configurator

### Database Schema (`migrations/sql/20261218_09_club_ecosystem_admin_config.sql`)
- `club_tier_definitions`: Stores configurable Club tiers (`silver`, `consistent`, `premium`, `black`) with titles, subtitles, gradient/CTA palettes, Silver thresholds, coin validity days, benefits JSONB, and active flag.
- `club_qualification_tasks`: Stores configurable qualification rules (`daily_check_in`, `klik_meal_log`, `run_session`, `consistency_starter`, etc.), silver reward values, icons, and target counts.
- `club_ecosystem_assets`: Stores Admin-uploaded remote image/SVG asset keys (`asset_key`, `url`, `mime_type`, updated timestamp) with safe local bundled asset fallback on Flutter (`ClubRemoteOrLocalAsset`).
- `club_config_snapshots`: Immutable versioned snapshot history supporting draft edits, explicit Admin publish (`status='PUBLISHED'`, incrementing `version_number`), and rollback (`POST /api/admin/club/rollback/{version_number}`).
- Currency invariant enforced both in DB seed and service layer: `1 Gold = 1,000 Silver = INR 1` (`locked: true`).

### Backend APIs (`routers/club_config.py`, `services/club_config_service.py`)
- `GET /api/club/config`: Returns latest published snapshot (`tiers`, `tasks`, `assets`, `currency_invariant`, `version_number`, `published_at`).
- `GET /api/club/me`: Authenticated endpoint returning current membership status, wallet balances, credited task codes, task progress, and published config.
- `GET /api/admin/club/ecosystem`: Admin editor payload (current working tiers/tasks/assets + published version + snapshot history).
- `PUT /api/admin/club/tiers/{tier_code}` & `PUT /api/admin/club/tasks/{task_code}`: Update tier/task configuration in working draft state.
- `POST /api/admin/club/assets/upload`: Uploads custom PNG/JPEG/WEBP/SVG artwork via centralised storage adapter.
- `POST /api/admin/club/publish`: Publishes a new immutable Club snapshot version.
- `POST /api/admin/club/rollback/{version_number}`: Publishes a rollback snapshot from an earlier version without losing historical ledger records.

### Admin & Flutter Consumers
- **Web Admin (`canonical_repositories/admin`):** `ClubEcosystemPanel.tsx` + `src/services/club-ecosystem.ts` mounted under `Club Ecosystem` (`tab === "club"` in `Admin.tsx`).
- **Flutter (`canonical_repositories/app`):** `lib/features/rewards/services/club_ecosystem_service.dart` (`clubEcosystemConfigProvider`, `ClubRemoteOrLocalAsset`) wired into `health_tribe_club_page.dart` and `silver_club_profile_screen.dart` with cached bundled asset fallback.

---

## 2. Backend & Flutter Exception Root-Cause Audit

All pre-existing or environment-sensitive failures across extended suites were inspected directly (zero assertions weakened or hidden). Raw tracebacks are archived in `logs/backend_exception_audit.log`, `logs/flutter_challenge_hub_check.log`, and `logs/task-7748` (`bottomnavigation_test.dart`).

### A. Backend Extended Suite Exceptions (`healthtribe_phase6_final_integration_test`)
1. **`tests/test_gulp_hydration_closure.py` (2 failures: lines 411 & 673):**
   - *Failing functions:* `test_48h_reward_settlement_concurrency_retry_and_maker_checker` (L411) and `test_security_unpublished_draft_never_activates_and_simulation_isolated` (L673).
   - *Root cause:* Both assert `assert 3000 == 2000` because `gulp_reward_campaigns` v1 in `healthtribe_phase6_final_integration_test` was configured with `display_amount = 3` Gold (`3,000` Silver), whereas the test fixture assumes the original `2,000` Silver seed.
2. **`tests/test_profile_avatar_media.py::ProfileAvatarMediaTests::test_05_discovery_and_profile_parity_across_modes_privacy_and_aliases` (1 error/failure, line 466):**
   - *Root cause:* `psycopg2.errors.UndefinedTable: relation "public.moderation_content_state" does not exist` — `moderation_content_state` is absent in `healthtribe_phase6_final_integration_test`.
3. **`tests/test_phase6_recommendation_intelligence.py` (`test_02, 04, 05, 06, 07` — 5 failures when executed at `22:40` IST):**
   - *Root cause:* Runtime clock check returned `suppressed == True`, `suppression_reasons: ['QUIET_HOURS_ACTIVE']` because the suite ran during local late-evening quiet hours (`22:40` IST). Tests expecting live delivery inside the daytime window fail outside quiet-hour overrides.
4. **`tests/test_deployed_routes_v1_support_features.py::test_challenges_v1_adapter_contract`:**
   - *Root cause:* `len([]) == 0` because `healthtribe_phase6_final_integration_test` currently has no published challenges seeded in that query path.
5. **`tests/test_running_ucge_rewards.py::test_02_running_achievement_auto_unlock_coins_xp_and_rank`:**
   - *Root cause:* `user_rank_history` count returned `0` in `healthtribe_phase6_final_integration_test` (rank history side effect not triggered by the test state in that DB).
6. **`tests/test_commerce_integration_m4_repository.py` (4 failures) & `tests/test_commerce_phase1a..1g.py` (20 setup errors + 2 failures in `1f`):**
   - *Root cause:* Explicit DB-name safety assertions requiring `healthtribe` (`m4`) or `healthtribe_test` (`phase1*`) rather than `healthtribe_phase6_final_integration_test`; `test_commerce_phase1f.py` returns `422 COMMERCE_THIRD_PARTY_APPROVAL_REQUIRED` by design when third-party commerce approval gate is closed.

### B. Flutter Extended Suite Exceptions (`canonical_repositories/app`)
1. **`test/challenge_hub_dynamic_test.dart` (`4 passed, 4 failed`):**
   - *Root cause:* Obsolete UI copy expectations (`Found 0 widgets with text "Snap your progress"` and `"KLIK your meals"`) after the Stage 5 / KliK Challenge Hub UI text redesign.
2. **`test/bottomnavigation_test.dart` (`2 failed` in `2. Navigation state and index contract`):**
   - *Failing tests:* `BottomNavShell defaults to DiscoverPage in the middle tab and allows pop on Discover` and `Camera navigation hides navbar and PopScope handles back navigation`.
   - *Root cause:* `Failed assertion: line 2542 pos 12: '!timersPending'` — `DiscoverPage` initializes a periodic/debounce timer that outlives widget disposal in unit test binding.
