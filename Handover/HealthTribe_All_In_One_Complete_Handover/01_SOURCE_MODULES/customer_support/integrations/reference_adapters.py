"""Isolated test-only reference adapters for unavailable external dependencies.

WARNING: These adapters are strictly for unit and contract tests. They require
explicit `allow_test_reference=True`, refuse to instantiate in staging/production
environments, and carry `is_test_only = True` so production wiring rejects them.
"""
import os
from typing import Any, Dict, FrozenSet, List, Optional, Tuple

from customer_support.domain.enums import EntityType, SupportRole
from customer_support.domain.errors import (
    CanonicalContractUnavailableError,
    ReferenceAdapterMisuseError,
)
from customer_support.domain.models import PolicyVersionRef, SupportPrincipal, canonical_json_hash


def _assert_test_only(allow_test_reference: bool) -> None:
    if allow_test_reference is not True:
        raise ReferenceAdapterMisuseError(
            "Reference adapters require explicit allow_test_reference=True"
        )
    env = (os.environ.get("HT_ENV") or os.environ.get("ENVIRONMENT") or "").strip().lower()
    if env in {"prod", "production", "staging"}:
        raise ReferenceAdapterMisuseError(
            "Test reference adapters are forbidden in staging/production"
        )


class InMemoryReferenceIdentityProvider:
    """Test-only CustomerIdentityProvider & entity ownership oracle."""

    is_test_only = True

    def __init__(self, *, allow_test_reference: bool = False) -> None:
        _assert_test_only(allow_test_reference)
        self._tokens: Dict[str, SupportPrincipal] = {}
        self._owned: Dict[Tuple[str, str, str], bool] = {}
        self._contacts: Dict[Tuple[str, str], str] = {}

    def register_contact(self, customer_id: str, contact_ref: str, masked_phone: str) -> None:
        self._contacts[(customer_id, contact_ref)] = masked_phone

    async def verify_contact_ref(self, customer_id: str, contact_ref: str) -> Tuple[bool, Optional[str]]:
        masked = self._contacts.get((customer_id, contact_ref))
        if masked is None:
            return False, None
        return True, masked

    async def resolve_contact_for_authorized_agent(
        self, customer_id: str, contact_ref: str
    ) -> Optional[str]:
        raw = self._contacts.get((customer_id, contact_ref))
        return raw.strip() if isinstance(raw, str) and raw.strip() else None

    async def list_verified_contacts(self, customer_id: str) -> List[Dict[str, Any]]:
        out: List[Dict[str, Any]] = []
        for (cid, cref), raw_or_masked in sorted(self._contacts.items()):
            if cid != customer_id:
                continue
            digits = "".join(ch for ch in raw_or_masked if ch.isdigit())
            masked = (
                ("*" * max(len(digits) - 4, 4)) + digits[-4:]
                if len(digits) >= 4
                else "***verified"
            )
            out.append(
                {
                    "contact_ref": cref,
                    "contact_masked": masked,
                    "channel": "VOICE_CALLBACK",
                    "verified": True,
                }
            )
        return out

    def register_token(self, token: str, principal: SupportPrincipal) -> None:
        self._tokens[token] = principal

    def register_entity(
        self, customer_id: str, entity_type: EntityType, entity_id: str
    ) -> None:
        self._owned[(customer_id, entity_type.value, entity_id)] = True

    async def authenticate(self, token: str) -> Optional[SupportPrincipal]:
        return self._tokens.get(token)

    async def verify_entity_ownership(
        self, customer_id: str, entity_type: EntityType, entity_id: str
    ) -> bool:
        if entity_type == EntityType.GENERAL:
            return True
        if entity_type == EntityType.ACCOUNT:
            return entity_id == customer_id or self._owned.get(
                (customer_id, entity_type.value, entity_id), False
            )
        return self._owned.get((customer_id, entity_type.value, entity_id), False)


