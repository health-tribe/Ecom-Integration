"""Partner support profile and subcase management services."""
from decimal import Decimal
import os
from typing import Any, Dict, FrozenSet, List, Optional, Tuple
import uuid

from customer_support.domain.enums import (
    MessageVisibility,
    PartnerCaseStatus,
    PortalMode,
    SenderType,
    SupportRole,
)
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    CanonicalContractUnavailableError,
    EntityNotFoundError,
    InvalidTransitionError,
    PolicyViolationError,
    ReferenceAdapterMisuseError,
    ValidationError,
)
from customer_support.domain.models import (
    PartnerCaseContract,
    SupportPrincipal,
    validate_money_string,
)
from customer_support.domain.phase1b_models import (
    PartnerCase,
    PartnerCaseHistoryEntry,
    PartnerProfile,
)
from customer_support.integrations.contracts import (
    FailClosedPartnerRegistryProvider,
    PartnerRegistryProvider,
)
from customer_support.middleware.audit import build_audit_entry, utc_now_iso
from customer_support.middleware.authorization import (
    INTERNAL_AGENT_ROLES,
    PARTNER_ROLES,
    SUPERVISOR_AND_ADMIN_ROLES,
    require_partner,
    require_partner_case_access,
    require_roles,
)
from customer_support.persistence.phase1b_repositories import Phase1BRepository
from customer_support.persistence.repositories import TicketRepository


_PARTNER_CASE_TRANSITIONS: Dict[PartnerCaseStatus, FrozenSet[PartnerCaseStatus]] = {
    PartnerCaseStatus.OPEN: frozenset({
        PartnerCaseStatus.ACKNOWLEDGED,
        PartnerCaseStatus.IN_PROGRESS,
        PartnerCaseStatus.PROPOSED_RESOLUTION,
        PartnerCaseStatus.DISPUTED,
        PartnerCaseStatus.CLOSED,
    }),
    PartnerCaseStatus.ACKNOWLEDGED: frozenset({
        PartnerCaseStatus.IN_PROGRESS,
        PartnerCaseStatus.PROPOSED_RESOLUTION,
        PartnerCaseStatus.DISPUTED,
        PartnerCaseStatus.ACTION_PENDING,
        PartnerCaseStatus.RESOLVED,
    }),
    PartnerCaseStatus.IN_PROGRESS: frozenset({
        PartnerCaseStatus.PROPOSED_RESOLUTION,
        PartnerCaseStatus.DISPUTED,
        PartnerCaseStatus.ACTION_PENDING,
        PartnerCaseStatus.RESOLVED,
    }),
    PartnerCaseStatus.PROPOSED_RESOLUTION: frozenset({
        PartnerCaseStatus.IN_PROGRESS,
        PartnerCaseStatus.DISPUTED,
        PartnerCaseStatus.ACTION_PENDING,
        PartnerCaseStatus.RESOLVED,
    }),
    PartnerCaseStatus.DISPUTED: frozenset({
        PartnerCaseStatus.IN_PROGRESS,
        PartnerCaseStatus.PROPOSED_RESOLUTION,
        PartnerCaseStatus.ACTION_PENDING,
        PartnerCaseStatus.RESOLVED,
    }),
    PartnerCaseStatus.ACTION_PENDING: frozenset({
        PartnerCaseStatus.RESOLVED,
        PartnerCaseStatus.DISPUTED,
        PartnerCaseStatus.IN_PROGRESS,
    }),
    PartnerCaseStatus.RESOLVED: frozenset({
        PartnerCaseStatus.CLOSED,
        PartnerCaseStatus.DISPUTED,
    }),
    PartnerCaseStatus.CLOSED: frozenset(),
}

_PARTNER_ALLOWED_TARGET_STATUSES: FrozenSet[PartnerCaseStatus] = frozenset({
    PartnerCaseStatus.ACKNOWLEDGED,
    PartnerCaseStatus.IN_PROGRESS,
    PartnerCaseStatus.PROPOSED_RESOLUTION,
})


