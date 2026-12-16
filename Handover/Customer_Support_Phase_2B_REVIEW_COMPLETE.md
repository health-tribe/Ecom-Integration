# Customer Support — Phase 2B Complete Engineering Acceptance Evidence

**Review Package Zip:** [Customer_Support_Phase_2B_Review.zip](file:///Users/nirmalapanchole/health-tribe-integrations/Handover/Customer_Support_Phase_2B_Review.zip)  
**Detailed Review Folder:** `Handover/Customer_Support_Phase_2B_Review/`  
**Module:** `customer_support/` (independent sibling of `shopify/`)  
**Pre-Phase 2B Snapshot:** `backups/phase2b_pre_20261216T060502Z/PRE_PHASE2B_MANIFEST.json`  
**Status:** **ACCEPTED FOR ENGINEERING REVIEW — STOPPED AT PHASE 2B GATE BEFORE PHASE 2C.**

---

## 1. Executive Findings

- **Verified Test & Analysis Baseline:** `41 / 41` Customer Support tests passed across `15` allowlisted modules (`1.20s`), `364 / 364` Shopify Connector tests passed across `27` allowlisted modules (`6.29s`), `0` Pyrefly static analysis errors (`1` pre-existing warning at `customer_support/persistence/sqlite_reference.py:226`), `113 / 113` exact Shopify SHA-256 hash matches (`0` mismatches, `0` added/modified/deleted Shopify files), `71` verified OpenAPI operations (`0` duplicates), `24` verified SQLite reference tables (`PRAGMA foreign_keys = ON`), `38` domain dataclasses, `34` domain enums, and `19` external integration Protocols.
- **Reproducible Phase 2B Defects Found & Fixed During Engineering Audit (`DEF-2B-01`..`DEF-2B-07`):**
  1. `DEF-2B-01` *(High)* — Escalation rules could be added after SLA policy publish (`domain/sla/service.py:510-515`) & SQLite schema lacked update immutability triggers (`sqlite_phase2b.py`) -> locked escalation creation to `DRAFT` policies and added SQLite triggers on `business_calendars`, published/retired `sla_policies`, and `escalation_rules`.
  2. `DEF-2B-02` *(High)* — `sla_engine` could be omitted in staging/production wiring, and `P0` tickets with missing policies returned silently (`tickets/service.py:68-93`, `partner_cases/service.py:126-135`, `router.py:90-100`, `domain/sla/service.py:788-904`) -> enforced `require_sla=True` / `staging`/`production` fail-closed `CanonicalContractUnavailableError`, added strict `create_production_support_router`, and persisted durable `SAFETY_SLA_POLICY_MISSING` / `SAFETY_SLA_CONFIG_FAILURE` / `SAFETY_SLA_ENGINE_UNWIRED` operator alerts without dropping urgent `P0` intake or fabricating deadlines.
  3. `DEF-2B-03` *(High)* — Post-commit failure during `start_ticket_slas` permanently lost SLA initialization on idempotent `idempotency_key` replay (`tickets/service.py:229-260`) -> added durable `SLA_INIT_FAILED` alert and idempotent self-healing `ensure_ticket_slas` on replay (while documenting Phase 2C cross-tx `support.jobs` sweep & Phase 5C PG unified transaction as remaining async backlog).
  4. `DEF-2B-04` *(Medium)* — Repeat escalation idempotency keys (`ESC:{instance_id}:{generation}:{level}:R{rep_idx}`) reconciled accurately across docs and asserted with direct DB/outbox counts.
  5. `DEF-2B-05` *(Medium)* — Spring-forward nonexistent local gap boundaries shifted minutes instead of clamping to transition boundary (`calendar.py:100-139`) -> added `_is_nonexistent_local` + `_spring_forward_transition_utc` clamping.
  6. `DEF-2B-06` *(Medium)* — Distinguished approved automated responses (`qualifies_for_sla_response=True`) from unapproved automated notifications (`False` default) in `on_public_message` (`domain/sla/service.py:1415-1470`).
  7. `DEF-2B-07` *(Medium)* — Enforced `PARTICIPANT_SCOPED` active revocation checks and internal queue/actor metadata redaction for partner callers across `list_ticket_slas`, `list_sla_instances`, and `list_partner_case_slas` (`domain/sla/service.py:1525-1700`).
- **Context-First Customer Care Decision (§11) & Permanent Review Standards (§8):** Recorded documentation-only Phase 4C context-first design and established mandatory phase-end review packages across `SUPPORT_MEMORY.md` and `SUPPORT_IMPLEMENTATION_PLAN.md`.

- **Phase 2B Final Targeted Corrections (`DEF-2B-08`..`DEF-2B-11` — Passed, Unlocking Phase 2C):**
  - `DEF-2B-08`: `ensure_ticket_slas` & `ensure_partner_case_slas` evaluate each timer independently per generation, repair missing timers cleanly without mutating existing ones, preserve idempotency across retries, and avoid recreating gen-1 timers on closed/reopened tickets (`test_def_2b_08_through_11_...` passed -> **`42 / 42`** total support tests!).
  - `DEF-2B-09`: Delayed recovery preserves `ticket.created_at` / `partner_case.created_at` / reopen transition timestamps and `as_of` original published policy/calendar version even after `v2` is published across holidays/weekends.
  - `DEF-2B-10`: Missing applicable policy persists `SLA_POLICY_MISSING` / `PARTNER_SLA_POLICY_MISSING` / `SLA_MANDATORY_TIMER_MISSING` durable operator alerts while preserving `P0` intake without deadlines and keeping optional `CUSTOMER_UPDATE`/`PARTNER_RESPONSE` non-blocking.
  - `DEF-2B-11`: Staging/production cannot be bypassed via `require_sla=False`, validates complete service/engine/policy/repo/partner wiring, and blocks `is_test_only` adapters/SQLite repos in prod.

---

## 2. Detailed Verification Findings (`REV-01` through `REV-12`)

| Concern | Engineering Result & Exact File/Line Source Evidence |
|---|---|
| **REV-01: Test Granularity** | `41` pytest functions include `5` high-density Phase 2B test functions (`1,349` total lines across `test_phase2b_calendars_and_policies.py` and `test_phase2b_sla_and_escalation.py`), decomposed into `27` distinct executed runtime acceptance rows (`P2B-01`..`P2B-27`) plus explicit `DEFERRED` rows (`M01`–`M07`, `M09`–`M16`) in `SCENARIO_TEST_MATRIX.csv`. |
| **REV-02: SLA Timer Model (`4` vs `5` Enums)** | `SlaTimerType` (`domain/enums.py:294-299`) defines `4` core timers (`FIRST_RESPONSE`, `RESOLUTION`, `CUSTOMER_UPDATE` on master `tickets`; `PARTNER_ACK` on `partner_cases`) plus optional secondary sub-timer `PARTNER_RESPONSE` (`partner_cases` when configured in `timers_seconds`, sharing partner `business_calendars`, completed on `PARTNER_SHARED` reply/resolution; tested in `P2B-10`). Documentation reconciled cleanly in `SUPPORT_SLA_DESIGN.md` & `SUPPORT_CONTRACT_MATRIX.json`. |
| **REV-03: Optional SLA Hooks & Prod Bypass** | `TicketService` (`tickets/service.py:81-93`), `PartnerSupportService` (`partner_cases/service.py:126-135`), and `create_support_router` (`api/router.py:90-100`) raise `CanonicalContractUnavailableError` whenever `require_sla=True` OR `HT_ENV`/`ENVIRONMENT` is `prod`/`production`/`staging` without wired SLA services; `create_production_support_router` (`api/router.py:417-449`) mandates non-optional SLA + non-default auth dependencies (`P2B-22`). |
| **REV-04: Transaction Boundaries & Failure Recovery** | Traces 6 lifecycle operations (`ticket create`, `partner case create`, `public reply`, `pause/resume`, `resolve`, `reopen`): primary mutation commits `audit_log` + `event_outbox` first (`BEGIN IMMEDIATE`), followed by `SlaEngine` atomic SQLite `BEGIN IMMEDIATE` `sla_instances` + `sla_events` + `event_outbox` tx. Injected post-commit failure records `SLA_INIT_FAILED` and idempotent retry heals missing master SLA instances (`tickets/service.py:229-260`, `service.py:905-945`, `P2B-23`). Missing async cross-tx `support.jobs` repair sweep & PG `UnitOfWork` noted for **Phase 2C / 5C**. |
| **REV-05: Repeatable Escalations** | Initial escalation keys use `ESC:{id}:{gen}:{level}` and scheduled repeats use `ESC:{id}:{gen}:{level}:R{rep_idx}` (`worker.py:223-232`). Duplicate suppression ticks emit `0` rows; legitimate repeat ticks, concurrent 2-thread repeat races, restarted worker instances, simultaneous 3-timer breaches, and generation-2 reopen keys all succeed and persist **exact DB totals (`4` `sla_events` + `4` `event_outbox` rows for `3` initial + `1` `:R1`)** (`P2B-17`, `P2B-18`). |
| **REV-06: Historical Policy Immutability** | `SlaPolicyService.create_escalation_rule` rejects non-`DRAFT` policies (`service.py:510-515`); `update_draft_policy` rejects `PUBLISHED`/`RETIRED` policies (`service.py:310-315`); calendars create immutable `v+1` IDs; SQLite triggers (`trg_business_calendars_no_update`, `trg_sla_policies_immutable_after_draft`, `trg_escalation_rules_require_draft_*`, `trg_escalation_rules_no_delete` in `sqlite_phase2b.py`) enforce DB-level immutability (`P2B-02`, `P2B-03`). |
| **REV-07: Calendar & DST Math** | Worked IST (`Asia/Kolkata`), split shifts, weekends, holidays, date exceptions, continuous 24x7, US spring-forward (`2026-03-08`), US fall-back (`2026-11-01` `fold=0` start / `fold=1` end -> `5h`), and nonexistent gap clamping (`calendar.py:100-139`: `[01:00,02:15]->3600s`, `[02:15,04:00]->3600s`, `[02:15,02:45]->0s`) verified (`P2B-06`, `P2B-07`). Verified Python 3.9.6 runtime: macOS `zoneinfo` resolves `598` zones via OS tzdata (`tzdata` PyPI package `False` — Linux containers must install OS/PyPI `tzdata`). |
| **REV-08: Message Semantics** | Separately verified all 7 message flows (`P2B-08`, `P2B-12`, `P2B-15`, `P2B-24`): initial customer message, subsequent customer reply (resumes `PAUSED` only), `INTERNAL_ONLY` note, `PARTNER_SHARED` message, unapproved `SYSTEM` ack/notification (`qualifies_for_sla_response=False`) -> all keep `FIRST_RESPONSE` `RUNNING`; public `AGENT` reply & explicitly approved `SYSTEM` response (`qualifies_for_sla_response=True`) -> complete `FIRST_RESPONSE`; public `AGENT` reply resets `CUSTOMER_UPDATE` `CYCLE_RESET`. |
| **REV-09: API Inventory Arithmetic (`71 / 135 / 136`)** | Reconciled `OPENAPI_IMPLEMENTED.json`: **`71` implemented** (`10` 1A + `42` 1B + `6` 2A + `13` 2B, `0` duplicates), **`64` proposed initial-release remaining** (`Groups 1–3, 5, 8–15`), = **`135` planned initial-release**, plus **`1` deferred post-release Phase 4B AI route** (`POST /admin/tickets/{id}/ai/assist`) = **`136` total catalogued**. Corrected historic undercounts in Groups 3–6 across `SUPPORT_API_REGISTRY.md` & `SUPPORT_CONTRACT_MATRIX.json`. Identified `5` net additions in Phase 2B beyond V4's Group 7 `8`-route estimate: `PUT /sla-policies/{id}`, `POST /sla-policies/{id}/retire`, `POST /sla-policies/simulate`, `GET /admin/sla/instances`, `GET /partners/{p}/cases/{c}/slas`. |
| **REV-10: Persistence & Concurrency** | Verified `PRAGMA foreign_keys == 1`; independent 2-connection `ThreadPoolExecutor` SQLite races for warning transitions, breach transitions, initial + repeat escalation (`:R1`), concurrent pause (`1 ok / 1 conflict`), concurrent resolve vs worker scan, plus injected outbox failure rollback (`P2B-18`, `P2B-20`, `P2B-25`). SQLite `BEGIN IMMEDIATE` does not prove PostgreSQL `FOR UPDATE SKIP LOCKED` (`M01`–`M02` deferred to `5C`). |
| **REV-11: Authorization & Multi-Partner Isolation** | Tested all `13` HTTP endpoints against `401` unauth, `403` customer, `403` `CUSTOMER_CARE` / partner-scoped agent (`care_pb`), `200 -> 403` immediate revocation for `PARTICIPANT_SCOPED`, `403` Partner A vs B, `422` (`extra="forbid"`) on spoofed `team_scopes`/`role`, and multi-partner filtering with internal queue/actor/alert redaction (`P2B-26`). |
| **REV-12: `P0` Safety Continuity** | Tested `P0` continuous 24x7 clock, non-continuous `P0` config rejection (`ValidationError`), missing `P0` policy & unwired SLA engine (`P2B-27`: urgent intake preserved, zero fabricated deadlines, durable `SAFETY_SLA_POLICY_MISSING` / `SAFETY_SLA_ENGINE_UNWIRED` operator alerts exposed in `config_alerts` & `audit_log`), missing evidence, and partner delay non-pause. |

---

## 3. Executed Regression & Static Analysis Evidence (`TEST_EXECUTION_EVIDENCE.txt`)

- **Customer Support Allowlisted Collect:** `./shopify/.venv/bin/python -m pytest ... --collect-only -q` -> **`41 tests collected in 0.19s`** (Exit `0`).
- **Customer Support Regression Suite:** `./shopify/.venv/bin/python customer_support/run_support_regression.py` -> **`41 passed in 1.20s`** (Exit `0`, `0` failed, `0` skipped, `15` modules).
- **Shopify Connector Regression Suite:** `./shopify/.venv/bin/python shopify/run_regression.py` -> **`364 passed in 6.29s`** (Exit `0`, `0` failed, `0` skipped, `27` allowlisted modules).
- **Pyrefly Static Analysis:** `pyrefly check customer_support` -> **`INFO 0 errors (1 warning)`** (Exit `0`; only pre-existing warning at `customer_support/persistence/sqlite_reference.py:226` + Python `3.9.6` bundled typeshed stub notice).

---

## 4. Scenario Acceptance Matrix (`SCENARIO_TEST_MATRIX.csv` Summary)

- **Executed & Passing (`27` Phase 2B Functional Rows `P2B-01`..`P2B-27`, backed by `18` 1A + `13` 1B + `5` 2A + `5` 2B = `41` passing tests):**
  - `Unit tested`: `P2B-04`, `P2B-06`, `P2B-07` (`3`).
  - `Mocked dependency tested` *(fail-closed / test double contracts)*: `P2B-21` (`1`).
  - `Persistence tested`: `P2B-02`, `P2B-17`, `P2B-18`, `P2B-20`, `P2B-25` (`5`).
  - `Service integration tested`: `P2B-01`, `P2B-03`, `P2B-05`, `P2B-08`, `P2B-09`, `P2B-11`, `P2B-12`, `P2B-13`, `P2B-14`, `P2B-15`, `P2B-16`, `P2B-22`, `P2B-23`, `P2B-24`, `P2B-27` (`15`).
  - `HTTP integration tested`: `P2B-10`, `P2B-19`, `P2B-26` (`3`).
- **Deferred Scenarios (`M01`–`M07`, `M09`–`M16`):** Explicitly classified `DEFERRED` to their roadmap phases (`2C`, `3A`, `3B`, `3C`, `4C`, `5A`, `5B`, `5C`); zero untested gaps concealed.

---

## 5. Source, Schema, API, Cross-Phase & Integrity Summary

- **Artifacts in `Handover/Customer_Support_Phase_2B_Review/`:**
  - `REVIEW_REPORT.md` (Engineering review findings & defects)
  - `IMPLEMENTATION_SOURCE.txt` (Unabridged Python source + line numbers)
  - `PHASE_2B_SOURCE_DIFF.txt` (Unified diffs & before/after SHA-256 hashes vs `PRE_PHASE2B`: `11` new app/test files, `5` modified app/test files, `11` modified docs, `2` new Phase 2B reports, `0` deleted files)
  - `TEST_EXECUTION_EVIDENCE.txt` (Verbatim allowlisted collection, pytest & Pyrefly outputs)
  - `SCENARIO_TEST_MATRIX.csv` (Full scenario-by-scenario traceability)
  - `OPENAPI_IMPLEMENTED.json` (`71` verified HTTP operations)
  - `SQLITE_SCHEMA_ACTUAL.sql` (`24` verified SQLite tables + triggers + indexes + partial unique indexes, zero fixture/customer rows)
  - `CURRENT_POST_PHASE2B_MANIFEST.json` (Sanitized SHA-256 manifest)
- **Cross-Phase Contradictions Reconciled:** `jobs` deferred to `2C`/`5C`, `3A` Finance vs `3B` Evidence separated cleanly, pre-ticket `F06` attachment upload vs `F08` `ticket_id` ordering gap flagged for `3B`/`5B`, customer `/customer/tickets/{id}` non-exposure of internal SLA fields flagged, `M01`–`M16` aligned to `5A`/`5B`/`5C`, `DEP-01`..`13` prerequisites explicit.
- **Safety & Shopify Integrity:** `113 / 113` Shopify hashes exact match; `0` Shopify changes, `0` live API calls, `0` financial writes, `0` AWS/PG ops, `0` ML Kit/AI/frontend code.

---

## 6. Known Limitations, Dependencies & Acceptance Recommendation

- **Limitations:** SQLite `BEGIN IMMEDIATE` reference tests do not prove PostgreSQL `FOR UPDATE SKIP LOCKED` locking (`Phase 5C`); async cross-tx SLA repair sweep belongs to `Phase 2C` (`support.jobs`); Linux target images require `tzdata`; canonical `DEP-01`..`DEP-13` and commercial thresholds `DEC-01`..`DEC-10` remain external blockers.
- **Acceptance Recommendation:** **APPROVE PHASE 2B ENGINEERING ACCEPTANCE.** All Phase 2B code, defect fixes (`DEF-2B-01..07`), scenario coverage, regression suites (`41/41` Support, `364/364` Shopify), static analysis (`0` Pyrefly errors), source integrity (`113/113`), OpenAPI (`71` ops), and reference schema (`24` tables) are verified cleanly. **Stopped before Phase 2C; awaiting explicit approval.**
