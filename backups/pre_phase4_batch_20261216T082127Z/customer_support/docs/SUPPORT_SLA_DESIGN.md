# Customer Support & Resolution Module — SLA & Escalation Design

**Policy Governance Rule:** All numeric SLA targets, warning ratios, business hours, holidays, and auto-close windows are **database-configured per `sla_policies` + `business_calendars` version** and pinned to tickets at creation. Zero unapproved SLA numbers are hardcoded in application logic.

---

## 1. Four Independent SLA Timer Dimensions

| `timer_type` | Scope | Start Trigger | Completion Condition | Default Pause Behavior |
|---|---|---|---|---|
| `FIRST_RESPONSE` | Master `tickets` (`partner_case_id IS NULL`) | Ticket created (`NEW`) | First agent/system substantive `CUSTOMER_PUBLIC` response (`status` leaves `NEW`/`TRIAGED`/`ASSIGNED` or explicit public agent reply) | Continuous for `P0`; business calendar if policy specifies. |
| `PARTNER_ACK` | `partner_cases` (`partner_case_id NOT NULL`) | Partner case created (`OPEN`) | Partner records acknowledgement (`acknowledged_at IS NOT NULL`) or proposes resolution | Uses partner's `business_calendars` (fallback platform calendar). |
| `RESOLUTION` | Master `tickets` (`partner_case_id IS NULL`) | Ticket created (`NEW`) | Ticket reaches `RESOLVED` (all resolution & safety guards satisfied) | Pauses **only** on policy-eligible `WAITING_CUSTOMER` (never on partner delay unless explicitly approved). |
| `CUSTOMER_UPDATE` | Master `tickets` (`partner_case_id IS NULL`) | Ticket enters active investigation (`IN_PROGRESS`/`WAITING_PARTNER`/`RESOLUTION_PENDING`) | Outbound `CUSTOMER_PUBLIC` status update sent; resets next update cycle (`CYCLE_RESET`) until `RESOLVED` | Pauses during `WAITING_CUSTOMER`; never stops silently on `P0` safety. |

---

## 2. Business Calendars, Timezones & Holidays

- **`support.business_calendars`:**
  - `timezone`: Valid IANA timezone (e.g., `"Asia/Kolkata"`).
  - `working_hours`: Per-weekday intervals, e.g. `{"mon": [["09:00", "18:00"]], ..., "sat": [["09:00", "14:00"]], "sun": []}` (non-overlapping validated intervals).
  - `holidays`: List of ISO dates (`["2026-01-26", "2026-08-15", ...]`) excluded from business-hour accumulation.
- **Continuous Clock Mode (`continuous_clock = TRUE`):**
  - Mandatory for `P0` Critical / Food Safety / Adverse Reaction / Recall / Systemic Financial incidents (`V4.0 Section 11 & 30`).
  - Ignores business hours and holidays; counts raw elapsed wall-clock UTC seconds.
- **Deadline Calculation:**
  - Pure deterministic function `compute_deadline(start_utc, remaining_seconds, calendar, continuous_clock) -> deadline_utc`.
  - When paused: `remaining_seconds = remaining_seconds - elapsed_business_seconds(last_resumed_at, paused_at, calendar)`, `state = 'PAUSED'`.
  - When resumed: `deadline_at = compute_deadline(resumed_at, remaining_seconds, calendar, continuous_clock)`, `state = 'RUNNING'`.

---

## 3. Master Ticket vs Partner Subcase SLA Isolation

- **Independent Clocks:** Master `tickets` owns `FIRST_RESPONSE`, `RESOLUTION`, and `CUSTOMER_UPDATE` timers (`partner_case_id IS NULL`). Each `partner_cases` row owns its own `PARTNER_ACK` (and optional partner resolution sub-timer) scoped to `partner_case_id`.
- **No Silent Customer SLA Pause on Partner Delay (V4.0 Section 30):**
  - When a ticket transitions to `WAITING_PARTNER`, `PARTNER_ACK` runs against the partner, while the customer's `RESOLUTION` and `CUSTOMER_UPDATE` timers **continue running** unless an explicitly approved `sla_policies.pause_rules` entry allows pausing (which is forbidden for `P0` safety tickets).
- **Evidence Pause (`WAITING_CUSTOMER`):**
  - If `pause_rules.pause_on_waiting_customer == TRUE` and `continuous_clock == FALSE`, pausing logs a `PAUSED` event in `sla_events` with `actor_id`, `reason`, and `occurred_at` (`SLA-01`).
  - When customer replies or uploads clean evidence (`CUSTOMER_EVIDENCE_RECEIVED`), `sla_instances` automatically resumes (`RESUMED`) and extends `deadline_at` by the paused business duration.

---

## 4. Warnings, Escalation Ladders & Immutable `sla_events`

- **States:** `RUNNING` -> `AT_RISK` (when `NOW() >= warning_at`, e.g., configurable 75% of target) -> `BREACHED` (when `NOW() >= deadline_at`) -> `COMPLETED` or `CANCELLED`.
- **Escalation Deduplication (`SLA-02`):**
  - `escalation_rules` defines `(policy_id, timer_type, level 1..3, threshold_seconds, target_queue_id, notify_roles, repeat_interval_seconds)` and is locked to `DRAFT` policies (immutable once published).
  - Escalation triggers insert into `sla_events` and `event_outbox` with deterministic idempotency keys: **`ESC:{instance_id}:{generation}:{level}`** for the initial escalation at threshold `level`, and **`ESC:{instance_id}:{generation}:{level}:R{rep_idx}`** (`rep_idx >= 1`) for scheduled repeating intervals when `repeat_interval_seconds` is configured.
  - Reminders/warnings **never** reset `deadline_at` or `remaining_seconds`.
