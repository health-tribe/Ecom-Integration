# Live UAT & Provider Onboarding Plan

> **Hard Guardrail:** Live mutations remain disabled (`allow_mutations=False`, `allow_cod=False`) until all onboarding prerequisites and read-only checks pass and explicit user approval is granted.

## 1. Provider Onboarding Prerequisites
### A. Unicommerce / Uniware
1. Confirm **Model A (Marketplace Channel)** integration scope with Unicommerce solutioning team.
2. Agree on `MarketplaceBaseUrl` and TLS/WAF allowlisting.
3. Confirm mandatory vs optional API set: specifically whether `POST /orders/labels`, `GET /orders/labels`, `GET /courierDetails`, `POST /orders/cancel`, `POST /orders/dispatch`, and any separate invoice/acceptance APIs are mandatory.
4. Confirm whether a single seller channel connection can mix `thirdPartyShipping=true` and `thirdPartyShipping=false` per order or remains pinned per connection.
5. Provision UAT seller test credentials (`username`/`password`) on Unicommerce UAT/staging.

### B. Shiprocket
1. Provision a dedicated API User (`Settings -> API -> Add New API User`; distinct email from panel login).
2. Configure authorized reference `channel_id` for Health Tribe.
3. Register/verify brand pickup locations (`pickup_location` nicknames and exact 6-digit pincodes) in Shiprocket panel before routing any brand warehouse.
4. Confirm multi-brand commercial agreement if one Health Tribe Shiprocket account serves multiple brand warehouses.
5. Configure opaque webhook URL (`/logistics/events/{endpoint_id}`, containing NO "shiprocket" keyword) and `x-api-key` secret in Shiprocket panel.

## 2. Phase 5A: Read-Only Verification (Zero External Side Effects)
1. **Shiprocket Read-Only Checks** (`allow_mutations=False`):
   - `POST /auth/login` -> verify token issuance.
   - `GET /settings/company/pickup` -> verify every mapped brand `pickup_location` and `pickup_pincode` matches canonical warehouse config.
   - `GET /courier/serviceability/` -> verify sample metro & non-metro pincodes and approved courier IDs.
   - `GET /ndr/all` -> verify NDR read access.
2. **Uniware Read-Only Checks** (UAT seller credentials):
   - Unicommerce calls `POST /authToken`, `GET /productsCount`, `GET /products`, and `GET /orders` against UAT environment.
   - Verify IST timestamps, 50-item pagination, SKU mapping accuracy, and zero PII/health-context leakage.

## 3. Phase 5B: Controlled Synthetic UAT Writes (Explicit Approval Required)
Execute ONLY with synthetic test SKUs, test buyer addresses, ₹1/low-value test orders, and immediate cancellation/cleanup:
1. Single-package forward order: `GET /orders` -> `POST /orders/labels` -> `create_forward` -> `assign_awb` -> `get_shipment` -> `generate_label` -> private PDF verification -> `GET /courierDetails` -> `GET /orders/labels`.
2. Explicit pickup & manifest test: approve pickup -> `schedule_pickup` -> `cancel_shipment` / `cancel_order` immediately before courier pickup!
3. Webhook loopback: verify Shiprocket test status callback hits `/logistics/events/{endpoint_id}` with valid `x-api-key`, lands in durable inbox, and reconciles without triggering any refund.
4. Multi-package partial delivery simulation and reverse return order (`create_reverse`) verification.
