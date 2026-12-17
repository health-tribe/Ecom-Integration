# SHOPIFY & COMMERCE RECONCILIATION CHECKLIST

- **API Version & Connector Preservation:** Shopify API version and `shopify/connector/` untouched during Mac Stage 5 consolidation (`local-testing` @ `e0ccb61`).
- **Catalogue / Brand / Partner Attribution:** Flutter Product Details & Support pass contextual identifiers (`order_id`, `order_line_id`, `product_id`, `sku_id`, `brand_id`, `partner_id`), while canonical backend + Support adapters must verify authoritative DB ownership/partner scope server-side (never trusting client claims).
- **Order Placement -> Tracking -> Support:** Unified IDs tested end-to-end across local QA commerce & Customer Support (`E2E-05`..`E2E-15`, `E2E-27` HMAC webhook partial fulfilment + replay idempotency). Canonical live cutover pending Windows M1–M4 enablement (`SHOPIFY_INTEGRATION_ENABLED`).
- **Fulfilment / Refunds / Returns / Maker-Checker:** Support Financial Resolution `resolution_actions` + `action_approvals` bind to `execute_refund_fn`, `cancel_order_fn`, `create_return_fn` via `CanonicalCommerceActionAdapter`.
- **Wallet Settlement & Conversion:** Enforces `1 Gold = 1,000 Silver = INR 1`; `wallet_refresh` triggered cleanly after checkout (`commerce_controller.dart`) and payment recovery (`wallet_conversion_service.dart`).
