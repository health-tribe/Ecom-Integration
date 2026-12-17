"""Phase 1A core TicketService enforcing ownership, policy pinning, RBAC, and safety."""
from dataclasses import replace
from datetime import datetime, timedelta, timezone
from decimal import Decimal
import os
from typing import Any, Dict, List, Optional, Tuple
import uuid

from customer_support.domain.enums import (
    ActionType,
    ApprovalState,
    EntityType,
    ExecutionState,
    FinancialState,
    MessageVisibility,
    PartnerRecoveryState,
    Priority,
    SenderType,
    Severity,
    SupportRole,
    TicketStatus,
)
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    CanonicalContractUnavailableError,
    EntityNotFoundError,
    FinancialSafetyError,
    OwnershipMismatchError,
    ReferenceAdapterMisuseError,
    ValidationError,
)
from customer_support.domain.lifecycle import project_customer_status, validate_transition
from customer_support.domain.models import (
    ActionApprovalRecord,
    AuditLogEntry,
    PartnerCaseContract,
    ResolutionIntent,
    SupportPrincipal,
    Ticket,
    TicketCreateRequest,
    TicketEntityLink,
    TicketMessage,
    TicketStatusHistoryEntry,
    canonical_json_hash,
    validate_money_string,
)
from customer_support.integrations.contracts import (
    CatalogAttributionProvider,
    CustomerIdentityProvider,
    FailClosedIdentityProvider,
    FailClosedPolicyVersionProvider,
    OrderContextProvider,
    PolicyVersionProvider,
)
from customer_support.middleware.audit import build_audit_entry, utc_now_iso
from customer_support.middleware.authorization import (
    AUDIT_READER_ROLES,
    INTERNAL_AGENT_ROLES,
    assert_ticket_mutation_allowed,
    filter_visible_messages,
    require_customer,
    require_customer_ticket_access,
    require_financial_approval_permission,
    require_human_principal,
    require_message_post_permission,
    require_roles,
)
from customer_support.persistence.repositories import TicketRepository


PARTICIPANT_SCOPED_TEAM = "PARTICIPANT_SCOPED"


def _is_staging_or_prod_env() -> bool:
    env = (os.environ.get("HT_ENV") or os.environ.get("ENVIRONMENT") or "").strip().lower()
    return env in {"prod", "production", "staging"}


