# Health Tribe Admin Panel (`aws_frontend/learn-hub`) — Implementation Memory

## 1. Repository & Stack
- **Active Frontend Repo**: `C:\aws_Local_testing\aws_frontend\learn-hub` (baseline commit `67de208`, Vite + React 18 + TypeScript + Tailwind + shadcn/ui + React Query + `@dnd-kit`).
- **Backend Reference**: `C:\aws_Local_testing\backend` (`routers/admin_discovery.py`, `schemas/discovery.py`, `services/discovery_admin.py`, `repositories/discovery.py`).
- **Auth & HTTP Client**: `src/lib/api-client.ts` (`api.get/post/put/patch/delete` + `ApiError(status, message)` with automatic JWT refresh).

## 2. Dynamic Discovery Management Decisions
- **Source of Truth**: `GET /api/admin/discovery/registry` drives `content_types`, `selection_modes`, `item_actions`, `max_rule_depth`, `max_conditions`, `runtime_ready`, `activation_blocked_reason`, `fields_by_content_type`, and `sort_fields_by_content_type`.
- **Optimistic Concurrency**: Every filter mutation (`PATCH`, `DELETE`, `activate`, `deactivate`, `reorder`, and item CRUD) sends `expected_version`. The UI synchronizes the latest `version` from every successful response and preserves unsaved form edits on HTTP `409` conflicts, offering explicit reload/retry without silent overwrite.
- **Reordering**: `PUT /api/admin/discovery/filters/reorder` always submits all non-deleted filters with their current `expected_version` values.
- **Activation Gate**: UI respects `registry.runtime_ready` and disables/explains activation when `runtime_ready === false` (`activation_blocked_reason`).
- **Selection Mode Safety**: Switching `selection_mode` (e.g. `AUTOMATIC` -> `MANUAL`) in the form never silently discards existing `rules_json` or curated mappings; when saving `MANUAL`, `rules_json: {}` is sent per contract while keeping local draft rules/warnings visible until saved. Similarly, `RuleBuilder` and `SortConfigEditor` validate against the active `content_type` in `registry` without erasing draft state on mode/type switches, and `AUTOMATIC` filters disable `INCLUDE`/`PIN` actions in `CuratedItemsPanel` while preserving existing items.
- **Entity Search Reuse**: `CuratedItemsPanel` searches `PROFILE` via `learnHubAdmin.users.list()` (`/api/learnhub-admin/users`), `CHALLENGE` via `challengesService.listOfficialAdminChallenges()` (`/api/challenges-v2/admin/instances`), and `STORY` via `discoveryService.previewDraft()` (`/api/admin/discovery/filters/preview`), plus direct UUID entry.
- **Pin Ordering**: Swapping adjacent `PIN` items chains `updateFilterItem` through a temporary non-colliding `pin_order` (`maxPin + 1`) while propagating `filter_version` at each step to satisfy `UNIQUE (filter_id, pin_order)`.

- **Preview & Audit**: `FilterPreviewPanel` handles both draft (`POST /filters/preview`) and saved (`POST /filters/{id}/preview`) paginated previews with content-type-specific cards (`PROFILE`, `STORY`, `CHALLENGE`) and client-side rule/sort validation. `AuditHistoryPanel` provides filter-scoped, offset-paginated audit logs (`GET /audit`) with expandable `old_values`/`new_values` diffs.
- **Partial Pin Swap & Story Pagination**: `CuratedItemsPanel` propagates `filter_version` after each step of a multi-step `PIN` swap and reloads persisted filter + items on mid-flight failures (`409` or network/validation errors). `searchEntitiesPaginated` supports paginated `STORY` browsing (`page`, `limit=50`, `hasMore`) via `/api/admin/discovery/filters/preview` within existing privacy/expiry rules.

## 3. Phase Status & Verification

