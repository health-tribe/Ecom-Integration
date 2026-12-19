# Admin Configurability & Backend Contract Requirements

> **Integration Principle:** Do NOT build a separate disconnected Admin app. Mount these capabilities inside the existing Web Admin shell (`canonical_repositories/admin`) using canonical RBAC (`commerce_integration_role_grants`).

## 1. Backend Router Contract (`uniware_shiprocket/commerce_integrations/admin_contracts.py`)
Mounted under `/api/v1/commerce-ops` with `allow_mutations=False` by default:

| Capability Area | Endpoint | Allowed Roles | Partner Scope | Notes |
|---|---|---|---|---|
| Connection List | `GET /partners/{partner_id}/connections` | All integration read roles (`CUSTOMER_CARE`, `OPERATIONS_ADMIN`, `FINANCE_ADMIN`, `TECHNICAL_ADMIN`, `SUPER_ADMIN`) | `GLOBAL` or matching `SELLER` grant | Never returns credentials/secrets |
| Read-Only Verify | `POST /partners/{partner_id}/connections/{connection_id}/verify` | `OPERATIONS_ADMIN`, `TECHNICAL_ADMIN`, `SUPER_ADMIN` | Scoped | Triggers safe read-only check (e.g., Shiprocket `get_pickup_locations`) |
| Capability Config | `PUT /partners/{partner_id}/connections/{connection_id}/capabilities` | `TECHNICAL_ADMIN`, `SUPER_ADMIN` | Scoped | Gated by `allow_mutations`; partial update (`exclude_none=True`), `third_party_shipping`, `split_across_warehouses`, `expected_generation` CAS (`HG-02`) |
| Warehouse Mapping | `PUT /partners/{partner_id}/warehouses` | `OPERATIONS_ADMIN`, `TECHNICAL_ADMIN`, `SUPER_ADMIN` | Scoped | Maps `facility_id`, `pickup_location`, `pickup_pincode`, `oms_connection_id`, `expected_pickup_id`, `expected_generation`, positive unique `approved_courier_ids` (`HG-03`) |
| Sub-orders & Shipments | `GET /partners/{partner_id}/suborders` | All integration read roles | Scoped | Typed `ALLOWED_SUBORDER_STATUSES` filter (`HG-07`); parent order, sub-order, package, AWB, courier, status (never raw label URLs) |
| Pickup Approval | `POST /partners/{partner_id}/pickup-approvals` | `OPERATIONS_ADMIN`, `TECHNICAL_ADMIN`, `SUPER_ADMIN` | Scoped | Explicit warehouse gate (`pickup_approved_by`/`at`/`remarks` in PG `HG-04`) required before `schedule_pickup` |
| Exceptions & Manual Queue | `GET /partners/{partner_id}/exceptions` | All integration read roles | Scoped | Typed `ALLOWED_EXCEPTION_STATUSES` filter (`HG-07`); NDR, RTO, stale/conflicting inventory, `UNCERTAIN` operations |
| Resolve Exception | `POST /partners/{partner_id}/exceptions/{exception_id}/resolve` | Action-specific (`BIND_EXISTING`: `OPS_ROLES`; `DISMISS`/`ESCALATE_*`: `OPS` or `FINANCE`) | Scoped | Requires `external_order_id` for `BIND_EXISTING` + optional `expected_version` (`HG-05`, never auto-retries blind writes) |
| Monitoring Health | `GET /partners/{partner_id}/monitoring` | All integration read roles | Scoped | API success/429 counts, webhook inbox lag, pending/uncertain operations (`REPORT_ROLE_TO_CANONICAL_ROLE` parity `HG-07`) |
| Commercial Shipping Policy | `PUT /partners/{partner_id}/commercial-shipping-policy` | `FINANCE_ADMIN`, `SUPER_ADMIN` | Scoped | Base policy vs strict SKU override (`sku_id` rejects base-only fields while preserving `0`, `HG-06`) |

## 2. Existing Admin UI Integration Plan (Pending Approval)
- Extend `canonical_repositories/admin/src/components/admin/seller/` (alongside `SellerApplicationsManager.tsx`, `DeliveryPolicyEditor.tsx`) with:
  1. **Integration Connections & Capabilities** panel (Shopify / Uniware / Shiprocket / Brand-managed).
  2. **Warehouse & Pickup Location Mapping** editor + read-only serviceability check.
  3. **Fulfilment & Pickup Operations** queue (sub-orders, packages, AWB, private label download proxy, pickup & manifest approvals).
  4. **Exceptions & Reconciliation Queue** integrated with `/support-admin/*` (`SupportAdmin.tsx`) for NDR/RTO/delay/uncertain ops.
  5. **Commercial Shipping & Settlement Inputs** (`FINANCE_ADMIN`-only).
