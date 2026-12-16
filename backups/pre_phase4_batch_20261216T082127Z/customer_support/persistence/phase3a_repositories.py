"""Repository Protocol for Phase 3A Resolution, Maker-Checker & Financial Commands (Python 3.9)."""
from typing import Any, Dict, List, Optional, Protocol, Tuple, Union

from customer_support.domain.models import AuditLogEntry, PolicyVersionRef
from customer_support.domain.phase3a_models import (
    ActionApproval,
    ResolutionAction,
    ResolutionPolicy,
)


class Phase3ARepository(Protocol):
    async def create_resolution_policy(
        self,
        policy: ResolutionPolicy,
        *,
        initial_version: Optional[PolicyVersionRef] = None,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> ResolutionPolicy:
        ...

    async def get_resolution_policy(self, policy_id: str) -> Optional[ResolutionPolicy]:
        ...

    async def list_resolution_policies(
        self, *, partner_id: Optional[str] = None, active_only: bool = False
    ) -> List[ResolutionPolicy]:
        ...

    async def publish_policy_version(
        self,
        policy_id: str,
        *,
        expected_row_version: int,
        version_ref: PolicyVersionRef,
        updated_at: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
        outbox_payload: Optional[Dict[str, Any]] = None,
    ) -> Tuple[ResolutionPolicy, PolicyVersionRef]:
        ...

    async def get_policy_version(self, policy_version_id: str) -> Optional[PolicyVersionRef]:
        ...

    async def resolve_effective_policy_version(
        self,
        *,
        category_id: Optional[str] = None,
        domain_category: Optional[str] = None,
        partner_id: Optional[str] = None,
    ) -> Optional[Tuple[ResolutionPolicy, PolicyVersionRef]]:
        ...

    async def create_resolution_action(
        self,
        action: ResolutionAction,
        *,
        refundable_cap_minor: Optional[int] = None,
        max_order_quantity: Optional[int] = None,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
        outbox_payload: Dict[str, Any],
        lease_guard: Optional[Tuple[str, int]] = None,
    ) -> Tuple[ResolutionAction, bool]:
        ...

    async def get_resolution_action(self, action_id: str) -> Optional[ResolutionAction]:
        ...

    async def get_resolution_action_by_command_key(self, command_key: str) -> Optional[ResolutionAction]:
        ...

    async def list_ticket_actions(self, ticket_id: str) -> List[Tuple[ResolutionAction, List[ActionApproval]]]:
        ...

    async def list_pending_approvals(
        self,
        *,
        exclude_proposer_id: str,
        partner_id: Optional[str] = None,
        limit: int = 100,
    ) -> List[ResolutionAction]:
        ...

    async def has_unconfirmed_financial_actions(self, ticket_id: str) -> bool:
        ...

    async def record_approval_decision(
        self,
        action_id: str,
        *,
        expected_row_version: int,
        expected_payload_hash: str,
        approval: ActionApproval,
        new_approval_state: str,
        new_execution_state: Optional[str] = None,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
        outbox_payload: Dict[str, Any],
    ) -> Tuple[ResolutionAction, ActionApproval]:
        ...

    async def invalidate_action(
        self,
        action_id: str,
        *,
        expected_row_version: int,
        reason_code: str,
        reason: str,
        updated_at: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
        outbox_payload: Dict[str, Any],
    ) -> ResolutionAction:
        ...

    async def record_operational_alert(
        self,
        *,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
        outbox_payload: Optional[Dict[str, Any]] = None,
    ) -> None:
        ...

    async def claim_action_dispatch(
        self,
        action_id: str,
        *,
        expected_row_version: int,
        expected_payload_hash: str,
        refundable_cap_minor: Optional[int],
        max_order_quantity: Optional[int],
        updated_at: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> ResolutionAction:
        ...

    async def complete_action_dispatch(
        self,
        action_id: str,
        *,
        expected_row_version: int,
        execution_state: str,
        financial_state: str,
        partner_recovery_state: Optional[str] = None,
        canonical_action_id: Optional[str] = None,
        operation_id: Optional[str] = None,
        external_ref: Optional[str] = None,
        last_error_code: Optional[str] = None,
        last_error: Optional[str] = None,
        updated_at: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
        outbox_payload: Dict[str, Any],
    ) -> ResolutionAction:
        ...

    async def record_operational_alert(
        self,
        *,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
        outbox_payload: Optional[Dict[str, Any]] = None,
    ) -> None:
        ...

    async def update_partner_recovery(
        self,
        action_id: str,
        *,
        expected_row_version: int,
        partner_recovery_state: str,
        updated_at: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
        outbox_payload: Dict[str, Any],
    ) -> ResolutionAction:
        ...

    async def record_operational_alert(
        self,
        *,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
        outbox_payload: Optional[Dict[str, Any]] = None,
    ) -> None:
        ...
