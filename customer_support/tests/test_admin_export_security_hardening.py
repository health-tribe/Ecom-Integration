"""Regression Tests for Final Admin Export Security, Filter Correctness, Multi-Partner Isolation & Bounded Completeness."""
import asyncio
import csv
from datetime import datetime, timedelta, timezone
import hashlib
import io
import json
from pathlib import Path
import sqlite3
import zipfile

from fastapi import FastAPI, Header
from fastapi.testclient import TestClient

from customer_support.api.admin_ops_router import register_admin_ops_routes
from customer_support.domain.admin_ops.service import AdminOpsService
from customer_support.domain.enums import PrincipalType, SupportRole
from customer_support.domain.errors import AuthorizationDeniedError, ValidationError
from customer_support.domain.models import SupportPrincipal
from customer_support.integrations.reference_adapters import InMemoryReferenceIdentityProvider
from customer_support.persistence.sqlite_admin_ops import SQLiteAdminOpsRepository
from customer_support.persistence.sqlite_callbacks import SQLiteCallbackRepository
from customer_support.persistence.sqlite_phase1b import SQLitePhase1BRepository
from customer_support.persistence.sqlite_phase2b import SQLitePhase2BRepository
from customer_support.persistence.sqlite_phase2c import SQLitePhase2CRepository
from customer_support.persistence.sqlite_phase3a import SQLitePhase3ARepository
from customer_support.persistence.sqlite_phase3b import SQLitePhase3BRepository
from customer_support.persistence.sqlite_phase3c import SQLitePhase3CRepository
from customer_support.persistence.sqlite_phase4a import SQLitePhase4ARepository
from customer_support.persistence.sqlite_phase4c import SQLitePhase4CRepository
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


def _init_full_repo(db_path: Path):
    core = SQLiteReferenceTicketRepository(str(db_path), allow_test_reference=True)
    for cls in (
        SQLitePhase1BRepository,
        SQLitePhase2BRepository,
        SQLitePhase2CRepository,
        SQLitePhase3ARepository,
        SQLitePhase3BRepository,
        SQLitePhase3CRepository,
        SQLitePhase4ARepository,
        SQLitePhase4CRepository,
        SQLiteCallbackRepository,
    ):
        cls(core)
    admin_repo = SQLiteAdminOpsRepository(core)
    return core, admin_repo


class _MutableAuthProvider(InMemoryReferenceIdentityProvider):
    def __init__(self) -> None:
        super().__init__(allow_test_reference=True)
        self.revoked_actors = set()

    async def validate_actor_role(
        self,
        actor_id: str,
        participant_role: str,
        partner_id: str = None,  # type: ignore[assignment]
        ticket_partner_ids=frozenset(),
    ) -> bool:
        if actor_id in self.revoked_actors:
            return False
        if partner_id and (actor_id, partner_id) in self.revoked_actors:
            return False
        return True


def _build_export_test_app(
    tmp_path: Path,
    *,
    max_export_rows: int = 5000,
):
    core, admin_repo = _init_full_repo(tmp_path / "export_sec.db")
    clock_box = {"now": datetime(2026, 12, 16, 12, 0, 0, tzinfo=timezone.utc)}
    auth_provider = _MutableAuthProvider()
    svc = AdminOpsService(
        admin_repo,
        auth_provider=auth_provider,
        max_export_rows=max_export_rows,
        clock=lambda: clock_box["now"],
    )

    principals = {
        "Bearer super": SupportPrincipal("super-1", PrincipalType.ADMIN, SupportRole.SUPER_ADMIN),
        "Bearer ops": SupportPrincipal("ops-1", PrincipalType.ADMIN, SupportRole.OPERATIONS_ADMIN),
        "Bearer comp": SupportPrincipal("comp-1", PrincipalType.ADMIN, SupportRole.COMPLIANCE_OFFICER),
        "Bearer tech": SupportPrincipal("tech-1", PrincipalType.ADMIN, SupportRole.TECHNICAL_ADMIN),
        "Bearer sup": SupportPrincipal("sup-1", PrincipalType.ADMIN, SupportRole.SUPPORT_SUPERVISOR),
        "Bearer fin": SupportPrincipal("fin-1", PrincipalType.ADMIN, SupportRole.FINANCE_ADMIN),
        "Bearer p1": SupportPrincipal(
            "partner-1-admin", PrincipalType.PARTNER, SupportRole.PARTNER_ADMIN, partner_ids=frozenset({"partner-1"})
        ),
        "Bearer p2": SupportPrincipal(
            "partner-2-admin", PrincipalType.PARTNER, SupportRole.PARTNER_ADMIN, partner_ids=frozenset({"partner-2"})
        ),
        "Bearer pzero": SupportPrincipal(
            "partner-zero-admin",
            PrincipalType.PARTNER,
            SupportRole.PARTNER_ADMIN,
            partner_ids=frozenset({"partner-zero"}),
        ),
    }

    async def _principal(authorization: str = Header(default="")) -> SupportPrincipal:
        p = principals.get(authorization)
        if p is None:
            raise AuthorizationDeniedError("Unauthorized")
        return p

    app = FastAPI()
    from fastapi import APIRouter

    router = APIRouter(prefix="/api/v1/support")
    register_admin_ops_routes(router, principal_dependency=_principal, admin_ops_service=svc)
    app.include_router(router)
    return {
        "client": TestClient(app),
        "db_path": tmp_path / "export_sec.db",
        "repo": admin_repo,
        "svc": svc,
        "clock": clock_box,
        "auth": auth_provider,
        "principals": principals,
    }


