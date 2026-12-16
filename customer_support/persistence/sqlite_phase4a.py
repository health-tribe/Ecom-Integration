"""SQLite Reference Repository for Phase 4A KB Articles, Customer Feedback & Reporting (Python 3.9)."""
from datetime import datetime, timezone
import json
import sqlite3
from typing import Any, Dict, List, Optional, Sequence, Tuple, Union

from customer_support.domain.enums import (
    DomainCategory,
    KnowledgeArticleState,
    KnowledgeAudience,
)
from customer_support.domain.errors import (
    ConcurrencyConflictError,
    EntityNotFoundError,
    IdempotencyConflictError,
    ValidationError,
)
from customer_support.domain.models import AuditLogEntry, canonical_json_hash
from customer_support.domain.phase4a_models import CustomerFeedback, KnowledgeArticle
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


PHASE4A_SQLITE_SCHEMA = """
CREATE TABLE IF NOT EXISTS knowledge_articles (
    id TEXT PRIMARY KEY,
    slug TEXT NOT NULL,
    title TEXT NOT NULL,
    body TEXT NOT NULL,
    summary TEXT NOT NULL DEFAULT '',
    keywords_json TEXT NOT NULL DEFAULT '[]',
    category_id TEXT REFERENCES ticket_categories(id),
    domain_category TEXT,
    locale TEXT NOT NULL DEFAULT 'en-IN',
    version INTEGER NOT NULL,
    state TEXT NOT NULL DEFAULT 'DRAFT',
    audience TEXT NOT NULL DEFAULT 'CUSTOMER',
    related_actions_json TEXT NOT NULL DEFAULT '[]',
    effective_from TEXT,
    effective_until TEXT,
    review_notes TEXT,
    is_test_content INTEGER NOT NULL DEFAULT 0,
    row_version INTEGER NOT NULL DEFAULT 1,
    created_by TEXT NOT NULL,
    published_by TEXT,
    published_at TEXT,
    retired_at TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    UNIQUE (slug, locale, version)
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_kb_approved_slug_locale
    ON knowledge_articles (slug, locale)
    WHERE state = 'APPROVED';

CREATE INDEX IF NOT EXISTS idx_kb_retrieval
    ON knowledge_articles (state, audience, locale, category_id);

CREATE TRIGGER IF NOT EXISTS trg_kb_immutable_update
BEFORE UPDATE ON knowledge_articles
WHEN OLD.state IN ('APPROVED', 'RETIRED')
 AND NOT (
     OLD.state = 'APPROVED'
     AND NEW.state = 'RETIRED'
     AND NEW.slug = OLD.slug
     AND NEW.title = OLD.title
     AND NEW.body = OLD.body
     AND NEW.summary = OLD.summary
     AND NEW.keywords_json = OLD.keywords_json
     AND NEW.audience = OLD.audience
     AND NEW.version = OLD.version
 )
BEGIN
    SELECT RAISE(ABORT, 'Published or retired knowledge article versions are immutable');
END;

CREATE TRIGGER IF NOT EXISTS trg_kb_block_delete
BEFORE DELETE ON knowledge_articles
BEGIN
    SELECT RAISE(ABORT, 'Knowledge articles cannot be hard-deleted; use RETIRED state');
END;

CREATE TABLE IF NOT EXISTS customer_feedback (
    id TEXT PRIMARY KEY,
    ticket_id TEXT NOT NULL REFERENCES tickets(id),
    customer_id TEXT NOT NULL,
    resolution_cycle INTEGER NOT NULL DEFAULT 1,
    score INTEGER NOT NULL CHECK (score >= 1),
    feedback_category TEXT NOT NULL DEFAULT 'OVERALL',
    comment TEXT,
    resolved_confirmed INTEGER NOT NULL DEFAULT 0,
    dissatisfied_flag INTEGER NOT NULL DEFAULT 0,
    policy_version_id TEXT NOT NULL,
    idempotency_key TEXT NOT NULL,
    metadata_json TEXT NOT NULL DEFAULT '{}',
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    UNIQUE (ticket_id, resolution_cycle),
    UNIQUE (customer_id, idempotency_key)
);

CREATE INDEX IF NOT EXISTS idx_customer_feedback_created
    ON customer_feedback (created_at DESC, score);
"""


def _parse_iso_dt(raw: Optional[str]) -> Optional[datetime]:
    if not raw or not isinstance(raw, str):
        return None
    s = raw.strip()
    if s.endswith("Z"):
        s = s[:-1] + "+00:00"
    try:
        dt = datetime.fromisoformat(s)
    except ValueError:
        return None
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


def _seconds_between(start_raw: Optional[str], end_raw: Optional[str]) -> Optional[float]:
    d1 = _parse_iso_dt(start_raw)
    d2 = _parse_iso_dt(end_raw)
    if d1 is None or d2 is None:
        return None
    delta = (d2 - d1).total_seconds()
    return delta if delta >= 0 else 0.0


