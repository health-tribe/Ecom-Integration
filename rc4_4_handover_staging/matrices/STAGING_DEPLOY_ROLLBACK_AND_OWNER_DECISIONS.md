# RC4.4 Staging Deploy, Rollback & Owner Decision Register

## 1. Authoritative Migration Sequence (`20261219_11 -> 12 -> 13 -> 14`)
All canonical migrations have been verified `UP -> idempotent UP -> DOWN -> RE-UP` on isolated PostgreSQL 17 databases (`healthtribe_rc4_4_consolidation_test` & `healthtribe_rc4_4_fresh_mig_test`):
- `11`: `20261219_11_oms_h2a_schema_reconciliation.sql` (Order 98)
- `12`: `20261219_12_snapshots_column_reconciliation.sql` (Order 99)
- `13`: `20261219_13_unified_oms_h2a3_closures.sql` (Order 100 — resolved H2B slot collision cleanly)
- `14`: `20261219_14_rc4_4_policy_billing_and_otp_hardening.sql` (Order 101 — OTP proof retry/supersede, 8-doc Legal Hub + Maker-Checker, Native StoreKit/Play Billing ledger & routing)

## 2. Default-OFF Production & Staging Feature Flags
Keep all flags OFF by default on initial staging roll-out until explicit owner sign-off & external credentials are configured:
- `HT_UNIWARE_ENABLED=0`
- `HT_SHIPROCKET_WRITES_ENABLED=0`
- `HT_SHIPROCKET_COD_ENABLED=0`
- `HT_COMMERCE_OPS_ENABLED=0`
- `HT_UNIFIED_WORKERS_ENABLED=0`
- `HT_APPLE_BILLING_ENABLED=0`
- `HT_GOOGLE_BILLING_ENABLED=0`
- `HT_NATIVE_BILLING_PRODUCTION_ENABLED=0`
- Admin `VITE_COMMERCE_OPS_ENABLED=false` (and subflags `false`)

## 3. Safe Rollback Procedure
1. **Application rollback:** Revert deployment tag back to `rc/rc4.3-release-consolidation-20261219` (`Backend 7cd1caec`, `Flutter bc3c771f`, `Admin fbbffd0a`).
2. **Additive DB safety:** Migrations `13` and `14` are purely additive and backward-compatible with `rc4.3` code paths (new nullable/defaulted columns and new isolated tables). Never run `_down.sql` on live staging/production databases once legal acceptances or payment transactions are written; take pre-deploy snapshot first (`pg_dump --format=custom`).

## 4. Open Owner Decisions Before App Store / Play Store Submission
1. Confirm official legal entity name, registered address, CIN, GSTIN, FSSAI (for food/supplement SKUs), and designated Grievance Officer name & telephone to publish Legal v1.1 via Admin Legal & Policies Maker-Checker UI.
2. Confirm Paid Club tier classification: keep Paid Club digital app benefits behind StoreKit / Play Billing (`DIGITAL_IOS` / `DIGITAL_ANDROID`) OR ship Paid Club tiers ONLY as physical-commerce loyalty (`COMMERCE_LOYALTY_APPROVED`) in first release.
3. Supply Play App Signing release SHA-256 certificate fingerprints for `ANDROID_SHA256_CERT_FINGERPRINTS` and Apple Team ID + App Store Connect IAP IDs.
4. Schedule physical iOS & Android device UAT run covering OTP SMS User Consent, GPS Run V2, HealthKit/Health Connect data firewall, and App Links.
