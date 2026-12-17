# Brand Attribution & Authorization Verification (`partner-1` vs `partner-forme`)

Verified by `qa_tools/tests/test_hardening_boundaries.py::test_dual_brand_multi_partner_attribution_and_chat_clarification`, `test_cors_allowlist_and_admin_rbac_partner_scoping`, and Playwright E2E `e2e_02_forme_brand_bucket.png`.

## 1. Dual-Brand / Dual-Partner Registry

- **`partner-1` (`PureFuel Wellness`)**: Owns PureFuel / HealthTribe QA products (`prod-cocoa-protein-500g`, `prod-omega3-60`, `prod-magnesium-90`, `prod-matcha-100`).
- **`partner-forme` (`FORME Nutrition`)**: Owns FORME Nutrition demo brand (`DEMO_FORME`) and SKUs `DEMO_FORME_BCAA_CL_300G` (`DEMO_FORME_BCAA`) and `DEMO_FORME_PB_DCC` (`DEMO_FORME_PROTEIN_BAR`), with dedicated token `partner-forme-token-1`.
- Previously misattributed `qa_forme_demo.json` (`partner-1`) corrected to `"partner_id": "partner-forme"`, `"seller_name": "FORME Nutrition"`.

## 2. Multi-Brand Order & Ambiguous Complaint Handling

- Mixed-brand checkouts (`prod-cocoa-protein-500g` + `DEMO_FORME_PROTEIN_BAR`):
  - Preserve per-line `brand_id`, `brand_name`, `partner_id`, `sku_id`, and `product_id`.
  - Set order-level `is_multi_partner = True`, `partner_id = None`, `partner_ids = ["partner-1", "partner-forme"]`.
  - Clear `(EntityType.ORDER, oid, None)` fallback attribution in `cat_attr` and `partners` so item 0's partner NEVER leaks onto other lines.
  - Register per-partner `FulfilmentUnit` slices in `FulfilmentUnitResolver`.
- **Chat Ambiguity Clarification (`customer_support/domain/phase4c/service.py`)**:
  - Order-level consequential complaints on multi-partner orders without `line_id` or unambiguous product/brand mention return `response_type = "CLARIFICATION"` (`clarification_reason = "AMBIGUOUS_MULTI_PARTNER_ORDER"`) listing `clarification_options` for customer disambiguation.
  - Full-order cancellation (`order.cancel_request`) and safety escalation (`safety.immediate_escalate`) remain unblocked (keeping existing Stage-5 `E2E-47` passing 199/199).

## 3. Cross-Partner RBAC Isolation

- `partner-1` (`partner-token-1`) receives HTTP `403` when:
  - Simulating fulfilment or modifying stock for `DEMO_FORME_BCAA` / FORME-only orders.
  - Creating a `partner-1` support subcase against a FORME-only order.
  - Viewing `partner-forme` partner cases (`/api/v1/support/partners/partner-forme/cases/{id}`).
- Web Admin Dashboard & `DEMO_FORME` Brand Bucket accurately count FORME-attributed tickets and restrict `PARTNER_ADMIN` strictly to Partner Cases (`Partner Cases (PTR)`).
