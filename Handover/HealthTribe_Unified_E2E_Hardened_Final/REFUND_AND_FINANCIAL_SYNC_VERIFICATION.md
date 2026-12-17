# Authoritative Tracking, Refund & Financial Synchronization Verification

Verified by `qa_tools/tests/test_hardening_boundaries.py::test_live_order_tracking_progression_and_refund_sync_across_restart` and `qa_tools/run_unified_e2e_acceptance.py` (`E2E-10`, `E2E-11`, `E2E-22`, `E2E-23`, `E2E-25`).

## 1. Bidirectional Financial Resolution Sync (`_HookableQaPaymentBridge`)

- `_HookableQaPaymentBridge` (in `qa_tools/local_support_ref_server.py`) delegates non-duplicate `SUCCEEDED` `execute_customer_refund` executions to `_on_support_refund_executed` in `commerce_qa.py`.
- Executing an approved Maker-Checker `CUSTOMER_REFUND` action:
  - Updates persisted commerce order fields: `refunded_paise`, `remaining_refundable_paise`, `payment_status` (`PARTIALLY_REFUNDED` / `REFUNDED`), `refund_status`, and `refunds` ledger array (with `command_key`, `external_ref`, `operation_id`).
  - Persists idempotent command history in `refund_commands` in `qa_commerce_state.json` (or `HT_QA_COMMERCE_STATE_PATH`) and rehydrates `_executed_by_command`, `orders._orders`, and `pay_br` remaining refundable balances on server restart.
  - Rejects duplicate execution replays (`409`) and over-refund requests exceeding `remaining_refundable` (`400`/`409`/`422`), even across server restart.
- Currency invariant preserved: `1 Gold = 1,000 Silver = INR 1` (`silver_per_gold = 1000`, `paise_per_gold = 100`).

## 2. Live Order Tracking Sync (`CONFIRMED -> PARTIALLY_SHIPPED -> SHIPPED -> DELIVERED`)

- `ContextResolver._fetch_single_customer_entity` (`customer_support/middleware/context_resolver.py`) and `ChatService` (`customer_support/domain/phase4c/service.py`) now return consistent authoritative tracking fields across `/api/v1/support/customer/self-service/check` and `/chat`:
  - `order_id`, `order_number`, `status`, `updated_at`, `lines`, `shipments`, `shipment_id`, `carrier`/`courier_name`, `tracking_number`/`awb_number`, and `partial_fulfilment`.
- Verified across all four lifecycle stages (`CONFIRMED -> PARTIALLY_SHIPPED -> SHIPPED -> DELIVERED`) AND across full server restart.
