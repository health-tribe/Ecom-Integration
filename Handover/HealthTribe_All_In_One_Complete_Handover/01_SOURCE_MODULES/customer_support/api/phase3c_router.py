"""FastAPI route registration for Phase 3C Group 13 Deliveries, Templates & Deep Links (Python 3.9)."""
from typing import Any, Callable, Dict, List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Response

from customer_support.api.phase3c_schemas import (
    DeepLinkResolutionView,
    NotificationDeliveryCallbackBody,
    NotificationDeliveryView,
    NotificationDispatchResult,
    NotificationTemplateUpsertBody,
    NotificationTemplateView,
)
from customer_support.domain.enums import NotificationDeliveryState, SupportRole
from customer_support.domain.errors import SupportError
from customer_support.domain.models import SupportPrincipal, validate_safe_id
from customer_support.domain.notifications.service import NotificationDelivery, NotificationTemplate
from customer_support.middleware.authorization import require_roles


def _to_http_exception(exc: SupportError) -> HTTPException:
    return HTTPException(status_code=exc.http_status, detail=exc.message)


def _tpl_view(t: NotificationTemplate) -> Dict[str, Any]:
    return {
        "id": t.id,
        "code": t.code,
        "locale": t.locale,
        "version": t.version,
        "channel": t.channel.value,
        "subject_template": t.subject_template,
        "body_template": t.body_template,
        "active": t.active,
        "created_at": t.created_at,
    }


def _deliv_view(d: NotificationDelivery) -> Dict[str, Any]:
    return {
        "id": d.id,
        "ticket_id": d.ticket_id,
        "partner_case_id": d.partner_case_id,
        "template_id": d.template_id,
        "channel": d.channel.value,
        "recipient_ref": d.recipient_ref,
        "recipient_type": d.recipient_type,
        "partner_id": d.partner_id,
        "state": d.state.value,
        "dedupe_key": d.dedupe_key,
        "idempotency_key": d.idempotency_key,
        "operation_id": d.operation_id,
        "attempts": d.attempts,
        "max_attempts": d.max_attempts,
        "next_attempt_at": d.next_attempt_at,
        "provider_message_id": d.provider_message_id,
        "provider_ack_status": d.provider_ack_status,
        "delivery_confirmation_status": d.delivery_confirmation_status,
        "correlation_id": d.correlation_id,
        "fencing_token": d.fencing_token,
        "row_version": d.row_version,
        "provider_name": d.provider_name,
        "sanitized_error": d.sanitized_error,
        "metadata": d.metadata,
        "created_at": d.created_at,
        "sent_at": d.sent_at,
        "updated_at": d.updated_at,
    }


def _require_svc(svc: Any, name: str) -> Any:
    if svc is None:
        raise HTTPException(status_code=503, detail=f"{name} is unavailable")
    return svc


def register_phase3c_routes(
    router: APIRouter,
    *,
    principal_dependency: Callable[..., Any],
    template_service: Any = None,
    notification_dispatcher: Any = None,
    phase2c_repo: Any = None,
) -> None:
    """Mount Group 13 /admin/notifications/deliveries + template admin + internal dispatch + deep-link check."""

    @router.get(
        "/admin/notifications/deliveries",
        response_model=List[NotificationDeliveryView],
    )
    async def list_notification_deliveries(
        response: Response,
        ticket_id: Optional[str] = None,
        state: Optional[NotificationDeliveryState] = None,
        limit: int = Query(50, ge=1, le=200),
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> List[Dict[str, Any]]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(notification_dispatcher, "NotificationDispatcher")
        try:
            if ticket_id is not None:
                validate_safe_id(ticket_id, "ticket_id")
            rows = await svc.list_deliveries(
                principal, ticket_id=ticket_id, state=state, limit=limit
            )
            return [_deliv_view(d) for d in rows]
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get(
        "/admin/notifications/templates",
        response_model=List[NotificationTemplateView],
    )
    async def list_notification_templates(
        response: Response,
        active_only: bool = False,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> List[Dict[str, Any]]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(template_service, "NotificationTemplateService")
        try:
            rows = await svc.list_templates(principal, active_only=active_only)
            return [_tpl_view(t) for t in rows]
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.post(
        "/admin/notifications/templates",
        response_model=NotificationTemplateView,
        status_code=201,
    )
    async def upsert_notification_template(
        body: NotificationTemplateUpsertBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(template_service, "NotificationTemplateService")
        try:
            tpl = await svc.upsert_template(
                principal,
                code=body.code,
                locale=body.locale,
                version=body.version,
                channel=body.channel,
                subject_template=body.subject_template,
                body_template=body.body_template,
                active=body.active,
            )
            return _tpl_view(tpl)
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.post(
        "/admin/notifications/deliveries/{delivery_id}/replay",
        response_model=NotificationDeliveryView,
    )
    async def replay_notification_delivery(
        delivery_id: str,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(notification_dispatcher, "NotificationDispatcher")
        try:
            validate_safe_id(delivery_id, "delivery_id")
            deliv = await svc.replay_delivery(principal, delivery_id)
            return _deliv_view(deliv)
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.post(
        "/internal/notifications/dispatch",
        response_model=NotificationDispatchResult,
    )
    async def dispatch_notifications_tick(
        response: Response,
        limit: int = Query(50, ge=1, le=200),
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(notification_dispatcher, "NotificationDispatcher")
        try:
            require_roles(
                principal,
                frozenset({
                    SupportRole.INTERNAL_SERVICE,
                    SupportRole.TECHNICAL_ADMIN,
                    SupportRole.SUPER_ADMIN,
                }),
                allow_system=True,
            )
            outbox_res = (
                await svc.process_outbox_notifications(phase2c_repo, limit=limit)
                if phase2c_repo is not None
                else {"inspected": 0, "enqueued": 0, "skipped": 0, "failed": 0}
            )
            deliv_res = await svc.dispatch_pending_deliveries(limit=limit)
            return {"outbox": outbox_res, "delivery": deliv_res}
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.post(
        "/internal/notifications/callbacks",
        response_model=NotificationDeliveryView,
    )
    async def receive_notification_callback(
        body: NotificationDeliveryCallbackBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(notification_dispatcher, "NotificationDispatcher")
        try:
            if body.delivery_id is not None:
                validate_safe_id(body.delivery_id, "delivery_id")
            deliv, _updated = await svc.process_delivery_callback(
                principal,
                delivery_id=body.delivery_id,
                provider_name=body.provider_name,
                provider_message_id=body.provider_message_id,
                operation_id=body.operation_id,
                attempt_number=body.attempt_number,
                status=body.status,
                callback_event_id=body.callback_event_id,
                error_detail=body.error_detail,
            )
            return _deliv_view(deliv)
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get(
        "/notifications/deep-link/{token}",
        response_model=DeepLinkResolutionView,
    )
    async def resolve_notification_deep_link(
        token: str,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(notification_dispatcher, "NotificationDispatcher")
        try:
            return await svc.verify_deep_link(principal, token)
        except SupportError as exc:
            raise _to_http_exception(exc) from None