_PARTICIPANT_ALLOWED_SUPPORT_ROLES = {
    "ASSIGNED_AGENT": frozenset({
        SupportRole.CUSTOMER_CARE,
        SupportRole.SUPPORT_SUPERVISOR,
        SupportRole.OPERATIONS_ADMIN,
        SupportRole.FINANCE_ADMIN,
        SupportRole.TECHNICAL_ADMIN,
        SupportRole.COMPLIANCE_OFFICER,
        SupportRole.SUPER_ADMIN,
    }),
    "SUPERVISOR": frozenset({
        SupportRole.SUPPORT_SUPERVISOR,
        SupportRole.OPERATIONS_ADMIN,
        SupportRole.TECHNICAL_ADMIN,
        SupportRole.SUPER_ADMIN,
    }),
    "INTERNAL_SPECIALIST": frozenset({
        SupportRole.CUSTOMER_CARE,
        SupportRole.SUPPORT_SUPERVISOR,
        SupportRole.OPERATIONS_ADMIN,
        SupportRole.FINANCE_ADMIN,
        SupportRole.TECHNICAL_ADMIN,
        SupportRole.COMPLIANCE_OFFICER,
        SupportRole.SUPER_ADMIN,
    }),
    "COMPLIANCE_OFFICER": frozenset({
        SupportRole.COMPLIANCE_OFFICER,
        SupportRole.SUPER_ADMIN,
    }),
    "WATCHER": frozenset({
        SupportRole.CUSTOMER_CARE,
        SupportRole.SUPPORT_SUPERVISOR,
        SupportRole.OPERATIONS_ADMIN,
        SupportRole.FINANCE_ADMIN,
        SupportRole.TECHNICAL_ADMIN,
        SupportRole.COMPLIANCE_OFFICER,
        SupportRole.SUPER_ADMIN,
    }),
    "PARTNER_REPRESENTATIVE": frozenset({
        SupportRole.PARTNER_ADMIN,
        SupportRole.PARTNER_AGENT,
    }),
}


class InMemoryReferenceActorProvider:
    """Test-only ActorAuthorizationProvider for admin/partner/service tests."""

    is_test_only = True

    def __init__(self, *, allow_test_reference: bool = False) -> None:
        _assert_test_only(allow_test_reference)
        self._principals: Dict[str, SupportPrincipal] = {}
        self._assignees: Dict[Tuple[str, str, Optional[str]], bool] = {}
        self._actors: Dict[str, Tuple[SupportRole, FrozenSet[str]]] = {}

    def register_principal(self, token: str, principal: SupportPrincipal) -> None:
        self._principals[token] = principal
        self._actors[principal.actor_id] = (principal.role, principal.partner_ids)

    def register_actor(
        self,
        actor_id: str,
        role: SupportRole,
        *,
        partner_ids: FrozenSet[str] = frozenset(),
    ) -> None:
        self._actors[actor_id] = (role, partner_ids)

    def register_assignee(
        self, actor_id: str, queue_id: str, partner_id: Optional[str] = None
    ) -> None:
        self._assignees[(actor_id, queue_id, partner_id)] = True

    async def resolve_principal(self, credentials: Any) -> Optional[SupportPrincipal]:
        if not isinstance(credentials, str):
            return None
        return self._principals.get(credentials)

    async def validate_assignee(
        self, actor_id: str, queue_id: str, partner_id: Optional[str]
    ) -> bool:
        return self._assignees.get((actor_id, queue_id, partner_id), False)

    async def validate_actor_role(
        self,
        actor_id: str,
        participant_role: str,
        partner_id: Optional[str] = None,
        ticket_partner_ids: FrozenSet[str] = frozenset(),
    ) -> bool:
        entry = self._actors.get(actor_id)
        if entry is None:
            return False
        role, actor_partner_ids = entry
        allowed = _PARTICIPANT_ALLOWED_SUPPORT_ROLES.get(participant_role)
        if allowed is not None:
            if role not in allowed:
                return False
        elif participant_role != role.value:
            return False
        if participant_role == "PARTNER_REPRESENTATIVE":
            return bool(partner_id and partner_id in actor_partner_ids)
        if actor_partner_ids:
            if partner_id and partner_id not in actor_partner_ids:
                return False
            if not ticket_partner_ids or not ticket_partner_ids.issubset(actor_partner_ids):
                return False
        return True


