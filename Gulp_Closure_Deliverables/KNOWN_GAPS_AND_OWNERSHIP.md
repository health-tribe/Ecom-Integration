# KNOWN GAPS, PLATFORM LIMITATIONS & OWNERSHIP

## Pending Native & Founder Physical Verification (`PENDING_FOUNDER_UAT` / `PENDING_NATIVE_VERIFICATION`)
1. **Live iPhone 15 Physical Gulp Walkthrough:** Interactive SwiftUI `HealthTribeHydrationWidget` pinning on iOS Home Screen, OS-level Apple Health (`HealthKit`) water sample import + read-only UI check, local notification CTA routing from Lock Screen/Notification Center, and 48h test-clock simulation require founder execution on `Admin’s iPhone` (see `NATIVE_DEVICE_UAT_RUNBOOK.md`).
2. **Android Native Device Verification:** `HydrationWidgetProvider` updates in `Stage4AdvancedWidgetProviders.kt` compiled via existing project structure, while `flutter analyze` & widget/unit tests passed on macOS; physical Android Glance widget quick-log & Health Connect read-only import remain `PENDING_NATIVE_VERIFICATION` on Android hardware.
3. **Live Chrome DevTools Admin Browser Session:** Live interactive inspection of `http://127.0.0.1:4176/` via the `browser` subagent could not attach because the local Google Chrome instance did not have `DevToolsActivePort` enabled (`chrome://inspect/#remote-debugging`). Web Admin rendering, Silver/Gold invariant math, Maker-Checker controls, and build integrity were instead verified via TypeScript (`tsc --noEmit`), Vite production build (`npm run build`), and React Testing Library (`npm test -- --run`: `13` files, `85/85` tests passing including `src/test/gulp-admin.test.tsx`).

## Pending Policy & Compliance Approvals (`PENDING_POLICY_APPROVAL`)
1. **Gulp Wallet Reward Payouts (`rewards_payout_enabled`):** Seeded `v1` campaign ships with `rewards_payout_enabled = false`. Enabling live wallet credits requires Founder/Finance sign-off and Maker-Checker `PUBLISHED` transition in Admin.
2. **Push Notification Permission Incentives (`alerts` task):** Disabled by default (`tasks_config.alerts.enabled = false`) pending Apple App Store & Google Play compliance review regarding rewarding OS notification opt-ins.
3. **Existing Global Constraints Preserved:** Official running reward kill switch remains ON/disabled; Figma `Trek`, `Ping`, `Poke`, `Buddy` journeys remain out of scope; hardware sensor attestation remains unimplemented/disclosed for Health Connect/HealthKit.

## Ownership & Isolation Boundaries Respected
- Agent 1's QA runtime (`8765`, `4173`, `4175`) and `healthtribe_test` DB were left untouched.
- Windows backend team's Shopify branch/work was not modified.
- Zero remote Git pushes, zero AWS/staging/production writes, and zero real reward payouts were executed.
