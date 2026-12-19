# Health Tribe — H3 Web Admin & H4 Flutter Implementation & Contract Plan

- **Date:** 2026-12-19
- **Authoritative Contracts:** `docs/H2A_3_OPENAPI.json` (`28` mounted operations on `27` paths), `docs/H2_IX_BINDING_REGISTER.json` (`177` IX IDs across `36` groups & `29` contract families), `docs/CANONICAL_ROUTE_REGISTRY.json` (`239` flags-OFF canonical routes)
- **Figma Screen Scope:** Admin `CI01–CI15` (`12931:6029`..`12931:7138`), Mobile `CM01–CM09` (`12932:6224`..`12933:6245`), Master FigJam `https://www.figma.com/board/coxhDtMBHHY7pvY0rfvIg9?node-id=87-114`

---

## 1. H3 Web Admin Workstream (`rc/h3-unified-commerce-admin` @ `1955dcd6d98f978bfd4b2494d38b0b185aecedb3`)

- **Isolated Worktree:** `/Users/nirmalapanchole/health-tribe-h3-rc-admin` (branched from canonical `fbbffd0a53db60695bc1d663074471847f42c3e4`; `canonical_repositories/admin` untouched).
- **Additive Patch:** `docs/H3_ADMIN_RC_ADDITIVE.patch` (`git apply --check` PASS).
- **Default Feature Gate:** `isCommerceOpsUiEnabled()` (`VITE_COMMERCE_OPS_UI_ENABLED` / `VITE_COMMERCE_OPS_ENABLED`, default `false`). Routes `/commerce-ops` and `/commerce-ops/:section` are protected by `CommerceOpsRoute`, preserving existing `Admin.tsx` and `SupportAdmin.tsx` views when disabled.
- **Implemented Modules & Screens:**
  - `src/services/commerceUnifiedOps.ts`: Typed client for all `28` H2B OpenAPI operations + canonical `GET /api/admin/commerce/returns/{return_id}` read (`getAdminReturn`), strict `IX-CI05-04` client pre-validation (`PROVIDER_VERIFIED` requires non-empty valid pincodes, `logistics_connection_id`, `serviceability_source`, strips `serviceability_verified_at`), `IX-CI09-05` `expected_generation >= 1`, `validateManualBatchApproveBody` (strips client row counts), and authenticated `api.downloadBlob` PDF proxy.
  - `src/components/commerce-ops/ConnectionsScreens.tsx` (`CI01–CI06`): Seller OMS/logistics onboarding, verify, CAS capability editing, and fail-closed warehouse serviceability routing.
  - `src/components/commerce-ops/FulfilmentScreens.tsx` (`CI07–CI10`, `CI12`): Suborder monitoring, package tracking, CAS pickup approval (`IX-CI09-05` separate from provider pickup command), private PDF label/manifest/invoice download, and AWB/courier controls.
  - `src/components/commerce-ops/ExceptionsAndAuditScreens.tsx` (`CI11`, `CI13–CI15`): Read-only mapping/exception/audit views separated from explicit `BIND_EXISTING` / resolution actions (`IX-CI10-04`, `IX-CI11-06`).
  - `src/components/commerce-ops/SpecializedOpsScreens.tsx` (`INV-SCREEN`, `MAN-SCREEN`, `POLICY-SCREEN`, `SUPPORT-SCREEN`): Authoritative internal inventory & expiry/quarantine view, 10-workflow manual CSV preview -> create -> checker!=maker approval (`IX-MAN-SCREEN-08` non-mutating settlement preview vs commit), commercial policy/SKU override CAS & approval, and read-only canonical return inspection (`CUSTOMER_CARE` posture enforced).
- **Verified Evidence (`test_evidence/h3_admin_vitest_and_build.log`):**
  - `npx tsc --noEmit` -> exit `0`
  - `npx vitest run` -> **20 test files passed, 120 tests passed (0 failed, 0 skipped)** (mocked HTTP transport matching OpenAPI contracts)
  - `npm run build` -> Vite + PWA production bundle built cleanly.

---

## 2. H4 Flutter Mobile Workstream (`rc/h4-unified-commerce-app` @ `2570ab2d30106e1fa6835a3913dbb45aff0f9792`)

- **Isolated Worktree:** `/Users/nirmalapanchole/health-tribe-h4-rc-app` (branched from RC4.3 canonical `0b39b7ac3f38e91e435e157a41bbb75c364fdceb`; `canonical_repositories/app` untouched).
- **Additive Patch:** `docs/H4_FLUTTER_RC_ADDITIVE.patch` (`git apply --check` PASS).
- **Design & PR-* Preservation:** Uses existing `commerce_ui.dart` and `product_discover_theme.dart` tokens and preserves all `PR-*` purchase rewards / gold coin / coupon flows while binding `CM01–CM09`.
- **Implemented Modules & Flows:**
  - `cart_quote.dart` & `cart_screen.dart` (`CM01–CM02`): Explicit `CommerceProductType` (`PHYSICAL`, `DIGITAL`, `BUNDLE`), digital-only checkout without mandatory delivery address, mixed-cart physical routing & ETA preview, explicit `COMMERCE_BUNDLE_NOT_SUPPORTED` guard, and `CommerceRecoveryPlan` guidance for `COMMERCE_PINCODE_UNSERVICEABLE`, `COMMERCE_SERVICEABILITY_UNCONFIGURED`, `COMMERCE_ALLOCATION_UNAVAILABLE`, `COMMERCE_RESERVATION_EXPIRED`, `COMMERCE_RESERVATION_CONFLICT`, and `COMMERCE_ALLOCATION_REPLAN_REQUIRED`.
  - `commerce_models.dart` & `commerce_repository.dart` (`CM03–CM09`): Preserves session `Idempotency-Key` across checkout & payment retries, parses multi-seller split `UnifiedPackageSummary` cards (`FORWARD` vs `REVERSE`/RTO, AWB copy, warehouse facility, milestones), binds `CM09` payment/refund timeline strictly to `GET /api/commerce/orders/{id}` + `GET /api/commerce/orders/{id}/refund` (never Razorpay webhooks), and enforces two-step review-before-submit for cancellations (`POST /api/commerce/orders/{id}/cancel`) and returns (`POST /api/commerce/orders/{id}/returns` with `{order_item_id, quantity, reason}`).
- **Verified Evidence (`test_evidence/h4_flutter_analyze_and_test.log`):**
  - `flutter analyze lib/features/commerce test/features/commerce` -> `No issues found!`
  - `flutter test --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://localhost:8000 ...` -> **70/70 tests passed (0 failed, 0 skipped)** across `test/features/commerce/` (unit + widget) and canonical commerce/support/reward regression suites (mocked `CommerceRequest` HTTP transport).
