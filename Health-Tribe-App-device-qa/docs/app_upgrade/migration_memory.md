# Health Tribe App Upgrade — persistent handover

Last updated: 14 December 2026. This is the authoritative migration handover for future chats and coding agents; update after each approved step. Do not interpret it as authority to edit application code.

## User direction and work gate

Nirmala has the current Flutter folder on PC and in Git. She will create a backup folder and expects Figma evaluation FIRST, then existing code evaluation, then implementation plan, and ONLY THEN code edits. The main objective is a cautious migration of UI and flows without disturbing existing working implementations. Designs are predominantly admin-aligned. Centralise pending backend/admin integration contracts in one registry after reuse audit; build and plug missing endpoints later. Ask questions where Figma behaviour is ambiguous; do not assume business rules or replace existing features. Preserve existing Flutter design/logic outside the explicitly approved scope, including existing working challenge journeys. Figma is the reference for target UI/navigation, existing code for current functionality, and approved server/admin contracts for data/rules. No wholesale screen rewrites. No database migrations, backend edits, production/staging writes or deployments in read-only phases. Local-first after approval. No credentials/secrets in notes.

## Baseline and progress

| Gate | Status |
|---|---|
| Backup folder / backup branch | USER TO CREATE; path/commit not confirmed |
| Figma connectivity | Verified |
| Figma inventory | 193 screen-level phone-sized frames, inventory recorded |
| Initial linked journey audit | Done at module level; full detail for meal and running; overview for commerce/profile/media/notification |
| Visual evidence | 14 selected frame renders checked; remaining frame visual checks pending |
| Design decisions | OPEN; see register |
| Flutter code audit | NOT STARTED; repository and local path not inspected |
| Backend/admin API audit | NOT STARTED |
| Implementation plan | NOT APPROVED |
| Code changes | NONE |