### Phase A — Foundation (Completed 2026-12-03)
- **Files Created/Modified**:
  - `src/services/discovery.ts`: TypeScript models and `discoveryService` covering all 16 `/api/admin/discovery/*` endpoints via `src/lib/api-client.ts`.
  - `src/components/admin/DiscoveryManager.tsx`: Registry-driven filter dashboard, create/view/edit modal, soft-delete confirmation (`expected_version`), activate/deactivate controls (respecting `runtime_ready` and `activation_blocked_reason`), full-set non-deleted reordering (`PUT /filters/reorder`), and `409 Conflict` handling preserving unsaved form edits and draft reorder state.
  - `src/pages/Admin.tsx`: Added `"discovery"` tab (`Compass` icon) rendering `<DiscoveryManager />`.
  - `src/test/discovery-phase-a.test.tsx`: 3 Vitest tests covering `runtime_ready=false` gating, `409` conflict preservation + version sync, and full-set reorder payload.
  - `memory.md`: Created and updated.
- **Verification Results**:
  - `npx tsc --noEmit`: **PASS** (0 errors).
  - `npm test` (`vitest run`): **PASS** — 3 test files, 20/20 tests passed (including 3/3 in `discovery-phase-a.test.tsx`).
  - `npm run build` (`vite build`): **PASS** (built in 16.12s).
  - Local backend verification: `tests.test_discovery_phase2_admin` **PASS** (4/4 in 7.034s) and `get_registry()` contract keys verified (`runtime_ready=True`, `content_types`, `selection_modes`, `fields_by_content_type`, `sort_fields_by_content_type`).

### Phase B — Configuration (Completed 2026-12-03)
- **Files Created/Modified**:
  - `src/components/admin/discovery/RuleBuilder.tsx`: Registry-driven AST rule builder supporting all 18 `PROFILE`/`STORY`/`CHALLENGE` fields (`boolean`, `enum`, `enum_array`, `integer`, `datetime_window`, including `between` and `in`/`not_in`), nested `ALL`/`ANY` groups bounded by `registry.max_rule_depth` and `registry.max_conditions`, and client validation aligned with `schemas/discovery.py`.
  - `src/components/admin/discovery/SortConfigEditor.tsx`: Dynamic `sort_config` editor driven by `registry.sort_fields_by_content_type[content_type]` with `ASC`/`DESC` and `window_hours` (`1..168`) for `trending_engagement`.
  - `src/components/admin/discovery/CuratedItemsPanel.tsx`: Searchable `PROFILE`/`STORY`/`CHALLENGE` entity picker + UUID fallback, `INCLUDE`/`EXCLUDE`/`PIN` mapping CRUD, pin ordering controls, parent `expected_version` sync via `filter_version`, `AUTOMATIC` mode guard, and `409` draft preservation.
  - `src/components/admin/DiscoveryManager.tsx`: Integrated `General`, `Rules & Sort`, and `Curated Mappings` tabs, mode/content-type compatibility warnings, and preserving `rules_json` + `sort_config` across `409` reloads.
  - `src/test/discovery-phase-a.test.tsx`: Updated mock `PROFILE` registry in test fixture to include `has_active_story`.
  - `src/test/discovery-phase-b.test.tsx`: 4 Vitest tests covering all 18 fields, depth/condition limits, `SortConfigEditor` window validation, and `CuratedItemsPanel` version sync + `409` input preservation.
- **Verification Results**:
  - `npx tsc --noEmit`: **PASS** (0 errors).
  - `npm test` (`vitest run`): **PASS** — 4 test files, 24/24 tests passed (`discovery-phase-a`: 3/3, `discovery-phase-b`: 4/4, `ucge-admin`: 16/16, `example`: 1/1).
  - `npm run build` (`vite build`): **PASS** (built in 17.28s).
  - Local backend verification (`healthtribe_test`): `tests.test_discovery_phase2_admin` + `tests.test_discovery_phase3_engine` **PASS** (11/11 in 13.528s).
  - Live `http://127.0.0.1:8000` check (authenticated local admin JWT): `/api/admin/discovery/registry` `200` (18 fields), `/api/admin/discovery/filters` `200` (6 filters), `/api/learnhub-admin/users` `200` (30 profiles), `/api/challenges-v2/admin/instances` `200` (5 challenges), `POST /api/admin/discovery/filters/preview` `200` (5 stories).