class InMemoryReferencePolicyProvider:
    """Test-only PolicyVersionProvider; callers must supply explicit policy dicts."""

    is_test_only = True

    def __init__(self, *, allow_test_reference: bool = False) -> None:
        _assert_test_only(allow_test_reference)
        self._versions: Dict[str, PolicyVersionRef] = {}
        self._active: Dict[Tuple[str, Optional[str]], PolicyVersionRef] = {}

    def register_policy(
        self,
        *,
        policy_id: str,
        policy_version_id: str,
        version: int,
        rules: Dict[str, Any],
        category_id: str,
        partner_id: Optional[str] = None,
    ) -> PolicyVersionRef:
        ref = PolicyVersionRef(
            policy_id=policy_id,
            policy_version_id=policy_version_id,
            version=version,
            checksum=canonical_json_hash(rules),
            rules=dict(rules),
        )
        self._versions[policy_version_id] = ref
        self._active[(category_id, partner_id)] = ref
        return ref

    async def get_active_policy(
        self, category_id: str, partner_id: Optional[str] = None
    ) -> Optional[PolicyVersionRef]:
        return self._active.get((category_id, partner_id)) or self._active.get(
            (category_id, None)
        )

    async def get_policy_version(
        self, policy_version_id: str
    ) -> Optional[PolicyVersionRef]:
        return self._versions.get(policy_version_id)


class InMemoryReferencePartnerProvider:
    """Test-only PartnerRegistryProvider for partner profile and historical attribution tests."""

    is_test_only = True

    def __init__(self, *, allow_test_reference: bool = False) -> None:
        _assert_test_only(allow_test_reference)
        self._partners: Dict[str, Dict[str, Any]] = {}
        self._attributions: Dict[Tuple[str, Optional[str]], Dict[str, Any]] = {}

    def register_partner(
        self,
        partner_id: str,
        *,
        name: str,
        active: bool = True,
        provider: str = "shopify",
        connection_id: Optional[str] = None,
    ) -> None:
        self._partners[partner_id] = {
            "partner_id": partner_id,
            "name": name,
            "active": active,
            "provider": provider,
            "connection_id": connection_id,
        }

    def register_order_attribution(
        self,
        order_id: str,
        partner_id: str,
        *,
        connection_id: str,
        provider: str,
        fulfilment_unit_id: Optional[str] = None,
    ) -> None:
        payload = {
            "order_id": order_id,
            "partner_id": partner_id,
            "connection_id": connection_id,
            "provider": provider,
            "fulfilment_unit_id": fulfilment_unit_id,
        }
        self._attributions[(order_id, partner_id)] = payload
        if (order_id, None) not in self._attributions:
            self._attributions[(order_id, None)] = payload

    async def get_partner(self, partner_id: str) -> Optional[Dict[str, Any]]:
        return self._partners.get(partner_id)

    async def is_partner_active(self, partner_id: str) -> bool:
        rec = self._partners.get(partner_id)
        return bool(rec and rec.get("active", False))

    async def get_order_partner_attribution(
        self, order_id: str, partner_id: Optional[str] = None
    ) -> Optional[Dict[str, Any]]:
        return self._attributions.get((order_id, partner_id)) or self._attributions.get(
            (order_id, None)
        )


class InMemoryReferenceIncidentBridge:
    """Test-only TechnicalIncidentBridge for validating shared incident links."""

    is_test_only = True

    def __init__(self, *, allow_test_reference: bool = False) -> None:
        _assert_test_only(allow_test_reference)
        self._incidents: Dict[Tuple[str, str], Dict[str, Any]] = {}
        self._recoveries: Dict[Tuple[str, str], Dict[str, Any]] = {}
        self._correlated: Dict[Tuple[str, str], List[Dict[str, Any]]] = {}

    def register_incident(
        self,
        partner_id: str,
        incident_id: str,
        *,
        status: str = "OPEN",
        incident_type: str = "MASS_DISPATCH_OUTAGE",
        details: Optional[Dict[str, Any]] = None,
    ) -> None:
        self._incidents[(partner_id, incident_id)] = {
            "incident_id": incident_id,
            "partner_id": partner_id,
            "status": status,
            "incident_type": incident_type,
            "details": dict(details or {}),
        }

    def register_recovery(
        self,
        partner_id: str,
        operation_id: str,
        *,
        status: str = "UNCERTAIN",
        order_reference: str = "HT-TEST-1",
        expected_amount: Optional[str] = None,
        expected_currency: str = "INR",
    ) -> None:
        self._recoveries[(partner_id, operation_id)] = {
            "partner_id": partner_id,
            "operation_id": operation_id,
            "status": status,
            "order_reference": order_reference,
            "expected_amount": expected_amount,
            "expected_currency": expected_currency,
        }

    def register_correlated_transactions(
        self,
        partner_id: str,
        correlation_id: str,
        transactions: List[Dict[str, Any]],
    ) -> None:
        self._correlated[(partner_id, correlation_id)] = [dict(t) for t in transactions]

    async def get_incident(
        self, partner_id: str, incident_id: str
    ) -> Optional[Dict[str, Any]]:
        return self._incidents.get((partner_id, incident_id)) or self._incidents.get(
            ("PLATFORM", incident_id)
        )

    async def get_operation_recovery(
        self, partner_id: str, operation_id: str
    ) -> Optional[Dict[str, Any]]:
        return self._recoveries.get((partner_id, operation_id))

    async def find_correlated_transactions(
        self, partner_id: str, correlation_id: str
    ) -> List[Dict[str, Any]]:
        return list(self._correlated.get((partner_id, correlation_id), []))


