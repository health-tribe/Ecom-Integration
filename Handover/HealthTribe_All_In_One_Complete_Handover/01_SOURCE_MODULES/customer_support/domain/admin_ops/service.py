"""Admin Extension domain service: dashboard intelligence, issue buckets, bulk queue ops, views & exports."""
from datetime import datetime, timedelta, timezone
import hashlib
import hmac
import json
from typing import Any, Callable, Dict, List, Optional, Sequence, Tuple
import uuid

from customer_support.domain.admin_ops.exporters import (
    filter_columns,
    render_csv_bytes,
    render_json_bytes,
    render_pdf_summary_bytes,
    render_xlsx_bytes,
)
from customer_support.domain.enums import PrincipalType, SupportRole
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    ConcurrencyConflictError,
    EntityNotFoundError,
    PolicyViolationError,
    SupportError,
    ValidationError,
)
from customer_support.domain.models import SupportPrincipal, validate_safe_id
from customer_support.middleware.audit import build_audit_entry
from customer_support.middleware.authorization import (
    INTERNAL_AGENT_ROLES,
    PARTNER_ROLES,
    SUPERVISOR_AND_ADMIN_ROLES,
    require_roles,
)
from customer_support.persistence.sqlite_admin_ops import ExportBoundExceededError, SQLiteAdminOpsRepository


ADMIN_SEARCH_ROLES = INTERNAL_AGENT_ROLES | PARTNER_ROLES
BULK_ASSIGN_ROLES = SUPERVISOR_AND_ADMIN_ROLES | frozenset({SupportRole.CUSTOMER_CARE})
BULK_ESCALATE_ROLES = SUPERVISOR_AND_ADMIN_ROLES | frozenset({SupportRole.COMPLIANCE_OFFICER})

REPORT_ROLE_MAP = {
    "daily-operations": INTERNAL_AGENT_ROLES,
    "ageing": SUPERVISOR_AND_ADMIN_ROLES | frozenset({SupportRole.FINANCE_ADMIN, SupportRole.TECHNICAL_ADMIN, SupportRole.COMPLIANCE_OFFICER}),
    "resolution-performance": SUPERVISOR_AND_ADMIN_ROLES | frozenset({SupportRole.FINANCE_ADMIN, SupportRole.COMPLIANCE_OFFICER}),
    "agents-queues": SUPERVISOR_AND_ADMIN_ROLES | frozenset({SupportRole.OPERATIONS_ADMIN, SupportRole.TECHNICAL_ADMIN}),
    "brands": SUPERVISOR_AND_ADMIN_ROLES | frozenset({SupportRole.COMPLIANCE_OFFICER, SupportRole.OPERATIONS_ADMIN}),
    "product-safety": SUPERVISOR_AND_ADMIN_ROLES | frozenset({SupportRole.COMPLIANCE_OFFICER}),
    "payment-refunds": frozenset({SupportRole.FINANCE_ADMIN, SupportRole.OPERATIONS_ADMIN, SupportRole.SUPPORT_SUPERVISOR, SupportRole.SUPER_ADMIN}),
    "callbacks": SUPERVISOR_AND_ADMIN_ROLES | frozenset({SupportRole.CUSTOMER_CARE}),
    "notifications": frozenset({SupportRole.TECHNICAL_ADMIN, SupportRole.OPERATIONS_ADMIN, SupportRole.SUPER_ADMIN}),
}

EXPORT_DATASET_ROLES = {
    "TICKETS": INTERNAL_AGENT_ROLES | PARTNER_ROLES,
    "QUEUE_ASSIGNMENTS": SUPERVISOR_AND_ADMIN_ROLES,
    "SLA_CLOCKS": INTERNAL_AGENT_ROLES | PARTNER_ROLES,
    "BRAND_PRODUCT_SKU": SUPERVISOR_AND_ADMIN_ROLES | PARTNER_ROLES,
    "PARTNER_CASES": SUPERVISOR_AND_ADMIN_ROLES | PARTNER_ROLES,
    "FINANCIAL_RESOLUTIONS": frozenset({SupportRole.FINANCE_ADMIN, SupportRole.SUPPORT_SUPERVISOR, SupportRole.SUPER_ADMIN}),
    "CALLBACKS": SUPERVISOR_AND_ADMIN_ROLES | frozenset({SupportRole.CUSTOMER_CARE}),
    "CONVERSATIONS": INTERNAL_AGENT_ROLES | PARTNER_ROLES,
    "EVIDENCE_METADATA": SUPERVISOR_AND_ADMIN_ROLES | frozenset({SupportRole.COMPLIANCE_OFFICER}),
    "SAFETY_INCIDENTS": SUPERVISOR_AND_ADMIN_ROLES | frozenset({SupportRole.COMPLIANCE_OFFICER}),
    "CSAT": SUPERVISOR_AND_ADMIN_ROLES | frozenset({SupportRole.FINANCE_ADMIN, SupportRole.OPERATIONS_ADMIN}),
    "KNOWLEDGE_BASE": INTERNAL_AGENT_ROLES | PARTNER_ROLES,
    "AUTOMATION_NOTIFICATIONS": frozenset({SupportRole.TECHNICAL_ADMIN, SupportRole.OPERATIONS_ADMIN, SupportRole.SUPER_ADMIN}),
    "AUDIT_HISTORY": frozenset({SupportRole.COMPLIANCE_OFFICER, SupportRole.SUPPORT_SUPERVISOR, SupportRole.SUPER_ADMIN}),
}