def _seed_multi_partner_and_records(db_path: Path) -> dict:
    """Seed realistic multi-partner ticket, partner-2 exclusive ticket, messages, clinical/non-clinical attachments, CSAT, callbacks & audits."""
    con = sqlite3.connect(str(db_path))
    now = "2026-12-16T10:00:00Z"
    earlier = "2026-12-15T10:00:00Z"

    # Categories & Partner profiles
    con.execute(
        "INSERT OR IGNORE INTO ticket_categories (id, code, name, level, domain_category, default_priority, default_severity, active, is_customer_visible, is_internal_only, evidence_required, is_safety_critical, display_order, form_schema_json, created_at, updated_at) "
        "VALUES ('cat-del', 'DELIVERY', 'Delivery', 1, 'DELIVERY', 'P2', 'MEDIUM', 1, 1, 0, 0, 0, 1, '{}', ?, ?)",
        (now, now),
    )
    con.execute(
        "INSERT OR IGNORE INTO ticket_categories (id, code, name, level, domain_category, default_priority, default_severity, active, is_customer_visible, is_internal_only, evidence_required, is_safety_critical, display_order, form_schema_json, created_at, updated_at) "
        "VALUES ('cat-safe', 'FOOD_SAFETY', 'Food Safety', 1, 'FOOD_SAFETY', 'P0', 'CRITICAL', 1, 1, 0, 0, 1, 2, '{}', ?, ?)",
        (now, now),
    )
    for pid in ("partner-1", "partner-2", "partner-zero"):
        con.execute(
            "INSERT OR REPLACE INTO partner_profiles (id, partner_id, partner_name, portal_mode, active, created_at, updated_at) VALUES (?, ?, ?, 'PORTAL', 1, ?, ?)",
            (f"pp-{pid}", pid, pid, now, now),
        )

    # Ticket T-MULTI (both partner-1 and partner-2), T-P2 (partner-2 only)
    for tid, tnum, dom, cat, prio, subj in [
        ("t-multi", "HT-M1", "FOOD_SAFETY", "cat-safe", "P0", "Multi-partner order issue"),
        ("t-p2only", "HT-P2", "DELIVERY", "cat-del", "P1", "Partner 2 exclusive order"),
    ]:
        con.execute(
            "INSERT INTO tickets (id, ticket_number, customer_id, intake_verified, category_id, domain_category, subject, description, source_channel, status, priority, severity, assigned_queue_id, assigned_agent_id, policy_version_id, escalation_level, metadata_json, idempotency_key, request_payload_hash, row_version, created_at, updated_at) "
            "VALUES (?, ?, 'cust-1', 1, ?, ?, ?, 'desc', 'FLUTTER_APP', 'IN_PROGRESS', ?, 'HIGH', 'q-ops', 'agent-1', 'pol-1', 0, '{}', ?, 'h', 1, ?, ?)",
            (tid, tnum, cat, dom, subj, prio, f"idem-{tid}", now, now),
        )

    # Entity links (multi-brand / multi-partner on t-multi!)
    con.execute(
        "INSERT INTO ticket_entity_links (id, ticket_id, entity_type, entity_id, partner_id, brand_id, brand_name, sku_id, snapshot_json, created_at) "
        "VALUES ('lnk-m-p1', 't-multi', 'ORDER', 'ord-m-1', 'partner-1', 'brand-hs', 'HydroSip Gear', 'SKU-HS-1', '{}', ?)",
        (now,),
    )
    con.execute(
        "INSERT INTO ticket_entity_links (id, ticket_id, entity_type, entity_id, partner_id, brand_id, brand_name, sku_id, snapshot_json, created_at) "
        "VALUES ('lnk-m-p2', 't-multi', 'ORDER', 'ord-m-2', 'partner-2', 'brand-pf', 'PureFuel Nutrition', 'SKU-PF-1', '{}', ?)",
        (now,),
    )
    con.execute(
        "INSERT INTO ticket_entity_links (id, ticket_id, entity_type, entity_id, partner_id, brand_id, brand_name, sku_id, snapshot_json, created_at) "
        "VALUES ('lnk-p2', 't-p2only', 'ORDER', 'ord-p2-1', 'partner-2', 'brand-pf', 'PureFuel Nutrition', 'SKU-PF-2', '{}', ?)",
        (now,),
    )

    # Partner cases
    con.execute(
        "INSERT INTO partner_cases (id, ticket_id, partner_id, scope_key, issue_category_id, status, order_id, proposed_resolution_json, row_version, created_at, updated_at) "
        "VALUES ('pc-m-p1', 't-multi', 'partner-1', 'ord-m-1', 'cat-safe', 'OPEN', 'ord-m-1', '{}', 1, ?, ?)",
        (now, now),
    )
    con.execute(
        "INSERT INTO partner_cases (id, ticket_id, partner_id, scope_key, issue_category_id, status, order_id, proposed_resolution_json, row_version, created_at, updated_at) "
        "VALUES ('pc-m-p2', 't-multi', 'partner-2', 'ord-m-2', 'cat-safe', 'OPEN', 'ord-m-2', '{}', 1, ?, ?)",
        (now, now),
    )
    con.execute(
        "INSERT INTO partner_cases (id, ticket_id, partner_id, scope_key, issue_category_id, status, order_id, proposed_resolution_json, row_version, created_at, updated_at) "
        "VALUES ('pc-p2', 't-p2only', 'partner-2', 'ord-p2-1', 'cat-del', 'OPEN', 'ord-p2-1', '{}', 1, ?, ?)",
        (now, now),
    )

    # SLA clocks (multi-partner subcase separation)
    for sid, tid, pcid, pid, ttype in [
        ("sla-m-master", "t-multi", None, None, "RESOLUTION"),
        ("sla-m-p1", "t-multi", "pc-m-p1", "partner-1", "PARTNER_ACK"),
        ("sla-m-p2", "t-multi", "pc-m-p2", "partner-2", "PARTNER_ACK"),
        ("sla-p2-only", "t-p2only", "pc-p2", "partner-2", "PARTNER_ACK"),
    ]:
        con.execute(
            "INSERT INTO sla_instances (id, ticket_id, partner_case_id, partner_id, timer_type, policy_id, policy_version, calendar_id, calendar_version, continuous_clock, started_at, deadline_at, target_seconds, remaining_seconds, state, generation, row_version, updated_at) "
            "VALUES (?, ?, ?, ?, ?, 'spol-1', 1, 'cal-1', 1, 1, ?, '2026-12-17T10:00:00Z', 3600, 3600, 'RUNNING', 1, 1, ?)",
            (sid, tid, pcid, pid, ttype, now, now),
        )

    # Resolution & recovery records
    con.execute(
        "INSERT INTO resolution_actions (id, ticket_id, partner_case_id, policy_version_id, action_type, approval_state, execution_state, financial_state, partner_recovery_state, financial_authority, order_id, partner_id, amount, amount_minor, currency, command_key, context_snapshot_hash, payload_json, payload_hash, proposed_by, row_version, created_at, updated_at) "
        "VALUES ('fa-p1', 't-multi', 'pc-m-p1', 'rpol-1', 'CUSTOMER_REFUND', 'APPROVED', 'CONFIRMED', 'CUSTOMER_REFUNDED', 'PENDING', 'HT_PAYMENTS', 'ord-m-1', 'partner-1', '100.00', 10000, 'INR', 'ck-1', 'csh-1', '{}', 'h1', 'ops-1', 1, ?, ?)",
        (now, now),
    )
    con.execute(
        "INSERT INTO resolution_actions (id, ticket_id, partner_case_id, policy_version_id, action_type, approval_state, execution_state, financial_state, partner_recovery_state, financial_authority, order_id, partner_id, amount, amount_minor, currency, command_key, context_snapshot_hash, payload_json, payload_hash, proposed_by, row_version, created_at, updated_at) "
        "VALUES ('fa-p2', 't-multi', 'pc-m-p2', 'rpol-1', 'CUSTOMER_REFUND', 'APPROVED', 'CONFIRMED', 'CUSTOMER_REFUNDED', 'CONFIRMED', 'HT_PAYMENTS', 'ord-m-2', 'partner-2', '250.00', 25000, 'INR', 'ck-2', 'csh-2', '{}', 'h2', 'ops-1', 1, ?, ?)",
        (now, now),
    )

    # Queue assignments, Messages (customer public, internal only, p1 shared, p2 shared, p2 exclusive)
    for aid, tid in [("asg-m", "t-multi"), ("asg-p2", "t-p2only")]:
        con.execute(
            "INSERT INTO ticket_assignments (id, ticket_id, queue_id, agent_id, assignment_type, reason, assigned_by, assigned_at) "
            "VALUES (?, ?, 'q-ops', 'agent-1', 'MANUAL', 'Seeded test', 'ops-1', ?)",
            (aid, tid, now),
        )
    msgs = [
        ("msg-m-cust", "t-multi", None, "CUSTOMER", "CUSTOMER_PUBLIC", "Customer message on multi"),
        ("msg-m-int", "t-multi", None, "AGENT", "INTERNAL_ONLY", "Secret internal investigation note"),
        ("msg-m-p1", "t-multi", "pc-m-p1", "PARTNER", "PARTNER_SHARED", "Partner 1 shipping note"),
        ("msg-m-p2", "t-multi", "pc-m-p2", "PARTNER", "PARTNER_SHARED", "Partner 2 confidential case note"),
        ("msg-p2-only", "t-p2only", "pc-p2", "PARTNER", "PARTNER_SHARED", "Partner 2 exclusive note"),
    ]
    for mid, tid, pcid, stype, vis, body in msgs:
        con.execute(
            "INSERT INTO ticket_messages (id, ticket_id, sender_id, sender_type, visibility, partner_case_id, body, channel, client_message_id, created_at) "
            "VALUES (?, ?, 'actor-1', ?, ?, ?, ?, 'IN_APP_CHAT', ?, ?)",
            (mid, tid, stype, vis, pcid, body, f"cm-{mid}", now),
        )

    # Attachments (clinical restricted vs partner-1 clean vs partner-2 clean)
    for att_id, tid, pid, pcid, vis, fname in [
        ("att-m-clin", "t-multi", None, None, "CLINICAL_RESTRICTED", "patient_medical_report.pdf"),
        ("att-m-p1", "t-multi", "partner-1", "pc-m-p1", "PARTNER_SHARED", "p1_invoice.pdf"),
        ("att-m-p2", "t-multi", "partner-2", "pc-m-p2", "PARTNER_SHARED", "p2_invoice.pdf"),
        ("att-p2-only", "t-p2only", "partner-2", "pc-p2", "PARTNER_SHARED", "p2_only.pdf"),
    ]:
        con.execute(
            "INSERT INTO ticket_attachments (id, ticket_id, partner_case_id, partner_id, uploaded_by_id, uploaded_by_type, object_key, filename, sha256, mime_type, size_bytes, scan_status, visibility, legal_hold, created_at, updated_at) "
            "VALUES (?, ?, ?, ?, 'cust-1', 'CUSTOMER', ?, ?, 'sha', 'application/pdf', 100, 'CLEAN', ?, 0, ?, ?)",
            (att_id, tid, pcid, pid, f"obj/{att_id}", fname, vis, now, now),
        )

    # CSAT feedback
    con.execute(
        "INSERT INTO customer_feedback (id, ticket_id, customer_id, resolution_cycle, score, feedback_category, resolved_confirmed, dissatisfied_flag, policy_version_id, idempotency_key, created_at, updated_at) "
        "VALUES ('csat-m', 't-multi', 'cust-1', 1, 5, 'OVERALL', 1, 0, 'fpol-1', 'fk-m', ?, ?)",
        (now, now),
    )
    con.execute(
        "INSERT INTO customer_feedback (id, ticket_id, customer_id, resolution_cycle, score, feedback_category, resolved_confirmed, dissatisfied_flag, policy_version_id, idempotency_key, created_at, updated_at) "
        "VALUES ('csat-p2', 't-p2only', 'cust-1', 1, 2, 'OVERALL', 0, 1, 'fpol-1', 'fk-p2', ?, ?)",
        (now, now),
    )

    # Knowledge Base (approved public/partner vs draft/internal)
    for kid, slug, state, aud in [
        ("kb-approved-partner", "partner-guide", "APPROVED", "PARTNER"),
        ("kb-approved-cust", "track-order", "APPROVED", "ALL"),
        ("kb-internal-draft", "internal-escalation", "DRAFT", "INTERNAL_AGENT"),
    ]:
        con.execute(
            "INSERT INTO knowledge_articles (id, slug, title, body, summary, domain_category, locale, version, state, audience, created_by, row_version, created_at, updated_at) "
            "VALUES (?, ?, ?, 'body', 'sum', 'DELIVERY', 'en', 1, ?, ?, 'ops-1', 1, ?, ?)",
            (kid, slug, slug, state, aud, now, now),
        )

    # Callbacks + attempt events (standalone yesterday vs ticket-linked today)
    con.execute(
        "INSERT INTO callback_requests (id, callback_number, customer_id, session_epoch, contact_ref, contact_masked, status, ticket_id, domain_category, priority, is_safety_urgent, explicit_consent_confirmed, attempt_count, idempotency_key, payload_hash, row_version, created_at, updated_at) "
        "VALUES ('cb-standalone', 'CB-STAND-1', 'cust-1', 'ep-1', 'cref-1', '****1111', 'REQUESTED', NULL, 'WALLET', 'P2', 0, 1, 0, 'cbk-1', 'h1', 1, ?, ?)",
        (earlier, earlier),
    )
    con.execute(
        "INSERT INTO callback_requests (id, callback_number, customer_id, session_epoch, contact_ref, contact_masked, status, ticket_id, domain_category, priority, is_safety_urgent, explicit_consent_confirmed, attempt_count, last_attempt_outcome, idempotency_key, payload_hash, row_version, created_at, updated_at) "
        "VALUES ('cb-multi', 'CB-MULTI-1', 'cust-1', 'ep-1', 'cref-1', '****1111', 'COMPLETED', 't-multi', 'FOOD_SAFETY', 'P0', 1, 1, 1, 'COMPLETED', 'cbk-2', 'h2', 2, ?, ?)",
        (now, now),
    )
    con.execute(
        "INSERT INTO callback_requests (id, callback_number, customer_id, session_epoch, contact_ref, contact_masked, status, ticket_id, domain_category, priority, is_safety_urgent, explicit_consent_confirmed, attempt_count, idempotency_key, payload_hash, row_version, created_at, updated_at) "
        "VALUES ('cb-p2', 'CB-P2-1', 'cust-1', 'ep-1', 'cref-1', '****1111', 'ASSIGNED', 't-p2only', 'DELIVERY', 'P1', 0, 1, 0, 'cbk-3', 'h3', 1, ?, ?)",
        (now, now),
    )
    con.execute(
        "INSERT INTO callback_events (id, callback_id, event_type, actor_id, actor_role, from_status, to_status, attempt_number, attempt_outcome, notes_sanitized, occurred_at) "
        "VALUES ('cbe-multi-1', 'cb-multi', 'ATTEMPT_LOGGED', 'ops-1', 'OPERATIONS_ADMIN', 'ASSIGNED', 'COMPLETED', 1, 'COMPLETED', 'Called and confirmed', ?)",
        (now,),
    )

    # Notification deliveries + Automation runs + Audit log + Ticket status history
    con.execute(
        "INSERT INTO notification_deliveries (id, ticket_id, partner_case_id, template_id, channel, recipient_ref, recipient_type, recipient_id, partner_id, state, dedupe_key, idempotency_key, attempts, max_attempts, row_version, created_at, updated_at) "
        "VALUES ('nd-m-p1', 't-multi', 'pc-m-p1', 'tpl-1', 'EMAIL', 'masked', 'PARTNER', 'partner-1', 'partner-1', 'SENT', 'dd-1', 'ik-1', 1, 3, 1, ?, ?)",
        (now, now),
    )
    con.execute(
        "INSERT INTO notification_deliveries (id, ticket_id, partner_case_id, template_id, channel, recipient_ref, recipient_type, recipient_id, partner_id, state, dedupe_key, idempotency_key, attempts, max_attempts, row_version, created_at, updated_at) "
        "VALUES ('nd-p2', 't-p2only', 'pc-p2', 'tpl-1', 'EMAIL', 'masked', 'PARTNER', 'partner-2', 'partner-2', 'SENT', 'dd-2', 'ik-2', 1, 3, 1, ?, ?)",
        (now, now),
    )
    con.execute(
        "INSERT INTO automation_rules (id, code, name, version, event_type, status, active, kill_switch, conditions_json, actions_json, created_by, created_at) "
        "VALUES ('arule-1', 'AUTO_1', 'Auto', 1, 'TICKET_CREATED', 'PUBLISHED', 1, 0, '{}', '[]', 'ops-1', ?)",
        (now,),
    )
    con.execute(
        "INSERT INTO automation_runs (id, rule_id, event_id, ticket_id, state, result_json, executed_at) "
        "VALUES ('arun-m', 'arule-1', 'evt-1', 't-multi', 'EXECUTED', '{}', ?)",
        (now,),
    )
    con.execute(
        "INSERT INTO audit_log (id, actor_id, actor_type, actor_role, action, entity_type, entity_id, ticket_id, partner_id, correlation_id, diff_json, occurred_at) "
        "VALUES ('aud-m', 'ops-1', 'ADMIN', 'OPERATIONS_ADMIN', 'TICKET_UPDATED', 'TICKET', 't-multi', 't-multi', NULL, 'c1', '{}', ?)",
        (now,),
    )
    con.execute(
        "INSERT INTO audit_log (id, actor_id, actor_type, actor_role, action, entity_type, entity_id, ticket_id, partner_id, correlation_id, diff_json, occurred_at) "
        "VALUES ('aud-p2', 'ops-1', 'ADMIN', 'OPERATIONS_ADMIN', 'PARTNER_CASE_CREATED', 'PARTNER_CASE', 'pc-p2', 't-p2only', 'partner-2', 'c2', '{}', ?)",
        (now,),
    )
    con.execute(
        "INSERT INTO audit_log (id, actor_id, actor_type, actor_role, action, entity_type, entity_id, ticket_id, partner_id, correlation_id, diff_json, occurred_at) "
        "VALUES ('aud-global', 'super-1', 'ADMIN', 'SUPER_ADMIN', 'GLOBAL_KILL_SWITCH_TOGGLED', 'SYSTEM', 'global', NULL, NULL, 'c3', '{}', ?)",
        (now,),
    )
    con.execute(
        "INSERT INTO ticket_status_history (id, ticket_id, from_status, to_status, actor_id, actor_role, reason, correlation_id, occurred_at) "
        "VALUES ('sh-m', 't-multi', 'NEW', 'IN_PROGRESS', 'ops-1', 'OPERATIONS_ADMIN', 'Triaged', 'c1', ?)",
        (now,),
    )
    con.commit()
    con.close()
    return {"multi": "t-multi", "p2": "t-p2only"}


