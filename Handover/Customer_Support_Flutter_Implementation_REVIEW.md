# Health Tribe — Phase 5B Customer Care Flutter Implementation Review

- **Date:** 2026-12-16
- **Flutter Repository:** `/Users/nirmalapanchole/health-tribe-integrations/Health-Tribe-App-integration` (`feat/engagement-v042-integration`, base commit `148e1ac`)
- **OpenAPI Snapshot Used:** `Handover/Customer_Support_FINAL_STANDALONE_ACCEPTANCE.zip` -> `OPENAPI_IMPLEMENTED.json` (`159` backend operations / `134` paths overall; `32` customer/public paths / `36` customer/public operations frozen in `lib/features/customer_support/contracts/OPENAPI_IMPLEMENTED.json`)
- **Authorization Boundary:** Customer Care Flutter UI + host adapters only. Standalone `customer_support/` backend (`90/90` tests), `shopify/` connector (`364/364` tests), Web Admin (`Phase 5A`), AWS/staging/production, and ML Kit packages remain untouched / not started.

---

## 1. Changed Files Inventory (Phase 5B Only)

All pre-Phase 5B host repository changes already present on `feat/engagement-v042-integration` (`packages/healthtribe_engagement`, `lib/core/services/engagement/`, etc.) were preserved intact. Phase 5B touched **17** files in `Health-Tribe-App-integration`:

### Modified Existing Host Files (3)
1. `lib/features/settings/presentation/screens/settings_page.dart` — Wired the existing `Support` list tile (`_openContactSupport`) to `CustomerSupportNavigator.openFromSettings(context, ref)`, failing closed with a snackbar when unauthenticated (`Sign in to access Health Tribe Customer Support.`). Preserved `Report a Bug` (`IssueReportingPage`) and `ContactSupportPage`.
2. `lib/core/services/notification_action_coordinator.dart` — Added dispatch handlers for `open_support_ticket`, `open_support_callback`, and `support_deep_link` targeting `CustomerSupportNavigator.openFromContainer`, reusing the existing 15-minute TTL and account-switch pending-action wipe (`ht_notification_pending_action_v2`).
3. `lib/core/services/deep_link_service.dart` — Added `/support/...` URI route handling (`ticket`, `callback`, deep-link `token`) forwarding cleanly via `CustomerSupportNavigator.openFromContainer`.

### Added Customer Care Module & Test Files (14)
- `lib/features/customer_support/contracts/OPENAPI_IMPLEMENTED.json` — Frozen 32-path customer/public OpenAPI slice.
- `lib/features/customer_support/domain/models/care_models.dart` — Typed domain models for categories, dynamic `form_schema` (`field_type` + `SINGLE_SELECT`), contexts, tickets, evidence, chat turns/confirmations, callbacks (`CallbackPreferenceWindow`, `confirmedAppointment`, `rowVersion`), feedback, and deep-link resolutions.
- `lib/features/customer_support/data/care_repository.dart` — Repository, transport, signed uploader, and callback adapter interfaces.
- `lib/features/customer_support/data/api_care_repository.dart` — Production OpenAPI-bound `CareRepository` (`35/36` customer operations wired directly; `POST .../chat/sessions/{session_id}/ticket` documented in `API_BINDING_MATRIX.csv` as superseded by `POST .../escalate` + ticket fetch).
- `lib/features/customer_support/data/demo_care_repository.dart` — Isolated synthetic-only demo fixture repository (explicitly unreachable when `customerCareRepositoryProvider` is unauthenticated; never used as a production fallback).
- `lib/features/customer_support/data/host_care_adapters.dart` — `HostCareTransport` (strict customer/KB/ticket-message/attachment/deep-link allowlist blocking admin/internal/partner routes with `FORBIDDEN_ROUTE`; attaches `sensitive: true`, `cachePolicy: 'never'`, `Cache-Control: no-store`), `HostCareSignedUploader` (bare `Dio` stripping any `Authorization` header and rejecting non-HTTPS non-loopback origins with `UNSAFE_ORIGIN`), `HostCareDraftPersistence` (`LocalCacheStore`), and `HostCareEvidencePicker` (`AppPermissionService` + `ImagePicker` / `FilePicker`).
- `lib/features/customer_support/providers/customer_support_providers.dart` — `customerCareScopeProvider`, `customerCareVerifiedContactProvider` (derives tokenized `cref-*` + masked last-4 digits from `AuthController`; never transmits raw phone), and `customerCareRepositoryProvider` (returns `null` when unauthenticated — fail closed, zero silent demo fallback).
- `lib/features/customer_support/presentation/care_theme.dart` — Health Tribe visual tokens (`#14AE5C` green, `#EAF6EE` tint, `DM Sans Bold 22`, corner radius `20`, minimum `48dp` CTA height, `RadioGroup<int>`, `chipTheme`, `checkboxTheme`).
- `lib/features/customer_support/presentation/care_controller.dart` — Session-epoch-guarded Riverpod/ChangeNotifier controller managing home bootstrap, intake, review, idempotent submit, live chat, evidence staging, requests, ticket detail, CSAT, KB, human channels, and callback form/tracking.
- `lib/features/customer_support/presentation/customer_care_page.dart` — UI implementation covering all 23 Figma states (`CS01`–`CS23`), Knowledge Base / article detail, ticket conversation, resolution confirm/dispute, CSAT, and loading/empty/error states.
- `lib/features/customer_support/presentation/support_navigation.dart` — `SupportEntrySurface` enum (`17` contextual surfaces) and `CustomerSupportNavigator`.
- `test/customer_support_care_test.dart` (`9` unit & widget tests + screenshot capture)
- `test/customer_support_host_integration_test.dart` (`6` host transport, uploader, RBAC fail-closed, Settings & notification isolation tests)
- `test/customer_support_local_backend_e2e_test.dart` (`1` end-to-end live local FastAPI + SQLite reference backend test covering 9 seeded customer workflows + `cust-demo-2` `404` isolation)

