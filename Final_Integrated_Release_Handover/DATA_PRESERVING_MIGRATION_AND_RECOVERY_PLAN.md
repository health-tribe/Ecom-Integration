# Data-Preserving Migration & Operational Recovery Plan

## 1. Migration Inventory Verified (`20261219_02`)
- **Migration UP:** `canonical_repositories/backend/migrations/sql/20261219_02_club_payment_status_and_commercial_cleanse.sql`
  - Cleanses unapproved seed defaults (`49900`, `129900`, `99900` paise) on `club_membership_tiers` and JSON `club_ecosystem_snapshots` back to `0` / `[]` (`tier_type = 'FREE'` for `premium`, `'INVITATION'` for `black` until Admin publishes approved pricing).
  - Expands check constraints cleanly without dropping user tables: `club_membership_payment_intents_status_check` (`+ PENDING_CAPTURE, PARTIALLY_REFUNDED`), `club_membership_events_event_type_check` (`+ PAYMENT_PENDING_CAPTURE, PAYMENT_PARTIAL_REFUND`), and `club_payment_webhook_events_processing_status_check`.
- **Rollback Script:** `canonical_repositories/backend/migrations/sql/20261219_02_club_payment_status_and_commercial_cleanse_down.sql`
- **Isolated Verification:** Executed `UP -> DOWN -> UP` cleanly with `psql -v ON_ERROR_STOP=1` on disposable scratch DB `healthtribe_m20261219_2_scratch` (subsequently dropped), and applied live to `healthtribe_phase6_final_integration_test` (`EXIT 0`).
- **Pre-Upgrade Safety Rule:** Never run destructive `_down.sql` scripts on staging/production databases containing live member payments or orders. Always execute `pg_dump --format=custom` prior to running forward `.sql` migrations.

## 2. Operational Recovery Runbook
- **Stuck Membership Payment (`PENDING` / `PENDING_CAPTURE`):** Trigger user-scoped `POST /api/club/memberships/payment-intents/{intent_id}/recover` (idempotent; queries `fetch_razorpay_order_payments`, activates if captured, keeps pending if still authorized, or transitions to `FAILED` cleanly).
- **Abandoned Checkout / Expired Coin Holds:** Handled automatically via `_release_checkout_holds_in_cur` and `_expire_checkout_in_cur` calling `reconcile_club_reservation_for_order_in_cur(action="RELEASE")`, plus `expire_stale_club_coin_reservations()`.
- **Late Payment After Inventory Exhaustion:** `recover_checkout_payment` automatically initiates a full Razorpay fiat refund (`create_razorpay_refund_paise(..., reason="late_capture_after_expiry")`) before raising `CommerceConflict`, preventing stranded customer charges.
- **Repository Code Rollback Checkpoints:**
  - Prior Top-Up RC tag: `rc/final-top-up-closure-20261219` (`backend=35d2c97`, `admin=9db7340`, `app=e625bba`)
  - Final Sprints RC tag: `rc/final-sprints-closure-20261219` (`backend=1af03b6`, `admin=ae812ea`, `app=82db378`)
