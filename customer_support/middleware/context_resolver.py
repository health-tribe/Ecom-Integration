"""Phase 2A ContextResolver middleware (Python 3.9, strict INT-01 & SEC-01/02/04)."""
import uuid
from typing import Any, Dict, FrozenSet, List, Optional, Tuple

from customer_support.domain.enums import (
    DomainCategory,
    EntityType,
    Priority,
    SupportRole,
)
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    CanonicalContractUnavailableError,
    EntityNotFoundError,
    OwnershipMismatchError,
    PolicyViolationError,
    ValidationError,
)
from customer_support.domain.models import (
    SupportPrincipal,
    Ticket,
    TicketEntityLink,
    validate_non_empty_text,
    validate_safe_id,
)
from customer_support.domain.phase2a_models import (
    ConnectorTicketContext,
    SelfServiceCheckResult,
)
from customer_support.integrations.contracts import (
    CustomerIdentityProvider,
    DeviceContextBridge,
    DiagnosticsContextBridge,
    FailClosedDeviceContextBridge,
    FailClosedDiagnosticsContextBridge,
    FailClosedIdentityProvider,
    FailClosedOrderContextProvider,
    FailClosedPaymentFinancialBridge,
    FailClosedRewardsWalletBridge,
    FailClosedShipmentTrackingBridge,
    FailClosedTechnicalIncidentBridge,
    OrderContextProvider,
    PaymentFinancialBridge,
    RewardsWalletBridge,
    ShipmentTrackingBridge,
    TechnicalIncidentBridge,
)
from customer_support.middleware.audit import build_audit_entry
from customer_support.middleware.authorization import (
    CLINICAL_EVIDENCE_ROLES,
    INTERNAL_AGENT_ROLES,
    assert_ticket_mutation_allowed,
    require_customer,
    require_human_principal,
    require_roles,
)
from customer_support.middleware.partner_resolver import PartnerResolver
from customer_support.persistence.phase1b_repositories import Phase1BRepository
from customer_support.persistence.repositories import TicketRepository


TRAIL_EXPLORER_ROLES: FrozenSet[SupportRole] = frozenset(
    {
        SupportRole.TECHNICAL_ADMIN,
        SupportRole.SUPER_ADMIN,
    }
)

SAFETY_OVERRIDE_ROLES: FrozenSet[SupportRole] = frozenset(
    {
        SupportRole.COMPLIANCE_OFFICER,
        SupportRole.SUPER_ADMIN,
    }
)

CUSTOMER_OWNED_ENTITY_TYPES: FrozenSet[EntityType] = frozenset(
    {
        EntityType.ORDER,
        EntityType.ORDER_LINE,
        EntityType.SHIPMENT,
        EntityType.PAYMENT,
        EntityType.REFUND,
        EntityType.RETURN,
        EntityType.REWARD_TX,
        EntityType.WALLET,
        EntityType.CHALLENGE,
        EntityType.DIAGNOSTIC_BOOKING,
        EntityType.DEVICE,
        EntityType.ACCOUNT,
    }
)


