"""FastAPI Router for Phase 4A Group 11 (KB), Group 12 (Reports/Dashboard) & Group 13 (Feedback/Ticket Audit)."""
from typing import Any, Callable, Dict, List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Response

from customer_support.api.phase4a_schemas import (
    CustomerFeedbackSubmitBody,
    CustomerFeedbackView,
    KnowledgeArticleDraftBody,
    KnowledgeArticleUpdateBody,
    KnowledgeArticleView,
    KnowledgeVersionActionBody,
)
from customer_support.domain.enums import (
    DomainCategory,
    KnowledgeArticleState,
    KnowledgeAudience,
)
from customer_support.domain.errors import SupportError
from customer_support.domain.models import SupportPrincipal, validate_safe_id
from customer_support.domain.phase4a_models import CustomerFeedback, KnowledgeArticle


def _to_http_exception(exc: SupportError) -> HTTPException:
    return HTTPException(
        status_code=exc.http_status,
        detail={"code": exc.code.value, "message": exc.message, "details": exc.details},
    )


def _require_svc(svc: Any, name: str) -> Any:
    if svc is None:
        raise HTTPException(status_code=503, detail=f"{name} is unavailable")
    return svc


def _kb_view(a: KnowledgeArticle) -> Dict[str, Any]:
    return {
        "id": a.id,
        "slug": a.slug,
        "title": a.title,
        "body": a.body,
        "summary": a.summary,
        "keywords": list(a.keywords),
        "category_id": a.category_id,
        "domain_category": a.domain_category.value if a.domain_category else None,
        "locale": a.locale,
        "version": a.version,
        "state": a.state.value,
        "audience": a.audience.value,
        "related_actions": list(a.related_actions),
        "effective_from": a.effective_from,
        "effective_until": a.effective_until,
        "review_notes": a.review_notes,
        "is_test_content": a.is_test_content,
        "row_version": a.row_version,
        "published_at": a.published_at,
        "retired_at": a.retired_at,
        "updated_at": a.updated_at,
    }


def _fb_view(f: CustomerFeedback) -> Dict[str, Any]:
    return {
        "id": f.id,
        "ticket_id": f.ticket_id,
        "customer_id": f.customer_id,
        "resolution_cycle": f.resolution_cycle,
        "score": f.score,
        "feedback_category": f.feedback_category,
        "comment": f.comment,
        "resolved_confirmed": f.resolved_confirmed,
        "dissatisfied_flag": f.dissatisfied_flag,
        "policy_version_id": f.policy_version_id,
        "created_at": f.created_at,
        "updated_at": f.updated_at,
    }