def _export_json_rows(client: TestClient, headers: dict, dataset: str, *, filters=None, selected_ids=None, columns=None):
    res = client.post(
        "/api/v1/support/admin/exports",
        headers=headers,
        json={
            "dataset": dataset,
            "export_format": "JSON",
            "filters": filters or {},
            "selected_ids": selected_ids or [],
            "columns": columns or [],
        },
    )
    assert res.status_code == 201, res.text
    meta = res.json()
    dl = client.get(f"/api/v1/support/admin/exports/{meta['id']}/download", headers=headers)
    assert dl.status_code == 200, dl.text
    payload = json.loads(dl.content.decode("utf-8"))
    return meta, payload


def test_empty_filter_zero_matching_tickets_returns_zero_rows_across_all_ticket_datasets(tmp_path: Path):
    """Critical Sec-1 fix: zero matching tickets must NEVER trigger `if not tids` unrestricted fallback."""
    env = _build_export_test_app(tmp_path)
    _seed_multi_partner_and_records(env["db_path"])
    c = env["client"]

    no_match = {"domains": ["NON_EXISTENT_DOMAIN"]}
    for ds in (
        "TICKETS",
        "QUEUE_ASSIGNMENTS",
        "SLA_CLOCKS",
        "BRAND_PRODUCT_SKU",
        "PARTNER_CASES",
        "FINANCIAL_RESOLUTIONS",
        "CONVERSATIONS",
        "EVIDENCE_METADATA",
        "SAFETY_INCIDENTS",
        "CSAT",
        "AUTOMATION_NOTIFICATIONS",
        "AUDIT_HISTORY",
    ):
        meta, payload = _export_json_rows(c, env["principals"] and {"Authorization": "Bearer super"}, ds, filters=no_match)
        assert meta["row_count"] == 0, f"{ds} leaked rows on zero-match filter: {payload['rows']}"
        assert payload["rows"] == []
        assert payload["meta"]["completeness"] == "COMPLETE"
        assert payload["meta"]["source_truncated"] is False