def reject_test_reference_adapter(adapter: Any, component_name: str) -> None:
    """Guard for production composition roots to reject test reference adapters."""
    if getattr(adapter, "is_test_only", False) is True:
        raise ReferenceAdapterMisuseError(
            "Test reference adapter cannot be used in production for " + component_name
        )


# ---------------------------------------------------------------------------
# Phase 2A Test-Only Reference Adapters (Domain & Commerce Middleware)
# ---------------------------------------------------------------------------


class InMemoryReferenceOrderContextProvider:
    """Test-only OrderContextProvider (never used in production)."""

    is_test_only = True

    def __init__(self, *, allow_test_reference: bool = False) -> None:
        _assert_test_only(allow_test_reference)
        self._orders: Dict[Tuple[str, str], Dict[str, Any]] = {}

    def register_order(
        self,
        customer_id: str,
        order_id: str,
        *,
        order_reference: str,
        total_paid: str = "1000.00",
        total_refunded: str = "0.00",
        remaining_refundable: str = "1000.00",
        currency: str = "INR",
        placed_at: str = "2026-12-10T10:00:00Z",
        lines: Optional[List[Dict[str, Any]]] = None,
    ) -> None:
        self._orders[(customer_id, order_id)] = {
            "order_id": order_id,
            "order_reference": order_reference,
            "customer_id": customer_id,
            "currency": currency,
            "total_paid": total_paid,
            "total_refunded": total_refunded,
            "remaining_refundable": remaining_refundable,
            "placed_at": placed_at,
            "lines": [dict(x) for x in (lines or [])],
        }

    async def get_customer_order(
        self, customer_id: str, order_id: str
    ) -> Optional[Dict[str, Any]]:
        rec = self._orders.get((customer_id, order_id))
        return dict(rec) if rec is not None else None

    async def list_recent_orders(
        self, customer_id: str, limit: int = 10
    ) -> List[Dict[str, Any]]:
        items = [
            dict(v)
            for (cid, _oid), v in self._orders.items()
            if cid == customer_id
        ]
        items.sort(key=lambda x: str(x.get("placed_at", "")), reverse=True)
        return items[:limit]


class InMemoryReferenceFulfilmentResolver:
    """Test-only FulfilmentUnitResolver."""

    is_test_only = True

    def __init__(self, *, allow_test_reference: bool = False) -> None:
        _assert_test_only(allow_test_reference)
        self._units: Dict[str, List[Dict[str, Any]]] = {}

    def register_units(self, order_id: str, units: List[Dict[str, Any]]) -> None:
        self._units[order_id] = [dict(u) for u in units]

    async def resolve_units(
        self, order_id: str, line_ids: Optional[Tuple[str, ...]] = None
    ) -> List[Dict[str, Any]]:
        raw = self._units.get(order_id, [])
        if not line_ids:
            return [dict(u) for u in raw]
        wanted = set(line_ids)
        filtered: List[Dict[str, Any]] = []
        for unit in raw:
            u_lines = tuple(lid for lid in unit.get("line_ids", ()) if lid in wanted)
            if u_lines:
                copy_u = dict(unit)
                copy_u["line_ids"] = u_lines
                filtered.append(copy_u)
        return filtered