Figma file key: `G4mbhkDGnL0x50vlNR5MmI`; page `9015:1547` Dev Handoff; entry `12016:10600` M01 Discover challenge. [Prototype](https://www.figma.com/proto/G4mbhkDGnL0x50vlNR5MmI/TheHealthTribe?node-id=12016-10600&page-id=9015%3A1547&starting-point-node-id=12016%3A10600). Direct linked root targets: Meal conditional `12016:10601`/`10615`, Running `11808:2533`, Circle/KliK `12239:11638`, Media `12251:4613`, Products `12257:5433`, Profile (brand sample) `12246:5637`. 1,261 interaction occurrences reported at page level, first report capped 1,000. No live browser/player clicking; read-only interactions and renders used. No claim of complete per-edge testing or 193 unique routes.

## Persistent files

- `01_figma_screen_inventory.md` — exact 193 frame IDs, sections and names.
- `02_figma_audit.md` — evidence, screen behaviour and key links, implications, risk and next steps.
- `03_decisions_and_api_candidates.md` — unresolved Q01–Q15 and unverified INT-001–026 contracts; central registry template.
- `migration_memory.md` — this handover.

## Decisions requiring immediate confirmation

1. Q01 RESOLVED: admin config determines duration and required daily activities; Figma numbers illustrative.
2. Q02 PARTIAL: platform Gold/Silver rewards separate from sponsor product discounts. True cashback meaning and offer mechanics remain open.
3. Q05: bottom Profile must likely open own user profile, not verified brand sample; confirm intended canonical self profile. Keep own account/order/wallet access distinct from public brand.
4. Q06: linked rebuilt catalogue `12257:5433` vs `12263:5003`; confirm canonical version.
5. Q03/Q07/Q08/Q09/Q11: standalone meal eligibility, preserve real checkout, GPS/native widget/legacy scope. See full register.

## Known earlier implementation context (not current repo verification)

From prior Health Tribe work: Flutter/Dart + Riverpod, FastAPI + PostgreSQL; existing session/account isolation fixes and challenge engine with version pinning, challenge progress, meal slot and step sync; running endpoints previously observed start/complete/history/detail/abort; existing wallet Silver/Gold, profile/membership and commerce/admin catalogue work. Coin denomination earlier set 1 Gold = 1000 Silver, 1 Gold = ₹1 redemption, intended configurable. Use confirmed revision 3 coin and sponsor reward distinction; do not infer cash payouts or universal reward amounts. Existing challenge and commerce module state may have changed; read current code/OpenAPI/admin before making claims. User earlier prefers local PostgreSQL `healthtribe`, not test DB unless expressly approved; no AWS/staging writes. No database action required for this Figma phase. Preserve existing nutrition save, source refs, account/epoch checks, idempotency and wallet logic.

## Next chat instructions

Read all four files before responding to a continuation. Start with outstanding decisions and finish module-level Figma verification where necessary. Do not repeat already established questions. Once Nirmala confirms backup and authorises read-only repository audit, capture baseline commit/branch/status, inspect code tree and relevant files, locate existing API clients/routes/providers/repositories/models, map each UI family to existing implementation and mark KEEP / UI UPDATE / FUNCTIONAL EXTENSION / NEW / PENDING API / REFERENCE. Compare API candidate registry with actual existing endpoints/admin config. Record proposed file-by-file changes, dependency order and regression tests. Await explicit implementation plan approval before changing code. Each coding session: maintain this file, update decisions, note changed files, tests and blockers, and preserve rollback plan. Avoid adding duplicate architecture.

## Persistence instructions

The generated Markdown files are a portable baseline, not automatically saved to the user's PC, Git or ChatGPT Project Files. Extract the bundle into the backed-up repo at `docs/app_upgrade/` and attach the Markdown files to the App Upgrade ChatGPT Project's files/knowledge surface if cross-chat access is required. Verify access in the next chat before relying on the files. Do not place secrets in the project or archive. No repo write performed by assistant.

## Revision 2 — design system, membership, shared media and OS (14 Dec 2026)
User explicitly expanded the scope to inventory design assets, themes, fonts, cards, timeline, icons, characters, widgets, membership tiers, reusable code, Android/iOS GPS running and delivery address, photo/video camera and shared media links. Challenge photos/selfies must be included in own profile media by default; private/public support needed. Existing S3 + PostgreSQL reference URL and endpoint approach must be preserved; prepare admin-driven contracts and fields, do not implement or migrate. Recommended private-by-default and explicit public feed publication pending confirmation. Device native adapter shared but location purposes distinct; background running requirements and SDK audit pending. No arbitrary public S3 or leaked raw GPS, no duplicate upload per feature. 
New documents: `04_design_system_and_components.md` (actual Figma token sources, 25 component families), `05_membership_and_profile.md` (additional Profile Page `9174:16192`, tier and badge variants), `06_media_lifecycle_and_reuse.md` (canonical media identity, purpose links, S3 boundaries), `07_native_device_services.md` (Android/iOS capability, widget/notification and permission test matrix), `08_admin_asset_and_api_contracts.md` (17 bindings, additional INT-027–036 candidates), `design_tokens.json` (observed token values), `asset_component_inventory.csv` (representative candidate keys and node refs; not exported binaries). Read ALL documents for next chat, not just original four. Q01 resolved and Q02/Q04 partially resolved in revision 3; remaining questions and Q16–25 still subject to confirmation. Need canonical selection of tier/profile variants, visibility defaults and deletion semantics, asset exports/licensing, actual map provider, running background/termination policy, admin/endpoint verification. Six selected membership/widget renders inspected beyond original 14; no full visual review. Additional Figma pages identified, not fully audited. Component and asset inventory preliminary; exact gradient paints, fonts, remaining asset layers, code reuse and existing manifest still need read-only audit. Previous 193 count describes original dimension-filtered Dev Handoff inventory; not total across new pages. 
Still no Flutter/backend/admin/database edits, deployments, asset binary export, or repo inspection. Preserve existing functional and visual scope; before coding get backup/branch, audit current Flutter assets/pubspec/theme/providers/device permissions/media/storage/network paths, map existing APIs/admin modules, reconcile candidate registry, then approve file-level implementation plan. Update the central registry and this handover after each approved step. Extract updated ZIP into backup repo and attach project Markdown/CSV/JSON through Project Files; this session cannot directly write to local PC, Git or ChatGPT Project folder.

## Revision 3 — confirmed custom challenges and sponsorship (14 Dec 2026)
User confirms admin-configurable challenge duration and requirements (1/2 meals per day etc., 7/14/30 days examples); platform-only Gold/Silver rewards, or brand co-sponsored offers (e.g. ₹500 off whey on completion). Example 1 GC per qualifying tracked meal plus 2 GC for qualifying selfie+post, 6 or 9 GC/day, example daily cap 10 GC. Treat all as configurable, not global defaults. Distinguish daily completion requirements from rewardable event count (recommended, exact policy pending), coin ledger from sponsor offer entitlements, published config vs user projection. Admin owns offer/product links, images/media and published rules. Preserve existing UCGE/version pinning, wallet, media and commerce contracts; audit before adding anything. New `09_challenge_configuration_and_sponsorship.md` is required reading, Q26–30 open, INT-037–038 candidates plus updates to existing registry. Read all files in docs/app_upgrade. No source code or DB edits.

## Revision 4 — Admin challenge builder API design (14 Dec 2026)
User explicitly confirms admin API-driven option selection, product-code selection, media upload and full configuration. Read `10_challenge_admin_api_design.md` and `challenge_api_contract_candidates.json` in addition to ALL earlier docs. These contain 36 proposed operation-level contracts under existing INT groups, selector schemas, draft patch/validation/preview/simulation/publish, versioned sponsorship/offer references, shared asset upload and consumer projections. All remain UNVERIFIED, not confirmed missing. Preserve existing UCGE, catalog, reward ledger, media storage and checkout; reconcile before adding endpoints. No user approval of specific cap scope, max eligible meals, offer stacking or privacy policy inferred from sample payloads. No source code/database changes.


## Revision 5 — Flutter static audit • 14 December 2026

The preceding revisions are preserved from Health_Tribe_App_Upgrade_Audit_v4.zip. This entry adds working-tree evidence. It supersedes prior assumptions about current Flutter wiring only where cited. Product decisions remain intact.

- Repository C:\Project\HealthTribe\Health-Tribe-App, branch aws-production-migration, cafa427ecc609de739ee10ba3010250b0ec1a9e8. Before docs there were 20 modified files plus untracked running_repository.dart, memory_challenge.md and memory_challenge_frontend.md. Full list in 11. Build, test and backup status unknown.
- Files 11–20 record the review. Read 20 and 19 first. 12–15 are static indexes with unverified edges. 18 includes the handoff, separate profile variants, bindings, integration candidates and 36 proposed operations. No new endpoints or client architecture approved.
- Preserve auth gates, TokenVault, Dio epochs, Riverpod invalidation, scoped challenge caches, existing official and legacy challenge paths, KliK scan and transactional diary, upload/storage boundaries, native integrations, rewards and actual commerce checkout.
- lib/features/challenges/services/running_repository.dart:78–92 and lib/features/challenges/presentation/screens/run_challenge_page.dart:129–142,297 contradict the old disabled-ingestion description. The local queue is enabled, while lib/features/challenges/providers/discover_challenges_provider.dart:303–311 and lib/features/challenges/services/official_challenges_service.dart:357–367 still gate official running. Confirm promotional uploads, route retention and session ownership.
- lib/features/nutrition/presentation/screens/nutrition_capture_result_screen.dart:1188–1206 returns before saveMealBatch for the custom callback. Do not assume common meal identity. lib/features/challenges/domain/models/official_challenge_models.dart:591, lib/features/rewards/widgets/universal_reward_claim_dialog.dart:202 and lib/features/commerce/data/repositories/commerce_repository.dart:494–506 differ on Silver conversion. Confirm units, canonical ledger, independent caps, selfie eligibility, sponsored discounts and reversals.
- Unresolved decisions include own versus brand profile navigation, membership mapping, audience defaults, catalogue version, release flags, widget scope and partner policies. Read 03 and 09 for original questions. Recheck 19 for incomplete paths and race tests.
- Next authorized planning milestone is a separate read-only backend and admin review when requested, followed by consolidation. No implementation, app source changes, deployment or database activity in this phase.

## Revision 6 | Founder decisions on items 1-4

**Product decisions, not implementation evidence.** This entry supersedes earlier recommendations where they differ. The original source findings and risk ratings remain valid for the audited snapshot. Implementation remains closed. Only read-only comparison with existing endpoint declarations is in scope for technical follow-up.

### 1. Rewards, denomination and sponsorship

- Admin centrally configures both rates. Current values are **1,000 Silver Coins per Gold Coin** and **₹1 redemption value per Gold Coin**. Both can change.
- Verify historical balances and the units used in existing records before changing conversion logic. The conflicting Flutter rates remain an unresolved implementation risk.
- XP stays independent of redeemable currency. A sponsored reward may carry an expiry date. Without a date, it has no time-based expiry.

### 2. Meal logging and challenge eligibility

- Standalone KliK meals automatically count toward eligible enrolled challenges. A challenge meal automatically appears in KliK history. One meal can contribute to multiple eligible challenges.
- Both views share one meal record. Edits update both views without duplicate rewards. Extra meals beyond the completion requirement can earn rewards within configured limits. Challenge configuration determines whether an unposted selfie qualifies.
- Deleting a rewarded meal triggers eligibility reassessment and reversal of invalid rewards. Keep the associated challenge selfie locked against deletion while the challenge is active. After completion, allow archiving and subsequent deletion.

### 3. Running and media privacy

- Keep original GPS coordinates, running history and unshared summaries private. Apply privacy zones to shared routes. Keep meal photos private by default and medical reports strictly private. Reuse one authorized media asset across eligible surfaces.
- **Working interpretation pending confirmation:** challenge selfie visibility follows the account's private/public rules. Uploading for challenge evidence alone does not authorize automatic feed publication. Reward eligibility, archive state and visibility are separate decisions.

### 4. Membership, profile and navigation

| Appearance or profile | Qualification | Benefits and policy |
|---|---|---|
| White | Default account | Starting state |
| Silver | Free, explicitly claimed by the user | Requires user action |
| Brushed Silver-Gold | Free, earned by completing assigned tasks | Earned free status |
| Black-Purple-Gold | Paid | Admin sets price and benefits. Includes all AI access and enhanced Gold Coin rewards compared with free-tier Silver rewards. |
| Black-Gold | Earned by paid members who complete assigned tasks | Requires paid status and task completion |
| Verified brand | Exclusive partner brands only for now | Separate partner profile |

Discover is the landing page and occupies the second visible navigation position. The Profile tab opens the signed-in user's own profile. These visual descriptions do not establish internal tier codes or numeric route indices.

### Remaining decisions and verification

- Confirm whether sponsored discounts can combine with wallet redemption, how caps apply across challenges and whether each eligible challenge pays independently.
- Clarify selfie retention when linked challenges end on different dates, when a user quits, and whether archiving is mandatory before deletion. Confirm how account privacy changes affect previously shared selfies.
- Clarify automatic upload of previously saved promotional runs, GPS retention and eligibility of runs recorded outside challenges.
- Confirm existing-member migration, paid membership lapse rules, catalogue variant and partner-specific returns.
- **Item 5 remains open.** The proposed release sequence and launch scope have not been approved.


## Revision 7 | 15 December 2026 | Endpoint declaration reconciliation

Read [21](21_cross_repository_api_mapping.md) and use [22](22_api_contract_reconciliation.csv) as the single cross-repository contract registry. 15 and 18 remain historical evidence. Revision 6 product decisions stand. This supersedes the earlier pending endpoint comparison only for the static declarations covered.

Flutter aws-production-migration cafa427ecc609de739ee10ba3010250b0ec1a9e8 retained the same 20 modified and three untracked non-doc files. Gateway local-testing 6d4a6630ec161ef9bab9c22e124548d4839e5d92 was clean. Paths and evidence are in 21. The untracked running client matters for reproduction.

371 observations yielded 296 normalized client operations and 36 unresolved sites. Four running contracts align statically, 260 client operations are partial, eight have contract differences and 24 remain unverified. No endpoint is confirmed missing. Returns have a strict request mismatch. Verify diary client identity, optional check-in parameters, four admin bug report paths and fallback story editing. Existing official configuration, currency policy, commerce media and offer contracts should be reconciled before proposing new services.

Keep the founder decisions and open questions in 21. No live API calls, source edits, tests, database access, deployments or detailed architecture audit. Implementation remains closed.

## Revision 8 | 15 December 2026 | Figma asset validation & integration readiness

- **Export staging:** `C:\Project\HealthTribe\Figma_Asset_Export` (`export_report.json`, `integration_manifest.json`). **310 downloaded, 6 failed** across 212 manifest nodes (104 `ARTWORK_CANDIDATE`, 102 `DESIGN_REFERENCE_ONLY`, 6 `REVIEW_COMPOSITE_ONLY`).
- **Repository backup status:** **NOT CONFIRMED.** `Health-Tribe-App` is on `aws-production-migration` (`cafa427`) with 20 modified files and 3 untracked non-doc files; no confirmed backup folder or backup branch exists yet. Do not integrate assets into `assets/` until backup is verified.
- **SVG & raster validation (98 downloaded SVGs):**
  - `86` `VALID_FLUTTER_SVG` (clean XML, `viewBox` present, no `<filter>`/`<script>`/`<foreignObject>`/`<image>`).
  - `9` `VALID_SVG_VERIFY_MASKS_OR_REFS` (`6` `mascot_snap` variants with `<mask>`; `icon_brain__11159_27178.svg`, `timeline_picture_icon__12031_4260.svg`, `timeline_photo_icon__12031_4269.svg` with `<mask>` + `<use>`).
  - `3` `RASTER_IN_SVG_CONTAINER` (`membership_silver_health__12284_12222.svg`, `membership_silver_challenge__12284_12230.svg`, `membership_silver_reward__12284_12242.svg` contain embedded `<image>` + `<pattern>` + `<use>`); use their `RASTER_SOURCE` 2x PNGs instead.
- **6 failed SVG exports (2x PNGs succeeded for all 6):**
  - `7668:29485` (`mascot.community`), `12004:4955` (`icon.run`), `12284:24817`/`24830`/`24843` (`widget.meal.variant{1..3}.accessory`, whose PNGs are byte-identical `e05c9fcd700b...`) returned `Figma returned null for this node`.
  - `12284:12125` (`membership.silver.coin`) failed with `Active SVG content requires review`.
- **SHA-256 duplicates & Flutter repo comparison:**
  - `14` duplicate hash groups (`7` SVG groups, `7` PNG groups) identified in staging; `10` canonical duplicate entries flagged in `integration_manifest.json`.
  - `1` exact SHA-256 match with existing `assets/` (`icons/icon_attachment__11109_25488.svg` == `assets/images/klikl_copy_link.svg`).
  - Existing `assets/animations/` retains `18` animation files (`.lottie`, `.json`, `.gif`); Figma REST export does not export Lottie/GIF animations.
- **Readiness:** Staging validation and `integration_manifest.json` are complete; **integration into `Health-Tribe-App/assets/` is gated on confirmed repo backup** and canonical selection for duplicate/masked/failed-SVG items.

## Revision 9 | 15 December 2026 | Mandatory SVG-first asset format policy

- **Policy enforced in `integration_manifest.json` (schema v2) and `asset_format_audit.json`/`.csv`:**
  - **209 of 212 staging PNGs blocked from Flutter import:** `108` `EXCLUDE_REFERENCE` (excluded from `pubspec.yaml` and runtime), `86` clean-SVG PNGs (`77` `IMPORT_SVG_IF_IN_SCOPE`, `8` `DEDUPLICATE_ALIAS`, `1` `REUSE_EXISTING_SVG` for `icon.attachment`), `9` mask/ref SVG PNGs (`TEST_FLUTTER_SVG_RENDER` in `flutter_svg` first; transform SVG if needed, no auto-PNG), and `6` failed-SVG fallback PNGs (`1` `REUSE_EXISTING_SVG` for `icon.run` -> `assets/images/run.svg`/`run1.svg`; `5` `DEFER_FAILED_SVG`).
  - **3 `DEFER_OUT_OF_SCOPE_RASTER`:** `membership_silver_{health,challenge,reward}` remain PNG in staging only; excluded from GPS implementation.
  - **Existing repo assets preserved:** All `239` existing files (including `18` animations in `assets/animations/` and `8` legacy PNGs in `assets/images/`) remain untouched until references are audited.
  - **Code & native widgets:** Cards, progress bars, gradients, timelines, and dynamic text must be rendered in code; native platform PNG renditions are generated from canonical SVGs only where Android AppWidget / iOS WidgetKit requires them.
  - **Integration gate:** Repo backup remains unconfirmed; no assets imported into `Health-Tribe-App/assets/` yet.

## Revision 10 | 15 December 2026 | GPS backup, SVG integration & non-disruptive optimisations (Phases A–E)

- **Phase A (Backup verified):** Full sibling backup created at `C:\Project\HealthTribe\Health-Tribe-App-backup-20261215_105544` (`21,006` files, `6,470,117,902` bytes, 100% SHA-256 verified; `running_repository.dart` SHA-256 `42c410acbd7b046bb632bb37834b666eb57240cbebfa5d34616b11b8264659bb`). Git baseline: `aws-production-migration` @ `cafa427ecc609de739ee10ba3010250b0ec1a9e8`.
- **Phase B (Scoped SVG integration):** Added `assets/images/figma/characters/running/mascot_run_kettlebell__12284_25518.svg` (`20,066` B) and `mascot_run_monster__12284_25476.svg` (`19,156` B), registered `assets/images/figma/characters/running/` in `pubspec.yaml`, and verified `flutter_svg` rendering in tests. Preserved `run_your_way_mascot.png` and all `assets/animations/`.
- **Phase C (Non-disruptive optimisations):**
  - `run_tracking_page.dart`: Isolated 1s timer ticks to `_elapsedNotifier` (`ValueListenableBuilder<Duration>`) and scoped `ListenableBuilder`s to status/map, distance, and pace/accuracy panels; `_update()` only calls `setState` on rare `_clearedZone` / `_arrived` transitions.
  - `run_route_preview.dart`: Added `RunRouteCache` to cache projected `Path` segments, start/end offsets, and bounds keyed by `(legCount, pointCount, first, last, size, center, pan, zoom)` and wrapped `RunRoutePreview` / `LiveRunMap` in `RepaintBoundary`.
  - `run_tracker.dart`: Removed redundant `notifyListeners()` on routine `checkpoint()` completion (now notifies only when `checkpointFailed` state changes). GPS sampling, accuracy/speed/drift filters, and checkpoint frequency remain unchanged.
- **Phase D & E (Running UI & metrics):**
  - Added `showMapGeography` toggle (`Line only` / `Show map`) in `RunTrackingPage` and `_RunSharePage`, plus `LocalChallengeHero` SVG support (`challenge_shared_widgets.dart`) and `runMonsterSvg` in `_RunSharePage`.
  - Displayed `Average pace` and `Avg. stride (unavailable)` (`—`) on `RunTrackingPage`. **Dependency recorded:** session-scoped step count / cadence from `pedometer` or Health Connect / HealthKit is required before computing stride (`distance / steps` vs full stride `2 * distance / steps`).
- **Verification:** `flutter test test/run_challenge_test.dart` passed **21/21** (`16` existing + `5` new regression tests). Physical-device GPS and battery tests remain a separate release requirement.

## Revision 11 | 15 December 2026 | Step 3A Running UI/UX & Figma Gap Audit

- **Read-only UI/UX audit completed** (no Flutter, GPS, backend, or admin code modified).
- **Documents created (`docs/app_upgrade/56`–`62`):**
  - `56_running_ui_screen_inventory.csv` (50 targets `RS-01`..`RS-50`)
  - `57_running_ui_navigation_and_user_journey.md`
  - `58_running_design_system_and_components.md`
  - `59_running_figma_flutter_gap_analysis.md`
  - `60_running_ui_state_matrix.csv` (29 UI/GPS/sync/privacy states)
  - `61_running_ui_implementation_plan.md` (Groups 1–5)
  - `62_running_ui_audit_executive_report.md`
- **Connected Android check (`24116RNC1I`, Android 16, `720×1640`):** Captured Discover tab showing `Run your way` (`10 days`, `1 m` dev goal) and floating bottom-nav overlap; remaining in-run screens `NOT_VERIFIED_ON_DEVICE (founder interaction required)`.
- **Recommended first UI implementation phase:** **Group 2 (Live Tracking UX) + Group 3 (Completion, Recovery & Sync Status)** — backend-independent (Class A), awaiting founder design decisions and approval.


## Revision 11 | 15 December 2026 | Phase 1: Baseline Protection & Offline Synchronization

- **Baseline & Snapshot:** `aws-production-migration` @ `7a8a543482bebb69d239fd08c7a3446ab9921ac8` (clean working tree) backed up to `C:\Project\HealthTribe\_backups\Health-Tribe-App_phase1_baseline_20261215` (`1,163` files SHA-256 verified, `2` sensitive files excluded).
- **Offline Sync Coordinator:** Added `ConnectivityMonitor` (`lib/core/network/connectivity_monitor.dart` + Android `ConnectivityManager.NetworkCallback` in `MainActivity.kt` + iOS `NWPathMonitor` in `AppDelegate.swift`) and `RunningSyncCoordinator` (`lib/features/challenges/providers/running_sync_coordinator.dart`) wired into `AuthController`, `MyApp` (`AppLifecycleState.resumed`), `RunTrackingPage`, and `RunChallengePage`.
- **Queue & Persistence:** Extended `RunChallengeStore` (`running_v1` backward-compatible metadata) and `RunningQueue` (payload bounds `2..20,000`, transient/auth/409/permanent error classification, exponential backoff with jitter, 409 `/history` reconciliation, session/epoch isolation).
- **Verification:** `flutter analyze --no-pub` clean on all 9 modified/created Dart files; `36/36` running/sync/widget tests passed; `15/15` session isolation & reactive owner tests passed (`--dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://127.0.0.1:8000`); `flutter build apk --debug --no-pub` succeeded. Physical-device Android/iOS GPS & offline tests remain `DEVICE_VERIFICATION_PENDING`.
- **Docs:** Created `23_running_architecture_and_baseline.md`, `24_running_offline_sync_implementation.md`, `25_running_scenario_test_matrix.csv`, `26_running_backend_contract_verification.md`, and `27_running_phase_1_completion_report.md`; updated `22_api_contract_reconciliation.csv`.

## Revision 12 | 15 December 2026 | Phase 1A: Offline Synchronization Hardening

- **Pre-Hardening Snapshot:** `C:\Project\HealthTribe\_backups\Health-Tribe-App_phase1a_baseline_20261215` (`1,171` files SHA-256 verified, `2` sensitive paths excluded).
- **Defects Corrected (`28_running_phase_1a_hardening_audit.md`):**
  - **P0-1 & P0-2 (HTTP 409 & Pagination):** `_tryReconcileConflict` checks `detail(knownServerId)` first, then paginates `/history` (`limit=100`, up to 20 pages, repeated-page detection); transient/auth errors remain retryable (`reconcileTransient` / `reconcileIncomplete` / `authRequired`) instead of `permanentConflict`.
  - **P0-3 & P0-4 (Account Switch & Same-Account Re-Login):** `RunningSyncCoordinator` tracks `_inFlightEpoch` and clears `_inFlight` on `setAuthState`; `RunningQueue._busyOwners` yields stale logged-out locks immediately.
  - **P0-5 & P0-6 (Lost Ack & Validation Pending):** `validation_status == 'PENDING'` polls `detail(serverId)` without re-uploading full GPS payloads.
  - **P1-1 & P1-2 (Corrupt Record & 7-Day/UI):** Per-session `store.restore` isolation (`corruptLocalRecord`), `permanentTooOld` classification on 7-day `HTTP 422`, and `canManualRetry = false` on permanent failures.
- **Verification:** `flutter analyze --no-pub` (`0` issues on 9 files), `41/41` running/sync/widget tests passed, `15/15` session isolation tests passed, Android debug APK built. Physical-device GPS & iOS verification remain `DEVICE_VERIFICATION_PENDING`.
- **Docs:** Created `28_running_phase_1a_hardening_audit.md` and `29_running_phase_1a_completion_report.md`; updated `25_running_scenario_test_matrix.csv`.

## Revision 13 | 15 December 2026 | Step 2: GPS Accuracy, Background Recording & Diagnostics

- **Step 2 Snapshot:** `C:\Project\HealthTribe\_backups\Health-Tribe-App_step2_baseline_20261215` (`1,173` files SHA-256 verified, `2` sensitive paths excluded).
- **Fixes & Diagnostics:** Resolved `RunTracker._lost()` + `finish()` transition race via `_pausing` future (`run_tracker.dart`), guarded `< 0.3 m/s` current pace display (`run_tracking_page.dart`), and added privacy-safe `RunDiagnostics` aggregate counters (`run_tracker.dart`).
- **Verification:** `flutter analyze --no-pub` (`0` issues on Step 2 files), `46/46` GPS/sync/running/widget tests passed, `15/15` session isolation tests passed (`61/61` total targeted), Android debug APK built. Physical-device outdoor tests (`PHY-01..PHY-12`) and iOS build remain `DEVICE_VERIFICATION_PENDING`.
- **Docs:** Fixed duplicate `SCN-E03` -> `SCN-E04` in `25_running_scenario_test_matrix.csv`; created `30_running_gps_architecture_and_accuracy_audit.md`, `31_running_background_and_lifecycle_verification.md`, `32_running_gps_automated_test_matrix.csv`, `33_running_physical_device_test_plan.md`, `34_running_physical_device_results.csv`, and `35_running_step_2_completion_report.md`.

## Revision 14 | 15 December 2026 | Step 2A: Security, Reliability, Data Integrity & 130-Scenario Matrix

- **Step 2A Snapshot:** `C:\Project\HealthTribe\_backups\Health-Tribe-App_step2a_baseline_20261215` (`1,180` files SHA-256 verified, `2` sensitive paths excluded).
- **P0 Auth & Session Isolation Fix:**
  - `lib/core/network/auth_interceptor.dart`: Bound `onRequest` to `vault.sessionEpoch` and `tokens.userId` (`_authSessionEpoch`, `_authUserId`); `onError` verifies epoch and user match before refreshing, replaying, or invoking `onAuthFailure`.
  - `lib/core/storage/token_vault.dart`: Guarded `refreshTokens()` 401/403 `clear()` and transient cooldown `_cache` updates with `_sessionEpoch == startEpoch`; exposed `sessionEpoch` for `AuthInterceptor`.
- **Automated Tests & CSVs:** Added `running_auth_session_isolation_test.dart`, `running_distance_and_pace_test.dart`, `running_performance_and_lifecycle_test.dart`, and `running_storage_integrity_test.dart`. Fixed `32_running_gps_automated_test_matrix.csv` quoting, expanded `34_running_physical_device_results.csv` to 24 platform-specific rows (12 Android + 12 iOS), and created `39_running_step_2a_test_matrix.csv` (130 individual scenarios); all 4 CSVs validated with Python `csv.reader` (`malformed=0, dup_ids=0`).
- **Verification:** `flutter analyze --no-pub` (`0` issues on 8 Step 2A files), `56/56` running/auth/GPS/sync/widget tests passed, `15/15` shared session isolation tests passed (`71/71` total), Android debug APK built.
- **Docs:** Created `36`–`41` under `docs/app_upgrade/`. Status: `STEP_2A_COMPLETE_READY_FOR_STEP_2B`.

## Revision 15 | 15 December 2026 | Step 2A.1: Final Engineering Corrections & Evidence Verification

- **Step 2A.1 Snapshot:** `C:\Project\HealthTribe\_backups\Health-Tribe-App_step2a1_baseline_20261215` (`1,190` files SHA-256 verified, `2` sensitive paths excluded).
- **P0 Auth Rejection Fix:** Added `_lastRejectedEpoch` + `consumeRejectedEpoch(int epoch)` on `TokenVault` and updated `AuthInterceptor.onRequest`/`onError` so legitimate 401/403 refresh rejections invoke `onAuthFailure('REFRESH_REJECTED')` exactly once while still blocking stale cross-account replays/logouts.
- **Monotonic Clock & Storage Fault Injection:** Added injectable `monotonicNow` to `RunTracker` and `boxOpener`/`prefsOpener` to `RunChallengeStore`. Verified `_FaultyBox` storage failures + retry recovery (`STORE-02..19`), 2 km + 5m pause + 3 km active duration (`25m`, `5:00 /km`, `12 km/h`), and real `RunChallengeStore.record()` + `RunSubmission.complete` measurements (`44_running_performance_measurements.csv`).
- **130-Scenario Reconciliation:** Reconciled `39_running_step_2a_test_matrix.csv` honestly: `118` `AUTOMATED_TEST_VERIFIED`, `10` `PARTIALLY_VERIFIED`, `2` `DEVICE_VERIFICATION_PENDING` (`130/130` documented).
- **Verification:** `flutter analyze --no-pub` (`0` issues on 10 files), `60/60` running/auth/GPS/sync/storage/perf/widget tests passed, `15/15` shared session isolation tests passed (`75/75` total), Android debug APK built.
- **Docs:** Created `42`–`45` under `docs/app_upgrade/`. Status: `STEP_2A1_COMPLETE_READY_FOR_ANDROID_PHYSICAL_TESTING`.


## Revision 16 | 15 December 2026 | Step 3B.1: Running UI Implementation (Group 2 & Group 3)

- **Baseline Backup:** `C:\Project\HealthTribe\_backups\Health-Tribe-App_step3b1_baseline_20261215_155432` (`3,762` files).
- **Group 2 Implemented:**
  - `_ReadyPage` & `_RunPermissionPage` (`run_challenge_page.dart`): Semantic GPS readiness banner, `RunRoutePreview` (`11808:2537`), offline readiness, recovery summary, and `_PrecisionDiagramPainter` (`11808:2541`).
  - `RunCountdownView` (`run_countdown_overlay.dart`): 3-2-1-GO countdown with `Skip countdown` and `Cancel` (single `RunTracker` initialization).
  - `RunTrackingPage` (`run_tracking_page.dart`): Figma `11808:2545` hero `ELAPSED TIME` (`tabularFigures` + `ValueListenableBuilder`), 2×2 metrics (`Distance`, `Average pace`, `Current pace`, `Average speed`), compact `GPS ± m` pill, hidden unavailable `Avg. stride`, offline persistence banner, distinct paused banner, **Pocket lock** (700ms hold-to-unlock), and **End run** confirmation (`Save & Finish`, `Resume Running`, `Discard Run` + second destructive confirmation).
- **Group 3 Implemented:**
  - `RunSyncStatusCard` (`run_sync_status_card.dart`) & `_RunSharePage` (`run_challenge_page.dart`): Separated `Saved on device`, sync states (`Waiting for internet`, `Synchronizing…`, `Synchronization failed` + `Retry sync`, `Synchronization successful`), and server validation states (`Server validation pending`, `Activity accepted`, `Activity rejected`), with zero unconfirmed rewards.
  - `RunDraftRecoveryCard` (`run_challenge_ui.dart` & `run_challenge_page.dart`): Interrupted draft distance/duration with `Resume Run`, `Finish & Save`, and `Discard` (destructive confirmation).
- **Verification:** `dart format` clean; `flutter analyze --no-pub` (`0` issues on 7 files); **59/59** tests passed across 8 running/GPS/sync/auth/storage/perf/UI suites; golden previews generated in `test/goldens/step3b1/`.
- **Docs:** Created `63_running_step3b1_group2_group3_completion_report.md`. Status: `STEP_3B1_COMPLETE_READY_FOR_FOUNDER_MANUAL_TESTING`.


## Revision 16 | 15 December 2026 | Step 3B.1: Running UI Implementation (Group 2 & Group 3)

- **Baseline Backup:** `C:\Project\HealthTribe\_backups\Health-Tribe-App_step3b1_baseline_20261215_155432` (`3,762` files).
- **Group 2 Implemented:**
  - `_ReadyPage` & `_RunPermissionPage` (`run_challenge_page.dart`): Semantic GPS readiness banner, `RunRoutePreview` (`11808:2537`), offline readiness, recovery summary, and `_PrecisionDiagramPainter` (`11808:2541`).
  - `RunCountdownView` (`run_countdown_overlay.dart`): 3-2-1-GO countdown with `Skip countdown` and `Cancel` (single `RunTracker` initialization).
  - `RunTrackingPage` (`run_tracking_page.dart`): Figma `11808:2545` hero `ELAPSED TIME` (`tabularFigures` + `ValueListenableBuilder`), 2×2 metrics (`Distance`, `Average pace`, `Current pace`, `Average speed`), compact `GPS ± m` pill, hidden unavailable `Avg. stride`, offline persistence banner, distinct paused banner, **Pocket lock** (700ms hold-to-unlock), and **End run** confirmation (`Save & Finish`, `Resume Running`, `Discard Run` + second destructive confirmation).
- **Group 3 Implemented:**
  - `RunSyncStatusCard` (`run_sync_status_card.dart`) & `_RunSharePage` (`run_challenge_page.dart`): Separated `Saved on device`, sync states (`Waiting for internet`, `Synchronizing…`, `Synchronization failed` + `Retry sync`, `Synchronization successful`), and server validation states (`Server validation pending`, `Activity accepted`, `Activity rejected`), with zero unconfirmed rewards.
  - `RunDraftRecoveryCard` (`run_challenge_ui.dart` & `run_challenge_page.dart`): Interrupted draft distance/duration with `Resume Run`, `Finish & Save`, and `Discard` (destructive confirmation).
- **Verification:** `dart format` clean; `flutter analyze --no-pub` (`0` issues on 7 files); **59/59** tests passed across 8 running/GPS/sync/auth/storage/perf/UI suites; golden previews generated in `test/goldens/step3b1/`.
- **Docs:** Created `63_running_step3b1_group2_group3_completion_report.md`. Status: `STEP_3B1_COMPLETE_READY_FOR_FOUNDER_MANUAL_TESTING`.


## Revision 17 | 15 December 2026 | Step 3B.3 & 3B.5: Posting Fix, Selfie Experience & R01 Figma Completion

- **Baseline Backup:** `C:\Project\HealthTribe\_backups\Health-Tribe-App_step3b3_3b5_baseline_20261215_163120`.
- **Posting Root Cause & Fix (`story_service.dart`, `run_challenge_page.dart`, `run_post_flow.dart`):** Fixed unbounded `http.Response.fromStream` timeout (`25s` responseTimeout + `45s` sendTimeout), added `x-user-id` header, added trailing slash to `api/stories/`, gated `challenge_id` to valid UUIDs, and replaced generic `Posting…` with `RunPostProgressCard` (stages, real byte progress, `Cancel`, `Retry Posting`, `Save and Exit`).
- **Selfie & Independent Privacy (`run_post_flow.dart`, `run_challenge_page.dart`):** Added `RunSelfiePromptSheet`, front-camera `CameraDevice.front`, 5 independent `RunShareOption` choices (allowing selfie without route), and `RunPostPreviewCard`.
- **R01 Figma Completion (`run_r01_widgets.dart`, `run_challenge_page.dart`):** Implemented `RunOverviewHero`, inline-expandable `RunProductOfferCard` (hiding unconfirmed financial offers in production), `RunChallengeStatusCard`, and multi-run day history (`_openHistory`). Maintained `runChallengeGoalMeters = 1` (`1 m`) for initial testing.
- **Verification:** `flutter analyze --no-pub` (`0` issues), **68/68** tests passed across 9 suites, golden previews in `test/goldens/step3b3/`, debug APK built. Status: `STEP_3B3_3B5_COMPLETE_READY_FOR_FOUNDER_TESTING`.


## Revision 18 | 15 December 2026 | Phase W1: Dynamic Running & KliK Meal Widgets Audit

- **Read-only architecture & Figma audit completed** (no Flutter, Android, iOS, or backend source code modified).
- **Key Findings:**
  - `RunYourWayWidget` & `KlikMealWidget` are Android-only (`iOS` excluded), use single shared keys (`run_your_way_widget_v1` / `klik_meal_widget_v1`), and write `days.length` into `'distance'`.
  - `ChallengeWidgetConfig` hardcodes `'Unlock Rs 500'`, `'You got this !'`, and blue `0xFF326FCE` for `local_run_your_way`.
  - `ChallengeStreakWidget.swift` hardcodes `"3/15 km"` and `"Unlock Rs 500"`; `HealthTribeNutritionWidget.swift` only supports `[.systemSmall]` (`.systemMedium` missing).
  - `stepWidgetBindingProvider` (`step_challenge_widget.dart:84-90`) classifies combined `RUNNING_DISTANCE` + `NUTRITION_DIARY` challenges as meal-only.
  - Figma widget PNGs contain placeholder defects (`3.2 km done` / `11.7 km left to 15 km` on Meal widget `12004:4890`, `3/7 days` vs `6/10 days` on `12004:4827`, purple/blue backgrounds on `12284:22550`/`22607`).
- **Docs Created (`69`–`78`):** `69_widget_existing_architecture_audit.md`, `70_widget_figma_asset_inventory.csv`, `71_widget_running_meal_state_matrix.csv`, `72_dynamic_widget_configuration_specification.md`, `73_widget_android_ios_capability_matrix.csv`, `74_widget_admin_backend_developer_handover.md`, `75_widget_flutter_implementation_plan.md`, `76_widget_w1_executive_report.md`, `77_widget_motivational_content_library.csv`, `78_widget_four_layout_design_specification.md`. Status: `PHASE_W1_COMPLETE_AWAITING_FOUNDER_REVIEW_FOR_W2`.


## Revision 19 | 15 December 2026 | Phase W2.1 & W2.2: Dynamic Running & KliK Meal Widgets

- **Baseline Backup:** `C:\Project\HealthTribe\_backups\Health-Tribe-App_widget_w2_baseline_20261215_171010` (`3,791` files + `_sha256_manifest.txt`).
- **W2.1 Shared Flutter Architecture:** Added `WidgetMotivationalEngine` (`widget_motivational_engine.dart`) and `DynamicWidgetSnapshot` (`schemaVersion = 2`, `dynamic_widget_snapshot.dart`), `WidgetInstanceRegistry` (`run_your_way_widget.dart`), updated `KlikMealWidget`, `ChallengeWidgetConfig` (removed `'Unlock Rs 500'`, `'You got this !'`, and blue fallback), and `step_challenge_widget.dart` (`widgetActivityPreferenceProvider` for combined challenges).
- **W2.2 Android Native UI:** Updated `RunYourWayWidgetProvider.kt` (per-`appWidgetId` `widget_instance_<id>_v2` lookup, `onDeleted` cleanup, `>= 220dp` responsive switch, genuine `streakDays > 0` flame gating), `run_your_way_widget_{compact,wide}.xml`, `run_your_way_widget_background.xml` (`#05A64B`), `klik_meal_widget_background.xml` (`#34E8C4` → `#B8F7E8`), `klik_meal_widget_progress.xml` (`#F97316`), and installed `klik_meal_widget_mascot.png`.
- **Verification:** `flutter analyze --no-pub` (`0` issues on 7 files), **94/94** tests passed across 13 suites (`77` Running/W2 + `17` Steps/Meal), Android debug APK built. iOS W2.3 untouched (`IOS_IMPLEMENTATION_PENDING`). Status: `PHASE_W2_1_W2_2_COMPLETE_READY_FOR_ANDROID_TESTING`.


## Revision 20 | 16 December 2026 | KliK Your Meal Flutter API Integration

- **Grouped Meal Save & Models (`nutrition_model.dart`, `nutrition_service.dart`, `official_challenge_models.dart`):** Added `quantity`/`unit` persistence and strict `toGroupedMealItemJson()` (matching `MealItem` `extra="forbid"`), `NutritionMealReceipt` / `NutritionMealChallengeSlot` / `NutritionMealRewardClaim` / `NutritionMealTotals` / `NutritionMealHistoryPage`, `formatKlikReward` (1,000 Silver = 1 Gold + independent XP), `OfficialChallengeDayProgress.meals`, and `NutritionService` grouped meal CRUD, `PUT /meals/{id}/selfie`, `POST /meals/{id}/post`, `GET /meal-activity/{your-activity,following}`, and `SyncQueueStore` (`nutrition_meal`) idempotent replay + permanent 409/422/403 removal.
- **Unified Capture & Refresh (`full_camera_screen.dart`, `nutrition_capture_result_screen.dart`, `meal_mutation_refresh.dart`, `nutritionpage.dart`, `meal_share_sheet.dart`, `meal_logged_reward_sheet.dart`):** Replaced local `saveChallengeMeal` bypass and hardcoded `50 TP` / `5 coins` rewards with unified `POST /api/nutrition/meals` using stable UUID `client_key` and rerun `inference_id`, persisted edited portions/items, handled pending sync + retry, and refreshed diary (`diaryRevision`), official challenge progress/rewards, wallet, and XP (`refreshAfterConfirmedMealMutation`) after confirmed mutations.
- **KliK Challenge, Selfie, Post & Feeds (`local_meal_challenge_page.dart`, `challenge_offer_summary_card.dart`, `klik_meal_widget.dart`):** Bound `LocalMealChallengePage` to `officialChallengesProvider` (dynamic duration, configured slots, server `day.meals`, authenticated media via `AuthenticatedCachedImage`), removed `LocalMealChallengeStore` demo/cashback logic from the journey, integrated private selfie upload/retake, explicit `POST /meals/{id}/post` with duplicate-submit guard, Previous Meals collage, Following / Your Activity paginated feeds, and `KlikMealWidget.updateFromOfficialProgress`.
- **Verification:** `flutter analyze --no-pub` (`0` issues on 12 modified/created files), **46/46** targeted tests passed (`klik_meal_api_integration_test.dart`, `local_meal_challenge_test.dart`, `klik_challenge_integration_test.dart`, `meal_logging_share_rewards_test.dart`, `run_challenge_test.dart`, `running_meal_widget_w2_test.dart`). Running functionality unaffected. Live device camera/E2E against running FastAPI server remains pending.