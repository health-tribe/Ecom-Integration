"""FastAPI routes for Phase 2A Domain & Commerce Middleware endpoints (Python 3.9)."""
from typing import Any, Callable, Dict, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Response

from customer_support.api.phase2a_schemas import (
    ConnectorTicketContextView,
    LinkEntityBody,
    ReclassifyTicketBody,
    SelfServiceCheckBody,
    SelfServiceCheckView,
)
from customer_support.domain.enums import DomainCategory, EntityType
from customer_support.domain.errors import SupportError
from customer_support.domain.models import (
    SupportPrincipal,
    TicketEntityLink,
    validate_safe_id,
)


def _to_http(exc: SupportError) -> HTTPException:
    return HTTPException(status_code=exc.http_status, detail=exc.message)


def register_phase2a_routes(
    router: APIRouter,
    *,
    principal_dependency: Callable[..., Any],
    admin_ticket_serializer: Callable[[Any], Dict[str, Any]],
    context_resolver: Any = None,
) -> None:
    """Register Group 1 & Group 3 Phase 2A endpoints when ContextResolver is wired."""
    if context_resolver is None:
        return

    @router.get("/customer/bootstrap")
    async def customer_bootstrap(
        response: Response,
        recent_limit: int = Query(5, ge=1, le=25),
        require_live_orders: bool = Query(False),
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        try:
            return await context_resolver.get_customer_bootstrap(
                principal,
                recent_limit=recent_limit,
                require_live_orders=require_live_orders,
            )
        except SupportError as exc:
            raise _to_http(exc) from None

    @router.get("/customer/contexts")
    async def customer_contexts(
        response: Response,
        domain: Optional[DomainCategory] = None,
        entity_type: Optional[EntityType] = None,
        entity_id: Optional[str] = None,
        limit: int = Query(10, ge=1, le=50),
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        try:
            return await context_resolver.list_customer_contexts(
                principal,
                domain=domain,
                entity_type=entity_type,
                entity_id=entity_id,
                limit=limit,
            )
        except SupportError as exc:
            raise _to_http(exc) from None

    @router.post("/customer/self-service/check", response_model=SelfServiceCheckView)
    async def customer_self_service_check(
        body: SelfServiceCheckBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        try:
            links = [
                TicketEntityLink(
                    entity_type=e.entity_type,
                    entity_id=e.entity_id,
                    partner_id=e.partner_id,
                )
                for e in body.entity_links
            ]
            res = await context_resolver.check_self_service(
                principal,
                category_code=body.category_code,
                entity_links=links,
            )
            return {
                "category_code": res.category_code,
                "safety_bypassed": res.safety_bypassed,
                "self_service_eligible": res.self_service_eligible,
                "advisory_message": res.advisory_message,
                "live_statuses": list(res.live_statuses),
                "active_matching_tickets": list(res.active_matching_tickets),
                "unavailable_bridges": list(res.unavailable_bridges),
            }
        except SupportError as exc:
            raise _to_http(exc) from None

    @router.get(
        "/admin/tickets/{ticket_id}/connector-context",
        response_model=ConnectorTicketContextView,
    )
    async def get_ticket_connector_context(
        ticket_id: str,
        response: Response,
        refresh: bool = Query(False),
        correlation_id: Optional[str] = None,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        try:
            validate_safe_id(ticket_id, "ticket_id")
            ctx = await context_resolver.resolve_ticket_connector_context(
                principal,
                ticket_id,
                refresh=refresh,
                correlation_id=correlation_id,
            )
            return {
                "ticket_id": ctx.ticket_id,
                "partner_scoped": ctx.partner_scoped,
                "partner_routes": list(ctx.partner_routes),
                "shipments": list(ctx.shipments),
                "domain_contexts": list(ctx.domain_contexts),
                "incidents": list(ctx.incidents),
                "recoveries": list(ctx.recoveries),
                "correlated_transactions": list(ctx.correlated_transactions),
                "unavailable_bridges": list(ctx.unavailable_bridges),
            }
        except SupportError as exc:
            raise _to_http(exc) from None

    @router.post("/admin/tickets/{ticket_id}/link-entity")
    async def link_ticket_entity(
        ticket_id: str,
        body: LinkEntityBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        try:
            validate_safe_id(ticket_id, "ticket_id")
            ticket = await context_resolver.link_verified_entity(
                principal,
                ticket_id,
                entity_type=body.entity_type,
                entity_id=body.entity_id,
                expected_row_version=body.expected_row_version,
                partner_id=body.partner_id,
                line_id=body.line_id,
                external_ref=body.external_ref,
                correlation_id=body.correlation_id,
            )
            return admin_ticket_serializer(ticket)
        except SupportError as exc:
            raise _to_http(exc) from None

    @router.post("/admin/tickets/{ticket_id}/reclassify")
    async def reclassify_ticket(
        ticket_id: str,
        body: ReclassifyTicketBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        try:
            validate_safe_id(ticket_id, "ticket_id")
            ticket = await context_resolver.reclassify_ticket(
                principal,
                ticket_id,
                category_code=body.category_code,
                priority=body.priority,
                reason=body.reason,
                expected_row_version=body.expected_row_version,
                correlation_id=body.correlation_id,
            )
            return admin_ticket_serializer(ticket)
        except SupportError as exc:
            raise _to_http(exc) from None
