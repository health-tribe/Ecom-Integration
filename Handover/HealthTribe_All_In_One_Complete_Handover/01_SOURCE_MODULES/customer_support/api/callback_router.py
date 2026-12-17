"""FastAPI Router for Human Support Channels & Customer Callback Requests (CS19-CS23, Python 3.9)."""
from datetime import datetime, timezone
from typing import Any, Callable, Dict, List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Response

from customer_support.api.callback_schemas import (
    CallbackAssignBody,
    CallbackAttemptBody,
    CallbackBulkAssignBody,
    CallbackCancelBody,
    CallbackContactRevealBody,
    CallbackCreateBody,
    CallbackRescheduleBody,
    CallbackTicketLinkBody,
    HumanChannelConfigUpdateBody,
    LiveAgentChatRequestBody,
)
from customer_support.domain.enums import CallbackAttemptOutcome, DomainCategory, Priority
from customer_support.domain.errors import SupportError
from customer_support.domain.models import SupportPrincipal
from customer_support.domain.phase4c_callbacks import (
    DEFAULT_CALLBACK_WINDOWS,
    CallbackHistoryEntry,
    CallbackRequest,
    HumanSupportChannelConfig,
    compute_callback_operational_flags,
    is_window_within_configured_hours,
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
        "callback_windows": list(c.callback_windows or DEFAULT_CALLBACK_WINDOWS),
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
        "duration_seconds": h.duration_seconds,
        "disposition": h.disposition,
        "next_action": h.next_action,
        "call_mode": h.call_mode,
        "linked_ticket_id": h.linked_ticket_id,
        "assigned_queue_id": h.assigned_queue_id,
        "assigned_agent_id": h.assigned_agent_id,
        "occurred_at": h.occurred_at,
    }