class InMemoryReferenceHistoricalRoutingBridge:
    """Test-only HistoricalRoutingBridge."""

    is_test_only = True

    def __init__(self, *, allow_test_reference: bool = False) -> None:
        _assert_test_only(allow_test_reference)
        self._routes: Dict[Tuple[str, str], Dict[str, Any]] = {}
        self._connections: Dict[Tuple[str, str], Dict[str, Any]] = {}
        self._actions: Dict[Tuple[str, str], List[Dict[str, Any]]] = {}

    def register_route(
        self,
        partner_id: str,
        partner_order_id: str,
        *,
        status: str = "SUCCEEDED",
        connection_id: Optional[str] = None,
        provider: Optional[str] = "SHOPIFY",
        store_id: Optional[str] = None,
        external_id: Optional[str] = None,
        operation_id: Optional[str] = None,
    ) -> None:
        self._routes[(partner_id, partner_order_id)] = {
            "partner_id": partner_id,
            "partner_order_id": partner_order_id,
            "status": status,
            "connection_id": connection_id,
            "provider": provider,
            "store_id": store_id,
            "external_id": external_id,
            "operation_id": operation_id,
            "safe_historical_read": status == "SUCCEEDED",
            "uncertain_route": status in {"IN_PROGRESS", "UNCERTAIN"},
        }

    def register_connection(
        self,
        partner_id: str,
        connection_id: str,
        *,
        status: str = "ACTIVE",
        provider: str = "SHOPIFY",
        store_id: str = "store-1",
    ) -> None:
        self._connections[(partner_id, connection_id)] = {
            "connection_id": connection_id,
            "partner_id": partner_id,
            "status": status,
            "provider": provider,
            "store_id": store_id,
        }

    def register_actions(
        self,
        partner_id: str,
        partner_order_id: str,
        actions: List[Dict[str, Any]],
    ) -> None:
        self._actions[(partner_id, partner_order_id)] = [dict(a) for a in actions]

    async def get_route(
        self, partner_id: str, partner_order_id: str
    ) -> Optional[Dict[str, Any]]:
        rec = self._routes.get((partner_id, partner_order_id))
        if rec is None:
            return None
        out = dict(rec)
        cid = out.get("connection_id")
        if cid and (partner_id, str(cid)) in self._connections:
            out["connection_status"] = self._connections[(partner_id, str(cid))]["status"]
        return out

    async def get_connection_state(
        self, partner_id: str, connection_id: str
    ) -> Optional[Dict[str, Any]]:
        rec = self._connections.get((partner_id, connection_id))
        return dict(rec) if rec is not None else None

    async def list_provider_actions(
        self, partner_id: str, partner_order_id: str
    ) -> List[Dict[str, Any]]:
        return [dict(a) for a in self._actions.get((partner_id, partner_order_id), [])]


class InMemoryReferenceShipmentTrackingBridge:
    """Test-only ShipmentTrackingBridge."""

    is_test_only = True

    def __init__(self, *, allow_test_reference: bool = False) -> None:
        _assert_test_only(allow_test_reference)
        self._shipments: Dict[Tuple[str, str], List[Dict[str, Any]]] = {}

    def register_shipments(
        self, partner_id: str, partner_order_id: str, shipments: List[Dict[str, Any]]
    ) -> None:
        self._shipments[(partner_id, partner_order_id)] = [dict(s) for s in shipments]

    async def get_shipments(
        self, partner_id: str, partner_order_id: str, refresh: bool = False
    ) -> List[Dict[str, Any]]:
        return [dict(s) for s in self._shipments.get((partner_id, partner_order_id), [])]