- **Clock Enumeration Reconciliation (`REV-02`):**
  - Four core SLA timer dimensions (`FIRST_RESPONSE`, `PARTNER_ACK`, `RESOLUTION`, `CUSTOMER_UPDATE`) plus optional partner-subcase follow-up clock **`PARTNER_RESPONSE`** (`SlaTimerType`, sharing partner `business_calendars` and subcase scope on `partner_cases`; started alongside `PARTNER_ACK` only when configured in `timers_seconds` and completed on `PARTNER_SHARED` reply or case resolution).
- **Reopen Behavior (V4.0 Section 25 & 30):**
  - Reopening a `RESOLVED` or `CLOSED` ticket **never overwrites** prior `sla_instances` or `BREACHED` history.
  - Creates a new `sla_instances` row with `generation = previous_max_generation + 1` under the ticket's pinned `sla_policy_id`.

---

## 5. Configurable Starting Targets (Unapproved — Reference Defaults Only)

Per V4.0 Sections 11 & 30, the following values are **unapproved starting configurations** seeded only as editable `sla_policies` rows (never hardcoded):

| Priority | Example Use Case | Clock Mode | Configurable First Response | Configurable Resolution | Configurable Partner Ack / Customer Update |
|---|---|---|---|---|---|
| `P0` | Food safety, adverse reaction, recall, systemic outage | **Continuous 24x7** (no pause) | `15 min` *(unapproved)* | Incident-specific | Immediate / continuous escalation |
| `P1` | Payment debited without order, failed refund | Policy calendar / 24x7 | `30 min` *(unapproved)* | `4 hours` *(unapproved)* | `1 hour` / `2 hours` *(unapproved)* |
| `P2` | Damaged product, missing delivery | Policy calendar | `2 hours` *(unapproved)* | `24 hours` *(unapproved)* | `4 hours` / `6 hours` *(unapproved)* |
| `P3` | Refund enquiry, shipment delay | Policy calendar | `4 hours` *(unapproved)* | `48 hours` *(unapproved)* | `8 hours` / `12 hours` *(unapproved)* |
| `P4` | General enquiry, feedback | Policy calendar | `8 hours` *(unapproved)* | `72 hours` *(unapproved)* | `24 hours` / `24 hours` *(unapproved)* |

---

## 6. Phase 2B Implementation Status & Deferred Scope

Per [SUPPORT_IMPLEMENTATION_PLAN.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_IMPLEMENTATION_PLAN.md), **Phase 2B** implements the complete SLA, business calendar, and escalation capability set:
- **Deterministic Business Calendar Calculator:** [calendar.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/sla/calendar.py) handles IANA timezones (`ZoneInfo`), multi-interval working hours, holidays, `date_exceptions`, weekends, DST spring-forward/fall-back transitions, and mandatory continuous `24x7` clocks using persisted UTC timestamps.
- **Models & State Machine:** [phase2b_models.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/phase2b_models.py) defines `BusinessCalendar`, `SlaPolicy` (`P0` safety forces `continuous_clock=True` and empty pause rules), `EscalationRule`, `SlaInstance`, and `SlaEvent`; [service.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/sla/service.py) implements `SlaPolicyService` (draft/publish/retire/simulate/resolve) and `SlaEngine` (independent master & partner-subcase clocks, `INTERNAL_ONLY` non-satisfaction, partner delay non-pause, reassignment non-reset, reopen `generation + 1`, and partner isolation).
- **Escalation Worker:** [worker.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/sla/worker.py) implements `SlaEscalationWorker` with injectable deterministic clocks, atomic warning (`AT_RISK`) / breach (`BREACHED`) / L1–L3 & repeatable escalation handling (`ESC:{instance_id}:{generation}:{level}`), concurrency conflict safety, and transactional `event_outbox` emissions (zero real external notification dispatch).
- **Persistence & APIs:** [sqlite_phase2b.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/persistence/sqlite_phase2b.py) adds 5 isolated SQLite reference tables (`business_calendars`, `sla_policies`, `sla_instances`, `sla_events` append-only triggers, `escalation_rules`); [phase2b_router.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/phase2b_router.py) exposes `13` Group 7 + Partner SLA endpoints.
- **Preserved Interfaces, `DEF-2C`/`DEF-3B` Hardening & Notification Bridge:** [contracts.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/integrations/contracts.py) preserves fail-closed `BusinessCalendarProvider`, `SlaPolicyProvider`, and `EscalationPolicyProvider` interfaces for canonical backend substitution; Phase 2C + `DEF-2C-02/03` + Phase 3C + Phase 3ABC Hardening ensure SLA recovery & staged evidence promotion (`DEF-3B-02`) stay active regardless of automation kill switch, consuming `event_outbox_consumers` (`SLA_RECOVERY`) completely independently of `NOTIFICATION_DISPATCHER` with non-starving backoff and strict newer-generation protection against older-generation replay; PostgreSQL production DDL (`SKIP LOCKED`) remains deferred to **Phase 5C**.
