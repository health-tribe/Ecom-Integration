# WIDGET VERIFICATION REPORT — STAGE 4 SHARED BRIDGE & REWARD INTEGRITY

**Primary Files:**
- Flutter: `canonical_repositories/app/lib/core/services/stage4/hydration_tracking_service.dart`, `canonical_repositories/app/lib/core/services/stage4/stage4_runtime_binding_coordinator.dart`, `canonical_repositories/app/lib/features/hydration/presentation/screens/gulp_widget_setup_screen.dart`
- Backend: `canonical_repositories/backend/schemas/hydration.py`, `canonical_repositories/backend/services/gulp_hydration_service.py`
- Shared Native Stage 4 Bridge: iOS App Group `group.com.healthtribe.app`, Android SharedPreferences (`WidgetSharedSnapshotV3`)

---

## 1. Security Hardening Applied

1. **Removal of Generic Identifiers:** Removed insecure `"gulp"` and `"hydration"` substrings from backend allowlisted widget identifiers. `TRUSTED_WIDGET_IDENTIFIERS_BY_PLATFORM` now requires platform-specific widget identifiers:
   - **iOS (`WidgetKit`):** `healthtribehydrationwidget`
   - **Android (`AppWidgetManager`):** `com.healthtribe.app.hydrationwidgetprovider`, `com.healthtribe.app/.hydrationwidgetprovider`
2. **Account & Device Binding:**
   - Flutter `HydrationTrackingService.getOrCreateDeviceId()` generates and persists a stable install-scoped device ID (scoped with account-safe cleanup on logout).
   - `WidgetVerificationRequest` carries `device_id`, `platform`, `installed_widget_details` (`WidgetInstalledEvidenceEntry` with `platform`, `widget_type`, `widget_family`, `widget_id`), `evidence_captured_at_utc`, and `evidence_source`.
   - Backend stores `widget_verified_device_id`, `widget_evidence_meta`, and verification timestamps on `public.gulp_hydration_profiles` and cross-checks device & platform consistency on revalidation and settlement.
3. **Freshness & Removal Handling:**
   - App lifecycle resume (`Stage4RuntimeBindingCoordinator.onAppResumed()`) re-collects native widget presence from the Stage 4 bridge and re-syncs with `/api/hydration/widget/verify`.
   - Active qualification requires evidence captured within **24 hours**; settlement requires evidence captured/refreshed within **6 hours** (`for_settlement=True`).
   - Missing, mismatched-device, stale, or removed widget evidence transitions an active widget task to `INTERRUPTED` (`widget_removed`) instead of continuing toward reward settlement.
4. **Shared Space & Cross-Account Safety:**
   - Reuses existing `WidgetSharedSnapshotV3`, iOS App Group, and logout cleanup (`clearForLogout`). Account switching clears cached user-bound snapshots and widget evidence before binding the newly authenticated account.

## 2. Explicit Native Platform Telemetry Limitation (Disclosed)

- **Honest Capability Disclosure:** Neither iOS `WidgetCenter.getCurrentConfigurations` nor Android `AppWidgetManager.getAppWidgetIds` guarantees continuous background telemetry over an entire 48-hour window. OS callbacks reflect **point-in-time snapshots** captured when the app is active or foregrounded.
- **Mitigation & Governance Policy:**
  - The backend explicitly returns `widget_reliability_note` in hydration state responses stating this point-in-time snapshot boundary.
  - UI surfaces `PENDING_VERIFICATION` or `INTERRUPTED` honestly when native evidence is unavailable (`UNAVAILABLE` on unsupported contexts) or stale.
  - Ordinary Gulp home-screen widget display and quick-log functionality operate independently of reward qualification.
  - Before enabling real payouts (`rewards_payout_enabled = true`) for the widget task, founder/product sign-off is required to accept point-in-time foreground-revalidated presence vs disabling financial reward on the widget card.