def to_partner_case_contract(case: PartnerCase) -> PartnerCaseContract:
    return PartnerCaseContract(
        id=case.id,
        ticket_id=case.ticket_id,
        partner_id=case.partner_id,
        status=case.status,
        scope_key=case.scope_key,
        scope={"scope_key": case.scope_key, "summary": case.summary, "entity_refs": list(case.entity_refs)},
        row_version=case.row_version,
        order_id=case.order_id,
        connection_id=case.connection_id,
        provider=case.provider,
        linked_incident_id=case.linked_incident_id,
    )


class PartnerSupportService:
    """Enforces PAR-01..PAR-10 across PartnerProfiles and PartnerCases."""

    def __init__(
        self,
        ticket_repository: TicketRepository,
        phase1b_repository: Phase1BRepository,
        partner_registry: Optional[PartnerRegistryProvider] = None,
        *,
        sla_engine: Any = None,
        require_sla: Optional[bool] = None,
    ) -> None:
        env = (os.environ.get("HT_ENV") or os.environ.get("ENVIRONMENT") or "").strip().lower()
        in_prod = env in {"prod", "production", "staging"}
        if in_prod and require_sla is False:
            raise ReferenceAdapterMisuseError(
                "Mandatory partner SLA enforcement cannot be disabled in staging/production"
            )
        enforce_sla = in_prod or bool(require_sla)
        if enforce_sla and (
            sla_engine is None
            or getattr(sla_engine, "policies", None) is None
            or getattr(sla_engine, "repo", None) is None
        ):
            raise CanonicalContractUnavailableError(
                "PartnerSupportService requires complete sla_engine wiring in staging/production or when require_sla=True"
            )
        if in_prod:
            for dep_name, dep in (
                ("ticket_repository", ticket_repository),
                ("phase1b_repository", phase1b_repository),
                ("partner_registry", partner_registry),
                ("sla_engine.repo", getattr(sla_engine, "repo", None)),
            ):
                if dep is not None and getattr(dep, "is_test_only", False) is True:
                    raise ReferenceAdapterMisuseError(
                        f"Test-only dependency '{dep_name}' is forbidden in staging/production"
                    )
        self.ticket_repo = ticket_repository
        self.repo = phase1b_repository
        self.partner_registry = partner_registry or FailClosedPartnerRegistryProvider()
        self.sla_engine = sla_engine

    async def upsert_partner_profile(
        self,
        principal: Optional[SupportPrincipal],
        *,
        partner_id: str,
        partner_name: str,
        portal_mode: PortalMode = PortalMode.PORTAL,
        supported_categories: Tuple[str, ...] = (),
        supported_resolution_types: Tuple[str, ...] = (),
        default_queue_id: Optional[str] = None,
        support_contacts: Tuple[Dict[str, str], ...] = (),
        escalation_contacts: Tuple[Dict[str, str], ...] = (),
        business_calendar_ref: Optional[str] = None,
        sla_policy_ref: Optional[str] = None,
        evidence_requirements: Optional[Dict[str, Any]] = None,
        active: bool = True,
        correlation_id: Optional[str] = None,
    ) -> PartnerProfile:
        verified = require_roles(principal, SUPERVISOR_AND_ADMIN_ROLES)
        if verified.partner_ids and partner_id not in verified.partner_ids:
            raise AuthorizationDeniedError("Partner-scoped admin denied profile update for other partner")
        partner_meta = await self.partner_registry.get_partner(partner_id)
        if partner_meta is None:
            raise EntityNotFoundError(f"Canonical partner not found: {partner_id}")
        if default_queue_id is not None:
            q = await self.repo.get_queue(default_queue_id)
            if q is None or not q.active:
                raise EntityNotFoundError(f"Active queue not found: {default_queue_id}")

        now = utc_now_iso()
        corr = correlation_id or uuid.uuid4().hex
        profile = PartnerProfile(
            id=f"pprof_{uuid.uuid4().hex[:12]}",
            partner_id=partner_id,
            partner_name=partner_name,
            portal_mode=portal_mode,
            supported_categories=supported_categories,
            supported_resolution_types=supported_resolution_types,
            default_queue_id=default_queue_id,
            support_contacts=support_contacts,
            escalation_contacts=escalation_contacts,
            business_calendar_ref=business_calendar_ref,
            sla_policy_ref=sla_policy_ref,
            evidence_requirements=dict(evidence_requirements or {}),
            active=active,
            created_at=now,
            updated_at=now,
        )
        audit = build_audit_entry(
            principal=verified,
            action="PARTNER_PROFILE_UPSERTED",
            entity_type="PARTNER_PROFILE",
            entity_id=partner_id,
            partner_id=partner_id,
            correlation_id=corr,
            diff={"portal_mode": portal_mode.value, "active": active},
        )
        return await self.repo.upsert_partner_profile(profile, audit_entry=audit)

    async def get_partner_profile(
        self, principal: Optional[SupportPrincipal], partner_id: str
    ) -> PartnerProfile:
        require_partner(principal, partner_id)
        profile = await self.repo.get_partner_profile(partner_id)
        if profile is None:
            raise EntityNotFoundError(f"Partner profile not found: {partner_id}")
        return profile

    async def list_partner_profiles(
        self,
        principal: Optional[SupportPrincipal],
        *,
        active_only: bool = False,
    ) -> List[PartnerProfile]:
        verified = require_roles(principal, INTERNAL_AGENT_ROLES)
        rows = await self.repo.list_partner_profiles(active_only=active_only)
        if verified.partner_ids:
            return [r for r in rows if r.partner_id in verified.partner_ids]
        return rows

    async def create_partner_case(
        self,
        principal: Optional[SupportPrincipal],
        *,
        ticket_id: str,
        partner_id: str,
        scope_key: str,
        issue_category_id: str,
        summary: str = "",
        order_id: Optional[str] = None,
        fulfilment_unit_id: Optional[str] = None,
        assigned_queue_id: Optional[str] = None,
        linked_incident_id: Optional[str] = None,
        is_blocking: bool = True,
        sla_policy_ref: Optional[str] = None,
        correlation_id: Optional[str] = None,
        allow_internal: bool = False,
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> PartnerCase:
        """Create partner-scoped subcase preserving only partner-owned lines & historical attribution."""
        allowed = (
            INTERNAL_AGENT_ROLES | frozenset({SupportRole.INTERNAL_SERVICE})
            if allow_internal
            else INTERNAL_AGENT_ROLES
        )
        verified = require_roles(principal, allowed, allow_system=allow_internal)
        if verified.partner_ids and partner_id not in verified.partner_ids:
            raise AuthorizationDeniedError("Partner scope denied")

        ticket = await self.ticket_repo.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError(f"Master ticket not found: {ticket_id}")

        if not await self.partner_registry.is_partner_active(partner_id):
            raise PolicyViolationError(f"Partner '{partner_id}' is inactive or unregistered")

        attribution = None
        if order_id is not None:
            attribution = await self.partner_registry.get_order_partner_attribution(
                order_id, partner_id
            )
            if attribution and attribution.get("partner_id") != partner_id:
                raise AuthorizationDeniedError("PAR-02: Order belongs to a different partner")

        profile = await self.repo.get_partner_profile(partner_id)
        eff_queue = assigned_queue_id or (profile.default_queue_id if profile else None)
        eff_sla = sla_policy_ref or (profile.sla_policy_ref if profile else None)

        scoped_entities = tuple(
            {
                "entity_type": link.entity_type.value,
                "entity_id": link.entity_id,
                "line_id": link.line_id,
                "partner_id": link.partner_id,
            }
            for link in ticket.entity_links
            if link.partner_id == partner_id
        )

        now = utc_now_iso()
        corr = correlation_id or uuid.uuid4().hex
        case_id = f"pc_{uuid.uuid4().hex[:12]}"
        case = PartnerCase(
            id=case_id,
            ticket_id=ticket_id,
            partner_id=partner_id,
            scope_key=scope_key,
            issue_category_id=issue_category_id,
            status=PartnerCaseStatus.OPEN,
            order_id=order_id,
            fulfilment_unit_id=fulfilment_unit_id
            or (str(attribution["fulfilment_unit_id"]) if attribution and attribution.get("fulfilment_unit_id") else None),
            connection_id=str(attribution["connection_id"]) if attribution and attribution.get("connection_id") else None,
            provider=str(attribution["provider"]) if attribution and attribution.get("provider") else None,
            assigned_queue_id=eff_queue,
            assigned_partner_actor_id=None,
            linked_incident_id=linked_incident_id,
            entity_refs=scoped_entities,
            summary=summary,
            is_blocking=is_blocking,
            proposed_resolution=None,
            sla_policy_ref=eff_sla,
            row_version=1,
            created_at=now,
            updated_at=now,
        )
        history = PartnerCaseHistoryEntry(
            id=f"pch_{uuid.uuid4().hex[:12]}",
            partner_case_id=case_id,
            ticket_id=ticket_id,
            partner_id=partner_id,
            from_status=None,
            to_status=PartnerCaseStatus.OPEN,
            actor_id=verified.actor_id,
            actor_role=verified.role.value,
            note=summary or "Subcase created",
            changed_at=now,
        )
        audit = build_audit_entry(
            principal=verified,
            action="PARTNER_CASE_CREATED",
            entity_type="PARTNER_CASE",
            entity_id=case_id,
            ticket_id=ticket_id,
            partner_id=partner_id,
            correlation_id=corr,
            diff={"scope_key": scope_key, "order_id": order_id, "provider": case.provider},
        )
        outbox = {
            "event_type": "support.partner_case.created",
            "partner_case_id": case_id,
            "ticket_id": ticket_id,
            "partner_id": partner_id,
            "scope_key": scope_key,
            "actor_id": verified.actor_id,
            "actor_role": verified.role.value,
            "occurred_at": now,
            "correlation_id": corr,
        }
        saved_case = await self.repo.create_partner_case(
            case, history, audit_entry=audit, outbox_payload=outbox, lease_guard=lease_guard
        )
        if self.sla_engine is not None:
            try:
                await self.sla_engine.start_partner_case_sla(
                    saved_case, ticket, actor=verified, correlation_id=corr
                )
            except Exception as exc:
                try:
                    await self.sla_engine.record_sla_init_failure(
                        ticket,
                        reason=f"Partner SLA initialization failed: {type(exc).__name__}",
                        actor=verified,
                        correlation_id=corr,
                        partner_case_id=saved_case.id,
                        partner_id=saved_case.partner_id,
                    )
                except Exception:
                    pass
                raise
        return saved_case

    async def get_partner_case(
        self,
        principal: Optional[SupportPrincipal],
        partner_id: str,
        case_id: str,
    ) -> PartnerCase:
        case = await self.repo.get_partner_case(case_id)
        contract = to_partner_case_contract(case) if case is not None else None
        require_partner_case_access(principal, partner_id, contract)
        assert case is not None
        return case

    async def list_partner_cases(
        self,
        principal: Optional[SupportPrincipal],
        partner_id: str,
        *,
        status: Optional[PartnerCaseStatus] = None,
        limit: int = 50,
        offset: int = 0,
    ) -> List[PartnerCase]:
        require_partner(principal, partner_id)
        return await self.repo.list_partner_cases_for_partner(
            partner_id, status=status, limit=limit, offset=offset
        )

    async def list_ticket_partner_cases(
        self, principal: Optional[SupportPrincipal], ticket_id: str
    ) -> List[PartnerCase]:
        """PAR-01 / PAR-08: Never expose foreign partner subcases on a master ticket."""
        verified = require_roles(principal, INTERNAL_AGENT_ROLES | PARTNER_ROLES)
        if "PARTICIPANT_SCOPED" in verified.team_scopes:
            ticket = await self.ticket_repo.get_ticket(ticket_id)
            if ticket is None:
                raise EntityNotFoundError("Ticket not found")
            parts = await self.repo.list_participants(ticket_id, include_revoked=False)
            if ticket.assigned_agent_id != verified.actor_id and not any(
                p.actor_id == verified.actor_id for p in parts
            ):
                raise AuthorizationDeniedError(
                    "Ticket-scoped specialist requires active participant or assignment"
                )
        cases = await self.repo.list_partner_cases_for_ticket(ticket_id)
        if verified.role in PARTNER_ROLES:
            return [c for c in cases if c.partner_id in verified.partner_ids]
        if verified.partner_ids:
            return [c for c in cases if c.partner_id in verified.partner_ids]
        return cases

    async def acknowledge_case(
        self,
        principal: Optional[SupportPrincipal],
        partner_id: str,
        case_id: str,
        *,
        expected_row_version: int,
        note: Optional[str] = None,
        correlation_id: Optional[str] = None,
    ) -> PartnerCase:
        return await self.transition_case(
            principal,
            partner_id,
            case_id,
            to_status=PartnerCaseStatus.ACKNOWLEDGED,
            expected_row_version=expected_row_version,
            note=note or "Partner acknowledged subcase",
            correlation_id=correlation_id,
        )

    async def propose_resolution(
        self,
        principal: Optional[SupportPrincipal],
        partner_id: str,
        case_id: str,
        *,
        expected_row_version: int,
        proposed_action: str,
        amount: Optional[str] = None,
        currency: Optional[str] = None,
        reason: str,
        correlation_id: Optional[str] = None,
    ) -> PartnerCase:
        """PAR-09: Record partner proposal as advisory only; no financial execution authority."""
        verified = require_partner(principal, partner_id)
        current = await self.repo.get_partner_case(case_id)
        contract = to_partner_case_contract(current) if current is not None else None
        require_partner_case_access(verified, partner_id, contract)
        assert current is not None

        if PartnerCaseStatus.PROPOSED_RESOLUTION not in _PARTNER_CASE_TRANSITIONS.get(current.status, frozenset()):
            raise InvalidTransitionError(
                f"Cannot propose resolution from status {current.status.value}"
            )
        if not proposed_action.strip() or not reason.strip():
            raise ValidationError("proposed_action and reason are required")

        norm_amount: Optional[str] = None
        norm_currency: Optional[str] = None
        if amount is not None or currency is not None:
            if (amount is None) != (currency is None):
                raise ValidationError("amount and currency must both be provided for monetary proposals")
            assert amount is not None and currency is not None
            norm_amount, norm_currency = validate_money_string(amount, currency)
            if Decimal(norm_amount) <= Decimal("0.00"):
                raise ValidationError("Monetary proposal amount must be > 0.00")

        now = utc_now_iso()
        proposal = {
            "proposed_action": proposed_action.strip(),
            "amount": norm_amount,
            "currency": norm_currency,
            "reason": reason.strip(),
            "advisory_only": True,
            "requires_internal_approval": True,
            "proposed_by": verified.actor_id,
            "proposed_at": now,
        }
        corr = correlation_id or uuid.uuid4().hex
        updated_model = PartnerCase(
            id=current.id,
            ticket_id=current.ticket_id,
            partner_id=current.partner_id,
            scope_key=current.scope_key,
            issue_category_id=current.issue_category_id,
            status=PartnerCaseStatus.PROPOSED_RESOLUTION,
            order_id=current.order_id,
            fulfilment_unit_id=current.fulfilment_unit_id,
            connection_id=current.connection_id,
            provider=current.provider,
            assigned_queue_id=current.assigned_queue_id,
            assigned_partner_actor_id=verified.actor_id if verified.role in PARTNER_ROLES else current.assigned_partner_actor_id,
            linked_incident_id=current.linked_incident_id,
            entity_refs=current.entity_refs,
            summary=current.summary,
            is_blocking=current.is_blocking,
            proposed_resolution=proposal,
            acknowledged_at=current.acknowledged_at or now,
            responded_at=now,
            resolved_at=current.resolved_at,
            sla_policy_ref=current.sla_policy_ref,
            first_response_due_at=current.first_response_due_at,
            resolution_due_at=current.resolution_due_at,
            row_version=current.row_version,
            created_at=current.created_at,
            updated_at=now,
        )
        history = PartnerCaseHistoryEntry(
            id=f"pch_{uuid.uuid4().hex[:12]}",
            partner_case_id=current.id,
            ticket_id=current.ticket_id,
            partner_id=current.partner_id,
            from_status=current.status,
            to_status=PartnerCaseStatus.PROPOSED_RESOLUTION,
            actor_id=verified.actor_id,
            actor_role=verified.role.value,
            note=f"Proposed advisory resolution: {proposed_action}",
            changed_at=now,
        )
        audit = build_audit_entry(
            principal=verified,
            action="PARTNER_CASE_RESOLUTION_PROPOSED",
            entity_type="PARTNER_CASE",
            entity_id=current.id,
            ticket_id=current.ticket_id,
            partner_id=current.partner_id,
            correlation_id=corr,
            diff={"proposed_action": proposed_action, "advisory_only": True},
        )
        outbox = {
            "event_type": "support.partner_case.proposed_resolution",
            "partner_case_id": current.id,
            "ticket_id": current.ticket_id,
            "partner_id": current.partner_id,
            "actor_id": verified.actor_id,
            "actor_role": verified.role.value,
            "occurred_at": now,
            "correlation_id": corr,
        }
        saved_case = await self.repo.update_partner_case(
            updated_model,
            expected_row_version=expected_row_version,
            history=history,
            audit_entry=audit,
            outbox_payload=outbox,
        )
        if self.sla_engine is not None:
            await self.sla_engine.on_partner_case_acknowledged(
                saved_case, actor=verified, correlation_id=corr
            )
            ticket = await self.ticket_repo.get_ticket(saved_case.ticket_id)
            if ticket is not None:
                await self.sla_engine.on_public_message(
                    ticket,
                    sender_type=SenderType.PARTNER,
                    visibility=MessageVisibility.PARTNER_SHARED,
                    actor=verified,
                    partner_case_id=saved_case.id,
                    correlation_id=corr,
                )
        return saved_case

    async def transition_case(
        self,
        principal: Optional[SupportPrincipal],
        partner_id: str,
        case_id: str,
        *,
        to_status: PartnerCaseStatus,
        expected_row_version: int,
        note: Optional[str] = None,
        correlation_id: Optional[str] = None,
    ) -> PartnerCase:
        """PAR-03/05/10: Independent subcase transition with partner capability restriction."""
        verified = require_partner(principal, partner_id)
        current = await self.repo.get_partner_case(case_id)
        contract = to_partner_case_contract(current) if current is not None else None
        require_partner_case_access(verified, partner_id, contract)
        assert current is not None

        if verified.role in PARTNER_ROLES and to_status not in _PARTNER_ALLOWED_TARGET_STATUSES:
            raise AuthorizationDeniedError(
                f"Partner actor cannot transition subcase to '{to_status.value}'; internal verification required"
            )

        if to_status not in _PARTNER_CASE_TRANSITIONS.get(current.status, frozenset()):
            raise InvalidTransitionError(
                f"Invalid partner case transition {current.status.value} -> {to_status.value}"
            )

        now = utc_now_iso()
        corr = correlation_id or uuid.uuid4().hex
        ack_at = current.acknowledged_at or (now if to_status == PartnerCaseStatus.ACKNOWLEDGED else None)
        res_at = now if to_status == PartnerCaseStatus.RESOLVED else current.resolved_at
        updated_model = PartnerCase(
            id=current.id,
            ticket_id=current.ticket_id,
            partner_id=current.partner_id,
            scope_key=current.scope_key,
            issue_category_id=current.issue_category_id,
            status=to_status,
            order_id=current.order_id,
            fulfilment_unit_id=current.fulfilment_unit_id,
            connection_id=current.connection_id,
            provider=current.provider,
            assigned_queue_id=current.assigned_queue_id,
            assigned_partner_actor_id=verified.actor_id if verified.role in PARTNER_ROLES else current.assigned_partner_actor_id,
            linked_incident_id=current.linked_incident_id,
            entity_refs=current.entity_refs,
            summary=current.summary,
            is_blocking=current.is_blocking,
            proposed_resolution=current.proposed_resolution,
            acknowledged_at=ack_at,
            responded_at=now if verified.role in PARTNER_ROLES else current.responded_at,
            resolved_at=res_at,
            sla_policy_ref=current.sla_policy_ref,
            first_response_due_at=current.first_response_due_at,
            resolution_due_at=current.resolution_due_at,
            row_version=current.row_version,
            created_at=current.created_at,
            updated_at=now,
        )
        history = PartnerCaseHistoryEntry(
            id=f"pch_{uuid.uuid4().hex[:12]}",
            partner_case_id=current.id,
            ticket_id=current.ticket_id,
            partner_id=current.partner_id,
            from_status=current.status,
            to_status=to_status,
            actor_id=verified.actor_id,
            actor_role=verified.role.value,
            note=note,
            changed_at=now,
        )
        audit = build_audit_entry(
            principal=verified,
            action="PARTNER_CASE_TRANSITIONED",
            entity_type="PARTNER_CASE",
            entity_id=current.id,
            ticket_id=current.ticket_id,
            partner_id=current.partner_id,
            correlation_id=corr,
            diff={"from_status": current.status.value, "to_status": to_status.value},
        )
        outbox = {
            "event_type": "support.partner_case.transitioned",
            "partner_case_id": current.id,
            "ticket_id": current.ticket_id,
            "partner_id": current.partner_id,
            "from_status": current.status.value,
            "to_status": to_status.value,
            "actor_id": verified.actor_id,
            "actor_role": verified.role.value,
            "occurred_at": now,
            "correlation_id": corr,
        }
        saved_case = await self.repo.update_partner_case(
            updated_model,
            expected_row_version=expected_row_version,
            history=history,
            audit_entry=audit,
            outbox_payload=outbox,
        )
        if self.sla_engine is not None:
            if to_status == PartnerCaseStatus.ACKNOWLEDGED:
                await self.sla_engine.on_partner_case_acknowledged(
                    saved_case, actor=verified, correlation_id=corr
                )
            elif to_status in {PartnerCaseStatus.RESOLVED, PartnerCaseStatus.CLOSED}:
                await self.sla_engine.on_partner_case_resolved(
                    saved_case, actor=verified, correlation_id=corr
                )
        return saved_case

    async def list_case_history(
        self,
        principal: Optional[SupportPrincipal],
        partner_id: str,
        case_id: str,
    ) -> List[PartnerCaseHistoryEntry]:
        await self.get_partner_case(principal, partner_id, case_id)
        return await self.repo.list_partner_case_history(case_id)

    async def has_blocking_unresolved_cases(self, ticket_id: str) -> bool:
        cases = await self.repo.list_partner_cases_for_ticket(ticket_id)
        return any(
            c.is_blocking and c.status not in {PartnerCaseStatus.RESOLVED, PartnerCaseStatus.CLOSED}
            for c in cases
        )