### Phase C — Verification (Completed 2026-12-03)
- **Files Created/Modified**:
  - `src/components/admin/discovery/FilterPreviewPanel.tsx`: Draft & saved-filter preview UI with pagination (`page`, `limit`, `has_more`), validation, loading/empty/error+retry states, and `PROFILE`/`STORY`/`CHALLENGE` cards.
  - `src/components/admin/discovery/AuditHistoryPanel.tsx`: Filter-scoped, offset-paginated audit history with expandable `old_values`/`new_values` diff viewer.
  - `src/components/admin/discovery/CuratedItemsPanel.tsx`: Added per-step `filter_version` sync + partial pin-swap recovery reload (`handleSwapPin`) and paginated story picker (`searchEntitiesPaginated`).
  - `src/components/admin/DiscoveryManager.tsx`: Added `Filters` / `Audit History` tabs, row-level saved preview (`Play`) and audit (`History`) actions, and `Draft Preview` modal tab.
  - `src/test/discovery-phase-c.test.tsx`: 4 Vitest tests covering draft preview pagination + `hide_likes`, saved challenge preview, audit pagination + error retry, partial pin-swap recovery, and story picker pagination.
- **Verification Results**:
  - `npx tsc --noEmit`: **PASS** (`0` errors).
  - `npm test` (`vitest run`): **PASS** — 5 test files, `28/28` tests passed (`discovery-phase-a`: 3, `discovery-phase-b`: 4, `discovery-phase-c`: 4, `ucge-admin`: 16, `example`: 1).
  - `npm run build` (`vite build`): **PASS** (built in `16.49s`).
  - Backend integration (`healthtribe_test` + `LOCAL_STORAGE_ENABLED=true` temp root): `tests.test_discovery_phase2_admin`, `tests.test_discovery_phase3_engine`, `tests.test_discovery_phase3_security_concurrency`, `tests.test_discovery_phase4_phase5_e2e` **PASS** (`17/17` in `25.493s`).
  - 16-endpoint E2E workflow (`healthtribe_test`, disposable admin + story, cleaned up): **PASS** (`ALL_16_ADMIN_OPS_PLUS_USER_RETRIEVAL_PASS` covering all 16 admin operations, `409` conflict check, and user-facing `GET /api/discovery/filters` + `GET /api/discovery/filters/{id}/content`).

### Outstanding Issues
- **Live Browser Automation Blocked**: Chrome remote debugging (`DevToolsActivePort`) and Playwright/Puppeteer are not installed/enabled in this environment; manual browser click-through checklist provided at end of Phase C.
- **`Vite` Bundle Size Warning**: Pre-existing `Admin` chunk (`2,201.50 kB`) exceeds Vite's `500 kB` chunk warning threshold (unchanged architecture).

### Curated Mappings Request Loop (2026-12-03)

- Root cause — the mappings response called an inline DiscoveryManager callback that wrote parent state. The rerender replaced the callback, invalidated the child's load effect, and started both mapping and candidate requests again. The service calls are direct HTTP requests with no query invalidation.
- Fix — the effect is scoped to filter identity, and parent count updates no longer trigger it. The visited tab keeps its panel mounted during the edit session. Mapping loads and writes share one in-flight lock. The picker loads on interaction, debounces typing by 300 ms, and queues the most recent query while a search is in flight. Filter changes reset panel state and suppress results from the previous filter.
- Preserved — expected_version, per-step pin version sync, partial-swap recovery, and explicit 409 reload. Existing backend endpoints and React Strict Mode are unchanged.
- Verification — Vitest passed 33/33, including Strict Mode, parent rerenders, filter-switch races, debounce and existing pin/409 coverage. Vite production build passed. The application TypeScript check reports 17 pre-existing errors outside the Discovery changes. No live browser/API test was run.
- Rollback — revert the DiscoveryManager, CuratedItemsPanel, phase B/C test, and memory edits introduced by this task. No migration or data cleanup is required.

