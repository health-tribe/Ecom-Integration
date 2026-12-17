# SAFETY PRIORITY RECONCILIATION REPORT

**Date:** 2026-12-17  
**Trigger Finding:** Screenshot `actual_03_ops_dashboard_after_refresh.png` displayed `P0 Safety Escalations: 1`, `P0/P1 count` in the safety bucket `0`, and the corresponding `FOOD_SAFETY` ticket with `priority: P3`.

---

## 1. Root Cause Analysis (Multi-Layer)

1. **Authoritative Escalation Omission in `TicketService.create_ticket()` (`customer_support/domain/tickets/service.py:166-195`):**
   - `CustomerTicketCreateBody` (`api/schemas.py:38-39`) defaults incoming REST calls to `priority = Priority.P3, severity = Severity.MEDIUM` when the caller omits priority (as in `qa_tools/run_actual_host_e2e.py` Scenario E).
   - Although `CategoryService` defines safety-critical categories (`FOOD_SAFETY` / `FOOD_SAFETY_ALERT` with `is_safety_critical = True`, `default_priority = Priority.P0`, `default_severity = Severity.CRITICAL`), `TicketService.create_ticket()` persisted raw `request.priority` (`P3`) without enforcing authoritative `is_safety_critical` / `safety_escalated` / `is_safety_urgent` elevation.
   - As a direct consequence, the `FOOD_SAFETY` ticket in Scenario E persisted as `P3` (`MEDIUM`) and matched the standard `P3-STD` SLA instead of continuous 24x7 `P0-SAFETY` (`600s` / `3600s`).
2. **Dashboard Bucket Aggregation Mismatch (`customer_support/persistence/sqlite_admin_ops.py:760-762, 1270` & `OperationsDashboardScreen.tsx:85-90`):**
   - `compute_dashboard_intelligence` computed `p0_safety_tids` using `t["priority"] == "P0" or t["domain_category"] == "FOOD_SAFETY"`, sweeping any `P3` `FOOD_SAFETY` ticket into the `"P0 Safety Escalations"` card (`1`) and `prio:p0-safety` bucket (`distinct_open_ticket_count: 1`), while `p0_p1_count` checked `priority in ("P0", "P1")` (`0`) and the drill-down `filter_preset` searched `{"priorities": ["P0"]}` (`0` matching rows!).

---

## 2. Clean Corrections Applied (Preserving Approved Policy)

1. **Follow Authoritative Escalation Rules without Blind `FOOD_SAFETY` Over-Escalation (`customer_support/domain/tickets/service.py`):**
   - When `cat.is_safety_critical` or `subcat.is_safety_critical` is `True`, or `metadata["safety_escalated"] is True`, or `metadata["is_safety_urgent"] is True`, `TicketService.create_ticket()` authoritatively elevates `priority = Priority.P0`, `severity = Severity.CRITICAL`, and records `pinned_meta["safety_escalated"] = True`.
   - Non-safety-critical `FOOD_SAFETY` categories (`is_safety_critical = False` with non-urgent `P2` inquiry) **remain `P2`** — preserving *"Not every FOOD_SAFETY ticket must automatically become P0; follow authoritative escalation rules"*.
2. **1:1 Consistency Across Dashboard, Buckets, Reports, Drill-Down, SLA, Callbacks & Suppression:**
   - `sqlite_admin_ops.py:760` (`p0_safety_tids`) and `OperationsDashboardScreen.tsx:87` now strictly align on `priority == "P0"` (so `p0_safety` == `prio:p0-safety.distinct_open_ticket_count` == `prio:p0-safety.p0_p1_count` == `priorities: ["P0"]` search drill-down == continuous 24x7 `P0-SAFETY` SLA clock).
   - `sqlite_admin_ops.py:1270` (`daily-operations`) separates `p0_safety_open` (`priority == "P0"`) from `food_safety_non_p0_open` (`domain_category == "FOOD_SAFETY" and priority != "P0"`), while `ISSUE_CATEGORY` buckets accurately surface non-P0 `FOOD_SAFETY` items.
   - Ordinary callback operating windows (`09:00–12:00`, `12:00–15:00`, `15:00–18:00 IST`) remain unchanged.

---

## 3. Canonical Backend Dependency for Windows

- Ensure `TicketService` in the Windows canonical cutover uses our updated `customer_support/domain/tickets/service.py` and `admin_ops` repository equivalent (`p0_safety_tids` strictly counting authoritative `P0` tickets while keeping `is_safety_critical` category metadata seeded in PostgreSQL `ticket_categories`).

## 4. Verification

- Added `test_safety_priority_consistency_and_non_urgent_separation` in `customer_support/tests/test_admin_extensions_acceptance.py` (`14/14` passed).
- Tightened `qa_tools/run_actual_host_e2e.py` Scenario E to assert `priority == "P0"`, continuous P0 bucket parity (`p0_p1_count == distinct_open_ticket_count >= 1`), drill-down match, and `has_safety_escalation == True`.