class InMemoryReferencePaymentFinancialBridge:
    """Test-only read/inspect PaymentFinancialBridge (mutations remain blocked in Phase 2A)."""

    is_test_only = True

    def __init__(self, *, allow_test_reference: bool = False) -> None:
        _assert_test_only(allow_test_reference)
        self._payments: Dict[Tuple[str, Optional[str], Optional[str]], Dict[str, Any]] = {}

    def register_payment(
        self,
        customer_id: str,
        *,
        payment_id: str,
        order_id: Optional[str] = None,
        status: str = "CAPTURED",
        amount: str = "1000.00",
        remaining_refundable: str = "1000.00",
        currency: str = "INR",
    ) -> None:
        rec = {
            "customer_id": customer_id,
            "payment_id": payment_id,
            "order_id": order_id,
            "status": status,
            "amount": amount,
            "remaining_refundable": remaining_refundable,
            "currency": currency,
        }
        self._payments[(customer_id, order_id, payment_id)] = rec
        if order_id is not None:
            self._payments[(customer_id, order_id, None)] = rec
        self._payments[(customer_id, None, payment_id)] = rec

    async def get_payment_summary(
        self, customer_id: str, order_id: Optional[str], payment_id: Optional[str]
    ) -> Optional[Dict[str, Any]]:
        rec = self._payments.get((customer_id, order_id, payment_id)) or self._payments.get(
            (customer_id, None, payment_id)
        )
        return dict(rec) if rec is not None else None

    async def check_refundable_balance(
        self, order_id: str, requested_amount: str, currency: str
    ) -> Dict[str, Any]:
        for (_cid, oid, _pid), rec in self._payments.items():
            if oid == order_id:
                return {
                    "order_id": order_id,
                    "remaining_refundable": rec["remaining_refundable"],
                    "currency": rec["currency"],
                }
        return {"order_id": order_id, "remaining_refundable": "0.00", "currency": currency}

    async def execute_customer_refund(self, *args: Any, **kwargs: Any) -> Dict[str, Any]:
        raise CanonicalContractUnavailableError(
            "Financial execution is deferred to Phase 3A and disabled in Phase 2A reference adapter"
        )

    async def reconcile_refund(self, command_key: str) -> Dict[str, Any]:
        return {"command_key": command_key, "status": "NO_EXECUTION_IN_PHASE_2A"}

    async def record_partner_recovery_intent(
        self, *args: Any, **kwargs: Any
    ) -> Dict[str, Any]:
        raise CanonicalContractUnavailableError(
            "Partner recovery intent execution is deferred to Phase 3A"
        )


class InMemoryReferenceRewardsWalletBridge:
    """Test-only read-only RewardsWalletBridge (wallet credits blocked in Phase 2A)."""

    is_test_only = True

    def __init__(self, *, allow_test_reference: bool = False) -> None:
        _assert_test_only(allow_test_reference)
        self._wallets: Dict[str, Dict[str, Any]] = {}
        self._txs: Dict[Tuple[str, str], Dict[str, Any]] = {}
        self._challenges: Dict[Tuple[str, str], Dict[str, Any]] = {}

    def register_wallet(
        self, customer_id: str, *, balance: str = "250.00", currency: str = "INR"
    ) -> None:
        self._wallets[customer_id] = {
            "customer_id": customer_id,
            "balance": balance,
            "currency": currency,
        }

    def register_reward_tx(
        self, customer_id: str, tx_id: str, *, status: str = "CREDITED", amount: str = "50.00"
    ) -> None:
        self._txs[(customer_id, tx_id)] = {
            "customer_id": customer_id,
            "tx_id": tx_id,
            "status": status,
            "amount": amount,
        }

    def register_challenge(
        self, customer_id: str, challenge_id: str, *, status: str = "IN_PROGRESS", progress_pct: int = 50
    ) -> None:
        self._challenges[(customer_id, challenge_id)] = {
            "customer_id": customer_id,
            "challenge_id": challenge_id,
            "status": status,
            "progress_pct": progress_pct,
        }

    async def get_wallet_summary(self, customer_id: str) -> Dict[str, Any]:
        return dict(
            self._wallets.get(
                customer_id, {"customer_id": customer_id, "balance": "0.00", "currency": "INR"}
            )
        )

    async def get_reward_transaction(
        self, customer_id: str, tx_id: str
    ) -> Optional[Dict[str, Any]]:
        rec = self._txs.get((customer_id, tx_id))
        return dict(rec) if rec is not None else None

    async def get_challenge_progress(
        self, customer_id: str, challenge_id: str
    ) -> Optional[Dict[str, Any]]:
        rec = self._challenges.get((customer_id, challenge_id))
        return dict(rec) if rec is not None else None

    async def apply_credit_adjustment(self, *args: Any, **kwargs: Any) -> Dict[str, Any]:
        raise CanonicalContractUnavailableError(
            "Wallet credit adjustment execution is deferred to Phase 3A"
        )


