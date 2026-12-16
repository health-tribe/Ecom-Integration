"""Phase 3A Resolution, Policy Versioning, Maker-Checker & Recovery Service (Python 3.9)."""
from datetime import datetime, timedelta, timezone
import os
import uuid
from typing import Any, Callable, Dict, FrozenSet, List, Optional, Set, Tuple

from customer_support.middleware.audit import build_audit_entry
from customer_support.domain.enums import (
    ActionType,
    ApprovalDecision,
    ApprovalState,
    EntityType,
    ExecutionState,
    FinancialState,
    PartnerRecoveryState,
    SupportRole,
    TicketStatus,
)
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    CanonicalContractUnavailableError,
    ConcurrencyConflictError,
    EntityNotFoundError,
    OwnershipMismatchError,
    PolicyViolationError,
    ReferenceAdapterMisuseError,
    ValidationError,
)
from customer_support.domain.models import PolicyVersionRef, SupportPrincipal, Ticket
from customer_support.domain.phase3a_models import (
    ActionApproval,
    ResolutionAction,
    ResolutionPolicy,
    canonical_json_hash,
    format_minor_to_money,
    parse_money_to_minor,
)
from customer_support.domain.resolution.gateway import CommandGateway
from customer_support.integrations.contracts import (
    ActorAuthorizationProvider,
    CustomerIdentityProvider,
    FailClosedOrderContextProvider,
    FailClosedPartnerRegistryProvider,
    OrderContextProvider,
    PartnerRegistryProvider,
    SupportApprovalBridge,
)
from customer_support.persistence.phase3a_repositories import Phase3ARepository
from customer_support.persistence.repositories import TicketRepository
from customer_support.middleware.authorization import INTERNAL_AGENT_ROLES


POLICY_EDIT_ROLES = frozenset({
    SupportRole.FINANCE_ADMIN,
    SupportRole.OPERATIONS_ADMIN,
    SupportRole.SUPER_ADMIN,
})

POLICY_PUBLISH_ROLES = frozenset({
    SupportRole.FINANCE_ADMIN,
    SupportRole.SUPER_ADMIN,
})

APPROVER_ROLES = frozenset({
    SupportRole.SUPPORT_SUPERVISOR,
    SupportRole.FINANCE_ADMIN,
    SupportRole.OPERATIONS_ADMIN,
    SupportRole.SUPER_ADMIN,
})

FINANCIAL_APPROVER_ROLES = frozenset({
    SupportRole.FINANCE_ADMIN,
    SupportRole.SUPER_ADMIN,
})

EXECUTOR_ROLES = frozenset({
    SupportRole.OPERATIONS_ADMIN,
    SupportRole.FINANCE_ADMIN,
    SupportRole.SUPER_ADMIN,
    SupportRole.INTERNAL_SERVICE,
})

FINANCIAL_ACTION_TYPES = frozenset({
    ActionType.CUSTOMER_REFUND,
    ActionType.WALLET_CREDIT,
    ActionType.SETTLEMENT_ADJUSTMENT,
})


def _format_utc(dt: datetime) -> str:
    return dt.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _parse_utc(raw: str) -> datetime:
    text = raw.strip()
    if text.endswith("Z"):
        text = text[:-1] + "+00:00"
    return datetime.fromisoformat(text).astimezone(timezone.utc)


def _validate_policy_config(config: Dict[str, Any]) -> Dict[str, Any]:
    if not isinstance(config, dict):
        raise ValidationError("Policy version config must be an object")
    norm = dict(config)
    for key in ("max_refund_amount", "auto_approve_max_amount", "supervisor_approval_cap"):
        val = norm.get(key)
        if val is not None:
            minor = parse_money_to_minor(str(val))
            norm[key] = format_minor_to_money(minor)
    if norm.get("max_refund_amount") is not None and norm.get("auto_approve_max_amount") is not None:
        max_m = parse_money_to_minor(norm["max_refund_amount"]) or 0
        auto_m = parse_money_to_minor(norm["auto_approve_max_amount"]) or 0
        if auto_m > max_m:
            raise ValidationError("auto_approve_max_amount cannot exceed max_refund_amount")
    if "closure_window_days" in norm:
        days = int(norm["closure_window_days"])
        if days < 0 or days > 3650:
            raise ValidationError("closure_window_days must be between 0 and 3650")
        norm["closure_window_days"] = days
    if "approval_ttl_seconds" in norm:
        ttl = int(norm["approval_ttl_seconds"])
        if ttl < 60 or ttl > 31536000:
            raise ValidationError("approval_ttl_seconds must be between 60 and 31536000")
        norm["approval_ttl_seconds"] = ttl
    return norm