EXPORT_MIME = {
    "CSV": "text/csv; charset=utf-8",
    "XLSX": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
    "PDF": "application/pdf",
    "JSON": "application/json; charset=utf-8",
}

VALID_BUCKET_DIMENSIONS = frozenset({"BRAND", "ISSUE_CATEGORY", "PRODUCT", "SKU", "PARTNER", "SLA", "COMBINED"})
FORBIDDEN_BULK_OPS = frozenset({"REFUND", "APPROVE", "AUTO_RESOLVE", "RESOLVE", "CUSTOMER_REFUND", "FINANCIAL_APPROVE"})
DEFAULT_MAX_EXPORT_ROWS = 5000

EXPORT_DATASET_DEFINITIONS: Dict[str, Dict[str, str]] = {
    "TICKETS": {
        "scope_mode": "TICKET_SCOPED",
        "description": "Ticket register snapshot (current ticket state, ownership, priority, brand attribution & partner scope).",
        "distinction_note": "Current register snapshot only; full lifecycle & status transitions live in AUDIT_HISTORY.",
        "pii_redaction": "Excludes raw free-text ticket descriptions and raw customer phone numbers.",
    },
    "QUEUE_ASSIGNMENTS": {
        "scope_mode": "TICKET_SCOPED",
        "description": "Ticket queue & agent assignment history for matched tickets.",
        "distinction_note": "Strictly ticket-scoped; zero matching tickets yields 0 rows.",
        "pii_redaction": "Actor & queue IDs only; no customer PII.",
    },
    "SLA_CLOCKS": {
        "scope_mode": "TICKET_SCOPED",
        "description": "Independent SLA clock instances (FIRST_RESPONSE, PARTNER_ACK, RESOLUTION, CUSTOMER_UPDATE) for matched tickets.",
        "distinction_note": "Partner-scoped principals see own subcase & shared master clocks only.",
        "pii_redaction": "Operational clock timestamps only.",
    },
    "BRAND_PRODUCT_SKU": {
        "scope_mode": "TICKET_SCOPED",
        "description": "Authoritative purchase-time brand, product, SKU & batch entity links for matched tickets.",
        "distinction_note": "Partner-scoped principals see only their authorized brand/order entity links on multi-partner tickets.",
        "pii_redaction": "Catalog attribution IDs only.",
    },
    "PARTNER_CASES": {
        "scope_mode": "TICKET_SCOPED",
        "description": "Partner operational subcase lifecycle records & non-binding resolution proposals.",
        "distinction_note": "Partner subcases are distinct from financial recovery & settlement records in FINANCIAL_RESOLUTIONS (read-only linked_recovery_state summary only).",
        "pii_redaction": "Scoped strictly to authorized partners on multi-partner tickets.",
    },
    "FINANCIAL_RESOLUTIONS": {
        "scope_mode": "TICKET_SCOPED",
        "description": "Authoritative resolution proposals, maker-checker approvals, execution states & partner recovery records.",
        "distinction_note": "Finance/Supervisor recovery & settlement records; distinct from PARTNER_CASES operational subcases.",
        "pii_redaction": "Financial & recovery IDs restricted to Finance/Supervisor/Super Admin.",
    },
    "CALLBACKS": {
        "scope_mode": "CALLBACK_HYBRID",
        "description": "Customer callback requests paired with chronological callback attempt & reschedule history.",
        "distinction_note": "Explicit record_type separates CALLBACK_REQUEST vs ATTEMPT_HISTORY; respects both callback & ticket filters while supporting authorized standalone callbacks.",
        "pii_redaction": "Masked contact numbers only (contact_masked); raw phone numbers and contact_ref excluded.",
    },
    "CONVERSATIONS": {
        "scope_mode": "TICKET_SCOPED",
        "description": "Ticket conversation messages distinguishing metadata-only rows from authorized message content.",
        "distinction_note": "Explicit record_type & content_included flag; partners never receive INTERNAL_ONLY notes or sibling-partner case messages.",
        "pii_redaction": "Clinical restricted records blocked unless Compliance/Super Admin; spreadsheet formula prefixes escaped.",
    },
    "EVIDENCE_METADATA": {
        "scope_mode": "TICKET_SCOPED",
        "description": "Attachment governance metadata (filename, MIME, byte size, quarantine scan status, legal hold) for matched tickets.",
        "distinction_note": "Metadata register only; never exports raw file binaries or signed storage URLs.",
        "pii_redaction": "CLINICAL_RESTRICTED records excluded unless Compliance/Super Admin; sibling-partner evidence excluded.",
    },
    "SAFETY_INCIDENTS": {
        "scope_mode": "TICKET_SCOPED",
        "description": "P0 and FOOD_SAFETY urgent incident register extracted from matched authorized tickets.",
        "distinction_note": "Strictly scoped safety subset of TICKETS.",
        "pii_redaction": "No raw customer contacts or clinical binaries.",
    },
    "CSAT": {
        "scope_mode": "TICKET_SCOPED",
        "description": "Customer satisfaction scores and resolution confirmation responses linked to matched tickets.",
        "distinction_note": "Strictly ticket-scoped; zero matching tickets yields 0 rows.",
        "pii_redaction": "Excludes customer PII; score & category only.",
    },
    "KNOWLEDGE_BASE": {
        "scope_mode": "GLOBAL_KB",
        "description": "Knowledge Base article catalog versions & publication audiences.",
        "distinction_note": "Global reference catalog; partners receive APPROVED customer/partner articles only.",
        "pii_redaction": "No customer or operational PII.",
    },
    "AUTOMATION_NOTIFICATIONS": {
        "scope_mode": "TICKET_SCOPED",
        "description": "Deterministic automation execution runs combined with downstream notification delivery attempts.",
        "distinction_note": "Explicit record_type distinguishes AUTOMATION_RUN vs NOTIFICATION_DELIVERY; excludes recipient PII.",
        "pii_redaction": "No recipient email/phone/deep-link token payloads exported.",
    },
    "AUDIT_HISTORY": {
        "scope_mode": "TICKET_SCOPED",
        "description": "Append-only immutable audit log paired with ticket status transition lifecycle history.",
        "distinction_note": "Full lifecycle history (AUDIT_LOG + STATUS_HISTORY); distinct from TICKETS snapshot and strictly ticket/partner-scoped when filters apply.",
        "pii_redaction": "Diff blobs omitted; clinical audit actions gated on Compliance/Super Admin.",
    },
}


