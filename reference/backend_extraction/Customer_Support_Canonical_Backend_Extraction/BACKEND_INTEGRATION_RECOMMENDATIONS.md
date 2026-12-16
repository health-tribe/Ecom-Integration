# Health Tribe — Integration Recommendations (`BACKEND_INTEGRATION_RECOMMENDATIONS.md`)

## 1. Deployment & Process Model
- Mount Customer Support as a modular package inside the same FastAPI process (`backend/main.py`) once ready, sharing `core/auth_deps.py::get_current_user` and PostgreSQL (`support` schema in the same `healthtribe` database).
- **Prefer direct Python service calls** (via `run_in_threadpool` or shared `cur` transactions) over internal HTTP calls between Support and Commerce/Wallet/Identity.

## 2. What Can Be Built Now in the Standalone Support Module
- Support ticket, message, SLA, business calendar, escalation policy, and support audit trail tables in a dedicated `support` PostgreSQL schema.
- `CustomerIdentityProvider` adapter wrapping `core/auth_deps.py::get_current_user` and `core/canonical_identity.py`.
- `OrderContextProvider` & `FulfilmentUnitResolver` adapters wrapping `services/commerce_orders.py::list_user_orders` / `get_user_order`.
- `RewardsWalletBridge` read-only adapter wrapping `services/wallet_service.py`.
- `NotificationDeliveryProvider` adapter wrapping `integrations/notification_delivery.py::create_app_notification`.
- `EvidenceStorageProvider` adapter wrapping `integrations/storage.py` (with a new `support-evidence` private bucket).

## 3. Changes Requiring Canonical Backend Development
1. **Granular RBAC (`ActorAuthorizationProvider`)**: Extend `public.user_roles` or add `support_roles`/`permissions` so `CUSTOMER_CARE`, `SUPPORT_SUPERVISOR`, `FINANCE_ADMIN`, `PARTNER_AGENT` do not require full `admin` role.
2. **Ad-Hoc Partial Refunds & Maker-Checker (`PaymentFinancialBridge` / `SupportApprovalBridge`)**: Add canonical partial-refund endpoint/service independent of `commerce_order_returns`, plus two-step approval.
3. **3PL / Shipment Tracking Fields (`ShipmentTrackingBridge`)**: Add `awb_number`, `courier_name`, `tracking_url`, `estimated_delivery_at`, `actual_delivery_at`, and granular delivery statuses to `commerce_shipments`.
4. **Diagnostics & Devices Modules**: Build `DiagnosticsContextBridge` and `DeviceContextBridge` (currently 0% implemented).
5. **Domain Event Outbox**: Add transactional outbox for order, shipment, refund, and reward events.
6. **Account Deletion Hold**: Block `account_erasure_service.py` when an open support dispute/chargeback exists (`RETAIN_IF_HOLD` integration).