---

## 2. Final OpenAPI Reconciliation & Fixes Applied

Integrating against the real standalone FastAPI schema surfaced three contract mismatches in the starter ZIP, all fixed in Flutter:
1. **`form_schema` field keys:** Backend categories use `field_type: "SINGLE_SELECT"` rather than starter `type: "select"`. `CareFormField` now parses both keys and renders clean single-select chips.
2. **Staged Evidence Promotion:** `ApiCareRepository.createTicket` now includes both `metadata.staged_attachment_ids` and `metadata.evidence_refs` alongside `form_data` so staged attachments promote atomically during ticket creation and transition to `CLEAN`.
3. **Escalated Ticket Projection:** `ApiCareRepository.escalateChat` follows `POST .../chat/sessions/{session_id}/escalate` with `GET /customer/tickets/{ticket_id}` to return full `CustomerTicketDetailView` fields rather than partial summary JSON.
4. **Live Agent Launch Posture & Callbacks (`CS19`–`CS23`):** All 7 customer human-channel & callback endpoints are bound (`GET /human-channels`, `POST /callbacks`, `GET /callbacks`, `GET /callbacks/{id}`, `POST /callbacks/{id}/reschedule`, `POST /callbacks/{id}/cancel`, `POST /live-agent-chat/sessions`). `LIVE_AGENT_CHAT` remains disabled without advertising instant agent availability, callback consent & `contact_ref` are mandatory, preferred windows are explicitly labeled advisory in `Asia/Kolkata`, and `reschedule`/`cancel` pass `expected_row_version`.

---

## 3. UI & Figma Alignment Summary (Visual Verification)

Visual inspection of freshly rendered golden screenshots in `Handover/flutter_screenshots/` (`CS01_home.png`, `CS03_chat.png`, `CS14_safety.png`, `CS19_human_channels.png`, `CS20_callback_form.png`, `CS22_callback_tracking.png`) verified:
- `#14AE5C` primary buttons (`height >= 48dp`), `20px` corner radius, crisp Material chevrons and checkmarks, and `Roboto` + `MaterialIcons` fallback glyphs cleanly rendered with zero overflow errors across `360x780` viewport.
- Note on offline UI tests: bundled `DM Sans` TTF assets in `packages/`/`assets/` render with `Roboto` metric fallback during pure headless widget tests when font manifests exclude external font binaries; runtime `customerCareDmSansTextTheme()` applies `fontFamily: 'DM Sans'` across headings and CTA text.
- Note on `customer_support/docs/SUPPORT_FRONTEND_INTEGRATION_MATRIX.md`: Phase 5B is prohibited from editing `customer_support/`; therefore, the updated Flutter route, state, and test mapping for `F01`–`F27`, `C01`–`C06`, `CS19`–`CS23`, and all `17` contextual entry points is delivered in `NAVIGATION_AND_SCREEN_MAPPING.csv` inside the review package for backend doc sync once authorized.

---

## 4. Persistent Dummy Customer Records & Local Backend Reference