def register_phase4a_routes(
    router: APIRouter,
    *,
    principal_dependency: Callable[..., Any],
    knowledge_service: Any = None,
    feedback_service: Any = None,
    reporting_service: Any = None,
) -> None:
    """Mount Phase 4A KB (Group 11 + retire), Reports/Dashboard (Group 12) & Feedback/Audit (Group 13)."""

    # ---- Group 11: Knowledge Base ----

    @router.get("/kb/articles", response_model=List[KnowledgeArticleView])
    async def search_published_kb_articles(
        response: Response,
        q: Optional[str] = Query(default=None, max_length=200),
        locale: str = Query(default="en-IN", min_length=2, max_length=16),
        category_id: Optional[str] = Query(default=None, max_length=64),
        domain_category: Optional[DomainCategory] = Query(default=None),
        limit: int = Query(default=20, ge=1, le=50),
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> List[Dict[str, Any]]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(knowledge_service, "KnowledgeBaseService")
        try:
            items = await svc.search_published(
                principal,
                query=q,
                locale=locale,
                category_id=category_id,
                domain_category=domain_category,
                limit=limit,
            )
            return [_kb_view(a) for a in items]
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get("/kb/articles/{slug}", response_model=KnowledgeArticleView)
    async def get_published_kb_article(
        slug: str,
        response: Response,
        locale: str = Query(default="en-IN", min_length=2, max_length=16),
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(knowledge_service, "KnowledgeBaseService")
        try:
            art = await svc.get_published_by_slug(principal, slug, locale=locale)
            return _kb_view(art)
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get("/admin/kb/articles", response_model=List[KnowledgeArticleView])
    async def admin_list_kb_articles(
        response: Response,
        state: Optional[KnowledgeArticleState] = Query(default=None),
        audience: Optional[KnowledgeAudience] = Query(default=None),
        category_id: Optional[str] = Query(default=None, max_length=64),
        locale: Optional[str] = Query(default=None, max_length=16),
        limit: int = Query(default=100, ge=1, le=200),
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> List[Dict[str, Any]]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(knowledge_service, "KnowledgeBaseService")
        try:
            items = await svc.admin_list_articles(
                principal, state=state, audience=audience, category_id=category_id, locale=locale, limit=limit
            )
            return [_kb_view(a) for a in items]
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.post("/admin/kb/articles", response_model=KnowledgeArticleView, status_code=201)
    async def admin_create_kb_article_draft(
        body: KnowledgeArticleDraftBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(knowledge_service, "KnowledgeBaseService")
        try:
            art = await svc.create_draft(
                principal,
                slug=body.slug,
                title=body.title,
                body=body.body,
                summary=body.summary,
                keywords=body.keywords,
                category_id=body.category_id,
                domain_category=body.domain_category,
                locale=body.locale,
                audience=body.audience,
                related_actions=body.related_actions,
                effective_from=body.effective_from,
                effective_until=body.effective_until,
                review_notes=body.review_notes,
                is_test_content=body.is_test_content,
            )
            return _kb_view(art)
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.put("/admin/kb/articles/{article_id}", response_model=KnowledgeArticleView)
    async def admin_update_kb_article_draft(
        article_id: str,
        body: KnowledgeArticleUpdateBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(knowledge_service, "KnowledgeBaseService")
        try:
            validate_safe_id(article_id, "article_id")
            art = await svc.update_draft(
                principal,
                article_id,
                title=body.title,
                body=body.body,
                summary=body.summary,
                keywords=body.keywords,
                category_id=body.category_id,
                domain_category=body.domain_category,
                audience=body.audience,
                related_actions=body.related_actions,
                effective_from=body.effective_from,
                effective_until=body.effective_until,
                review_notes=body.review_notes,
                expected_row_version=body.expected_row_version,
            )
            return _kb_view(art)
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.post("/admin/kb/articles/{article_id}/publish", response_model=KnowledgeArticleView)
    async def admin_publish_kb_article(
        article_id: str,
        body: KnowledgeVersionActionBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(knowledge_service, "KnowledgeBaseService")
        try:
            validate_safe_id(article_id, "article_id")
            art = await svc.publish_article(
                principal, article_id, expected_row_version=body.expected_row_version
            )
            return _kb_view(art)
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.post("/admin/kb/articles/{article_id}/retire", response_model=KnowledgeArticleView)
    async def admin_retire_kb_article(
        article_id: str,
        body: KnowledgeVersionActionBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(knowledge_service, "KnowledgeBaseService")
        try:
            validate_safe_id(article_id, "article_id")
            art = await svc.retire_article(
                principal, article_id, expected_row_version=body.expected_row_version
            )
            return _kb_view(art)
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    # ---- Group 13 Remaining: Customer Feedback & Ticket Audit Timeline ----

    @router.post("/customer/tickets/{ticket_id}/feedback", response_model=CustomerFeedbackView)
    async def submit_customer_ticket_feedback(
        ticket_id: str,
        body: CustomerFeedbackSubmitBody,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(feedback_service, "FeedbackService")
        try:
            validate_safe_id(ticket_id, "ticket_id")
            fb, created = await svc.submit_feedback(
                principal,
                ticket_id,
                score=body.score,
                feedback_category=body.feedback_category,
                comment=body.comment,
                resolved_confirmed=body.resolved_confirmed,
                idempotency_key=body.idempotency_key,
            )
            if created:
                response.status_code = 201
            return _fb_view(fb)
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get("/customer/tickets/{ticket_id}/feedback", response_model=List[CustomerFeedbackView])
    async def get_customer_ticket_feedback(
        ticket_id: str,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> List[Dict[str, Any]]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(feedback_service, "FeedbackService")
        try:
            validate_safe_id(ticket_id, "ticket_id")
            rows = await svc.get_ticket_feedback(principal, ticket_id)
            return [_fb_view(r) for r in rows]
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get("/admin/tickets/{ticket_id}/audit")
    async def get_ticket_audit_timeline(
        ticket_id: str,
        response: Response,
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> List[Dict[str, Any]]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(reporting_service, "ReportingService")
        try:
            validate_safe_id(ticket_id, "ticket_id")
            return await svc.get_ticket_audit_timeline(principal, ticket_id)
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    # ---- Group 12: Reports & Dashboard (8 Endpoints) ----

    @router.get("/admin/dashboard/summary")
    async def get_admin_dashboard_summary(
        response: Response,
        partner_id: Optional[str] = Query(default=None, max_length=64),
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(reporting_service, "ReportingService")
        try:
            return await svc.dashboard_summary(principal, partner_id=partner_id)
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get("/admin/reports/volume")
    async def get_ticket_volume_report(
        response: Response,
        from_utc: str = Query(...),
        to_utc: str = Query(...),
        timezone_name: str = Query(default="UTC"),
        category_id: Optional[str] = Query(default=None),
        priority: Optional[str] = Query(default=None),
        queue_id: Optional[str] = Query(default=None),
        assigned_agent_id: Optional[str] = Query(default=None),
        partner_id: Optional[str] = Query(default=None),
        status: Optional[str] = Query(default=None),
        channel: Optional[str] = Query(default=None),
        limit: int = Query(default=100, ge=1, le=200),
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(reporting_service, "ReportingService")
        try:
            return await svc.volume_report(
                principal,
                from_utc=from_utc,
                to_utc=to_utc,
                timezone_name=timezone_name,
                category_id=category_id,
                priority=priority,
                queue_id=queue_id,
                assigned_agent_id=assigned_agent_id,
                partner_id=partner_id,
                status=status,
                channel=channel,
                limit=limit,
            )
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get("/admin/reports/sla-compliance")
    async def get_sla_compliance_report(
        response: Response,
        from_utc: str = Query(...),
        to_utc: str = Query(...),
        timezone_name: str = Query(default="UTC"),
        queue_id: Optional[str] = Query(default=None),
        priority: Optional[str] = Query(default=None),
        partner_id: Optional[str] = Query(default=None),
        sla_state: Optional[str] = Query(default=None),
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(reporting_service, "ReportingService")
        try:
            return await svc.sla_compliance_report(
                principal,
                from_utc=from_utc,
                to_utc=to_utc,
                timezone_name=timezone_name,
                queue_id=queue_id,
                priority=priority,
                partner_id=partner_id,
                sla_state=sla_state,
            )
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get("/admin/reports/partners")
    async def get_partner_scorecard_report(
        response: Response,
        from_utc: str = Query(...),
        to_utc: str = Query(...),
        timezone_name: str = Query(default="UTC"),
        partner_id: Optional[str] = Query(default=None),
        limit: int = Query(default=100, ge=1, le=200),
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(reporting_service, "ReportingService")
        try:
            return await svc.partners_report(
                principal, from_utc=from_utc, to_utc=to_utc, timezone_name=timezone_name, partner_id=partner_id, limit=limit
            )
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get("/admin/reports/skus")
    async def get_sku_complaints_report(
        response: Response,
        from_utc: str = Query(...),
        to_utc: str = Query(...),
        timezone_name: str = Query(default="UTC"),
        partner_id: Optional[str] = Query(default=None),
        limit: int = Query(default=50, ge=1, le=200),
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(reporting_service, "ReportingService")
        try:
            return await svc.skus_report(
                principal, from_utc=from_utc, to_utc=to_utc, timezone_name=timezone_name, partner_id=partner_id, limit=limit
            )
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get("/admin/reports/financial-exposure")
    async def get_financial_exposure_report(
        response: Response,
        from_utc: str = Query(...),
        to_utc: str = Query(...),
        timezone_name: str = Query(default="UTC"),
        partner_id: Optional[str] = Query(default=None),
        action_type: Optional[str] = Query(default=None),
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(reporting_service, "ReportingService")
        try:
            return await svc.financial_exposure_report(
                principal,
                from_utc=from_utc,
                to_utc=to_utc,
                timezone_name=timezone_name,
                partner_id=partner_id,
                action_type=action_type,
            )
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get("/admin/reports/automation")
    async def get_automation_report(
        response: Response,
        from_utc: str = Query(...),
        to_utc: str = Query(...),
        timezone_name: str = Query(default="UTC"),
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(reporting_service, "ReportingService")
        try:
            return await svc.automation_report(
                principal, from_utc=from_utc, to_utc=to_utc, timezone_name=timezone_name
            )
        except SupportError as exc:
            raise _to_http_exception(exc) from None

    @router.get("/admin/reports/csat")
    async def get_csat_report(
        response: Response,
        from_utc: str = Query(...),
        to_utc: str = Query(...),
        timezone_name: str = Query(default="UTC"),
        partner_id: Optional[str] = Query(default=None),
        category_id: Optional[str] = Query(default=None),
        principal: SupportPrincipal = Depends(principal_dependency),
    ) -> Dict[str, Any]:
        response.headers["Cache-Control"] = "no-store"
        svc = _require_svc(reporting_service, "ReportingService")
        try:
            return await svc.csat_report(
                principal,
                from_utc=from_utc,
                to_utc=to_utc,
                timezone_name=timezone_name,
                partner_id=partner_id,
                category_id=category_id,
            )
        except SupportError as exc:
            raise _to_http_exception(exc) from None