def test_partner_with_zero_authorized_tickets_cannot_export_foreign_or_global_records(tmp_path: Path):
    """Partner with zero owned tickets gets 0 rows on all ticket datasets and APPROVED customer/partner KB only."""
    env = _build_export_test_app(tmp_path)
    _seed_multi_partner_and_records(env["db_path"])
    c = env["client"]
    pzero = {"Authorization": "Bearer pzero"}

    for ds in ("TICKETS", "SLA_CLOCKS", "BRAND_PRODUCT_SKU", "PARTNER_CASES", "CONVERSATIONS"):
        meta, payload = _export_json_rows(c, pzero, ds)
        assert meta["row_count"] == 0
        assert payload["rows"] == []

    # PARTNER_ADMIN cannot access restricted platform datasets
    for forbidden_ds in ("QUEUE_ASSIGNMENTS", "FINANCIAL_RESOLUTIONS", "CALLBACKS", "EVIDENCE_METADATA", "CSAT", "AUTOMATION_NOTIFICATIONS", "AUDIT_HISTORY"):
        r = c.post(
            "/api/v1/support/admin/exports",
            headers=pzero,
            json={"dataset": forbidden_ds, "export_format": "JSON", "filters": {}, "selected_ids": []},
        )
        assert r.status_code == 403, f"Expected 403 for {forbidden_ds}, got {r.status_code}"

    # KNOWLEDGE_BASE exposes APPROVED ALL/PARTNER only (never internal DRAFT)
    _, kb_payload = _export_json_rows(c, pzero, "KNOWLEDGE_BASE")
    kb_ids = {r["id"] for r in kb_payload["rows"]}
    assert kb_ids == {"kb-approved-partner", "kb-approved-cust"}
    assert "kb-internal-draft" not in kb_ids


def test_multi_partner_ticket_isolation_across_exports_and_clinical_evidence(tmp_path: Path):
    """Partner 1 sharing master ticket t-multi with Partner 2 never sees Partner 2 cases, SKUs, SLAs or messages."""
    env = _build_export_test_app(tmp_path)
    _seed_multi_partner_and_records(env["db_path"])
    c = env["client"]
    p1 = {"Authorization": "Bearer p1"}

    # TICKETS must show only partner-1 in partners column & exclude t-p2only
    _, t_pay = _export_json_rows(c, p1, "TICKETS")
    assert [r["ticket_id"] for r in t_pay["rows"]] == ["t-multi"]
    assert t_pay["rows"][0]["partners"] == "partner-1"

    # PARTNER_CASES & BRAND_PRODUCT_SKU & SLA_CLOCKS isolate partner-2
    _, pc_pay = _export_json_rows(c, p1, "PARTNER_CASES")
    assert [r["case_id"] for r in pc_pay["rows"]] == ["pc-m-p1"]
    assert pc_pay["rows"][0]["record_type"] == "PARTNER_CASE"

    _, bp_pay = _export_json_rows(c, p1, "BRAND_PRODUCT_SKU")
    assert [r["brand_id"] for r in bp_pay["rows"]] == ["brand-hs"]

    _, sla_pay = _export_json_rows(c, p1, "SLA_CLOCKS")
    sla_ids = {r["id"] for r in sla_pay["rows"]}
    assert "sla-m-p1" in sla_ids and "sla-m-master" in sla_ids
    assert "sla-m-p2" not in sla_ids and "sla-p2-only" not in sla_ids

    # CONVERSATIONS: partner-1 sees CUSTOMER_PUBLIC + pc-m-p1 PARTNER_SHARED; NEVER INTERNAL_ONLY or pc-m-p2!
    _, msg_pay = _export_json_rows(c, p1, "CONVERSATIONS")
    msg_ids = {r["message_id"] for r in msg_pay["rows"]}
    assert msg_ids == {"msg-m-cust", "msg-m-p1"}
    assert "msg-m-int" not in msg_ids
    assert "msg-m-p2" not in msg_ids
    assert "msg-p2-only" not in msg_ids

    # EVIDENCE_METADATA: Ops excludes CLINICAL_RESTRICTED; Compliance includes CLINICAL_RESTRICTED
    _, ev_ops = _export_json_rows(c, {"Authorization": "Bearer ops"}, "EVIDENCE_METADATA")
    assert "att-m-clin" not in {r["attachment_id"] for r in ev_ops["rows"]}
    _, ev_comp = _export_json_rows(c, {"Authorization": "Bearer comp"}, "EVIDENCE_METADATA")
    assert "att-m-clin" in {r["attachment_id"] for r in ev_comp["rows"]}


def test_callback_filters_standalone_callbacks_and_selected_ids_cannot_bypass(tmp_path: Path):
    """Callbacks respect date, domain & ticket filters, support standalone callbacks, and prevent selected_ids bypass."""
    env = _build_export_test_app(tmp_path)
    _seed_multi_partner_and_records(env["db_path"])
    c = env["client"]
    ops = {"Authorization": "Bearer ops"}
    p1 = {"Authorization": "Bearer p1"}

    # 1. Domain filter -> only matching ticket-linked callback + ATTEMPT_HISTORY
    _, cb_safe = _export_json_rows(c, ops, "CALLBACKS", filters={"domains": ["FOOD_SAFETY"]})
    assert {r["record_type"] for r in cb_safe["rows"]} == {"CALLBACK_REQUEST", "ATTEMPT_HISTORY"}
    assert {r["callback_id"] for r in cb_safe["rows"]} == {"cb-multi"}

    # 2. Ticket-only brand filter -> excludes standalone (ticket_id=None) & wrong brand callbacks!
    _, cb_brand = _export_json_rows(c, ops, "CALLBACKS", filters={"brands": ["brand-hs"]})
    assert {r["callback_id"] for r in cb_brand["rows"]} == {"cb-multi"}

    # 3. Date + domain filter -> includes authorized standalone callback (ticket_id=None)
    _, cb_stand = _export_json_rows(
        c,
        ops,
        "CALLBACKS",
        filters={"domains": ["WALLET"], "created_from": "2026-12-15T00:00:00Z", "created_to": "2026-12-15T23:59:59Z"},
    )
    assert [r["callback_id"] for r in cb_stand["rows"]] == ["cb-standalone"]

    # 4. selected_ids cannot bypass active filters or partner boundaries
    _, cb_bypass = _export_json_rows(
        c,
        ops,
        "CALLBACKS",
        filters={"brands": ["brand-hs"]},
        selected_ids=["cb-p2", "cb-standalone"],
    )
    assert cb_bypass["rows"] == []

    _, p1_bypass = _export_json_rows(c, p1, "TICKETS", selected_ids=["t-p2only"])
    assert p1_bypass["rows"] == []


