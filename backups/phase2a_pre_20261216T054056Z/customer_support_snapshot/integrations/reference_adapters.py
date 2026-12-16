"""Isolated test-only reference adapters for unavailable external dependencies.

WARNING: These adapters are strictly for unit and contract tests. They require
explicit `allow_test_reference=True`, refuse to instantiate in staging/production
environments, and carry `is_test_only = True` so production wiring rejects them.
"""
import os
from typing import Any, Dict, FrozenSet, List, Optional, Tuple

from customer_support.domain.enums import EntityType, SupportRole
from customer_support.domain.errors import ReferenceAdapterMisuseError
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
        if allowed is None or role not in allowed:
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
