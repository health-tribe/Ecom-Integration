"""FastAPI Router for Phase 4C Context-First Conversational Support (Customer + Admin)."""
from typing import Any, Callable, Dict, Optional

from fastapi import APIRouter, Depends, HTTPException, Query

from customer_support.api.phase4c_schemas import (
    ChatActionConfirmBody,
    ChatContextSubmitBody,
    ChatEscalateBody,
    ChatFlowCreateBody,
    ChatFlowDraftUpdateBody,
    ChatIntentRuleCreateBody,
    ChatMessageSubmitBody,
    ChatSessionStartBody,
    ChatSimulateBody,
    ChatTicketLinkBody,
    ChatVersionActionBody,
)
from customer_support.domain.enums import DomainCategory
from customer_support.domain.errors import SupportError
from customer_support.domain.models import SupportPrincipal
from customer_support.domain.phase4c_models import (
    ChatFlowDefinition,
    ChatIntentRule,
    ChatMessage,
    ChatSession,
)


def _to_http_exception(exc: SupportError) -> HTTPException:
    return HTTPException(
        status_code=exc.http_status,
        detail={"code": exc.code.value, "message": exc.message, "details": exc.details},
    )


def _require_chat_svc(chat_service: Any) -> Any:
    if chat_service is None:
        raise HTTPException(status_code=503, detail="ChatService is unavailable")
    return chat_service


def _session_view(
    s: ChatSession,
    *,
    quick_actions: Optional[Any] = None,
    recent_suggestions: Optional[Any] = None,
    messages: Optional[Any] = None,
) -> Dict[str, Any]:
    out: Dict[str, Any] = {
        "id": s.id,
        "customer_id": s.customer_id,
        "session_epoch": s.session_epoch,
        "status": s.status.value,
        "flow_id": s.flow_id,
        "flow_version_id": s.flow_version_id,
        "flow_version": s.flow_version,
        "current_node_key": s.current_node_key,
        "linked_ticket_id": s.linked_ticket_id,
        "detected_locale": s.detected_locale,
        "safety_escalated": s.safety_escalated,
        "validated_context": s.validated_context,
        "collected_fields": s.collected_fields,
        "pending_action": s.pending_action,
        "confirmation_state": s.confirmation_state,
        "handoff_payload": s.handoff_payload,
        "row_version": s.row_version,
        "last_activity_at": s.last_activity_at,
        "expires_at": s.expires_at,
        "created_at": s.created_at,
        "updated_at": s.updated_at,
    }
    if quick_actions is not None:
        out["quick_actions"] = list(quick_actions)
    if recent_suggestions is not None:
        out["recent_suggestions"] = list(recent_suggestions)
    if messages is not None:
        out["messages"] = [_msg_view(m) for m in messages]
    return out


def _msg_view(m: ChatMessage) -> Dict[str, Any]:
    return {
        "id": m.id,
        "chat_session_id": m.chat_session_id,
        "customer_id": m.customer_id,
        "sender_type": m.sender_type.value,
        "response_type": m.response_type.value if m.response_type else None,
        "raw_text": m.raw_text,
        "normalized_text": m.normalized_text,
        "locale": m.locale,
        "client_message_id": m.client_message_id,
        "structured_response": m.structured_response,
        "metadata": m.metadata,
        "created_at": m.created_at,
    }


def _rule_view(r: ChatIntentRule) -> Dict[str, Any]:
    return {
        "id": r.id,
        "rule_code": r.rule_code,
        "intent_id": r.intent_id,
        "version": r.version,
        "status": r.status.value,
        "locale_patterns": r.locale_patterns,
        "entity_hints": list(r.entity_hints),
        "required_entity_type": r.required_entity_type,
        "required_slots": list(r.required_slots),
        "allowed_handler": r.allowed_handler,
        "requires_clarification": r.requires_clarification,
        "safety_flag": r.safety_flag,
        "priority": r.priority,
        "target_flow_id": r.target_flow_id,
        "confidence_floor": r.confidence_floor,
        "row_version": r.row_version,
        "created_by": r.created_by,
        "published_by": r.published_by,
        "published_at": r.published_at,
        "created_at": r.created_at,
        "updated_at": r.updated_at,
    }


def _flow_view(f: ChatFlowDefinition) -> Dict[str, Any]:
    return {
        "id": f.id,
        "flow_code": f.flow_code,
        "name": f.name,
        "domain_category": f.domain_category.value,
        "default_category_id": f.default_category_id,
        "status": f.status.value,
        "draft_graph": f.draft_graph,
        "row_version": f.row_version,
        "created_by": f.created_by,
        "created_at": f.created_at,
        "updated_at": f.updated_at,
    }