### Phase 4 — Customer Support Admin Host Integration (`/support-admin/*`, Completed 2026-12-17)
- **Branch & Target:** Local branch `integrate/customer-support-admin-host` from `local_testing` (`3b9c131657c2fef2a3551d7cdbd9218131a3eaa9`), zero pushes to `origin`.
- **Files Created/Modified**:
  - `packages/customer-support-web-admin/`: Vendored clean copy of `@healthtribe/customer-support-web-admin` (excluding `DevPreviewHarness` and Vite/Playwright dev dependencies) wired via `package.json` & `package-lock.json` (`file:./packages/customer-support-web-admin`, sharing `lucide-react@^0.462.0` & React 18).
  - `src/lib/auth-session.ts` & `src/lib/api-client.ts`: Added `sessionEpoch` tracking (`getSessionEpoch`, `bumpSessionEpoch`), single-flight `refreshAccessTokenSingleFlight` (`resetRefreshCoordinator`, `clearLogoutGuard`) deduplicating concurrent `HTTP 401` refreshes, epoch-checked single retry per eligible request (on both `request()` and `stream()`), and instant logout/account-switch cancellation.
  - `src/services/auth.ts` & `src/contexts/AuthContext.tsx`: Added `partner_ids?: string[]` session mapping (`roles`, `partnerIds`), strict `isAdmin` role check (`admin` / `super_admin`), and `signOut` hook calling `resetRefreshCoordinator(true)`.
  - `src/lib/support-admin-adapter.ts`: Created `mapHostUserToSupportActor`, `parseSupportSection`, `getPermittedSupportSections`, `getDefaultSupportSection`, and `createHostSupportAdminAdapter` (`isDevPreviewHarness: false`, sharing host bearer tokens + `refreshAccessTokenSingleFlight`).
  - `src/pages/SupportAdmin.tsx`, `src/components/ProtectedRoute.tsx` (`SupportAdminRoute`), `src/App.tsx` (`/support-admin` & `/support-admin/:section`), `src/components/TopNav.tsx` (`Support` nav item), `src/pages/Admin.tsx` (`Customer Support & Partner Ops` quick-entry CTA).
  - `src/test/support-admin-host.test.tsx`: Added host integration tests covering role/partner mapping, unauthenticated redirect to `/auth?next=`, non-admin `Access denied` (`403`), single-flight concurrent `401` refresh, logout invalidation, and `/support-admin/finance` routing.
- **Verification Results**:
  - `npm test` (`vitest run`): **PASS** — `11` test files, `77/77` passed (including `support-admin-host.test.tsx`).
  - `npm run build` (`vite build`): **PASS** — PWA precache `167` entries built cleanly. (`npx tsc --noEmit` still reports `25` pre-existing errors in `11` unrelated untouched `learn-hub` files; `0` TypeScript errors in any file added or modified for `/support-admin/*`.)
  - Live Browser E2E (`qa_tools/run_actual_host_e2e.py` against `vite preview` at `http://127.0.0.1:4175` + isolated temp QA backend at `http://127.0.0.1:8791`): **PASS** across unauth redirect, plain-user `403`, single-flight `401` `/api/auth/refresh` (`refreshPostCount=1`), all 8 Support sections, FORME attribution & resolution, partner isolation, and financial maker-checker self-approve `403` -> dual-actor execute.
- **Rollback:** `git checkout local_testing` inside `/Users/nirmalapanchole/health-tribe-admin-host` (or reverse-apply `patches/actual_admin_host_integration.patch` + `patches/actual_admin_host_pkg_lock.patch` and remove `packages/customer-support-web-admin/`). No DB migrations or production credentials were touched.