def test_export_completeness_beyond_500_source_records_and_oversized_rejection(tmp_path: Path):
    """Exports inspect all source rows beyond old 500 cap without silent truncation and reject > max_export_rows explicitly."""
    env = _build_export_test_app(tmp_path, max_export_rows=60)
    con = sqlite3.connect(str(env["db_path"]))
    now = "2026-12-16T11:00:00Z"
    older = "2026-12-01T11:00:00Z"

    # Seed 15 older matching FOOD_SAFETY P1 tickets (oldest -> would sit beyond DESC LIMIT 500!)
    # Plus 550 newer DELIVERY P2 tickets -> 565 total source records!
    con.execute(
        "INSERT OR IGNORE INTO ticket_categories (id, code, name, level, domain_category, default_priority, default_severity, active, is_customer_visible, is_internal_only, evidence_required, is_safety_critical, display_order, form_schema_json, created_at, updated_at) "
        "VALUES ('cat-del', 'DELIVERY', 'Delivery', 1, 'DELIVERY', 'P2', 'MEDIUM', 1, 1, 0, 0, 0, 1, '{}', ?, ?)",
        (now, now),
    )
    con.execute(
        "INSERT OR IGNORE INTO ticket_categories (id, code, name, level, domain_category, default_priority, default_severity, active, is_customer_visible, is_internal_only, evidence_required, is_safety_critical, display_order, form_schema_json, created_at, updated_at) "
        "VALUES ('cat-safe', 'FOOD_SAFETY', 'Food Safety', 1, 'FOOD_SAFETY', 'P0', 'CRITICAL', 1, 1, 0, 0, 1, 2, '{}', ?, ?)",
        (now, now),
    )
    old_tids = []
    for idx in range(15):
        tid = f"t-old-{idx:02d}"
        old_tids.append(tid)
        con.execute(
            "INSERT INTO tickets (id, ticket_number, customer_id, intake_verified, category_id, domain_category, subject, description, source_channel, status, priority, severity, policy_version_id, escalation_level, metadata_json, idempotency_key, request_payload_hash, row_version, created_at, updated_at) "
            "VALUES (?, ?, 'cust-1', 1, 'cat-safe', 'FOOD_SAFETY', 'Old safety', 'd', 'WEB', 'NEW', 'P1', 'HIGH', 'pol-1', 0, '{}', ?, 'h', 1, ?, ?)",
            (tid, f"HT-O-{idx}", f"ik-{tid}", older, older),
        )
        con.execute(
            "INSERT INTO ticket_assignments (id, ticket_id, queue_id, agent_id, assignment_type, reason, assigned_by, assigned_at) VALUES (?, ?, 'q-1', 'a-1', 'MANUAL', 'Seeded old', 'ops-1', ?)",
            (f"asg-o-{idx}", tid, older),
        )
        con.execute(
            "INSERT INTO ticket_messages (id, ticket_id, sender_id, sender_type, visibility, body, channel, client_message_id, created_at) VALUES (?, ?, 'cust-1', 'CUSTOMER', 'CUSTOMER_PUBLIC', 'old msg', 'WEB', ?, ?)",
            (f"msg-o-{idx}", tid, f"cm-o-{idx}", older),
        )
        con.execute(
            "INSERT INTO callback_requests (id, callback_number, customer_id, session_epoch, contact_ref, contact_masked, status, ticket_id, domain_category, priority, is_safety_urgent, explicit_consent_confirmed, attempt_count, idempotency_key, payload_hash, row_version, created_at, updated_at) VALUES (?, ?, 'cust-1', 'ep-1', 'cref-1', '****1111', 'REQUESTED', ?, 'FOOD_SAFETY', 'P1', 0, 1, 0, ?, 'h', 1, ?, ?)",
            (f"cb-o-{idx}", f"CB-O-{idx}", tid, f"cbk-o-{idx}", older, older),
        )
        con.execute(
            "INSERT INTO audit_log (id, actor_id, actor_type, actor_role, action, entity_type, entity_id, ticket_id, correlation_id, diff_json, occurred_at) VALUES (?, 'ops-1', 'ADMIN', 'OPERATIONS_ADMIN', 'TICKET_CREATED', 'TICKET', ?, ?, 'c', '{}', ?)",
            (f"aud-o-{idx}", tid, tid, older),
        )

    for idx in range(550):
        tid = f"t-new-{idx:03d}"
        con.execute(
            "INSERT INTO tickets (id, ticket_number, customer_id, intake_verified, category_id, domain_category, subject, description, source_channel, status, priority, severity, policy_version_id, escalation_level, metadata_json, idempotency_key, request_payload_hash, row_version, created_at, updated_at) "
            "VALUES (?, ?, 'cust-1', 1, 'cat-del', 'DELIVERY', 'New deliv', 'd', 'WEB', 'NEW', 'P2', 'MEDIUM', 'pol-1', 0, '{}', ?, 'h', 1, ?, ?)",
            (tid, f"HT-N-{idx}", f"ik-{tid}", now, now),
        )
        con.execute(
            "INSERT INTO ticket_assignments (id, ticket_id, queue_id, agent_id, assignment_type, reason, assigned_by, assigned_at) VALUES (?, ?, 'q-2', 'a-2', 'MANUAL', 'Seeded new', 'ops-1', ?)",
            (f"asg-n-{idx}", tid, now),
        )
        con.execute(
            "INSERT INTO ticket_messages (id, ticket_id, sender_id, sender_type, visibility, body, channel, client_message_id, created_at) VALUES (?, ?, 'cust-1', 'CUSTOMER', 'CUSTOMER_PUBLIC', 'new msg', 'WEB', ?, ?)",
            (f"msg-n-{idx}", tid, f"cm-n-{idx}", now),
        )
        con.execute(
            "INSERT INTO callback_requests (id, callback_number, customer_id, session_epoch, contact_ref, contact_masked, status, ticket_id, domain_category, priority, is_safety_urgent, explicit_consent_confirmed, attempt_count, idempotency_key, payload_hash, row_version, created_at, updated_at) VALUES (?, ?, 'cust-1', 'ep-1', 'cref-1', '****1111', 'REQUESTED', ?, 'DELIVERY', 'P2', 0, 1, 0, ?, 'h', 1, ?, ?)",
            (f"cb-n-{idx}", f"CB-N-{idx}", tid, f"cbk-n-{idx}", now, now),
        )
        con.execute(
            "INSERT INTO audit_log (id, actor_id, actor_type, actor_role, action, entity_type, entity_id, ticket_id, correlation_id, diff_json, occurred_at) VALUES (?, 'ops-1', 'ADMIN', 'OPERATIONS_ADMIN', 'TICKET_CREATED', 'TICKET', ?, ?, 'c', '{}', ?)",
            (f"aud-n-{idx}", tid, tid, now),
        )
    con.commit()
    con.close()

    c = env["client"]
    sup = {"Authorization": "Bearer sup"}

    # Filtered older records beyond row index 500 MUST ALL be exported completely!
    f_old = {"domains": ["FOOD_SAFETY"], "priorities": ["P1"]}
    for ds, exp_count in [("TICKETS", 15), ("QUEUE_ASSIGNMENTS", 15), ("CONVERSATIONS", 15), ("CALLBACKS", 15), ("AUDIT_HISTORY", 15)]:
        m, pay = _export_json_rows(c, sup, ds, filters=f_old)
        assert m["row_count"] == exp_count, f"{ds} truncated beyond 500 rows: got {m['row_count']}"
        assert {r["ticket_id"] for r in pay["rows"]} == set(old_tids)

    # Multi-page PDF (55 rows, > old 45-row limit!) must render page 2 & contain row 55 without truncation!
    # Raise limit temporarily for 55-row PDF check, then enforce max_export_rows=60 failure on 565-row export!
    r55 = c.post(
        "/api/v1/support/admin/exports",
        headers=sup,
        json={"dataset": "TICKETS", "export_format": "PDF", "filters": {"domains": ["DELIVERY"]}, "selected_ids": [f"t-new-{i:03d}" for i in range(55)]},
    )
    assert r55.status_code == 201
    dl55 = c.get(f"/api/v1/support/admin/exports/{r55.json()['id']}/download", headers=sup)
    assert dl55.status_code == 200 and dl55.content.startswith(b"%PDF-1.4")
    assert b"/Count 2" in dl55.content and b"55." in dl55.content

    # Bounded oversized export (> max_export_rows=60) MUST abort early at 61 rows, reject explicitly (422) & mark FAILED!
    hydrated_batches = {"count": 0, "tickets": 0}
    orig_hydrate = env["repo"]._hydrate_ticket_batch

    def _spy_hydrate(conn, tickets, *, partner_scope_ids=None):
        hydrated_batches["count"] += 1
        hydrated_batches["tickets"] += len(tickets)
        return orig_hydrate(conn, tickets, partner_scope_ids=partner_scope_ids)

    env["repo"]._hydrate_ticket_batch = _spy_hydrate
    over = c.post(
        "/api/v1/support/admin/exports",
        headers=sup,
        json={"dataset": "TICKETS", "export_format": "CSV", "filters": {}},
    )
    assert over.status_code == 422, over.text
    assert hydrated_batches["count"] == 1 and hydrated_batches["tickets"] == 250  # Stopped in batch 1 (< 565)
    jobs = c.get("/api/v1/support/admin/exports", headers=sup).json()
    failed = [j for j in jobs if j["status"] == "FAILED"]
    assert len(failed) == 1
    assert failed[0]["row_count"] == 61 and failed[0]["bytes_purged"] is True
    assert failed[0]["metadata"]["aborted_early"] is True
    assert "exceeding" in (failed[0]["error_message"] or "")