class SQLitePhase4ARepository:
    """Atomic SQLite reference persistence & query engine for Phase 4A."""

    is_test_only = True

    def __init__(self, core_repo: SQLiteReferenceTicketRepository) -> None:
        self._core = core_repo
        with self._core._connect() as conn:
            conn.executescript(PHASE4A_SQLITE_SCHEMA)
            conn.commit()

    def _connect(self) -> sqlite3.Connection:
        return self._core._connect()

    @staticmethod
    def _insert_audit(conn: sqlite3.Connection, audit_entry: Any) -> None:
        if isinstance(audit_entry, dict):
            vals = (
                audit_entry["id"],
                audit_entry.get("actor_id"),
                audit_entry["actor_type"],
                audit_entry["actor_role"],
                audit_entry["action"],
                audit_entry["entity_type"],
                audit_entry["entity_id"],
                audit_entry.get("ticket_id"),
                audit_entry.get("partner_id"),
                audit_entry["correlation_id"],
                json.dumps(audit_entry.get("diff", {}), sort_keys=True, allow_nan=False),
                audit_entry["occurred_at"],
            )
        else:
            vals = (
                audit_entry.id,
                audit_entry.actor_id,
                audit_entry.actor_type,
                audit_entry.actor_role,
                audit_entry.action,
                audit_entry.entity_type,
                audit_entry.entity_id,
                audit_entry.ticket_id,
                audit_entry.partner_id,
                audit_entry.correlation_id,
                json.dumps(audit_entry.diff, sort_keys=True, allow_nan=False),
                audit_entry.occurred_at,
            )
        conn.execute(
            """
            INSERT INTO audit_log (
                id, actor_id, actor_type, actor_role, action,
                entity_type, entity_id, ticket_id, partner_id,
                correlation_id, diff_json, occurred_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            vals,
        )

    @staticmethod
    def _row_to_article(r: sqlite3.Row) -> KnowledgeArticle:
        return KnowledgeArticle(
            id=r["id"],
            slug=r["slug"],
            title=r["title"],
            body=r["body"],
            summary=r["summary"] or "",
            keywords=tuple(json.loads(r["keywords_json"] or "[]")),
            category_id=r["category_id"],
            domain_category=DomainCategory(r["domain_category"]) if r["domain_category"] else None,
            locale=r["locale"],
            version=int(r["version"]),
            state=KnowledgeArticleState(r["state"]),
            audience=KnowledgeAudience(r["audience"]),
            related_actions=tuple(json.loads(r["related_actions_json"] or "[]")),
            effective_from=r["effective_from"],
            effective_until=r["effective_until"],
            review_notes=r["review_notes"],
            is_test_content=bool(r["is_test_content"]),
            row_version=int(r["row_version"] or 1),
            created_by=r["created_by"],
            published_by=r["published_by"],
            published_at=r["published_at"],
            retired_at=r["retired_at"],
            created_at=r["created_at"],
            updated_at=r["updated_at"],
        )

    @staticmethod
    def _row_to_feedback(r: sqlite3.Row) -> CustomerFeedback:
        return CustomerFeedback(
            id=r["id"],
            ticket_id=r["ticket_id"],
            customer_id=r["customer_id"],
            resolution_cycle=int(r["resolution_cycle"]),
            score=int(r["score"]),
            feedback_category=r["feedback_category"],
            comment=r["comment"],
            resolved_confirmed=bool(r["resolved_confirmed"]),
            dissatisfied_flag=bool(r["dissatisfied_flag"]),
            policy_version_id=r["policy_version_id"],
            idempotency_key=r["idempotency_key"],
            created_at=r["created_at"],
            updated_at=r["updated_at"],
            metadata=json.loads(r["metadata_json"] or "{}"),
        )

    # ---- Knowledge Base Operations ----

    async def create_article_draft(
        self,
        article: KnowledgeArticle,
        *,
        audit_entry: Optional[Union[AuditLogEntry, Dict[str, Any]]] = None,
    ) -> KnowledgeArticle:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            max_ver_row = conn.execute(
                "SELECT COALESCE(MAX(version), 0) AS mv FROM knowledge_articles WHERE slug = ? AND locale = ?",
                (article.slug, article.locale),
            ).fetchone()
            next_ver = int(max_ver_row["mv"]) + 1 if max_ver_row is not None else 1
            ver = article.version if article.version > next_ver else next_ver
            try:
                conn.execute(
                    """
                    INSERT INTO knowledge_articles (
                        id, slug, title, body, summary, keywords_json,
                        category_id, domain_category, locale, version, state, audience,
                        related_actions_json, effective_from, effective_until,
                        review_notes, is_test_content, row_version,
                        created_by, published_by, published_at, retired_at,
                        created_at, updated_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        article.id,
                        article.slug,
                        article.title,
                        article.body,
                        article.summary,
                        json.dumps(list(article.keywords)),
                        article.category_id,
                        article.domain_category.value if article.domain_category else None,
                        article.locale,
                        ver,
                        KnowledgeArticleState.DRAFT.value,
                        article.audience.value,
                        json.dumps(list(article.related_actions)),
                        article.effective_from,
                        article.effective_until,
                        article.review_notes,
                        1 if article.is_test_content else 0,
                        1,
                        article.created_by,
                        None,
                        None,
                        None,
                        article.created_at,
                        article.updated_at,
                    ),
                )
            except sqlite3.IntegrityError as exc:
                conn.rollback()
                raise ConcurrencyConflictError("Duplicate knowledge article slug/locale/version") from exc
            if audit_entry is not None:
                self._insert_audit(conn, audit_entry)
            conn.commit()
            row = conn.execute("SELECT * FROM knowledge_articles WHERE id = ?", (article.id,)).fetchone()
            assert row is not None
            return self._row_to_article(row)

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
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute("SELECT * FROM knowledge_articles WHERE id = ?", (article_id,)).fetchone()
            if cur is None:
                conn.rollback()
                raise EntityNotFoundError("Knowledge article not found")
            if cur["state"] != KnowledgeArticleState.DRAFT.value:
                conn.rollback()
                raise ConcurrencyConflictError("Only DRAFT knowledge article versions can be modified; create a new version instead")
            if int(cur["row_version"]) != expected_row_version:
                conn.rollback()
                raise ConcurrencyConflictError("Knowledge article version conflict")
            upd = conn.execute(
                """
                UPDATE knowledge_articles
                   SET title = ?, body = ?, summary = ?, keywords_json = ?,
                       category_id = ?, domain_category = ?, audience = ?,
                       related_actions_json = ?, effective_from = ?, effective_until = ?,
                       review_notes = ?, row_version = row_version + 1, updated_at = ?
                 WHERE id = ? AND state = 'DRAFT' AND row_version = ?
                """,
                (
                    title,
                    body,
                    summary,
                    json.dumps(list(keywords)),
                    category_id,
                    domain_category,
                    audience,
                    json.dumps(list(related_actions)),
                    effective_from,
                    effective_until,
                    review_notes,
                    updated_at,
                    article_id,
                    expected_row_version,
                ),
            )
            if upd.rowcount != 1:
                conn.rollback()
                raise ConcurrencyConflictError("Concurrent update conflicted")
            self._insert_audit(conn, audit_entry)
            conn.commit()
            row = conn.execute("SELECT * FROM knowledge_articles WHERE id = ?", (article_id,)).fetchone()
            assert row is not None
            return self._row_to_article(row)

    async def publish_article(
        self,
        article_id: str,
        *,
        published_by: str,
        published_at: str,
        expected_row_version: int,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> KnowledgeArticle:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute("SELECT * FROM knowledge_articles WHERE id = ?", (article_id,)).fetchone()
            if cur is None:
                conn.rollback()
                raise EntityNotFoundError("Knowledge article not found")
            if cur["state"] != KnowledgeArticleState.DRAFT.value:
                conn.rollback()
                raise ConcurrencyConflictError(f"Cannot publish article in state '{cur['state']}'")
            if int(cur["row_version"]) != expected_row_version:
                conn.rollback()
                raise ConcurrencyConflictError("Knowledge article row_version conflict")
            # Auto-retire previously APPROVED version for same (slug, locale)
            conn.execute(
                """
                UPDATE knowledge_articles
                   SET state = 'RETIRED', retired_at = ?, updated_at = ?
                 WHERE slug = ? AND locale = ? AND state = 'APPROVED' AND id != ?
                """,
                (published_at, published_at, cur["slug"], cur["locale"], article_id),
            )
            upd = conn.execute(
                """
                UPDATE knowledge_articles
                   SET state = 'APPROVED',
                       published_by = ?,
                       published_at = ?,
                       row_version = row_version + 1,
                       updated_at = ?
                 WHERE id = ? AND state = 'DRAFT' AND row_version = ?
                """,
                (published_by, published_at, published_at, article_id, expected_row_version),
            )
            if upd.rowcount != 1:
                conn.rollback()
                raise ConcurrencyConflictError("Concurrent publish conflicted")
            self._insert_audit(conn, audit_entry)
            conn.commit()
            row = conn.execute("SELECT * FROM knowledge_articles WHERE id = ?", (article_id,)).fetchone()
            assert row is not None
            return self._row_to_article(row)

    async def retire_article(
        self,
        article_id: str,
        *,
        retired_at: str,
        expected_row_version: int,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
    ) -> KnowledgeArticle:
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute("SELECT * FROM knowledge_articles WHERE id = ?", (article_id,)).fetchone()
            if cur is None:
                conn.rollback()
                raise EntityNotFoundError("Knowledge article not found")
            if cur["state"] != KnowledgeArticleState.APPROVED.value:
                conn.rollback()
                raise ConcurrencyConflictError("Only APPROVED articles can be retired")
            if int(cur["row_version"]) != expected_row_version:
                conn.rollback()
                raise ConcurrencyConflictError("Knowledge article row_version conflict")
            upd = conn.execute(
                """
                UPDATE knowledge_articles
                   SET state = 'RETIRED', retired_at = ?, updated_at = ?
                 WHERE id = ? AND state = 'APPROVED'
                """,
                (retired_at, retired_at, article_id),
            )
            if upd.rowcount != 1:
                conn.rollback()
                raise ConcurrencyConflictError("Concurrent retire conflicted")
            self._insert_audit(conn, audit_entry)
            conn.commit()
            row = conn.execute("SELECT * FROM knowledge_articles WHERE id = ?", (article_id,)).fetchone()
            assert row is not None
            return self._row_to_article(row)

    async def get_article(self, article_id: str) -> Optional[KnowledgeArticle]:
        with self._connect() as conn:
            row = conn.execute("SELECT * FROM knowledge_articles WHERE id = ?", (article_id,)).fetchone()
            return self._row_to_article(row) if row is not None else None

    async def get_published_article_by_slug(
        self,
        slug: str,
        *,
        locale: str,
        allowed_audiences: Sequence[str],
        as_of_utc: str,
    ) -> Optional[KnowledgeArticle]:
        if not allowed_audiences:
            return None
        placeholders = ",".join("?" for _ in allowed_audiences)
        locales_to_try = [locale] if locale == "en-IN" else [locale, "en-IN"]
        with self._connect() as conn:
            for loc in locales_to_try:
                rows = conn.execute(
                    f"""
                    SELECT * FROM knowledge_articles
                     WHERE slug = ? AND locale = ? AND state = 'APPROVED'
                       AND audience IN ({placeholders})
                       AND (effective_from IS NULL OR effective_from <= ?)
                       AND (effective_until IS NULL OR effective_until >= ?)
                     ORDER BY version DESC LIMIT 1
                    """,
                    [slug, loc, *allowed_audiences, as_of_utc, as_of_utc],
                ).fetchall()
                if rows:
                    return self._row_to_article(rows[0])
        return None

    async def list_articles(
        self,
        *,
        state: Optional[str] = None,
        audience: Optional[str] = None,
        category_id: Optional[str] = None,
        locale: Optional[str] = None,
        limit: int = 100,
    ) -> List[KnowledgeArticle]:
        clauses: List[str] = []
        params: List[Any] = []
        if state:
            clauses.append("state = ?")
            params.append(state)
        if audience:
            clauses.append("audience = ?")
            params.append(audience)
        if category_id:
            clauses.append("category_id = ?")
            params.append(category_id)
        if locale:
            clauses.append("locale = ?")
            params.append(locale)
        where = f"WHERE {' AND '.join(clauses)}" if clauses else ""
        params.append(min(200, max(1, limit)))
        with self._connect() as conn:
            rows = conn.execute(
                f"SELECT * FROM knowledge_articles {where} ORDER BY updated_at DESC, version DESC LIMIT ?",
                params,
            ).fetchall()
            return [self._row_to_article(r) for r in rows]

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
        if not allowed_audiences:
            return []
        placeholders = ",".join("?" for _ in allowed_audiences)
        clauses = [
            "state = 'APPROVED'",
            f"audience IN ({placeholders})",
            "(effective_from IS NULL OR effective_from <= ?)",
            "(effective_until IS NULL OR effective_until >= ?)",
        ]
        params: List[Any] = [*allowed_audiences, as_of_utc, as_of_utc]
        if category_id:
            clauses.append("category_id = ?")
            params.append(category_id)
        if domain_category:
            clauses.append("domain_category = ?")
            params.append(domain_category)
        locales = [locale] if locale == "en-IN" else [locale, "en-IN"]
        loc_ph = ",".join("?" for _ in locales)
        clauses.append(f"locale IN ({loc_ph})")
        params.extend(locales)

        with self._connect() as conn:
            rows = conn.execute(
                f"SELECT * FROM knowledge_articles WHERE {' AND '.join(clauses)} ORDER BY version DESC",
                params,
            ).fetchall()
        articles = [self._row_to_article(r) for r in rows]

        # Locale preference: if exact locale present for (slug, audience), prefer it over en-IN fallback
        by_slug_aud: Dict[Tuple[str, str], KnowledgeArticle] = {}
        for art in articles:
            key = (art.slug, art.audience.value)
            existing = by_slug_aud.get(key)
            if existing is None or (art.locale == locale and existing.locale != locale):
                by_slug_aud[key] = art
        deduped = list(by_slug_aud.values())

        terms = [t.strip().lower() for t in (query or "").split() if len(t.strip()) >= 2]
        if not terms:
            return deduped[:limit]

        scored: List[Tuple[int, KnowledgeArticle]] = []
        for art in deduped:
            hay_title = art.title.lower()
            hay_kw = " ".join(art.keywords).lower()
            hay_body = (art.summary + " " + art.body).lower()
            pts = 0
            for t in terms:
                if t in hay_kw:
                    pts += 5
                if t in hay_title:
                    pts += 4
                if t in hay_body:
                    pts += 2
            if pts > 0:
                scored.append((pts, art))
        scored.sort(key=lambda pair: (-pair[0], -pair[1].version, pair[1].slug))
        return [art for _, art in scored[:limit]]

    # ---- Customer Feedback ----

    async def upsert_feedback(
        self,
        feedback: CustomerFeedback,
        *,
        allow_update: bool,
        audit_entry: Union[AuditLogEntry, Dict[str, Any]],
        outbox_event: Optional[Dict[str, Any]] = None,
    ) -> Tuple[CustomerFeedback, bool]:
        payload_hash = canonical_json_hash(
            {
                "ticket_id": feedback.ticket_id,
                "resolution_cycle": feedback.resolution_cycle,
                "score": feedback.score,
                "feedback_category": feedback.feedback_category,
                "comment": feedback.comment,
            }
        )
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            existing_idem = conn.execute(
                "SELECT * FROM customer_feedback WHERE customer_id = ? AND idempotency_key = ?",
                (feedback.customer_id, feedback.idempotency_key),
            ).fetchone()
            if existing_idem is not None:
                ex = self._row_to_feedback(existing_idem)
                ex_hash = canonical_json_hash(
                    {
                        "ticket_id": ex.ticket_id,
                        "resolution_cycle": ex.resolution_cycle,
                        "score": ex.score,
                        "feedback_category": ex.feedback_category,
                        "comment": ex.comment,
                    }
                )
                if ex_hash != payload_hash:
                    conn.rollback()
                    raise IdempotencyConflictError("Feedback idempotency_key reused with modified payload")
                conn.rollback()
                return ex, False

            existing_cycle = conn.execute(
                "SELECT * FROM customer_feedback WHERE ticket_id = ? AND resolution_cycle = ?",
                (feedback.ticket_id, feedback.resolution_cycle),
            ).fetchone()
            if existing_cycle is not None:
                if not allow_update:
                    conn.rollback()
                    raise ConcurrencyConflictError(
                        f"Feedback already submitted for ticket cycle {feedback.resolution_cycle}"
                    )
                conn.execute(
                    """
                    UPDATE customer_feedback
                       SET score = ?, feedback_category = ?, comment = ?,
                           resolved_confirmed = ?, dissatisfied_flag = ?,
                           idempotency_key = ?, updated_at = ?
                     WHERE ticket_id = ? AND resolution_cycle = ?
                    """,
                    (
                        feedback.score,
                        feedback.feedback_category,
                        feedback.comment,
                        1 if feedback.resolved_confirmed else 0,
                        1 if feedback.dissatisfied_flag else 0,
                        feedback.idempotency_key,
                        feedback.updated_at,
                        feedback.ticket_id,
                        feedback.resolution_cycle,
                    ),
                )
            else:
                conn.execute(
                    """
                    INSERT INTO customer_feedback (
                        id, ticket_id, customer_id, resolution_cycle, score,
                        feedback_category, comment, resolved_confirmed,
                        dissatisfied_flag, policy_version_id, idempotency_key,
                        metadata_json, created_at, updated_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        feedback.id,
                        feedback.ticket_id,
                        feedback.customer_id,
                        feedback.resolution_cycle,
                        feedback.score,
                        feedback.feedback_category,
                        feedback.comment,
                        1 if feedback.resolved_confirmed else 0,
                        1 if feedback.dissatisfied_flag else 0,
                        feedback.policy_version_id,
                        feedback.idempotency_key,
                        json.dumps(feedback.metadata, sort_keys=True),
                        feedback.created_at,
                        feedback.updated_at,
                    ),
                )
            self._insert_audit(conn, audit_entry)
            if outbox_event is not None:
                conn.execute(
                    """
                    INSERT OR IGNORE INTO event_outbox (
                        id, aggregate_type, aggregate_id, event_type,
                        dedupe_key, correlation_id, payload_json, created_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        outbox_event["id"],
                        outbox_event["aggregate_type"],
                        outbox_event["aggregate_id"],
                        outbox_event["event_type"],
                        outbox_event["dedupe_key"],
                        outbox_event["correlation_id"],
                        json.dumps(outbox_event["payload"], sort_keys=True),
                        outbox_event["created_at"],
                    ),
                )
            conn.commit()
            row = conn.execute(
                "SELECT * FROM customer_feedback WHERE ticket_id = ? AND resolution_cycle = ?",
                (feedback.ticket_id, feedback.resolution_cycle),
            ).fetchone()
            assert row is not None
            return self._row_to_feedback(row), True

    async def get_feedback_for_ticket(
        self, ticket_id: str, *, resolution_cycle: Optional[int] = None
    ) -> List[CustomerFeedback]:
        with self._connect() as conn:
            if resolution_cycle is not None:
                rows = conn.execute(
                    "SELECT * FROM customer_feedback WHERE ticket_id = ? AND resolution_cycle = ?",
                    (ticket_id, resolution_cycle),
                ).fetchall()
            else:
                rows = conn.execute(
                    "SELECT * FROM customer_feedback WHERE ticket_id = ? ORDER BY resolution_cycle DESC",
                    (ticket_id,),
                ).fetchall()
            return [self._row_to_feedback(r) for r in rows]

    # ---- Operational, Financial, Partner & CSAT Reporting Queries ----

    def _safe_scalar(self, conn: sqlite3.Connection, sql: str, params: Sequence[Any] = ()) -> int:
        try:
            row = conn.execute(sql, params).fetchone()
            return int(row[0] or 0) if row else 0
        except sqlite3.OperationalError:
            return 0

    def _partner_ticket_filter_sql(self, partner_id: Optional[str]) -> Tuple[str, List[Any]]:
        if not partner_id:
            return "", []
        return (
            " AND (EXISTS (SELECT 1 FROM partner_cases pc WHERE pc.ticket_id = t.id AND pc.partner_id = ?)"
            " OR EXISTS (SELECT 1 FROM ticket_entity_links tel WHERE tel.ticket_id = t.id AND tel.partner_id = ?))",
            [partner_id, partner_id],
        )

    async def dashboard_summary(self, *, partner_id: Optional[str] = None) -> Dict[str, Any]:
        with self._connect() as conn:
            psql, pparams = self._partner_ticket_filter_sql(partner_id)
            total = self._safe_scalar(conn, f"SELECT COUNT(*) FROM tickets t WHERE 1=1 {psql}", pparams)
            open_cnt = self._safe_scalar(
                conn, f"SELECT COUNT(*) FROM tickets t WHERE status NOT IN ('RESOLVED', 'CLOSED') {psql}", pparams
            )
            new_cnt = self._safe_scalar(conn, f"SELECT COUNT(*) FROM tickets t WHERE status = 'NEW' {psql}", pparams)
            resolved_cnt = self._safe_scalar(
                conn, f"SELECT COUNT(*) FROM tickets t WHERE status = 'RESOLVED' {psql}", pparams
            )
            closed_cnt = self._safe_scalar(
                conn, f"SELECT COUNT(*) FROM tickets t WHERE status = 'CLOSED' {psql}", pparams
            )
            reopened_cnt = self._safe_scalar(
                conn,
                f"SELECT COUNT(DISTINCT t.id) FROM tickets t JOIN ticket_status_history h ON h.ticket_id = t.id "
                f"WHERE h.from_status IN ('RESOLVED', 'CLOSED') AND h.to_status = 'IN_PROGRESS' {psql}",
                pparams,
            )
            pend_cust = self._safe_scalar(
                conn, f"SELECT COUNT(*) FROM tickets t WHERE status = 'WAITING_CUSTOMER' {psql}", pparams
            )
            if partner_id:
                pend_partner = self._safe_scalar(
                    conn,
                    "SELECT COUNT(*) FROM partner_cases WHERE partner_id = ? AND status IN ('OPEN', 'ACKNOWLEDGED', 'IN_PROGRESS')",
                    [partner_id],
                )
                sla_at_risk = self._safe_scalar(
                    conn,
                    "SELECT COUNT(*) FROM sla_instances WHERE partner_id = ? AND state = 'AT_RISK'",
                    [partner_id],
                )
                sla_breached = self._safe_scalar(
                    conn,
                    "SELECT COUNT(*) FROM sla_instances WHERE partner_id = ? AND state = 'BREACHED'",
                    [partner_id],
                )
                pend_approvals = 0
                uncertain_actions = self._safe_scalar(
                    conn,
                    "SELECT COUNT(*) FROM resolution_actions WHERE partner_id = ? AND execution_state = 'UNCERTAIN'",
                    [partner_id],
                )
                failed_scans = self._safe_scalar(
                    conn,
                    "SELECT COUNT(*) FROM ticket_attachments WHERE partner_id = ? AND scan_status IN ('INFECTED', 'UPLOAD_FAILED')",
                    [partner_id],
                )
                notif_fail = self._safe_scalar(
                    conn,
                    "SELECT COUNT(*) FROM notification_deliveries WHERE partner_id = ? AND state IN ('FAILED', 'DEAD_LETTER', 'UNCERTAIN')",
                    [partner_id],
                )
                auto_fail = 0
                dlq_backlog = 0
            else:
                pend_partner = self._safe_scalar(
                    conn,
                    "SELECT COUNT(*) FROM partner_cases WHERE status IN ('OPEN', 'ACKNOWLEDGED', 'IN_PROGRESS')",
                )
                sla_at_risk = self._safe_scalar(conn, "SELECT COUNT(*) FROM sla_instances WHERE state = 'AT_RISK'")
                sla_breached = self._safe_scalar(conn, "SELECT COUNT(*) FROM sla_instances WHERE state = 'BREACHED'")
                pend_approvals = self._safe_scalar(
                    conn, "SELECT COUNT(*) FROM resolution_actions WHERE approval_state = 'PENDING'"
                )
                uncertain_actions = self._safe_scalar(
                    conn, "SELECT COUNT(*) FROM resolution_actions WHERE execution_state = 'UNCERTAIN'"
                )
                failed_scans = self._safe_scalar(
                    conn, "SELECT COUNT(*) FROM ticket_attachments WHERE scan_status IN ('INFECTED', 'UPLOAD_FAILED')"
                )
                notif_fail = self._safe_scalar(
                    conn,
                    "SELECT COUNT(*) FROM notification_deliveries WHERE state IN ('FAILED', 'DEAD_LETTER', 'UNCERTAIN')",
                )
                auto_fail = self._safe_scalar(
                    conn, "SELECT COUNT(*) FROM automation_runs WHERE state = 'FAILED'"
                )
                dlq_backlog = self._safe_scalar(
                    conn, "SELECT COUNT(*) FROM dead_letter_jobs WHERE replayed_at IS NULL"
                )
            return {
                "scope": {"partner_id": partner_id},
                "total_tickets": total,
                "open_tickets": open_cnt,
                "new_tickets": new_cnt,
                "resolved_tickets": resolved_cnt,
                "closed_tickets": closed_cnt,
                "reopened_tickets": reopened_cnt,
                "pending_customer_responses": pend_cust,
                "pending_partner_responses": pend_partner,
                "sla_at_risk": sla_at_risk,
                "sla_breached": sla_breached,
                "pending_approvals": pend_approvals,
                "uncertain_financial_actions": uncertain_actions,
                "failed_evidence_scans": failed_scans,
                "notification_failures": notif_fail,
                "automation_failures": auto_fail,
                "dead_letter_backlog": dlq_backlog,
            }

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
        clauses = ["t.created_at >= ?", "t.created_at <= ?"]
        params: List[Any] = [from_utc, to_utc]
        if category_id:
            clauses.append("t.category_id = ?")
            params.append(category_id)
        if priority:
            clauses.append("t.priority = ?")
            params.append(priority)
        if queue_id:
            clauses.append("t.assigned_queue_id = ?")
            params.append(queue_id)
        if assigned_agent_id:
            clauses.append("t.assigned_agent_id = ?")
            params.append(assigned_agent_id)
        if status:
            clauses.append("t.status = ?")
            params.append(status)
        if channel:
            clauses.append("t.source_channel = ?")
            params.append(channel)
        psql, pparams = self._partner_ticket_filter_sql(partner_id)
        where_sql = " AND ".join(clauses) + psql
        all_params = [*params, *pparams]

        with self._connect() as conn:
            rows = conn.execute(
                f"SELECT * FROM tickets t WHERE {where_sql} ORDER BY t.created_at DESC LIMIT ?",
                [*all_params, min(200, max(1, limit))],
            ).fetchall()
            tids = [r["id"] for r in rows]

            by_cat: Dict[str, int] = {}
            by_prio: Dict[str, int] = {}
            by_queue: Dict[str, int] = {}
            by_agent: Dict[str, int] = {}
            by_channel: Dict[str, int] = {}
            aging = {"lt_24h": 0, "1d_to_3d": 0, "gt_3d": 0}
            first_resp_secs: List[float] = []
            res_secs: List[float] = []
            reopened_count = 0

            for r in rows:
                by_cat[r["category_id"]] = by_cat.get(r["category_id"], 0) + 1
                by_prio[r["priority"]] = by_prio.get(r["priority"], 0) + 1
                qkey = r["assigned_queue_id"] or "UNASSIGNED"
                by_queue[qkey] = by_queue.get(qkey, 0) + 1
                akey = r["assigned_agent_id"] or "UNASSIGNED"
                by_agent[akey] = by_agent.get(akey, 0) + 1
                by_channel[r["source_channel"]] = by_channel.get(r["source_channel"], 0) + 1

                if r["status"] not in ("RESOLVED", "CLOSED"):
                    age = _seconds_between(r["created_at"], now_utc or to_utc)
                    if age is not None:
                        if age < 86400:
                            aging["lt_24h"] += 1
                        elif age <= 3 * 86400:
                            aging["1d_to_3d"] += 1
                        else:
                            aging["gt_3d"] += 1

                # Resolved duration only when actual resolution timestamp exists (never 0 on missing!)
                if r["resolved_at"]:
                    rd = _seconds_between(r["created_at"], r["resolved_at"])
                    if rd is not None:
                        res_secs.append(rd)

            by_partner: Dict[str, int] = {}
            recurring_patterns: List[Dict[str, Any]] = []
            if tids:
                ph = ",".join("?" for _ in tids)
                for pr in conn.execute(
                    f"SELECT partner_id, COUNT(DISTINCT ticket_id) AS cnt FROM partner_cases WHERE ticket_id IN ({ph}) GROUP BY partner_id",
                    tids,
                ).fetchall():
                    by_partner[pr["partner_id"]] = int(pr["cnt"])
                reopened_count = self._safe_scalar(
                    conn,
                    f"SELECT COUNT(DISTINCT ticket_id) FROM ticket_status_history "
                    f"WHERE ticket_id IN ({ph}) AND from_status IN ('RESOLVED', 'CLOSED') AND to_status = 'IN_PROGRESS'",
                    tids,
                )
                for tid in tids:
                    msg_row = conn.execute(
                        "SELECT MIN(created_at) AS first_msg FROM ticket_messages WHERE ticket_id = ? AND sender_type IN ('AGENT', 'SYSTEM') AND visibility = 'CUSTOMER_PUBLIC'",
                        (tid,),
                    ).fetchone()
                    trow = [r for r in rows if r["id"] == tid][0]
                    if msg_row and msg_row["first_msg"]:
                        fr = _seconds_between(trow["created_at"], msg_row["first_msg"])
                        if fr is not None:
                            first_resp_secs.append(fr)
                for pat in conn.execute(
                    f"SELECT category_id, domain_category, COUNT(*) AS cnt FROM tickets t WHERE {where_sql} GROUP BY category_id, domain_category HAVING COUNT(*) >= 1 ORDER BY cnt DESC LIMIT 10",
                    all_params,
                ).fetchall():
                    recurring_patterns.append(
                        {"category_id": pat["category_id"], "domain_category": pat["domain_category"], "count": int(pat["cnt"])}
                    )

        return {
            "window": {"from_utc": from_utc, "to_utc": to_utc, "timezone": timezone_name},
            "total_tickets": len(rows),
            "reopened_tickets": reopened_count,
            "by_category": by_cat,
            "by_priority": by_prio,
            "by_queue": by_queue,
            "by_assignee": by_agent,
            "by_partner": by_partner,
            "by_channel": by_channel,
            "open_ticket_aging": aging,
            "avg_first_response_seconds": (sum(first_resp_secs) / len(first_resp_secs)) if first_resp_secs else None,
            "avg_resolution_seconds": (sum(res_secs) / len(res_secs)) if res_secs else None,
            "recurring_complaint_patterns": recurring_patterns,
            "definitions": {
                "timestamp_used": "tickets.created_at (window filter); ticket_messages.created_at (first_response); tickets.resolved_at (resolution)",
                "missing_timestamps": "Excluded from duration averages (returns null, never treated as 0s)",
                "reopened_treatment": "Reopened count derived from ticket_status_history RESOLVED/CLOSED -> IN_PROGRESS transitions",
                "unresolved_treatment": "Included in open_ticket_aging; excluded from avg_resolution_seconds",
                "zero_denominator_behavior": "Duration averages return null when sample count == 0",
            },
        }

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
        clauses = ["s.started_at >= ?", "s.started_at <= ?"]
        params: List[Any] = [from_utc, to_utc]
        if priority:
            clauses.append("t.priority = ?")
            params.append(priority)
        if queue_id:
            clauses.append("t.assigned_queue_id = ?")
            params.append(queue_id)
        if partner_id:
            clauses.append("s.partner_id = ?")
            params.append(partner_id)
        if sla_state:
            clauses.append("s.state = ?")
            params.append(sla_state)

        with self._connect() as conn:
            try:
                rows = conn.execute(
                    f"""
                    SELECT s.*, t.priority AS ticket_priority, t.assigned_queue_id
                      FROM sla_instances s
                      JOIN tickets t ON t.id = s.ticket_id
                     WHERE {' AND '.join(clauses)}
                     ORDER BY s.ticket_id, s.generation ASC
                    """,
                    params,
                ).fetchall()
            except sqlite3.OperationalError:
                rows = []

        total = len(rows)
        breached = sum(1 for r in rows if r["state"] == "BREACHED" or r["breached_at"] is not None)
        met = sum(1 for r in rows if r["state"] == "COMPLETED" and r["breached_at"] is None)
        evaluated = sum(1 for r in rows if r["state"] in ("COMPLETED", "BREACHED") or r["breached_at"] is not None)
        at_risk = sum(1 for r in rows if r["state"] == "AT_RISK")
        multi_gen = sum(1 for r in rows if int(r["generation"] or 1) > 1)
        by_timer: Dict[str, Dict[str, int]] = {}
        for r in rows:
            tt = r["timer_type"]
            b = by_timer.setdefault(tt, {"total": 0, "met": 0, "breached": 0, "at_risk": 0})
            b["total"] += 1
            if r["state"] == "BREACHED" or r["breached_at"] is not None:
                b["breached"] += 1
            elif r["state"] == "COMPLETED":
                b["met"] += 1
            elif r["state"] == "AT_RISK":
                b["at_risk"] += 1

        return {
            "window": {"from_utc": from_utc, "to_utc": to_utc, "timezone": timezone_name},
            "numerator_met": met,
            "denominator_evaluated": evaluated,
            "compliance_rate": (round(met / evaluated, 4) if evaluated > 0 else None),
            "total_instances": total,
            "breached_instances": breached,
            "at_risk_instances": at_risk,
            "reopened_generation_instances": multi_gen,
            "by_timer_type": by_timer,
            "definitions": {
                "numerator": "SLA instances with state == 'COMPLETED' and breached_at IS NULL",
                "denominator": "SLA instances with state IN ('COMPLETED', 'BREACHED') or breached_at IS NOT NULL",
                "excluded_states": "CANCELLED & in-flight non-breached RUNNING/PAUSED from denominator",
                "timestamp_used": "sla_instances.started_at",
                "multi_generation_sla_treatment": "Each reopen generation (generation >= 1) is evaluated independently preserving historical breaches",
                "zero_denominator_behavior": "compliance_rate returns null when denominator_evaluated == 0",
            },
        }

    async def report_partners(
        self,
        *,
        from_utc: str,
        to_utc: str,
        partner_id: Optional[str] = None,
        timezone_name: str = "UTC",
        limit: int = 100,
    ) -> Dict[str, Any]:
        clauses = ["pc.created_at >= ?", "pc.created_at <= ?"]
        params: List[Any] = [from_utc, to_utc]
        if partner_id:
            clauses.append("pc.partner_id = ?")
            params.append(partner_id)
        with self._connect() as conn:
            try:
                cases = conn.execute(
                    f"SELECT * FROM partner_cases pc WHERE {' AND '.join(clauses)} LIMIT ?",
                    [*params, min(500, max(1, limit))],
                ).fetchall()
            except sqlite3.OperationalError:
                cases = []

            by_partner: Dict[str, Dict[str, Any]] = {}
            for c in cases:
                pid = c["partner_id"]
                bucket = by_partner.setdefault(
                    pid,
                    {
                        "partner_id": pid,
                        "total_cases": 0,
                        "acknowledged_cases": 0,
                        "resolved_cases": 0,
                        "partner_ack_breached": 0,
                        "recovery_pending": 0,
                        "recovery_disputed": 0,
                        "recovery_confirmed": 0,
                    },
                )
                bucket["total_cases"] += 1
                if c["acknowledged_at"]:
                    bucket["acknowledged_cases"] += 1
                if c["status"] in ("RESOLVED", "CLOSED"):
                    bucket["resolved_cases"] += 1

            for pid, bucket in by_partner.items():
                bucket["partner_ack_breached"] = self._safe_scalar(
                    conn,
                    "SELECT COUNT(*) FROM sla_instances WHERE partner_id = ? AND timer_type = 'PARTNER_ACK' AND (state = 'BREACHED' OR breached_at IS NOT NULL)",
                    [pid],
                )
                for rec_state, field_name in (
                    ("PENDING_SETTLEMENT", "recovery_pending"),
                    ("DISPUTED", "recovery_disputed"),
                    ("RECOVERED", "recovery_confirmed"),
                ):
                    bucket[field_name] = self._safe_scalar(
                        conn,
                        "SELECT COUNT(*) FROM resolution_actions WHERE partner_id = ? AND partner_recovery_state = ? AND created_at >= ? AND created_at <= ?",
                        [pid, rec_state, from_utc, to_utc],
                    )
        return {
            "window": {"from_utc": from_utc, "to_utc": to_utc, "timezone": timezone_name},
            "items": [by_partner[k] for k in sorted(by_partner)],
            "definitions": {
                "numerator": "Acknowledged/Resolved/Breached partner cases per partner_id",
                "denominator": "total_cases per partner_id within created_at window",
                "zero_denominator_behavior": "Returns empty items list when no partner cases exist",
            },
        }

    async def report_skus(
        self,
        *,
        from_utc: str,
        to_utc: str,
        partner_id: Optional[str] = None,
        limit: int = 50,
    ) -> Dict[str, Any]:
        clauses = ["t.created_at >= ?", "t.created_at <= ?"]
        params: List[Any] = [from_utc, to_utc]
        if partner_id:
            clauses.append("tel.partner_id = ?")
            params.append(partner_id)
        with self._connect() as conn:
            try:
                rows = conn.execute(
                    f"""
                    SELECT tel.snapshot_json, COUNT(DISTINCT tel.ticket_id) AS complaint_count
                      FROM ticket_entity_links tel
                      JOIN tickets t ON t.id = tel.ticket_id
                     WHERE {' AND '.join(clauses)}
                     GROUP BY tel.entity_id
                     ORDER BY complaint_count DESC LIMIT ?
                    """,
                    [*params, min(200, max(1, limit))],
                ).fetchall()
            except sqlite3.OperationalError:
                rows = []
        items: List[Dict[str, Any]] = []
        sku_agg: Dict[str, int] = {}
        for r in rows:
            snap = json.loads(r["snapshot_json"] or "{}")
            sku = str(snap.get("sku_id") or snap.get("sku") or "UNKNOWN_SKU")
            sku_agg[sku] = sku_agg.get(sku, 0) + int(r["complaint_count"])
        for sku, cnt in sorted(sku_agg.items(), key=lambda kv: -kv[1]):
            items.append({"sku": sku, "complaint_count": cnt})
        return {"items": items[:limit]}

    async def report_financial_exposure(
        self,
        *,
        from_utc: str,
        to_utc: str,
        partner_id: Optional[str] = None,
        action_type: Optional[str] = None,
        timezone_name: str = "UTC",
    ) -> Dict[str, Any]:
        clauses = ["created_at >= ?", "created_at <= ?"]
        params: List[Any] = [from_utc, to_utc]
        if partner_id:
            clauses.append("partner_id = ?")
            params.append(partner_id)
        if action_type:
            clauses.append("action_type = ?")
            params.append(action_type)
        with self._connect() as conn:
            try:
                rows = conn.execute(
                    f"SELECT * FROM resolution_actions WHERE {' AND '.join(clauses)}",
                    params,
                ).fetchall()
            except sqlite3.OperationalError:
                rows = []

        # Strictly separate refund stages, currencies, coin units, cancellations, and partner recovery!
        refund_stages = ("PROPOSED", "APPROVED", "SUBMITTED", "CONFIRMED", "FAILED", "UNCERTAIN")
        by_currency: Dict[str, Dict[str, Dict[str, int]]] = {}
        cancellations = {"total": 0, "completed": 0, "submitted": 0, "failed": 0}
        wallet_adjustments: Dict[str, Dict[str, int]] = {}
        recovery = {"pending": 0, "disputed": 0, "confirmed": 0, "by_currency_minor": {}}

        for r in rows:
            atype = str(r["action_type"])
            ap_state = str(r["approval_state"])
            ex_state = str(r["execution_state"])
            fin_state = str(r["financial_state"])
            rec_state = str(r["partner_recovery_state"])
            minor = int(r["amount_minor"] or 0)
            curr = str(r["currency"] or "").strip() or None

            if atype == "CANCEL":
                cancellations["total"] += 1
                if ex_state == "SUCCEEDED":
                    cancellations["completed"] += 1
                elif ex_state in ("DISPATCHING", "SUBMITTED"):
                    cancellations["submitted"] += 1
                elif ex_state == "FAILED":
                    cancellations["failed"] += 1

            if atype == "WALLET_CREDIT":
                unit = curr or "SILVER_COIN"
                wb = wallet_adjustments.setdefault(unit, {"count": 0, "confirmed_count": 0, "amount_minor": 0, "confirmed_minor": 0})
                wb["count"] += 1
                wb["amount_minor"] += minor
                if fin_state == "CUSTOMER_REFUNDED" or ex_state == "SUCCEEDED":
                    wb["confirmed_count"] += 1
                    wb["confirmed_minor"] += minor

            if atype in ("CUSTOMER_REFUND", "PROVIDER_REFUND_MIRROR") and curr:
                cb = by_currency.setdefault(curr, {st: {"count": 0, "amount_minor": 0} for st in refund_stages})
                if ex_state == "UNCERTAIN" or fin_state == "RECONCILE_REQUIRED":
                    stage = "UNCERTAIN"
                elif ex_state == "FAILED" or fin_state == "FAILED":
                    stage = "FAILED"
                elif fin_state == "CUSTOMER_REFUNDED" or ex_state == "SUCCEEDED":
                    stage = "CONFIRMED"
                elif ex_state in ("SUBMITTED", "DISPATCHING") or fin_state == "PENDING":
                    stage = "SUBMITTED"
                elif ap_state == "APPROVED":
                    stage = "APPROVED"
                else:
                    stage = "PROPOSED"
                cb[stage]["count"] += 1
                cb[stage]["amount_minor"] += minor

            if rec_state == "PENDING_SETTLEMENT":
                recovery["pending"] += 1
            elif rec_state == "DISPUTED":
                recovery["disputed"] += 1
            elif rec_state == "RECOVERED":
                recovery["confirmed"] += 1
                if curr:
                    recovery["by_currency_minor"][curr] = recovery["by_currency_minor"].get(curr, 0) + minor

        return {
            "window": {"from_utc": from_utc, "to_utc": to_utc, "timezone": timezone_name},
            "refunds_by_currency": by_currency,
            "wallet_adjustments_by_unit": wallet_adjustments,
            "cancellations": cancellations,
            "partner_recovery": recovery,
            "definitions": {
                "aggregation_rule": "Strictly grouped per ISO-4217 currency / coin unit in integer minor units (paise); NEVER sums across currencies or coin units",
                "financial_stage_separation": "APPROVED never counted as CONFIRMED; SUBMITTED & UNCERTAIN tracked separately",
                "timestamp_used": "resolution_actions.created_at",
                "zero_denominator_behavior": "Empty dictionaries returned when zero actions match",
            },
        }

    async def report_automation(self, *, from_utc: str, to_utc: str) -> Dict[str, Any]:
        with self._connect() as conn:
            total_runs = self._safe_scalar(
                conn,
                "SELECT COUNT(*) FROM automation_runs WHERE executed_at >= ? AND executed_at <= ? AND state != 'SIMULATED'",
                [from_utc, to_utc],
            )
            executed = self._safe_scalar(
                conn,
                "SELECT COUNT(*) FROM automation_runs WHERE executed_at >= ? AND executed_at <= ? AND state = 'EXECUTED'",
                [from_utc, to_utc],
            )
            failed = self._safe_scalar(
                conn,
                "SELECT COUNT(*) FROM automation_runs WHERE executed_at >= ? AND executed_at <= ? AND state = 'FAILED'",
                [from_utc, to_utc],
            )
            dlq_open = self._safe_scalar(
                conn, "SELECT COUNT(*) FROM dead_letter_jobs WHERE replayed_at IS NULL"
            )
        return {
            "window": {"from_utc": from_utc, "to_utc": to_utc},
            "total_runs": total_runs,
            "executed_runs": executed,
            "failed_runs": failed,
            "open_dlq_jobs": dlq_open,
            "execution_rate": (round(executed / total_runs, 4) if total_runs > 0 else None),
            "definitions": {
                "excluded_states": "SIMULATED runs excluded from live metrics",
                "zero_denominator_behavior": "execution_rate returns null when total_runs == 0",
            },
        }

    async def report_csat(
        self,
        *,
        from_utc: str,
        to_utc: str,
        partner_id: Optional[str] = None,
        category_id: Optional[str] = None,
        timezone_name: str = "UTC",
    ) -> Dict[str, Any]:
        clauses = ["cf.created_at >= ?", "cf.created_at <= ?"]
        params: List[Any] = [from_utc, to_utc]
        if category_id:
            clauses.append("t.category_id = ?")
            params.append(category_id)
        psql, pparams = self._partner_ticket_filter_sql(partner_id)
        with self._connect() as conn:
            try:
                rows = conn.execute(
                    f"""
                    SELECT cf.*
                      FROM customer_feedback cf
                      JOIN tickets t ON t.id = cf.ticket_id
                     WHERE {' AND '.join(clauses)} {psql}
                    """,
                    [*params, *pparams],
                ).fetchall()
            except sqlite3.OperationalError:
                rows = []
        total = len(rows)
        dist: Dict[str, int] = {}
        dissat = 0
        score_sum = 0
        for r in rows:
            sc = int(r["score"])
            score_sum += sc
            dist[str(sc)] = dist.get(str(sc), 0) + 1
            if r["dissatisfied_flag"]:
                dissat += 1
        return {
            "window": {"from_utc": from_utc, "to_utc": to_utc, "timezone": timezone_name},
            "response_count": total,
            "average_score": (round(score_sum / total, 4) if total > 0 else None),
            "dissatisfied_count": dissat,
            "score_distribution": dist,
            "definitions": {
                "numerator": "SUM(customer_feedback.score)",
                "denominator": "COUNT(customer_feedback.id) scoped to created_at window",
                "zero_denominator_behavior": "average_score returns null when response_count == 0",
            },
        }