class ContextResolver:
    """Resolves multi-domain customer & support ticket context cleanly and fail-closed."""

    def __init__(
        self,
        *,
        ticket_repo: TicketRepository,
        phase1b_repo: Optional[Phase1BRepository] = None,
        category_service: Any = None,
        identity_provider: Optional[CustomerIdentityProvider] = None,
        order_provider: Optional[OrderContextProvider] = None,
        partner_resolver: Optional[PartnerResolver] = None,
        shipment_bridge: Optional[ShipmentTrackingBridge] = None,
        payment_bridge: Optional[PaymentFinancialBridge] = None,
        rewards_bridge: Optional[RewardsWalletBridge] = None,
        diagnostics_bridge: Optional[DiagnosticsContextBridge] = None,
        device_bridge: Optional[DeviceContextBridge] = None,
        incident_bridge: Optional[TechnicalIncidentBridge] = None,
    ) -> None:
        self._tickets = ticket_repo
        self._phase1b = phase1b_repo
        self._categories = category_service
        self._identity: CustomerIdentityProvider = (
            identity_provider or FailClosedIdentityProvider()
        )
        self._orders: OrderContextProvider = (
            order_provider or FailClosedOrderContextProvider()
        )
        self._partner_resolver = partner_resolver
        self._shipments: ShipmentTrackingBridge = (
            shipment_bridge or FailClosedShipmentTrackingBridge()
        )
        self._payments: PaymentFinancialBridge = (
            payment_bridge or FailClosedPaymentFinancialBridge()
        )
        self._rewards: RewardsWalletBridge = (
            rewards_bridge or FailClosedRewardsWalletBridge()
        )
        self._diagnostics: DiagnosticsContextBridge = (
            diagnostics_bridge or FailClosedDiagnosticsContextBridge()
        )
        self._devices: DeviceContextBridge = (
            device_bridge or FailClosedDeviceContextBridge()
        )
        self._incidents: TechnicalIncidentBridge = (
            incident_bridge or FailClosedTechnicalIncidentBridge()
        )

    def _safe_correlation(self, correlation_id: Optional[str]) -> str:
        if correlation_id:
            return validate_safe_id(correlation_id, "correlation_id")
        return "corr-" + str(uuid.uuid4())

    async def _require_customer_ownership(
        self, customer_id: str, entity_type: EntityType, entity_id: str
    ) -> None:
        owned = await self._identity.verify_entity_ownership(
            customer_id, entity_type, entity_id
        )
        if not owned:
            # Generic 404 prevents foreign entity existence disclosure (INT-01).
            raise EntityNotFoundError("Requested entity is unavailable")

    async def _load_internal_ticket_scope(
        self, principal: SupportPrincipal, ticket_id: str
    ) -> Tuple[Ticket, bool, Optional[Any]]:
        require_human_principal(principal)
        require_roles(principal, INTERNAL_AGENT_ROLES)
        ticket = await self._tickets.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError("Ticket not found")

        is_participant_scoped = (
            "PARTICIPANT_SCOPED" in principal.team_scopes
            and principal.role not in {SupportRole.SUPPORT_SUPERVISOR, SupportRole.SUPER_ADMIN}
        )
        active_part: Optional[Any] = None
        if is_participant_scoped:
            if self._phase1b is None:
                raise AuthorizationDeniedError("Participant authorization unavailable")
            participants = await self._phase1b.list_participants(ticket_id)
            part = next(
                (
                    p
                    for p in participants
                    if p.actor_id == principal.actor_id and p.revoked_at is None
                ),
                None,
            )
            if part is None:
                raise AuthorizationDeniedError(
                    "Ticket access outside active participant assignment"
                )
            active_part = part

        if principal.partner_ids:
            ticket_partner_ids: FrozenSet[str] = frozenset(
                lnk.partner_id for lnk in ticket.entity_links if lnk.partner_id
            )
            if self._phase1b is not None:
                cases = await self._phase1b.list_partner_cases_for_ticket(ticket_id)
                ticket_partner_ids = ticket_partner_ids | frozenset(
                    c.partner_id for c in cases
                )
            if ticket_partner_ids and not (ticket_partner_ids & principal.partner_ids):
                raise AuthorizationDeniedError("Ticket outside caller partner scope")

        return ticket, bool(principal.partner_ids), active_part

    async def get_customer_bootstrap(
        self,
        principal: SupportPrincipal,
        *,
        recent_limit: int = 5,
        require_live_orders: bool = False,
    ) -> Dict[str, Any]:
        """Return F01 Help Home bootstrap context; degrades cleanly if orders unavailable."""
        require_customer(principal)
        if recent_limit < 1 or recent_limit > 25:
            raise ValidationError("recent_limit must be between 1 and 25")

        recent_orders: List[Dict[str, Any]] = []
        order_context_available = True
        try:
            recent_orders = await self._orders.list_recent_orders(
                principal.actor_id, limit=recent_limit
            )
        except CanonicalContractUnavailableError:
            if require_live_orders:
                raise
            order_context_available = False

        tickets = await self._tickets.list_customer_tickets(
            principal.actor_id, limit=200, offset=0
        )
        active_ticket_count = sum(
            1 for t in tickets if t.status.value not in {"RESOLVED", "CLOSED"}
        )

        categories_out: List[Dict[str, Any]] = []
        if self._categories is not None:
            cats = await self._categories.list_customer_categories(principal)
            categories_out = [
                {
                    "id": c.id,
                    "code": c.code,
                    "name": c.name,
                    "parent_id": c.parent_id,
                    "level": c.level,
                    "domain_category": c.domain_category.value,
                    "default_priority": c.default_priority.value,
                    "safety_critical": c.is_safety_critical,
                    "requires_order": bool(
                        c.form_schema and EntityType.ORDER in c.form_schema.allowed_entity_types
                    ),
                    "requires_evidence": c.evidence_required,
                }
                for c in cats
            ]

        return {
            "customer_id": principal.actor_id,
            "session_epoch": principal.session_epoch,
            "order_context_available": order_context_available,
            "recent_orders": recent_orders,
            "active_ticket_count": active_ticket_count,
            "categories": categories_out,
            "orderless_intake_supported": True,
        }

    async def list_customer_contexts(
        self,
        principal: SupportPrincipal,
        *,
        domain: Optional[DomainCategory] = None,
        entity_type: Optional[EntityType] = None,
        entity_id: Optional[str] = None,
        limit: int = 10,
    ) -> Dict[str, Any]:
        """Return selectable entities across supported domains for F02 Context Picker."""
        require_customer(principal)
        if limit < 1 or limit > 50:
            raise ValidationError("limit must be between 1 and 50")

        if entity_id is not None:
            validate_safe_id(entity_id, "entity_id")
            if entity_type is None:
                raise ValidationError("entity_type is required when querying entity_id")
            await self._require_customer_ownership(
                principal.actor_id, entity_type, entity_id
            )

        items: List[Dict[str, Any]] = []
        unavailable: List[str] = []

        if entity_type is not None and entity_id is not None:
            resolved, bridge_name = await self._fetch_single_customer_entity(
                principal.actor_id,
                entity_type,
                entity_id,
                partner_id=None,
            )
            if bridge_name is not None:
                raise CanonicalContractUnavailableError(
                    bridge_name + " is unavailable"
                )
            if resolved is not None:
                items.append(resolved)
        elif domain in (None, DomainCategory.COMMERCE):
            try:
                orders = await self._orders.list_recent_orders(
                    principal.actor_id, limit=limit
                )
                for o in orders:
                    items.append(
                        {
                            "entity_type": EntityType.ORDER.value,
                            "entity_id": str(o.get("order_id", "")),
                            "display_label": str(
                                o.get("order_reference") or o.get("order_id") or ""
                            ),
                            "currency": o.get("currency", "INR"),
                            "total_paid": o.get("total_paid"),
                            "remaining_refundable": o.get("remaining_refundable"),
                            "placed_at": o.get("placed_at"),
                            "lines": o.get("lines", []),
                        }
                    )
            except CanonicalContractUnavailableError:
                if domain == DomainCategory.COMMERCE:
                    raise
                unavailable.append("OrderContextProvider")

        if domain == DomainCategory.REWARDS or domain == DomainCategory.WALLET:
            wallet = await self._rewards.get_wallet_summary(principal.actor_id)
            items.append(
                {
                    "entity_type": EntityType.WALLET.value,
                    "entity_id": "wallet-" + principal.actor_id,
                    "display_label": "Health Tribe Wallet",
                    "summary": wallet,
                }
            )

        return {
            "customer_id": principal.actor_id,
            "orderless_allowed": True,
            "items": items,
            "unavailable_bridges": unavailable,
        }

    async def _fetch_single_customer_entity(
        self,
        customer_id: str,
        entity_type: EntityType,
        entity_id: str,
        *,
        partner_id: Optional[str],
    ) -> Tuple[Optional[Dict[str, Any]], Optional[str]]:
        if entity_type in {EntityType.ORDER, EntityType.ORDER_LINE}:
            try:
                order = await self._orders.get_customer_order(customer_id, entity_id)
            except CanonicalContractUnavailableError:
                return None, "OrderContextProvider"
            if order is None:
                return None, None
            shipments: List[Dict[str, Any]] = []
            try:
                candidate_pids: List[str] = []
                for p in (
                    [partner_id, order.get("partner_id")]
                    + [li.get("partner_id") for li in (order.get("lines") or [])]
                    + ["PLATFORM"]
                ):
                    if p and str(p) not in candidate_pids:
                        candidate_pids.append(str(p))
                for c_pid in candidate_pids:
                    found = await self._shipments.get_shipments(c_pid, entity_id, refresh=False)
                    if found:
                        shipments.extend(found)
                        if not order.get("is_multi_partner"):
                            break
            except CanonicalContractUnavailableError:
                pass
            primary_ship = shipments[0] if shipments else {}
            carrier = primary_ship.get("carrier") or primary_ship.get("courier_name")
            trk = primary_ship.get("tracking_number") or primary_ship.get("awb_number")
            return {
                "entity_type": entity_type.value,
                "entity_id": entity_id,
                "order_id": entity_id,
                "order_number": order.get("order_number") or order.get("order_reference"),
                "order_reference": order.get("order_reference"),
                "status": order.get("status"),
                "updated_at": order.get("updated_at"),
                "total_paid": order.get("total_paid"),
                "total_refunded": order.get("total_refunded"),
                "remaining_refundable": order.get("remaining_refundable"),
                "refund_status": order.get("refund_status"),
                "currency": order.get("currency", "INR"),
                "lines": order.get("lines", []),
                "shipments": shipments,
                "shipment_id": primary_ship.get("shipment_id"),
                "carrier": carrier,
                "courier_name": primary_ship.get("courier_name") or carrier,
                "tracking_number": trk,
                "awb_number": primary_ship.get("awb_number") or trk,
                "partial_fulfilment": bool(
                    primary_ship.get("partial_fulfilment")
                    or str(order.get("status") or "").upper() == "PARTIALLY_SHIPPED"
                ),
            }, None

        if entity_type == EntityType.SHIPMENT:
            pid = partner_id or "PLATFORM"
            try:
                shipments = await self._shipments.get_shipments(pid, entity_id, refresh=False)
            except CanonicalContractUnavailableError:
                return None, "ShipmentTrackingBridge"
            return {
                "entity_type": EntityType.SHIPMENT.value,
                "entity_id": entity_id,
                "shipments": shipments,
            }, None

        if entity_type in {EntityType.PAYMENT, EntityType.REFUND}:
            try:
                summary = await self._payments.get_payment_summary(
                    customer_id, order_id=None, payment_id=entity_id
                )
            except CanonicalContractUnavailableError:
                return None, "PaymentFinancialBridge"
            return (
                {
                    "entity_type": entity_type.value,
                    "entity_id": entity_id,
                    "payment": summary,
                }
                if summary is not None
                else None,
                None,
            )

        if entity_type == EntityType.REWARD_TX:
            try:
                tx = await self._rewards.get_reward_transaction(customer_id, entity_id)
            except CanonicalContractUnavailableError:
                return None, "RewardsWalletBridge"
            return (
                {"entity_type": EntityType.REWARD_TX.value, "entity_id": entity_id, "reward_tx": tx}
                if tx is not None
                else None,
                None,
            )

        if entity_type == EntityType.WALLET:
            try:
                wallet = await self._rewards.get_wallet_summary(customer_id)
            except CanonicalContractUnavailableError:
                return None, "RewardsWalletBridge"
            return {
                "entity_type": EntityType.WALLET.value,
                "entity_id": entity_id,
                "wallet": wallet,
            }, None

        if entity_type == EntityType.CHALLENGE:
            try:
                chal = await self._rewards.get_challenge_progress(customer_id, entity_id)
            except CanonicalContractUnavailableError:
                return None, "RewardsWalletBridge"
            return (
                {"entity_type": EntityType.CHALLENGE.value, "entity_id": entity_id, "challenge": chal}
                if chal is not None
                else None,
                None,
            )

        if entity_type == EntityType.DIAGNOSTIC_BOOKING:
            try:
                booking = await self._diagnostics.get_booking(
                    customer_id, entity_id, include_sensitive=True
                )
            except CanonicalContractUnavailableError:
                return None, "DiagnosticsContextBridge"
            return (
                {
                    "entity_type": EntityType.DIAGNOSTIC_BOOKING.value,
                    "entity_id": entity_id,
                    "booking": booking,
                }
                if booking is not None
                else None,
                None,
            )

        if entity_type == EntityType.DEVICE:
            try:
                dev = await self._devices.get_device(customer_id, entity_id)
            except CanonicalContractUnavailableError:
                return None, "DeviceContextBridge"
            return (
                {"entity_type": EntityType.DEVICE.value, "entity_id": entity_id, "device": dev}
                if dev is not None
                else None,
                None,
            )

        return {"entity_type": entity_type.value, "entity_id": entity_id}, None

    async def check_self_service(
        self,
        principal: SupportPrincipal,
        *,
        category_code: str,
        entity_links: Optional[List[TicketEntityLink]] = None,
    ) -> SelfServiceCheckResult:
        """Execute F04 live self-service status check & F09 active-ticket detection."""
        require_customer(principal)
        links = list(entity_links or [])

        safety_critical = False
        cat_id: Optional[str] = None
        if self._categories is not None:
            cats = await self._categories.list_customer_categories(principal)
            matched = next((c for c in cats if c.code == category_code), None)
            if matched is None:
                raise EntityNotFoundError(
                    "Active customer category not found: " + category_code
                )
            cat_id = matched.id
            safety_critical = matched.is_safety_critical

        entity_refs: List[Tuple[str, str]] = []
        for lnk in links:
            if lnk.entity_type in CUSTOMER_OWNED_ENTITY_TYPES:
                await self._require_customer_ownership(
                    principal.actor_id, lnk.entity_type, lnk.entity_id
                )
            entity_refs.append((lnk.entity_type.value, lnk.entity_id))

        if safety_critical:
            # F22: critical safety/food safety complaints always bypass self-service.
            return SelfServiceCheckResult(
                category_code=category_code,
                safety_bypassed=True,
                self_service_eligible=False,
                advisory_message="Urgent safety complaint bypasses self-service; escalate immediately.",
                live_statuses=(),
                active_matching_tickets=(),
                unavailable_bridges=(),
            )

        active_tickets = await self._tickets.find_active_tickets_for_customer(
            principal.actor_id,
            entity_refs=entity_refs,
            category_id=cat_id if not entity_refs else None,
        )
        matching_summaries = tuple(
            {
                "ticket_id": t.id,
                "ticket_number": t.ticket_number,
                "status": t.status.value,
                "subject": t.subject,
                "updated_at": t.updated_at,
            }
            for t in active_tickets
        )

        live_statuses: List[Dict[str, Any]] = []
        unavailable: List[str] = []
        for lnk in links:
            resolved, bridge_name = await self._fetch_single_customer_entity(
                principal.actor_id,
                lnk.entity_type,
                lnk.entity_id,
                partner_id=lnk.partner_id,
            )
            if bridge_name is not None:
                unavailable.append(bridge_name)
            elif resolved is not None:
                live_statuses.append(resolved)

        if links and unavailable and not live_statuses:
            # Fail closed rather than fabricating self-service status (F04, STA-03).
            raise CanonicalContractUnavailableError(
                "Required self-service domain bridge unavailable: "
                + ", ".join(sorted(set(unavailable)))
            )

        return SelfServiceCheckResult(
            category_code=category_code,
            safety_bypassed=False,
            self_service_eligible=bool(live_statuses) or bool(matching_summaries),
            advisory_message=(
                "Existing active ticket matched"
                if matching_summaries
                else "Authoritative status retrieved"
            ),
            live_statuses=tuple(live_statuses),
            active_matching_tickets=matching_summaries,
            unavailable_bridges=tuple(sorted(set(unavailable))),
        )

    async def resolve_ticket_connector_context(
        self,
        principal: SupportPrincipal,
        ticket_id: str,
        *,
        refresh: bool = False,
        correlation_id: Optional[str] = None,
    ) -> ConnectorTicketContext:
        """Aggregate live/projected connector, partner route, shipment & incident context."""
        ticket, is_partner_scoped, _active_part = await self._load_internal_ticket_scope(
            principal, ticket_id
        )

        if correlation_id is not None:
            validate_safe_id(correlation_id, "correlation_id")
            if principal.role not in TRAIL_EXPLORER_ROLES:
                raise AuthorizationDeniedError(
                    "Correlated API transaction trail is restricted to TECHNICAL_ADMIN or SUPER_ADMIN"
                )

        allowed_partners = principal.partner_ids if is_partner_scoped else None
        partner_routes: List[Dict[str, Any]] = []
        shipments: List[Dict[str, Any]] = []
        domain_contexts: List[Dict[str, Any]] = []
        incidents: List[Dict[str, Any]] = []
        recoveries: List[Dict[str, Any]] = []
        correlated: List[Dict[str, Any]] = []
        unavailable: List[str] = []

        seen_partner_orders: set = set()
        for lnk in ticket.entity_links:
            if allowed_partners is not None:
                if not lnk.partner_id or lnk.partner_id not in allowed_partners:
                    continue

            if lnk.entity_type in {EntityType.ORDER, EntityType.ORDER_LINE} and lnk.partner_id:
                pair = (lnk.partner_id, lnk.entity_id)
                if pair not in seen_partner_orders:
                    seen_partner_orders.add(pair)
                    if self._partner_resolver is not None:
                        try:
                            snap = await self._partner_resolver.get_historical_route_snapshot(
                                lnk.partner_id, lnk.entity_id
                            )
                            partner_routes.append(snap)
                        except EntityNotFoundError:
                            pass
                        except CanonicalContractUnavailableError:
                            unavailable.append("HistoricalRoutingBridge")
                    try:
                        ships = await self._shipments.get_shipments(
                            lnk.partner_id, lnk.entity_id, refresh=refresh
                        )
                        shipments.extend(ships)
                    except CanonicalContractUnavailableError:
                        unavailable.append("ShipmentTrackingBridge")

            elif lnk.entity_type == EntityType.DIAGNOSTIC_BOOKING:
                include_clinical = principal.role in CLINICAL_EVIDENCE_ROLES
                try:
                    booking = await self._diagnostics.get_booking(
                        ticket.customer_id,
                        lnk.entity_id,
                        include_sensitive=include_clinical,
                    )
                    if booking is not None:
                        domain_contexts.append(
                            {
                                "entity_type": lnk.entity_type.value,
                                "entity_id": lnk.entity_id,
                                "clinical_redacted": not include_clinical,
                                "data": booking,
                            }
                        )
                        if include_clinical:
                            await self._tickets.record_audit_entry(
                                build_audit_entry(
                                    principal=principal,
                                    action="READ_CLINICAL_CONTEXT",
                                    entity_type="DIAGNOSTIC_BOOKING",
                                    entity_id=lnk.entity_id,
                                    correlation_id=self._safe_correlation(correlation_id),
                                    ticket_id=ticket_id,
                                    partner_id=lnk.partner_id,
                                    diff={"include_sensitive": True},
                                )
                            )
                except CanonicalContractUnavailableError:
                    unavailable.append("DiagnosticsContextBridge")

            elif lnk.entity_type in {EntityType.PAYMENT, EntityType.REFUND}:
                try:
                    pay = await self._payments.get_payment_summary(
                        ticket.customer_id, order_id=None, payment_id=lnk.entity_id
                    )
                    if pay is not None:
                        domain_contexts.append(
                            {
                                "entity_type": lnk.entity_type.value,
                                "entity_id": lnk.entity_id,
                                "data": pay,
                            }
                        )
                except CanonicalContractUnavailableError:
                    unavailable.append("PaymentFinancialBridge")

            elif lnk.entity_type == EntityType.DEVICE:
                try:
                    dev = await self._devices.get_device(ticket.customer_id, lnk.entity_id)
                    if dev is not None:
                        domain_contexts.append(
                            {
                                "entity_type": lnk.entity_type.value,
                                "entity_id": lnk.entity_id,
                                "data": dev,
                            }
                        )
                except CanonicalContractUnavailableError:
                    unavailable.append("DeviceContextBridge")

            elif lnk.entity_type == EntityType.INTEGRATION_INCIDENT:
                pid = lnk.partner_id or "PLATFORM"
                try:
                    inc = await self._incidents.get_incident(pid, lnk.entity_id)
                    if inc is not None:
                        incidents.append(inc)
                except CanonicalContractUnavailableError:
                    unavailable.append("TechnicalIncidentBridge")

            elif lnk.entity_type == EntityType.OPERATION_RECOVERY:
                pid = lnk.partner_id or "PLATFORM"
                try:
                    rec = await self._incidents.get_operation_recovery(pid, lnk.entity_id)
                    if rec is not None:
                        recoveries.append(rec)
                except CanonicalContractUnavailableError:
                    unavailable.append("TechnicalIncidentBridge")

        if self._phase1b is not None:
            cases = await self._phase1b.list_partner_cases_for_ticket(ticket_id)
            for c in cases:
                if allowed_partners is not None and c.partner_id not in allowed_partners:
                    continue
                if c.linked_incident_id:
                    try:
                        inc = await self._incidents.get_incident(
                            c.partner_id, c.linked_incident_id
                        )
                        if inc is not None:
                            incidents.append(inc)
                    except CanonicalContractUnavailableError:
                        unavailable.append("TechnicalIncidentBridge")

        if correlation_id is not None:
            trail_partner = (
                next(iter(allowed_partners))
                if allowed_partners
                else next(
                    (lnk.partner_id for lnk in ticket.entity_links if lnk.partner_id),
                    "PLATFORM",
                )
            )
            try:
                correlated = await self._incidents.find_correlated_transactions(
                    trail_partner, correlation_id
                )
            except CanonicalContractUnavailableError:
                unavailable.append("MonitoringService")

        return ConnectorTicketContext(
            ticket_id=ticket_id,
            partner_scoped=is_partner_scoped,
            partner_routes=tuple(partner_routes),
            shipments=tuple(shipments),
            domain_contexts=tuple(domain_contexts),
            incidents=tuple(incidents),
            recoveries=tuple(recoveries),
            correlated_transactions=tuple(correlated),
            unavailable_bridges=tuple(sorted(set(unavailable))),
        )

    async def link_verified_entity(
        self,
        principal: SupportPrincipal,
        ticket_id: str,
        *,
        entity_type: EntityType,
        entity_id: str,
        expected_row_version: int,
        partner_id: Optional[str] = None,
        line_id: Optional[str] = None,
        external_ref: Optional[str] = None,
        correlation_id: Optional[str] = None,
    ) -> Ticket:
        """Verify ownership or incident validity before persisting ticket_entity_links."""
        ticket, is_partner_scoped, active_part = await self._load_internal_ticket_scope(
            principal, ticket_id
        )
        assert_ticket_mutation_allowed(principal, ticket)
        if active_part is not None and not active_part.can_reply:
            raise AuthorizationDeniedError(
                "Participant permissions do not allow entity mutations"
            )
        validate_safe_id(entity_id, "entity_id")
        if partner_id is not None:
            validate_safe_id(partner_id, "partner_id")
        if line_id is not None:
            validate_safe_id(line_id, "line_id")
        if is_partner_scoped and partner_id and partner_id not in principal.partner_ids:
            raise AuthorizationDeniedError("Cannot link entity for foreign partner")

        snapshot: Dict[str, Any] = {}
        resolved_partner = partner_id

        if entity_type in CUSTOMER_OWNED_ENTITY_TYPES:
            owned = await self._identity.verify_entity_ownership(
                ticket.customer_id, entity_type, entity_id
            )
            if not owned:
                raise OwnershipMismatchError(
                    "Entity ownership check failed for ticket customer"
                )
            if entity_type in {EntityType.ORDER, EntityType.ORDER_LINE} and self._partner_resolver is not None:
                units = await self._partner_resolver.resolve_order_units(
                    entity_id,
                    customer_id=ticket.customer_id,
                    line_ids=(line_id,) if line_id else None,
                    pinned_partner_id=partner_id,
                )
                if units:
                    unit = units[0]
                    if resolved_partner is None:
                        resolved_partner = unit.partner_id
                    if is_partner_scoped and resolved_partner not in principal.partner_ids:
                        raise AuthorizationDeniedError("Resolved partner outside caller scope")
                    snapshot = {
                        "partner_order_id": unit.partner_order_id,
                        "connection_id": unit.connection_id,
                        "provider": unit.provider,
                        "store_id": unit.store_id,
                        "historical_route_status": unit.historical_route_status,
                        "line_ids": list(unit.line_ids),
                    }
        elif entity_type == EntityType.INTEGRATION_INCIDENT:
            pid = partner_id or "PLATFORM"
            inc = await self._incidents.get_incident(pid, entity_id)
            if inc is None:
                raise EntityNotFoundError("Connector incident not found: " + entity_id)
            snapshot = {"incident_type": inc.get("incident_type"), "status": inc.get("status")}
        elif entity_type == EntityType.OPERATION_RECOVERY:
            pid = partner_id or "PLATFORM"
            rec = await self._incidents.get_operation_recovery(pid, entity_id)
            if rec is None:
                raise EntityNotFoundError("Operation recovery record not found: " + entity_id)
            snapshot = {"status": rec.get("status"), "order_reference": rec.get("order_reference")}

        corr = self._safe_correlation(correlation_id)
        link = TicketEntityLink(
            entity_type=entity_type,
            entity_id=entity_id,
            partner_id=resolved_partner,
            line_id=line_id,
            external_ref=external_ref,
            snapshot=snapshot,
        )
        audit = build_audit_entry(
            principal=principal,
            action="LINK_ENTITY",
            entity_type="TICKET_ENTITY_LINK",
            entity_id=f"{entity_type.value}:{entity_id}",
            correlation_id=corr,
            ticket_id=ticket_id,
            partner_id=resolved_partner,
            diff={"entity_type": entity_type.value, "entity_id": entity_id, "partner_id": resolved_partner},
        )
        return await self._tickets.link_entity(
            ticket_id,
            link,
            expected_row_version=expected_row_version,
            correlation_id=corr,
            audit_entry=audit,
            outbox_payload={
                "ticket_id": ticket_id,
                "entity_type": entity_type.value,
                "entity_id": entity_id,
                "partner_id": resolved_partner,
            },
        )

    async def reclassify_ticket(
        self,
        principal: SupportPrincipal,
        ticket_id: str,
        *,
        category_code: str,
        priority: Optional[Priority] = None,
        reason: str,
        expected_row_version: int,
        correlation_id: Optional[str] = None,
    ) -> Ticket:
        """Reclassify ticket category/priority with safety guard & audit provenance."""
        ticket, _scoped, active_part = await self._load_internal_ticket_scope(
            principal, ticket_id
        )
        assert_ticket_mutation_allowed(principal, ticket)
        if active_part is not None and not active_part.can_reply:
            raise AuthorizationDeniedError(
                "Participant permissions do not allow ticket reclassification"
            )
        validate_non_empty_text(reason, "reason", max_len=500)
        if self._categories is None or self._phase1b is None:
            raise CanonicalContractUnavailableError(
                "Category configuration service is required for reclassification"
            )

        target_cat = await self._phase1b.get_category_by_code(category_code)
        if target_cat is None or not target_cat.active:
            raise ValidationError("Target active category not found: " + category_code)

        current_cat = await self._phase1b.get_category(ticket.category_id)
        if (
            current_cat is not None
            and current_cat.is_safety_critical
            and not target_cat.is_safety_critical
            and principal.role not in SAFETY_OVERRIDE_ROLES
        ):
            raise AuthorizationDeniedError(
                "Only COMPLIANCE_OFFICER or SUPER_ADMIN may reclassify out of safety category"
            )

        new_priority = priority or target_cat.default_priority
        if (
            ticket.priority == Priority.P0
            and new_priority != Priority.P0
            and principal.role not in SAFETY_OVERRIDE_ROLES
        ):
            raise AuthorizationDeniedError(
                "Only COMPLIANCE_OFFICER or SUPER_ADMIN may downgrade P0 priority"
            )

        top_category_id = target_cat.parent_id or target_cat.id
        sub_category_id = target_cat.id if target_cat.parent_id is not None else None
        corr = self._safe_correlation(correlation_id)

        audit = build_audit_entry(
            principal=principal,
            action="RECLASSIFY_TICKET",
            entity_type="TICKET",
            entity_id=ticket_id,
            correlation_id=corr,
            ticket_id=ticket_id,
            diff={
                "from_category_id": ticket.category_id,
                "to_category_id": top_category_id,
                "to_subcategory_id": sub_category_id,
                "from_priority": ticket.priority.value,
                "to_priority": new_priority.value,
                "reason": reason,
            },
        )
        return await self._tickets.reclassify_ticket(
            ticket_id,
            category_id=top_category_id,
            subcategory_id=sub_category_id,
            domain_category=target_cat.domain_category.value,
            priority=new_priority,
            expected_row_version=expected_row_version,
            correlation_id=corr,
            audit_entry=audit,
            outbox_payload={
                "ticket_id": ticket_id,
                "category_code": target_cat.code,
                "priority": new_priority.value,
            },
            classification={
                "id": str(uuid.uuid4()),
                "engine": "MANUAL_OVERRIDE",
                "model_version": "agent-override-v1",
                "predicted_category_id": ticket.category_id,
                "predicted_priority": ticket.priority.value,
                "confidence": 1.0,
                "overridden_by": principal.actor_id,
                "override_category_id": target_cat.id,
            },
        )