def _default_clock() -> datetime:
    return datetime.now(timezone.utc)


class AdminOpsService:
    """Service layer enforcing RBAC, partner scope, OCC, formula safety & export revalidation."""

    def __init__(
        self,
        repo: SQLiteAdminOpsRepository,
        *,
        assignment_service: Any = None,
        ticket_repo: Any = None,
        auth_provider: Any = None,
        max_export_rows: int = DEFAULT_MAX_EXPORT_ROWS,
        clock: Callable[[], datetime] = _default_clock,
    ) -> None:
        self.repo = repo
        self.assignment_service = assignment_service
        self.ticket_repo = ticket_repo
        self.auth_provider = auth_provider
        self.max_export_rows = max(1, max_export_rows)
        self.clock = clock

    @staticmethod
    def _partner_scope(verified: SupportPrincipal, requested_partner_ids: Optional[Sequence[str]] = None) -> Optional[List[str]]:
        if verified.partner_ids:
            if requested_partner_ids:
                req = set(requested_partner_ids)
                if not req.issubset(verified.partner_ids):
                    raise AuthorizationDeniedError("Partner-scoped principal denied cross-partner filter")
                return sorted(req)
            return sorted(verified.partner_ids)
        return sorted({p for p in requested_partner_ids if p}) if requested_partner_ids else None

    async def get_dashboard_intelligence(
        self,
        principal: Optional[SupportPrincipal],
        *,
        partner_id: Optional[str] = None,
    ) -> Dict[str, Any]:
        verified = require_roles(principal, ADMIN_SEARCH_ROLES)
        scope = self._partner_scope(verified, [partner_id] if partner_id else None)
        return await self.repo.compute_dashboard_intelligence(
            partner_scope_ids=scope,
            now_utc=self.clock(),
        )

    async def get_issue_buckets(
        self,
        principal: Optional[SupportPrincipal],
        *,
        dimension: str,
        secondary_dimension: Optional[str] = None,
        include_closed: bool = False,
        partner_id: Optional[str] = None,
    ) -> Dict[str, Any]:
        verified = require_roles(principal, ADMIN_SEARCH_ROLES)
        dim = dimension.strip().upper()
        if dim not in VALID_BUCKET_DIMENSIONS:
            raise ValidationError(f"Unsupported bucket dimension: {dimension}")
        if dim == "COMBINED":
            dim = "BRAND"
            secondary_dimension = secondary_dimension or "ISSUE_CATEGORY"
        sec = secondary_dimension.strip().upper() if secondary_dimension else None
        if sec and sec not in (VALID_BUCKET_DIMENSIONS - {"COMBINED"}):
            raise ValidationError(f"Unsupported secondary bucket dimension: {secondary_dimension}")
        scope = self._partner_scope(verified, [partner_id] if partner_id else None)
        return await self.repo.compute_issue_buckets(
            dimension=dim,
            secondary_dimension=sec,
            include_closed=include_closed,
            partner_scope_ids=scope,
        )

    async def search_tickets(
        self,
        principal: Optional[SupportPrincipal],
        *,
        filters: Dict[str, Any],
    ) -> Dict[str, Any]:
        verified = require_roles(principal, ADMIN_SEARCH_ROLES)
        scope = self._partner_scope(verified, None)
        return await self.repo.search_tickets(
            filters=filters,
            partner_scope_ids=scope,
            now_utc=self.clock(),
        )

    async def execute_bulk_operation(
        self,
        principal: Optional[SupportPrincipal],
        *,
        operation: str,
        items: Sequence[Dict[str, Any]],
        queue_id: Optional[str] = None,
        agent_id: Optional[str] = None,
        target_level: Optional[int] = None,
        priority_override: Optional[str] = None,
        reason: str = "",
        correlation_id: Optional[str] = None,
    ) -> Dict[str, Any]:
        op = operation.strip().upper()
        if op in FORBIDDEN_BULK_OPS or op not in {"ASSIGN", "REASSIGN", "ESCALATE"}:
            raise PolicyViolationError(
                f"Bulk operation '{operation}' is forbidden; bulk refunds, financial approvals, and auto-resolution are prohibited"
            )
        if not reason or len(reason.strip()) < 3:
            raise ValidationError("Audit reason is required for bulk operations")
        if not items or len(items) > 100:
            raise ValidationError("Bulk operation must include 1 to 100 tickets")

        if op in {"ASSIGN", "REASSIGN"}:
            verified = require_roles(principal, BULK_ASSIGN_ROLES)
            if verified.role in PARTNER_ROLES:
                raise AuthorizationDeniedError("Partner actors cannot perform bulk ticket queue assignment")
            if self.assignment_service is None:
                raise ValidationError("AssignmentService is required for bulk assign")
        else:
            verified = require_roles(principal, BULK_ESCALATE_ROLES)

        corr = correlation_id or uuid.uuid4().hex
        outcomes: List[Dict[str, Any]] = []
        succeeded = 0
        conflicts = 0
        failed = 0

        for entry in items:
            tid = str(entry.get("ticket_id") or "")
            ver = int(entry.get("expected_row_version") or 0)
            try:
                validate_safe_id(tid, "ticket_id")
                if op in {"ASSIGN", "REASSIGN"}:
                    atype = "REASSIGNMENT" if op == "REASSIGN" else "MANUAL"
                    _asn, new_ver = await self.assignment_service.assign_ticket(
                        verified,
                        tid,
                        queue_id=queue_id,
                        agent_id=agent_id,
                        expected_row_version=ver,
                        assignment_type=atype,
                        reason=f"[BULK:{op}] {reason.strip()}",
                        correlation_id=corr,
                    )
                    outcomes.append({"ticket_id": tid, "status": "SUCCESS", "new_row_version": new_ver, "message": f"{op} applied"})
                    succeeded += 1
                else:
                    t = await self.ticket_repo.get_ticket(tid) if self.ticket_repo is not None else None
                    if t is None:
                        raise EntityNotFoundError(f"Ticket not found: {tid}")
                    if verified.partner_ids:
                        linked_p = {lnk.partner_id for lnk in t.entity_links if lnk.partner_id}
                        if not linked_p or not linked_p.issubset(verified.partner_ids):
                            raise AuthorizationDeniedError("Partner-scoped principal denied cross-partner escalation")
                    audit = build_audit_entry(
                        principal=verified,
                        action="BULK_TICKET_ESCALATED",
                        entity_type="TICKET",
                        entity_id=tid,
                        ticket_id=tid,
                        correlation_id=corr,
                        diff={"reason": reason.strip(), "target_level": target_level, "priority_override": priority_override},
                    )
                    new_ver = await self.repo.escalate_ticket_atomic(
                        ticket_id=tid,
                        expected_row_version=ver,
                        target_level=target_level,
                        priority_override=priority_override,
                        reason=reason.strip(),
                        audit_entry=audit,
                    )
                    outcomes.append({"ticket_id": tid, "status": "SUCCESS", "new_row_version": new_ver, "message": "Escalation applied"})
                    succeeded += 1
            except ConcurrencyConflictError as exc:
                outcomes.append({"ticket_id": tid, "status": "CONFLICT", "message": exc.message})
                conflicts += 1
            except AuthorizationDeniedError as exc:
                outcomes.append({"ticket_id": tid, "status": "FORBIDDEN", "message": exc.message})
                failed += 1
            except EntityNotFoundError as exc:
                outcomes.append({"ticket_id": tid, "status": "NOT_FOUND", "message": exc.message})
                failed += 1
            except SupportError as exc:
                outcomes.append({"ticket_id": tid, "status": "INVALID", "message": exc.message})
                failed += 1

        return {
            "operation": op,
            "total": len(items),
            "succeeded": succeeded,
            "conflicts": conflicts,
            "failed": failed,
            "outcomes": outcomes,
        }

    # ---------------- Saved Views ----------------

    async def list_saved_views(
        self, principal: Optional[SupportPrincipal], *, scope_type: Optional[str] = None
    ) -> List[Dict[str, Any]]:
        verified = require_roles(principal, ADMIN_SEARCH_ROLES)
        return await self.repo.list_saved_views(owner_actor_id=verified.actor_id, scope_type=scope_type)

    async def create_saved_view(
        self,
        principal: Optional[SupportPrincipal],
        *,
        scope_type: str,
        name: str,
        is_personal_default: bool,
        filters: Dict[str, Any],
        grouping: Dict[str, Any],
        columns: List[str],
    ) -> Dict[str, Any]:
        verified = require_roles(principal, ADMIN_SEARCH_ROLES)
        st = scope_type.strip().upper()
        if st not in {"TICKET_QUEUE", "REPORT"}:
            raise ValidationError("scope_type must be TICKET_QUEUE or REPORT")
        if not name or not name.strip():
            raise ValidationError("View name is required")
        audit = build_audit_entry(
            principal=verified,
            action="SAVED_VIEW_CREATED",
            entity_type="ADMIN_SAVED_VIEW",
            entity_id=name.strip(),
            correlation_id=uuid.uuid4().hex,
            diff={"scope_type": st, "is_personal_default": is_personal_default},
        )
        return await self.repo.create_saved_view(
            owner_actor_id=verified.actor_id,
            scope_type=st,
            name=name.strip(),
            is_personal_default=is_personal_default,
            filters=filters,
            grouping=grouping,
            columns=columns,
            audit_entry=audit,
        )

    async def delete_saved_view(self, principal: Optional[SupportPrincipal], view_id: str) -> Dict[str, Any]:
        verified = require_roles(principal, ADMIN_SEARCH_ROLES)
        validate_safe_id(view_id, "view_id")
        audit = build_audit_entry(
            principal=verified,
            action="SAVED_VIEW_DELETED",
            entity_type="ADMIN_SAVED_VIEW",
            entity_id=view_id,
            correlation_id=uuid.uuid4().hex,
            diff={},
        )
        await self.repo.delete_saved_view(view_id=view_id, owner_actor_id=verified.actor_id, audit_entry=audit)
        return {"deleted": True, "view_id": view_id}

    # ---------------- Extended Default Reports ----------------

    async def get_extended_report(
        self,
        principal: Optional[SupportPrincipal],
        *,
        report_slug: str,
        from_utc: str,
        to_utc: str,
        group_by: Optional[str] = None,
        partner_id: Optional[str] = None,
    ) -> Dict[str, Any]:
        allowed = REPORT_ROLE_MAP.get(report_slug)
        if allowed is None:
            raise EntityNotFoundError(f"Unknown extended report: {report_slug}")
        verified = require_roles(principal, allowed)
        if from_utc > to_utc:
            raise ValidationError("from_utc must be <= to_utc")
        scope = self._partner_scope(verified, [partner_id] if partner_id else None)
        return await self.repo.build_extended_report(
            report_slug,
            from_utc=from_utc,
            to_utc=to_utc,
            group_by=group_by,
            partner_scope_ids=scope,
            now_utc=self.clock(),
        )

    # ---------------- Authorized Data Download Centre ----------------

    async def purge_expired_exports(self, principal: Optional[SupportPrincipal] = None) -> int:
        verified = principal if principal is not None else SupportPrincipal(
            actor_id="system-retention",
            actor_type=PrincipalType.INTERNAL_SERVICE,
            role=SupportRole.SUPER_ADMIN,
        )
        now_str = self.clock().strftime("%Y-%m-%dT%H:%M:%SZ")
        return await self.repo.purge_expired_exports(
            now_str=now_str,
            build_expired_audit=lambda eid, ds: build_audit_entry(
                principal=verified,
                action="DATA_EXPORT_EXPIRED",
                entity_type="DATA_EXPORT",
                entity_id=eid,
                correlation_id=uuid.uuid4().hex,
                diff={"dataset": ds, "retention_action": "CONTENT_BYTES_PURGED"},
            ),
        )

    async def create_export(
        self,
        principal: Optional[SupportPrincipal],
        *,
        dataset: str,
        export_format: str,
        filters: Optional[Dict[str, Any]] = None,
        selected_ids: Sequence[str] = (),
        columns: Sequence[str] = (),
        ttl_seconds: int = 3600,
    ) -> Dict[str, Any]:
        ds = dataset.strip().upper()
        allowed = EXPORT_DATASET_ROLES.get(ds)
        if allowed is None:
            raise ValidationError(f"Unsupported export dataset: {dataset}")
        verified = require_roles(principal, allowed)
        if verified.role in PARTNER_ROLES and not verified.partner_ids:
            raise AuthorizationDeniedError("Partner-scoped principal has no active partner assignment")
        fmt = export_format.strip().upper()
        if fmt not in EXPORT_MIME:
            raise ValidationError(f"Unsupported export format: {export_format}")

        scope = self._partner_scope(verified, None)
        allow_sensitive = verified.role in {SupportRole.COMPLIANCE_OFFICER, SupportRole.SUPER_ADMIN}
        definition = EXPORT_DATASET_DEFINITIONS[ds]

        now_dt = self.clock()
        now_str = now_dt.strftime("%Y-%m-%dT%H:%M:%SZ")
        expires_str = (now_dt + timedelta(seconds=max(60, min(86400, ttl_seconds)))).strftime("%Y-%m-%dT%H:%M:%SZ")
        eid = f"exp_{uuid.uuid4().hex[:12]}"

        init_meta = {
            "dataset": ds,
            "dataset_scope_mode": definition["scope_mode"],
            "dataset_description": definition["description"],
            "distinction_note": definition["distinction_note"],
            "pii_redaction_policy": definition["pii_redaction"],
            "max_rows_limit": self.max_export_rows,
            "execution_mode": "BOUNDED_SYNCHRONOUS",
            "completeness": "PROCESSING",
            "source_truncated": False,
        }
        processing_job = {
            "id": eid,
            "requested_by": verified.actor_id,
            "actor_role": verified.role.value,
            "partner_scope": scope or [],
            "dataset": ds,
            "export_format": fmt,
            "filters": dict(filters or {}),
            "selected_ids": list(selected_ids),
            "columns": list(columns),
            "status": "PROCESSING",
            "row_count": 0,
            "content_bytes": None,
            "content_sha256": None,
            "mime_type": EXPORT_MIME[fmt],
            "expires_at": expires_str,
            "metadata": init_meta,
            "created_at": now_str,
            "updated_at": now_str,
        }
        start_audit = build_audit_entry(
            principal=verified,
            action="DATA_EXPORT_STARTED",
            entity_type="DATA_EXPORT",
            entity_id=eid,
            correlation_id=uuid.uuid4().hex,
            diff={"dataset": ds, "format": fmt},
        )
        await self.repo.save_export_job(processing_job, audit_entry=start_audit)

        try:
            avail_cols, rows, extract_meta = await self.repo.extract_export_dataset(
                dataset=ds,
                filters=dict(filters or {}),
                selected_ids=list(selected_ids),
                partner_scope_ids=scope,
                allow_sensitive_audit=allow_sensitive,
                max_rows=self.max_export_rows,
            )
        except ExportBoundExceededError as exc:
            err_msg = (
                f"Export bounded extraction aborted at {exc.matched_at_least} matching rows, "
                f"exceeding the maximum allowed bound of {self.max_export_rows} rows; narrow filters and retry."
            )
            fail_meta = {
                **init_meta,
                "completeness": "REJECTED_OVERSIZED",
                "aborted_early": True,
                "source_truncated": False,
                "actual_exported_rows": 0,
            }
            fail_audit = build_audit_entry(
                principal=verified,
                action="DATA_EXPORT_FAILED",
                entity_type="DATA_EXPORT",
                entity_id=eid,
                correlation_id=uuid.uuid4().hex,
                diff={
                    "dataset": ds,
                    "matched_at_least": exc.matched_at_least,
                    "max_rows_limit": self.max_export_rows,
                    "aborted_early": True,
                },
            )
            await self.repo.fail_export_job(
                eid,
                row_count=exc.matched_at_least,
                error_message=err_msg,
                metadata=fail_meta,
                updated_at=self.clock().strftime("%Y-%m-%dT%H:%M:%SZ"),
                audit_entry=fail_audit,
            )
            raise ValidationError(err_msg) from None

        raw_auth_manifest = extract_meta.pop("_auth_manifest", None) or {}
        final_cols, final_rows = filter_columns(avail_cols, rows, list(columns))
        manifest_body = {
            "schema_version": 1,
            "dataset": ds,
            "row_count": len(final_rows),
            "ticket_ids": list(raw_auth_manifest.get("ticket_ids") or []),
            "case_ids": list(raw_auth_manifest.get("case_ids") or []),
            "message_ids": list(raw_auth_manifest.get("message_ids") or []),
            "attachment_ids": list(raw_auth_manifest.get("attachment_ids") or []),
        }
        manifest_body["manifest_digest"] = self._compute_auth_manifest_digest(manifest_body)

        public_meta = {
            **init_meta,
            **extract_meta,
            "generated_at": now_str,
            "requested_by": verified.actor_id,
            "partner_scope": scope or [],
            "completeness": "COMPLETE",
            "source_truncated": False,
            "actual_exported_rows": len(final_rows),
            "retention_policy": "PURGE_BYTES_ON_CANCEL_OR_EXPIRY_RETAIN_AUDIT",
        }

        if fmt == "CSV":
            blob = render_csv_bytes(final_cols, final_rows)
        elif fmt == "XLSX":
            blob = render_xlsx_bytes(final_cols, final_rows, sheet_title=ds)
        elif fmt == "PDF":
            blob = render_pdf_summary_bytes(title=ds, meta=public_meta, columns=final_cols, rows=final_rows)
        else:
            blob = render_json_bytes(dataset=ds, meta=public_meta, columns=final_cols, rows=final_rows)

        sha = hashlib.sha256(blob).hexdigest()
        db_meta = {**public_meta, "_auth_manifest": manifest_body}
        done_audit = build_audit_entry(
            principal=verified,
            action="DATA_EXPORT_CREATED",
            entity_type="DATA_EXPORT",
            entity_id=eid,
            correlation_id=uuid.uuid4().hex,
            diff={"dataset": ds, "format": fmt, "row_count": len(final_rows), "sha256": sha, "completeness": "COMPLETE"},
        )
        return await self.repo.complete_export_job(
            eid,
            columns=final_cols,
            row_count=len(final_rows),
            content_bytes=blob,
            content_sha256=sha,
            mime_type=EXPORT_MIME[fmt],
            metadata=db_meta,
            updated_at=self.clock().strftime("%Y-%m-%dT%H:%M:%SZ"),
            audit_entry=done_audit,
        )

    @staticmethod
    def _compute_auth_manifest_digest(manifest: Dict[str, Any]) -> str:
        payload = {
            "schema_version": manifest.get("schema_version"),
            "dataset": manifest.get("dataset"),
            "row_count": manifest.get("row_count"),
            "ticket_ids": manifest.get("ticket_ids", []),
            "case_ids": manifest.get("case_ids", []),
            "message_ids": manifest.get("message_ids", []),
            "attachment_ids": manifest.get("attachment_ids", []),
        }
        return hashlib.sha256(json.dumps(payload, sort_keys=True, separators=(",", ":")).encode("utf-8")).hexdigest()

    @classmethod
    def _validate_auth_manifest(cls, auth_manifest: Any, *, dataset: str, row_count: int) -> Dict[str, Any]:
        """Fail closed if authorization manifest is missing, truncated, tampered, or inconsistent with exported rows."""
        if not isinstance(auth_manifest, dict):
            raise AuthorizationDeniedError("Export authorization manifest missing or malformed")
        if auth_manifest.get("schema_version") != 1 or auth_manifest.get("dataset") != dataset:
            raise AuthorizationDeniedError("Export authorization manifest dataset/schema mismatch")
        if auth_manifest.get("row_count") != row_count:
            raise AuthorizationDeniedError("Export authorization manifest row count mismatch")
        for key in ("ticket_ids", "case_ids", "message_ids", "attachment_ids"):
            if not isinstance(auth_manifest.get(key), list):
                raise AuthorizationDeniedError(f"Export authorization manifest missing normalized key: {key}")

        expected_digest = cls._compute_auth_manifest_digest(auth_manifest)
        actual_digest = str(auth_manifest.get("manifest_digest") or "")
        if not actual_digest or not hmac.compare_digest(expected_digest, actual_digest):
            raise AuthorizationDeniedError("Export authorization manifest digest verification failed")

        tids = auth_manifest["ticket_ids"]
        cids = auth_manifest["case_ids"]
        mids = auth_manifest["message_ids"]
        aids = auth_manifest["attachment_ids"]
        if row_count > 0:
            if dataset in {
                "TICKETS",
                "QUEUE_ASSIGNMENTS",
                "SLA_CLOCKS",
                "BRAND_PRODUCT_SKU",
                "PARTNER_CASES",
                "FINANCIAL_RESOLUTIONS",
                "SAFETY_INCIDENTS",
                "CSAT",
            } and not tids:
                raise AuthorizationDeniedError("Incomplete export authorization manifest: missing ticket IDs")
            if dataset in {"TICKETS", "SAFETY_INCIDENTS"} and len(tids) != row_count:
                raise AuthorizationDeniedError("Truncated/incomplete ticket authorization manifest")
            if dataset == "PARTNER_CASES" and (len(cids) != row_count or not tids):
                raise AuthorizationDeniedError("Truncated/incomplete partner case authorization manifest")
            if dataset == "CONVERSATIONS" and (len(mids) != row_count or not tids):
                raise AuthorizationDeniedError("Truncated/incomplete conversation authorization manifest")
            if dataset == "EVIDENCE_METADATA" and (len(aids) != row_count or not tids):
                raise AuthorizationDeniedError("Truncated/incomplete evidence authorization manifest")
        return auth_manifest

    async def list_exports(self, principal: Optional[SupportPrincipal]) -> List[Dict[str, Any]]:
        verified = require_roles(principal, ADMIN_SEARCH_ROLES)
        await self.purge_expired_exports(verified)
        only_owner = None if verified.role in {SupportRole.SUPER_ADMIN, SupportRole.COMPLIANCE_OFFICER} else verified.actor_id
        return await self.repo.list_export_jobs(requested_by=only_owner)

    async def get_export(self, principal: Optional[SupportPrincipal], export_id: str) -> Dict[str, Any]:
        verified = require_roles(principal, ADMIN_SEARCH_ROLES)
        validate_safe_id(export_id, "export_id")
        await self.purge_expired_exports(verified)
        job = await self.repo.get_export_job(export_id)
        if job is None:
            raise EntityNotFoundError("Export job not found")
        if job["requested_by"] != verified.actor_id and verified.role not in {SupportRole.SUPER_ADMIN, SupportRole.COMPLIANCE_OFFICER}:
            raise AuthorizationDeniedError("Not authorized to inspect this export")
        return job

    async def cancel_export(self, principal: Optional[SupportPrincipal], export_id: str) -> Dict[str, Any]:
        verified = require_roles(principal, ADMIN_SEARCH_ROLES)
        job = await self.get_export(verified, export_id)
        if job["status"] in {"CANCELLED", "EXPIRED"}:
            return job
        audit = build_audit_entry(
            principal=verified,
            action="DATA_EXPORT_CANCELLED",
            entity_type="DATA_EXPORT",
            entity_id=export_id,
            correlation_id=uuid.uuid4().hex,
            diff={"retention_action": "CONTENT_BYTES_PURGED"},
        )
        return await self.repo.update_export_status(export_id, status="CANCELLED", audit_entry=audit)

    async def download_export(
        self, principal: Optional[SupportPrincipal], export_id: str
    ) -> Tuple[bytes, str, str]:
        """Revalidate caller permissions, complete auth manifest, live record access & expiry at download time."""
        verified = require_roles(principal, ADMIN_SEARCH_ROLES)
        validate_safe_id(export_id, "export_id")
        await self.purge_expired_exports(verified)
        job = await self.repo.get_export_job(export_id, include_bytes=True, include_auth_manifest=True)
        if job is None:
            raise EntityNotFoundError("Export job not found")
        if job["requested_by"] != verified.actor_id and verified.role not in {SupportRole.SUPER_ADMIN, SupportRole.COMPLIANCE_OFFICER}:
            raise AuthorizationDeniedError("Not authorized to download another actor's export")

        # Revalidate dataset permission against CURRENT role & CURRENT partner scope (SEC: revoked permission!)
        allowed = EXPORT_DATASET_ROLES.get(job["dataset"], frozenset())
        if verified.role not in allowed:
            raise AuthorizationDeniedError("Current role is no longer authorized for this dataset export")

        job_partners = set(job.get("partner_scope") or [])
        if verified.role in PARTNER_ROLES:
            if not verified.partner_ids or not job_partners or not job_partners.issubset(verified.partner_ids):
                raise AuthorizationDeniedError("Partner membership revoked or out of export scope")
        elif verified.partner_ids:
            if not job_partners or not job_partners.issubset(verified.partner_ids):
                raise AuthorizationDeniedError("Current partner scope does not cover export scope")

        if job["status"] == "CANCELLED":
            raise PolicyViolationError("Export job was cancelled and content bytes were purged")
        if job["status"] == "EXPIRED" or job["expires_at"] < self.clock().strftime("%Y-%m-%dT%H:%M:%SZ"):
            raise PolicyViolationError("Export link has expired and content bytes were purged")
        if job["status"] == "FAILED" or job.get("content_bytes") is None:
            raise PolicyViolationError("Export payload unavailable")

        # Validate complete authorization manifest (fail closed on missing, truncated, or tampered manifest)
        auth_manifest = self._validate_auth_manifest(
            job.get("_auth_manifest"),
            dataset=job["dataset"],
            row_count=int(job["row_count"]),
        )

        # Live canonical actor role validation if wired
        if self.auth_provider is not None and verified.role in PARTNER_ROLES:
            for pid in sorted(verified.partner_ids):
                ok_role = await self.auth_provider.validate_actor_role(
                    verified.actor_id,
                    verified.role.value,
                    partner_id=pid,
                    ticket_partner_ids=frozenset(verified.partner_ids),
                )
                if not ok_role:
                    raise AuthorizationDeniedError("Canonical actor authorization revoked")

        # Live record-level ownership, partner profile active-state, and message/evidence visibility revalidation
        allow_sensitive = verified.role in {SupportRole.COMPLIANCE_OFFICER, SupportRole.SUPER_ADMIN}
        partner_scope_check = (
            sorted(verified.partner_ids) if (verified.role in PARTNER_ROLES or verified.partner_ids) else None
        )
        still_ok = await self.repo.revalidate_export_download_access(
            dataset=job["dataset"],
            partner_scope_ids=partner_scope_check,
            allow_sensitive_audit=allow_sensitive,
            exported_ticket_ids=auth_manifest["ticket_ids"],
            exported_case_ids=auth_manifest["case_ids"],
            exported_message_ids=auth_manifest["message_ids"],
            exported_attachment_ids=auth_manifest["attachment_ids"],
        )
        if not still_ok:
            raise AuthorizationDeniedError(
                "Partner profile suspended, record ownership changed, or visibility revoked since export creation"
            )

        audit = build_audit_entry(
            principal=verified,
            action="DATA_EXPORT_DOWNLOADED",
            entity_type="DATA_EXPORT",
            entity_id=export_id,
            correlation_id=uuid.uuid4().hex,
            diff={"dataset": job["dataset"], "format": job["export_format"], "row_count": job["row_count"]},
        )
        with self.repo._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            self.repo._insert_audit(conn, audit)
            conn.commit()
        ext = job["export_format"].lower()
        return bytes(job["content_bytes"]), str(job["mime_type"]), f"{job['dataset'].lower()}_{export_id}.{ext}"
