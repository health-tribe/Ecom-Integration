"""FastAPI Router for Human Support Channels & Customer Callback Requests (CS19-CS23, Python 3.9)."""
from typing import Any, Callable, Dict, List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Response

from customer_support.api.callback_schemas import (
    CallbackAssignBody,
    CallbackAttemptBody,
    CallbackCancelBody,
    CallbackCreateBody,
    CallbackRescheduleBody,
    HumanChannelConfigUpdateBody,
    LiveAgentChatRequestBody,
)
from customer_support.domain.enums import CallbackAttemptOutcome, DomainCategory, Priority
from customer_support.domain.errors import SupportError
from customer_support.domain.models import SupportPrincipal
from customer_support.domain.phase4c_callbacks import (
    CallbackHistoryEntry,
    CallbackRequest,
    HumanSupportChannelConfig,
)


def _to_http_exception(exc: SupportError) -> HTTPException:
    return HTTPException(
        status_code=exc.http_status,
        detail={"code": exc.code.value, "message": exc.message, "details": exc.details},
    )


def _require_hs(svc: Any) -> Any:
    if svc is None:
        raise HTTPException(status_code=503, detail="HumanSupportService is unavailable")
    return svc


def _cfg_view(c: HumanSupportChannelConfig) -> Dict[str, Any]:
    return {
        "channel_type": c.channel_type.value,
        "enabled": c.enabled,
        "operating_timezone": c.operating_timezone,
        "operating_hours": c.operating_hours,
        "holidays": list(c.holidays),
        "sla_target_seconds": c.sla_target_seconds,
        "max_attempts": c.max_attempts,
        "row_version": c.row_version,
        "updated_by": c.updated_by,
        "updated_at": c.updated_at,
    }


def _hist_view(h: CallbackHistoryEntry) -> Dict[str, Any]:
    return {
        "id": h.id,
        "callback_id": h.callback_id,
        "event_type": h.event_type,
        "actor_id": h.actor_id,
        "actor_role": h.actor_role,
        "from_status": h.from_status,
        "to_status": h.to_status,
        "attempt_number": h.attempt_number,
        "attempt_outcome": h.attempt_outcome.value if h.attempt_outcome else None,
        "preferred_window_start": h.preferred_window_start,
        "preferred_window_end": h.preferred_window_end,
        "notes_sanitized": h.notes_sanitized,
        "occurred_at": h.occurred_at,
    }


def _cb_view(cb: CallbackRequest, history: Optional[List[CallbackHistoryEntry]] = None) -> Dict[str, Any]:
    out: Dict[str, Any] = {
        "id": cb.id,
        "callback_number": cb.callback_number,
        "customer_id": cb.customer_id,
        "contact_ref": cb.contact_ref,
        "contact_masked": cb.contact_masked,
        "status": cb.status.value,
        "ticket_id": cb.ticket_id,
        "chat_session_id": cb.chat_session_id,
        "domain_category": cb.domain_category.value,
        "priority": cb.priority.value,
        "is_safety_urgent": cb.is_safety_urgent,
        "preferred_window_start": cb.preferred_window_start,
        "preferred_window_end": cb.preferred_window_end,
        "preferred_window_is_advisory": True,
        "customer_timezone": cb.customer_timezone,
        "issue_summary": cb.issue_summary,
        "explicit_consent_confirmed": cb.explicit_consent_confirmed,
        "assigned_queue_id": cb.assigned_queue_id,
        "assigned_agent_id": cb.assigned_agent_id,
        "attempt_count": cb.attempt_count,
        "last_attempt_outcome": cb.last_attempt_outcome,
        "sla_due_at": cb.sla_due_at,
        "row_version": cb.row_version,
        "created_at": cb.created_at,
        "updated_at": cb.updated_at,
        "completed_at": cb.completed_at,
        "cancelled_at": cb.cancelled_at,
        "cancel_reason": cb.cancel_reason,
    }
    if history is not None:
        out["history"] = [_hist_view(h) for h in history]
    return out


