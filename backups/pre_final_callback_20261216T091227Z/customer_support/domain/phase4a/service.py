"""Phase 4A Services: Knowledge Base, Customer Feedback & Reporting (Python 3.9)."""
from datetime import datetime, timezone
from typing import Any, Callable, Dict, FrozenSet, List, Optional, Sequence, Tuple
import uuid
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from customer_support.domain.enums import (
    DomainCategory,
    KnowledgeArticleState,
    KnowledgeAudience,
    SupportRole,
    TicketStatus,
)
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    ConcurrencyConflictError,
    EntityNotFoundError,
    OwnershipMismatchError,
    ValidationError,
)
from customer_support.domain.models import SupportPrincipal
from customer_support.domain.phase4a_models import (
    CustomerFeedback,
    FeedbackPolicyConfig,
    KnowledgeArticle,
)
from customer_support.middleware.audit import build_audit_entry
from customer_support.middleware.authorization import (
    INTERNAL_AGENT_ROLES,
    PARTNER_ROLES,
    require_authenticated,
    require_roles,
)
from customer_support.persistence.phase4a_repositories import Phase4ARepository
from customer_support.persistence.repositories import TicketRepository


KB_ADMIN_EDITOR_ROLES: FrozenSet[SupportRole] = frozenset(
    {
        SupportRole.OPERATIONS_ADMIN,
        SupportRole.SUPPORT_SUPERVISOR,
        SupportRole.COMPLIANCE_OFFICER,
        SupportRole.TECHNICAL_ADMIN,
        SupportRole.SUPER_ADMIN,
    }
)
KB_PUBLISHER_ROLES: FrozenSet[SupportRole] = frozenset(
    {
        SupportRole.SUPPORT_SUPERVISOR,
        SupportRole.COMPLIANCE_OFFICER,
        SupportRole.SUPER_ADMIN,
    }
)
REPORT_SUPERVISOR_ROLES: FrozenSet[SupportRole] = frozenset(
    {
        SupportRole.SUPPORT_SUPERVISOR,
        SupportRole.OPERATIONS_ADMIN,
        SupportRole.FINANCE_ADMIN,
        SupportRole.TECHNICAL_ADMIN,
        SupportRole.COMPLIANCE_OFFICER,
        SupportRole.SUPER_ADMIN,
    }
)
FINANCE_REPORT_ROLES: FrozenSet[SupportRole] = frozenset(
    {
        SupportRole.FINANCE_ADMIN,
        SupportRole.SUPER_ADMIN,
    }
)


def _utc_now() -> datetime:
    return datetime.now(timezone.utc)


def _fmt(dt: datetime) -> str:
    return dt.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _parse_utc(raw: str) -> datetime:
    s = raw.strip()
    if s.endswith("Z"):
        s = s[:-1] + "+00:00"
    try:
        dt = datetime.fromisoformat(s)
    except ValueError as exc:
        raise ValidationError(f"Invalid ISO-8601 timestamp '{raw}'") from exc
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


def _validate_window(
    from_utc: str, to_utc: str, timezone_name: str
) -> Tuple[str, str]:
    try:
        ZoneInfo(timezone_name)
    except (ZoneInfoNotFoundError, Exception) as exc:
        raise ValidationError(f"Invalid IANA timezone '{timezone_name}'") from exc
    d1 = _parse_utc(from_utc)
    d2 = _parse_utc(to_utc)
    if d1 > d2:
        raise ValidationError("from_utc must be <= to_utc")
    if (d2 - d1).days > 366:
        raise ValidationError("Reporting date window cannot exceed 366 days")
    return _fmt(d1), _fmt(d2)


def _audiences_for_principal(principal: SupportPrincipal) -> Tuple[str, ...]:
    if principal.role in {SupportRole.CUSTOMER, SupportRole.UNVERIFIED_INTAKE}:
        return (KnowledgeAudience.CUSTOMER.value,)
    if principal.role in PARTNER_ROLES:
        return (KnowledgeAudience.CUSTOMER.value, KnowledgeAudience.PARTNER.value)
    if principal.role in {SupportRole.COMPLIANCE_OFFICER, SupportRole.SUPER_ADMIN}:
        return tuple(a.value for a in KnowledgeAudience)
    if principal.role in INTERNAL_AGENT_ROLES:
        return (
            KnowledgeAudience.CUSTOMER.value,
            KnowledgeAudience.PARTNER.value,
            KnowledgeAudience.INTERNAL_AGENT.value,
        )
    return ()