### Phase 5 — Admin Session Isolation & Safety Closure (Completed 2026-12-17)
- **Files Updated:**
  - `src/lib/auth-session.ts`: Split `authGeneration` (logout/login/role-or-partner scope changes via `setSessionScopeKey`, cross-tab `StorageEvent`) from `tokenGeneration` (`rotateAuthSessionTokens` on same-session refresh); added `AbortController` registration (`registerSessionAbortController`, `abortActiveSessionRequests`) & `subscribeAuthSessionChange`.
  - `src/lib/api-client.ts`: Hardened `request()`, `downloadBlob()`, and `stream()` with `AbortController` signals, `authGeneration` checks before/after retry and delivery, `isSafeHostMutationRetry()`, and same-session delayed `401` rotated token reuse (`latestAccess !== failedAccessToken`) without redundant refresh POSTs.
  - `src/contexts/AuthContext.tsx`: Partitioned `queryClient?.clear()` & subscribed to `subscribeAuthSessionChange` for cross-tab logout/revalidation.
  - `src/lib/support-admin-adapter.ts` & `src/pages/SupportAdmin.tsx`: Added `resolveSupportApiBaseUrl()` origin allowlist (`UNAPPROVED_SUPPORT_API_ORIGIN`), bound `getSessionState()` + `sessionKey` to `<CustomerSupportAdminPlugin key={adapter.sessionKey} />`, and prevented stale `onUnauthorized` calls from prior `authGeneration`.
  - `packages/customer-support-web-admin/src/`: Synced identically with hardened `hostAdapter.ts`, `supportAdminClient.ts` (`destroy()`, `AbortController`, `MUTATION_RETRY_BLOCKED`), `CustomerSupportAdminPlugin.tsx` (keyed `SupportSectionErrorBoundary` + state reset), and `OperationsDashboardScreen.tsx` (`p0_safety` fallback aligned strictly to `priority === 'P0'`).
  - `src/test/support-admin-host.test.tsx`: Expanded to `11` Vitest files, `78/78` passed (`vite build` clean in `8.74s`; `25` unrelated pre-existing `tsc` errors remain untouched).

### Phase 6 — Tribe Personalisation & YAP Variant Controls (Completed 2026-12-18)
- **Files Updated (`035216f` -> `d5c3927` on `integrate/stage5-final-admin`):**
  - `src/services/admin.ts` & `src/components/admin/TribesManager.tsx`: Added Personal Tribe Archetypes configuration (`GET/PUT /api/admin/tribes/archetypes`, `PUT /api/admin/tribes/archetypes/{archetypeKey}`), Stage 3 `personalization` toggles (`tribe_discovery_filters_enabled`, `tribe_floating_mascot_enabled`, `tribe_floating_mascot_peek_seconds`), and configurable `yap_mascot_variant` (`variant_1` vs `variant_2`) inside existing governance flows; hardened `TribesManager.tsx` toggle state coercion (`=== true`) to fail closed.
  - `src/test/tribe-archetypes-admin.test.tsx`: Verified `npx tsc --noEmit` (`0` errors), full suite `vitest run` **`16 files / 88 tests passed`**, and `npm run build` (`vite build` `8.26s`).

### Phase 6C — Intelligent Recommendation & Personalisation Governance (Completed 2026-12-18)
- **Worktree & Branch:** `~/health-tribe-phase6-admin` on `feature/phase6-admin-recommendation-controls` (branched from `cf701a2` / `rc/final-application-consolidation-20261218`).
- **Files Created/Modified:**
  - `src/services/recommendations-admin.ts`: Typed Stage 3 Recommendation Governance client (`/api/admin/stage3/recommendations/*`), canonical catalogue selector integration (`/api/admin/commerce/*`), fail-closed `resolveRecommendationAccess()` RBAC + partner isolation, maker-checker `canActorReviewPolicy()` guard, pure policy validators (`validateRankingPolicy`, `validateCategoryMappings`, `validatePlacementConfig`, `validateSponsoredCampaign`), and `Unavailable` vs `0` metric formatter.
  - `src/dev/recommendations-dev-fixtures.ts`: Strictly `import.meta.env.DEV`-gated synthetic sandbox fixtures (verified absent from production `dist/`).
  - `src/components/admin/recommendations/`: `RecommendationsManager.tsx` + 10 modular panels (`RecOverviewPanel`, `RecCatalogueMappingPanel`, `RecContextRulesPanel`, `RecEligibilityPrivacyPanel`, `RecRankingPanel`, `RecPlacementsCampaignsPanel`, `RecPreviewPanel`, `RecApprovalsVersionsPanel`, `RecAnalyticsPanel`, `RecRolesKillSwitchesPanel`) matching Figma `REC ADMIN 01..23` inside the existing Admin shell.
  - `src/pages/Admin.tsx`: Added `"recommendations"` tab (`RecommendationsManager`).
  - `src/test/recommendations-admin.test.tsx`: 12 Vitest tests covering RBAC fail-closed, partner isolation, maker-checker self-approval block, invalid mapping/ranking/template validation, `409` draft preservation, synthetic preview, kill switches, unavailable vs zero metrics, backend-unavailable state, and `401` single-flight JWT refresh.