class ResolutionService:
    """Coordinates resolution policy versioning, maker-checker approvals, gateway dispatch & recovery."""

    def __init__(
        self,
        repo: Phase3ARepository,
        ticket_repo: TicketRepository,
        gateway: CommandGateway,
        *,
        order_provider: Optional[OrderContextProvider] = None,
        identity_provider: Optional[CustomerIdentityProvider] = None,
        partner_registry: Optional[PartnerRegistryProvider] = None,
        actor_provider: Optional[ActorAuthorizationProvider] = None,
        approval_bridge: Optional[SupportApprovalBridge] = None,
        ticket_service: Any = None,
        partner_case_repo: Any = None,
        participant_service: Any = None,
        phase1b_repo: Any = None,
        context_max_age_seconds: Optional[int] = None,
        clock: Optional[Callable[[], datetime]] = None,
    ) -> None:
        env = (os.environ.get("HT_ENV") or os.environ.get("ENVIRONMENT") or "").strip().lower()
        if env in {"prod", "production", "staging"}:
            for name, dep in (
                ("payment_bridge", getattr(gateway, "payments", None)),
                ("commerce_bridge", getattr(gateway, "commerce", None)),
                ("rewards_bridge", getattr(gateway, "rewards", None)),
                ("order_provider", order_provider),
                ("identity_provider", identity_provider),
                ("partner_registry", partner_registry),
                ("actor_provider", actor_provider),
                ("approval_bridge", approval_bridge),
            ):
                if dep is not None and getattr(dep, "is_test_only", False) is True:
                    raise ReferenceAdapterMisuseError(
                        f"Test-only dependency '{name}' is forbidden in staging/production"
                    )
        self.repo = repo
        self.ticket_repo = ticket_repo
        self.gateway = gateway
        self.orders = order_provider or FailClosedOrderContextProvider()
        self.identity = (
            identity_provider
            if identity_provider is not None
            else getattr(ticket_service, "identity", None)
        )
        self.partner_registry = partner_registry
        self.actor_provider = actor_provider
        self.approval_bridge = approval_bridge
        self.ticket_service = ticket_service
        self.partner_case_repo = partner_case_repo
        self.participant_service = (
            participant_service
            if participant_service is not None
            else getattr(ticket_service, "participant_service", None)
        )
        self.phase1b_repo = (
            phase1b_repo
            if phase1b_repo is not None
            else partner_case_repo
        )
        self.context_max_age_seconds = context_max_age_seconds
        self.clock = clock or (lambda: datetime.now(timezone.utc))
        # Optional test hook strictly for deterministic failure-injection testing (external OK -> DB fail)
        self._post_external_hook: Optional[Callable[[ResolutionAction], None]] = None

    @staticmethod
    def _require_internal_agent_or_system(principal: Optional[SupportPrincipal]) -> SupportPrincipal:
        if principal is None:
            raise AuthorizationDeniedError("Authentication required")
        if principal.role not in INTERNAL_AGENT_ROLES and principal.role != SupportRole.INTERNAL_SERVICE:
            raise AuthorizationDeniedError("Internal agent/service role required")
        return principal

    async def _assert_participant_scope_for_ticket(
        self,
        verified: SupportPrincipal,
        ticket: Ticket,
        *,
        forbid_financial_authority: bool = False,
    ) -> None:
        if "PARTICIPANT_SCOPED" not in verified.team_scopes:
            return
        if forbid_financial_authority:
            raise AuthorizationDeniedError(
                "PARTICIPANT_SCOPED specialist cannot acquire financial approval or execution rights"
            )
        part = None
        if self.participant_service is not None:
            part = await self.participant_service.get_active_participant_for_actor(
                ticket.id, verified.actor_id
            )
        elif self.phase1b_repo is not None:
            parts = await self.phase1b_repo.list_participants(ticket.id, include_revoked=False)
            for p in parts:
                if p.actor_id == verified.actor_id and p.revoked_at is None:
                    part = p
                    break
        else:
            raise AuthorizationDeniedError(
                "Participant verification unavailable for PARTICIPANT_SCOPED specialist (fail-closed)"
            )
        if ticket.assigned_agent_id != verified.actor_id and part is None:
            raise AuthorizationDeniedError(
                "Ticket-scoped specialist requires active participant membership or assignment"
            )

    async def _assert_live_actor_role(
        self,
        verified: SupportPrincipal,
        *,
        partner_id: Optional[str] = None,
        affected_partners: Optional[FrozenSet[str]] = None,
        ticket: Optional[Ticket] = None,
    ) -> None:
        if self.actor_provider is None or verified.role == SupportRole.INTERNAL_SERVICE:
            return
        if affected_partners:
            scope_pids = affected_partners
        elif partner_id is not None:
            scope_pids = frozenset({partner_id})
        elif ticket is not None:
            raw_pids = {ln.partner_id for ln in ticket.entity_links if ln.partner_id}
            # On multi-partner master tickets, check the actor's intersection so partner-A agent can view/filter own actions
            if verified.partner_ids and (raw_pids & verified.partner_ids):
                scope_pids = frozenset(raw_pids & verified.partner_ids)
            else:
                scope_pids = frozenset(raw_pids)
        else:
            scope_pids = frozenset()
        ok = await self.actor_provider.validate_actor_role(
            verified.actor_id,
            verified.role.value,
            partner_id=partner_id,
            ticket_partner_ids=scope_pids,
        )
        if not ok:
            raise AuthorizationDeniedError(
                "Actor canonical role or partner scope has been revoked or denied"
            )

    @staticmethod
    def _assert_ticket_partner_scope(
        principal: SupportPrincipal,
        ticket: Ticket,
        action_partner_id: Optional[str] = None,
        *,
        affected_partners: Optional[FrozenSet[str]] = None,
        touches_platform_inventory: bool = False,
    ) -> None:
        if not principal.partner_ids:
            return
        if touches_platform_inventory:
            raise AuthorizationDeniedError(
                "Partner-scoped principal cannot act on platform-owned inventory"
            )
        if affected_partners:
            if not affected_partners.issubset(principal.partner_ids):
                raise AuthorizationDeniedError("Cross-partner or multi-partner action scope denied")
        ticket_pids = {link.partner_id for link in ticket.entity_links if link.partner_id}
        if action_partner_id and action_partner_id not in principal.partner_ids:
            raise AuthorizationDeniedError("Cross-partner resolution access denied")
        if ticket_pids and not (ticket_pids & principal.partner_ids):
            raise AuthorizationDeniedError("Ticket partner scope mismatch")
        if not ticket_pids and not action_partner_id and not affected_partners:
            raise AuthorizationDeniedError("Scoped partner agent cannot access platform-only ticket")

    async def _record_context_failure_alert(
        self,
        principal: SupportPrincipal,
        ticket: Ticket,
        *,
        action_id: Optional[str],
        action_type: ActionType,
        partner_id: Optional[str],
        reason: str,
        correlation_id: Optional[str] = None,
    ) -> None:
        corr = correlation_id or uuid.uuid4().hex
        now_str = _format_utc(self.clock())
        await self.repo.record_operational_alert(
            audit_entry=build_audit_entry(
                principal=principal,
                action="RESOLUTION_CONTEXT_VERIFICATION_FAILED",
                entity_type="RESOLUTION_ACTION" if action_id else "TICKET",
                entity_id=action_id or ticket.id,
                ticket_id=ticket.id,
                partner_id=partner_id,
                correlation_id=corr,
                diff={"action_type": action_type.value, "reason": reason[:250]},
            ),
            outbox_payload={
                "id": str(uuid.uuid4()),
                "aggregate_type": "RESOLUTION_ACTION",
                "aggregate_id": action_id or ticket.id,
                "event_type": "RESOLUTION_OPERATIONAL_ALERT",
                "dedupe_key": f"RES_ALERT:{action_id or ticket.id}:{corr}",
                "correlation_id": corr,
                "created_at": now_str,
                "payload": {
                    "action_id": action_id,
                    "ticket_id": ticket.id,
                    "action_type": action_type.value,
                    "reason": reason[:250],
                    "occurred_at": now_str,
                },
            },
        )

    async def list_policies(
        self,
        principal: Optional[SupportPrincipal],
        *,
        active_only: bool = False,
    ) -> List[ResolutionPolicy]:
        verified = self._require_internal_agent_or_system(principal)
        partner_filter = next(iter(verified.partner_ids)) if len(verified.partner_ids) == 1 else None
        rows = await self.repo.list_resolution_policies(partner_id=partner_filter, active_only=active_only)
        if len(verified.partner_ids) > 1:
            rows = [r for r in rows if r.partner_id is None or r.partner_id in verified.partner_ids]
        return rows

    async def create_policy(
        self,
        principal: Optional[SupportPrincipal],
        *,
        code: str,
        name: str,
        category_id: Optional[str] = None,
        domain_category: Optional[str] = None,
        partner_id: Optional[str] = None,
        priority_precedence: int = 100,
        initial_config: Optional[Dict[str, Any]] = None,
        correlation_id: Optional[str] = None,
    ) -> Tuple[ResolutionPolicy, Optional[PolicyVersionRef]]:
        verified = self._require_internal_agent_or_system(principal)
        if verified.role not in POLICY_EDIT_ROLES or "PARTICIPANT_SCOPED" in verified.team_scopes:
            raise AuthorizationDeniedError("Role not authorized to create resolution policies")
        if verified.partner_ids and (partner_id is None or partner_id not in verified.partner_ids):
            raise AuthorizationDeniedError("Scoped admin cannot create platform-wide or foreign partner policy")
        if priority_precedence < 0:
            raise ValidationError("priority_precedence must be >= 0")

        now_str = _format_utc(self.clock())
        corr = correlation_id or uuid.uuid4().hex
        policy_id = f"rpol_{uuid.uuid4().hex[:12]}"
        ver_ref: Optional[PolicyVersionRef] = None
        current_ver = 0
        if initial_config is not None:
            clean_cfg = _validate_policy_config(initial_config)
            current_ver = 1
            ver_ref = PolicyVersionRef(
                policy_id=policy_id,
                policy_version_id=f"pv_{uuid.uuid4().hex[:12]}",
                version=1,
                rules=clean_cfg,
                checksum=canonical_json_hash(clean_cfg),
            )
        policy = ResolutionPolicy(
            id=policy_id,
            code=code.strip().upper(),
            name=name.strip(),
            category_id=category_id,
            domain_category=domain_category,
            partner_id=partner_id,
            priority_precedence=priority_precedence,
            active=True,
            current_version=current_ver,
            row_version=1,
            created_by=verified.actor_id,
            created_at=now_str,
            updated_at=now_str,
        )
        created = await self.repo.create_resolution_policy(
            policy,
            initial_version=ver_ref,
            audit_entry=build_audit_entry(
                principal=verified,
                action="RESOLUTION_POLICY_CREATED",
                entity_type="RESOLUTION_POLICY",
                entity_id=policy.id,
                partner_id=partner_id,
                correlation_id=corr,
                diff={"code": policy.code, "current_version": current_ver},
            ),
        )
        return created, ver_ref

    async def publish_policy_version(
        self,
        principal: Optional[SupportPrincipal],
        policy_id: str,
        *,
        expected_row_version: int,
        config: Dict[str, Any],
        correlation_id: Optional[str] = None,
    ) -> Tuple[ResolutionPolicy, PolicyVersionRef]:
        verified = self._require_internal_agent_or_system(principal)
        if verified.role not in POLICY_PUBLISH_ROLES or "PARTICIPANT_SCOPED" in verified.team_scopes:
            raise AuthorizationDeniedError("Only FINANCE_ADMIN or SUPER_ADMIN can publish resolution policy versions")
        existing = await self.repo.get_resolution_policy(policy_id)
        if existing is None:
            raise EntityNotFoundError("Resolution policy not found")
        if verified.partner_ids and existing.partner_id not in verified.partner_ids:
            raise AuthorizationDeniedError("Partner scope denied for policy publication")

        clean_cfg = _validate_policy_config(config)
        new_ver = existing.current_version + 1
        now_str = _format_utc(self.clock())
        corr = correlation_id or uuid.uuid4().hex
        ver_ref = PolicyVersionRef(
            policy_id=policy_id,
            policy_version_id=f"pv_{uuid.uuid4().hex[:12]}",
            version=new_ver,
            rules=clean_cfg,
            checksum=canonical_json_hash(clean_cfg),
        )
        return await self.repo.publish_policy_version(
            policy_id,
            expected_row_version=expected_row_version,
            version_ref=ver_ref,
            updated_at=now_str,
            audit_entry=build_audit_entry(
                principal=verified,
                action="RESOLUTION_POLICY_VERSION_PUBLISHED",
                entity_type="RESOLUTION_POLICY",
                entity_id=policy_id,
                partner_id=existing.partner_id,
                correlation_id=corr,
                diff={"version": new_ver, "checksum": ver_ref.checksum},
            ),
            outbox_payload={
                "id": str(uuid.uuid4()),
                "aggregate_type": "RESOLUTION_POLICY",
                "aggregate_id": policy_id,
                "event_type": "RESOLUTION_POLICY_PUBLISHED",
                "dedupe_key": f"RESPOL_PUB:{policy_id}:v{new_ver}",
                "correlation_id": corr,
                "created_at": now_str,
                "payload": {"policy_id": policy_id, "version": new_ver, "policy_version_id": ver_ref.policy_version_id},
            },
        )

    async def _verify_canonical_action_context(
        self,
        principal: SupportPrincipal,
        ticket: Ticket,
        *,
        action_id: Optional[str],
        action_type: ActionType,
        order_id: Optional[str],
        payment_id: Optional[str],
        line_id: Optional[str],
        quantity: Optional[int],
        explicit_partner_id: Optional[str],
        inferred_partner_id: Optional[str],
        partner_case_id: Optional[str],
        requested_amount: Optional[str],
        currency: Optional[str],
        policy_rules: Optional[Dict[str, Any]] = None,
        allow_internal: bool = False,
        correlation_id: Optional[str] = None,
    ) -> Tuple[str, Optional[int], Optional[int], Optional[str], FrozenSet[str], bool]:
        """Verify canonical ownership, attribution & financial context fail-closed (DEF-3A-02..04)."""
        try:
            return await self._verify_canonical_context_inner(
                ticket,
                action_type=action_type,
                order_id=order_id,
                payment_id=payment_id,
                line_id=line_id,
                quantity=quantity,
                explicit_partner_id=explicit_partner_id,
                inferred_partner_id=inferred_partner_id,
                partner_case_id=partner_case_id,
                requested_amount=requested_amount,
                currency=currency,
                policy_rules=policy_rules,
                allow_internal=allow_internal,
            )
        except (
            CanonicalContractUnavailableError,
            OwnershipMismatchError,
            PolicyViolationError,
            ConcurrencyConflictError,
        ) as exc:
            if not allow_internal or isinstance(exc, CanonicalContractUnavailableError):
                try:
                    await self._record_context_failure_alert(
                        principal,
                        ticket,
                        action_id=action_id,
                        action_type=action_type,
                        partner_id=explicit_partner_id or inferred_partner_id,
                        reason=f"{type(exc).__name__}: {exc}",
                        correlation_id=correlation_id,
                    )
                except Exception:
                    pass
            raise

    async def _verify_canonical_context_inner(
        self,
        ticket: Ticket,
        *,
        action_type: ActionType,
        order_id: Optional[str],
        payment_id: Optional[str],
        line_id: Optional[str],
        quantity: Optional[int],
        explicit_partner_id: Optional[str],
        inferred_partner_id: Optional[str],
        partner_case_id: Optional[str],
        requested_amount: Optional[str],
        currency: Optional[str],
        policy_rules: Optional[Dict[str, Any]],
        allow_internal: bool,
    ) -> Tuple[str, Optional[int], Optional[int], Optional[str], FrozenSet[str], bool]:
        norm_cur = currency.strip().upper() if currency else None
        req_minor = parse_money_to_minor(requested_amount) if requested_amount is not None else None
        snapshot: Dict[str, Any] = {
            "ticket_id": ticket.id,
            "customer_id": ticket.customer_id,
            "order_id": order_id,
            "payment_id": payment_id,
            "line_id": line_id,
            "partner_case_id": partner_case_id,
        }
        refundable_cap_minor: Optional[int] = None
        max_qty: Optional[int] = None
        affected_partners: Set[str] = set()
        touches_platform_inventory = False
        resolved_partner_id = explicit_partner_id or inferred_partner_id

        # 1. Enforce ticket entity-link containment when ticket binds specific orders/payments
        linked_orders = {
            ln.entity_id for ln in ticket.entity_links
            if ln.entity_type in {EntityType.ORDER, EntityType.ORDER_LINE} and ln.entity_id
        }
        linked_payments = {
            ln.entity_id for ln in ticket.entity_links
            if ln.entity_type == EntityType.PAYMENT and ln.entity_id
        }
        if order_id is not None and linked_orders and order_id not in linked_orders:
            raise OwnershipMismatchError("order_id is outside the authorized ticket context")
        if payment_id is not None and linked_payments and payment_id not in linked_payments:
            raise OwnershipMismatchError("payment_id is outside the authorized ticket context")

        # 2. Validate canonical customer ownership when CustomerIdentityProvider is wired
        if self.identity is not None and (
            order_id is not None
            or payment_id is not None
            or action_type in FINANCIAL_ACTION_TYPES
            or action_type in {ActionType.CANCEL, ActionType.RETURN, ActionType.REPLACEMENT, ActionType.PROVIDER_REFUND_MIRROR}
        ):
            if order_id is not None:
                if not await self.identity.verify_entity_ownership(ticket.customer_id, EntityType.ORDER, order_id):
                    raise OwnershipMismatchError("Canonical ownership verification failed for order_id")
            if payment_id is not None:
                if not await self.identity.verify_entity_ownership(ticket.customer_id, EntityType.PAYMENT, payment_id):
                    raise OwnershipMismatchError("Canonical ownership verification failed for payment_id")
            if action_type == ActionType.WALLET_CREDIT:
                if not await self.identity.verify_entity_ownership(ticket.customer_id, EntityType.ACCOUNT, ticket.customer_id):
                    raise OwnershipMismatchError("Canonical ownership verification failed for customer account")

        # 3. Validate partner_case association if referenced
        case_partner_id: Optional[str] = None
        if partner_case_id is not None:
            if self.partner_case_repo is None:
                raise CanonicalContractUnavailableError("PartnerCase repository unavailable to verify partner_case_id")
            pcase = await self.partner_case_repo.get_partner_case(partner_case_id)
            if pcase is None or pcase.ticket_id != ticket.id:
                raise EntityNotFoundError("Partner case not found on ticket")
            case_partner_id = pcase.partner_id
            if explicit_partner_id is not None and explicit_partner_id != case_partner_id:
                raise OwnershipMismatchError("Explicit partner_id conflicts with target partner_case")
            if case_partner_id is not None:
                resolved_partner_id = case_partner_id
                affected_partners.add(case_partner_id)

        # 4. Canonical Order, Lines & Historical Partner Attribution (fail-closed)
        requires_order = action_type in {
            ActionType.CANCEL,
            ActionType.RETURN,
            ActionType.REPLACEMENT,
            ActionType.PROVIDER_REFUND_MIRROR,
            ActionType.SETTLEMENT_ADJUSTMENT,
        }
        if requires_order and not order_id:
            raise ValidationError(f"{action_type.value} requires canonical order_id")

        order_data: Optional[Dict[str, Any]] = None
        if order_id is not None:
            order_data = await self.orders.get_customer_order(ticket.customer_id, order_id)
            if order_data is None:
                raise OwnershipMismatchError("Canonical customer order not found or belongs to another customer")
            if order_data.get("customer_id") and str(order_data["customer_id"]) != ticket.customer_id:
                raise OwnershipMismatchError("Order customer ownership mismatch")
            if order_data.get("stale") is True:
                raise ConcurrencyConflictError("Canonical order context is marked stale")
            max_age = (
                int(policy_rules["context_max_age_seconds"])
                if policy_rules and policy_rules.get("context_max_age_seconds") is not None
                else self.context_max_age_seconds
            )
            as_of_raw = order_data.get("context_updated_at") or order_data.get("snapshot_at")
            if max_age is not None and isinstance(as_of_raw, str):
                age_sec = (self.clock() - _parse_utc(as_of_raw)).total_seconds()
                if age_sec > max_age:
                    raise ConcurrencyConflictError("Canonical order context is stale beyond policy window")

            order_cur = str(order_data.get("currency") or "").strip().upper()
            if norm_cur and order_cur and order_cur != norm_cur:
                raise PolicyViolationError(
                    f"Currency mismatch: action currency {norm_cur} != order currency {order_cur}"
                )
            snapshot["order_remaining_refundable"] = str(order_data.get("remaining_refundable", ""))
            snapshot["order_currency"] = order_cur or norm_cur or "INR"

            raw_lines = order_data.get("lines") or []
            seen_lids: Set[str] = set()
            matched_line: Optional[Dict[str, Any]] = None
            all_line_partners: Set[str] = set()
            has_platform_line = False
            for ln in raw_lines:
                lid_val = ln.get("line_id")
                if lid_val is not None:
                    lid_str = str(lid_val)
                    if lid_str in seen_lids:
                        raise ValidationError("Duplicate order line identifiers detected in canonical order")
                    seen_lids.add(lid_str)
                    if line_id is not None and lid_str == line_id:
                        matched_line = ln
                ln_pid = ln.get("partner_id")
                inv_owner = str(ln.get("inventory_owner") or "").upper()
                if ln_pid and inv_owner != "HEALTH_TRIBE":
                    all_line_partners.add(str(ln_pid))
                elif ln_pid:
                    # HT-owned inventory distributed or fulfilled with optional partner hint
                    all_line_partners.add(str(ln_pid))
                else:
                    has_platform_line = True
                if inv_owner == "HEALTH_TRIBE" and not ln_pid:
                    has_platform_line = True

            if line_id is not None:
                if matched_line is None:
                    raise OwnershipMismatchError(f"Order line '{line_id}' does not belong to order '{order_id}'")
                max_qty = int(matched_line.get("quantity", 0))
                if max_qty <= 0 or (quantity is not None and quantity > max_qty):
                    raise PolicyViolationError(
                        f"Requested quantity {quantity} exceeds canonical line quantity {max_qty}"
                    )
                snapshot["line_quantity"] = max_qty
                ln_pid = matched_line.get("partner_id")
                inv_owner = str(matched_line.get("inventory_owner") or "").upper()
                if inv_owner == "HEALTH_TRIBE" and not ln_pid:
                    touches_platform_inventory = True
                if ln_pid:
                    ln_pid_str = str(ln_pid)
                    affected_partners.add(ln_pid_str)
                    if explicit_partner_id is not None and explicit_partner_id != ln_pid_str:
                        raise OwnershipMismatchError(
                            f"Explicit partner_id '{explicit_partner_id}' disagrees with line partner '{ln_pid_str}'"
                        )
                    if case_partner_id is not None and case_partner_id != ln_pid_str:
                        raise OwnershipMismatchError(
                            f"partner_case '{partner_case_id}' partner disagrees with line partner '{ln_pid_str}'"
                        )
                    resolved_partner_id = ln_pid_str
            else:
                if all_line_partners:
                    if explicit_partner_id is not None and explicit_partner_id not in all_line_partners:
                        raise OwnershipMismatchError(
                            f"Explicit partner_id '{explicit_partner_id}' is not associated with order '{order_id}'"
                        )
                    if len(all_line_partners) > 1 or has_platform_line:
                        # If targeted partner is explicit, check scoped partner caller rules downstream; record all canonical partners
                        if explicit_partner_id is None and case_partner_id is None:
                            affected_partners.update(all_line_partners)
                            if has_platform_line:
                                touches_platform_inventory = True
                        else:
                            # Order touches multiple partners even if caller supplied one -> platform actors may handle single-partner portion;
                            # scoped partner actors are blocked when targeting whole multi-partner order without a line_id!
                            affected_partners.update(all_line_partners)
                            if has_platform_line:
                                touches_platform_inventory = True
                    else:
                        only_pid = next(iter(all_line_partners))
                        affected_partners.add(only_pid)
                        if resolved_partner_id is None:
                            resolved_partner_id = only_pid
                elif has_platform_line or str(order_data.get("inventory_owner") or "").upper() == "HEALTH_TRIBE":
                    touches_platform_inventory = True

            # Historical partner attribution provider (preserve purchase-time partner!)
            if self.partner_registry is not None:
                attr = await self.partner_registry.get_order_partner_attribution(
                    order_id, explicit_partner_id or resolved_partner_id
                )
                if attr is not None:
                    hist_pid = attr.get("partner_id")
                    if hist_pid:
                        hist_pid_str = str(hist_pid)
                        if explicit_partner_id is not None and explicit_partner_id != hist_pid_str:
                            raise OwnershipMismatchError(
                                f"Explicit partner_id '{explicit_partner_id}' disagrees with historical purchase attribution '{hist_pid_str}'"
                            )
                        resolved_partner_id = hist_pid_str
                        affected_partners.add(hist_pid_str)
                    snapshot["historical_partner_id"] = hist_pid
                    if attr.get("fulfilment_unit_id"):
                        snapshot["fulfilment_unit_id"] = str(attr["fulfilment_unit_id"])
                elif requires_order and resolved_partner_id is None and not touches_platform_inventory:
                    raise CanonicalContractUnavailableError(
                        "Historical partner/fulfilment attribution unavailable for order"
                    )

            if order_data.get("remaining_refundable") is not None:
                rem_str = str(order_data["remaining_refundable"])
                rem_m = 0 if rem_str in {"0", "0.0", "0.00"} else parse_money_to_minor(rem_str)
                if rem_m is None:
                    raise CanonicalContractUnavailableError("Invalid authoritative order remaining_refundable")
                refundable_cap_minor = rem_m

        if resolved_partner_id and not affected_partners:
            affected_partners.add(resolved_partner_id)
        if resolved_partner_id:
            snapshot["resolved_partner_id"] = resolved_partner_id

        # 5. Authoritative Payment verification (CUSTOMER_REFUND + optional payment checks)
        if action_type == ActionType.CUSTOMER_REFUND or payment_id is not None:
            if not payment_id:
                raise ValidationError("CUSTOMER_REFUND requires payment_id")
            pay_summary = await self.gateway.payments.get_payment_summary(
                ticket.customer_id, order_id, payment_id
            )
            if pay_summary is None:
                raise OwnershipMismatchError("Canonical payment not found for customer")
            if pay_summary.get("customer_id") and str(pay_summary["customer_id"]) != ticket.customer_id:
                raise OwnershipMismatchError("Canonical payment belongs to a different customer")
            if pay_summary.get("stale") is True:
                raise ConcurrencyConflictError("Canonical payment context is stale")
            pay_order = pay_summary.get("order_id")
            if order_id is not None:
                if pay_order != order_id:
                    raise OwnershipMismatchError(
                        f"Payment '{payment_id}' is bound to order '{pay_order}', not '{order_id}'"
                    )
            elif pay_order is not None:
                raise OwnershipMismatchError(
                    f"Payment '{payment_id}' belongs to order '{pay_order}' and requires matching order_id"
                )

            pay_status = str(pay_summary.get("status") or "").strip().upper()
            if action_type == ActionType.CUSTOMER_REFUND and pay_status not in {
                "CAPTURED",
                "PARTIALLY_REFUNDED",
                "SETTLED",
            }:
                raise PolicyViolationError(
                    f"Payment '{payment_id}' in status '{pay_status or 'UNKNOWN'}' is not eligible for refund"
                )

            pay_cur = str(pay_summary.get("currency") or "").strip().upper()
            if action_type == ActionType.CUSTOMER_REFUND:
                if not pay_cur or not norm_cur or pay_cur != norm_cur:
                    raise PolicyViolationError(
                        f"Currency mismatch: requested '{norm_cur}' vs canonical payment '{pay_cur or 'UNKNOWN'}'"
                    )
            summary_rem_raw = pay_summary.get("remaining_refundable")
            if summary_rem_raw is None:
                raise CanonicalContractUnavailableError(
                    "Authoritative payment remaining_refundable unavailable"
                )
            summary_rem_str = str(summary_rem_raw)
            summary_rem_m = (
                0 if summary_rem_str in {"0", "0.0", "0.00"} else parse_money_to_minor(summary_rem_str)
            )
            if summary_rem_m is None or summary_rem_m < 0:
                raise CanonicalContractUnavailableError("Invalid authoritative payment remaining_refundable")
            if refundable_cap_minor is None or summary_rem_m < refundable_cap_minor:
                refundable_cap_minor = summary_rem_m
            snapshot["payment_summary_remaining"] = summary_rem_str
            snapshot["payment_currency"] = pay_cur or norm_cur or "INR"
            snapshot["payment_status"] = pay_status

            if order_id is not None:
                bal = await self.gateway.payments.check_refundable_balance(
                    order_id, requested_amount or "0.01", norm_cur or pay_cur or "INR"
                )
                if not bal or bal.get("remaining_refundable") is None:
                    raise CanonicalContractUnavailableError(
                        "Payment balance check returned missing remaining_refundable"
                    )
                bal_cur = str(bal.get("currency") or "").strip().upper()
                if norm_cur and bal_cur and bal_cur != norm_cur:
                    raise PolicyViolationError(
                        f"Currency mismatch: requested '{norm_cur}' vs balance check '{bal_cur}'"
                    )
                bal_str = str(bal["remaining_refundable"])
                bal_m = 0 if bal_str in {"0", "0.0", "0.00"} else parse_money_to_minor(bal_str)
                if bal_m is None or bal_m < 0:
                    raise CanonicalContractUnavailableError("Invalid refundable balance returned")
                if refundable_cap_minor is None or bal_m < refundable_cap_minor:
                    refundable_cap_minor = bal_m
                snapshot["payment_remaining_refundable"] = bal_str

            if action_type == ActionType.CUSTOMER_REFUND and req_minor is not None:
                if refundable_cap_minor is None:
                    raise CanonicalContractUnavailableError("Authoritative refundable cap unavailable")
                if req_minor > refundable_cap_minor:
                    raise PolicyViolationError(
                        f"Requested refund {requested_amount} exceeds canonical remaining refundable amount"
                    )

        # 6. Authoritative Wallet / Reward verification (WALLET_CREDIT)
        if action_type == ActionType.WALLET_CREDIT:
            wal = await self.gateway.rewards.get_wallet_summary(ticket.customer_id)
            if not wal or wal.get("exists") is False:
                raise OwnershipMismatchError("Canonical customer wallet not found")
            if wal.get("active") is False or wal.get("eligible") is False:
                raise PolicyViolationError("Customer wallet is ineligible for credit adjustment")
            wal_cur = str(wal.get("currency") or "").strip().upper()
            if not wal_cur or (norm_cur and wal_cur != norm_cur):
                raise PolicyViolationError(
                    f"Currency mismatch: WALLET_CREDIT uses '{norm_cur}', wallet uses '{wal_cur or 'UNKNOWN'}'"
                )
            for link in ticket.entity_links:
                if link.entity_type == EntityType.REWARD_TX and link.entity_id:
                    rtx = await self.gateway.rewards.get_reward_transaction(
                        ticket.customer_id, link.entity_id
                    )
                    if rtx is None:
                        raise OwnershipMismatchError(
                            f"Linked reward transaction '{link.entity_id}' does not belong to customer"
                        )
                    snapshot["reward_tx_id"] = link.entity_id
            snapshot["wallet_balance"] = str(wal.get("balance", "0.00"))
            snapshot["wallet_currency"] = wal_cur
            snapshot["wallet_eligible"] = bool(wal.get("eligible", True))

        return (
            canonical_json_hash(snapshot),
            refundable_cap_minor,
            max_qty,
            resolved_partner_id,
            frozenset(affected_partners),
            touches_platform_inventory,
        )

    async def propose_action(
        self,
        principal: Optional[SupportPrincipal],
        *,
        ticket_id: str,
        action_type: Any,
        command_key: str,
        reason: str,
        partner_case_id: Optional[str] = None,
        order_id: Optional[str] = None,
        line_id: Optional[str] = None,
        quantity: Optional[int] = None,
        payment_id: Optional[str] = None,
        partner_id: Optional[str] = None,
        amount: Optional[str] = None,
        currency: Optional[str] = None,
        restock: bool = False,
        expected_context_snapshot_hash: Optional[str] = None,
        allow_internal: bool = False,
        lease_guard: Optional[Tuple[str, int]] = None,
        correlation_id: Optional[str] = None,
    ) -> ResolutionAction:
        if not allow_internal or principal is None:
            verified = self._require_internal_agent_or_system(principal)
        else:
            verified = principal

        act_enum = action_type if isinstance(action_type, ActionType) else ActionType(str(action_type))
        if not command_key or not command_key.strip():
            raise ValidationError("command_key is required")

        ticket = await self.ticket_repo.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError("Ticket not found")
        if not allow_internal:
            await self._assert_participant_scope_for_ticket(
                verified,
                ticket,
                forbid_financial_authority=(act_enum in FINANCIAL_ACTION_TYPES),
            )
            self._assert_ticket_partner_scope(verified, ticket, partner_id)

        # Infer missing links from ticket entity_links only when unambiguous
        resolved_order_id = order_id
        inferred_partner_id = partner_id
        if resolved_order_id is None:
            order_links = [
                ln for ln in ticket.entity_links
                if ln.entity_id and ln.entity_type.value in {"ORDER", "ORDER_LINE"}
            ]
            if order_links:
                resolved_order_id = order_links[0].entity_id
                if inferred_partner_id is None:
                    distinct_link_pids = {ln.partner_id for ln in order_links if ln.partner_id}
                    if len(distinct_link_pids) == 1:
                        inferred_partner_id = next(iter(distinct_link_pids))
        if inferred_partner_id is None and partner_case_id is not None and self.partner_case_repo is not None:
            pcase = await self.partner_case_repo.get_partner_case(partner_case_id)
            if pcase is None or pcase.ticket_id != ticket.id:
                raise EntityNotFoundError("Partner case not found on ticket")
            inferred_partner_id = pcase.partner_id

        amount_minor = parse_money_to_minor(amount) if amount is not None else None
        norm_amount = format_minor_to_money(amount_minor) if amount_minor is not None else None
        norm_currency = currency.strip().upper() if currency is not None else None
        if (norm_amount is None) != (norm_currency is None):
            raise ValidationError("amount and currency must be supplied together")

        if act_enum == ActionType.CUSTOMER_REFUND and (amount_minor is None or not payment_id):
            raise ValidationError("CUSTOMER_REFUND requires payment_id, amount, and currency")
        if act_enum == ActionType.WALLET_CREDIT and amount_minor is None:
            raise ValidationError("WALLET_CREDIT requires amount and currency")

        # 3 & 4. Resolve canonical target entities, historical partner & fulfilment attribution fail-closed (DEF-3A-02..04)
        (
            ctx_hash,
            ref_cap_minor,
            max_qty,
            resolved_partner_id,
            affected_partners,
            touches_platform_inventory,
        ) = await self._verify_canonical_action_context(
            verified,
            ticket,
            action_id=None,
            action_type=act_enum,
            order_id=resolved_order_id,
            payment_id=payment_id,
            line_id=line_id,
            quantity=quantity,
            explicit_partner_id=partner_id,
            inferred_partner_id=inferred_partner_id,
            partner_case_id=partner_case_id,
            requested_amount=norm_amount,
            currency=norm_currency,
            allow_internal=allow_internal,
            correlation_id=correlation_id,
        )

        # 5. Re-validate actor permissions AFTER final target & partner attribution (DEF-3A-04)
        if not allow_internal:
            self._assert_ticket_partner_scope(
                verified,
                ticket,
                resolved_partner_id,
                affected_partners=affected_partners,
                touches_platform_inventory=touches_platform_inventory,
            )
            await self._assert_live_actor_role(
                verified,
                partner_id=resolved_partner_id,
                affected_partners=affected_partners,
                ticket=ticket,
            )

        if act_enum == ActionType.SETTLEMENT_ADJUSTMENT and (not resolved_partner_id or not resolved_order_id or amount_minor is None):
            raise ValidationError("SETTLEMENT_ADJUSTMENT requires partner_id, order_id, amount, and currency")
        if expected_context_snapshot_hash is not None and expected_context_snapshot_hash != ctx_hash:
            raise ConcurrencyConflictError("Live order/payment context drifted; reload before proposing")

        # 6. Resolve policy rules against canonical resolved_partner_id
        resolved_pol = await self.repo.resolve_effective_policy_version(
            category_id=ticket.category_id,
            domain_category=ticket.domain_category.value,
            partner_id=resolved_partner_id,
        )
        policy_ver_id = ticket.policy_version_id
        rules: Dict[str, Any] = {}
        if resolved_pol is not None:
            _pol, pol_ver_ref = resolved_pol
            policy_ver_id = pol_ver_ref.policy_version_id
            rules = dict(pol_ver_ref.rules)
        else:
            existing_ver = await self.repo.get_policy_version(ticket.policy_version_id)
            if existing_ver is not None:
                rules = dict(existing_ver.rules)

        if rules.get("context_max_age_seconds") is not None and resolved_order_id is not None:
            await self._verify_canonical_action_context(
                verified,
                ticket,
                action_id=None,
                action_type=act_enum,
                order_id=resolved_order_id,
                payment_id=payment_id,
                line_id=line_id,
                quantity=quantity,
                explicit_partner_id=partner_id,
                inferred_partner_id=inferred_partner_id,
                partner_case_id=partner_case_id,
                requested_amount=norm_amount,
                currency=norm_currency,
                policy_rules=rules,
                allow_internal=allow_internal,
                correlation_id=correlation_id,
            )

        permitted = rules.get("permitted_actions")
        if isinstance(permitted, list) and permitted and act_enum.value not in permitted:
            raise PolicyViolationError(
                f"Action '{act_enum.value}' is not permitted by policy version '{policy_ver_id}'"
            )

        if amount_minor is not None and rules.get("max_refund_amount") is not None:
            max_cap = parse_money_to_minor(str(rules["max_refund_amount"])) or 0
            if amount_minor > max_cap:
                raise PolicyViolationError(
                    f"Requested amount {norm_amount} exceeds policy cap {rules['max_refund_amount']}"
                )

        if act_enum in FINANCIAL_ACTION_TYPES and verified.role == SupportRole.INTERNAL_SERVICE:
            # Automation/system services may only PROPOSE requiring maker-checker approval
            maker_checker_req = True
        else:
            maker_checker_req = bool(rules.get("maker_checker_required", True))

        auto_cap_minor = (
            parse_money_to_minor(str(rules["auto_approve_max_amount"]))
            if rules.get("auto_approve_max_amount") is not None
            else 0
        ) or 0

        if act_enum in {ActionType.PARTNER_REMINDER, ActionType.MANUAL_REVIEW}:
            appr_state = ApprovalState.NOT_REQUIRED
        elif act_enum in FINANCIAL_ACTION_TYPES or act_enum in {
            ActionType.CANCEL,
            ActionType.RETURN,
            ActionType.REPLACEMENT,
            ActionType.PROVIDER_REFUND_MIRROR,
        }:
            if (
                not maker_checker_req
                and (amount_minor is None or amount_minor <= auto_cap_minor)
                and verified.role != SupportRole.INTERNAL_SERVICE
            ):
                appr_state = ApprovalState.NOT_REQUIRED
            else:
                appr_state = ApprovalState.PENDING
        else:
            appr_state = ApprovalState.PENDING

        now_dt = self.clock()
        now_str = _format_utc(now_dt)
        ttl_sec = int(rules.get("approval_ttl_seconds", 86400))
        expires_at = _format_utc(now_dt + timedelta(seconds=ttl_sec)) if appr_state == ApprovalState.PENDING else None

        payload_dict: Dict[str, Any] = {
            "ticket_id": ticket.id,
            "partner_case_id": partner_case_id,
            "policy_version_id": policy_ver_id,
            "action_type": act_enum.value,
            "order_id": resolved_order_id,
            "line_id": line_id,
            "quantity": quantity,
            "payment_id": payment_id,
            "partner_id": resolved_partner_id,
            "amount": norm_amount,
            "currency": norm_currency,
            "restock": restock,
            "reason": reason.strip(),
            "context_snapshot_hash": ctx_hash,
        }
        payload_hash = canonical_json_hash(payload_dict)
        authority = self.gateway.resolve_authority(act_enum)
        action_id = f"act_{uuid.uuid4().hex[:14]}"
        corr = correlation_id or uuid.uuid4().hex

        action_obj = ResolutionAction(
            id=action_id,
            ticket_id=ticket.id,
            partner_case_id=partner_case_id,
            policy_version_id=policy_ver_id,
            action_type=act_enum,
            approval_state=appr_state,
            execution_state=ExecutionState.PROPOSED,
            financial_state=(
                FinancialState.PENDING if act_enum in FINANCIAL_ACTION_TYPES else FinancialState.NONE
            ),
            partner_recovery_state=(
                PartnerRecoveryState.PENDING_SETTLEMENT
                if act_enum == ActionType.SETTLEMENT_ADJUSTMENT
                else PartnerRecoveryState.NOT_APPLICABLE
            ),
            financial_authority=authority,
            order_id=resolved_order_id,
            line_id=line_id,
            quantity=quantity,
            payment_id=payment_id,
            partner_id=resolved_partner_id,
            amount=norm_amount,
            amount_minor=amount_minor,
            currency=norm_currency,
            command_key=command_key.strip(),
            canonical_action_id=None,
            operation_id=None,
            external_ref=None,
            context_snapshot_hash=ctx_hash,
            payload=payload_dict,
            payload_hash=payload_hash,
            proposed_by=verified.actor_id,
            expires_at=expires_at,
            last_error_code=None,
            last_error=None,
            row_version=1,
            created_at=now_str,
            updated_at=now_str,
        )
        created, _is_new = await self.repo.create_resolution_action(
            action_obj,
            refundable_cap_minor=ref_cap_minor,
            max_order_quantity=max_qty,
            audit_entry=build_audit_entry(
                principal=verified,
                action="RESOLUTION_ACTION_PROPOSED",
                entity_type="RESOLUTION_ACTION",
                entity_id=action_obj.id,
                ticket_id=ticket.id,
                partner_id=resolved_partner_id,
                correlation_id=corr,
                diff={
                    "action_type": act_enum.value,
                    "approval_state": appr_state.value,
                    "amount": norm_amount,
                    "currency": norm_currency,
                    "payload_hash": payload_hash,
                },
            ),
            outbox_payload={
                "id": str(uuid.uuid4()),
                "aggregate_type": "RESOLUTION_ACTION",
                "aggregate_id": action_obj.id,
                "event_type": "RESOLUTION_ACTION_PROPOSED",
                "dedupe_key": f"RES_PROPOSE:{action_obj.command_key}",
                "correlation_id": corr,
                "created_at": now_str,
                "payload": {
                    "action_id": action_obj.id,
                    "ticket_id": ticket.id,
                    "action_type": act_enum.value,
                    "approval_state": appr_state.value,
                    "amount": norm_amount,
                    "currency": norm_currency,
                    "occurred_at": now_str,
                },
            },
            lease_guard=lease_guard,
        )
        return created

    async def list_ticket_actions(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
    ) -> List[Tuple[ResolutionAction, List[ActionApproval]]]:
        verified = self._require_internal_agent_or_system(principal)
        ticket = await self.ticket_repo.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError("Ticket not found")
        await self._assert_participant_scope_for_ticket(verified, ticket)
        self._assert_ticket_partner_scope(verified, ticket)
        await self._assert_live_actor_role(verified, ticket=ticket)
        rows = await self.repo.list_ticket_actions(ticket_id)
        if verified.partner_ids:
            return [
                (act, apprs)
                for act, apprs in rows
                if act.partner_id is not None and act.partner_id in verified.partner_ids
            ]
        return rows

    async def list_pending_approvals(
        self,
        principal: Optional[SupportPrincipal],
        *,
        limit: int = 100,
    ) -> List[ResolutionAction]:
        verified = self._require_internal_agent_or_system(principal)
        if verified.role not in APPROVER_ROLES:
            raise AuthorizationDeniedError("Approver role required")
        await self._assert_live_actor_role(verified)
        p_filter = next(iter(verified.partner_ids)) if len(verified.partner_ids) == 1 else None
        rows = await self.repo.list_pending_approvals(
            exclude_proposer_id=verified.actor_id,
            partner_id=p_filter,
            limit=limit,
        )
        if len(verified.partner_ids) > 1:
            rows = [r for r in rows if r.partner_id in verified.partner_ids]
        if "PARTICIPANT_SCOPED" in verified.team_scopes:
            filtered: List[ResolutionAction] = []
            for r in rows:
                if r.action_type in FINANCIAL_ACTION_TYPES:
                    continue
                tk = await self.ticket_repo.get_ticket(r.ticket_id)
                if tk is None:
                    continue
                try:
                    await self._assert_participant_scope_for_ticket(verified, tk)
                    filtered.append(r)
                except AuthorizationDeniedError:
                    continue
            rows = filtered
        return rows

    async def approve_or_reject_action(
        self,
        principal: Optional[SupportPrincipal],
        action_id: str,
        *,
        decision: ApprovalDecision,
        expected_row_version: int,
        expected_payload_hash: str,
        remarks: Optional[str] = None,
        correlation_id: Optional[str] = None,
    ) -> Tuple[ResolutionAction, ActionApproval]:
        verified = self._require_internal_agent_or_system(principal)
        if verified.role not in APPROVER_ROLES:
            raise AuthorizationDeniedError("Role not authorized to approve or reject resolution actions")

        action = await self.repo.get_resolution_action(action_id)
        if action is None:
            raise EntityNotFoundError("Resolution action not found")
        ticket = await self.ticket_repo.get_ticket(action.ticket_id)
        if ticket is None:
            raise EntityNotFoundError("Ticket not found")
        await self._assert_participant_scope_for_ticket(
            verified,
            ticket,
            forbid_financial_authority=(action.action_type in FINANCIAL_ACTION_TYPES),
        )
        self._assert_ticket_partner_scope(verified, ticket, action.partner_id)
        await self._assert_live_actor_role(verified, partner_id=action.partner_id, ticket=ticket)

        if action.action_type in FINANCIAL_ACTION_TYPES and verified.role not in FINANCIAL_APPROVER_ROLES:
            raise AuthorizationDeniedError(
                f"Financial action '{action.action_type.value}' requires FINANCE_ADMIN or SUPER_ADMIN approval"
            )
        if action.row_version != expected_row_version:
            raise ConcurrencyConflictError("Resolution action row_version mismatch")
        if action.approval_state != ApprovalState.PENDING:
            raise ConcurrencyConflictError(f"Action approval_state is already {action.approval_state.value}")
        if action.proposed_by == verified.actor_id:
            raise PolicyViolationError("Maker-checker violation: proposer cannot review own action")
        if action.payload_hash != expected_payload_hash:
            raise ConcurrencyConflictError("Action payload_hash mismatch; reload action before deciding")

        now_dt = self.clock()
        now_str = _format_utc(now_dt)
        corr = correlation_id or uuid.uuid4().hex

        if decision == ApprovalDecision.APPROVED:
            if action.expires_at is not None and now_dt > _parse_utc(action.expires_at):
                await self.repo.invalidate_action(
                    action.id,
                    expected_row_version=action.row_version,
                    reason_code="APPROVAL_EXPIRED",
                    reason="Action approval window expired before decision",
                    updated_at=now_str,
                    audit_entry=build_audit_entry(
                        principal=verified,
                        action="RESOLUTION_ACTION_INVALIDATED",
                        entity_type="RESOLUTION_ACTION",
                        entity_id=action.id,
                        ticket_id=ticket.id,
                        partner_id=action.partner_id,
                        correlation_id=corr,
                        diff={"reason": "APPROVAL_EXPIRED"},
                    ),
                    outbox_payload={
                        "id": str(uuid.uuid4()),
                        "aggregate_type": "RESOLUTION_ACTION",
                        "aggregate_id": action.id,
                        "event_type": "RESOLUTION_ACTION_INVALIDATED",
                        "dedupe_key": f"RES_INV:{action.id}:{action.row_version}",
                        "correlation_id": corr,
                        "created_at": now_str,
                        "payload": {"action_id": action.id, "ticket_id": ticket.id, "reason": "APPROVAL_EXPIRED"},
                    },
                )
                raise ConcurrencyConflictError("Action expired and was invalidated")

            pol_ref = await self.repo.get_policy_version(action.policy_version_id)
            (
                live_ctx_hash,
                _,
                _,
                _,
                affected_partners,
                touches_platform_inventory,
            ) = await self._verify_canonical_action_context(
                verified,
                ticket,
                action_id=action.id,
                action_type=action.action_type,
                order_id=action.order_id,
                payment_id=action.payment_id,
                line_id=action.line_id,
                quantity=action.quantity,
                explicit_partner_id=action.partner_id,
                inferred_partner_id=action.partner_id,
                partner_case_id=action.partner_case_id,
                requested_amount=action.amount,
                currency=action.currency,
                policy_rules=pol_ref.rules if pol_ref is not None else None,
                correlation_id=corr,
            )
            self._assert_ticket_partner_scope(
                verified,
                ticket,
                action.partner_id,
                affected_partners=affected_partners,
                touches_platform_inventory=touches_platform_inventory,
            )
            if live_ctx_hash != action.context_snapshot_hash:
                await self.repo.invalidate_action(
                    action.id,
                    expected_row_version=action.row_version,
                    reason_code="CONTEXT_DRIFT",
                    reason="Order or payment context changed after action proposal",
                    updated_at=now_str,
                    audit_entry=build_audit_entry(
                        principal=verified,
                        action="RESOLUTION_ACTION_INVALIDATED",
                        entity_type="RESOLUTION_ACTION",
                        entity_id=action.id,
                        ticket_id=ticket.id,
                        partner_id=action.partner_id,
                        correlation_id=corr,
                        diff={"reason": "CONTEXT_DRIFT"},
                    ),
                    outbox_payload={
                        "id": str(uuid.uuid4()),
                        "aggregate_type": "RESOLUTION_ACTION",
                        "aggregate_id": action.id,
                        "event_type": "RESOLUTION_ACTION_INVALIDATED",
                        "dedupe_key": f"RES_INV:{action.id}:{action.row_version}",
                        "correlation_id": corr,
                        "created_at": now_str,
                        "payload": {"action_id": action.id, "ticket_id": ticket.id, "reason": "CONTEXT_DRIFT"},
                    },
                )
                raise ConcurrencyConflictError("Order/payment context drifted; stale proposal invalidated")

            if self.approval_bridge is not None:
                await self.approval_bridge.record_canonical_approval(
                    command_key=action.command_key,
                    action_id=action.id,
                    action_type=action.action_type.value,
                    ticket_id=ticket.id,
                    order_id=action.order_id,
                    partner_id=action.partner_id,
                    amount=action.amount,
                    currency=action.currency,
                    payload_hash=action.payload_hash,
                    reviewer_id=verified.actor_id,
                )

        new_appr = ApprovalState.APPROVED.value if decision == ApprovalDecision.APPROVED else ApprovalState.REJECTED.value
        new_exec = ExecutionState.CANCELLED.value if decision == ApprovalDecision.REJECTED else None
        appr_rec = ActionApproval(
            id=f"appr_{uuid.uuid4().hex[:14]}",
            action_id=action.id,
            reviewer_id=verified.actor_id,
            reviewer_role=verified.role.value,
            decision=decision,
            payload_hash=action.payload_hash,
            context_snapshot_hash=action.context_snapshot_hash,
            policy_version_id=action.policy_version_id,
            remarks=remarks,
            decided_at=now_str,
        )
        return await self.repo.record_approval_decision(
            action.id,
            expected_row_version=expected_row_version,
            expected_payload_hash=expected_payload_hash,
            approval=appr_rec,
            new_approval_state=new_appr,
            new_execution_state=new_exec,
            audit_entry=build_audit_entry(
                principal=verified,
                action=f"RESOLUTION_ACTION_{decision.value}",
                entity_type="RESOLUTION_ACTION",
                entity_id=action.id,
                ticket_id=ticket.id,
                partner_id=action.partner_id,
                correlation_id=corr,
                diff={"decision": decision.value, "payload_hash": action.payload_hash, "remarks": remarks},
            ),
            outbox_payload={
                "id": str(uuid.uuid4()),
                "aggregate_type": "RESOLUTION_ACTION",
                "aggregate_id": action.id,
                "event_type": f"RESOLUTION_ACTION_{decision.value}",
                "dedupe_key": f"RES_DEC:{action.id}:{expected_row_version}",
                "correlation_id": corr,
                "created_at": now_str,
                "payload": {
                    "action_id": action.id,
                    "ticket_id": ticket.id,
                    "decision": decision.value,
                    "reviewer_id": verified.actor_id,
                    "occurred_at": now_str,
                },
            },
        )

    async def execute_action(
        self,
        principal: Optional[SupportPrincipal],
        action_id: str,
        *,
        expected_row_version: int,
        correlation_id: Optional[str] = None,
    ) -> ResolutionAction:
        verified = self._require_internal_agent_or_system(principal)
        if verified.role not in EXECUTOR_ROLES:
            raise AuthorizationDeniedError("Executor role required")
        action = await self.repo.get_resolution_action(action_id)
        if action is None:
            raise EntityNotFoundError("Resolution action not found")
        if action.action_type in FINANCIAL_ACTION_TYPES and verified.role not in FINANCIAL_APPROVER_ROLES and verified.role != SupportRole.INTERNAL_SERVICE:
            raise AuthorizationDeniedError("Financial execution requires FINANCE_ADMIN or SUPER_ADMIN")

        ticket = await self.ticket_repo.get_ticket(action.ticket_id)
        if ticket is None:
            raise EntityNotFoundError("Ticket not found")
        await self._assert_participant_scope_for_ticket(
            verified,
            ticket,
            forbid_financial_authority=(action.action_type in FINANCIAL_ACTION_TYPES),
        )
        self._assert_ticket_partner_scope(verified, ticket, action.partner_id)
        await self._assert_live_actor_role(verified, partner_id=action.partner_id, ticket=ticket)

        if action.row_version != expected_row_version:
            raise ConcurrencyConflictError("Resolution action row_version mismatch")
        if action.execution_state in {
            ExecutionState.DISPATCHING,
            ExecutionState.SUBMITTED,
            ExecutionState.UNCERTAIN,
            ExecutionState.SUCCEEDED,
            ExecutionState.CANCELLED,
        }:
            raise ConcurrencyConflictError(
                f"Action in '{action.execution_state.value}' cannot be blindly re-dispatched; reconcile instead"
            )
        if action.approval_state not in {ApprovalState.APPROVED, ApprovalState.NOT_REQUIRED}:
            raise PolicyViolationError(
                f"Cannot execute action in approval_state '{action.approval_state.value}'"
            )

        if self.approval_bridge is not None and action.approval_state == ApprovalState.APPROVED:
            ok = await self.approval_bridge.verify_approval_integrity(
                command_key=action.command_key, payload_hash=action.payload_hash
            )
            if not ok:
                raise PolicyViolationError("Canonical approval integrity verification failed")

        now_dt = self.clock()
        now_str = _format_utc(now_dt)
        corr = correlation_id or uuid.uuid4().hex

        if action.expires_at is not None and now_dt > _parse_utc(action.expires_at):
            await self.repo.invalidate_action(
                action.id,
                expected_row_version=expected_row_version,
                reason_code="APPROVAL_EXPIRED",
                reason="Approval expired prior to execution",
                updated_at=now_str,
                audit_entry=build_audit_entry(
                    principal=verified,
                    action="RESOLUTION_ACTION_INVALIDATED",
                    entity_type="RESOLUTION_ACTION",
                    entity_id=action.id,
                    ticket_id=ticket.id,
                    partner_id=action.partner_id,
                    correlation_id=corr,
                    diff={"reason": "APPROVAL_EXPIRED"},
                ),
                outbox_payload={
                    "id": str(uuid.uuid4()),
                    "aggregate_type": "RESOLUTION_ACTION",
                    "aggregate_id": action.id,
                    "event_type": "RESOLUTION_ACTION_INVALIDATED",
                    "dedupe_key": f"RES_INV:{action.id}:{expected_row_version}",
                    "correlation_id": corr,
                    "created_at": now_str,
                    "payload": {"action_id": action.id, "ticket_id": ticket.id, "reason": "APPROVAL_EXPIRED"},
                },
            )
            raise ConcurrencyConflictError("Action approval expired prior to execution")

        pol_ref = await self.repo.get_policy_version(action.policy_version_id)
        (
            live_ctx,
            ref_cap_minor,
            max_qty,
            _,
            affected_partners,
            touches_platform_inventory,
        ) = await self._verify_canonical_action_context(
            verified,
            ticket,
            action_id=action.id,
            action_type=action.action_type,
            order_id=action.order_id,
            payment_id=action.payment_id,
            line_id=action.line_id,
            quantity=action.quantity,
            explicit_partner_id=action.partner_id,
            inferred_partner_id=action.partner_id,
            partner_case_id=action.partner_case_id,
            requested_amount=action.amount,
            currency=action.currency,
            policy_rules=pol_ref.rules if pol_ref is not None else None,
            correlation_id=corr,
        )
        self._assert_ticket_partner_scope(
            verified,
            ticket,
            action.partner_id,
            affected_partners=affected_partners,
            touches_platform_inventory=touches_platform_inventory,
        )
        if live_ctx != action.context_snapshot_hash:
            await self.repo.invalidate_action(
                action.id,
                expected_row_version=expected_row_version,
                reason_code="CONTEXT_DRIFT",
                reason="Order or payment context changed prior to execution",
                updated_at=now_str,
                audit_entry=build_audit_entry(
                    principal=verified,
                    action="RESOLUTION_ACTION_INVALIDATED",
                    entity_type="RESOLUTION_ACTION",
                    entity_id=action.id,
                    ticket_id=ticket.id,
                    partner_id=action.partner_id,
                    correlation_id=corr,
                    diff={"reason": "CONTEXT_DRIFT"},
                ),
                outbox_payload={
                    "id": str(uuid.uuid4()),
                    "aggregate_type": "RESOLUTION_ACTION",
                    "aggregate_id": action.id,
                    "event_type": "RESOLUTION_ACTION_INVALIDATED",
                    "dedupe_key": f"RES_INV:{action.id}:{expected_row_version}",
                    "correlation_id": corr,
                    "created_at": now_str,
                    "payload": {"action_id": action.id, "ticket_id": ticket.id, "reason": "CONTEXT_DRIFT"},
                },
            )
            raise ConcurrencyConflictError("Context changed prior to execution; action invalidated")

        claimed = await self.repo.claim_action_dispatch(
            action.id,
            expected_row_version=expected_row_version,
            expected_payload_hash=action.payload_hash,
            refundable_cap_minor=ref_cap_minor,
            max_order_quantity=max_qty,
            updated_at=now_str,
            audit_entry=build_audit_entry(
                principal=verified,
                action="RESOLUTION_ACTION_DISPATCHING",
                entity_type="RESOLUTION_ACTION",
                entity_id=action.id,
                ticket_id=ticket.id,
                partner_id=action.partner_id,
                correlation_id=corr,
                diff={"command_key": action.command_key},
            ),
        )

        cmd_res = await self.gateway.execute(
            claimed,
            customer_id=ticket.customer_id,
            actor_id=verified.actor_id,
        )
        if self._post_external_hook is not None:
            self._post_external_hook(claimed)

        fin_time = _format_utc(self.clock())
        out_ev = {
            ExecutionState.SUCCEEDED: (
                "REFUND_COMPLETED"
                if claimed.action_type == ActionType.CUSTOMER_REFUND
                else (
                    "CANCELLATION_CONFIRMED"
                    if claimed.action_type == ActionType.CANCEL
                    else "RESOLUTION_ACTION_SUCCEEDED"
                )
            ),
            ExecutionState.SUBMITTED: (
                "CANCELLATION_SUBMITTED"
                if claimed.action_type == ActionType.CANCEL
                else "RESOLUTION_ACTION_SUBMITTED"
            ),
            ExecutionState.UNCERTAIN: "RESOLUTION_ACTION_UNCERTAIN",
            ExecutionState.FAILED: "RESOLUTION_ACTION_FAILED",
        }.get(cmd_res.execution_state, "RESOLUTION_ACTION_UPDATED")

        return await self.repo.complete_action_dispatch(
            claimed.id,
            expected_row_version=claimed.row_version,
            execution_state=cmd_res.execution_state.value,
            financial_state=cmd_res.financial_state.value,
            partner_recovery_state=cmd_res.partner_recovery_state.value,
            canonical_action_id=cmd_res.canonical_action_id,
            operation_id=cmd_res.operation_id,
            external_ref=cmd_res.external_ref,
            last_error_code=cmd_res.error_code,
            last_error=cmd_res.error_message,
            updated_at=fin_time,
            audit_entry=build_audit_entry(
                principal=verified,
                action=out_ev,
                entity_type="RESOLUTION_ACTION",
                entity_id=claimed.id,
                ticket_id=ticket.id,
                partner_id=claimed.partner_id,
                correlation_id=corr,
                diff={
                    "execution_state": cmd_res.execution_state.value,
                    "financial_state": cmd_res.financial_state.value,
                    "external_ref": cmd_res.external_ref,
                    "error_code": cmd_res.error_code,
                },
            ),
            outbox_payload={
                "id": str(uuid.uuid4()),
                "aggregate_type": "RESOLUTION_ACTION",
                "aggregate_id": claimed.id,
                "event_type": out_ev,
                "dedupe_key": f"RES_EXEC:{claimed.id}:{claimed.row_version}:{cmd_res.execution_state.value}",
                "correlation_id": corr,
                "created_at": fin_time,
                "payload": {
                    "action_id": claimed.id,
                    "ticket_id": ticket.id,
                    "action_type": claimed.action_type.value,
                    "execution_state": cmd_res.execution_state.value,
                    "financial_state": cmd_res.financial_state.value,
                    "amount": claimed.amount,
                    "currency": claimed.currency,
                    "external_ref": cmd_res.external_ref,
                    "occurred_at": fin_time,
                },
            },
        )

    async def reconcile_action(
        self,
        principal: Optional[SupportPrincipal],
        action_id: str,
        *,
        correlation_id: Optional[str] = None,
    ) -> ResolutionAction:
        verified = self._require_internal_agent_or_system(principal)
        if verified.role not in {
            SupportRole.OPERATIONS_ADMIN,
            SupportRole.FINANCE_ADMIN,
            SupportRole.TECHNICAL_ADMIN,
            SupportRole.SUPER_ADMIN,
            SupportRole.INTERNAL_SERVICE,
        }:
            raise AuthorizationDeniedError("Not authorized to reconcile resolution actions")
        action = await self.repo.get_resolution_action(action_id)
        if action is None:
            raise EntityNotFoundError("Resolution action not found")
        ticket = await self.ticket_repo.get_ticket(action.ticket_id)
        if ticket is None:
            raise EntityNotFoundError("Ticket not found")
        await self._assert_participant_scope_for_ticket(
            verified,
            ticket,
            forbid_financial_authority=(action.action_type in FINANCIAL_ACTION_TYPES),
        )
        self._assert_ticket_partner_scope(verified, ticket, action.partner_id)
        await self._assert_live_actor_role(verified, partner_id=action.partner_id, ticket=ticket)
        if action.execution_state not in {
            ExecutionState.DISPATCHING,
            ExecutionState.SUBMITTED,
            ExecutionState.UNCERTAIN,
        }:
            raise ConcurrencyConflictError(
                f"Only DISPATCHING, SUBMITTED, or UNCERTAIN actions can be reconciled (current: {action.execution_state.value})"
            )

        rec = await self.gateway.reconcile(action)
        now_str = _format_utc(self.clock())
        corr = correlation_id or uuid.uuid4().hex
        return await self.repo.complete_action_dispatch(
            action.id,
            expected_row_version=action.row_version,
            execution_state=rec.execution_state.value,
            financial_state=rec.financial_state.value,
            partner_recovery_state=rec.partner_recovery_state.value,
            external_ref=rec.external_ref,
            operation_id=rec.operation_id,
            last_error_code=rec.error_code,
            last_error=rec.error_message,
            updated_at=now_str,
            audit_entry=build_audit_entry(
                principal=verified,
                action="RESOLUTION_ACTION_RECONCILED",
                entity_type="RESOLUTION_ACTION",
                entity_id=action.id,
                ticket_id=ticket.id,
                partner_id=action.partner_id,
                correlation_id=corr,
                diff={
                    "execution_state": rec.execution_state.value,
                    "financial_state": rec.financial_state.value,
                    "external_ref": rec.external_ref,
                },
            ),
            outbox_payload={
                "id": str(uuid.uuid4()),
                "aggregate_type": "RESOLUTION_ACTION",
                "aggregate_id": action.id,
                "event_type": "RESOLUTION_ACTION_RECONCILED",
                "dedupe_key": f"RES_REC:{action.id}:{action.row_version}:{rec.execution_state.value}",
                "correlation_id": corr,
                "created_at": now_str,
                "payload": {
                    "action_id": action.id,
                    "ticket_id": ticket.id,
                    "execution_state": rec.execution_state.value,
                    "financial_state": rec.financial_state.value,
                    "external_ref": rec.external_ref,
                    "occurred_at": now_str,
                },
            },
        )

    async def update_partner_recovery(
        self,
        principal: Optional[SupportPrincipal],
        action_id: str,
        *,
        expected_row_version: int,
        partner_recovery_state: PartnerRecoveryState,
        note: Optional[str] = None,
        correlation_id: Optional[str] = None,
    ) -> ResolutionAction:
        verified = self._require_internal_agent_or_system(principal)
        if verified.role not in FINANCIAL_APPROVER_ROLES:
            raise AuthorizationDeniedError("Only FINANCE_ADMIN or SUPER_ADMIN can manage partner financial recovery")
        action = await self.repo.get_resolution_action(action_id)
        if action is None:
            raise EntityNotFoundError("Resolution action not found")
        if not action.partner_id:
            raise PolicyViolationError("Action has no associated partner for settlement recovery")
        ticket = await self.ticket_repo.get_ticket(action.ticket_id)
        if ticket is None:
            raise EntityNotFoundError("Ticket not found")
        await self._assert_participant_scope_for_ticket(
            verified, ticket, forbid_financial_authority=True
        )
        self._assert_ticket_partner_scope(verified, ticket, action.partner_id)
        await self._assert_live_actor_role(verified, partner_id=action.partner_id, ticket=ticket)

        if partner_recovery_state == PartnerRecoveryState.PENDING_SETTLEMENT and action.order_id and action.amount and action.currency:
            await self.gateway.payments.record_partner_recovery_intent(
                f"RECINT:{action.command_key}",
                action.partner_id,
                action.order_id,
                action.amount,
                action.currency,
            )

        now_str = _format_utc(self.clock())
        corr = correlation_id or uuid.uuid4().hex
        return await self.repo.update_partner_recovery(
            action.id,
            expected_row_version=expected_row_version,
            partner_recovery_state=partner_recovery_state.value,
            updated_at=now_str,
            audit_entry=build_audit_entry(
                principal=verified,
                action="PARTNER_RECOVERY_UPDATED",
                entity_type="RESOLUTION_ACTION",
                entity_id=action.id,
                ticket_id=action.ticket_id,
                partner_id=action.partner_id,
                correlation_id=corr,
                diff={"partner_recovery_state": partner_recovery_state.value, "note": note},
            ),
            outbox_payload={
                "id": str(uuid.uuid4()),
                "aggregate_type": "RESOLUTION_ACTION",
                "aggregate_id": action.id,
                "event_type": "PARTNER_RECOVERY_UPDATED",
                "dedupe_key": f"PREC:{action.id}:{expected_row_version}:{partner_recovery_state.value}",
                "correlation_id": corr,
                "created_at": now_str,
                "payload": {
                    "action_id": action.id,
                    "ticket_id": action.ticket_id,
                    "partner_id": action.partner_id,
                    "partner_recovery_state": partner_recovery_state.value,
                    "occurred_at": now_str,
                },
            },
        )

    async def submit_customer_dispute(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
        *,
        action: str,
        expected_row_version: int,
        reason: Optional[str] = None,
        correlation_id: Optional[str] = None,
    ) -> Ticket:
        if principal is None or principal.role != SupportRole.CUSTOMER:
            raise AuthorizationDeniedError("Customer authentication required")
        if self.ticket_service is None:
            raise CanonicalContractUnavailableError("TicketService unavailable for dispute transition")
        ticket = await self.ticket_repo.get_ticket(ticket_id)
        if ticket is None or ticket.customer_id != principal.actor_id:
            raise EntityNotFoundError("Ticket not found")

        mode = action.strip().upper()
        if mode == "CONFIRM_CLOSURE":
            target = TicketStatus.CLOSED
        elif mode == "DISPUTE_REOPEN":
            pol_ref = await self.repo.get_policy_version(ticket.policy_version_id)
            if pol_ref is not None:
                if not bool(pol_ref.rules.get("reopen_allowed", True)):
                    raise PolicyViolationError("Reopening is disallowed by ticket policy")
                win_days = pol_ref.rules.get("closure_window_days")
                if win_days is not None and ticket.resolved_at is not None:
                    deadline = _parse_utc(ticket.resolved_at) + timedelta(days=int(win_days))
                    if self.clock() > deadline:
                        raise PolicyViolationError("Reopen window expired")
            target = TicketStatus.IN_PROGRESS
        else:
            raise ValidationError("action must be CONFIRM_CLOSURE or DISPUTE_REOPEN")

        return await self.ticket_service.transition_ticket(
            principal,
            ticket.id,
            target,
            expected_row_version=expected_row_version,
            reason=reason or mode,
            allow_customer_dispute=True,
            correlation_id=correlation_id,
        )

    async def submit_customer_cancel_request(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
        *,
        order_id: str,
        line_id: Optional[str] = None,
        quantity: int = 1,
        reason: str,
        command_key: str,
        correlation_id: Optional[str] = None,
    ) -> ResolutionAction:
        if principal is None or principal.role != SupportRole.CUSTOMER:
            raise AuthorizationDeniedError("Customer authentication required")
        ticket = await self.ticket_repo.get_ticket(ticket_id)
        if ticket is None or ticket.customer_id != principal.actor_id:
            raise EntityNotFoundError("Ticket not found")

        order_data = await self.orders.get_customer_order(principal.actor_id, order_id)
        if order_data is None:
            raise OwnershipMismatchError("Customer does not own order_id")

        partner_id: Optional[str] = order_data.get("partner_id")
        if partner_id is None:
            for link in ticket.entity_links:
                if link.entity_id == order_id and link.partner_id:
                    partner_id = link.partner_id
                    break
        if partner_id is None and isinstance(order_data.get("lines"), list):
            for ln in order_data["lines"]:
                if (line_id is None or str(ln.get("line_id")) == line_id) and ln.get("partner_id"):
                    partner_id = str(ln["partner_id"])
                    break

        return await self.propose_action(
            principal,
            ticket_id=ticket.id,
            action_type=ActionType.CANCEL,
            command_key=command_key,
            reason=reason,
            order_id=order_id,
            line_id=line_id,
            quantity=quantity,
            partner_id=partner_id,
            allow_internal=True,
            correlation_id=correlation_id,
        )
