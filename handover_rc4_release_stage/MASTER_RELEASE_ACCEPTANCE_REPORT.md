# HEALTH TRIBE — RC4.1 FINAL SAFETY PATCH & CANONICAL FREEZE ACCEPTANCE REPORT

- **Frozen Release Tag:** `rc/rc4.1-freeze-20261219` (preserves prior local tags `rc/release-hardening-closure-20261219` and `rc/rc4-release-assurance-20261219`)
- **Integration Branch:** `integrate/unified-social-identity` (local only — zero remote pushes)
- **Overall Release Disposition:** `FROZEN_RC4_1_SAFETY_VERIFIED` / **`HOLD FOR CONSOLIDATION & REMAINING EXTERNAL/DEVICE GATES`**
- **Locked Wallet Policy:** `1 Gold = 1,000 Silver = INR 1` (historical ledger compatibility preserved; official Running Rewards remain disabled)
- **Migration Slot Coordination:** Canonical `20261219_05` -> Reserved OMS Slot `20261219_06` (`uniware_shiprocket`) -> Canonical RC4.1 `20261219_07_rc4_1_recovery_and_snapshot_hardening.sql`

---

## 1. Frozen Canonical Repository Checkpoints & Reproducibility

Every repository below is clean (`dirty: 0`), locally tagged `rc/rc4.1-freeze-20261219`, and replay-verified into fresh scratch clones from the RC4 commit (`bbb1b406`), RC3 prerequisite (`883420d4`), and Sprints bases (`1af03b61`, `ae812ead`, `82db3782`) with byte-identical Git trees ([`logs/REPRO_CHECK_REPORT.txt`](logs/REPRO_CHECK_REPORT.txt) -> `RC4_1_REPRO_REPLAY_STATUS=PASS`).

| Repository | Sprints Base Commit | RC3 Prerequisite | RC4 Base | RC4.1 Frozen HEAD | RC4.1 Tree Hash | Dirty |
|---|---|---|---|---|---|---|
| `canonical_repositories/backend` | `1af03b617b47d5b8635204835eccb509c30fec9a` | `883420d4f7c1f46ea33072326c2e9cb32fdc165f` | `bbb1b4066a80bc5e5975fdc997211c8b72953a05` | **`5ab2b1927b811e09fba83ae7669d445ffc242688`** | `9346e3079b68fdf9ba187942c62f2147efc682a9` | `0` |
| `canonical_repositories/admin` | `ae812ead998a8576f76bd1a29cc0fa3abf17cdb0` | `fbbffd0a53db60695bc1d663074471847f42c3e4` | `fbbffd0a53db60695bc1d663074471847f42c3e4` | **`fbbffd0a53db60695bc1d663074471847f42c3e4`** | `bf6176ded25c50cbac5e58890eb617e1ce08e776` | `0` |
| `canonical_repositories/app` | `82db3782b38985b8a6b4602caf3197295caf6128` | `13ff06d8de12b28cbc9eb1488eb3dc43adcb7733` | `13ff06d8de12b28cbc9eb1488eb3dc43adcb7733` | **`13ff06d8de12b28cbc9eb1488eb3dc43adcb7733`** | `db85427d476bae76082dc3b567b2ab4a13bb925b` | `0` |

Exported RC4.1 bundles (`bundles/`) & patches (`patches/`):
- `backend_rc4_1_from_rc4.bundle` / `.patch`, `backend_rc4_1_from_rc3.bundle` / `.patch`, `backend_rc4_1_from_sprints.bundle` / `.patch`
- `admin_rc4_1_from_sprints.bundle` / `admin_rc4_1_from_rc4`/`rc3`/`sprints` patches (`admin` unchanged since RC3)
- `app_rc4_1_from_sprints.bundle` / `app_rc4_1_from_rc3`/`sprints` patches (`app` unchanged since RC3)

---

## 2. RC4.1 Safety Patch Closures (Items 1–8)

1. **Backup Verification Bypass Prevention (`recover_20261219_02_erased_commercial_plans.sql`):**
   - `ht.recovery_require_backup='false'` can no longer disable backup verification by itself.
   - Disabling backup verification in `dry_run` or `apply` requires `ht.recovery_exact_provenance_exception='true'` AND a `>= 10`-character `ht.recovery_exception_reason`; in `apply` mode, both flags and the exact `exception_reason` must symmetrically match `club_commercial_recovery_manifests.exact_provenance_exception` and `exception_reason`. Whenever `club_membership_tiers_backup_pre_20261219_02` exists, full plan JSON, price, tier type, status, and digest verification always executes.
2. **Fail-Closed Rollback Against Post-Recovery Membership Edits (`rollback_20261219_02_commercial_recovery.sql`):**
   - Before any write, rollback acquires deterministic sorted tier-level advisory locks and `SELECT ... FOR UPDATE OF t` on all affected `club_membership_tiers` rows, compares **all** live columns (`tier_type`, `status`, `price_paise`, `plan_options_json`, `commercial_approved`, `commercial_approved_by`, `commercial_approved_at`, `commercial_provenance`, `commercial_approved_snapshot_version`, `commercial_approved_event_id`, `commercial_plan_digest`, `commercial_approval_details_json`, `updated_by`, `updated_at`) and post-apply `stage3_config_audit_log` entries against `after_state_json`, and fails closed with zero mutations if any divergence is detected.
