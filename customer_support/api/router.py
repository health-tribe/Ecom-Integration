"""FastAPI router for Phase 1A Customer Support core endpoints (Python 3.9)."""
import os
from typing import Any, Callable, Dict, List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Response

from customer_support.api.phase1b_router import register_phase1b_routes
from customer_support.api.admin_ops_router import register_admin_ops_routes
from customer_support.api.phase2a_router import register_phase2a_routes
from customer_support.api.phase2b_router import register_phase2b_routes
from customer_support.api.phase2c_router import register_phase2c_routes
from customer_support.api.phase3a_router import register_phase3a_routes
from customer_support.api.phase3b_router import register_phase3b_routes
from customer_support.api.phase3c_router import register_phase3c_routes
from customer_support.api.callback_router import register_callback_routes
from customer_support.api.phase4a_router import register_phase4a_routes
from customer_support.api.phase4c_router import register_phase4c_routes
from customer_support.api.schemas import (
    AdminTicketCreateBody,
    AdminTicketView,
    AuditEntryView,
    CustomerTicketCreateBody,
    CustomerTicketDetailView,
    CustomerTicketSummaryView,
    MessagePostBody,
    MessageView,
    TransitionBody,
)
from customer_support.domain.enums import TicketStatus
from customer_support.domain.errors import (
    CanonicalContractUnavailableError,
    ReferenceAdapterMisuseError,
    SupportError,
)
from customer_support.domain.models import (
    SupportPrincipal,
    Ticket,
    TicketCreateRequest,
    TicketEntityLink,
    validate_safe_id,
)
from customer_support.domain.tickets.service import TicketService


async def deny_access() -> SupportPrincipal:
    raise HTTPException(status_code=401, detail="Authentication required")


def _to_http_exception(exc: SupportError) -> HTTPException:
    return HTTPException(status_code=exc.http_status, detail=exc.message)


def _admin_view(ticket: Ticket) -> Dict[str, Any]:
    return {
        "id": ticket.id,
        "ticket_number": ticket.ticket_number,
        "customer_id": ticket.customer_id,
        "intake_verified": ticket.intake_verified,
        "category_id": ticket.category_id,
        "subcategory_id": ticket.subcategory_id,
        "domain_category": ticket.domain_category.value,
        "subject": ticket.subject,
        "description": ticket.description,
        "source_channel": ticket.source_channel.value,
        "status": ticket.status.value,
        "priority": ticket.priority.value,
        "severity": ticket.severity.value,
        "assigned_queue_id": ticket.assigned_queue_id,
        "assigned_agent_id": ticket.assigned_agent_id,
        "policy_version_id": ticket.policy_version_id,
        "row_version": ticket.row_version,
        "created_at": ticket.created_at,
        "updated_at": ticket.updated_at,
        "resolved_at": ticket.resolved_at,
        "closed_at": ticket.closed_at,
        "entity_links": [
            {
                "entity_type": link.entity_type.value,
                "entity_id": link.entity_id,
                "partner_id": link.partner_id,
                "line_id": link.line_id,
                "brand_id": (link.snapshot or {}).get("brand_id"),
                "brand_name": (link.snapshot or {}).get("brand_name"),
                "product_id": (link.snapshot or {}).get("product_id"),
                "product_name": (link.snapshot or {}).get("product_name"),
                "sku_id": (link.snapshot or {}).get("sku_id"),
                "batch_number": (link.snapshot or {}).get("batch_number"),
                "fulfilment_provider": (link.snapshot or {}).get("fulfilment_provider"),
                "shipment_id": (link.snapshot or {}).get("shipment_id"),
            }
            for link in ticket.entity_links
        ],
    }