class InMemoryReferenceDiagnosticsContextBridge:
    """Test-only DiagnosticsContextBridge enforcing SEC-04 sensitive field stripping."""

    is_test_only = True

    def __init__(self, *, allow_test_reference: bool = False) -> None:
        _assert_test_only(allow_test_reference)
        self._bookings: Dict[Tuple[str, str], Dict[str, Any]] = {}

    def register_booking(
        self,
        customer_id: str,
        booking_id: str,
        *,
        status: str = "SAMPLE_COLLECTED",
        partner_id: Optional[str] = None,
        clinical_summary: Optional[str] = None,
    ) -> None:
        self._bookings[(customer_id, booking_id)] = {
            "customer_id": customer_id,
            "booking_id": booking_id,
            "status": status,
            "partner_id": partner_id,
            "clinical_summary": clinical_summary,
        }

    async def get_booking(
        self, customer_id: str, booking_id: str, include_sensitive: bool = False
    ) -> Optional[Dict[str, Any]]:
        rec = self._bookings.get((customer_id, booking_id))
        if rec is None:
            return None
        out = {
            "customer_id": rec["customer_id"],
            "booking_id": rec["booking_id"],
            "status": rec["status"],
            "partner_id": rec["partner_id"],
        }
        if include_sensitive and rec.get("clinical_summary") is not None:
            out["clinical_summary"] = rec["clinical_summary"]
        return out


class InMemoryReferenceDeviceContextBridge:
    """Test-only DeviceContextBridge."""

    is_test_only = True

    def __init__(self, *, allow_test_reference: bool = False) -> None:
        _assert_test_only(allow_test_reference)
        self._devices: Dict[Tuple[str, str], Dict[str, Any]] = {}

    def register_device(
        self,
        customer_id: str,
        device_id: str,
        *,
        model: str = "HT-Ring-1",
        pairing_status: str = "PAIRED",
        warranty_status: str = "ACTIVE",
        partner_id: Optional[str] = None,
    ) -> None:
        self._devices[(customer_id, device_id)] = {
            "customer_id": customer_id,
            "device_id": device_id,
            "model": model,
            "pairing_status": pairing_status,
            "warranty_status": warranty_status,
            "partner_id": partner_id,
        }

    async def get_device(
        self, customer_id: str, device_id: str
    ) -> Optional[Dict[str, Any]]:
        rec = self._devices.get((customer_id, device_id))
        return dict(rec) if rec is not None else None


class InMemoryReferenceCatalogAttributionProvider:
    """Test-only authoritative historical Brand/Product/SKU/Batch catalog attribution oracle."""

    is_test_only = True

    def __init__(self, *, allow_test_reference: bool = False) -> None:
        _assert_test_only(allow_test_reference)
        self._records: Dict[Tuple[str, str, Optional[str]], Dict[str, Any]] = {}

    def register_attribution(
        self,
        entity_type: EntityType,
        entity_id: str,
        *,
        brand_id: Optional[str] = None,
        brand_name: Optional[str] = None,
        product_id: Optional[str] = None,
        product_name: Optional[str] = None,
        sku_id: Optional[str] = None,
        batch_number: Optional[str] = None,
        partner_id: Optional[str] = None,
        fulfilment_provider: Optional[str] = None,
        shipment_id: Optional[str] = None,
        line_id: Optional[str] = None,
    ) -> None:
        rec = {
            "brand_id": brand_id,
            "brand_name": brand_name,
            "product_id": product_id,
            "product_name": product_name,
            "sku_id": sku_id,
            "batch_number": batch_number,
            "partner_id": partner_id,
            "fulfilment_provider": fulfilment_provider,
            "shipment_id": shipment_id,
        }
        self._records[(entity_type.value, entity_id, line_id)] = rec
        if line_id is not None and (entity_type.value, entity_id, None) not in self._records:
            self._records[(entity_type.value, entity_id, None)] = rec

    async def get_entity_attribution(
        self,
        entity_type: EntityType,
        entity_id: str,
        *,
        partner_id: Optional[str] = None,
        line_id: Optional[str] = None,
    ) -> Optional[Dict[str, Any]]:
        found = self._records.get((entity_type.value, entity_id, line_id)) or self._records.get(
            (entity_type.value, entity_id, None)
        )
        if found is None:
            return None
        out = dict(found)
        if partner_id and not out.get("partner_id"):
            out["partner_id"] = partner_id
        return out
