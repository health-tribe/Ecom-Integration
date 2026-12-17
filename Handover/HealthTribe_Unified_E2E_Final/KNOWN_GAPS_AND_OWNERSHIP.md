# Known Gaps & Ownership Matrix

| Area | Gap / Boundary | Current QA Behavior | Production Owner / Requirement |
|---|---|---|---|
| Wishlist Persistence | Host backend has no persistent wishlist table/API in this release | `CommerceController.favorites` is explicitly session-only (`in-memory`) | Commerce Backend team if persistent wishlist is scoped in future phase |
| Payment Gateway | Real Razorpay capture & customer debits are not authorized in local QA | Explicit QA simulator via `/api/commerce/checkouts/{id}/initiate-payment` & `verify-payment` with persisted local state | Payments Backend (`Razorpay` webhook secret + live verification) |
| Shopify Write Path | Live Shopify partner writes & real outbound deliveries are blocked | Sanitized local simulator `/api/commerce/admin/orders/{id}/simulate-fulfilment` + HMAC-verified replay-safe `/api/commerce/webhooks/shopify` + `shopify/connector/` tests | Commerce / Shopify Integration team (PG connection metadata + KMS secrets) |
| Customer Support & Commerce DB Runtime | PostgreSQL 17 DDL (`0001_create_support_schema_up.sql`, 52 tables) verified independently in PG 17 | Local UAT backend (`run_qa_backend.py`) runs SQLite (`qa_device_uat.db`) + JSON state (`qa_commerce_state.json`) | Platform Backend to mount `canonical_integration_kit/adapters/` onto canonical FastAPI + PG 17 |
| Pre-Existing Host Challenge Regression | `test/challenges_integration_regression_test.dart` (`2.1 Active scenario` / Day 8 of 30) fails identically on base `main` (`5e07423`) | Documented as pre-existing unrelated host failure; commerce, care, ML, meal, engagement, running & security regressions pass | Challenges module owner |
| Outbound Notifications / Voice | Real SMS/OTP, Push & PSTN calls disabled in QA | QA OTP (`123456`) and callback disposition state persisted locally | Messaging / Telephony provider integration |