def create_support_router(
    ticket_service: TicketService,
    principal_dependency: Callable[..., Any] = deny_access,
    *,
    category_service: Any = None,
    queue_service: Any = None,
    routing_engine: Any = None,
    assignment_service: Any = None,
    partner_service: Any = None,
    relationship_service: Any = None,
    participant_service: Any = None,
    context_resolver: Any = None,
    sla_policy_service: Any = None,
    sla_engine: Any = None,
    event_ingestion_service: Any = None,
    automation_rule_service: Any = None,
    automation_worker: Any = None,
    resolution_service: Any = None,
    evidence_service: Any = None,
    notification_template_service: Any = None,
    notification_dispatcher: Any = None,
    knowledge_service: Any = None,
    feedback_service: Any = None,
    reporting_service: Any = None,
    chat_service: Any = None,
    human_support_service: Any = None,
    admin_ops_service: Any = None,
    require_sla: Optional[bool] = None,
) -> APIRouter:
    """Mount Customer Support endpoints under /api/v1/support with fail-closed auth."""
    env = (os.environ.get("HT_ENV") or os.environ.get("ENVIRONMENT") or "").strip().lower()
    in_prod = env in {"prod", "production", "staging"}
    if in_prod and require_sla is False:
        raise ReferenceAdapterMisuseError(
            "Mandatory SLA enforcement cannot be disabled in staging/production"
        )
    enforce_sla = in_prod or bool(require_sla)
    if enforce_sla:
        if (
            sla_policy_service is None
            or sla_engine is None
            or getattr(ticket_service, "sla_engine", None) is None
            or getattr(sla_engine, "repo", None) is None
            or getattr(sla_policy_service, "repo", None) is None
        ):
            raise CanonicalContractUnavailableError(
                "Production/staging support router requires complete ticket_service, sla_policy_service, and sla_engine wiring"
            )
        if partner_service is not None and getattr(partner_service, "sla_engine", None) is None:
            raise CanonicalContractUnavailableError(
                "Partner endpoints enabled without mandatory PartnerSupportService sla_engine wiring"
            )
    elif partner_service is not None and sla_engine is not None and getattr(partner_service, "sla_engine", None) is None:
        raise CanonicalContractUnavailableError(
            "Partner endpoints require partner_service.sla_engine when SLA engine is configured"
        )
    if in_prod:
        if principal_dependency is deny_access:
            raise CanonicalContractUnavailableError("Production router requires canonical principal_dependency")
        for dep_name, dep in (
            ("ticket_service.repository", getattr(ticket_service, "repository", None)),
            ("ticket_service.identity", getattr(ticket_service, "identity", None)),
            ("ticket_service.policies", getattr(ticket_service, "policies", None)),
            ("sla_engine.repo", getattr(sla_engine, "repo", None)),
            ("sla_policy_service.repo", getattr(sla_policy_service, "repo", None)),
            ("partner_service.repo", getattr(partner_service, "repo", None)),
            ("partner_service.partner_registry", getattr(partner_service, "partner_registry", None)),
            ("event_ingestion_service.repository", getattr(event_ingestion_service, "repository", None)),
            ("automation_rule_service.repository", getattr(automation_rule_service, "repository", None)),
            ("automation_worker.phase2c_repo", getattr(automation_worker, "phase2c_repo", None)),
            ("resolution_service.repo", getattr(resolution_service, "repo", None)),
            ("resolution_service.identity", getattr(resolution_service, "identity", None)),
            ("resolution_service.orders", getattr(resolution_service, "orders", None)),
            ("resolution_service.partner_registry", getattr(resolution_service, "partner_registry", None)),
            ("resolution_service.actor_provider", getattr(resolution_service, "actor_provider", None)),
            ("resolution_service.approval_bridge", getattr(resolution_service, "approval_bridge", None)),
            ("resolution_service.gateway.payments", getattr(getattr(resolution_service, "gateway", None), "payments", None)),
            ("resolution_service.gateway.commerce", getattr(getattr(resolution_service, "gateway", None), "commerce", None)),
            ("resolution_service.gateway.rewards", getattr(getattr(resolution_service, "gateway", None), "rewards", None)),
            ("evidence_service.repo", getattr(evidence_service, "repo", None)),
            ("evidence_service.storage", getattr(evidence_service, "storage", None)),
            ("notification_dispatcher.repo", getattr(notification_dispatcher, "repo", None)),
            ("notification_dispatcher.provider", getattr(notification_dispatcher, "provider", None)),
            ("knowledge_service.repo", getattr(knowledge_service, "repo", None)),
            ("feedback_service.repo", getattr(feedback_service, "repo", None)),
            ("reporting_service.repo", getattr(reporting_service, "repo", None)),
            ("chat_service.repo", getattr(chat_service, "repo", None)),
            ("human_support_service.repo", getattr(human_support_service, "repo", None)),
            ("admin_ops_service.repo", getattr(admin_ops_service, "repo", None)),
            ("ticket_service.catalog_attribution", getattr(ticket_service, "catalog_attribution", None)),
        ):
            if dep is not None and getattr(dep, "is_test_only", False) is True:
                raise ReferenceAdapterMisuseError(
                    f"Test-only dependency '{dep_name}' is forbidden on production/staging router"
                )
    router = APIRouter(prefix="/api/v1/support", tags=["Customer Support"])

    @router.post(
        "/customer/tickets",
        status_code=201,
        response_model=CustomerTicketDetailView,
    )
    async def create_customer_ticket(
        body: CustomerTicketCreateBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        try:
            links = tuple(
                TicketEntityLink(
                    entity_type=link.entity_type,
                    entity_id=link.entity_id,
                    partner_id=link.partner_id,
                    line_id=link.line_id,
                    external_ref=link.external_ref,
                )
                for link in body.entity_links
            )
            req = TicketCreateRequest(
                customer_id=getattr(principal, "actor_id", ""),
                category_id=body.category_id,
                subcategory_id=body.subcategory_id,
                domain_category=body.domain_category,
                subject=body.subject,
                description=body.description,
                source_channel=body.source_channel,
                priority=body.priority,
                severity=body.severity,
                idempotency_key=body.idempotency_key,
                intake_verified=True,
                entity_links=links,
                metadata=body.metadata,
            )
            ticket, _created = await ticket_service.create_ticket(principal, req)
            return await ticket_service.get_customer_ticket(principal, ticket.id)
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get("/customer/suppression-summary")
    async def get_customer_suppression_summary(
        response: Response,
        entity_id: Optional[str] = Query(None),
        freshness_ttl_seconds: int = Query(900, ge=60, le=3600),
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        try:
            if entity_id is not None:
                validate_safe_id(entity_id, "entity_id")
            return await ticket_service.get_customer_suppression_summary(
                principal,
                entity_id=entity_id,
                freshness_ttl_seconds=freshness_ttl_seconds,
                resolution_repository=getattr(resolution_service, "repo", None),
            )
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get("/admin/customers/{customer_id}/erasure-hold")
    async def get_admin_customer_erasure_hold(
        customer_id: str,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        try:
            validate_safe_id(customer_id, "customer_id")
            return await ticket_service.get_customer_erasure_hold_status(
                principal,
                customer_id=customer_id,
                evidence_repository=getattr(evidence_service, "repo", None),
                resolution_repository=getattr(resolution_service, "repo", None),
            )
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get(
        "/customer/tickets",
        response_model=List[CustomerTicketSummaryView],
    )
    async def list_customer_tickets(
        response: Response,
        limit: int = Query(50, ge=1, le=100),
        offset: int = Query(0, ge=0, le=10000),
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> List[Dict[str, Any]]:
        response.headers["Cache-Control"] = "no-store"
        try:
            return await ticket_service.list_customer_tickets(
                principal, limit=limit, offset=offset
            )
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get(
        "/customer/tickets/{ticket_id}",
        response_model=CustomerTicketDetailView,
    )
    async def get_customer_ticket(
        ticket_id: str,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        try:
            validate_safe_id(ticket_id, "ticket_id")
            detail = await ticket_service.get_customer_ticket(principal, ticket_id)
            if human_support_service is not None:
                detail["related_callbacks"] = await human_support_service.list_callbacks_for_ticket(
                    principal, ticket_id
                )
            return detail
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.post(
        "/admin/tickets",
        status_code=201,
        response_model=AdminTicketView,
    )
    async def create_admin_ticket(
        body: AdminTicketCreateBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        try:
            links = tuple(
                TicketEntityLink(
                    entity_type=link.entity_type,
                    entity_id=link.entity_id,
                    partner_id=link.partner_id,
                    line_id=link.line_id,
                    external_ref=link.external_ref,
                )
                for link in body.entity_links
            )
            req = TicketCreateRequest(
                customer_id=body.customer_id,
                category_id=body.category_id,
                subcategory_id=body.subcategory_id,
                domain_category=body.domain_category,
                subject=body.subject,
                description=body.description,
                source_channel=body.source_channel,
                priority=body.priority,
                severity=body.severity,
                idempotency_key=body.idempotency_key,
                intake_verified=True,
                entity_links=links,
                metadata=body.metadata,
            )
            ticket, _created = await ticket_service.create_ticket(principal, req)
            return _admin_view(ticket)
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get(
        "/admin/tickets",
        response_model=List[AdminTicketView],
    )
    async def list_admin_tickets(
        response: Response,
        status: Optional[TicketStatus] = None,
        partner_id: Optional[str] = None,
        limit: int = Query(50, ge=1, le=100),
        offset: int = Query(0, ge=0, le=10000),
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> List[Dict[str, Any]]:
        response.headers["Cache-Control"] = "no-store"
        try:
            if partner_id is not None:
                validate_safe_id(partner_id, "partner_id")
            rows = await ticket_service.list_admin_tickets(
                principal, status=status, partner_id=partner_id, limit=limit, offset=offset
            )
            return [_admin_view(row) for row in rows]
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get(
        "/admin/tickets/{ticket_id}",
        response_model=AdminTicketView,
    )
    async def get_admin_ticket(
        ticket_id: str,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        try:
            validate_safe_id(ticket_id, "ticket_id")
            view = _admin_view(await ticket_service.get_admin_ticket(principal, ticket_id))
            if human_support_service is not None:
                view["related_callbacks"] = await human_support_service.list_callbacks_for_ticket(
                    principal, ticket_id
                )
            return view
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.post(
        "/admin/tickets/{ticket_id}/transition",
        response_model=AdminTicketView,
    )
    async def transition_admin_ticket(
        ticket_id: str,
        body: TransitionBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        try:
            validate_safe_id(ticket_id, "ticket_id")
            updated = await ticket_service.transition_ticket(
                principal,
                ticket_id,
                body.to_status,
                expected_row_version=body.expected_row_version,
                reason=body.reason,
                resolution_code=body.resolution_code,
            )
            return _admin_view(updated)
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get(
        "/tickets/{ticket_id}/messages",
        response_model=List[MessageView],
    )
    async def list_messages(
        ticket_id: str,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> List[Dict[str, Any]]:
        response.headers["Cache-Control"] = "no-store"
        try:
            validate_safe_id(ticket_id, "ticket_id")
            rows = await ticket_service.list_messages(principal, ticket_id)
            return [
                {
                    "id": m.id,
                    "ticket_id": m.ticket_id,
                    "sender_id": m.sender_id,
                    "sender_type": m.sender_type.value,
                    "visibility": m.visibility.value,
                    "body": m.body,
                    "channel": m.channel,
                    "created_at": m.created_at,
                }
                for m in rows
            ]
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.post(
        "/tickets/{ticket_id}/messages",
        status_code=201,
        response_model=MessageView,
    )
    async def post_message(
        ticket_id: str,
        body: MessagePostBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        try:
            validate_safe_id(ticket_id, "ticket_id")
            msg, _created = await ticket_service.post_message(
                principal,
                ticket_id,
                body.body,
                visibility=body.visibility,
                client_message_id=body.client_message_id,
                channel=body.channel,
            )
            return {
                "id": msg.id,
                "ticket_id": msg.ticket_id,
                "sender_id": msg.sender_id,
                "sender_type": msg.sender_type.value,
                "visibility": msg.visibility.value,
                "body": msg.body,
                "channel": msg.channel,
                "created_at": msg.created_at,
            }
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get(
        "/admin/audit",
        response_model=List[AuditEntryView],
    )
    async def list_audit(
        response: Response,
        ticket_id: Optional[str] = None,
        partner_id: Optional[str] = None,
        limit: int = Query(100, ge=1, le=500),
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> List[Dict[str, Any]]:
        response.headers["Cache-Control"] = "no-store"
        try:
            if ticket_id is not None:
                validate_safe_id(ticket_id, "ticket_id")
            if partner_id is not None:
                validate_safe_id(partner_id, "partner_id")
            rows = await ticket_service.list_audit_log(
                principal, ticket_id=ticket_id, partner_id=partner_id, limit=limit
            )
            return [
                {
                    "id": entry.id,
                    "actor_id": entry.actor_id,
                    "actor_type": entry.actor_type,
                    "actor_role": entry.actor_role,
                    "action": entry.action,
                    "entity_type": entry.entity_type,
                    "entity_id": entry.entity_id,
                    "ticket_id": entry.ticket_id,
                    "partner_id": entry.partner_id,
                    "correlation_id": entry.correlation_id,
                    "diff": entry.diff,
                    "occurred_at": entry.occurred_at,
                }
                for entry in rows
            ]
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    register_phase1b_routes(
        router,
        principal_dependency=principal_dependency,
        ticket_service=ticket_service,
        category_service=category_service,
        queue_service=queue_service,
        routing_engine=routing_engine,
        assignment_service=assignment_service,
        partner_service=partner_service,
        relationship_service=relationship_service,
        participant_service=participant_service,
    )

    register_phase2a_routes(
        router,
        principal_dependency=principal_dependency,
        admin_ticket_serializer=_admin_view,
        context_resolver=context_resolver,
    )

    register_phase2b_routes(
        router,
        principal_dependency=principal_dependency,
        sla_policy_service=sla_policy_service,
        sla_engine=sla_engine,
    )

    register_phase2c_routes(
        router,
        principal_dependency=principal_dependency,
        event_ingestion_service=event_ingestion_service,
        automation_rule_service=automation_rule_service,
        automation_worker=automation_worker,
    )

    register_phase3a_routes(
        router,
        principal_dependency=principal_dependency,
        ticket_service=ticket_service,
        resolution_service=resolution_service,
    )

    register_phase3b_routes(
        router,
        principal_dependency=principal_dependency,
        evidence_service=evidence_service,
    )

    register_phase3c_routes(
        router,
        principal_dependency=principal_dependency,
        template_service=notification_template_service,
        notification_dispatcher=notification_dispatcher,
        phase2c_repo=getattr(automation_worker, "phase2c_repo", None)
        or getattr(event_ingestion_service, "repository", None),
    )

    register_phase4a_routes(
        router,
        principal_dependency=principal_dependency,
        knowledge_service=knowledge_service,
        feedback_service=feedback_service,
        reporting_service=reporting_service,
    )

    register_phase4c_routes(
        router,
        principal_dependency=principal_dependency,
        chat_service=chat_service,
    )

    register_callback_routes(
        router,
        principal_dependency=principal_dependency,
        human_support_service=human_support_service,
    )

    if admin_ops_service is not None:
        register_admin_ops_routes(
            router,
            principal_dependency=principal_dependency,
            admin_ops_service=admin_ops_service,
        )

    return router


def create_production_support_router(
    ticket_service: TicketService,
    *,
    principal_dependency: Callable[..., Any],
    sla_policy_service: Any,
    sla_engine: Any,
    category_service: Any = None,
    queue_service: Any = None,
    routing_engine: Any = None,
    assignment_service: Any = None,
    partner_service: Any = None,
    relationship_service: Any = None,
    participant_service: Any = None,
    context_resolver: Any = None,
    event_ingestion_service: Any = None,
    automation_rule_service: Any = None,
    automation_worker: Any = None,
    resolution_service: Any = None,
    evidence_service: Any = None,
    notification_template_service: Any = None,
    notification_dispatcher: Any = None,
    knowledge_service: Any = None,
    feedback_service: Any = None,
    reporting_service: Any = None,
    chat_service: Any = None,
    human_support_service: Any = None,
    admin_ops_service: Any = None,
) -> APIRouter:
    """Strict production composition entrypoint enforcing fail-closed auth & mandatory SLA wiring."""
    if principal_dependency is deny_access:
        raise CanonicalContractUnavailableError("Production router requires canonical principal_dependency")
    return create_support_router(
        ticket_service,
        principal_dependency=principal_dependency,
        category_service=category_service,
        queue_service=queue_service,
        routing_engine=routing_engine,
        assignment_service=assignment_service,
        partner_service=partner_service,
        relationship_service=relationship_service,
        participant_service=participant_service,
        context_resolver=context_resolver,
        sla_policy_service=sla_policy_service,
        sla_engine=sla_engine,
        event_ingestion_service=event_ingestion_service,
        automation_rule_service=automation_rule_service,
        automation_worker=automation_worker,
        resolution_service=resolution_service,
        evidence_service=evidence_service,
        notification_template_service=notification_template_service,
        notification_dispatcher=notification_dispatcher,
        knowledge_service=knowledge_service,
        feedback_service=feedback_service,
        reporting_service=reporting_service,
        chat_service=chat_service,
        human_support_service=human_support_service,
        admin_ops_service=admin_ops_service,
        require_sla=True,
    )