def _cb_view(
    cb: CallbackRequest,
    history: Optional[List[CallbackHistoryEntry]] = None,
    *,
    cb_cfg: Optional[HumanSupportChannelConfig] = None,
    now_dt: Optional[datetime] = None,
) -> Dict[str, Any]:
    legacy_out_of_hours = False
    legacy_reason: Optional[str] = None
    if (
        cb_cfg is not None
        and cb.status.value not in {"COMPLETED", "CANCELLED"}
        and cb.preferred_window_start
        and cb.preferred_window_end
    ):
        try:
            st_dt = datetime.fromisoformat(cb.preferred_window_start.replace("Z", "+00:00"))
            en_dt = datetime.fromisoformat(cb.preferred_window_end.replace("Z", "+00:00"))
            ok_win, rsn = is_window_within_configured_hours(
                st_dt,
                en_dt,
                tz_name=cb_cfg.operating_timezone,
                operating_hours=cb_cfg.operating_hours,
                holidays=cb_cfg.holidays,
            )
            if not ok_win:
                legacy_out_of_hours = True
                legacy_reason = rsn
        except Exception:
            pass
    tz_name = cb_cfg.operating_timezone if cb_cfg is not None else "Asia/Kolkata"
    flags = compute_callback_operational_flags(cb, now_dt or datetime.now(timezone.utc), tz_name=tz_name)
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
        "preferred_slot_id": cb.preferred_slot_id,
        "preferred_slot_code": cb.preferred_slot_code,
        "scheduled_slot_id": cb.scheduled_slot_id,
        "scheduled_slot_code": cb.scheduled_slot_code,
        "preferred_window_is_advisory": True,
        "confirmed_appointment_guaranteed": False,
        "legacy_out_of_hours": legacy_out_of_hours,
        "reschedule_recommended": legacy_out_of_hours,
        "legacy_reason": legacy_reason,
        "customer_timezone": cb.customer_timezone,
        "issue_summary": cb.issue_summary,
        "explicit_consent_confirmed": cb.explicit_consent_confirmed,
        "assigned_queue_id": cb.assigned_queue_id,
        "assigned_team_id": cb.assigned_team_id,
        "assigned_agent_id": cb.assigned_agent_id,
        "assignment_reason": cb.assignment_reason,
        "attempt_count": cb.attempt_count,
        "last_attempt_outcome": cb.last_attempt_outcome,
        "last_call_mode": cb.last_call_mode,
        "last_duration_seconds": cb.last_duration_seconds,
        "last_disposition": cb.last_disposition,
        "source_surface": cb.source_surface,
        "next_action": flags["derived_next_action"],
        "is_overdue": flags["is_overdue"],
        "is_due_today": flags["is_due_today"],
        "sla_remaining_seconds": flags["sla_remaining_seconds"],
        "enquiry_closed_without_ticket": cb.enquiry_closed_without_ticket,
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
                preferred_slot_id=body.preferred_slot_id,
                customer_timezone=body.customer_timezone,
                ticket_id=body.ticket_id,
                chat_session_id=body.chat_session_id,
                domain_category=dom,
                priority=prio,
                is_safety_urgent=body.is_safety_urgent,
                issue_summary=body.issue_summary,
                source_surface=body.source_surface,
                create_ticket=body.create_ticket,
                enquiry_only=body.enquiry_only,
                idempotency_key=body.idempotency_key,
            )
            cb_cfg = await svc.repo.get_channel_config("CALLBACK_REQUEST")
            return {
                "created": created,
                "callback": _cb_view(cb, cb_cfg=cb_cfg),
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
            cb_cfg = await svc.repo.get_channel_config("CALLBACK_REQUEST")
            return {"items": [_cb_view(x, cb_cfg=cb_cfg) for x in items]}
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
            cb_cfg = await svc.repo.get_channel_config("CALLBACK_REQUEST")
            return _cb_view(cb, history=hist, cb_cfg=cb_cfg)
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
                preferred_slot_id=body.preferred_slot_id,
                customer_timezone=body.customer_timezone,
                expected_row_version=body.expected_row_version,
                reason=body.reason,
            )
            cb_cfg = await svc.repo.get_channel_config("CALLBACK_REQUEST")
            return _cb_view(cb, cb_cfg=cb_cfg)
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
                callback_windows=tuple(body.callback_windows) if body.callback_windows is not None else None,
                sla_target_seconds=body.sla_target_seconds,
                max_attempts=body.max_attempts,
                expected_row_version=body.expected_row_version,
            )
            return _cfg_view(c)
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.get("/admin/callbacks/queue")
    async def admin_callback_operations_queue(
        response: Response,
        view: str = Query(default="ALL_OPEN", max_length=32),
        status: Optional[str] = None,
        priority: Optional[str] = None,
        domain_category: Optional[str] = None,
        source_surface: Optional[str] = None,
        assigned_queue_id: Optional[str] = None,
        assigned_team_id: Optional[str] = None,
        assigned_agent_id: Optional[str] = None,
        slot_code: Optional[str] = None,
        preferred_date: Optional[str] = None,
        is_safety_urgent: Optional[bool] = None,
        has_ticket: Optional[bool] = None,
        ticket_id: Optional[str] = None,
        q: Optional[str] = Query(default=None, max_length=120),
        sort_by: str = Query(default="URGENCY_SLA", max_length=32),
        limit: int = Query(50, ge=1, le=200),
        offset: int = Query(0, ge=0),
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_hs(human_support_service)
        try:
            res = await svc.search_admin_callbacks(
                principal,
                view=view,
                status=status,
                priority=priority,
                domain_category=domain_category,
                source_surface=source_surface,
                assigned_queue_id=assigned_queue_id,
                assigned_team_id=assigned_team_id,
                assigned_agent_id=assigned_agent_id,
                slot_code=slot_code,
                preferred_date=preferred_date,
                is_safety_urgent=is_safety_urgent,
                has_ticket=has_ticket,
                ticket_id=ticket_id,
                q=q,
                sort_by=sort_by,
                limit=limit,
                offset=offset,
            )
            cb_cfg = res.get("cb_cfg")
            now_dt = svc._now_dt()
            views = [_cb_view(x, cb_cfg=cb_cfg, now_dt=now_dt) for x in res["items"]]
            return {
                "items": views,
                "total": res["total"],
                "limit": res["limit"],
                "offset": res["offset"],
                "kpis": res["kpis"],
                "executive_workload": res["executive_workload"],
                "slot_workload": res["slot_workload"],
                "computed_at": res["computed_at"],
            }
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.post("/admin/callbacks/bulk-assign")
    async def admin_bulk_assign_callbacks(
        body: CallbackBulkAssignBody,
        response: Response,
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_hs(human_support_service)
        try:
            return await svc.bulk_assign_callbacks(
                principal,
                items=[it.model_dump() for it in body.items],
                assigned_agent_id=body.assigned_agent_id,
                assigned_queue_id=body.assigned_queue_id,
                assigned_team_id=body.assigned_team_id,
                reason=body.reason,
            )
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.get("/admin/callbacks")
    async def admin_list_callbacks(
        response: Response,
        status: Optional[str] = None,
        ticket_id: Optional[str] = None,
        assigned_agent_id: Optional[str] = None,
        legacy_only: bool = False,
        view: Optional[str] = None,
        q: Optional[str] = Query(default=None, max_length=120),
        limit: int = Query(50, ge=1, le=200),
        offset: int = Query(0, ge=0),
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_hs(human_support_service)
        try:
            if view or q or offset:
                res = await svc.search_admin_callbacks(
                    principal,
                    view=view or "ALL_OPEN",
                    status=status,
                    ticket_id=ticket_id,
                    assigned_agent_id=assigned_agent_id,
                    q=q,
                    limit=limit,
                    offset=offset,
                )
                cb_cfg = res.get("cb_cfg")
                views = [_cb_view(x, cb_cfg=cb_cfg, now_dt=svc._now_dt()) for x in res["items"]]
                if legacy_only:
                    views = [v for v in views if v.get("legacy_out_of_hours")]
                return {
                    "items": views,
                    "total": res["total"],
                    "kpis": res["kpis"],
                    "executive_workload": res["executive_workload"],
                    "slot_workload": res["slot_workload"],
                }
            items = await svc.list_admin_callbacks(
                principal,
                status=status,
                ticket_id=ticket_id,
                assigned_agent_id=assigned_agent_id,
                limit=limit,
            )
            cb_cfg = await svc.repo.get_channel_config("CALLBACK_REQUEST")
            now_dt = svc._now_dt()
            views = [_cb_view(x, cb_cfg=cb_cfg, now_dt=now_dt) for x in items]
            if legacy_only:
                views = [v for v in views if v.get("legacy_out_of_hours")]
            return {"items": views}
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.get("/admin/callbacks/{callback_id}")
    async def admin_get_callback_detail(
        callback_id: str,
        response: Response,
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_hs(human_support_service)
        try:
            cb, hist, linked_t, cb_cfg = await svc.get_admin_callback_detail(principal, callback_id)
            out = _cb_view(cb, hist, cb_cfg=cb_cfg, now_dt=svc._now_dt())
            if linked_t is not None:
                out["linked_ticket"] = {
                    "id": linked_t.id,
                    "ticket_number": linked_t.ticket_number,
                    "status": linked_t.status.value,
                    "priority": linked_t.priority.value,
                    "domain_category": linked_t.domain_category.value,
                    "subject": linked_t.subject,
                    "assigned_queue_id": linked_t.assigned_queue_id,
                    "assigned_agent_id": linked_t.assigned_agent_id,
                }
            return out
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.post("/admin/callbacks/{callback_id}/contact-reveal")
    async def admin_reveal_callback_contact(
        callback_id: str,
        body: CallbackContactRevealBody,
        response: Response,
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_hs(human_support_service)
        try:
            return await svc.reveal_authorized_contact(principal, callback_id, reason=body.reason)
        except SupportError as exc:
            raise _to_http_exception(exc)

    @router.post("/admin/callbacks/{callback_id}/link-ticket")
    async def admin_link_or_create_ticket(
        callback_id: str,
        body: CallbackTicketLinkBody,
        response: Response,
        principal: Optional[SupportPrincipal] = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_hs(human_support_service)
        try:
            dom = DomainCategory(body.domain_category.upper())
            prio = Priority(body.priority.upper())
        except ValueError as exc:
            raise HTTPException(status_code=422, detail=f"Invalid category/priority: {exc}") from exc
        try:
            cb, linked_t = await svc.link_or_create_ticket_from_callback(
                principal,
                callback_id,
                mode=body.mode,
                ticket_id=body.ticket_id,
                subject=body.subject,
                description=body.description,
                domain_category=dom,
                priority=prio,
                expected_row_version=body.expected_row_version,
            )
            cb_cfg = await svc.repo.get_channel_config("CALLBACK_REQUEST")
            return {
                "callback": _cb_view(cb, cb_cfg=cb_cfg, now_dt=svc._now_dt()),
                "ticket": {
                    "id": linked_t.id,
                    "ticket_number": linked_t.ticket_number,
                    "status": linked_t.status.value,
                    "priority": linked_t.priority.value,
                    "domain_category": linked_t.domain_category.value,
                    "assigned_queue_id": linked_t.assigned_queue_id,
                },
            }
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
                assigned_team_id=body.assigned_team_id,
                assignment_reason=body.assignment_reason,
                next_action=body.next_action,
                scheduled_window_start=body.scheduled_window_start,
                scheduled_window_end=body.scheduled_window_end,
                scheduled_slot_id=body.scheduled_slot_id,
                expected_row_version=body.expected_row_version,
            )
            cb_cfg = await svc.repo.get_channel_config("CALLBACK_REQUEST")
            return _cb_view(cb, cb_cfg=cb_cfg, now_dt=svc._now_dt())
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
                duration_seconds=body.duration_seconds,
                disposition=body.disposition,
                next_action=body.next_action,
                call_mode=body.call_mode,
                close_as_enquiry=body.close_as_enquiry,
                link_ticket_id=body.link_ticket_id,
                create_follow_up_ticket=body.create_follow_up_ticket,
                follow_up_subject=body.follow_up_subject,
                escalate_to_safety=body.escalate_to_safety,
                next_window_start=body.next_window_start,
                next_window_end=body.next_window_end,
                next_slot_id=body.next_slot_id,
                expected_row_version=body.expected_row_version,
            )
            cb_cfg = await svc.repo.get_channel_config("CALLBACK_REQUEST")
            return _cb_view(cb, cb_cfg=cb_cfg, now_dt=svc._now_dt())
        except SupportError as exc:
            raise _to_http_exception(exc)