def test_revoked_partner_access_blocks_download_of_previously_created_export(tmp_path: Path):
    """Revoking partner profile, case assignment or actor role blocks download of pre-existing export (403)."""
    env = _build_export_test_app(tmp_path)
    _seed_multi_partner_and_records(env["db_path"])
    c = env["client"]
    p1_hdr = {"Authorization": "Bearer p1"}

    res = c.post(
        "/api/v1/support/admin/exports",
        headers=p1_hdr,
        json={"dataset": "PARTNER_CASES", "export_format": "CSV", "filters": {}},
    )
    assert res.status_code == 201
    eid = res.json()["id"]

    # Works before revocation
    assert c.get(f"/api/v1/support/admin/exports/{eid}/download", headers=p1_hdr).status_code == 200

    # (a) Canonical role validation revoked
    env["auth"].revoked_actors.add("partner-1-admin")
    assert c.get(f"/api/v1/support/admin/exports/{eid}/download", headers=p1_hdr).status_code == 403
    env["auth"].revoked_actors.clear()

    # (b) Principal partner scope switched away from partner-1 (revoked partner-1 assignment)
    env["principals"]["Bearer p1_revoked"] = SupportPrincipal(
        "partner-1-admin", PrincipalType.PARTNER, SupportRole.PARTNER_ADMIN, partner_ids=frozenset({"partner-2"})
    )
    assert c.get(f"/api/v1/support/admin/exports/{eid}/download", headers={"Authorization": "Bearer p1_revoked"}).status_code == 403

    # (c) Partner profile deactivated in DB -> blocked even with valid bearer token!
    con = sqlite3.connect(str(env["db_path"]))
    con.execute("UPDATE partner_profiles SET active = 0 WHERE partner_id = 'partner-1'")
    con.commit()
    con.close()
    assert c.get(f"/api/v1/support/admin/exports/{eid}/download", headers=p1_hdr).status_code == 403

    # (d) Case ownership reassigned away from partner-1 -> live record-level check fails closed!
    con = sqlite3.connect(str(env["db_path"]))
    con.execute("UPDATE partner_profiles SET active = 1 WHERE partner_id = 'partner-1'")
    con.execute("UPDATE partner_cases SET partner_id = 'partner-2' WHERE id = 'pc-m-p1'")
    con.commit()
    con.close()
    assert c.get(f"/api/v1/support/admin/exports/{eid}/download", headers=p1_hdr).status_code == 403


def test_retention_policy_purges_bytes_on_cancel_and_expiry_and_enforces_all_formats(tmp_path: Path):
    """Verify byte scrubbing on cancel/expiry, rich dataset distinctions, and auth across CSV/XLSX/PDF/JSON."""
    env = _build_export_test_app(tmp_path)
    _seed_multi_partner_and_records(env["db_path"])
    c = env["client"]
    sup = {"Authorization": "Bearer sup"}
    ops = {"Authorization": "Bearer ops"}
    p1 = {"Authorization": "Bearer p1"}

    # All 4 formats verify auth (wrong actor 403, valid owner 200, real payload content & exact sha256)
    for fmt in ("CSV", "XLSX", "PDF", "JSON"):
        ds = "TICKETS"
        r = c.post("/api/v1/support/admin/exports", headers=ops, json={"dataset": ds, "export_format": fmt, "filters": {}})
        assert r.status_code == 201
        job = r.json()
        # Wrong owner Ops/Partner cannot download Ops's file (unless Super/Compliance)
        assert c.get(f"/api/v1/support/admin/exports/{job['id']}/download", headers=p1).status_code == 403
        dl = c.get(f"/api/v1/support/admin/exports/{job['id']}/download", headers=ops)
        assert dl.status_code == 200
        assert hashlib.sha256(dl.content).hexdigest() == job["content_sha256"]
        if fmt == "CSV":
            rows = list(csv.DictReader(io.StringIO(dl.content.decode("utf-8"))))
            assert {x["ticket_id"] for x in rows} == {"t-multi", "t-p2only"}
        elif fmt == "XLSX":
            with zipfile.ZipFile(io.BytesIO(dl.content)) as zf:
                xml_txt = zf.read("xl/worksheets/sheet1.xml").decode("utf-8")
                assert "t-multi" in xml_txt and "t-p2only" in xml_txt
        elif fmt == "PDF":
            assert dl.content.startswith(b"%PDF-1.4") and b"HT-M1" in dl.content
        else:
            parsed = json.loads(dl.content.decode("utf-8"))
            assert parsed["meta"]["actual_exported_rows"] == len(parsed["rows"]) == job["row_count"]
            assert parsed["meta"]["dataset_scope_mode"] == "TICKET_SCOPED"
            assert "AUDIT_HISTORY" in parsed["meta"]["distinction_note"]

    # Dataset distinctions: AUDIT_HISTORY combines AUDIT_LOG + STATUS_HISTORY; AUTOMATION_NOTIFICATIONS combines both!
    super_h = {"Authorization": "Bearer super"}
    _, aud_pay = _export_json_rows(c, sup, "AUDIT_HISTORY", filters={"statuses": ["IN_PROGRESS"]})
    assert {r["record_type"] for r in aud_pay["rows"]} == {"AUDIT_LOG", "STATUS_HISTORY"}
    _, aut_pay = _export_json_rows(c, super_h, "AUTOMATION_NOTIFICATIONS", filters={"priorities": ["P0"]})
    assert {r["record_type"] for r in aut_pay["rows"]} == {"AUTOMATION_RUN", "NOTIFICATION_DELIVERY"}

    # Retention policy: Cancel purges content_bytes to NULL in SQLite & blocks download (409)
    e_can = c.post("/api/v1/support/admin/exports", headers=ops, json={"dataset": "TICKETS", "export_format": "CSV"}).json()
    c_res = c.post(f"/api/v1/support/admin/exports/{e_can['id']}/cancel", headers=ops)
    assert c_res.status_code == 200 and c_res.json()["status"] == "CANCELLED" and c_res.json()["bytes_purged"] is True
    assert c.get(f"/api/v1/support/admin/exports/{e_can['id']}/download", headers=ops).status_code == 409

    # Retention policy: Expiry purges content_bytes to NULL in SQLite & blocks download (409)
    e_exp = c.post(
        "/api/v1/support/admin/exports",
        headers=ops,
        json={"dataset": "TICKETS", "export_format": "JSON", "ttl_seconds": 60},
    ).json()
    env["clock"]["now"] = env["clock"]["now"] + timedelta(seconds=120)
    assert c.get(f"/api/v1/support/admin/exports/{e_exp['id']}/download", headers=ops).status_code == 409
    meta_after = c.get(f"/api/v1/support/admin/exports/{e_exp['id']}", headers=ops).json()
    assert meta_after["status"] == "EXPIRED" and meta_after["bytes_purged"] is True

    con = sqlite3.connect(str(env["db_path"]))
    for eid_chk, st_exp in [(e_can["id"], "CANCELLED"), (e_exp["id"], "EXPIRED")]:
        row = con.execute("SELECT status, content_bytes FROM admin_export_jobs WHERE id = ?", (eid_chk,)).fetchone()
        assert row[0] == st_exp and row[1] is None, f"Retention leak: {eid_chk} bytes still stored!"
    con.close()