class KnowledgeBaseService:
    """Admin-managed, audience-isolated, versioned Knowledge Base with deterministic keyword retrieval."""

    def __init__(
        self,
        repo: Phase4ARepository,
        *,
        clock: Callable[[], datetime] = _utc_now,
    ) -> None:
        self.repo = repo
        self.clock = clock

    async def create_draft(
        self,
        principal: Optional[SupportPrincipal],
        *,
        slug: str,
        title: str,
        body: str,
        summary: str = "",
        keywords: Sequence[str] = (),
        category_id: Optional[str] = None,
        domain_category: Optional[DomainCategory] = None,
        locale: str = "en-IN",
        audience: KnowledgeAudience = KnowledgeAudience.CUSTOMER,
        related_actions: Sequence[str] = (),
        effective_from: Optional[str] = None,
        effective_until: Optional[str] = None,
        review_notes: Optional[str] = None,
        is_test_content: bool = False,
        correlation_id: Optional[str] = None,
    ) -> KnowledgeArticle:
        verified = require_roles(principal, KB_ADMIN_EDITOR_ROLES)
        now_s = _fmt(self.clock())
        aid = f"kb_{uuid.uuid4().hex[:14]}"
        art = KnowledgeArticle(
            id=aid,
            slug=slug.strip().lower(),
            title=title,
            body=body,
            summary=summary,
            keywords=tuple(k.strip().lower() for k in keywords if k.strip()),
            category_id=category_id,
            domain_category=domain_category,
            locale=locale.strip(),
            version=1,
            state=KnowledgeArticleState.DRAFT,
            audience=audience,
            related_actions=tuple(related_actions),
            effective_from=effective_from,
            effective_until=effective_until,
            review_notes=review_notes,
            is_test_content=is_test_content,
            row_version=1,
            created_by=verified.actor_id,
            created_at=now_s,
            updated_at=now_s,
        )
        return await self.repo.create_article_draft(
            art,
            audit_entry=build_audit_entry(
                principal=verified,
                action="KB_ARTICLE_DRAFT_CREATED",
                entity_type="KNOWLEDGE_ARTICLE",
                entity_id=aid,
                correlation_id=correlation_id or uuid.uuid4().hex,
                diff={"slug": art.slug, "locale": art.locale, "audience": art.audience.value},
            ),
        )

    async def update_draft(
        self,
        principal: Optional[SupportPrincipal],
        article_id: str,
        *,
        title: str,
        body: str,
        summary: str = "",
        keywords: Sequence[str] = (),
        category_id: Optional[str] = None,
        domain_category: Optional[DomainCategory] = None,
        audience: KnowledgeAudience = KnowledgeAudience.CUSTOMER,
        related_actions: Sequence[str] = (),
        effective_from: Optional[str] = None,
        effective_until: Optional[str] = None,
        review_notes: Optional[str] = None,
        expected_row_version: int,
        correlation_id: Optional[str] = None,
    ) -> KnowledgeArticle:
        verified = require_roles(principal, KB_ADMIN_EDITOR_ROLES)
        KnowledgeArticle(
            id=article_id,
            slug="valid-check",
            title=title,
            body=body,
            summary=summary,
            keywords=tuple(k.strip().lower() for k in keywords if k.strip()),
            category_id=category_id,
            domain_category=domain_category,
            locale="en-IN",
            version=1,
            state=KnowledgeArticleState.DRAFT,
            audience=audience,
            effective_from=effective_from,
            effective_until=effective_until,
            created_by=verified.actor_id,
        )
        return await self.repo.update_article_draft(
            article_id,
            title=title,
            body=body,
            summary=summary,
            keywords=tuple(k.strip().lower() for k in keywords if k.strip()),
            category_id=category_id,
            domain_category=domain_category.value if domain_category else None,
            audience=audience.value,
            related_actions=tuple(related_actions),
            effective_from=effective_from,
            effective_until=effective_until,
            review_notes=review_notes,
            expected_row_version=expected_row_version,
            updated_at=_fmt(self.clock()),
            audit_entry=build_audit_entry(
                principal=verified,
                action="KB_ARTICLE_DRAFT_UPDATED",
                entity_type="KNOWLEDGE_ARTICLE",
                entity_id=article_id,
                correlation_id=correlation_id or uuid.uuid4().hex,
                diff={"expected_row_version": expected_row_version},
            ),
        )

    async def publish_article(
        self,
        principal: Optional[SupportPrincipal],
        article_id: str,
        *,
        expected_row_version: int,
        correlation_id: Optional[str] = None,
    ) -> KnowledgeArticle:
        verified = require_roles(principal, KB_PUBLISHER_ROLES)
        now_s = _fmt(self.clock())
        return await self.repo.publish_article(
            article_id,
            published_by=verified.actor_id,
            published_at=now_s,
            expected_row_version=expected_row_version,
            audit_entry=build_audit_entry(
                principal=verified,
                action="KB_ARTICLE_PUBLISHED",
                entity_type="KNOWLEDGE_ARTICLE",
                entity_id=article_id,
                correlation_id=correlation_id or uuid.uuid4().hex,
                diff={"published_at": now_s},
            ),
        )

    async def retire_article(
        self,
        principal: Optional[SupportPrincipal],
        article_id: str,
        *,
        expected_row_version: int,
        correlation_id: Optional[str] = None,
    ) -> KnowledgeArticle:
        verified = require_roles(principal, KB_PUBLISHER_ROLES)
        now_s = _fmt(self.clock())
        return await self.repo.retire_article(
            article_id,
            retired_at=now_s,
            expected_row_version=expected_row_version,
            audit_entry=build_audit_entry(
                principal=verified,
                action="KB_ARTICLE_RETIRED",
                entity_type="KNOWLEDGE_ARTICLE",
                entity_id=article_id,
                correlation_id=correlation_id or uuid.uuid4().hex,
                diff={"retired_at": now_s},
            ),
        )

    async def admin_list_articles(
        self,
        principal: Optional[SupportPrincipal],
        *,
        state: Optional[KnowledgeArticleState] = None,
        audience: Optional[KnowledgeAudience] = None,
        category_id: Optional[str] = None,
        locale: Optional[str] = None,
        limit: int = 100,
    ) -> List[KnowledgeArticle]:
        require_roles(principal, INTERNAL_AGENT_ROLES)
        return await self.repo.list_articles(
            state=state.value if state else None,
            audience=audience.value if audience else None,
            category_id=category_id,
            locale=locale,
            limit=limit,
        )

    async def search_published(
        self,
        principal: Optional[SupportPrincipal],
        *,
        query: Optional[str] = None,
        locale: str = "en-IN",
        category_id: Optional[str] = None,
        domain_category: Optional[DomainCategory] = None,
        limit: int = 20,
    ) -> List[KnowledgeArticle]:
        verified = require_authenticated(principal)
        allowed = _audiences_for_principal(verified)
        return await self.repo.search_published_articles(
            query=query,
            locale=locale,
            allowed_audiences=allowed,
            category_id=category_id,
            domain_category=domain_category.value if domain_category else None,
            as_of_utc=_fmt(self.clock()),
            limit=min(50, max(1, limit)),
        )

    async def get_published_by_slug(
        self,
        principal: Optional[SupportPrincipal],
        slug: str,
        *,
        locale: str = "en-IN",
    ) -> KnowledgeArticle:
        verified = require_authenticated(principal)
        allowed = _audiences_for_principal(verified)
        art = await self.repo.get_published_article_by_slug(
            slug.strip().lower(),
            locale=locale,
            allowed_audiences=allowed,
            as_of_utc=_fmt(self.clock()),
        )
        if art is None:
            raise EntityNotFoundError("Published knowledge article not available for this audience")
        return art


