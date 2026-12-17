# Customer Support Callback Operating Policy (`Asia/Kolkata`, `09:00–18:00`)

## 1. Authoritative Default Policy
- **Timezone:** `Asia/Kolkata` (`IST`, UTC+05:30).
- **Default Working Days & Hours:** Monday–Friday `09:00–18:00 IST`. Saturday and Sunday are off (`[]`) unless explicitly enabled by an authorized Admin (`CHANNELS_CONFIGURE`).
- **Configured Holidays:** Admin-managed `YYYY-MM-DD` list excluded from eligible working dates.
- **Three Concrete Scheduling Windows (Max 3):**
  1. `09_12` — **9 AM–12 PM** (`09:00–12:00` IST)
  2. `12_15` — **12 PM–3 PM** (`12:00–15:00` IST)
  3. `15_18` — **3 PM–6 PM** (`15:00–18:00` IST)
- **Advisory Customer Preference:** `Any available window (9 AM–6 PM IST)` (`ANY_AVAILABLE`) is accepted as an **advisory** customer preference only — rejected if submitted as a concrete Admin `scheduled_slot_id`, never treated as a 4th scheduling slot.

## 2. Customer Intake, Capacity & Operating-Hours Enforcement
- **Customer Channel Metadata (`GET /api/v1/support/customer/human-channels`):** Returns `within_operating_hours`, `operating_timezone`, `opening_time`, `closing_time`, `working_days`, `holidays`, `next_working_day_iso`, `eligible_slots` (with per-slot `capacity`, `booked_count`, `remaining_capacity`, `available`, `unavailable_reason`), and `any_available_options`.
- **24x7 Customer Submission Across OOH / Holidays:** Customers can always submit a callback request outside working hours for the next eligible working slot without being blocked. Preferred windows remain strictly `preferred_window_is_advisory = true` (`confirmed_appointment_guaranteed = false`).
- **Atomic Capacity Enforcement:** Creating, rescheduling, or Admin scheduling a concrete slot runs inside `BEGIN IMMEDIATE` / transactional lock verifying active count `< slot_capacity_limit`, returning `HTTP 409 Conflict` when full.
- **Normal Execution Guard & P0 Safety Bypass:** Manual/normal (`is_safety_urgent = false`) callback execution attempts outside configured operating hours or on holidays are rejected (`HTTP 422`), whereas urgent **`P0` safety complaints (`is_safety_urgent = true`)** are **never delayed or blocked** by callback operating hours, holidays, or capacity limits.

## 3. Legacy Out-of-Hours Records, Centralized Queue & Controlled Reschedule
- Open existing callbacks created under older hours (e.g., after `18:00` IST or on disabled Sat/Sun) are automatically flagged in API/Admin views with `legacy_out_of_hours = true`, `reschedule_recommended = true`, and `legacy_reason`.
- Centralized Callback Operations Queue (`GET /api/v1/support/admin/callbacks/queue`) supports `>200` callbacks with views (`ALL`/`MY_QUEUE`/`UNASSIGNED`/`DUE_TODAY`/`OVERDUE`/`URGENT_P0`/`FOLLOW_UP`/`LEGACY_OOH`/`COMPLETED`), pagination, executive & window workloads, Supervisor+ `POST /admin/callbacks/bulk-assign` (OCC per item), audited manual `tel:` reveal (`POST /admin/callbacks/{id}/contact-reveal`, `403` for `COMPLIANCE_OFFICER` / Partner), `13` structured attempt outcomes + optional `next_action`, `enquiry_only` resolution without spurious tickets, and `POST /admin/callbacks/{id}/link-ticket` (`LINK_EXISTING`/`CREATE_TICKET`/`ESCALATE_SAFETY`).
- Authorized Admins filter `?legacy_only=true` and schedule/reschedule into a valid IST slot via `POST /api/v1/support/admin/callbacks/{id}/assign` (`scheduled_slot_id` + OCC `expected_row_version`), preserving complete append-only `callback_events` history without rewriting historical records.
