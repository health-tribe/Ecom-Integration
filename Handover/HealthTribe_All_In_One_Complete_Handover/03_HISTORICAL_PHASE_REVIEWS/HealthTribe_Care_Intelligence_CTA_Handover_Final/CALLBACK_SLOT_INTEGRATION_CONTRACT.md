# Callback Slot Integration Contract (`09:00–12:00`, `12:00–15:00`, `15:00–18:00` IST)

**Status:** **PROPOSED COORDINATED CHANGE (NOT YET ACTIVATED IN HOST PRODUCTION)**  
The existing working `CallbackPreference` (`anyTime`, `morning 09-12`, `afternoon 12-16`, `evening 16-20`) in `Health-Tribe-App-integration` remains intact until the Customer Care & Admin agent coordinates both backend and Admin settings alongside the frontend patch.

---

## 1. Agreed Operating Policy & Slots
- **Timezone:** `Asia/Kolkata` (`IST`, UTC+05:30).
- **Daily Operating Hours:** `09:00–18:00` (`Asia/Kolkata`). No automated or manual callback execution outside operating hours.
- **Customer Preferred Advisory Windows:**
  1. `09:00–12:00 IST` (`CallbackPreference.morning`)
  2. `12:00–15:00 IST` (`CallbackPreference.afternoon`)
  3. `15:00–18:00 IST` (`CallbackPreference.evening`)
  4. `Any available window (09:00–18:00 IST)` (`CallbackPreference.anyTime`)

---

## 2. Backend Authority vs Frontend Advisory Responsibilities
- **Strictly Backend Authoritative (`customer_support/domain/phase4c/callback_service.py` & PostgreSQL channel config):**
  - Working days & holidays (`operating_hours`, `holidays` — never hardcoded in Flutter).
  - Real-time operating hours evaluation (`is_within_operating_hours`).
  - Available slots, per-slot capacity, working date validation, actual callback scheduling, agent assignment, and rescheduling limits.
  - Authoritative callback lifecycle states (`REQUESTED`, `ASSIGNED`, `SCHEDULED`, `IN_PROGRESS`, `COMPLETED`, `CANCELLED`).
- **Required Rules:**
  - Customers **may** submit callback requests outside `09:00–18:00 IST` (queued for the next eligible working window).
  - Preferred windows are **strictly advisory** (`preferred_window_is_advisory = true`, `confirmed_appointment_guaranteed = false`) and must never be rendered as guaranteed appointments.
  - **Urgent P0 Safety Complaints** (`safety_intake_unblocked = true`, `safety_bypass_available = true`) must NEVER block on callback channel capacity or operating hours.
  - No second scheduling engine may be added inside `healthtribe_care_intelligence`.

---

## 3. Proposed Backend Response Extension (`GET /api/v1/support/customer/human-channels`)
Extend `CALLBACK_REQUEST` capability payload in `HumanSupportService.get_human_channel_capabilities()` to advertise authoritative slots so the Flutter client never hardcodes calendar dates or holidays:

```json
{
  "CALLBACK_REQUEST": {
    "enabled": true,
    "within_operating_hours": false,
    "operating_timezone": "Asia/Kolkata",
    "operating_window": ["09:00", "18:00"],
    "preferred_window_is_advisory": true,
    "confirmed_appointment_guaranteed": false,
    "safety_bypass_available": true,
    "eligible_slots": [
      { "slot_id": "09_12", "label": "09:00–12:00 IST", "start_iso": "...", "end_iso": "...", "available": true },
      { "slot_id": "12_15", "label": "12:00–15:00 IST", "start_iso": "...", "end_iso": "...", "available": true },
      { "slot_id": "15_18", "label": "15:00–18:00 IST", "start_iso": "...", "end_iso": "...", "available": false }
    ],
    "next_working_day_iso": "2026-12-17"
  }
}
```

## 4. Proposed Frontend Diff
Deliverable patch: [04_callback_slots_contract_proposal.patch](file:///Users/nirmalapanchole/health-tribe-integrations/healthtribe_care_intelligence/integration/proposed_host_patches/04_callback_slots_contract_proposal.patch) (updates `CallbackPreferenceWindow` to `09:00–12:00 IST`, `12:00–15:00 IST`, `15:00–18:00 IST` in UTC+05:30). Apply ONLY after the Customer Care & Admin agent activates the corresponding backend operating-hours config (`09:00–18:00` IST) and holiday/capacity rules.