def _seed_550_partner_tickets_and_cases(db_path: Path) -> list:
    """Seed 550 tickets & 550 partner-1 cases ordered deterministically so item 549 is beyond index 500."""
    con = sqlite3.connect(str(db_path))
    now = "2026-12-16T10:00:00Z"
    con.execute(
        "INSERT OR IGNORE INTO ticket_categories (id, code, name, level, domain_category, default_priority, default_severity, active, is_customer_visible, is_internal_only, evidence_required, is_safety_critical, display_order, form_schema_json, created_at, updated_at) "
        "VALUES ('cat-del', 'DELIVERY', 'Delivery', 1, 'DELIVERY', 'P2', 'MEDIUM', 1, 1, 0, 0, 0, 1, '{}', ?, ?)",
        (now, now),
    )
    for pid in ("partner-1", "partner-2"):
        con.execute(
            "INSERT OR REPLACE INTO partner_profiles (id, partner_id, partner_name, portal_mode, active, created_at, updated_at) VALUES (?, ?, ?, 'PORTAL', 1, ?, ?)",
            (f"pp-{pid}", pid, pid, now, now),
        )
    seeded = []
    for idx in range(550):
        tid = f"t-p1-{idx:04d}"
        pcid = f"pc-p1-{idx:04d}"
        ts = f"2026-12-16T10:{idx // 60:02d}:{idx % 60:02d}Z"
        con.execute(
            "INSERT INTO tickets (id, ticket_number, customer_id, intake_verified, category_id, domain_category, subject, description, source_channel, status, priority, severity, policy_version_id, escalation_level, metadata_json, idempotency_key, request_payload_hash, row_version, created_at, updated_at) "
            "VALUES (?, ?, 'cust-1', 1, 'cat-del', 'DELIVERY', 'P1 Bulk', 'd', 'WEB', 'OPEN', 'P2', 'MEDIUM', 'pol-1', 0, '{}', ?, 'h', 1, ?, ?)",
            (tid, f"HT-550-{idx:04d}", f"ik-{tid}", ts, ts),
        )
        con.execute(
            "INSERT INTO ticket_entity_links (id, ticket_id, entity_type, entity_id, partner_id, brand_id, brand_name, snapshot_json, created_at) "
            "VALUES (?, ?, 'ORDER', ?, 'partner-1', 'brand-hs', 'HydroSip Gear', '{}', ?)",
            (f"lnk-{idx:04d}", tid, f"ord-{idx:04d}", ts),
        )
        con.execute(
            "INSERT INTO partner_cases (id, ticket_id, partner_id, scope_key, issue_category_id, status, order_id, proposed_resolution_json, row_version, created_at, updated_at) "
            "VALUES (?, ?, 'partner-1', ?, 'cat-del', 'OPEN', ?, '{}', 1, ?, ?)",
            (pcid, tid, f"ord-{idx:04d}", f"ord-{idx:04d}", ts, ts),
        )
        seeded.append((tid, pcid))
    con.commit()
    con.close()
    return seeded


def test_more_than_500_exported_tickets_and_complete_auth_manifest_all_formats(tmp_path: Path):
    """Exports >500 tickets retain complete un-truncated auth manifest across CSV/XLSX/PDF/JSON without exposing IDs to clients."""
    env = _build_export_test_app(tmp_path, max_export_rows=5000)
    seeded = _seed_550_partner_tickets_and_cases(env["db_path"])
    c = env["client"]
    p1 = {"Authorization": "Bearer p1"}
    expected_tids = {tid for tid, _ in seeded}

    for fmt in ("CSV", "XLSX", "PDF", "JSON"):
        res = c.post(
            "/api/v1/support/admin/exports",
            headers=p1,
            json={"dataset": "TICKETS", "export_format": fmt, "filters": {}},
        )
        assert res.status_code == 201, res.text
        job_resp = res.json()
        assert job_resp["row_count"] == 550
        # Client-facing job responses must NEVER leak internal _auth_manifest or exported_ticket_ids!
        assert "_auth_manifest" not in job_resp["metadata"]
        assert "exported_ticket_ids" not in job_resp["metadata"]

        job_get = c.get(f"/api/v1/support/admin/exports/{job_resp['id']}", headers=p1).json()
        assert "_auth_manifest" not in job_get["metadata"]

        internal_job = asyncio.run(
            env["repo"].get_export_job(job_resp["id"], include_bytes=False, include_auth_manifest=True)
        )
        assert internal_job is not None
        manifest = internal_job["_auth_manifest"]
        assert manifest["row_count"] == 550
        assert set(manifest["ticket_ids"]) == expected_tids

        dl = c.get(f"/api/v1/support/admin/exports/{job_resp['id']}/download", headers=p1)
        assert dl.status_code == 200
        if fmt == "CSV":
            rows = list(csv.DictReader(io.StringIO(dl.content.decode("utf-8"))))
            assert {r["ticket_id"] for r in rows} == expected_tids
        elif fmt == "XLSX":
            with zipfile.ZipFile(io.BytesIO(dl.content)) as zf:
                sheet = zf.read("xl/worksheets/sheet1.xml").decode("utf-8")
                assert "t-p1-0000" in sheet and "t-p1-0549" in sheet
        elif fmt == "PDF":
            assert dl.content.startswith(b"%PDF-1.4") and b"550." in dl.content and b"HT-550-0549" in dl.content
        else:
            parsed = json.loads(dl.content.decode("utf-8"))
            assert {r["ticket_id"] for r in parsed["rows"]} == expected_tids
            assert "_auth_manifest" not in parsed["meta"]


def test_more_than_500_exported_partner_cases_and_revocation_beyond_500_ids(tmp_path: Path):
    """Exports >500 partner cases retain all 550 IDs and revoking record beyond index 500 blocks download (403)."""
    env = _build_export_test_app(tmp_path, max_export_rows=5000)
    seeded = _seed_550_partner_tickets_and_cases(env["db_path"])
    c = env["client"]
    p1 = {"Authorization": "Bearer p1"}

    res = c.post(
        "/api/v1/support/admin/exports",
        headers=p1,
        json={"dataset": "PARTNER_CASES", "export_format": "CSV", "filters": {}},
    )
    assert res.status_code == 201
    eid = res.json()["id"]
    assert res.json()["row_count"] == 550

    internal_job = asyncio.run(env["repo"].get_export_job(eid, include_auth_manifest=True))
    assert internal_job is not None
    assert len(internal_job["_auth_manifest"]["case_ids"]) == 550
    assert len(internal_job["_auth_manifest"]["ticket_ids"]) == 550

    # Succeeds before revocation
    dl_ok = c.get(f"/api/v1/support/admin/exports/{eid}/download", headers=p1)
    assert dl_ok.status_code == 200
    assert len(list(csv.DictReader(io.StringIO(dl_ok.content.decode("utf-8"))))) == 550

    # Reassign the OLDEST case & ticket (#0000 -> index 549 in DESC order, beyond old [:500] cutoff!) to partner-2
    con = sqlite3.connect(str(env["db_path"]))
    oldest_tid, oldest_pcid = seeded[0]
    con.execute("UPDATE partner_cases SET partner_id = 'partner-2' WHERE id = ?", (oldest_pcid,))
    con.execute("UPDATE ticket_entity_links SET partner_id = 'partner-2' WHERE ticket_id = ?", (oldest_tid,))
    con.commit()
    con.close()

    # Live revalidation MUST catch revocation of record #549 beyond index 500 and reject with 403!
    dl_revoked = c.get(f"/api/v1/support/admin/exports/{eid}/download", headers=p1)
    assert dl_revoked.status_code == 403