3. **Cross-Run Overlap Concurrency Fencing (`recover_20261219_02` & `rollback_20261219_02`):**
   - Different `recovery_run_key` runs targeting overlapping tiers serialize deterministically via sorted `pg_advisory_xact_lock(hashtext('club_commercial_recovery_tier'), hashtext(tier_code))` + `FOR UPDATE OF t`, enforce same-`run_key` ownership for idempotency checks, and execute atomic compare-and-set updates (`ROW_COUNT = 1`) preventing silent cross-run overwrites.
4. **Complete Provenance, Immutable `after_state_json`, & `ROLLED_BACK` Snapshot Protection (`20261219_07_rc4_1_recovery_and_snapshot_hardening.sql`):**
   - `recover_20261219_02` records complete before-state and `RETURNING` after-state provenance (including `commercial_approved_by`, `commercial_approved_at`, `commercial_approval_details_json`, `updated_by`, `updated_at`), and `rollback_20261219_02` restores every field via atomic CAS.
   - `20261219_07` hardens `fn_club_recovery_manifests_guard()` so `APPLIED` manifest `after_state_json`, `applied_count`, `applied_at`, and approved exception flags/reasons are strictly immutable, and extends `fn_club_snapshots_immutable_payload()` so `ROLLED_BACK` snapshots are locked identically to `APPROVED`/`PUBLISHED` rows with `ROLLED_BACK` enforced as terminal and `IN_REVIEW` backward transitions blocked.
5. **Adversarial PG17 Tests & OMS Slot Coordination (`test_rc4_assurance_closure.py`):**
   - Added `test_rc4_1_01_exception_manifest_validation_applied_after_state_and_rolled_back_snapshot_immutability` and `test_rc4_1_02_rollback_fails_closed_on_post_recovery_edit_and_concurrent_cross_run_tier_overlap` alongside hardened `test_rc4_01_*`.
   - Canonical migration `20261219_05` remains occupied; OMS slot `20261219_06` remains reserved for `uniware_shiprocket`; RC4.1 landed cleanly at additive slot `20261219_07` and passed disposable PG17 `05 -> OMS 06 -> 07 UP -> DOWN -> UP` verification ([`logs/mig_verify_report.txt`](logs/mig_verify_report.txt)).
6. **Corrected API Placement Enum & Test-Owned Taxonomy Cleanup:**
   - Authoritative 8 placements from `schemas/recommendations.py` (`ALL_PLACEMENTS`), `SHARED_PHASE6_API_CONTRACT.json`, and Flutter `RecommendationPlacement`:
     **`NUTRITION_INSIGHTS`, `MEAL_IDEAS`, `MEAL_PLAN`, `GROCERY_LIST`, `YAP_CHAT`, `POST_RUN`, `FITNESS_INSIGHTS`, `DISCOVER`**. (`KLIK_POST_LOG` confirmed absent/unused; KliK post-log surfaces reuse `NUTRITION_INSIGHTS` and `MEAL_IDEAS`.)
   - Removed broad `DELETE FROM public.recommendation_taxonomy_snapshots WHERE version_number > ...` cleanups in `test_rc4_assurance_closure.py`, `test_rc3_p0_refund_and_provenance_hardening.py`, `test_recommendation_taxonomy_and_outcomes.py`, and `test_club_p0_payments_commerce_governance_adversarial.py`, restricting cleanup strictly to test-owned `created_by`/version rows and preserving unrelated taxonomy versions.
7. **Corrected Interaction Matrix API Traces ([`FIGMA_INTERACTION_TRACEABILITY_MATRIX.csv`](FIGMA_INTERACTION_TRACEABILITY_MATRIX.csv)):**
   - **Wallet Conversion (`W00-W02`):** `GET /api/wallet/conversion/options`, `POST /api/wallet/conversion/preview ({source_amount})`, `POST /api/wallet/conversion/execute ({expected_account, source_amount, expected_currency_config_version, expected_conversion_policy_version, idempotency_key})`, `GET /api/wallet/balance`, `GET /api/wallet/transactions` (traced via `SilverConversionScreen` -> `WalletConversionService` & `WalletActivityScreen` -> `WalletService`).
   - **Challenge Reward Claim (`C03`):** `POST /api/club/evaluate ({claim_badge, expected_account})`, `GET /api/challenges-v2/official/{challenge_id}/rewards`, `GET /api/challenges-v2/official/rewards/summary` via `DynamicClubProfileScreen._openClaimModalForChallenge` -> `ClubProgressController.claimChallenge(challengeId, onServerClaim)` & `ClubEcosystemService.evaluateEcosystem` (no `POST /api/challenges/{id}/claim` endpoint exists).
   - **Late-Capture Refund Retry (`R07 / R09-R12`):** Separated Flutter checkout/reservation lifecycle (`POST /api/commerce/checkouts/{id}/verify-payment`, `POST /api/club/redemption/reservations/{id}/action`) from Admin operations retry (`GET /api/admin/commerce/checkouts/late-capture-refunds`, `POST /api/admin/commerce/checkouts/late-capture-refunds/{refund_id}/retry` via `ClubEcosystemPanel.handleRetryLateRefund` -> `clubEcosystemService.retryLateCaptureRefund`).
   - **Guide-State Update (`GUIDE_wheel`):** `GET /api/club/guide/state (?platform, app_build)` and `POST /api/club/guide/state ({guide_key, status, last_step_key, replayed})` via `KlikInsightPage` -> `ClubEcosystemService.fetchGuideState` / `updateGuideState` (corrected from `PUT` to `POST`).
