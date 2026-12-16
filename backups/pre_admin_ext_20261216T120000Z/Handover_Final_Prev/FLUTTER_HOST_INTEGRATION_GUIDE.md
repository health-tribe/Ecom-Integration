# Flutter Host Integration Guide (`Health-Tribe-App-integration/`)

Target Audience: Health Tribe Mobile Engineering Team.
Figma Reference: `https://www.figma.com/design/G4mbhkDGnL0x50vlNR5MmI/TheHealthTribe?node-id=12441-5121` (`#14AE5C`, DM Sans Bold, size `22`, radius `20`).

## 1. Integrated Customer Care (`F01`–`F27`, `C01`–`C06`, `CS19`–`CS23`)
- Located cleanly under `lib/features/customer_support/` (`data/`, `domain/`, `presentation/`, `providers/`).
- Enforces `CARE-01`..`CARE-07`:
  - `contact_ref` obtained strictly from backend `/api/v1/support/customer/contact-references` (zero client `cref-*` fabrication).
  - `HostCareSignedUploader` blocks arbitrary external HTTPS URLs, redirects, and Bearer header leakage to storage providers.
  - `HostCareTransport` enforces explicit route allowlists (`/api/v1/support/customer/*`, `/api/v1/support/tickets/{id}/messages|attachments*`, `/customer/suppression-summary`, `/customer/contact-references`).
  - `AuthController` session_epoch invalidation clears drafts & uploads on logout/account switch (`F24`).
  - `EngagementCoordinator.isMasterEnabled` remains **`false`** at launch (kill-switch safe); live `HostSupportSuppressionAdapter.fromSupportDio` wired to `GET /api/v1/support/customer/suppression-summary`.

## 2. Contextual Entry Point Contracts (`17` Total: `3` Connected Live, `14` Opt-In Host Patch Contracts)
To avoid altering unrelated screens without approval, existing Commerce/Rewards/Profile screens were preserved untouched:
- **Live Connected (`3`):**
  1. Settings -> Support (`settings_page.dart`)
  2. Notification Push Action (`NotificationActionCoordinator` -> `/support/tickets/{id}`)
  3. Deep Link Route (`DeepLinkService` -> `/support/tickets/{id}`, fail-closed when unauthenticated)
- **Opt-In Contextual Host Integration Contracts (`14`, defined in `CustomerSupportNavigator.entryContracts`):**
  - Order Details / Order History (`order_screens.dart`) -> call `CustomerSupportNavigator.openOrderHelp(context, ref, orderId: order.id)`
  - Return / Cancellation Screen (`return_screen.dart`) -> `openReturnHelp(context, ref, orderId: order.id, lineId: item.id)`
  - Product Detail / Seal Damage (`product_screen.dart`) -> `openProductSafetyOrDamageHelp(context, ref, productId: product.id)`
  - Rewards / Wallet / Challenges (`tribe_rewards_screen.dart`, `challenge_hub_page.dart`) -> `openRewardsHelp(context, ref, challengeId: id)`
  - Payment Failure / Pending Checkout (`commerce_checkout_page.dart`) -> `openPaymentDisputeHelp(context, ref, paymentId: paymentId)`
  - General Help Centre / KB / Chat / Talk to Human / Callback Tracking -> `CustomerSupportNavigator.openSupportHome(context, ref)` / `openCallbacks(context, ref)`

## 3. Technical Team Production Checklist
1. Replace dev flavor base URL with production HTTPS API base URL and Cognito Bearer tokens.
2. Bundle `DM Sans` asset TTFs if offline/custom-font rendering without `google_fonts` network fetch is required.
3. Run physical Android/iOS device QA for camera/gallery evidence permissions and optional ML Kit OCR if enabled later.
4. Keep Report-a-Bug (`bug_reports`) preserved independently until product consolidation.