def test_incomplete_missing_or_tampered_auth_manifest_fails_closed(tmp_path: Path):
    """Download fails closed (403) when authorization manifest is missing, truncated/incomplete, or tampered."""
    env = _build_export_test_app(tmp_path)
    _seed_multi_partner_and_records(env["db_path"])
    c = env["client"]
    p1 = {"Authorization": "Bearer p1"}
    sup = {"Authorization": "Bearer sup"}

    res = c.post("/api/v1/support/admin/exports", headers=sup, json={"dataset": "TICKETS", "export_format": "CSV"})
    assert res.status_code == 201
    eid = res.json()["id"]
    assert res.json()["row_count"] == 2

    res_pc = c.post("/api/v1/support/admin/exports", headers=p1, json={"dataset": "PARTNER_CASES", "export_format": "CSV"})
    assert res_pc.status_code == 201
    eid_pc = res_pc.json()["id"]

    con = sqlite3.connect(str(env["db_path"]))
    orig_meta = json.loads(con.execute("SELECT metadata_json FROM admin_export_jobs WHERE id = ?", (eid,)).fetchone()[0])

    # (a) Incomplete ticket_ids manifest (truncated to 1 of 2 rows, even with recomputed digest) -> 403 fail-closed
    trunc_meta = dict(orig_meta)
    bad_man = dict(orig_meta["_auth_manifest"])
    bad_man["ticket_ids"] = bad_man["ticket_ids"][:1]
    bad_man["manifest_digest"] = AdminOpsService._compute_auth_manifest_digest(bad_man)
    trunc_meta["_auth_manifest"] = bad_man
    con.execute("UPDATE admin_export_jobs SET metadata_json = ? WHERE id = ?", (json.dumps(trunc_meta), eid))
    con.commit()
    assert c.get(f"/api/v1/support/admin/exports/{eid}/download", headers=sup).status_code == 403

    # (b) Tampered digest -> 403 fail-closed
    tampered_meta = dict(orig_meta)
    tampered_man = dict(orig_meta["_auth_manifest"])
    tampered_man["manifest_digest"] = "0" * 64
    tampered_meta["_auth_manifest"] = tampered_man
    con.execute("UPDATE admin_export_jobs SET metadata_json = ? WHERE id = ?", (json.dumps(tampered_meta), eid))
    con.commit()
    assert c.get(f"/api/v1/support/admin/exports/{eid}/download", headers=sup).status_code == 403

    # (c) Missing _auth_manifest entirely -> 403 fail-closed
    missing_meta = dict(orig_meta)
    missing_meta.pop("_auth_manifest", None)
    con.execute("UPDATE admin_export_jobs SET metadata_json = ? WHERE id = ?", (json.dumps(missing_meta), eid))
    con.commit()
    assert c.get(f"/api/v1/support/admin/exports/{eid}/download", headers=sup).status_code == 403

    # (d) Missing/empty case_ids on PARTNER_CASES -> 403 fail-closed
    pc_meta = json.loads(con.execute("SELECT metadata_json FROM admin_export_jobs WHERE id = ?", (eid_pc,)).fetchone()[0])
    pc_meta["_auth_manifest"]["case_ids"] = []
    pc_meta["_auth_manifest"]["manifest_digest"] = AdminOpsService._compute_auth_manifest_digest(pc_meta["_auth_manifest"])
    con.execute("UPDATE admin_export_jobs SET metadata_json = ? WHERE id = ?", (json.dumps(pc_meta), eid_pc))
    con.commit()
    con.close()
    assert c.get(f"/api/v1/support/admin/exports/{eid_pc}/download", headers=p1).status_code == 403


def test_revoked_conversation_and_evidence_visibility_blocks_download(tmp_path: Path):
    """Escalating message visibility to INTERNAL_ONLY or attachment visibility to CLINICAL_RESTRICTED blocks prior exports."""
    env = _build_export_test_app(tmp_path)
    _seed_multi_partner_and_records(env["db_path"])
    c = env["client"]
    p1 = {"Authorization": "Bearer p1"}
    ops = {"Authorization": "Bearer ops"}

    # 1. Partner 1 creates CONVERSATIONS export when msg-m-cust is CUSTOMER_PUBLIC
    msg_exp = c.post("/api/v1/support/admin/exports", headers=p1, json={"dataset": "CONVERSATIONS", "export_format": "JSON"}).json()
    assert c.get(f"/api/v1/support/admin/exports/{msg_exp['id']}/download", headers=p1).status_code == 200

    # Later msg-m-cust is reclassified to INTERNAL_ONLY -> partner-1 download MUST fail closed (403)!
    con = sqlite3.connect(str(env["db_path"]))
    con.execute("UPDATE ticket_messages SET visibility = 'INTERNAL_ONLY' WHERE id = 'msg-m-cust'")
    con.commit()
    assert c.get(f"/api/v1/support/admin/exports/{msg_exp['id']}/download", headers=p1).status_code == 403

    # 2. Ops Admin creates EVIDENCE_METADATA export when att-m-p1 is PARTNER_SHARED & CLEAN
    ev_exp = c.post("/api/v1/support/admin/exports", headers=ops, json={"dataset": "EVIDENCE_METADATA", "export_format": "CSV"}).json()
    assert c.get(f"/api/v1/support/admin/exports/{ev_exp['id']}/download", headers=ops).status_code == 200

    # Later att-m-p1 is reclassified to CLINICAL_RESTRICTED -> Ops download MUST fail closed (403)!
    con.execute("UPDATE ticket_attachments SET visibility = 'CLINICAL_RESTRICTED' WHERE id = 'att-m-p1'")
    con.commit()
    con.close()
    assert c.get(f"/api/v1/support/admin/exports/{ev_exp['id']}/download", headers=ops).status_code == 403


def test_bounded_resource_usage_aborts_early_without_loading_unbounded_rows(tmp_path: Path):
    """Enforcing max_export_rows aborts bounded streaming without hydrating excess DB rows into memory."""
    env = _build_export_test_app(tmp_path, max_export_rows=50)
    _seed_550_partner_tickets_and_cases(env["db_path"])
    c = env["client"]
    p1 = {"Authorization": "Bearer p1"}

    hydrated = {"batches": 0, "rows": 0}
    orig_hydrate = env["repo"]._hydrate_ticket_batch

    def _spy(conn, tickets, *, partner_scope_ids=None):
        hydrated["batches"] += 1
        hydrated["rows"] += len(tickets)
        return orig_hydrate(conn, tickets, partner_scope_ids=partner_scope_ids)

    env["repo"]._hydrate_ticket_batch = _spy
    res = c.post("/api/v1/support/admin/exports", headers=p1, json={"dataset": "TICKETS", "export_format": "JSON"})
    assert res.status_code == 422
    # Must stop in batch 1 (250 tickets hydrated) at row_count=51 rather than loading all 550 rows!
    assert hydrated["batches"] == 1 and hydrated["rows"] == 250
    jobs = c.get("/api/v1/support/admin/exports", headers=p1).json()
    failed = [j for j in jobs if j["status"] == "FAILED"]
    assert len(failed) == 1 and failed[0]["row_count"] == 51 and failed[0]["bytes_purged"] is True
    con = sqlite3.connect(str(env["db_path"]))
    row = con.execute("SELECT content_bytes FROM admin_export_jobs WHERE id = ?", (failed[0]["id"],)).fetchone()
    con.close()
    assert row[0] is None