class FeedbackService:
    """Customer Satisfaction (CSAT) & feedback tied to ticket resolution cycle & policy."""

    def __init__(
        self,
        repo: Phase4ARepository,
        ticket_repo: TicketRepository,
        *,
        policy: Optional[FeedbackPolicyConfig] = None,
        clock: Callable[[], datetime] = _utc_now,
    ) -> None:
        self.repo = repo
        self.ticket_repo = ticket_repo
        self.policy = policy or FeedbackPolicyConfig()
        self.clock = clock

    async def submit_feedback(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
        *,
        score: int,
        feedback_category: str = "OVERALL",
        comment: Optional[str] = None,
        resolved_confirmed: bool = False,
        idempotency_key: str,
        correlation_id: Optional[str] = None,
    ) -> Tuple[CustomerFeedback, bool]:
        verified = require_roles(principal, frozenset({SupportRole.CUSTOMER}))
        if score < self.policy.min_score or score > self.policy.max_score:
            raise ValidationError(
                f"Feedback score must be between {self.policy.min_score} and {self.policy.max_score}"
            )
        ticket = await self.ticket_repo.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError("Ticket not found")
        if ticket.customer_id != verified.actor_id:
            raise OwnershipMismatchError("Customer cannot submit feedback on another customer's ticket")
        if ticket.status not in {TicketStatus.RESOLVED, TicketStatus.CLOSED}:
            raise ConcurrencyConflictError("CSAT feedback requires ticket to be RESOLVED or CLOSED")

        now_dt = self.clock()
        ref_ts = ticket.resolved_at or ticket.closed_at or ticket.updated_at
        if ref_ts:
            age_s = (now_dt - _parse_utc(ref_ts)).total_seconds()
            if age_s > self.policy.feedback_window_seconds:
                raise ConcurrencyConflictError("Feedback submission window has expired for this resolution")

        history = await self.ticket_repo.list_status_history(ticket_id)
        cycles = sum(
            1 for h in history if h.to_status == TicketStatus.RESOLVED
        )
        res_cycle = max(1, cycles)
        dissat = score <= self.policy.dissatisfied_threshold
        now_s = _fmt(now_dt)
        fb = CustomerFeedback(
            id=f"fb_{uuid.uuid4().hex[:14]}",
            ticket_id=ticket_id,
            customer_id=verified.actor_id,
            resolution_cycle=res_cycle,
            score=score,
            feedback_category=feedback_category.strip().upper(),
            comment=comment.strip()[:2000] if comment else None,
            resolved_confirmed=resolved_confirmed,
            dissatisfied_flag=dissat,
            policy_version_id=self.policy.policy_version_id,
            idempotency_key=idempotency_key,
            created_at=now_s,
            updated_at=now_s,
            metadata={"ticket_status": ticket.status.value},
        )
        outbox_ev: Optional[Dict[str, Any]] = None
        if dissat and self.policy.trigger_review_on_dissatisfied:
            outbox_ev = {
                "id": f"out_fb_{uuid.uuid4().hex[:12]}",
                "aggregate_type": "TICKET",
                "aggregate_id": ticket_id,
                "event_type": "CUSTOMER_FEEDBACK_DISSATISFIED",
                "dedupe_key": f"FB_DISSAT:{ticket_id}:{res_cycle}",
                "correlation_id": correlation_id or uuid.uuid4().hex,
                "payload": {
                    "ticket_id": ticket_id,
                    "resolution_cycle": res_cycle,
                    "score": score,
                },
                "created_at": now_s,
            }
        # Never automatically execute refunds or bypass reopening policy here!
        return await self.repo.upsert_feedback(
            fb,
            allow_update=self.policy.allow_update,
            audit_entry=build_audit_entry(
                principal=verified,
                action="CUSTOMER_FEEDBACK_SUBMITTED",
                entity_type="CUSTOMER_FEEDBACK",
                entity_id=fb.id,
                ticket_id=ticket_id,
                correlation_id=correlation_id or uuid.uuid4().hex,
                diff={"score": score, "cycle": res_cycle, "dissatisfied": dissat},
            ),
            outbox_event=outbox_ev,
        )

    async def get_ticket_feedback(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
    ) -> List[CustomerFeedback]:
        verified = require_authenticated(principal)
        ticket = await self.ticket_repo.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError("Ticket not found")
        if verified.role == SupportRole.CUSTOMER:
            if ticket.customer_id != verified.actor_id:
                raise OwnershipMismatchError("Customer cannot view another customer's feedback")
        elif verified.role in PARTNER_ROLES:
            raise AuthorizationDeniedError("Partners cannot inspect customer feedback records directly")
        elif verified.role in INTERNAL_AGENT_ROLES and verified.partner_ids:
            linked = {ln.partner_id for ln in ticket.entity_links if ln.partner_id}
            if not linked.intersection(verified.partner_ids):
                raise AuthorizationDeniedError("Partner scope denied for feedback")
        elif verified.role not in INTERNAL_AGENT_ROLES:
            raise AuthorizationDeniedError("Unauthorized for feedback read")
        return await self.repo.get_feedback_for_ticket(ticket_id)


