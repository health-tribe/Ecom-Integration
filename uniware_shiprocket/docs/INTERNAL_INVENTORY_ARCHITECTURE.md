# Unified Internal Inventory Architecture (Phase 5C / Phase 6A Hardened)

## 1. Design Principles
- **Single Canonical Stock Store (`RV-22`):** Reuses `public.commerce_inventory_balances`, `commerce_inventory_reservations`, and `commerce_inventory_ledger` (`20261208_01`) as the single authoritative stock ledger. In PostgreSQL, `commerce_integration_internal_inventory` anchors every `(seller_id, facility_id, sku_id)` pool via `balance_id` to `commerce_inventory_balances(id)` (`fn_ci_internal_inventory_guard`) so facility totals never exceed canonical `on_hand` and stock is never duplicated.
- **Single Authoritative Pool Rule:** Each `(seller_id, facility_id, sku_id)` pool has **exactly one** `authoritative_source IN ('INTERNAL', 'SHOPIFY', 'UNIWARE')` with `authority_generation` fencing.
- **Zero Double-Counting:** When `authoritative_source == 'INTERNAL'`, external observations from Shopify, Uniware, or CSV reports are recorded in `external_observed_qty` / `external_observed_at` strictly as **advisory metrics** and NEVER overwrite or add to `on_hand_qty`. When `authoritative_source IN ('SHOPIFY', 'UNIWARE')`, external observations reconcile into `on_hand_qty` using monotonic watermark enforcement (`RV-01`).

## 2. Stock Accounting & Available-To-Promise (ATP)
Implemented in [internal_inventory.py](file:///Users/nirmalapanchole/health-tribe-integrations/uniware_shiprocket/commerce_integrations/internal_inventory.py) and drafted in PostgreSQL table `public.commerce_integration_internal_inventory` ([20261219_02_unified_oms_logistics.sql](file:///Users/nirmalapanchole/health-tribe-integrations/uniware_shiprocket/migrations/20261219_02_unified_oms_logistics.sql)):

$$\text{ATP} = \begin{cases} 0 & \text{if } \text{suspended} = \text{true} \text{ or } \text{authority\_enabled} = \text{false} \\ \max(0,\; \text{on\_hand\_qty} - \text{reserved\_qty} - \text{safety\_stock\_qty} - \text{quarantined\_qty}) & \text{otherwise} \end{cases}$$

- **Reservation Lifecycle (`RV-17`):**
  - `reserve(...)`: enforces bounded positive TTL (`1 .. 3600` seconds), expires lapsed holds for the pool inline, blocks replay of `EXPIRED`/`RELEASED` checkouts, and enforces `UNIQUE (partner_id, facility_id, sku_id, checkout_id)`.
  - `commit_reservation(...)`: requires `payment_verified=True`; fails closed if `now >= expires_at` (transitions to `EXPIRED`, restores `reserved_qty`, persists `late_payment_exceptions` for reallocation or approved refund, never decrements `on_hand_qty` or releases order); revalidates `authority_generation`, `suspended`, and sellable stock on commit.
  - `release_reservation(...)`: atomic idempotent release returning stock to ATP without double-decrementing on replay.
- **Batch, Expiry, Shelf-Life, Quarantine & Recall (`RV-18`):**
  - `sku_shelf_life_rules` parameterizes approved SKU `min_shelf_life_days` (default `0`, no invented commercial policies); batches with `expiry_date <= as_of_date + min_shelf_life_days` are automatically excluded from ATP.
  - Recalls and quarantines succeed **even when active reservations exist** (`quarantined_qty <= on_hand_qty`), immediately suspending overlapping pools (`ATP = 0`), populating `batch_recall_impacts` to block fulfilment/dispatch, and requiring independent QA (`actor_id != quarantined_by`) in `release_batch_quarantine` (recalled/expired batches cannot be released).
  - `transfer_stock(..., batch_code=...)` blocks recalled/expired/sub-shelf-life batches and traces lot quantities across facilities.
- **Generation-Fenced Authority Switching (`RV-19`):**
  - Switching `authoritative_source` is blocked while `reserved_qty > 0` (`AuthorityConflictError`); once drained, switching increments `authority_generation`, sets `authority_enabled = False` (`ATP = 0`), wipes prior `on_hand_qty` and external watermarks (`external_observed_qty/at/source_version`), records generation history in `inventory_authority_generations`, and rejects stale generation replays until fresh authoritative stock is applied or `complete_authority_switch` is confirmed.