- **Verification Results:**
  - `npx tsc --noEmit`: **PASS** (`0` errors).
  - `npm test -- --run`: **PASS** — `17` test files, `100/100` tests passed (`88` baseline + `12` Phase 6C).
  - `npm run build`: **PASS** (`vite build` `11.43s`, `PROD_BUNDLE_CLEAN`).
  - Playwright Chromium E2E on `:4186` (simulated API `:18896`): **PASS** (`15/15` scenarios, 0 page errors, 15 full-page screenshots).

### Phase 6C — Live Backend Contract Reconciliation & E2E Closure (Completed 2026-12-18)
- **Authoritative Backend Baseline:** Agent B `~/health-tribe-phase6-backend` (`e95c37d`) & `~/health-tribe-integrations/phase6_contracts/SHARED_PHASE6_API_CONTRACT.json`.
- **Reconciled Service & UI Files:**
  - `src/services/recommendations-admin.ts`: Replaced inferred/plural fallbacks with exact `stage3.recommendation.*` + `stage3.audit.view` fail-closed gating (`resolveRecommendationAccess`), 8 canonical uppercase placements (`NUTRITION_INSIGHTS`, `MEAL_IDEAS`, `MEAL_PLAN`, `GROCERY_LIST`, `YAP_CHAT`, `POST_RUN`, `FITNESS_INSIGHTS`, `DISCOVER`), 9 `ALL_REASON_CODES`, `ALLOWED_POLICY_KEYS`, strict `BackendRecommendationPolicyPayload` (`buildStrictBackendPayload()` stripping uncontracted keys for Pydantic `extra="forbid"`), `/simulate` dry-run preview, per-policy `/policies/{id}/kill-switch`, `/analytics` (`days`, `placement`, `brand_id`, `category_id`, aggregate + `by_*` breakdowns), `/audit-log`, and `/api/recommendations/config`.
  - Removed `src/dev/recommendations-dev-fixtures.ts` completely; zero dev-mock fallback left in live components.
  - Updated all 10 panels + `RecommendationsManager.tsx`: disabled `/reject` (`Reject (Pending Agent B)`) and CSV export (`Export CSV (Pending Agent B)`), replaced standalone switch routes with policy-level kill switches + payload flags (`master_enabled`, `ai_category_classifier_enabled`), wired `effective_from` draft scheduling, and stabilized auth role/partner defaults.
- **Verification Results:**
  - `npx tsc --noEmit`: **PASS** (`0` errors).
  - `npm test -- --run`: **PASS** — `17` test files, `102/102` tests passed (`88` baseline + `14` Phase 6C live-contract tests).
  - `npm run build`: **PASS** (`vite build` `8.78s`, PWA precache `167` entries).
  - Live Browser E2E (headless Google Chrome on `:4186` connected directly to Agent B backend `:8896` + PG17 `healthtribe_phase6_backend_test`): **PASS** (`16/16` live assertions across unassigned fail-closed denial, partner `403 PARTNER_ANALYTICS_SCOPING_UNAVAILABLE`, Maker draft + canonical mapping, draft isolation on `/api/recommendations/config`, `/simulate`, Maker submit + self-approve `403` blocked, independent Checker approve + publish -> live `/api/recommendations/config`, emergency kill switch toggle + release, `409` optimistic lock conflict + UI rollback, live analytics from synthetic events, real `/api/auth/refresh` on expired JWT, and post-QA restoration to `master_enabled=false`; `0` page errors, 13 full-page screenshots).

