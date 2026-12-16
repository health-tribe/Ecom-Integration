"""Repository Protocols for Phase 4A Knowledge Base, CSAT Feedback & Operational/Financial Reporting (Python 3.9)."""
from typing import Any, Dict, List, Optional, Protocol, Sequence, Tuple, Union

from customer_support.domain.models import AuditLogEntry
from customer_support.domain.phase4a_models import CustomerFeedback, KnowledgeArticle


class Phase4ARepository(Protocol):
    async def create_article_draft(
        self,
        article: KnowledgeArticle,
        *,
        audit_entry: Optional[Union[AuditLogEntry, Dict[str, Any]]] = None,
    ) -> KnowledgeArticle:
        ...

    async def update_article_draft(
        self,
        article_id: str,
        *,
        title: str,
        body: str,
        summary: str,
        keywords: Tuple[str, ...],
        category_id: Optional[str],
        domain_category: Optional[str],
        audience: str,
        related_actions: Tuple[str, ...],
        effective_from: Optional[str],
        effective_until: Optional[str],
        review_notes: Optional[str],
        expected_row_version: int,
        updated_at: str,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> KnowledgeArticle:
        ...

    async def publish_article(
        self,
        article_id: str,
        *,
        published_by: str,
        published_at: str,
        expected_row_version: int,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> KnowledgeArticle:
        ...

    async def retire_article(
        self,
        article_id: str,
        *,
        retired_at: str,
        expected_row_version: int,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> KnowledgeArticle:
        ...

    async def get_article(self, article_id: str) -> Optional[KnowledgeArticle]:
        ...

    async def get_published_article_by_slug(
        self,
        slug: str,
        *,
        locale: str,
        allowed_audiences: Sequence[str],
        as_of_utc: str,
    ) -> Optional[KnowledgeArticle]:
        ...

    async def list_articles(
        self,
        *,
        state: Optional[str] = None,
        audience: Optional[str] = None,
        category_id: Optional[str] = None,
        locale: Optional[str] = None,
        limit: int = 100,
    ) -> List[KnowledgeArticle]:
        ...

    async def search_published_articles(
        self,
        *,
        query: Optional[str],
        locale: str,
        allowed_audiences: Sequence[str],
        category_id: Optional[str],
        domain_category: Optional[str],
        as_of_utc: str,
        limit: int = 20,
    ) -> List[KnowledgeArticle]:
        ...

    async def upsert_feedback(
        self,
        feedback: CustomerFeedback,
        *,
        allow_update: bool,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
        outbox_event: Optional[Dict[str, Any]] = None,
    ) -> Tuple[CustomerFeedback, bool]:
        ...

    async def get_feedback_for_ticket(
        self, ticket_id: str, *, resolution_cycle: Optional[int] = None
    ) -> List[CustomerFeedback]:
        ...

    async def dashboard_summary(self, *, partner_id: Optional[str] = None) -> Dict[str, Any]:
        ...

    async def report_volume(
        self,
        *,
        from_utc: str,
        to_utc: str,
        category_id: Optional[str] = None,
        priority: Optional[str] = None,
        queue_id: Optional[str] = None,
        assigned_agent_id: Optional[str] = None,
        partner_id: Optional[str] = None,
        status: Optional[str] = None,
        channel: Optional[str] = None,
        timezone_name: str = "UTC",
        now_utc: str = "",
        limit: int = 100,
    ) -> Dict[str, Any]:
        ...

    async def report_sla_compliance(
        self,
        *,
        from_utc: str,
        to_utc: str,
        queue_id: Optional[str] = None,
        priority: Optional[str] = None,
        partner_id: Optional[str] = None,
        sla_state: Optional[str] = None,
        timezone_name: str = "UTC",
    ) -> Dict[str, Any]:
        ...

    async def report_partners(
        self,
        *,
        from_utc: str,
        to_utc: str,
        partner_id: Optional[str] = None,
        timezone_name: str = "UTC",
        limit: int = 100,
    ) -> Dict[str, Any]:
        ...

    async def report_skus(
        self,
        *,
        from_utc: str,
        to_utc: str,
        partner_id: Optional[str] = None,
        limit: int = 50,
    ) -> Dict[str, Any]:
        ...

    async def report_financial_exposure(
        self,
        *,
        from_utc: str,
        to_utc: str,
        partner_id: Optional[str] = None,
        action_type: Optional[str] = None,
        timezone_name: str = "UTC",
    ) -> Dict[str, Any]:
        ...

    async def report_automation(
        self,
        *,
        from_utc: str,
        to_utc: str,
    ) -> Dict[str, Any]:
        ...

    async def report_csat(
        self,
        *,
        from_utc: str,
        to_utc: str,
        partner_id: Optional[str] = None,
        category_id: Optional[str] = None,
        timezone_name: str = "UTC",
    ) -> Dict[str, Any]:
        ...