def register_phase4c_routes(
    router: APIRouter,
    *,
    principal_dependency: Callable[..., Optional[SupportPrincipal]],
    chat_service: Any = None,
) -> None:
    """Attach Group 14 Customer Chat + Admin Conversational Support routes."""

    # ---------------- CUSTOMER CHAT ----------------
    @router.post("/customer/chat/sessions")
    async def start_chat_session(
        body: ChatSessionStartBody,
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        svc = _require_chat_svc(chat_service)
        try:
            sess, created, qactions, suggestions = await svc.start_session(
                principal,
                entry_entity_type=body.entry_entity_type,
                entry_entity_id=body.entry_entity_id,
                flow_id=body.flow_id,
                locale=body.locale,
                idempotency_key=body.idempotency_key,
            )
            return {
                "created": created,
                "session": _session_view(
                    sess, quick_actions=qactions, recent_suggestions=suggestions
                ),
            }
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.get("/customer/chat/sessions/{session_id}")
    async def get_chat_session(
        session_id: str,
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        svc = _require_chat_svc(chat_service)
        try:
            sess, qactions, msgs = await svc.get_session_state(principal, session_id)
            return _session_view(sess, quick_actions=qactions, messages=msgs)
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.post("/customer/chat/sessions/{session_id}/messages")
    async def submit_chat_message(
        session_id: str,
        body: ChatMessageSubmitBody,
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        svc = _require_chat_svc(chat_service)
        try:
            sess, bot_msg, is_replay = await svc.submit_message(
                principal,
                session_id,
                raw_text=body.raw_text,
                client_message_id=body.client_message_id,
                locale=body.locale,
                selected_quick_action=body.selected_quick_action,
                ml_kit_candidates=body.ml_kit_candidates,
                expected_row_version=body.expected_row_version,
            )
            return {
                "idempotent_replay": is_replay,
                "session": _session_view(sess, quick_actions=svc.compute_quick_actions(sess.validated_context)),
                "bot_message": _msg_view(bot_msg),
            }
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.post("/customer/chat/sessions/{session_id}/context")
    async def submit_chat_context(
        session_id: str,
        body: ChatContextSubmitBody,
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        svc = _require_chat_svc(chat_service)
        try:
            sess, qactions = await svc.submit_context(
                principal,
                session_id,
                entity_type=body.entity_type,
                entity_id=body.entity_id,
                collected_fields=body.collected_fields,
                expected_row_version=body.expected_row_version,
            )
            return _session_view(sess, quick_actions=qactions)
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.post("/customer/chat/sessions/{session_id}/confirm")
    async def confirm_chat_action(
        session_id: str,
        body: ChatActionConfirmBody,
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        svc = _require_chat_svc(chat_service)
        try:
            return await svc.confirm_action(
                principal,
                session_id,
                confirmation_nonce=body.confirmation_nonce,
                confirmed=body.confirmed,
                expected_row_version=body.expected_row_version,
            )
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.get("/customer/chat/sessions/{session_id}/history")
    async def get_chat_history(
        session_id: str,
        limit: int = Query(100, ge=1, le=200),
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        svc = _require_chat_svc(chat_service)
        try:
            msgs = await svc.get_history(principal, session_id, limit=limit)
            return {"session_id": session_id, "messages": [_msg_view(m) for m in msgs]}
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.post("/customer/chat/sessions/{session_id}/escalate")
    async def escalate_chat_session(
        session_id: str,
        body: ChatEscalateBody,
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        svc = _require_chat_svc(chat_service)
        try:
            sess, ticket = await svc.escalate_to_human(
                principal,
                session_id,
                reason=body.reason,
                idempotency_key=body.idempotency_key,
            )
            return {
                "session": _session_view(sess),
                "ticket": {
                    "id": ticket.id,
                    "ticket_number": ticket.ticket_number,
                    "priority": ticket.priority.value,
                    "severity": ticket.severity.value,
                    "status": ticket.status.value,
                },
            }
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.post("/customer/chat/sessions/{session_id}/ticket")
    async def create_or_link_chat_ticket(
        session_id: str,
        body: ChatTicketLinkBody,
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        svc = _require_chat_svc(chat_service)
        try:
            ticket, created = await svc.create_or_link_ticket(
                principal,
                session_id,
                category_id=body.category_id,
                subject=body.subject,
                description=body.description,
                existing_ticket_id=body.existing_ticket_id,
                force_p0_safety=body.force_p0_safety,
                idempotency_key=body.idempotency_key,
            )
            return {
                "created": created,
                "ticket": {
                    "id": ticket.id,
                    "ticket_number": ticket.ticket_number,
                    "priority": ticket.priority.value,
                    "severity": ticket.severity.value,
                    "status": ticket.status.value,
                },
            }
        except SupportError as exc:
            raise _to_http_exception(exc)

    # ---------------- ADMIN CHAT CONFIGURATION & SIMULATION ----------------
    @router.get("/admin/chat/intent-rules")
    async def admin_list_intent_rules(
        status: Optional[str] = None,
        locale: Optional[str] = None,
        limit: int = Query(100, ge=1, le=200),
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        svc = _require_chat_svc(chat_service)
        try:
            items = await svc.list_intent_rules(principal, status=status, locale=locale, limit=limit)
            return {"items": [_rule_view(r) for r in items]}
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.post("/admin/chat/intent-rules")
    async def admin_create_intent_rule(
        body: ChatIntentRuleCreateBody,
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        svc = _require_chat_svc(chat_service)
        try:
            r = await svc.create_intent_rule(
                principal,
                rule_code=body.rule_code,
                intent_id=body.intent_id,
                locale_patterns=body.locale_patterns,
                allowed_handler=body.allowed_handler,
                entity_hints=body.entity_hints,
                required_entity_type=body.required_entity_type,
                required_slots=body.required_slots,
                requires_clarification=body.requires_clarification,
                safety_flag=body.safety_flag,
                priority=body.priority,
                target_flow_id=body.target_flow_id,
                confidence_floor=body.confidence_floor,
            )
            return _rule_view(r)
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.post("/admin/chat/intent-rules/{rule_id}/publish")
    async def admin_publish_intent_rule(
        rule_id: str,
        body: ChatVersionActionBody,
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        svc = _require_chat_svc(chat_service)
        try:
            r = await svc.publish_intent_rule(
                principal, rule_id, expected_row_version=body.expected_row_version
            )
            return _rule_view(r)
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.post("/admin/chat/intent-rules/{rule_id}/retire")
    async def admin_retire_intent_rule(
        rule_id: str,
        body: ChatVersionActionBody,
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        svc = _require_chat_svc(chat_service)
        try:
            r = await svc.retire_intent_rule(
                principal, rule_id, expected_row_version=body.expected_row_version
            )
            return _rule_view(r)
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.get("/admin/chat/flows")
    async def admin_list_flows(
        domain_category: Optional[str] = None,
        status: Optional[str] = None,
        limit: int = Query(100, ge=1, le=200),
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        svc = _require_chat_svc(chat_service)
        try:
            items = await svc.list_flows(
                principal, domain_category=domain_category, status=status, limit=limit
            )
            return {"items": [_flow_view(f) for f in items]}
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.post("/admin/chat/flows")
    async def admin_create_flow(
        body: ChatFlowCreateBody,
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        svc = _require_chat_svc(chat_service)
        try:
            dom = DomainCategory(body.domain_category.upper())
        except ValueError as exc:
            raise HTTPException(status_code=422, detail=f"Invalid domain_category '{body.domain_category}'") from exc
        try:
            f = await svc.create_flow(
                principal,
                flow_code=body.flow_code,
                name=body.name,
                domain_category=dom,
                draft_graph=body.draft_graph,
                default_category_id=body.default_category_id,
            )
            return _flow_view(f)
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.patch("/admin/chat/flows/{flow_id}/draft")
    async def admin_update_flow_draft(
        flow_id: str,
        body: ChatFlowDraftUpdateBody,
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        svc = _require_chat_svc(chat_service)
        try:
            f = await svc.update_flow_draft(
                principal,
                flow_id,
                draft_graph=body.draft_graph,
                expected_row_version=body.expected_row_version,
            )
            return _flow_view(f)
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.post("/admin/chat/flows/{flow_id}/publish")
    async def admin_publish_flow(
        flow_id: str,
        body: ChatVersionActionBody,
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        svc = _require_chat_svc(chat_service)
        try:
            f, fver = await svc.publish_flow(
                principal, flow_id, expected_row_version=body.expected_row_version
            )
            return {
                "flow": _flow_view(f),
                "published_version": {
                    "id": fver.id,
                    "flow_id": fver.flow_id,
                    "version": fver.version,
                    "published_by": fver.published_by,
                    "published_at": fver.published_at,
                },
            }
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.post("/admin/chat/simulate")
    async def admin_simulate_chat(
        body: ChatSimulateBody,
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        svc = _require_chat_svc(chat_service)
        try:
            return await svc.simulate_conversation(
                principal,
                utterance=body.utterance,
                include_drafts=body.include_drafts,
                validated_context=body.validated_context,
                flow_id=body.flow_id,
            )
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.get("/admin/chat/handoffs")
    async def admin_list_handoffs(
        status: Optional[str] = None,
        ticket_id: Optional[str] = None,
        limit: int = Query(50, ge=1, le=200),
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        svc = _require_chat_svc(chat_service)
        try:
            items = await svc.list_handoffs(
                principal, status=status, ticket_id=ticket_id, limit=limit
            )
            return {"items": [_session_view(s) for s in items]}
        except SupportError as exc:
            raise _to_http_exception(exc)