def register_callback_routes(
    router: APIRouter,
    *,
    principal_dependency: Callable[..., Optional[SupportPrincipal]],
    human_support_service: Any = None,
) -> None:
    """Attach Group 16 Human Support Channels & Customer Callback Requests (12 endpoints)."""

    @router.get("/customer/contact-references")
    async def get_customer_verified_contacts(
        response: Response,
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_hs(human_support_service)
        try:
            return await svc.list_customer_verified_contacts(principal)
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.get("/customer/human-channels")
    async def get_customer_human_channels(
        response: Response,
        is_safety_urgent: bool = Query(False),
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_hs(human_support_service)
        try:
            return await svc.get_customer_human_channels(
                principal, is_safety_urgent=is_safety_urgent
            )
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.post("/customer/live-agent-chat/sessions")
    async def request_live_agent_chat(
        body: LiveAgentChatRequestBody,
        response: Response,
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_hs(human_support_service)
        try:
            return await svc.request_live_agent_chat(
                principal,
                chat_session_id=body.chat_session_id,
                ticket_id=body.ticket_id,
                reason=body.reason,
                is_safety_urgent=body.is_safety_urgent,
            )
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.post("/customer/callbacks", status_code=201)
    async def create_customer_callback(
        body: CallbackCreateBody,
        response: Response,
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_hs(human_support_service)
        try:
            dom = DomainCategory(body.domain_category.upper())
            prio = Priority(body.priority.upper())
        except ValueError as exc:
            raise HTTPException(status_code=422, detail=f"Invalid domain or priority: {exc}") from exc
        try:
            cb, created, ticket = await svc.create_callback_request(
                principal,
                contact_ref=body.contact_ref,
                contact_masked_hint=body.contact_masked_hint,
                explicit_consent_confirmed=body.explicit_consent_confirmed,
                preferred_window_start=body.preferred_window_start,
                preferred_window_end=body.preferred_window_end,
                customer_timezone=body.customer_timezone,
                ticket_id=body.ticket_id,
                chat_session_id=body.chat_session_id,
                domain_category=dom,
                priority=prio,
                is_safety_urgent=body.is_safety_urgent,
                issue_summary=body.issue_summary,
                idempotency_key=body.idempotency_key,
            )
            return {
                "created": created,
                "callback": _cb_view(cb),
                "linked_ticket_number": getattr(ticket, "ticket_number", None),
            }
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.get("/customer/callbacks")
    async def list_customer_callbacks(
        response: Response,
        status: Optional[str] = None,
        limit: int = Query(50, ge=1, le=200),
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_hs(human_support_service)
        try:
            items = await svc.list_customer_callbacks(principal, status=status, limit=limit)
            return {"items": [_cb_view(x) for x in items]}
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.get("/customer/callbacks/{callback_id}")
    async def get_customer_callback(
        callback_id: str,
        response: Response,
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_hs(human_support_service)
        try:
            cb, hist = await svc.get_customer_callback(principal, callback_id)
            return _cb_view(cb, history=hist)
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.post("/customer/callbacks/{callback_id}/reschedule")
    async def reschedule_customer_callback(
        callback_id: str,
        body: CallbackRescheduleBody,
        response: Response,
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_hs(human_support_service)
        try:
            cb = await svc.reschedule_customer_callback(
                principal,
                callback_id,
                preferred_window_start=body.preferred_window_start,
                preferred_window_end=body.preferred_window_end,
                customer_timezone=body.customer_timezone,
                expected_row_version=body.expected_row_version,
                reason=body.reason,
            )
            return _cb_view(cb)
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.post("/customer/callbacks/{callback_id}/cancel")
    async def cancel_customer_callback(
        callback_id: str,
        body: CallbackCancelBody,
        response: Response,
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_hs(human_support_service)
        try:
            cb = await svc.cancel_customer_callback(
                principal,
                callback_id,
                expected_row_version=body.expected_row_version,
                reason=body.reason,
            )
            return _cb_view(cb)
        except SupportError as exc:
            raise _to_http_exception(exc)

    # ---------------- ADMIN HUMAN CHANNELS & CALLBACKS ----------------
    @router.get("/admin/human-channels")
    async def admin_list_human_channels(
        response: Response,
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_hs(human_support_service)
        try:
            items = await svc.list_admin_channel_configs(principal)
            return {"items": [_cfg_view(c) for c in items]}
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.put("/admin/human-channels/{channel_type}")
    async def admin_update_human_channel(
        channel_type: str,
        body: HumanChannelConfigUpdateBody,
        response: Response,
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_hs(human_support_service)
        try:
            c = await svc.update_channel_config(
                principal,
                channel_type,
                enabled=body.enabled,
                operating_timezone=body.operating_timezone,
                operating_hours=body.operating_hours,
                holidays=tuple(body.holidays),
                sla_target_seconds=body.sla_target_seconds,
                max_attempts=body.max_attempts,
                expected_row_version=body.expected_row_version,
            )
            return _cfg_view(c)
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.get("/admin/callbacks")
    async def admin_list_callbacks(
        response: Response,
        status: Optional[str] = None,
        ticket_id: Optional[str] = None,
        assigned_agent_id: Optional[str] = None,
        limit: int = Query(50, ge=1, le=200),
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_hs(human_support_service)
        try:
            items = await svc.list_admin_callbacks(
                principal,
                status=status,
                ticket_id=ticket_id,
                assigned_agent_id=assigned_agent_id,
                limit=limit,
            )
            return {"items": [_cb_view(x) for x in items]}
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.post("/admin/callbacks/{callback_id}/assign")
    async def admin_assign_callback(
        callback_id: str,
        body: CallbackAssignBody,
        response: Response,
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_hs(human_support_service)
        try:
            cb = await svc.assign_callback(
                principal,
                callback_id,
                assigned_agent_id=body.assigned_agent_id,
                assigned_queue_id=body.assigned_queue_id,
                scheduled_window_start=body.scheduled_window_start,
                scheduled_window_end=body.scheduled_window_end,
                expected_row_version=body.expected_row_version,
            )
            return _cb_view(cb)
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.post("/admin/callbacks/{callback_id}/attempts")
    async def admin_record_callback_attempt(
        callback_id: str,
        body: CallbackAttemptBody,
        response: Response,
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_hs(human_support_service)
        try:
            outcome = CallbackAttemptOutcome(body.outcome.upper())
        except ValueError as exc:
            raise HTTPException(status_code=422, detail=f"Invalid callback attempt outcome '{body.outcome}'") from exc
        try:
            cb = await svc.record_callback_attempt(
                principal,
                callback_id,
                outcome=outcome,
                notes=body.notes,
                next_window_start=body.next_window_start,
                next_window_end=body.next_window_end,
                expected_row_version=body.expected_row_version,
            )
            return _cb_view(cb)
        except SupportError as exc:
            raise _to_http_exception(exc)