### Final Implementation Closure — Club Commercial/Maker-Checker & Recommendation Taxonomy (Completed 2026-12-19)
- **Club Ecosystem (`src/services/club-ecosystem.ts`, `src/components/admin/ClubEcosystemPanel.tsx`, `src/test/club-ecosystem-admin.test.tsx`):** Added commercial tier billing/price/grace/auto-renew/entitlements controls, composite AST JSON rule editor, `R00–R12` Redemption Offer configurator, Invitations issuer, Dry-Run Eligibility Simulator, and Stage 3 Maker-Checker Submit/Approve/Scheduled-Publish/Kill-Switch/Rollback UI.
- **Recommendation Outcomes & Product Tags (`src/services/recommendations-admin.ts`, `src/components/admin/recommendations/RecTaxonomyTagsPanel.tsx`, `RecommendationsManager.tsx`, `RecAnalyticsPanel.tsx`, `src/test/recommendations-admin.test.tsx`):** Added `Outcomes & Tags` section for Outcomes CRUD, Product Tags CRUD, Category/Product/SKU positive & negative tag assignment, unmapped catalog audit, configurable Signal->Outcome rule builder (`sleep_hours_avg`, `hydration_goal_pct`, `protein_ratio`, `fiber_ratio`, `workout_sessions_7d`), non-backfill toggle, and `by_outcome` / `by_tag` analytics tables.
- **Verification Results:** `npx tsc --noEmit` (`0` errors), Vitest **`18 files / 106 tests passed`**, and `vite build` (`dist/` built cleanly in `8.16s`, PWA precache `167` entries).

### Final Top-Up Closure — Guide Configurator, Extended Offers & Taxonomy Snapshot Governance (Completed 2026-12-19)
- **`src/services/club-ecosystem.ts` & `src/components/admin/ClubEcosystemPanel.tsx`:** Added `Feature Discovery & Wheel Guide Configurator` (ordered sequence JSON editor, skippable/replayable toggles, `Save Guide Draft`), extended `ClubMembershipTier` with `plan_options_json` & `downgrade_rules_json`, and extended Redemption Offers editor with `category_slug`, `product_id`, `sku_id`, and `eligible_tiers_json` CSV.
- **`src/services/recommendations-admin.ts` & `src/components/admin/recommendations/RecTaxonomyTagsPanel.tsx`:** Added Draft-Isolated Taxonomy Maker-Checker governance (`listTaxonomySnapshots`, `submitTaxonomyDraft`, `approveTaxonomySnapshot`, `publishTaxonomySnapshot`, `rollbackTaxonomySnapshot`).
- **Verification Results:** Updated `src/test/club-ecosystem-admin.test.tsx`; re-verified `npx tsc --noEmit` (`0` errors), Vitest **`18 files / 106 tests passed`**, and `vite build` (`16.27s`, PWA precache `167` entries).

### Final Sprints Acceptance Closure — Commercial Default Removal & Plan/Downgrade Controls (Completed 2026-12-19)
- **`src/components/admin/ClubEcosystemPanel.tsx` & `src/test/club-ecosystem-admin.test.tsx`:** Added `downgrade_rules_json.fallback_tier_code` (`club-tier-downgrade`) and `plan_options_json` (`club-tier-plan-options`) tier controls, removed unapproved commercial pricing hint (`99900 = INR 999`), and added Vitest coverage asserting `Save Tier Draft` emits both structured fields cleanly.
- **Verification Results:** `npx tsc --noEmit` (`0` errors), Vitest **`18 files / 106 tests passed`** (`club-ecosystem-admin.test.tsx` updated), `vite build` (`7.87s`, PWA precache `167` entries).

### Targeted Release-Hardening Sprint — Explicit Plan Approval Provenance (Completed 2026-12-19)
- **`src/services/club-ecosystem.ts` & `src/components/admin/ClubEcosystemPanel.tsx`:** Added `status`, `is_published`, `commercial_approved`, and `commercial_provenance` typing on `ClubMembershipTier` / `plan_options_json` and updated label guidance requiring `status: "APPROVED"` and `is_published: true`.
- **Verification Results:** `npx tsc --noEmit` (`0` errors), Vitest **`18 files / 106 tests passed`**, `vite build` (`10.73s`, PWA precache `167` entries).



