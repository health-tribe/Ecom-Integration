"""FastAPI routes for Customer Support Admin Extensions (Intelligence, Buckets, Search, Bulk Ops, Extended Reports & Downloads)."""
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Response

from customer_support.api.admin_ops_schemas import (
    AdminTicketSearchBody,
    BulkQueueOperationBody,
    DataExportCreateBody,
    SavedViewCreateBody,
)
from customer_support.domain.errors import SupportError
from customer_support.domain.models import SupportPrincipal, validate_safe_id


def _to_http_exception(exc: SupportError) -> HTTPException:
    return HTTPException(status_code=exc.http_status, detail={"code": exc.code, "message": exc.message})


def _require_admin_ops(svc: Any) -> Any:
    if svc is None:
        raise HTTPException(status_code=503, detail="AdminOpsService is unavailable")
    return svc


def _default_window(from_utc: Optional[str], to_utc: Optional[str]) -> tuple:
    now = datetime.now(timezone.utc)
    t_str = to_utc or now.strftime("%Y-%m-%dT%H:%M:%SZ")
    f_str = from_utc or (now - timedelta(days=30)).strftime("%Y-%m-%dT%H:%M:%SZ")
    return f_str, t_str


def register_admin_ops_routes(
    router: APIRouter,
    *,
    principal_dependency: Callable[..., Any],
    admin_ops_service: Any = None,
) -> None:
    """Mount Master Intelligence Dashboard, Buckets, Multi-Filter Search, Bulk Ops, Views, Extended Reports & Exports."""

    @router.get("/admin/dashboard/intelligence")
    async def get_dashboard_intelligence(
        response: Response,
        partner_id: Optional[str] = Query(default=None, max_length=64),
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_admin_ops(admin_ops_service)
        try:
            if partner_id is not None:
                validate_safe_id(partner_id, "partner_id")
            return await svc.get_dashboard_intelligence(principal, partner_id=partner_id)
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get("/admin/buckets")
    async def get_issue_buckets(
        response: Response,
        dimension: str = Query(default="ISSUE_CATEGORY", max_length=32),
        secondary_dimension: Optional[str] = Query(default=None, max_length=32),
        include_closed: bool = Query(default=False),
        partner_id: Optional[str] = Query(default=None, max_length=64),
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_admin_ops(admin_ops_service)
        try:
            if partner_id is not None:
                validate_safe_id(partner_id, "partner_id")
            return await svc.get_issue_buckets(
                principal,
                dimension=dimension,
                secondary_dimension=secondary_dimension,
                include_closed=include_closed,
                partner_id=partner_id,
            )
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.post("/admin/tickets/search")
    async def search_admin_tickets(
        body: AdminTicketSearchBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_admin_ops(admin_ops_service)
        try:
            return await svc.search_tickets(principal, filters=body.model_dump())
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.post("/admin/tickets/bulk-operations")
    async def execute_bulk_queue_operation(
        body: BulkQueueOperationBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_admin_ops(admin_ops_service)
        try:
            if body.queue_id is not None:
                validate_safe_id(body.queue_id, "queue_id")
            if body.agent_id is not None:
                validate_safe_id(body.agent_id, "agent_id")
            return await svc.execute_bulk_operation(
                principal,
                operation=body.operation,
                items=[it.model_dump() for it in body.items],
                queue_id=body.queue_id,
                agent_id=body.agent_id,
                target_level=body.target_level,
                priority_override=body.priority_override,
                reason=body.reason,
            )
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get("/admin/views")
    async def list_saved_views(
        response: Response,
        scope_type: Optional[str] = Query(default=None, max_length=32),
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> List[Dict[str, Any]]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_admin_ops(admin_ops_service)
        try:
            return await svc.list_saved_views(principal, scope_type=scope_type)
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.post("/admin/views", status_code=201)
    async def create_saved_view(
        body: SavedViewCreateBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_admin_ops(admin_ops_service)
        try:
            return await svc.create_saved_view(
                principal,
                scope_type=body.scope_type,
                name=body.name,
                is_personal_default=body.is_personal_default,
                filters=body.filters,
                grouping=body.grouping,
                columns=body.columns,
            )
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.delete("/admin/views/{view_id}")
    async def delete_saved_view(
        view_id: str,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_admin_ops(admin_ops_service)
        try:
            return await svc.delete_saved_view(principal, view_id)
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    def _register_ext_report(slug: str) -> None:
        @router.get(f"/admin/reports/{slug}")
        async def _get_report(
            response: Response,
            from_utc: Optional[str] = Query(default=None, max_length=64),
            to_utc: Optional[str] = Query(default=None, max_length=64),
            group_by: Optional[str] = Query(default=None, max_length=32),
            partner_id: Optional[str] = Query(default=None, max_length=64),
            principal: SupportPrincipal = Depends(principal_dependency),
            _slug: str = slug,
        ) -> Dict[str, Any]:
            response.headers["Cache-Control"] = "no-store"
            svc = _require_admin_ops(admin_ops_service)
            f_utc, t_utc = _default_window(from_utc, to_utc)
            try:
                if partner_id is not None:
                    validate_safe_id(partner_id, "partner_id")
                return await svc.get_extended_report(
                    principal,
                    report_slug=_slug,
                    from_utc=f_utc,
                    to_utc=t_utc,
                    group_by=group_by,
                    partner_id=partner_id,
                )
            except SupportError as exc:
                raise _to_http_exception(exc) from None

    for report_slug in (
        "daily-operations",
        "ageing",
        "resolution-performance",
        "agents-queues",
        "brands",
        "product-safety",
        "payment-refunds",
        "callbacks",
        "notifications",
    ):
        _register_ext_report(report_slug)

    @router.post("/admin/exports", status_code=201)
    async def create_data_export(
        body: DataExportCreateBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_admin_ops(admin_ops_service)
        try:
            return await svc.create_export(
                principal,
                dataset=body.dataset,
                export_format=body.export_format,
                filters=body.filters,
                selected_ids=body.selected_ids,
                columns=body.columns,
                ttl_seconds=body.ttl_seconds,
            )
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get("/admin/exports")
    async def list_data_exports(
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> List[Dict[str, Any]]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_admin_ops(admin_ops_service)
        try:
            return await svc.list_exports(principal)
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get("/admin/exports/{export_id}")
    async def get_data_export(
        export_id: str,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_admin_ops(admin_ops_service)
        try:
            return await svc.get_export(principal, export_id)
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.post("/admin/exports/{export_id}/cancel")
    async def cancel_data_export(
        export_id: str,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_admin_ops(admin_ops_service)
        try:
            return await svc.cancel_export(principal, export_id)
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get("/admin/exports/{export_id}/download")
    async def download_data_export(
        export_id: str,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Response:
        svc = _require_admin_ops(admin_ops_service)
        try:
            blob, mime, filename = await svc.download_export(principal, export_id)
            return Response(
                content=blob,
                media_type=mime,
                headers={
                    "Cache-Control": "no-store",
                    "Content-Disposition": f'attachment; filename="{filename}"',
                },
            )
        except SupportError as exc:
            raise _to_http_exception(exc) from None