class TicketService:
    """Provider-independent Phase 1A ticket workflow service."""

    def __init__(
        self,
        repository: TicketRepository,
        identity_provider: Optional[CustomerIdentityProvider] = None,
        policy_provider: Optional[PolicyVersionProvider] = None,
        *,
        category_service: Any = None,
        partner_case_service: Any = None,
        participant_service: Any = None,
        sla_engine: Any = None,
        phase3a_repo: Any = None,
        evidence_service: Any = None,
        catalog_attribution_provider: Optional[CatalogAttributionProvider] = None,
        order_provider: Optional[OrderContextProvider] = None,
        require_sla: Optional[bool] = None,
    ) -> None:
        in_prod = _is_staging_or_prod_env()
        if in_prod and require_sla is False:
            raise ReferenceAdapterMisuseError(
                "Mandatory SLA enforcement cannot be disabled in staging/production"
            )
        enforce_sla = in_prod or bool(require_sla)
        if enforce_sla:
            if (
                sla_engine is None
                or getattr(sla_engine, "policies", None) is None
                or getattr(sla_engine, "repo", None) is None
            ):
                raise CanonicalContractUnavailableError(
                    "TicketService requires complete SlaEngine + SlaPolicyService + repo wiring in staging/production or when require_sla=True"
                )
        if in_prod:
            for dep_name, dep in (
                ("repository", repository),
                ("identity_provider", identity_provider),
                ("policy_provider", policy_provider),
                ("sla_engine", sla_engine),
                ("sla_engine.repo", getattr(sla_engine, "repo", None)),
                ("sla_engine.policies", getattr(sla_engine, "policies", None)),
                ("sla_engine.policies.actor_auth", getattr(getattr(sla_engine, "policies", None), "actor_auth", None)),
            ):
                if dep is not None and getattr(dep, "is_test_only", False) is True:
                    raise ReferenceAdapterMisuseError(
                        f"Test-only dependency '{dep_name}' is forbidden in staging/production"
                    )
        self.repository = repository
        self.identity = identity_provider or FailClosedIdentityProvider()
        self.policies = policy_provider or FailClosedPolicyVersionProvider()
        self.category_service = category_service
        self.partner_case_service = partner_case_service
        self.participant_service = participant_service
        self.sla_engine = sla_engine
        self.phase3a_repo = phase3a_repo
        self.evidence_service = evidence_service
        self.catalog_attribution = catalog_attribution_provider
        self.order_provider = order_provider

    async def create_ticket(
        self,
        principal: Optional[SupportPrincipal],
        request: TicketCreateRequest,
        *,
        correlation_id: Optional[str] = None,
    ) -> Tuple[Ticket, bool]:
        verified = require_human_principal(principal)
        corr = correlation_id or uuid.uuid4().hex

        if verified.role == SupportRole.CUSTOMER:
            require_customer(verified)
            if request.customer_id != verified.actor_id:
                raise OwnershipMismatchError("Customer cannot create ticket for another account")
            if not request.intake_verified:
                raise ValidationError("Authenticated customer cannot submit unverified intake")
        elif verified.role == SupportRole.UNVERIFIED_INTAKE:
            if request.intake_verified:
                raise ValidationError("Unverified intake must mark intake_verified=False")
            if request.customer_id != verified.actor_id:
                raise OwnershipMismatchError("Intake identity mismatch")
            if any(link.entity_type != EntityType.GENERAL for link in request.entity_links):
                raise AuthorizationDeniedError(
                    "Unverified intake cannot link orders, payments, diagnostics, or account entities"
                )
        elif verified.role not in INTERNAL_AGENT_ROLES:
            raise AuthorizationDeniedError("Not authorized to create support tickets")

        # Phase 1B category & form validation (CAT-03, CAT-04, CAT-05, CAT-08) when configured.
        effective_request = request
        pinned_meta = dict(request.metadata)
        safety_escalated = bool(
            request.metadata.get("safety_escalated") is True
            or request.metadata.get("is_safety_urgent") is True
        )
        effective_priority = request.priority
        effective_severity = request.severity
        if self.category_service is not None:
            is_cust = verified.role in {
                SupportRole.CUSTOMER,
                SupportRole.UNVERIFIED_INTAKE,
            }
            _cat, _subcat, schema_ver = await self.category_service.validate_ticket_creation(
                request, is_customer_actor=is_cust
            )
            target_cat = _subcat or _cat
            if target_cat.is_safety_critical or _cat.is_safety_critical:
                safety_escalated = True
            pinned_meta["form_schema_version"] = schema_ver
        if safety_escalated:
            effective_priority = Priority.P0
            effective_severity = Severity.CRITICAL
            pinned_meta["safety_escalated"] = True
        if self.category_service is not None or safety_escalated:
            effective_request = TicketCreateRequest(
                customer_id=request.customer_id,
                category_id=request.category_id,
                subcategory_id=request.subcategory_id,
                domain_category=request.domain_category,
                subject=request.subject,
                description=request.description,
                source_channel=request.source_channel,
                priority=effective_priority,
                severity=effective_severity,
                idempotency_key=request.idempotency_key,
                intake_verified=request.intake_verified,
                entity_links=request.entity_links,
                metadata=pinned_meta,
            )

        # Verify ownership of every linked entity against canonical CustomerIdentityProvider (INT-01).
        if effective_request.intake_verified:
            for link in effective_request.entity_links:
                owned = await self.identity.verify_entity_ownership(
                    effective_request.customer_id, link.entity_type, link.entity_id
                )
                if not owned:
                    raise OwnershipMismatchError("Entity ownership verification failed")

        partner_hint: Optional[str] = None
        for link in effective_request.entity_links:
            if link.partner_id is not None:
                partner_hint = link.partner_id
                break

        policy_ref = await self.policies.get_active_policy(effective_request.category_id, partner_hint)
        if policy_ref is None:
            raise CanonicalContractUnavailableError(
                "Active policy version unavailable for category"
            )

        ticket_id = str(uuid.uuid4())
        ticket_number = "HT-" + uuid.uuid4().hex[:8].upper()
        payload_hash = effective_request.payload_hash()
        now = utc_now_iso()

        # Enrich links with authoritative historical Brand / Product / SKU / Batch attribution
        # strictly via trusted catalog/order providers (never inferred from complaint descriptions).
        if self.catalog_attribution is not None or self.order_provider is not None:
            enriched: List[TicketEntityLink] = []
            for lnk in effective_request.entity_links:
                snap = dict(lnk.snapshot or {})
                resolved_partner = lnk.partner_id
                if self.catalog_attribution is not None:
                    try:
                        cat_attr = await self.catalog_attribution.get_entity_attribution(
                            lnk.entity_type,
                            lnk.entity_id,
                            partner_id=resolved_partner,
                            line_id=lnk.line_id,
                        )
                        if cat_attr:
                            for k in (
                                "brand_id",
                                "brand_name",
                                "product_id",
                                "product_name",
                                "sku_id",
                                "batch_number",
                                "fulfilment_provider",
                                "shipment_id",
                            ):
                                if cat_attr.get(k) and not snap.get(k):
                                    snap[k] = cat_attr[k]
                            if not resolved_partner and cat_attr.get("partner_id"):
                                resolved_partner = str(cat_attr["partner_id"])
                    except Exception:
                        pass
                if self.order_provider is not None and lnk.entity_type == EntityType.ORDER:
                    try:
                        order_data = await self.order_provider.get_customer_order(
                            effective_request.customer_id, lnk.entity_id
                        )
                        if order_data:
                            lines = list(order_data.get("lines") or [])
                            chosen = None
                            if lnk.line_id:
                                chosen = next(
                                    (li for li in lines if str(li.get("line_id")) == lnk.line_id),
                                    None,
                                )
                            elif len(lines) == 1:
                                chosen = lines[0]
                            if chosen:
                                for k in (
                                    "brand_id",
                                    "brand_name",
                                    "product_id",
                                    "product_name",
                                    "sku_id",
                                    "batch_number",
                                    "fulfilment_provider",
                                ):
                                    val = chosen.get(k) or (chosen.get("sku") if k == "sku_id" else None)
                                    if val and not snap.get(k):
                                        snap[k] = val
                                if not resolved_partner and chosen.get("partner_id"):
                                    resolved_partner = str(chosen["partner_id"])
                            if not resolved_partner and order_data.get("partner_id"):
                                resolved_partner = str(order_data["partner_id"])
                    except Exception:
                        pass
                enriched.append(
                    TicketEntityLink(
                        entity_type=lnk.entity_type,
                        entity_id=lnk.entity_id,
                        partner_id=resolved_partner,
                        line_id=lnk.line_id,
                        external_ref=lnk.external_ref,
                        snapshot=snap,
                    )
                )
            effective_request = replace(effective_request, entity_links=tuple(enriched))

        audit_entry = build_audit_entry(
            principal=verified,
            action="TICKET_CREATED",
            entity_type="TICKET",
            entity_id=ticket_id,
            correlation_id=corr,
            diff={
                "ticket_number": ticket_number,
                "domain_category": request.domain_category.value,
                "policy_version_id": policy_ref.policy_version_id,
                "entity_count": len(request.entity_links),
                "orderless": not any(
                    link.entity_type == EntityType.ORDER for link in request.entity_links
                ),
            },
            ticket_id=ticket_id,
            partner_id=partner_hint,
        )
        outbox_payload = {
            "id": str(uuid.uuid4()),
            "aggregate_type": "TICKET",
            "aggregate_id": ticket_id,
            "event_type": "TICKET_CREATED",
            "dedupe_key": "TICKET_CREATED:" + ticket_id,
            "correlation_id": corr,
            "created_at": now,
            "payload": {
                "ticket_id": ticket_id,
                "ticket_number": ticket_number,
                "status": TicketStatus.NEW.value,
                "priority": request.priority.value,
                "policy_version_id": policy_ref.policy_version_id,
            },
        }
        raw_staged = effective_request.metadata.get("staged_attachment_ids")
        staged_ids: Tuple[str, ...] = (
            tuple(str(x) for x in raw_staged)
            if isinstance(raw_staged, (list, tuple)) and raw_staged
            else ()
        )
        if staged_ids and self.evidence_service is not None and verified.role == SupportRole.CUSTOMER:
            await self.evidence_service.prevalidate_staged_ids(verified, staged_ids=staged_ids)

        staged_now_utc = (
            self.evidence_service.clock().strftime("%Y-%m-%dT%H:%M:%SZ")
            if self.evidence_service is not None and getattr(self.evidence_service, "clock", None) is not None
            else None
        )
        ticket, created = await self.repository.create_ticket(
            effective_request,
            policy_ref,
            ticket_id=ticket_id,
            ticket_number=ticket_number,
            payload_hash=payload_hash,
            correlation_id=corr,
            actor_id=verified.actor_id,
            actor_type=verified.actor_type.value,
            actor_role=verified.role.value,
            audit_entry=audit_entry,
            outbox_payload=outbox_payload,
            staged_now_utc=staged_now_utc,
        )
        if staged_ids and self.evidence_service is not None and verified.role == SupportRole.CUSTOMER:
            try:
                await self.evidence_service.promote_staged_to_ticket(
                    verified, ticket_id=ticket.id, staged_ids=staged_ids, correlation_id=corr
                )
            except Exception as exc:
                # Ticket & durable intended_ticket_id reservation already committed atomically (DEF-3B-02):
                # schedule retry/recovery on staged items so customer does NOT need to recreate ticket!
                repo = getattr(self.evidence_service, "repo", None)
                if repo is not None:
                    from datetime import datetime, timedelta, timezone
                    clk = getattr(self.evidence_service, "clock", None)
                    now_dt = clk() if callable(clk) else datetime.now(timezone.utc)
                    next_try = (now_dt + timedelta(seconds=15)).strftime("%Y-%m-%dT%H:%M:%SZ")
                    for sid in staged_ids:
                        try:
                            cur_st = await repo.get_staged_attachment(sid)
                            if cur_st is not None and cur_st.promoted_ticket_id is None and cur_st.intended_ticket_id == ticket.id:
                                await repo.record_staged_promotion_failure(
                                    sid,
                                    now_utc=now_dt.strftime("%Y-%m-%dT%H:%M:%SZ"),
                                    next_attempt_at=next_try,
                                    error_message=f"{type(exc).__name__}: {exc}",
                                    audit_entry=build_audit_entry(
                                        principal=verified,
                                        action="STAGED_ATTACHMENT_DEFERRED_PROMOTION",
                                        entity_type="STAGED_ATTACHMENT",
                                        entity_id=sid,
                                        ticket_id=ticket.id,
                                        correlation_id=corr,
                                        diff={"error": f"{type(exc).__name__}: {exc}"[:200]},
                                    ),
                                )
                        except Exception:
                            pass
        if self.sla_engine is not None:
            try:
                if created:
                    await self.sla_engine.start_ticket_slas(
                        ticket, actor=verified, correlation_id=corr
                    )
                else:
                    await self.sla_engine.ensure_ticket_slas(
                        ticket, actor=verified, correlation_id=corr
                    )
            except Exception as exc:
                try:
                    await self.sla_engine.record_sla_init_failure(
                        ticket,
                        reason=f"SLA initialization failed after ticket commit: {type(exc).__name__}",
                        actor=verified,
                        correlation_id=corr,
                    )
                except Exception:
                    pass
                if ticket.priority != Priority.P0:
                    raise
        elif ticket.priority == Priority.P0 and created:
            alert_entry = build_audit_entry(
                principal=verified,
                action="SAFETY_SLA_ENGINE_UNWIRED",
                entity_type="TICKET",
                entity_id=ticket.id,
                correlation_id=corr,
                diff={
                    "priority": ticket.priority.value,
                    "reason": "P0 safety ticket accepted without wired SLA engine; operator review required",
                },
                ticket_id=ticket.id,
            )
            await self.repository.record_audit_entry(alert_entry)
        return ticket, created

    async def get_customer_ticket(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
        *,
        expected_session_epoch: Optional[str] = None,
    ) -> Dict[str, Any]:
        ticket = await self.repository.get_ticket(ticket_id)
        owned = require_customer_ticket_access(
            principal, ticket, expected_session_epoch=expected_session_epoch
        )
        return {
            "id": owned.id,
            "ticket_number": owned.ticket_number,
            "domain_category": owned.domain_category.value,
            "subject": owned.subject,
            "status_label": project_customer_status(owned.status),
            "status": owned.status.value,
            "priority": owned.priority.value,
            "policy_version_id": owned.policy_version_id,
            "row_version": owned.row_version,
            "created_at": owned.created_at,
            "updated_at": owned.updated_at,
            "entity_links": [
                {
                    "entity_type": link.entity_type.value,
                    "entity_id": link.entity_id,
                    "line_id": link.line_id,
                }
                for link in owned.entity_links
            ],
        }

    async def list_customer_tickets(
        self,
        principal: Optional[SupportPrincipal],
        *,
        limit: int = 50,
        offset: int = 0,
        expected_session_epoch: Optional[str] = None,
    ) -> List[Dict[str, Any]]:
        customer = require_customer(principal, expected_session_epoch=expected_session_epoch)
        rows = await self.repository.list_customer_tickets(
            customer.actor_id, limit=limit, offset=offset
        )
        return [
            {
                "id": t.id,
                "ticket_number": t.ticket_number,
                "domain_category": t.domain_category.value,
                "subject": t.subject,
                "status_label": project_customer_status(t.status),
                "status": t.status.value,
                "updated_at": t.updated_at,
            }
            for t in rows
        ]

    async def get_customer_suppression_summary(
        self,
        principal: Optional[SupportPrincipal],
        *,
        entity_id: Optional[str] = None,
        freshness_ttl_seconds: int = 900,
        resolution_repository: Any = None,
        expected_session_epoch: Optional[str] = None,
    ) -> Dict[str, Any]:
        """Minimal privacy-safe suppression summary for Engagement (zero raw text, clinical, or amount data)."""
        customer = require_customer(principal, expected_session_epoch=expected_session_epoch)
        tickets = await self.repository.list_customer_tickets(
            customer.actor_id, limit=200, offset=0
        )
        terminal = {
            TicketStatus.CLOSED.value,
            TicketStatus.RESOLVED.value,
        }
        pending_fin = {
            ExecutionState.PROPOSED.value,
            ExecutionState.DISPATCHING.value,
            ExecutionState.SUBMITTED.value,
            ExecutionState.UNCERTAIN.value,
            FinancialState.PENDING.value,
            FinancialState.RECONCILE_REQUIRED.value,
        }
        has_safety = False
        has_payment_dispute = False
        has_pending_refund = False
        items: List[Dict[str, Any]] = []
        target_entity = entity_id.strip() if entity_id else None

        for t in tickets:
            linked_ids = [lnk.entity_id for lnk in t.entity_links if lnk.entity_id]
            if target_entity and target_entity not in linked_ids:
                continue
            status_val = t.status.value
            fin_status: Optional[str] = None
            is_open = status_val not in terminal
            if resolution_repository is not None and hasattr(resolution_repository, "list_ticket_actions"):
                action_pairs = await resolution_repository.list_ticket_actions(t.id)
                for act, _approvals in action_pairs:
                    ex_val = getattr(getattr(act, "execution_state", None), "value", str(getattr(act, "execution_state", "")))
                    ap_val = getattr(getattr(act, "approval_state", None), "value", str(getattr(act, "approval_state", "")))
                    act_type = getattr(getattr(act, "action_type", None), "value", str(getattr(act, "action_type", "")))
                    if ex_val in pending_fin or ap_val in {ApprovalState.PENDING.value, ApprovalState.APPROVED.value}:
                        fin_status = ex_val or ap_val
                        if "REFUND" in act_type:
                            has_pending_refund = True
                        else:
                            has_payment_dispute = True
            if not is_open and fin_status is None:
                continue
            dom_val = t.domain_category.value
            prio_val = t.priority.value
            if dom_val == "FOOD_SAFETY" or prio_val == Priority.P0.value:
                has_safety = True
            if dom_val in {"PAYMENTS", "PAYMENT", "REFUND"}:
                has_payment_dispute = True
            items.append(
                {
                    "id": t.id,
                    "status": status_val,
                    "domain": dom_val,
                    "priority": prio_val,
                    "financial_status": fin_status,
                    "entity_ids": linked_ids,
                    "updated_at": t.updated_at,
                }
            )

        now_dt = datetime.now(timezone.utc)
        expires_dt = now_dt + timedelta(seconds=max(60, min(freshness_ttl_seconds, 3600)))
        unresolved = len(items) > 0
        return {
            "customer_id": customer.actor_id,
            "suppression_status": "UNRESOLVED_COMPLAINT" if unresolved else "CLEAR",
            "has_unresolved_complaint": unresolved,
            "has_safety_escalation": has_safety,
            "has_pending_payment_dispute": has_payment_dispute,
            "has_pending_refund": has_pending_refund,
            "active_ticket_count": len(items),
            "items": items,
            "generated_at": now_dt.isoformat(),
            "expires_at": expires_dt.isoformat(),
            "freshness_ttl_seconds": max(60, min(freshness_ttl_seconds, 3600)),
        }

    async def get_customer_erasure_hold_status(
        self,
        principal: Optional[SupportPrincipal],
        customer_id: str,
        *,
        evidence_repository: Any = None,
        resolution_repository: Any = None,
    ) -> Dict[str, Any]:
        """DPDP GAP-08 erasure hold check separating active legal/safety/dispute records from deletion."""
        if principal is None or principal.role not in {
            SupportRole.COMPLIANCE_OFFICER,
            SupportRole.OPERATIONS_ADMIN,
            SupportRole.FINANCE_ADMIN,
            SupportRole.SUPER_ADMIN,
        }:
            raise AuthorizationDeniedError(
                "Compliance, Finance, Operations, or SuperAdmin role is required for erasure hold inspection"
            )
        tickets = await self.repository.list_customer_tickets(customer_id, limit=500, offset=0)
        terminal = {
            TicketStatus.CLOSED.value,
            TicketStatus.RESOLVED.value,
        }
        hold_reasons: List[str] = []
        held_ticket_ids: List[str] = []
        held_attachment_ids: List[str] = []
        for t in tickets:
            is_safety = t.domain_category.value == "FOOD_SAFETY" or t.priority == Priority.P0
            is_open = t.status.value not in terminal
            if is_open:
                held_ticket_ids.append(t.id)
                hold_reasons.append("OPEN_SAFETY_ESCALATION" if is_safety else "OPEN_SUPPORT_DISPUTE")
            elif is_safety:
                held_ticket_ids.append(t.id)
                hold_reasons.append("SAFETY_COMPLIANCE_RETENTION")
            if evidence_repository is not None and hasattr(evidence_repository, "list_ticket_attachments"):
                atts = await evidence_repository.list_ticket_attachments(t.id)
                for att in atts:
                    if getattr(att, "legal_hold", False):
                        held_attachment_ids.append(att.id)
                        hold_reasons.append("EVIDENCE_LEGAL_HOLD")
            if resolution_repository is not None and hasattr(resolution_repository, "list_ticket_actions"):
                action_pairs = await resolution_repository.list_ticket_actions(t.id)
                for act, _approvals in action_pairs:
                    ex_val = getattr(getattr(act, "execution_state", None), "value", "")
                    if ex_val in {
                        ExecutionState.DISPATCHING.value,
                        ExecutionState.SUBMITTED.value,
                        ExecutionState.UNCERTAIN.value,
                    }:
                        held_ticket_ids.append(t.id)
                        hold_reasons.append("PENDING_FINANCIAL_RECONCILIATION")

        unique_reasons = sorted(set(hold_reasons))
        hold_active = bool(unique_reasons)
        return {
            "customer_id": customer_id,
            "erasure_decision": "RETAIN_IF_HOLD" if hold_active else "ELIGIBLE",
            "legal_hold_active": hold_active,
            "hold_reasons": unique_reasons,
            "held_ticket_ids": sorted(set(held_ticket_ids)),
            "held_attachment_ids": sorted(set(held_attachment_ids)),
            "checked_at": utc_now_iso(),
        }

    async def get_admin_ticket(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
    ) -> Ticket:
        verified = require_roles(principal, INTERNAL_AGENT_ROLES)
        ticket = await self.repository.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError("Ticket not found")
        self._assert_agent_partner_scope(verified, ticket)
        await self._assert_scoped_specialist_participant(verified, ticket)
        return self._project_ticket_for_partner_scope(verified, ticket)

    async def list_admin_tickets(
        self,
        principal: Optional[SupportPrincipal],
        *,
        status: Optional[TicketStatus] = None,
        partner_id: Optional[str] = None,
        limit: int = 50,
        offset: int = 0,
    ) -> List[Ticket]:
        verified = require_roles(principal, INTERNAL_AGENT_ROLES)
        if verified.partner_ids:
            if partner_id is not None:
                if partner_id not in verified.partner_ids:
                    raise AuthorizationDeniedError("Partner scope denied")
            elif len(verified.partner_ids) == 1:
                partner_id = next(iter(verified.partner_ids))
            else:
                rows = await self.repository.list_admin_tickets(
                    status=status, partner_id=None, limit=limit, offset=offset
                )
                rows = [
                    t
                    for t in rows
                    if {link.partner_id for link in t.entity_links if link.partner_id}.intersection(
                        verified.partner_ids
                    )
                ]
                filtered = await self._filter_scoped_specialist_rows(verified, rows)
                return [self._project_ticket_for_partner_scope(verified, t) for t in filtered]
        rows = await self.repository.list_admin_tickets(
            status=status, partner_id=partner_id, limit=limit, offset=offset
        )
        filtered = await self._filter_scoped_specialist_rows(verified, rows)
        return [self._project_ticket_for_partner_scope(verified, t) for t in filtered]

    @staticmethod
    def _project_ticket_for_partner_scope(
        verified: SupportPrincipal, ticket: Ticket
    ) -> Ticket:
        if not verified.partner_ids:
            return ticket
        scoped_links = tuple(
            link for link in ticket.entity_links if link.partner_id in verified.partner_ids
        )
        return replace(ticket, entity_links=scoped_links)

    def _assert_agent_partner_scope(
        self, verified: SupportPrincipal, ticket: Ticket
    ) -> None:
        if verified.partner_ids:
            linked_partners = {link.partner_id for link in ticket.entity_links if link.partner_id}
            if not linked_partners.intersection(verified.partner_ids):
                raise AuthorizationDeniedError("Partner scope denied")

    async def _active_internal_participant(
        self, ticket_id: str, actor_id: str
    ) -> Any:
        if self.participant_service is None:
            return None
        part = await self.participant_service.get_active_participant_for_actor(
            ticket_id, actor_id
        )
        if part is not None and part.participant_role.value in {
            "INTERNAL_SPECIALIST",
            "ASSIGNED_AGENT",
            "SUPERVISOR",
            "COMPLIANCE_OFFICER",
            "WATCHER",
        }:
            return part
        return None

    async def _assert_scoped_specialist_participant(
        self, verified: SupportPrincipal, ticket: Ticket
    ) -> Any:
        active_part = await self._active_internal_participant(ticket.id, verified.actor_id)
        if PARTICIPANT_SCOPED_TEAM in verified.team_scopes:
            if ticket.assigned_agent_id != verified.actor_id and active_part is None:
                raise AuthorizationDeniedError(
                    "Ticket-scoped specialist requires active ticket participant or assignment"
                )
        return active_part

    async def _filter_scoped_specialist_rows(
        self, verified: SupportPrincipal, rows: List[Ticket]
    ) -> List[Ticket]:
        if PARTICIPANT_SCOPED_TEAM not in verified.team_scopes:
            return rows
        visible: List[Ticket] = []
        for t in rows:
            if t.assigned_agent_id == verified.actor_id:
                visible.append(t)
            elif await self._active_internal_participant(t.id, verified.actor_id) is not None:
                visible.append(t)
        return visible

    async def transition_ticket(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
        to_status: TicketStatus,
        *,
        expected_row_version: int,
        reason: Optional[str] = None,
        resolution_code: Optional[str] = None,
        has_pending_mandatory_partner_cases: bool = False,
        has_unconfirmed_financial_actions: bool = False,
        has_unresolved_safety_hold: bool = False,
        allow_customer_dispute: bool = False,
        correlation_id: Optional[str] = None,
    ) -> Ticket:
        ticket = await self.repository.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError("Ticket not found")

        verified = assert_ticket_mutation_allowed(
            principal, ticket, allow_customer_dispute=allow_customer_dispute
        )
        if verified.role in INTERNAL_AGENT_ROLES:
            self._assert_agent_partner_scope(verified, ticket)
            await self._assert_scoped_specialist_participant(verified, ticket)
        if verified.role == SupportRole.CUSTOMER and to_status not in {
            TicketStatus.IN_PROGRESS,
            TicketStatus.CLOSED,
        }:
            raise AuthorizationDeniedError("Customer can only confirm closure or dispute reopen")

        policy_ref = await self.policies.get_policy_version(ticket.policy_version_id)
        reopen_allowed = True if policy_ref is None else bool(
            policy_ref.rules.get("reopen_allowed", True)
        )

        # PAR-04: Query PartnerSupportService for unresolved blocking partner subcases if wired.
        blocking_cases = has_pending_mandatory_partner_cases
        if (
            to_status == TicketStatus.RESOLVED
            and not blocking_cases
            and self.partner_case_service is not None
        ):
            blocking_cases = await self.partner_case_service.has_blocking_unresolved_cases(
                ticket_id
            )

        unconfirmed_fin = has_unconfirmed_financial_actions
        if (
            to_status == TicketStatus.RESOLVED
            and not unconfirmed_fin
            and self.phase3a_repo is not None
        ):
            unconfirmed_fin = await self.phase3a_repo.has_unconfirmed_financial_actions(
                ticket_id
            )

        safety_hold = has_unresolved_safety_hold
        if (
            to_status == TicketStatus.RESOLVED
            and not safety_hold
            and bool(ticket.metadata.get("safety_hold", False))
            and verified.role not in {SupportRole.COMPLIANCE_OFFICER, SupportRole.SUPER_ADMIN}
        ):
            safety_hold = True

        validate_transition(
            ticket.status,
            to_status,
            expected_row_version=expected_row_version,
            actual_row_version=ticket.row_version,
            has_pending_mandatory_partner_cases=blocking_cases,
            has_unconfirmed_financial_actions=unconfirmed_fin,
            has_unresolved_safety_hold=safety_hold,
            reopen_permitted_by_policy=reopen_allowed,
        )

        corr = correlation_id or uuid.uuid4().hex
        now = utc_now_iso()
        audit_entry = build_audit_entry(
            principal=verified,
            action="TICKET_STATUS_CHANGED",
            entity_type="TICKET",
            entity_id=ticket.id,
            correlation_id=corr,
            diff={
                "from_status": ticket.status.value,
                "to_status": to_status.value,
                "reason": reason,
            },
            ticket_id=ticket.id,
        )
        outbox_payload = {
            "id": str(uuid.uuid4()),
            "aggregate_type": "TICKET",
            "aggregate_id": ticket.id,
            "event_type": "TICKET_STATUS_CHANGED",
            "dedupe_key": f"TICKET_STATUS:{ticket.id}:{expected_row_version}->{to_status.value}",
            "correlation_id": corr,
            "created_at": now,
            "payload": {
                "ticket_id": ticket.id,
                "from_status": ticket.status.value,
                "to_status": to_status.value,
                "actor_id": verified.actor_id,
                "actor_role": verified.role.value,
                "reason": reason,
                "occurred_at": now,
            },
        }
        updated = await self.repository.transition_ticket(
            ticket.id,
            to_status,
            expected_row_version=expected_row_version,
            actor_id=verified.actor_id,
            actor_role=verified.role.value,
            reason=reason,
            correlation_id=corr,
            audit_entry=audit_entry,
            outbox_payload=outbox_payload,
            resolution_code=resolution_code,
        )
        if self.sla_engine is not None:
            await self.sla_engine.on_ticket_transition(
                updated,
                from_status=ticket.status,
                to_status=to_status,
                actor=verified,
                reason=reason,
                correlation_id=corr,
            )
        return updated

    async def post_message(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
        body: str,
        *,
        visibility: MessageVisibility,
        client_message_id: Optional[str] = None,
        partner_case: Optional[PartnerCaseContract] = None,
        channel: str = "APP",
        qualifies_for_sla_response: bool = False,
        correlation_id: Optional[str] = None,
    ) -> Tuple[TicketMessage, bool]:
        ticket = await self.repository.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError("Ticket not found")

        verified = require_message_post_permission(
            principal, ticket, visibility, partner_case=partner_case
        )
        if verified.role in INTERNAL_AGENT_ROLES:
            self._assert_agent_partner_scope(verified, ticket)
            active_part = await self._assert_scoped_specialist_participant(verified, ticket)
            if active_part is not None and not active_part.can_reply:
                raise AuthorizationDeniedError("Participant does not have reply permission")
            if active_part is not None and visibility == MessageVisibility.INTERNAL_ONLY and not active_part.can_view_internal_notes:
                raise AuthorizationDeniedError("Participant cannot post internal notes without internal visibility")
        sender_type = (
            SenderType.CUSTOMER
            if verified.role == SupportRole.CUSTOMER
            else SenderType.PARTNER
            if partner_case is not None and verified.role.value.startswith("PARTNER_")
            else SenderType.AGENT
        )
        msg_id = str(uuid.uuid4())
        corr = correlation_id or uuid.uuid4().hex
        now = utc_now_iso()
        message = TicketMessage(
            id=msg_id,
            ticket_id=ticket.id,
            sender_id=verified.actor_id,
            sender_type=sender_type,
            visibility=visibility,
            body=body,
            created_at=now,
            partner_case_id=partner_case.id if partner_case is not None else None,
            channel=channel,
            client_message_id=client_message_id,
        )
        audit_entry = build_audit_entry(
            principal=verified,
            action="MESSAGE_POSTED",
            entity_type="TICKET_MESSAGE",
            entity_id=msg_id,
            correlation_id=corr,
            diff={"visibility": visibility.value, "sender_type": sender_type.value},
            ticket_id=ticket.id,
            partner_id=partner_case.partner_id if partner_case is not None else None,
        )
        outbox_payload = {
            "id": str(uuid.uuid4()),
            "aggregate_type": "TICKET_MESSAGE",
            "aggregate_id": msg_id,
            "event_type": "MESSAGE_POSTED",
            "dedupe_key": "MSG:" + (client_message_id or msg_id),
            "correlation_id": corr,
            "created_at": now,
            "payload": {
                "ticket_id": ticket.id,
                "message_id": msg_id,
                "visibility": visibility.value,
                "sender_id": verified.actor_id,
                "sender_type": sender_type.value,
                "sender_role": verified.role.value,
                "partner_case_id": partner_case.id if partner_case is not None else None,
                "qualifies_for_sla_response": qualifies_for_sla_response,
                "occurred_at": now,
            },
        }
        saved_msg, msg_created = await self.repository.add_message(
            message, audit_entry=audit_entry, outbox_payload=outbox_payload
        )
        if msg_created and self.sla_engine is not None:
            await self.sla_engine.on_public_message(
                ticket,
                sender_type=sender_type,
                visibility=visibility,
                actor=verified,
                partner_case_id=partner_case.id if partner_case is not None else None,
                qualifies_for_sla_response=qualifies_for_sla_response,
                correlation_id=corr,
            )
        return saved_msg, msg_created

    async def list_messages(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
        *,
        partner_case: Optional[PartnerCaseContract] = None,
    ) -> List[TicketMessage]:
        ticket = await self.repository.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError("Ticket not found")
        messages = await self.repository.list_messages(ticket_id)
        participant_can_view_internal = True
        if principal is not None and principal.role in INTERNAL_AGENT_ROLES:
            self._assert_agent_partner_scope(principal, ticket)
            active_part = await self._assert_scoped_specialist_participant(principal, ticket)
            if active_part is not None:
                participant_can_view_internal = bool(active_part.can_view_internal_notes)
        visible = filter_visible_messages(
            principal,
            ticket,
            messages,
            partner_case=partner_case,
            participant_can_view_internal=participant_can_view_internal,
        )
        if (
            principal is not None
            and principal.role in INTERNAL_AGENT_ROLES
            and principal.partner_ids
            and self.partner_case_service is not None
        ):
            cases = await self.partner_case_service.repo.list_partner_cases_for_ticket(ticket.id)
            allowed_case_ids = {c.id for c in cases if c.partner_id in principal.partner_ids}
            visible = [
                m
                for m in visible
                if m.partner_case_id is None or m.partner_case_id in allowed_case_ids
            ]
        return visible

    async def propose_resolution_intent(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
        *,
        action_type: ActionType,
        command_key: str,
        payload: Dict[str, Any],
        amount: Optional[str] = None,
        currency: Optional[str] = None,
        partner_case_id: Optional[str] = None,
    ) -> ResolutionIntent:
        """Create a Phase 1A resolution intent contract without executing financial state."""
        verified = require_roles(principal, INTERNAL_AGENT_ROLES)
        ticket = await self.repository.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError("Ticket not found")
        self._assert_agent_partner_scope(verified, ticket)
        await self._assert_scoped_specialist_participant(verified, ticket)

        policy_ref = await self.policies.get_policy_version(ticket.policy_version_id)
        if policy_ref is None:
            raise CanonicalContractUnavailableError("Pinned policy version unavailable")

        if action_type in {
            ActionType.CUSTOMER_REFUND,
            ActionType.PROVIDER_REFUND_MIRROR,
            ActionType.WALLET_CREDIT,
            ActionType.SETTLEMENT_ADJUSTMENT,
        }:
            if amount is None or currency is None:
                raise ValidationError(
                    f"Financial action {action_type.value} requires positive amount and currency"
                )
            norm_amount, norm_currency = validate_money_string(amount, currency)
            if Decimal(norm_amount) <= Decimal("0.00"):
                raise ValidationError("Monetary resolution amount must be > 0.00")
        elif amount is not None and currency is not None:
            norm_amount, norm_currency = validate_money_string(amount, currency)
        else:
            norm_amount, norm_currency = None, None

        bound_payload = {
            "ticket_id": ticket.id,
            "policy_version_id": ticket.policy_version_id,
            "action_type": action_type.value,
            "amount": norm_amount,
            "currency": norm_currency,
            "partner_case_id": partner_case_id,
            "details": payload,
        }
        p_hash = canonical_json_hash(bound_payload)
        requires_approval = bool(policy_ref.rules.get("requires_approval", True))
        return ResolutionIntent(
            id=str(uuid.uuid4()),
            ticket_id=ticket.id,
            policy_version_id=ticket.policy_version_id,
            action_type=action_type,
            command_key=command_key,
            proposed_by=verified.actor_id,
            payload=bound_payload,
            payload_hash=p_hash,
            approval_state=(
                ApprovalState.PENDING if requires_approval else ApprovalState.NOT_REQUIRED
            ),
            execution_state=ExecutionState.PROPOSED,
            financial_state=FinancialState.NONE,
            partner_recovery_state=PartnerRecoveryState.NOT_APPLICABLE,
            amount=norm_amount,
            currency=norm_currency,
            partner_case_id=partner_case_id,
        )

    def record_approval_decision(
        self,
        principal: Optional[SupportPrincipal],
        intent: ResolutionIntent,
        *,
        decision: Any,
        payload_hash: str,
        remarks: Optional[str] = None,
    ) -> ActionApprovalRecord:
        verified = require_financial_approval_permission(
            principal, intent, payload_hash=payload_hash
        )
        if intent.execution_state in {ExecutionState.UNCERTAIN, ExecutionState.SUBMITTED}:
            raise FinancialSafetyError(
                "Cannot approve or retry action while execution is UNCERTAIN or SUBMITTED"
            )
        return ActionApprovalRecord(
            id=str(uuid.uuid4()),
            action_id=intent.id,
            reviewer_id=verified.actor_id,
            reviewer_role=verified.role,
            decision=decision,
            payload_hash=payload_hash,
            decided_at=utc_now_iso(),
            remarks=remarks,
        )

    async def list_audit_log(
        self,
        principal: Optional[SupportPrincipal],
        *,
        ticket_id: Optional[str] = None,
        partner_id: Optional[str] = None,
        limit: int = 100,
    ) -> List[AuditLogEntry]:
        verified = require_roles(principal, AUDIT_READER_ROLES)
        if verified.partner_ids:
            if partner_id is not None:
                if partner_id not in verified.partner_ids:
                    raise AuthorizationDeniedError("Partner scope denied")
            elif len(verified.partner_ids) == 1:
                partner_id = next(iter(verified.partner_ids))
            else:
                raise AuthorizationDeniedError("Explicit partner_id filter required for scoped actor")
        return await self.repository.list_audit_entries(
            ticket_id=ticket_id, partner_id=partner_id, limit=limit
        )

    async def list_status_history(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
    ) -> List[TicketStatusHistoryEntry]:
        verified = require_human_principal(principal)
        ticket = await self.repository.get_ticket(ticket_id)
        if verified.role == SupportRole.CUSTOMER:
            require_customer_ticket_access(verified, ticket)
        elif verified.role not in INTERNAL_AGENT_ROLES:
            raise AuthorizationDeniedError("Not authorized to view status history")
        elif ticket is None:
            raise EntityNotFoundError("Ticket not found")
        else:
            self._assert_agent_partner_scope(verified, ticket)
            await self._assert_scoped_specialist_participant(verified, ticket)
        return await self.repository.list_status_history(ticket_id)
