# PENDING DEPENDENCIES & OWNERSHIP

1. **Windows Backend Team (`PENDING_WINDOWS_BACKEND_SYNC`):**
   - Mount `customer_support/` (`02_BACKEND/adapters/canonical_support_router_mount_and_adapters.py`) and apply `02_BACKEND/migrations/0001_create_support_schema_up.sql` alongside `20261217_01_stage3_dynamic_configuration.sql` (note filename prefix ordering with `20261217_01_commerce_integration_m1_core.sql`).
   - Package `shopify/connector/` onto backend `PYTHONPATH` (`routers/commerce_shopify.py` imports `connector.admin_api`) and exclude tracked PII SQL backups (`database_backup.sql`, `scripts/restore/database_backup.sql`, `backups/`) via `migrations/uat/remediate_tracked_pii_backups.ps1`.
   - Implement canonical endpoints for `/api/hydration/*`, `/api/running/sessions/chunk-upload` (>20k points), `/api/live-activities/push-token` + order-delivery APNs pushes, `/api/social/ping` (KliK workout buddy nudge), and Stage 3 widget enums (`klik_yap_quick`, `personalized_suggestion`).
   - Run the legacy 31-case backend DB suite against full RDS/Supabase `auth.users` schema.
2. **Android CI Runner (`BLOCKED_ENV` on Mac):**
   - Execute `./gradlew :app:compileDevDebugKotlin :app:processDevDebugResources` in an Android SDK-equipped environment.
3. **Founder Governance & Physical UAT (`PENDING_FOUNDER_POLICY`, `PENDING_PHYSICAL_DEVICE_UAT`):**
   - Approve visual widget layouts (`05_VERIFICATION/screenshots/01_stage4_all_widgets_and_live_activities.png`) before turning `advancedWidgetsEnabled` / `liveActivitiesEnabled` / `orderDeliveryLiveActivityEnabled` from `false`.
   - Approve policy for Official Running Challenge Rewards (`false`), Gold Paid Membership / Voucher Redemption (`false`), and KliK Trek / Ping releases.
   - Authorize installing consolidated Stage 5 build on `Admin’s iPhone` when ready to replace the Stage 1 demo/UAT build, and run physical camera/mic/GPS/Dynamic Island UAT.