class ReportingService:
    """RBAC-enforced operational, partner-isolated, financial, and audit reporting."""

    def __init__(
        self,
        repo: Phase4ARepository,
        ticket_repo: TicketRepository,
        *,
        clock: Callable[[], datetime] = _utc_now,
    ) -> None:
        self.repo = repo
        self.ticket_repo = ticket_repo
        self.clock = clock

    @staticmethod
    def _partner_filter(verified: SupportPrincipal, requested_partner_id: Optional[str]) -> Optional[str]:
        if verified.role in PARTNER_ROLES or verified.partner_ids:
            if not verified.partner_ids:
                raise AuthorizationDeniedError("Partner scope required")
            if requested_partner_id:
                if requested_partner_id not in verified.partner_ids:
                    raise AuthorizationDeniedError("Cross-partner report access denied")
                return requested_partner_id
            if len(verified.partner_ids) == 1:
                return next(iter(verified.partner_ids))
            raise AuthorizationDeniedError("Explicit partner_id filter required for multi-partner principal")
        return requested_partner_id

    async def dashboard_summary(
        self, principal: Optional[SupportPrincipal], *, partner_id: Optional[str] = None
    ) -> Dict[str, Any]:
        verified = require_roles(principal, INTERNAL_AGENT_ROLES | PARTNER_ROLES)
        pf = self._partner_filter(verified, partner_id)
        return await self.repo.dashboard_summary(partner_id=pf)

    async def volume_report(
        self,
        principal: Optional[SupportPrincipal],
        *,
        from_utc: str,
        to_utc: str,
        timezone_name: str = "UTC",
        category_id: Optional[str] = None,
        priority: Optional[str] = None,
        queue_id: Optional[str] = None,
        assigned_agent_id: Optional[str] = None,
        partner_id: Optional[str] = None,
        status: Optional[str] = None,
        channel: Optional[str] = None,
        limit: int = 100,
    ) -> Dict[str, Any]:
        verified = require_roles(principal, REPORT_SUPERVISOR_ROLES)
        pf = self._partner_filter(verified, partner_id)
        f_s, t_s = _validate_window(from_utc, to_utc, timezone_name)
        return await self.repo.report_volume(
            from_utc=f_s,
            to_utc=t_s,
            category_id=category_id,
            priority=priority,
            queue_id=queue_id,
            assigned_agent_id=assigned_agent_id,
            partner_id=pf,
            status=status,
            channel=channel,
            timezone_name=timezone_name,
            now_utc=_fmt(self.clock()),
            limit=limit,
        )

    async def sla_compliance_report(
        self,
        principal: Optional[SupportPrincipal],
        *,
        from_utc: str,
        to_utc: str,
        timezone_name: str = "UTC",
        queue_id: Optional[str] = None,
        priority: Optional[str] = None,
        partner_id: Optional[str] = None,
        sla_state: Optional[str] = None,
    ) -> Dict[str, Any]:
        verified = require_roles(principal, REPORT_SUPERVISOR_ROLES)
        pf = self._partner_filter(verified, partner_id)
        f_s, t_s = _validate_window(from_utc, to_utc, timezone_name)
        return await self.repo.report_sla_compliance(
            from_utc=f_s,
            to_utc=t_s,
            queue_id=queue_id,
            priority=priority,
            partner_id=pf,
            sla_state=sla_state,
            timezone_name=timezone_name,
        )

    async def partners_report(
        self,
        principal: Optional[SupportPrincipal],
        *,
        from_utc: str,
        to_utc: str,
        timezone_name: str = "UTC",
        partner_id: Optional[str] = None,
        limit: int = 100,
    ) -> Dict[str, Any]:
        verified = require_roles(
            principal,
            frozenset(
                {
                    SupportRole.OPERATIONS_ADMIN,
                    SupportRole.FINANCE_ADMIN,
                    SupportRole.SUPPORT_SUPERVISOR,
                    SupportRole.SUPER_ADMIN,
                }
            )
            | PARTNER_ROLES,
        )
        pf = self._partner_filter(verified, partner_id)
        f_s, t_s = _validate_window(from_utc, to_utc, timezone_name)
        return await self.repo.report_partners(
            from_utc=f_s, to_utc=t_s, partner_id=pf, timezone_name=timezone_name, limit=limit
        )

    async def skus_report(
        self,
        principal: Optional[SupportPrincipal],
        *,
        from_utc: str,
        to_utc: str,
        timezone_name: str = "UTC",
        partner_id: Optional[str] = None,
        limit: int = 50,
    ) -> Dict[str, Any]:
        verified = require_roles(
            principal,
            frozenset(
                {
                    SupportRole.OPERATIONS_ADMIN,
                    SupportRole.COMPLIANCE_OFFICER,
                    SupportRole.SUPER_ADMIN,
                }
            ),
        )
        pf = self._partner_filter(verified, partner_id)
        f_s, t_s = _validate_window(from_utc, to_utc, timezone_name)
        return await self.repo.report_skus(from_utc=f_s, to_utc=t_s, partner_id=pf, limit=limit)

    async def financial_exposure_report(
        self,
        principal: Optional[SupportPrincipal],
        *,
        from_utc: str,
        to_utc: str,
        timezone_name: str = "UTC",
        partner_id: Optional[str] = None,
        action_type: Optional[str] = None,
    ) -> Dict[str, Any]:
        verified = require_roles(principal, FINANCE_REPORT_ROLES)
        pf = self._partner_filter(verified, partner_id)
        f_s, t_s = _validate_window(from_utc, to_utc, timezone_name)
        return await self.repo.report_financial_exposure(
            from_utc=f_s,
            to_utc=t_s,
            partner_id=pf,
            action_type=action_type,
            timezone_name=timezone_name,
        )

    async def automation_report(
        self,
        principal: Optional[SupportPrincipal],
        *,
        from_utc: str,
        to_utc: str,
        timezone_name: str = "UTC",
    ) -> Dict[str, Any]:
        require_roles(
            principal,
            frozenset({SupportRole.TECHNICAL_ADMIN, SupportRole.OPERATIONS_ADMIN, SupportRole.SUPER_ADMIN}),
        )
        f_s, t_s = _validate_window(from_utc, to_utc, timezone_name)
        return await self.repo.report_automation(from_utc=f_s, to_utc=t_s)

    async def csat_report(
        self,
        principal: Optional[SupportPrincipal],
        *,
        from_utc: str,
        to_utc: str,
        timezone_name: str = "UTC",
        partner_id: Optional[str] = None,
        category_id: Optional[str] = None,
    ) -> Dict[str, Any]:
        verified = require_roles(principal, REPORT_SUPERVISOR_ROLES)
        pf = self._partner_filter(verified, partner_id)
        f_s, t_s = _validate_window(from_utc, to_utc, timezone_name)
        return await self.repo.report_csat(
            from_utc=f_s, to_utc=t_s, partner_id=pf, category_id=category_id, timezone_name=timezone_name
        )

    async def get_ticket_audit_timeline(
        self,
        principal: Optional[SupportPrincipal],
        ticket_id: str,
    ) -> List[Dict[str, Any]]:
        verified = require_roles(principal, INTERNAL_AGENT_ROLES)
        ticket = await self.ticket_repo.get_ticket(ticket_id)
        if ticket is None:
            raise EntityNotFoundError("Ticket not found")
        if verified.partner_ids:
            linked = {ln.partner_id for ln in ticket.entity_links if ln.partner_id}
            if not linked.intersection(verified.partner_ids):
                raise AuthorizationDeniedError("Partner scope denied for ticket audit timeline")
        entries = await self.ticket_repo.list_audit_entries(ticket_id=ticket_id)
        full_access = verified.role in REPORT_SUPERVISOR_ROLES
        out: List[Dict[str, Any]] = []
        for e in entries:
            if verified.partner_ids and e.partner_id and e.partner_id not in verified.partner_ids:
                continue
            out.append(
                {
                    "id": e.id,
                    "action": e.action,
                    "actor_id": e.actor_id if full_access else None,
                    "actor_role": e.actor_role,
                    "entity_type": e.entity_type,
                    "entity_id": e.entity_id,
                    "occurred_at": e.occurred_at,
                    "diff": e.diff if full_access else {"redacted": True},
                }
            )
        return out