### Release Acceptance & Late-Capture Refund Operations (Completed 2026-12-19)
- **`src/services/club-ecosystem.ts`, `src/components/admin/ClubEcosystemPanel.tsx`, `src/test/club-ecosystem-admin.test.tsx`:** Added `LateCaptureRefundItem` contract, `listLateCaptureRefunds` (`GET /api/admin/commerce/checkouts/late-capture-refunds`), `retryLateCaptureRefund` (`POST .../retry` with `force_from_manual_review`), operational ledger UI card (`FAILED`/`MANUAL_REVIEW`/`REFUNDED` summary badges & RBAC-guarded retry buttons), and `commercial_approved_snapshot_version`/`commercial_approved_event_id` typing.
- **Verification Results:** `npx tsc --noEmit` (`0` errors), Vitest **`18 files / 107 tests passed`**, and `vite build` (`9.27s`, PWA precache `167` entries).


### RC3 Closure Hardening — Typed Late-Capture Retry Request & Queue Filtering (Completed 2026-12-19)
- **`src/services/club-ecosystem.ts`, `src/components/admin/ClubEcosystemPanel.tsx`, `src/test/club-ecosystem-admin.test.tsx`:** Added `filtered_summary` / `global_summary`, `attempt_token` worker fencing, strict typed `reason` + `override_approved`/`override_approved_by` fields, and `PROVIDER_PENDING` badge state for `POST /api/admin/commerce/checkouts/late-capture-refunds/{refund_id}/retry`.
- **Verification Results:** `npx tsc --noEmit` (`0` errors), Vitest **`18 files / 107 tests passed`**, `npm run build` (`vite build 12.83s`, PWA precache `167` entries).


### RC4.4 Consolidation — Legal Hub, H3 Commerce Ops & Compliance Updates (Completed 2026-12-19)
- **Worktree & Branch (`integrate/rc4.4-final-consolidation`):**
  - Added H3 Unified Commerce Ops (`src/pages/CommerceOps.tsx`, `src/services/commerce-unified-ops.ts`, `src/test/commerce-unified-ops-ui.test.tsx`) behind OFF runtime defaults (`VITE_COMMERCE_OPS*_ENABLED=false`).
  - Added Canonical Legal Hub & Policy Pages (`src/services/legal-policies.ts`, `src/pages/CanonicalPolicyPage.tsx`, `src/components/admin/LegalPolicyManagerPanel.tsx`, `src/test/rc4-4-legal-and-firewall.test.tsx`), wired `/legal`, `/eula`, `/community-guidelines`, `/customer-policies`, `/club-policy`, `/consent-permissions`, `/grievance` in `src/App.tsx`, and added `"legal"` tab in `src/pages/Admin.tsx`.
  - Extended `src/services/club-ecosystem.ts` & `src/components/admin/ClubEcosystemPanel.tsx` with native billing capability & benefit-classification metadata; removed disallowed `sleep_hours_avg` signal option in `src/components/admin/recommendations/RecTaxonomyTagsPanel.tsx`.
- **Verification Results:** `npx tsc --noEmit` (`0` errors), Vitest **`21 passed (21)` files / `122 passed (122)` tests in `21.26s`**, and `npm run build` (`vite build` in `15.05s`, PWA `173` precache entries / `11517.36 KiB`).


### RC4.4.2 Consolidation — Wellness AI Opt-In Hardening & Compliance Verification (2026-12-19)
- **Branch:** `integrate/rc4.4.2-release-closure` (from frozen `rc/rc4.4.1-release-consolidation-20261219` `eda3cc1a925efc69885d458d7a27737c88ec380e`).
- **Delivered:** Added explicit unchecked opt-in `aiConsentGranted` checkbox in `src/pages/EventWellness.tsx` and propagated `ai_consent_granted` / `aiConsentGranted` in `src/services/wellness.ts` (`extract` & `submit`), failing closed unless explicitly confirmed by the user. Verified all 8 canonical keys in Legal Hub (`LegalPolicyManagerPanel.tsx`, `CanonicalPolicyPage.tsx`) match backend `legal_documents`.
- **Verification Results:** `npx tsc --noEmit` (`0` errors), Vitest **`21 passed (21)` files / `122 passed (122)` tests**, `npm run build` (`vite build` in `9.56s`, PWA `173` precache entries / `11518.33 KiB`).