The persistent local reference SQLite DB (`backups/local_reference_support/support_reference.db`, `50` tables) contains **9 verified customer flows** under `cust-demo-1` (`backups/local_reference_support/seed_records.json`):
1. Delivery complaint (`7881e57a-3d74-4af9-ae73-e8e227708c78`)
2. Damaged product + staged+promoted+CLEAN photo upload (`b3588b71-0736-4d32-8ddc-7531eaf2308b`, `stg_862bd477752a44`)
3. Orderless payment discrepancy (`ba08f29d-348c-493e-9b28-1526c68c33b3`)
4. Rewards discrepancy (`79cbef52-6c57-4ce4-be2f-d74a470bd3ef`)
5. Urgent `P0` food safety complaint (`0f91be73-5467-4e3f-a132-10e77fb72bfa`)
6. Staged photo evidence (`stg_862bd477752a44`, `CLEAN`)
7. Callback request + reschedule tracking (`cb_62bf5ca26ad347` / `CB-20261216-A82966`, `REQUESTED`, `row_version: 2`, `0` fabricated appointments)
8. Conversational support session + escalation to human ticket (`7fa89d2d-7150-448c-8e3c-b2682da62b16` -> `ba13d73a-c399-45cc-a478-4ad6f21b7f54`)
9. Admin transition to `RESOLVED` -> Customer closure confirmation (`CLOSED`) + 5-star CSAT (`22b12e82-ed84-42ab-81d5-5d2c91211abc`)

---

## 5. Verification Results Summary (Executed After Final Code Edit)

| Check / Suite | Result | Details |
|---|---|---|
| `dart format --output=none --set-exit-if-changed` (Customer Care + modified host files + tests) | **PASSED (`0` changed)** | `16` formatted files clean |
| `flutter analyze` (Customer Care + modified host files + tests) | **PASSED (`0` issues)** | `Analyzing 7 items... No issues found!` |
| `test/customer_support_care_test.dart` | **9 / 9 PASSED** | Unit, OpenAPI payload, idempotency, callback/consent, widget & screenshot checks |
| `test/customer_support_host_integration_test.dart` | **6 / 6 PASSED** | Route blocklist, bare-Dio HTTPS upload guard, fail-closed `Settings`, `17` entry surfaces, notification cross-account wipe |
| `test/customer_support_local_backend_e2e_test.dart` (live local FastAPI + SQLite DB) | **1 / 1 PASSED (`RECORDS_CREATED: 12`)** | Full HTTP end-to-end flow + `cust-demo-2` `404` isolation against isolated temp server instance |
| Preserved host suites (`contact_support_page_test.dart`, `prd042_delivery_address_repo_test.dart`, `prd048_payment_settlement_test.dart`) | **4 / 4 PASSED** | Existing `ContactSupportPage`, address repo & payment tests intact |
| `customer_support/run_support_regression.py` | **90 / 90 PASSED** | Standalone support backend untouched |
| `shopify/run_regression.py` | **364 / 364 PASSED** | Shopify connector untouched |

### Known Pre-Existing Host Repo Issues (Unrelated to Phase 5B)
- `test/api_environment_test.dart` lines 187–188 has pre-existing compile errors (`4` const invocation errors).
- `test/issue_reporting_settings_test.dart` line 49 fails at default `800x600` test surface height without scrolling (`y = 657 > 600` for pre-existing `Report a Bug` button below fold).
- `test/bottomnavigation_test.dart` group 2 (`BottomNavShell defaults to DiscoverPage`, `BottomNavShell initializes at target tab`, `Camera navigation hides navbar`) failed `3` tests in full host sweep (unrelated navigation shell contract on this branch).

---

## 6. Deferred / Unresolved Dependencies

- **Google ML Kit packages:** Deferred per protocol (not added to `pubspec.yaml`; manual entry & backend verification remain primary).
- **Web Admin (`Phase 5A`):** Not started in this phase; reuse `LOCAL_BACKEND_RUNBOOK.md` and `backups/local_reference_support/support_reference.db`.
- **Canonical Production Auth & Object Storage (`Phase 5C`):** Tested locally against synthetic bearer tokens (`cust-token-1`, `cust-token-2`) and local sandbox PUT endpoint; production JWT/Cognito claims & S3 presigned URLs depend on `Phase 5C`.
- **Chat Ticket Shortcut Route:** `POST /customer/chat/sessions/{session_id}/ticket` is frozen in `OPENAPI_IMPLEMENTED.json` while current Flutter chat escalation binds `POST .../escalate`.
