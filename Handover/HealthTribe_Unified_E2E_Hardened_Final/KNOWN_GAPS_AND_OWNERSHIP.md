# Known Gaps, Policy Decisions & Ownership

| Item | Status / Scope | Owner |
|---|---|---|
| Canonical PostgreSQL Runtime Wiring | `0001_create_support_schema_up.sql` DDL (52 tables, 76 indexes, 29 triggers) is verified; live QA runtime uses SQLite (`qa_device_uat.db`) + JSON (`qa_commerce_state.json`). Async PG repositories + Cognito + S3 runtime mount in extracted backend remains pending canonical repo deployment. | Backend Platform Team |
| Production Payments & Live Shopify Writes | Intentionally simulated using local QA Razorpay simulator & HMAC-signed Shopify QA webhook adapter (`PASS_SIMULATED_EXTERNAL_BOUNDARY`). Zero real customer debits or live Shopify API mutations performed. | Commerce / Infra Team |
| Support Refund Wallet Clawback & Auto-Restock Policy | Executing a support `CUSTOMER_REFUND` updates order `refunded_paise`, `remaining_refundable`, `refund_status`, and payment ledger cleanly without inventing unapproved coin-clawback or restock policies. Explicit Product/Finance sign-off is required before automating Gold Coin reversal or Shopify restock on partial refunds. | Product & Finance Leads |
| Physical iPhone Founder UAT (`UAT-DEVICE-01`, `UAT-DEVICE-02`) | Hardened build `48a3afb` installed on physical iPhone (`00008120-000A4D2036C3A01E`) pointing to `http://192.168.1.16:8765`. Interactive camera/mic permission prompts, OCR/Voice capture, and full visual walkthrough on device remain `PENDING_FOUNDER_UAT`. | Founder (`Admin's iPhone`) |
| Pre-Existing Host Challenge Regression (`test/challenges_integration_regression_test.dart`) | Pre-existing failure (`2.1 Active scenario: Found 0 widgets with text "Day 8 of 30"`) left untouched per scope boundaries (`legacy/Running/Challenges` audit owned separately). | Challenges Audit Workstream |
| Session-Only Wishlist | Product heart control remains intentionally session-only (no wishlist backend service exists in canonical commerce). | Commerce Product Team |
| Unrelated Legacy Modules | Running, Widgets, KliK UI, and Membership flows were preserved unmodified without redesign. | Legacy Audit Agent |
