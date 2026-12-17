"""Repository Protocols for Phase 4C Conversational Support (Python 3.9)."""
from typing import Any, Dict, List, Optional, Protocol, Tuple, Union

from customer_support.domain.models import AuditLogEntry
from customer_support.domain.phase4c_models import (
    ChatFlowDefinition,
    ChatFlowVersion,
    ChatIntentRule,
    ChatMessage,
    ChatSession,
)


class Phase4CRepository(Protocol):
    async def create_intent_rule(
        self,
        rule: ChatIntentRule,
        *,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> ChatIntentRule:
        ...

    async def publish_intent_rule(
        self,
        rule_id: str,
        *,
        published_by: str,
        published_at: str,
        expected_row_version: int,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> ChatIntentRule:
        ...

    async def retire_intent_rule(
        self,
        rule_id: str,
        *,
        updated_at: str,
        expected_row_version: int,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> ChatIntentRule:
        ...

    async def list_intent_rules(
        self,
        *,
        status: Optional[str] = None,
        locale: Optional[str] = None,
        limit: int = 100,
    ) -> List[ChatIntentRule]:
        ...

    async def create_flow_definition(
        self,
        flow: ChatFlowDefinition,
        *,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> ChatFlowDefinition:
        ...

    async def get_flow_definition(self, flow_id: str) -> Optional[ChatFlowDefinition]:
        ...

    async def list_flow_definitions(
        self, *, domain_category: Optional[str] = None, status: Optional[str] = None, limit: int = 100
    ) -> List[ChatFlowDefinition]:
        ...

    async def publish_flow(
        self,
        flow_id: str,
        *,
        published_by: str,
        published_at: str,
        expected_row_version: int,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> Tuple[ChatFlowDefinition, ChatFlowVersion]:
        ...

    async def get_flow_version(self, flow_version_id: str) -> Optional[ChatFlowVersion]:
        ...

    async def list_flow_versions(self, flow_id: str) -> List[ChatFlowVersion]:
        ...

    async def update_flow_draft(
        self,
        flow_id: str,
        *,
        draft_graph: Dict[str, Any],
        expected_row_version: int,
        updated_at: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> ChatFlowDefinition:
        ...

    async def create_or_get_session(
        self,
        session: ChatSession,
        *,
        audit_entry: Optional[Union[AuditLogEntry, Dict[str, Any]]] = None,
    ) -> Tuple[ChatSession, bool]:
        ...

    async def get_session(self, session_id: str) -> Optional[ChatSession]:
        ...

    async def list_sessions_for_handoff(
        self,
        *,
        status: Optional[str] = None,
        ticket_id: Optional[str] = None,
        limit: int = 50,
    ) -> List[ChatSession]:
        ...

    async def update_session_state(
        self,
        session_id: str,
        *,
        expected_row_version: int,
        status: Optional[str] = None,
        current_node_key: Optional[str] = None,
        linked_ticket_id: Optional[str] = None,
        detected_locale: Optional[str] = None,
        safety_escalated: Optional[bool] = None,
        validated_context: Optional[Dict[str, Any]] = None,
        collected_fields: Optional[Dict[str, Any]] = None,
        pending_action: Optional[Dict[str, Any]] = None,
        clear_pending_action: bool = False,
        confirmation_state: Optional[Dict[str, Any]] = None,
        clear_confirmation_state: bool = False,
        handoff_payload: Optional[Dict[str, Any]] = None,
        updated_at: str = "",
        expires_at: Optional[str] = None,
        audit_entry: Optional[Union[AuditLogEntry, Dict[str, Any]]] = None,
    ) -> ChatSession:
        ...

    async def append_message_pair_idempotent(
        self,
        customer_msg: Optional[ChatMessage],
        bot_msg: ChatMessage,
        *,
        session_id: str,
        expected_row_version: int,
        new_status: Optional[str] = None,
        new_node_key: Optional[str] = None,
        detected_locale: Optional[str] = None,
        safety_escalated: Optional[bool] = None,
        validated_context: Optional[Dict[str, Any]] = None,
        collected_fields: Optional[Dict[str, Any]] = None,
        pending_action: Optional[Dict[str, Any]] = None,
        clear_pending_action: bool = False,
        confirmation_state: Optional[Dict[str, Any]] = None,
        clear_confirmation_state: bool = False,
        handoff_payload: Optional[Dict[str, Any]] = None,
        updated_at: str = "",
        audit_entry: Optional[Union[AuditLogEntry, Dict[str, Any]]] = None,
        outbox_entry: Optional[Dict[str, Any]] = None,
    ) -> Tuple[ChatSession, ChatMessage, bool]:
        ...

    async def list_pending_p0_escalations(self, *, limit: int = 50) -> List[Dict[str, Any]]:
        ...

    async def ack_p0_escalation_outbox(
        self, dedupe_key: str, *, consumer_name: str = "P0_ESCALATION_RECOVERY", acked_at: str = ""
    ) -> None:
        ...

    async def list_messages(
        self, session_id: str, *, limit: int = 100
    ) -> List[ChatMessage]:
        ...
