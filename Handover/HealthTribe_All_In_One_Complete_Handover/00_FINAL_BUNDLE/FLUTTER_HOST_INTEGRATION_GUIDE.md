# Flutter Host Integration Guide (`Health-Tribe-App-integration/`)

Target Audience: Health Tribe Mobile Engineering Team.
Figma Reference: `https://www.figma.com/design/G4mbhkDGnL0x50vlNR5MmI/TheHealthTribe?node-id=12441-5121` (`#14AE5C`, DM Sans Bold, size `22`, radius `20`).

## 1. Integrated Packages & Host Feature Wiring
- **Customer Care UI & Controller:** `lib/features/customer_support/` (`F01`–`F27`, `C01`–`C06`, `CS19`–`CS23`).
- **Care Intelligence & Shared ML Package (`masterEnabled = false` at launch):** `packages/healthtribe_care_intelligence/` (mirrors standalone `healthtribe_care_intelligence/`).
- **Engagement Package (`isMasterEnabled = false` at launch):** `packages/healthtribe_engagement/` + `lib/features/engagement_integration/` + `lib/core/services/engagement/`.
- **Portable Host Patch:** `resources/portable_host_integration.patch` (also bundled in `03_Flutter_Customer_Care_Source_and_Host_Patches.zip`) — contains clean portable host diffs excluding generated `.dart_tool/`, `build/`, `Pods/`, and local Xcode/Android registrant files.

## 2. Security, CTA & Backend-Driven Callback Invariants (`CARE-01`..`CARE-07`)
- `contact_ref` is resolved strictly from `/api/v1/support/customer/contact-references` (zero client `cref-*` fabrication).
- `HostCareSignedUploader` blocks arbitrary external HTTPS URLs, redirects, and Bearer forwarding.
- `HostCareTransport` enforces explicit route allowlists (`/api/v1/support/customer/*`, `/api/v1/support/tickets/{id}/messages|attachments*`).
- **Top-5 Intent CTA Reconciliation & General-Query Product Discovery:**
  - Pending confirmation blocks non-safety CTAs; urgent `P0` safety (`safety.immediate_escalate`) overrides safely.
  - Non-complaint product/brand/category discovery (`PRODUCT_DISCOVERY` -> read-only `marketplace.search`) opens `CommerceShopScreen` with query/brand/category filters (`CommerceRepository.catalog`), provides a manual `"Find a product"` entry when Care ML is disabled, creates **zero** support tickets, blocks medical diagnosis/recommendation claims, and preserves chat context on return.
  - Entity-required CTAs open `CareScreen.chooseContext`, validate entity type (`ORDER`, `PAYMENT`, `WALLET`, `CHALLENGE`, `DEVICE`, `TICKET`), and resume exact intent + preserved user query via `_dispatchSuggestedIntent` upon selection.
  - Missing published categories never fall back to unrelated broad domain categories (`_resolveSupportedCategory`).
- **Backend-Driven Callbacks & Customer Tracking Privacy (`Asia/Kolkata`, `09:00–18:00`, 3 Windows):**
  - Renders `eligibleSlots` (`9 AM–12 PM`, `12 PM–3 PM`, `3 PM–6 PM`), `Full` disabled state, `Any available window` advisory option, holiday exclusions, `next_working_day_iso`, out-of-hours notice, legacy reschedule banner, and explicit retry state on `/customer/human-channels` failure without fabricating dates or slots.
  - Customer tracking views hide internal agent notes (`notesSanitized`), `CONTACT_REVEALED`, `ASSIGNED`, and `REASSIGNED` timeline events (`CareCallbackHistoryEntry.isCustomerVisible`) while rendering safe customer milestones and `relatedCallbacks` summary links.

## 3. Contextual Entry Point Contracts (`17` Total: `3` Connected Live, `14` Opt-In Contracts)
- **Connected Live (`3`):** Settings -> Support (`settings_page.dart`), Notification Push Action (`NotificationActionCoordinator`), Deep Link Route (`DeepLinkService`).
- **Opt-In Contextual Host Contracts (`14` in `CustomerSupportNavigator.entryContracts`):** Order Details, Return/Cancel, Product Detail/Safety, Rewards/Wallet/Challenges, Payment Failure/Checkout, and General Help/Callbacks (`openOrderHelp`, `openReturnHelp`, `openProductSafetyOrDamageHelp`, `openRewardsHelp`, `openPaymentDisputeHelp`, `openSupportHome`, `openCallbacks`).

## 4. Tech-Team Production Checklist
1. Point release builds to production HTTPS API base URL & Cognito Bearer tokens (`flutter pub get` cleanly regenerates `.dart_tool/` and registrant files).
2. Complete `NATIVE_DEVICE_TEST_RUNBOOK.md` physical Android/iOS checks BEFORE setting `CareIntelligenceFeatureFlags.masterEnabled = true`.
3. Keep `Report a Bug` preserved independently until product consolidation.