8. **Updated Regression, Schema, CSV & Reproducibility Evidence:**
   - **Targeted 9-File PG17 Regression Suite (post-RC4.1 edits):** **`48 passed, 1 skipped in 13.09s`** ([`logs/rc4_1_targeted_regression_log.txt`](logs/rc4_1_targeted_regression_log.txt) — includes `test_rc4_01`, `test_rc4_02`, `test_rc4_05`, `test_rc4_1_01`, `test_rc4_1_02`, `test_rc3_*`, `test_club_p0_*`, `test_recommendation_taxonomy_and_outcomes.py`, `test_phase6_recommendation_intelligence.py`, `test_commerce_integration_offline_acceptance.py` with gated `test_11_external_earthed_soul_seeded_store_acceptance` skipped, `test_club_ecosystem_admin_config.py`, `test_club_execution_and_governance.py`, `test_club_ecosystem_config.py`).
   - **Baseline Full Checks Retained From Clean Ancestor State (`admin`/`app` unchanged since RC4):**
     - Web Admin: `0` TS errors, `18 files / 107 passed` Vitest, Vite PWA build `9.52s` ([`logs/admin_tsc_vitest_build_log.txt`](logs/admin_tsc_vitest_build_log.txt))
     - Flutter: `flutter analyze lib` `0` issues, `flutter test -j 1` `+971 ~2 -19`, iOS `Runner.app` `28.6s` ([`logs/flutter_full_regression_log.txt`](logs/flutter_full_regression_log.txt))
     - Full Backend Baseline (RC4 pre-RC4.1 delta): `904 passed, 14 classified pre-existing/social failed, 35 skipped, 0 errors` ([`logs/backend_full_regression_log.txt`](logs/backend_full_regression_log.txt))
     - Sibling Suites: Shopify `364 passed`, Customer Support `200 passed`, Uniware/Shiprocket OMS `129 passed` ([`logs/sibling_suites_log.txt`](logs/sibling_suites_log.txt))

---

## 3. Remaining Release Gates Before Production / Store Release

1. **Physical Device UAT (`HOLD_DEVICE_UAT`):**
   - Android SDK/ADB toolchain is absent on this macOS build host ([`logs/flutter_toolchain.txt`](logs/flutter_toolchain.txt)) — Android APK build, emulator/device execution, Health Connect permissions, and Android home-screen widgets require an Android-equipped runner.
   - No physical iPhones or USB-tethered Android phones are attached ([`logs/ios_devices.txt`](logs/ios_devices.txt)) — on-device Razorpay SDK Checkout UI, WidgetKit/App Group extensions, Live Activities, camera/voice hardware paths, and visual inspection across `M00–M14`, `W00–W02`, `C03`, `R00–R12`, and `GUIDE_*` remain open.
2. **Authentication & OTP Infrastructure Gate:**
   - Live OTP/MSG91/Cognito mobile authentication verification cannot run offline in the isolated local server without valid OTP provider credentials/configuration (`14` residual backend failures include `9` pre-existing mocked/obsolete OTP & Chia auth tests documented in [`REGRESSION_FAILURE_DISPOSITION_MATRIX.csv`](REGRESSION_FAILURE_DISPOSITION_MATRIX.csv)).
3. **External Live Integrations Gate:**
   - `test_11_external_earthed_soul_seeded_store_acceptance` (`earthed-soul.myshopify.com`, SKU `3c2ae773-74ed-4934-8951-66f6615b6573`) is gated behind `HT_RUN_EXTERNAL_STORE_ACCEPTANCE=1` for staging/external DB verification.
   - Live Razorpay sandbox/production keys & webhook delivery remain unexercised end-to-end against Razorpay servers (HTTP serialization/idempotency/pagination contract verified locally via `httpx.MockTransport`).
4. **Agent 2 Social & Media Consolidation Gate:**
   - Agent 2 independently owns social/media work (`test_phase3_media_modules.py::test_04`, `test_phase5_catalog_media.py::test_02`, `test_story_media_postgres_behavior.py`, and Flutter social identity modules); final cross-agent merge & post-consolidation full-stack regression is paused awaiting explicit consolidation instructions.
