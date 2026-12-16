"""Isolated test-only reference adapters for unavailable external dependencies.

WARNING: These adapters are strictly for unit and contract tests. They require
explicit `allow_test_reference=True`, refuse to instantiate in staging/production
environments, and carry `is_test_only = True` so production wiring rejects them.
"""
import os
from typing import Any, Dict, Optional, Tuple

from customer_support.domain.enums import EntityType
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


class InMemoryReferenceActorProvider:
    """Test-only ActorAuthorizationProvider for admin/partner/service tests."""

    is_test_only = True

    def __init__(self, *, allow_test_reference: bool = False) -> None:
        _assert_test_only(allow_test_reference)
        self._principals: Dict[str, SupportPrincipal] = {}
        self._assignees: Dict[Tuple[str, str, Optional[str]], bool] = {}

    def register_principal(self, token: str, principal: SupportPrincipal) -> None:
        self._principals[token] = principal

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


def reject_test_reference_adapter(adapter: Any, component_name: str) -> None:
    """Guard for production composition roots to reject test reference adapters."""
    if getattr(adapter, "is_test_only", False) is True:
        raise ReferenceAdapterMisuseError(
            "Test reference adapter cannot be used in production for " + component_name
        )
