"""SQLite persistence, multi-select search, bucket aggregation, reporting & export storage for Admin Extensions (Python 3.9)."""
from datetime import datetime, timezone
import json
import sqlite3
from typing import Any, Dict, Iterable, List, Optional, Sequence, Set, Tuple
import uuid

from customer_support.domain.errors import (
    AuthorizationDeniedError,
    ConcurrencyConflictError,
    EntityNotFoundError,
)
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


class ExportBoundExceededError(Exception):
    """Raised during bounded extraction once matched rows exceed max_rows without buffering remainder of DB."""

    def __init__(self, matched_at_least: int) -> None:
        super().__init__(f"Export exceeded bound ({matched_at_least} rows)")
        self.matched_at_least = matched_at_least


ADMIN_OPS_SQLITE_SCHEMA = """
CREATE TABLE IF NOT EXISTS admin_saved_views (
    id TEXT PRIMARY KEY,
    owner_actor_id TEXT NOT NULL,
    scope_type TEXT NOT NULL CHECK (scope_type IN ('TICKET_QUEUE', 'REPORT')),
    name TEXT NOT NULL,
    is_personal_default INTEGER NOT NULL DEFAULT 0,
    filters_json TEXT NOT NULL DEFAULT '{}',
    grouping_json TEXT NOT NULL DEFAULT '{}',
    columns_json TEXT NOT NULL DEFAULT '[]',
    shared_roles_json TEXT NOT NULL DEFAULT '[]',
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    UNIQUE (owner_actor_id, scope_type, name)
);

CREATE INDEX IF NOT EXISTS idx_admin_saved_views_owner
    ON admin_saved_views (owner_actor_id, scope_type, is_personal_default);

CREATE TABLE IF NOT EXISTS admin_export_jobs (
    id TEXT PRIMARY KEY,
    requested_by TEXT NOT NULL,
    actor_role TEXT NOT NULL,
    partner_scope_json TEXT NOT NULL DEFAULT '[]',
    dataset TEXT NOT NULL,
    export_format TEXT NOT NULL CHECK (export_format IN ('CSV', 'XLSX', 'PDF', 'JSON')),
    filters_json TEXT NOT NULL DEFAULT '{}',
    selected_ids_json TEXT NOT NULL DEFAULT '[]',
    columns_json TEXT NOT NULL DEFAULT '[]',
    status TEXT NOT NULL CHECK (status IN ('PROCESSING', 'READY', 'FAILED', 'EXPIRED', 'CANCELLED')),
    row_count INTEGER NOT NULL DEFAULT 0,
    content_bytes BLOB,
    content_sha256 TEXT,
    mime_type TEXT,
    expires_at TEXT NOT NULL,
    error_message TEXT,
    metadata_json TEXT NOT NULL DEFAULT '{}',
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_admin_export_jobs_actor
    ON admin_export_jobs (requested_by, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_admin_export_jobs_status
    ON admin_export_jobs (status, expires_at);
"""

NON_BRAND_APPLICABLE_DOMAINS = frozenset({"PAYMENTS", "REWARDS", "CHALLENGES", "ACCOUNT", "GENERAL"})

_SHARED_CALLBACK_FILTER_KEYS = frozenset(
    {
        "q",
        "domains",
        "priorities",
        "callback_states",
        "queue_ids",
        "agent_ids",
        "created_from",
        "created_to",
        "ageing_buckets",
    }
)
_TICKET_ONLY_FILTER_KEYS = frozenset(
    {
        "brands",
        "unattributed_brand_only",
        "products",
        "skus",
        "batches",
        "fulfilment_providers",
        "partner_ids",
        "order_ids",
        "shipment_ids",
        "payment_states",
        "category_ids",
        "subcategory_ids",
        "statuses",
        "sla_states",
        "sla_timers",
        "sla_due_from",
        "sla_due_to",
        "resolution_codes",
        "assignment_states",
        "channels",
        "updated_from",
        "updated_to",
        "resolved_from",
        "resolved_to",
    }
)
_ALL_TICKET_FILTER_KEYS = _SHARED_CALLBACK_FILTER_KEYS | _TICKET_ONLY_FILTER_KEYS


def _has_filter_keys(filters: Dict[str, Any], keys: Iterable[str]) -> bool:
    for k in keys:
        v = filters.get(k)
        if v is None:
            continue
        if isinstance(v, bool):
            return True
        if isinstance(v, str) and v.strip():
            return True
        if isinstance(v, (list, tuple, set, dict)) and len(v) > 0:
            return True
    return False


def _fetch_chunked_by_ticket_ids(
    conn: sqlite3.Connection,
    sql_template: str,
    tids: Sequence[str],
) -> List[sqlite3.Row]:
    """Execute a parameterized query with `{IN_CLAUSE}` safely over arbitrary numbers of ticket IDs."""
    if not tids:
        return []
    out: List[sqlite3.Row] = []
    chunk_size = 800
    for i in range(0, len(tids), chunk_size):
        chunk = list(tids[i : i + chunk_size])
        sql = sql_template.replace("{IN_CLAUSE}", _in_placeholders(chunk))
        out.extend(conn.execute(sql, chunk).fetchall())
    return out


def _now_iso() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _parse_dt(raw: Optional[str]) -> Optional[datetime]:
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


def _age_seconds(created_raw: Optional[str], now_dt: datetime) -> Optional[float]:
    dt = _parse_dt(created_raw)
    if dt is None:
        return None
    d = (now_dt - dt).total_seconds()
    return d if d >= 0 else 0.0


def _table_exists(conn: sqlite3.Connection, table_name: str) -> bool:
    return (
        conn.execute(
            "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
            (table_name,),
        ).fetchone()
        is not None
    )


def _in_placeholders(values: Sequence[str]) -> str:
    return ",".join("?" for _ in values)


class SQLiteAdminOpsRepository:
    """Repository powering Master Issue Dashboard, Buckets, Multi-Filter Search, Bulk Escalation, Views & Exports."""

    is_test_only = True

    def __init__(self, core_repo: SQLiteReferenceTicketRepository) -> None:
        self._core = core_repo
        with self._core._connect() as conn:
            conn.executescript(ADMIN_OPS_SQLITE_SCHEMA)
            existing_cols = {r[1] for r in conn.execute("PRAGMA table_info(admin_export_jobs)").fetchall()}
            if "metadata_json" not in existing_cols:
                conn.execute("ALTER TABLE admin_export_jobs ADD COLUMN metadata_json TEXT NOT NULL DEFAULT '{}'")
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

    def _hydrate_ticket_batch(
        self,
        conn: sqlite3.Connection,
        tickets: Sequence[sqlite3.Row],
        *,
        partner_scope_ids: Optional[Sequence[str]] = None,
    ) -> List[Dict[str, Any]]:
        """Hydrate only a bounded batch of ticket rows with links, SLAs, financial actions, partner cases & callbacks."""
        if not tickets:
            return []
        batch_tids = [tr["id"] for tr in tickets]
        links = _fetch_chunked_by_ticket_ids(
            conn,
            "SELECT * FROM ticket_entity_links WHERE ticket_id IN ({IN_CLAUSE}) ORDER BY rowid",
            batch_tids,
        )

        has_sla = _table_exists(conn, "sla_instances")
        has_fin = _table_exists(conn, "resolution_actions")
        has_pc = _table_exists(conn, "partner_cases")
        has_cb = _table_exists(conn, "callback_requests")

        links_by_ticket: Dict[str, List[Dict[str, Any]]] = {}
        for lr in links:
            snap = json.loads(lr["snapshot_json"] or "{}")
            ld = {
                "entity_type": lr["entity_type"],
                "entity_id": lr["entity_id"],
                "partner_id": lr["partner_id"] or snap.get("partner_id"),
                "line_id": lr["line_id"],
                "external_ref": lr["external_ref"],
                "brand_id": (lr["brand_id"] if "brand_id" in lr.keys() else None) or snap.get("brand_id"),
                "brand_name": (lr["brand_name"] if "brand_name" in lr.keys() else None) or snap.get("brand_name"),
                "product_id": (lr["product_id"] if "product_id" in lr.keys() else None) or snap.get("product_id"),
                "product_name": (lr["product_name"] if "product_name" in lr.keys() else None) or snap.get("product_name"),
                "sku_id": (lr["sku_id"] if "sku_id" in lr.keys() else None) or snap.get("sku_id") or snap.get("sku"),
                "batch_number": (lr["batch_number"] if "batch_number" in lr.keys() else None) or snap.get("batch_number"),
                "fulfilment_provider": (lr["fulfilment_provider"] if "fulfilment_provider" in lr.keys() else None) or snap.get("fulfilment_provider"),
                "shipment_id": (lr["shipment_id"] if "shipment_id" in lr.keys() else None) or snap.get("shipment_id"),
            }
            links_by_ticket.setdefault(lr["ticket_id"], []).append(ld)

        sla_by_ticket: Dict[str, List[Dict[str, Any]]] = {}
        if has_sla:
            for sr in _fetch_chunked_by_ticket_ids(
                conn,
                "SELECT * FROM sla_instances WHERE ticket_id IN ({IN_CLAUSE})",
                batch_tids,
            ):
                sla_by_ticket.setdefault(sr["ticket_id"], []).append(dict(sr))

        fin_by_ticket: Dict[str, List[Dict[str, Any]]] = {}
        if has_fin:
            for fr in _fetch_chunked_by_ticket_ids(
                conn,
                "SELECT * FROM resolution_actions WHERE ticket_id IN ({IN_CLAUSE})",
                batch_tids,
            ):
                fin_by_ticket.setdefault(fr["ticket_id"], []).append(dict(fr))

        pc_by_ticket: Dict[str, List[Dict[str, Any]]] = {}
        if has_pc:
            for pr in _fetch_chunked_by_ticket_ids(
                conn,
                "SELECT * FROM partner_cases WHERE ticket_id IN ({IN_CLAUSE})",
                batch_tids,
            ):
                pc_by_ticket.setdefault(pr["ticket_id"], []).append(dict(pr))

        cb_by_ticket: Dict[str, List[Dict[str, Any]]] = {}
        if has_cb:
            for cr in _fetch_chunked_by_ticket_ids(
                conn,
                "SELECT * FROM callback_requests WHERE ticket_id IN ({IN_CLAUSE})",
                batch_tids,
            ):
                cb_by_ticket.setdefault(cr["ticket_id"], []).append(dict(cr))

        allowed_partners = set(partner_scope_ids) if partner_scope_ids else None
        out: List[Dict[str, Any]] = []
        for tr in tickets:
            tid = tr["id"]
            t_links = links_by_ticket.get(tid, [])
            t_pcs = pc_by_ticket.get(tid, [])
            t_partners = sorted(
                {str(x) for x in ([lnk.get("partner_id") for lnk in t_links] + [pc.get("partner_id") for pc in t_pcs]) if x}
            )
            if allowed_partners is not None:
                if not (set(t_partners) & allowed_partners):
                    continue
                t_partners = [p for p in t_partners if p in allowed_partners]
                t_links = [lnk for lnk in t_links if lnk.get("partner_id") in allowed_partners]
                t_pcs = [pc for pc in t_pcs if pc.get("partner_id") in allowed_partners]

            dom = tr["domain_category"]
            brands: List[Dict[str, Optional[str]]] = []
            seen_b: Set[str] = set()
            for lnk in t_links:
                bid = lnk.get("brand_id")
                bname = lnk.get("brand_name") or bid
                if bid and bid not in seen_b:
                    seen_b.add(bid)
                    brands.append({"brand_id": str(bid), "brand_name": str(bname)})

            if brands:
                brand_status = "ATTRIBUTED"
            elif dom in NON_BRAND_APPLICABLE_DOMAINS or not any(
                lnk["entity_type"] in ("ORDER", "SHIPMENT", "FULFILMENT") for lnk in t_links
            ) and dom not in ("PRODUCT", "COMMERCE", "DELIVERY", "FOOD_SAFETY"):
                brand_status = "BRAND_NOT_APPLICABLE"
            else:
                brand_status = "UNATTRIBUTED"

            t_slas = [
                s
                for s in sla_by_ticket.get(tid, [])
                if allowed_partners is None or s.get("partner_id") in (allowed_partners | {None})
            ]
            t_fin = [
                f
                for f in fin_by_ticket.get(tid, [])
                if allowed_partners is None or f.get("partner_id") in allowed_partners
            ]
            t_cbs = cb_by_ticket.get(tid, []) if allowed_partners is None else []

            out.append(
                {
                    "id": tid,
                    "ticket_number": tr["ticket_number"],
                    "customer_id": tr["customer_id"],
                    "intake_verified": bool(tr["intake_verified"]),
                    "category_id": tr["category_id"],
                    "subcategory_id": tr["subcategory_id"],
                    "domain_category": dom,
                    "subject": tr["subject"],
                    "description": tr["description"],
                    "source_channel": tr["source_channel"],
                    "status": tr["status"],
                    "priority": tr["priority"],
                    "severity": tr["severity"],
                    "assigned_queue_id": tr["assigned_queue_id"],
                    "assigned_agent_id": tr["assigned_agent_id"],
                    "policy_version_id": tr["policy_version_id"],
                    "escalation_level": int(tr["escalation_level"] or 0),
                    "resolution_code": tr["resolution_code"],
                    "row_version": int(tr["row_version"]),
                    "created_at": tr["created_at"],
                    "updated_at": tr["updated_at"],
                    "resolved_at": tr["resolved_at"],
                    "closed_at": tr["closed_at"],
                    "entity_links": t_links,
                    "brands": brands,
                    "brand_status": brand_status,
                    "partner_ids": t_partners,
                    "slas": t_slas,
                    "financial_actions": t_fin,
                    "partner_cases": t_pcs,
                    "callbacks": t_cbs,
                }
            )
        return out

    def _iter_enriched_ticket_batches(
        self,
        conn: sqlite3.Connection,
        *,
        partner_scope_ids: Optional[Sequence[str]] = None,
        batch_size: int = 250,
    ) -> Iterable[List[Dict[str, Any]]]:
        """Yield enriched ticket batches bounded to `batch_size` rows per SQL page to avoid unbounded RAM load."""
        offset = 0
        while True:
            rows = conn.execute(
                "SELECT * FROM tickets ORDER BY created_at DESC, rowid DESC LIMIT ? OFFSET ?",
                (batch_size, offset),
            ).fetchall()
            if not rows:
                break
            yield self._hydrate_ticket_batch(conn, rows, partner_scope_ids=partner_scope_ids)
            if len(rows) < batch_size:
                break
            offset += batch_size

    def _load_enriched_ticket_rows(
        self,
        conn: sqlite3.Connection,
        *,
        partner_scope_ids: Optional[Sequence[str]] = None,
    ) -> List[Dict[str, Any]]:
        """Load tickets joined with entity attribution, SLA clocks, financial state, partner cases & callbacks."""
        out: List[Dict[str, Any]] = []
        for batch in self._iter_enriched_ticket_batches(conn, partner_scope_ids=partner_scope_ids, batch_size=250):
            out.extend(batch)
        return out

    @staticmethod
    def _matches_filters(
        t: Dict[str, Any], filters: Dict[str, Any], *, now_dt: datetime
    ) -> bool:
        """Apply OR-within-dimension and AND-across-dimensions filtering accurately."""

        def _check_multi(key: str, item_values: Iterable[Optional[str]]) -> bool:
            vals = filters.get(key)
            if not vals:
                return True
            wanted = {str(v) for v in vals if v}
            if not wanted:
                return True
            present = {x for x in item_values if x is not None and x != ""}
            return bool(wanted & present)

        if not _check_multi("domains", [t["domain_category"]]):
            return False
        if not _check_multi("category_ids", [t["category_id"]]):
            return False
        if not _check_multi("subcategory_ids", [t.get("subcategory_id")]):
            return False
        if not _check_multi("priorities", [t["priority"]]):
            return False
        if not _check_multi("statuses", [t["status"]]):
            return False
        if not _check_multi("queue_ids", [t.get("assigned_queue_id")]):
            return False
        if not _check_multi("agent_ids", [t.get("assigned_agent_id")]):
            return False
        if not _check_multi("channels", [t.get("source_channel")]):
            return False
        if not _check_multi("resolution_codes", [t.get("resolution_code")]):
            return False
        if not _check_multi("partner_ids", t["partner_ids"]):
            return False

        # Brand filter supports real brand_id AND special markers UNATTRIBUTED / BRAND_NOT_APPLICABLE
        if filters.get("brands"):
            wanted_b = {str(v) for v in filters["brands"] if v}
            present_b = {b["brand_id"] for b in t["brands"] if b.get("brand_id")}
            if t["brand_status"] == "UNATTRIBUTED":
                present_b.add("UNATTRIBUTED")
            elif t["brand_status"] == "BRAND_NOT_APPLICABLE":
                present_b.add("BRAND_NOT_APPLICABLE")
            if wanted_b and not (wanted_b & present_b):
                return False

        if filters.get("unattributed_brand_only") is True and t["brand_status"] != "UNATTRIBUTED":
            return False

        links = t["entity_links"]
        if not _check_multi("products", [lnk.get("product_id") or lnk.get("product_name") for lnk in links]):
            return False
        if not _check_multi("skus", [lnk.get("sku_id") for lnk in links]):
            return False
        if not _check_multi("batches", [lnk.get("batch_number") for lnk in links]):
            return False
        if not _check_multi("fulfilment_providers", [lnk.get("fulfilment_provider") for lnk in links]):
            return False
        if not _check_multi("order_ids", [lnk["entity_id"] for lnk in links if lnk["entity_type"] == "ORDER"]):
            return False
        if not _check_multi(
            "shipment_ids",
            [lnk.get("shipment_id") or (lnk["entity_id"] if lnk["entity_type"] == "SHIPMENT" else None) for lnk in links],
        ):
            return False

        if filters.get("assignment_states"):
            astates = set(filters["assignment_states"])
            is_assigned = "ASSIGNED" if t.get("assigned_agent_id") else "UNASSIGNED"
            if is_assigned not in astates:
                return False

        if filters.get("sla_states"):
            wanted_s = set(filters["sla_states"])
            present_s = {str(s["state"]) for s in t["slas"]}
            if not (wanted_s & present_s):
                return False
        if filters.get("sla_timers"):
            wanted_tm = set(filters["sla_timers"])
            present_tm = {str(s["timer_type"]) for s in t["slas"]}
            if not (wanted_tm & present_tm):
                return False

        if filters.get("payment_states"):
            wanted_p = set(filters["payment_states"])
            present_p: Set[str] = set()
            for fa in t["financial_actions"]:
                if fa.get("execution_state"):
                    present_p.add(str(fa["execution_state"]))
                if fa.get("financial_state"):
                    present_p.add(str(fa["financial_state"]))
                if fa.get("approval_state"):
                    present_p.add(str(fa["approval_state"]))
            if not (wanted_p & present_p):
                return False

        if filters.get("callback_states"):
            wanted_cb = set(filters["callback_states"])
            present_cb = {str(cb["status"]) for cb in t["callbacks"]}
            if not (wanted_cb & present_cb):
                return False

        if filters.get("ageing_buckets"):
            age_s = _age_seconds(t["created_at"], now_dt)
            if age_s is None:
                return False
            bucket = "LT_24H" if age_s < 86400 else ("D1_TO_3D" if age_s <= 3 * 86400 else "GT_3D")
            if bucket not in set(filters["ageing_buckets"]):
                return False

        # Date range comparisons
        for field_key, f_from, f_to in (
            ("created_at", "created_from", "created_to"),
            ("updated_at", "updated_from", "updated_to"),
            ("resolved_at", "resolved_from", "resolved_to"),
        ):
            v = t.get(field_key)
            if filters.get(f_from) and (not v or v < str(filters[f_from])):
                return False
            if filters.get(f_to) and (not v or v > str(filters[f_to])):
                return False

        if filters.get("sla_due_from") or filters.get("sla_due_to"):
            dues = [str(s["due_at"]) for s in t["slas"] if s.get("due_at")]
            if not dues:
                return False
            earliest_due = min(dues)
            if filters.get("sla_due_from") and earliest_due < str(filters["sla_due_from"]):
                return False
            if filters.get("sla_due_to") and earliest_due > str(filters["sla_due_to"]):
                return False

        q = (filters.get("q") or "").strip().lower()
        if q:
            haystack = " ".join(
                [
                    t["ticket_number"],
                    t["customer_id"],
                    t["subject"],
                    t["domain_category"],
                    *[str(b.get("brand_name") or "") for b in t["brands"]],
                    *[str(lnk.get("sku_id") or "") for lnk in links],
                    *[str(lnk.get("entity_id") or "") for lnk in links],
                ]
            ).lower()
            if q not in haystack:
                return False

        return True

    async def search_tickets(
        self,
        *,
        filters: Dict[str, Any],
        partner_scope_ids: Optional[Sequence[str]] = None,
        now_utc: Optional[datetime] = None,
    ) -> Dict[str, Any]:
        now_dt = now_utc or datetime.now(timezone.utc)
        with self._connect() as conn:
            all_rows = self._load_enriched_ticket_rows(conn, partner_scope_ids=partner_scope_ids)

        matched = [t for t in all_rows if self._matches_filters(t, filters, now_dt=now_dt)]

        sort_by = str(filters.get("sort_by") or "created_at")
        sort_dir = str(filters.get("sort_dir") or "desc").lower()
        reverse = sort_dir != "asc"
        prio_rank = {"P0": 0, "P1": 1, "P2": 2, "P3": 3, "P4": 4}

        def _sort_key(item: Dict[str, Any]) -> Any:
            if sort_by == "priority":
                return (prio_rank.get(item["priority"], 9), item["created_at"])
            if sort_by == "status":
                return (item["status"], item["created_at"])
            if sort_by == "updated_at":
                return item["updated_at"]
            return item["created_at"]

        matched.sort(key=_sort_key, reverse=reverse)
        limit = max(1, min(200, int(filters.get("limit") or 50)))
        offset = max(0, int(filters.get("offset") or 0))
        page = matched[offset : offset + limit]

        sla_clock_count = sum(len(t["slas"]) for t in matched)
        breached_clocks = sum(1 for t in matched for s in t["slas"] if s.get("state") == "BREACHED")
        at_risk_clocks = sum(1 for t in matched for s in t["slas"] if s.get("state") == "AT_RISK")

        return {
            "total_distinct_tickets": len(matched),
            "sla_clock_count": sla_clock_count,
            "breached_sla_clocks": breached_clocks,
            "at_risk_sla_clocks": at_risk_clocks,
            "limit": limit,
            "offset": offset,
            "items": [
                {
                    "id": t["id"],
                    "ticket_number": t["ticket_number"],
                    "customer_id": t["customer_id"],
                    "category_id": t["category_id"],
                    "subcategory_id": t["subcategory_id"],
                    "domain_category": t["domain_category"],
                    "subject": t["subject"],
                    "description": t["description"],
                    "source_channel": t["source_channel"],
                    "status": t["status"],
                    "priority": t["priority"],
                    "severity": t["severity"],
                    "assigned_queue_id": t["assigned_queue_id"],
                    "assigned_agent_id": t["assigned_agent_id"],
                    "policy_version_id": t["policy_version_id"],
                    "escalation_level": t["escalation_level"],
                    "resolution_code": t["resolution_code"],
                    "row_version": t["row_version"],
                    "created_at": t["created_at"],
                    "updated_at": t["updated_at"],
                    "brands": t["brands"],
                    "brand_status": t["brand_status"],
                    "skus": sorted({str(lnk["sku_id"]) for lnk in t["entity_links"] if lnk.get("sku_id")}),
                    "partner_ids": t["partner_ids"],
                    "sla_states": [s["state"] for s in t["slas"]],
                    "entity_links": t["entity_links"],
                }
                for t in page
            ],
        }

    async def compute_dashboard_intelligence(
        self,
        *,
        partner_scope_ids: Optional[Sequence[str]] = None,
        brand_concentration_threshold: int = 2,
        sku_repeat_threshold: int = 2,
        now_utc: Optional[datetime] = None,
    ) -> Dict[str, Any]:
        from zoneinfo import ZoneInfo

        now_dt = now_utc if isinstance(now_utc, datetime) else datetime.now(timezone.utc)
        if now_dt.tzinfo is None:
            now_dt = now_dt.replace(tzinfo=timezone.utc)
        cb_rows: List[sqlite3.Row] = []
        cb_cfg_row: Optional[sqlite3.Row] = None
        with self._connect() as conn:
            rows = self._load_enriched_ticket_rows(conn, partner_scope_ids=partner_scope_ids)
            has_cb = _table_exists(conn, "callback_requests")
            if has_cb and partner_scope_ids is None:
                cb_rows = conn.execute("SELECT * FROM callback_requests").fetchall()
                if _table_exists(conn, "human_support_channel_configs"):
                    cb_cfg_row = conn.execute(
                        "SELECT operating_timezone, max_attempts, callback_windows_json FROM human_support_channel_configs WHERE channel_type = 'CALLBACK_REQUEST'"
                    ).fetchone()

        tz_name = str(cb_cfg_row["operating_timezone"]) if cb_cfg_row is not None else "Asia/Kolkata"
        max_att = int(cb_cfg_row["max_attempts"]) if cb_cfg_row is not None else 3
        tz = ZoneInfo(tz_name or "Asia/Kolkata")
        today_local = now_dt.astimezone(tz).date().isoformat()
        open_callbacks = 0
        unassigned_callbacks = 0
        due_today_callbacks = 0
        overdue_callbacks = 0
        p0_safety_callbacks = 0
        follow_up_callbacks = 0
        exhausted_callbacks = 0
        completed_callbacks = 0
        cb_slot_map: Dict[str, Dict[str, Any]] = {}
        cb_exec_map: Dict[str, Dict[str, Any]] = {}

        def _parse_cb_dt(v: Optional[str]) -> Optional[datetime]:
            if not v:
                return None
            try:
                d = datetime.fromisoformat(v.replace("Z", "+00:00"))
                return d if d.tzinfo is not None else d.replace(tzinfo=timezone.utc)
            except Exception:
                return None

        for r in cb_rows:
            st = str(r["status"])
            is_open = st not in ("COMPLETED", "CANCELLED")
            due_dt = _parse_cb_dt(r["sla_due_at"])
            is_ov = is_open and due_dt is not None and due_dt < now_dt
            ag = r["assigned_agent_id"] or "UNASSIGNED"
            ex = cb_exec_map.setdefault(
                str(ag),
                {"agent_id": r["assigned_agent_id"], "open_count": 0, "overdue_count": 0, "completed_count": 0, "attempts_total": 0},
            )
            ex["attempts_total"] += int(r["attempt_count"] or 0)
            if is_open:
                open_callbacks += 1
                ex["open_count"] += 1
                if not r["assigned_agent_id"]:
                    unassigned_callbacks += 1
                if is_ov:
                    overdue_callbacks += 1
                    ex["overdue_count"] += 1
                if any(_parse_cb_dt(r[col]) and _parse_cb_dt(r[col]).astimezone(tz).date().isoformat() == today_local for col in ("preferred_window_start", "sla_due_at")):  # type: ignore[union-attr]
                    due_today_callbacks += 1
                if bool(r["is_safety_urgent"]) or r["priority"] in ("P0", "P1"):
                    p0_safety_callbacks += 1
                if st in ("SCHEDULED", "ATTEMPTED"):
                    follow_up_callbacks += 1
                if int(r["attempt_count"] or 0) >= max_att:
                    exhausted_callbacks += 1
                slot_id = r["scheduled_slot_id"] or r["preferred_slot_id"] or "UNSLOTTED"
                slot_code = r["scheduled_slot_code"] or r["preferred_slot_code"] or "ANY_OR_UNSLOTTED"
                sw = cb_slot_map.setdefault(
                    str(slot_id),
                    {"slot_id": None if slot_id == "UNSLOTTED" else slot_id, "slot_code": slot_code, "booked_count": 0},
                )
                sw["booked_count"] += 1
            elif st == "COMPLETED":
                completed_callbacks += 1
                ex["completed_count"] += 1

        open_tickets = [t for t in rows if t["status"] not in ("RESOLVED", "CLOSED")]
        p0_safety_tids = {
            t["id"] for t in open_tickets if t["priority"] == "P0"
        }
        sla_breached_tids = {
            t["id"] for t in open_tickets if any(s.get("state") == "BREACHED" for s in t["slas"])
        }
        sla_risk_tids = {
            t["id"] for t in open_tickets if any(s.get("state") == "AT_RISK" for s in t["slas"])
        }
        pay_dispute_tids = {
            t["id"]
            for t in open_tickets
            if t["domain_category"] in ("PAYMENTS", "PAYMENT", "REFUND")
            or any(
                f.get("execution_state") in ("PROPOSED", "DISPATCHING", "SUBMITTED", "UNCERTAIN")
                for f in t["financial_actions"]
            )
        }
        unassigned_tids = {t["id"] for t in open_tickets if not t.get("assigned_agent_id")}
        pend_partner_tids = {
            t["id"]
            for t in open_tickets
            if any(pc.get("status") in ("OPEN", "ACKNOWLEDGED", "IN_PROGRESS") for pc in t["partner_cases"])
        }
        approvals_or_uncertain_tids = {
            t["id"]
            for t in rows
            if any(
                f.get("approval_state") == "PENDING" or f.get("execution_state") == "UNCERTAIN"
                for f in t["financial_actions"]
            )
        }

        # Concentrated brands & repeated SKUs (distinct open ticket IDs per brand/sku)
        brand_map: Dict[str, List[Dict[str, Any]]] = {}
        sku_map: Dict[str, List[Dict[str, Any]]] = {}
        for t in open_tickets:
            seen_b: Set[str] = set()
            for b in t["brands"]:
                bid = b["brand_id"] or ""
                if bid and bid not in seen_b:
                    seen_b.add(bid)
                    brand_map.setdefault(bid, []).append(t)
            seen_s: Set[str] = set()
            for lnk in t["entity_links"]:
                sku = lnk.get("sku_id")
                if sku and str(sku) not in seen_s:
                    seen_s.add(str(sku))
                    sku_map.setdefault(str(sku), []).append(t)

        concentrated_brands = {k: v for k, v in brand_map.items() if len(v) >= brand_concentration_threshold}
        repeated_skus = {k: v for k, v in sku_map.items() if len(v) >= sku_repeat_threshold}

        indicators = {
            "p0_safety": len(p0_safety_tids),
            "sla_breached": len(sla_breached_tids),
            "sla_approaching_breach": len(sla_risk_tids),
            "payment_disputes_and_refunds": len(pay_dispute_tids),
            "concentrated_brand_complaints": len(concentrated_brands),
            "repeated_sku_issues": len(repeated_skus),
            "unassigned_tickets": len(unassigned_tids),
            "pending_partner_responses": len(pend_partner_tids),
            "pending_callbacks": open_callbacks,
            "unassigned_callbacks": unassigned_callbacks,
            "due_today_callbacks": due_today_callbacks,
            "overdue_callbacks": overdue_callbacks,
            "p0_safety_callbacks": p0_safety_callbacks,
            "follow_up_callbacks": follow_up_callbacks,
            "exhausted_callbacks": exhausted_callbacks,
            "financial_approvals_and_uncertain": len(approvals_or_uncertain_tids),
        }

        def _build_bucket_row(
            *,
            bucket_id: str,
            bucket_type: str,
            bucket_name: str,
            members: List[Dict[str, Any]],
            rank_weight: int,
            reason: str,
            filter_preset: Dict[str, Any],
        ) -> Dict[str, Any]:
            unique_members = list({m["id"]: m for m in members}.values())
            dues = [str(s["due_at"]) for m in unique_members for s in m["slas"] if s.get("due_at")]
            owners = sorted({str(m["assigned_queue_id"] or m["assigned_agent_id"]) for m in unique_members if m.get("assigned_queue_id") or m.get("assigned_agent_id")})
            return {
                "bucket_id": bucket_id,
                "bucket_type": bucket_type,
                "bucket_name": bucket_name,
                "distinct_open_ticket_count": len(unique_members),
                "p0_p1_count": sum(1 for m in unique_members if m["priority"] in ("P0", "P1")),
                "sla_clock_count": sum(len(m["slas"]) for m in unique_members),
                "breached_count": sum(1 for m in unique_members if any(s.get("state") == "BREACHED" for s in m["slas"])),
                "at_risk_count": sum(1 for m in unique_members if any(s.get("state") == "AT_RISK" for s in m["slas"])),
                "oldest_outstanding_at": min((m["created_at"] for m in unique_members), default=None),
                "earliest_sla_deadline": min(dues) if dues else None,
                "prioritization_reason": reason,
                "assigned_queue_or_owner": owners[0] if len(owners) == 1 else ("MULTI" if owners else "UNASSIGNED"),
                "filter_preset": filter_preset,
                "_sort_key": (
                    rank_weight,
                    0 if bucket_id == "prio:p0-safety" else 1,
                    -sum(1 for m in unique_members if m["priority"] == "P0"),
                    -sum(1 for m in unique_members if any(s.get("state") == "BREACHED" for s in m["slas"])),
                    -len(unique_members),
                ),
            }

        bucket_candidates: List[Dict[str, Any]] = []
        if p0_safety_tids:
            bucket_candidates.append(
                _build_bucket_row(
                    bucket_id="prio:p0-safety",
                    bucket_type="PRIORITY",
                    bucket_name="P0 Safety Escalations (24x7 Continuous)",
                    members=[t for t in open_tickets if t["id"] in p0_safety_tids],
                    rank_weight=0,
                    reason="Mandatory P0 safety override — continuous 24x7 clock",
                    filter_preset={"priorities": ["P0"], "statuses": ["NEW", "TRIAGED", "IN_PROGRESS", "WAITING_CUSTOMER", "WAITING_PARTNER"]},
                )
            )
        if sla_breached_tids:
            bucket_candidates.append(
                _build_bucket_row(
                    bucket_id="sla:breached",
                    bucket_type="SLA",
                    bucket_name="SLA Breached Queue",
                    members=[t for t in open_tickets if t["id"] in sla_breached_tids],
                    rank_weight=1,
                    reason="One or more SLA timers have breached deadline",
                    filter_preset={"sla_states": ["BREACHED"]},
                )
            )
        if sla_risk_tids:
            bucket_candidates.append(
                _build_bucket_row(
                    bucket_id="sla:at-risk",
                    bucket_type="SLA",
                    bucket_name="SLA Approaching Breach",
                    members=[t for t in open_tickets if t["id"] in sla_risk_tids],
                    rank_weight=2,
                    reason="SLA warning threshold crossed",
                    filter_preset={"sla_states": ["AT_RISK"]},
                )
            )
        for bid, b_members in concentrated_brands.items():
            b_name = next((b["brand_name"] for b in b_members[0]["brands"] if b["brand_id"] == bid), bid)
            has_p0 = any(m["priority"] == "P0" for m in b_members)
            bucket_candidates.append(
                _build_bucket_row(
                    bucket_id=f"brand:{bid}",
                    bucket_type="BRAND",
                    bucket_name=f"Brand Surge: {b_name}",
                    members=b_members,
                    rank_weight=0 if has_p0 else 3,
                    reason=f"Concentrated complaints ({len(b_members)} open tickets) on brand",
                    filter_preset={"brands": [bid]},
                )
            )
        for sku, s_members in repeated_skus.items():
            has_p0 = any(m["priority"] == "P0" for m in s_members)
            bucket_candidates.append(
                _build_bucket_row(
                    bucket_id=f"sku:{sku}",
                    bucket_type="SKU",
                    bucket_name=f"Repeated SKU Issue: {sku}",
                    members=s_members,
                    rank_weight=0 if has_p0 else 4,
                    reason=f"Repeated product complaints on SKU {sku}",
                    filter_preset={"skus": [sku]},
                )
            )
        if pay_dispute_tids:
            bucket_candidates.append(
                _build_bucket_row(
                    bucket_id="issue:payments-refunds",
                    bucket_type="ISSUE",
                    bucket_name="Payment Disputes & Pending Refunds",
                    members=[t for t in open_tickets if t["id"] in pay_dispute_tids],
                    rank_weight=5,
                    reason="Active payment or financial execution holding resolution",
                    filter_preset={"domains": ["PAYMENTS"]},
                )
            )
        if unassigned_tids:
            bucket_candidates.append(
                _build_bucket_row(
                    bucket_id="queue:unassigned",
                    bucket_type="QUEUE",
                    bucket_name="Unassigned Open Intake",
                    members=[t for t in open_tickets if t["id"] in unassigned_tids],
                    rank_weight=6,
                    reason="Open tickets awaiting agent ownership claim/assignment",
                    filter_preset={"assignment_states": ["UNASSIGNED"], "statuses": ["NEW", "TRIAGED", "IN_PROGRESS"]},
                )
            )
        if pend_partner_tids:
            bucket_candidates.append(
                _build_bucket_row(
                    bucket_id="partner:pending",
                    bucket_type="PARTNER",
                    bucket_name="Pending Partner Responses",
                    members=[t for t in open_tickets if t["id"] in pend_partner_tids],
                    rank_weight=7,
                    reason="Subcase awaiting partner acknowledgement or proposal",
                    filter_preset={"statuses": ["WAITING_PARTNER", "IN_PROGRESS", "TRIAGED", "NEW"]},
                )
            )

        bucket_candidates.sort(key=lambda r: r["_sort_key"])
        for row in bucket_candidates:
            row.pop("_sort_key", None)

        return {
            "total_distinct_open_tickets": len(open_tickets),
            "total_sla_clocks": sum(len(t["slas"]) for t in open_tickets),
            "indicators": indicators,
            "priority_buckets": bucket_candidates,
            "callback_operations_summary": {
                "open_callbacks": open_callbacks,
                "unassigned_callbacks": unassigned_callbacks,
                "due_today_callbacks": due_today_callbacks,
                "overdue_callbacks": overdue_callbacks,
                "p0_safety_callbacks": p0_safety_callbacks,
                "follow_up_callbacks": follow_up_callbacks,
                "exhausted_callbacks": exhausted_callbacks,
                "completed_callbacks": completed_callbacks,
                "slot_workload": sorted(cb_slot_map.values(), key=lambda x: (-x["booked_count"], str(x["slot_code"]))),
                "executive_workload": sorted(cb_exec_map.values(), key=lambda x: (-x["overdue_count"], -x["open_count"])),
            },
        }

    async def compute_issue_buckets(
        self,
        *,
        dimension: str,
        secondary_dimension: Optional[str] = None,
        include_closed: bool = False,
        partner_scope_ids: Optional[Sequence[str]] = None,
    ) -> Dict[str, Any]:
        with self._connect() as conn:
            rows = self._load_enriched_ticket_rows(conn, partner_scope_ids=partner_scope_ids)
        scoped = rows if include_closed else [t for t in rows if t["status"] not in ("RESOLVED", "CLOSED")]

        def _keys_for(t: Dict[str, Any], dim: str) -> List[Tuple[str, str]]:
            if dim == "BRAND":
                if t["brands"]:
                    return [(b["brand_id"] or "", b["brand_name"] or b["brand_id"] or "") for b in t["brands"]]
                if t["brand_status"] == "BRAND_NOT_APPLICABLE":
                    return [("BRAND_NOT_APPLICABLE", "Non-Brand Issues (Payments/Rewards/Account)")]
                return [("UNATTRIBUTED", "Unattributed Commerce Issues (Missing Brand)")]
            if dim == "ISSUE_CATEGORY":
                return [(t["domain_category"], t["domain_category"])]
            if dim == "PRODUCT":
                vals = sorted({str(lnk.get("product_id") or "") for lnk in t["entity_links"] if lnk.get("product_id")})
                return [(v, v) for v in vals] if vals else [("UNATTRIBUTED", "Unattributed Product")]
            if dim == "SKU":
                vals = sorted({str(lnk.get("sku_id") or "") for lnk in t["entity_links"] if lnk.get("sku_id")})
                return [(v, v) for v in vals] if vals else [("UNATTRIBUTED", "Unattributed SKU")]
            if dim == "PARTNER":
                return [(p, p) for p in t["partner_ids"]] if t["partner_ids"] else [("PLATFORM", "Direct / Unassigned Partner")]
            if dim == "SLA":
                states = sorted({str(s["state"]) for s in t["slas"]})
                return [(s, f"SLA {s}") for s in states] if states else [("NO_ACTIVE_SLA", "No SLA Instance")]
            return [(t["domain_category"], t["domain_category"])]

        grouped: Dict[Tuple[str, str], Dict[str, Any]] = {}
        for t in scoped:
            k1_list = _keys_for(t, dimension)
            k2_list = _keys_for(t, secondary_dimension) if secondary_dimension else [("", "")]
            for k1, l1 in k1_list:
                for k2, l2 in k2_list:
                    gkey = (k1, k2)
                    label = f"{l1} · {l2}" if secondary_dimension else l1
                    entry = grouped.setdefault(
                        gkey,
                        {
                            "bucket_key": k1 if not secondary_dimension else f"{k1}::{k2}",
                            "primary_key": k1,
                            "secondary_key": k2 or None,
                            "bucket_name": label,
                            "ticket_map": {},
                        },
                    )
                    entry["ticket_map"][t["id"]] = t

        buckets_out: List[Dict[str, Any]] = []
        distinct_all_tids: Set[str] = set()
        for entry in grouped.values():
            members = list(entry["ticket_map"].values())
            for m in members:
                distinct_all_tids.add(m["id"])
            dues = [str(s["due_at"]) for m in members for s in m["slas"] if s.get("due_at")]
            buckets_out.append(
                {
                    "bucket_key": entry["bucket_key"],
                    "primary_key": entry["primary_key"],
                    "secondary_key": entry["secondary_key"],
                    "bucket_name": entry["bucket_name"],
                    "distinct_ticket_count": len(members),
                    "p0_count": sum(1 for m in members if m["priority"] == "P0"),
                    "p0_p1_count": sum(1 for m in members if m["priority"] in ("P0", "P1")),
                    "sla_clock_count": sum(len(m["slas"]) for m in members),
                    "breached_count": sum(1 for m in members if any(s.get("state") == "BREACHED" for s in m["slas"])),
                    "at_risk_count": sum(1 for m in members if any(s.get("state") == "AT_RISK" for s in m["slas"])),
                    "oldest_created_at": min((m["created_at"] for m in members), default=None),
                    "earliest_sla_deadline": min(dues) if dues else None,
                    "ticket_ids": sorted(m["id"] for m in members)[:100],
                }
            )
        buckets_out.sort(key=lambda b: (-b["p0_count"], -b["breached_count"], -b["distinct_ticket_count"], b["bucket_name"]))

        return {
            "dimension": dimension,
            "secondary_dimension": secondary_dimension,
            "total_distinct_tickets": len(distinct_all_tids),
            "sum_bucket_memberships": sum(b["distinct_ticket_count"] for b in buckets_out),
            "total_sla_clocks": sum(len(t["slas"]) for t in scoped if t["id"] in distinct_all_tids),
            "buckets": buckets_out,
        }

    async def escalate_ticket_atomic(
        self,
        *,
        ticket_id: str,
        expected_row_version: int,
        target_level: Optional[int],
        priority_override: Optional[str],
        reason: str,
        audit_entry: Any,
    ) -> int:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            row = conn.execute(
                "SELECT id, status, escalation_level, priority, row_version FROM tickets WHERE id = ?",
                (ticket_id,),
            ).fetchone()
            if row is None:
                conn.rollback()
                raise EntityNotFoundError(f"Ticket not found: {ticket_id}")
            if int(row["row_version"]) != expected_row_version:
                conn.rollback()
                raise ConcurrencyConflictError("Concurrent ticket escalation conflict")
            new_level = target_level if target_level is not None else min(3, int(row["escalation_level"] or 0) + 1)
            new_prio = priority_override or row["priority"]
            now = _now_iso()
            cur = conn.execute(
                """
                UPDATE tickets
                   SET escalation_level = ?, priority = ?, row_version = row_version + 1, updated_at = ?
                 WHERE id = ? AND row_version = ?
                """,
                (new_level, new_prio, now, ticket_id, expected_row_version),
            )
            if cur.rowcount != 1:
                conn.rollback()
                raise ConcurrencyConflictError("Concurrent ticket escalation conflict")
            self._insert_audit(conn, audit_entry)
            conn.commit()
            return expected_row_version + 1
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._core._close_if_needed(conn)

    # ---------------- Saved Views ----------------

    async def list_saved_views(
        self, *, owner_actor_id: str, scope_type: Optional[str] = None
    ) -> List[Dict[str, Any]]:
        with self._connect() as conn:
            if scope_type:
                rows = conn.execute(
                    "SELECT * FROM admin_saved_views WHERE owner_actor_id = ? AND scope_type = ? ORDER BY is_personal_default DESC, updated_at DESC",
                    (owner_actor_id, scope_type),
                ).fetchall()
            else:
                rows = conn.execute(
                    "SELECT * FROM admin_saved_views WHERE owner_actor_id = ? ORDER BY is_personal_default DESC, updated_at DESC",
                    (owner_actor_id,),
                ).fetchall()
        return [
            {
                "id": r["id"],
                "owner_actor_id": r["owner_actor_id"],
                "scope_type": r["scope_type"],
                "name": r["name"],
                "is_personal_default": bool(r["is_personal_default"]),
                "filters": json.loads(r["filters_json"]),
                "grouping": json.loads(r["grouping_json"]),
                "columns": json.loads(r["columns_json"]),
                "created_at": r["created_at"],
                "updated_at": r["updated_at"],
            }
            for r in rows
        ]

    async def create_saved_view(
        self,
        *,
        owner_actor_id: str,
        scope_type: str,
        name: str,
        is_personal_default: bool,
        filters: Dict[str, Any],
        grouping: Dict[str, Any],
        columns: List[str],
        audit_entry: Any,
    ) -> Dict[str, Any]:
        vid = f"view_{uuid.uuid4().hex[:12]}"
        now = _now_iso()
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            if is_personal_default:
                conn.execute(
                    "UPDATE admin_saved_views SET is_personal_default = 0 WHERE owner_actor_id = ? AND scope_type = ?",
                    (owner_actor_id, scope_type),
                )
            conn.execute(
                """
                INSERT INTO admin_saved_views (
                    id, owner_actor_id, scope_type, name, is_personal_default,
                    filters_json, grouping_json, columns_json, shared_roles_json,
                    created_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, '[]', ?, ?)
                """,
                (
                    vid,
                    owner_actor_id,
                    scope_type,
                    name.strip(),
                    int(is_personal_default),
                    json.dumps(filters, sort_keys=True),
                    json.dumps(grouping, sort_keys=True),
                    json.dumps(columns),
                    now,
                    now,
                ),
            )
            self._insert_audit(conn, audit_entry)
            conn.commit()
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._core._close_if_needed(conn)
        return {
            "id": vid,
            "owner_actor_id": owner_actor_id,
            "scope_type": scope_type,
            "name": name.strip(),
            "is_personal_default": is_personal_default,
            "filters": filters,
            "grouping": grouping,
            "columns": columns,
            "created_at": now,
            "updated_at": now,
        }

    async def delete_saved_view(self, *, view_id: str, owner_actor_id: str, audit_entry: Any) -> None:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            row = conn.execute("SELECT owner_actor_id FROM admin_saved_views WHERE id = ?", (view_id,)).fetchone()
            if row is None:
                conn.rollback()
                raise EntityNotFoundError("Saved view not found")
            if row["owner_actor_id"] != owner_actor_id:
                conn.rollback()
                raise EntityNotFoundError("Saved view not found for actor")
            conn.execute("DELETE FROM admin_saved_views WHERE id = ?", (view_id,))
            self._insert_audit(conn, audit_entry)
            conn.commit()
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._core._close_if_needed(conn)

    # ---------------- Extended Typed Reports ----------------

    async def build_extended_report(
        self,
        report_slug: str,
        *,
        from_utc: str,
        to_utc: str,
        group_by: Optional[str] = None,
        partner_scope_ids: Optional[Sequence[str]] = None,
        now_utc: Optional[datetime] = None,
    ) -> Dict[str, Any]:
        now_dt = now_utc or datetime.now(timezone.utc)
        with self._connect() as conn:
            rows = self._load_enriched_ticket_rows(conn, partner_scope_ids=partner_scope_ids)
            in_win = [t for t in rows if from_utc <= t["created_at"] <= to_utc]

            if report_slug == "daily-operations":
                open_t = [t for t in rows if t["status"] not in ("RESOLVED", "CLOSED")]
                return {
                    "report": "daily-operations",
                    "window": {"from_utc": from_utc, "to_utc": to_utc},
                    "intake_in_window": len(in_win),
                    "resolved_in_window": sum(1 for t in rows if t.get("resolved_at") and from_utc <= str(t["resolved_at"]) <= to_utc),
                    "open_backlog": len(open_t),
                    "p0_safety_open": sum(1 for t in open_t if t["priority"] == "P0"),
                    "food_safety_non_p0_open": sum(1 for t in open_t if t["domain_category"] == "FOOD_SAFETY" and t["priority"] != "P0"),
                    "unassigned_open": sum(1 for t in open_t if not t.get("assigned_agent_id")),
                    "breached_sla_open": sum(1 for t in open_t if any(s.get("state") == "BREACHED" for s in t["slas"])),
                }

            if report_slug == "ageing":
                open_t = [t for t in rows if t["status"] not in ("RESOLVED", "CLOSED")]
                buckets = {"lt_24h": 0, "1d_to_3d": 0, "3d_to_7d": 0, "gt_7d": 0}
                by_group: Dict[str, Dict[str, int]] = {}
                for t in open_t:
                    age = _age_seconds(t["created_at"], now_dt) or 0.0
                    bk = "lt_24h" if age < 86400 else ("1d_to_3d" if age <= 3 * 86400 else ("3d_to_7d" if age <= 7 * 86400 else "gt_7d"))
                    buckets[bk] += 1
                    gval = t["domain_category"] if group_by != "priority" else t["priority"]
                    gb = by_group.setdefault(gval, {"lt_24h": 0, "1d_to_3d": 0, "3d_to_7d": 0, "gt_7d": 0, "total": 0})
                    gb[bk] += 1
                    gb["total"] += 1
                return {
                    "report": "ageing",
                    "window": {"from_utc": from_utc, "to_utc": to_utc},
                    "open_tickets": len(open_t),
                    "buckets": buckets,
                    "by_group": [{"group": k, **v} for k, v in sorted(by_group.items())],
                }

            if report_slug == "resolution-performance":
                resolved = [t for t in in_win if t.get("resolved_at")]
                res_secs = [
                    d for t in resolved if (d := _age_seconds(t["created_at"], _parse_dt(t["resolved_at"]) or now_dt)) is not None
                ]
                by_outcome: Dict[str, int] = {}
                for t in resolved:
                    rc = t.get("resolution_code") or "UNSPECIFIED"
                    by_outcome[rc] = by_outcome.get(rc, 0) + 1
                return {
                    "report": "resolution-performance",
                    "window": {"from_utc": from_utc, "to_utc": to_utc},
                    "total_tickets": len(in_win),
                    "resolved_count": len(resolved),
                    "resolution_rate": round(len(resolved) / len(in_win), 4) if in_win else None,
                    "avg_resolution_seconds": round(sum(res_secs) / len(res_secs), 2) if res_secs else None,
                    "by_resolution_code": by_outcome,
                }

            if report_slug == "agents-queues":
                by_queue: Dict[str, Dict[str, int]] = {}
                by_agent: Dict[str, Dict[str, int]] = {}
                for t in in_win:
                    q = t.get("assigned_queue_id") or "UNASSIGNED"
                    a = t.get("assigned_agent_id") or "UNASSIGNED"
                    qrow = by_queue.setdefault(q, {"total": 0, "open": 0, "resolved": 0, "breached": 0})
                    arow = by_agent.setdefault(a, {"total": 0, "open": 0, "resolved": 0, "breached": 0})
                    for target in (qrow, arow):
                        target["total"] += 1
                        if t["status"] in ("RESOLVED", "CLOSED"):
                            target["resolved"] += 1
                        else:
                            target["open"] += 1
                        if any(s.get("state") == "BREACHED" for s in t["slas"]):
                            target["breached"] += 1
                return {
                    "report": "agents-queues",
                    "window": {"from_utc": from_utc, "to_utc": to_utc},
                    "queues": [{"queue_id": k, **v} for k, v in sorted(by_queue.items())],
                    "agents": [{"agent_id": k, **v} for k, v in sorted(by_agent.items())],
                }

            if report_slug == "brands":
                bmap: Dict[str, Dict[str, Any]] = {}
                for t in in_win:
                    keys: List[Tuple[str, str]]
                    if t["brands"]:
                        keys = [(b["brand_id"] or "", b["brand_name"] or b["brand_id"] or "") for b in t["brands"]]
                    elif t["brand_status"] == "BRAND_NOT_APPLICABLE":
                        keys = [("BRAND_NOT_APPLICABLE", "Non-Brand Issues")]
                    else:
                        keys = [("UNATTRIBUTED", "Unattributed Commerce")]
                    for bid, bname in keys:
                        rec = bmap.setdefault(
                            bid,
                            {"brand_id": bid, "brand_name": bname, "ticket_ids": set(), "p0_count": 0, "breached": 0, "open": 0},
                        )
                        if t["id"] not in rec["ticket_ids"]:
                            rec["ticket_ids"].add(t["id"])
                            if t["priority"] == "P0":
                                rec["p0_count"] += 1
                            if any(s.get("state") == "BREACHED" for s in t["slas"]):
                                rec["breached"] += 1
                            if t["status"] not in ("RESOLVED", "CLOSED"):
                                rec["open"] += 1
                items = [
                    {
                        "brand_id": v["brand_id"],
                        "brand_name": v["brand_name"],
                        "distinct_tickets": len(v["ticket_ids"]),
                        "open_tickets": v["open"],
                        "p0_count": v["p0_count"],
                        "breached_sla": v["breached"],
                    }
                    for v in bmap.values()
                ]
                items.sort(key=lambda x: (-x["p0_count"], -x["distinct_tickets"]))
                return {"report": "brands", "window": {"from_utc": from_utc, "to_utc": to_utc}, "distinct_tickets": len(in_win), "items": items}

            if report_slug == "product-safety":
                safety = [t for t in in_win if t["domain_category"] == "FOOD_SAFETY" or t["priority"] == "P0"]
                return {
                    "report": "product-safety",
                    "window": {"from_utc": from_utc, "to_utc": to_utc},
                    "total_safety_incidents": len(safety),
                    "open_safety_incidents": sum(1 for t in safety if t["status"] not in ("RESOLVED", "CLOSED")),
                    "batches_affected": sorted({str(lnk["batch_number"]) for t in safety for lnk in t["entity_links"] if lnk.get("batch_number")}),
                    "skus_affected": sorted({str(lnk["sku_id"]) for t in safety for lnk in t["entity_links"] if lnk.get("sku_id")}),
                }

            if report_slug == "payment-refunds":
                acts = [fa for t in in_win for fa in t["financial_actions"]]
                by_exec: Dict[str, int] = {}
                by_fin: Dict[str, int] = {}
                for fa in acts:
                    by_exec[str(fa.get("execution_state"))] = by_exec.get(str(fa.get("execution_state")), 0) + 1
                    by_fin[str(fa.get("financial_state"))] = by_fin.get(str(fa.get("financial_state")), 0) + 1
                return {
                    "report": "payment-refunds",
                    "window": {"from_utc": from_utc, "to_utc": to_utc},
                    "payment_dispute_tickets": sum(1 for t in in_win if t["domain_category"] in ("PAYMENTS", "PAYMENT", "REFUND")),
                    "total_financial_actions": len(acts),
                    "by_execution_state": by_exec,
                    "by_financial_state": by_fin,
                }

            if report_slug == "callbacks":
                if partner_scope_ids is not None:
                    raise AuthorizationDeniedError("Partner-scoped principal cannot access platform callback report")
                cbs = conn.execute(
                    "SELECT * FROM callback_requests WHERE created_at >= ? AND created_at <= ?",
                    (from_utc, to_utc),
                ).fetchall() if _table_exists(conn, "callback_requests") else []
                cb_ids = [str(c["id"]) for c in cbs]
                cb_events = []
                if cb_ids and _table_exists(conn, "callback_events"):
                    placeholders = ",".join("?" for _ in cb_ids)
                    cb_events = conn.execute(
                        f"SELECT * FROM callback_events WHERE callback_id IN ({placeholders})",
                        cb_ids,
                    ).fetchall()
                by_status: Dict[str, int] = {}
                by_outcome: Dict[str, int] = {}
                by_surface: Dict[str, int] = {}
                by_domain: Dict[str, int] = {}
                by_priority: Dict[str, int] = {}
                slot_util: Dict[str, Dict[str, Any]] = {}
                agent_perf: Dict[str, Dict[str, Any]] = {}
                attempts_sum = 0
                completed_attempts_sum = 0
                completed_cnt = 0
                cancelled_cnt = 0
                reschedule_cnt = sum(1 for ev in cb_events if ev["event_type"] == "RESCHEDULED")
                safety_esc_cnt = sum(1 for c in cbs if bool(c["is_safety_urgent"]))
                ticket_conv_cnt = sum(1 for c in cbs if c["ticket_id"] is not None)
                enquiry_no_tkt_cnt = sum(
                    1
                    for c in cbs
                    if "enquiry_closed_without_ticket" in set(c.keys()) and bool(c["enquiry_closed_without_ticket"])
                )
                first_attempt_conn = 0
                sla_compliant = 0
                sla_evaluated = 0
                overdue_open = 0
                now_iso_rep = datetime.now(timezone.utc).isoformat()
                for ev in cb_events:
                    if ev["attempt_outcome"]:
                        out_k = str(ev["attempt_outcome"])
                        by_outcome[out_k] = by_outcome.get(out_k, 0) + 1
                for c in cbs:
                    ckeys = set(c.keys())
                    st = str(c["status"])
                    by_status[st] = by_status.get(st, 0) + 1
                    surf = str(c["source_surface"]) if "source_surface" in ckeys and c["source_surface"] else "CUSTOMER_CARE"
                    by_surface[surf] = by_surface.get(surf, 0) + 1
                    dom = str(c["domain_category"])
                    by_domain[dom] = by_domain.get(dom, 0) + 1
                    pr = str(c["priority"])
                    by_priority[pr] = by_priority.get(pr, 0) + 1
                    atts = int(c["attempt_count"] or 0)
                    attempts_sum += atts
                    slot_c = str((c["scheduled_slot_code"] if "scheduled_slot_code" in ckeys else None) or (c["preferred_slot_code"] if "preferred_slot_code" in ckeys else None) or "UNSLOTTED")
                    su = slot_util.setdefault(slot_c, {"slot_code": slot_c, "total": 0, "completed": 0, "cancelled": 0})
                    su["total"] += 1
                    ag_k = str(c["assigned_agent_id"] or "UNASSIGNED")
                    ap = agent_perf.setdefault(ag_k, {"agent_id": c["assigned_agent_id"], "total": 0, "completed": 0, "attempts": 0})
                    ap["total"] += 1
                    ap["attempts"] += atts
                    if st == "COMPLETED":
                        completed_cnt += 1
                        completed_attempts_sum += atts
                        su["completed"] += 1
                        ap["completed"] += 1
                        if atts <= 1 and c["last_attempt_outcome"] in ("CONNECTED", "ANSWERED", "COMPLETED"):
                            first_attempt_conn += 1
                        if c["sla_due_at"]:
                            sla_evaluated += 1
                            if (c["completed_at"] or c["updated_at"]) <= c["sla_due_at"]:
                                sla_compliant += 1
                    elif st == "CANCELLED":
                        cancelled_cnt += 1
                        su["cancelled"] += 1
                    elif c["sla_due_at"]:
                        sla_evaluated += 1
                        if str(c["sla_due_at"]) < now_iso_rep:
                            overdue_open += 1
                total_cbs = len(cbs)
                return {
                    "report": "callbacks",
                    "window": {"from_utc": from_utc, "to_utc": to_utc},
                    "total_callbacks": total_cbs,
                    "by_status": by_status,
                    "by_outcome": by_outcome,
                    "by_source_surface": by_surface,
                    "by_domain_category": by_domain,
                    "by_priority": by_priority,
                    "completed_count": completed_cnt,
                    "cancelled_count": cancelled_cnt,
                    "reschedule_count": reschedule_cnt,
                    "overdue_count": overdue_open,
                    "total_dial_attempts": attempts_sum,
                    "completion_rate": round(completed_cnt / total_cbs, 4) if total_cbs else 0.0,
                    "first_attempt_connection_rate": round(first_attempt_conn / completed_cnt, 4) if completed_cnt else 0.0,
                    "avg_attempts_to_complete": round(completed_attempts_sum / completed_cnt, 2) if completed_cnt else 0.0,
                    "sla_compliance_rate": round(sla_compliant / sla_evaluated, 4) if sla_evaluated else 1.0,
                    "ticket_conversion_count": ticket_conv_cnt,
                    "enquiry_closed_without_ticket_count": enquiry_no_tkt_cnt,
                    "safety_escalation_count": safety_esc_cnt,
                    "slot_utilization": sorted(slot_util.values(), key=lambda x: -x["total"]),
                    "agent_performance": sorted(agent_perf.values(), key=lambda x: (-x["completed"], -x["total"])),
                }

            if report_slug == "notifications":
                if partner_scope_ids is not None:
                    raise AuthorizationDeniedError("Partner-scoped principal cannot access platform notification report")
                notifs = conn.execute(
                    "SELECT state, channel, COUNT(*) AS cnt FROM notification_deliveries WHERE created_at >= ? AND created_at <= ? GROUP BY state, channel",
                    (from_utc, to_utc),
                ).fetchall() if _table_exists(conn, "notification_deliveries") else []
                by_state: Dict[str, int] = {}
                by_ch: Dict[str, int] = {}
                total = 0
                for n in notifs:
                    cnt = int(n["cnt"])
                    total += cnt
                    by_state[n["state"]] = by_state.get(n["state"], 0) + cnt
                    by_ch[n["channel"]] = by_ch.get(n["channel"], 0) + cnt
                return {
                    "report": "notifications",
                    "window": {"from_utc": from_utc, "to_utc": to_utc},
                    "total_deliveries": total,
                    "by_state": by_state,
                    "by_channel": by_ch,
                }

        raise EntityNotFoundError(f"Unsupported report slug: {report_slug}")

    # ---------------- Export Storage & Extraction ----------------

    async def save_export_job(self, job: Dict[str, Any], *, audit_entry: Any) -> Dict[str, Any]:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            conn.execute(
                """
                INSERT INTO admin_export_jobs (
                    id, requested_by, actor_role, partner_scope_json, dataset, export_format,
                    filters_json, selected_ids_json, columns_json, status, row_count,
                    content_bytes, content_sha256, mime_type, expires_at, error_message,
                    metadata_json, created_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    job["id"],
                    job["requested_by"],
                    job["actor_role"],
                    json.dumps(job["partner_scope"]),
                    job["dataset"],
                    job["export_format"],
                    json.dumps(job["filters"], sort_keys=True),
                    json.dumps(job["selected_ids"]),
                    json.dumps(job["columns"]),
                    job["status"],
                    job["row_count"],
                    job.get("content_bytes"),
                    job.get("content_sha256"),
                    job.get("mime_type"),
                    job["expires_at"],
                    job.get("error_message"),
                    json.dumps(job.get("metadata") or {}, sort_keys=True),
                    job["created_at"],
                    job["updated_at"],
                ),
            )
            self._insert_audit(conn, audit_entry)
            conn.commit()
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._core._close_if_needed(conn)
        return self._sanitize_job_meta(job)

    async def complete_export_job(
        self,
        export_id: str,
        *,
        columns: Sequence[str],
        row_count: int,
        content_bytes: bytes,
        content_sha256: str,
        mime_type: str,
        metadata: Dict[str, Any],
        updated_at: str,
        audit_entry: Any,
    ) -> Dict[str, Any]:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute(
                """
                UPDATE admin_export_jobs
                   SET columns_json = ?, status = 'READY', row_count = ?,
                       content_bytes = ?, content_sha256 = ?, mime_type = ?,
                       error_message = NULL, metadata_json = ?, updated_at = ?
                 WHERE id = ?
                """,
                (
                    json.dumps(list(columns)),
                    row_count,
                    content_bytes,
                    content_sha256,
                    mime_type,
                    json.dumps(metadata, sort_keys=True),
                    updated_at,
                    export_id,
                ),
            )
            if cur.rowcount != 1:
                conn.rollback()
                raise EntityNotFoundError("Export job not found")
            self._insert_audit(conn, audit_entry)
            r = conn.execute("SELECT * FROM admin_export_jobs WHERE id = ?", (export_id,)).fetchone()
            conn.commit()
            return self._sanitize_job_meta(r)
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._core._close_if_needed(conn)

    async def fail_export_job(
        self,
        export_id: str,
        *,
        row_count: int,
        error_message: str,
        metadata: Dict[str, Any],
        updated_at: str,
        audit_entry: Any,
    ) -> Dict[str, Any]:
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            cur = conn.execute(
                """
                UPDATE admin_export_jobs
                   SET status = 'FAILED', row_count = ?, content_bytes = NULL,
                       content_sha256 = NULL, mime_type = NULL, error_message = ?,
                       metadata_json = ?, updated_at = ?
                 WHERE id = ?
                """,
                (
                    row_count,
                    error_message,
                    json.dumps(metadata, sort_keys=True),
                    updated_at,
                    export_id,
                ),
            )
            if cur.rowcount != 1:
                conn.rollback()
                raise EntityNotFoundError("Export job not found")
            self._insert_audit(conn, audit_entry)
            r = conn.execute("SELECT * FROM admin_export_jobs WHERE id = ?", (export_id,)).fetchone()
            conn.commit()
            return self._sanitize_job_meta(r)
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._core._close_if_needed(conn)

    @staticmethod
    def _sanitize_job_meta(row: Any, *, include_auth_manifest: bool = False) -> Dict[str, Any]:
        r = dict(row)
        raw_meta = r.get("metadata_json")
        if isinstance(raw_meta, str):
            try:
                meta_obj = json.loads(raw_meta or "{}")
            except ValueError:
                meta_obj = {}
        else:
            meta_obj = dict(r.get("metadata") or {})
        auth_manifest = meta_obj.pop("_auth_manifest", None)
        meta_obj.pop("exported_ticket_ids", None)
        meta_obj.pop("exported_case_ids", None)
        has_purged_col = "bytes_purged" in r
        bytes_purged = bool(r["bytes_purged"]) if has_purged_col else (r.get("content_bytes") is None)
        out = {
            "id": r["id"],
            "requested_by": r["requested_by"],
            "actor_role": r["actor_role"],
            "partner_scope": json.loads(r["partner_scope_json"]) if isinstance(r.get("partner_scope_json"), str) else list(r.get("partner_scope", [])),
            "dataset": r["dataset"],
            "export_format": r["export_format"],
            "status": r["status"],
            "row_count": int(r["row_count"]),
            "content_sha256": r.get("content_sha256"),
            "mime_type": r.get("mime_type"),
            "expires_at": r["expires_at"],
            "error_message": r.get("error_message"),
            "metadata": meta_obj,
            "bytes_purged": bytes_purged,
            "created_at": r["created_at"],
            "updated_at": r["updated_at"],
        }
        if include_auth_manifest:
            out["_auth_manifest"] = auth_manifest
        return out

    async def list_export_jobs(self, *, requested_by: Optional[str] = None, limit: int = 50) -> List[Dict[str, Any]]:
        with self._connect() as conn:
            sel = (
                "SELECT id, requested_by, actor_role, partner_scope_json, dataset, export_format, "
                "status, row_count, content_sha256, mime_type, expires_at, error_message, metadata_json, "
                "(content_bytes IS NULL) AS bytes_purged, created_at, updated_at FROM admin_export_jobs "
            )
            if requested_by:
                rows = conn.execute(
                    sel + "WHERE requested_by = ? ORDER BY created_at DESC LIMIT ?",
                    (requested_by, limit),
                ).fetchall()
            else:
                rows = conn.execute(
                    sel + "ORDER BY created_at DESC LIMIT ?",
                    (limit,),
                ).fetchall()
        return [self._sanitize_job_meta(r) for r in rows]

    async def get_export_job(
        self,
        export_id: str,
        *,
        include_bytes: bool = False,
        include_auth_manifest: bool = False,
    ) -> Optional[Dict[str, Any]]:
        with self._connect() as conn:
            r = conn.execute("SELECT * FROM admin_export_jobs WHERE id = ?", (export_id,)).fetchone()
        if r is None:
            return None
        meta = self._sanitize_job_meta(r, include_auth_manifest=include_auth_manifest)
        if include_bytes:
            meta["content_bytes"] = r["content_bytes"]
        return meta

    async def update_export_status(self, export_id: str, *, status: str, audit_entry: Any) -> Dict[str, Any]:
        now = _now_iso()
        purge_bytes = status in {"CANCELLED", "EXPIRED", "FAILED"}
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            if purge_bytes:
                cur = conn.execute(
                    "UPDATE admin_export_jobs SET status = ?, content_bytes = NULL, updated_at = ? WHERE id = ?",
                    (status, now, export_id),
                )
            else:
                cur = conn.execute(
                    "UPDATE admin_export_jobs SET status = ?, updated_at = ? WHERE id = ?",
                    (status, now, export_id),
                )
            if cur.rowcount != 1:
                conn.rollback()
                raise EntityNotFoundError("Export job not found")
            self._insert_audit(conn, audit_entry)
            r = conn.execute("SELECT * FROM admin_export_jobs WHERE id = ?", (export_id,)).fetchone()
            conn.commit()
            return self._sanitize_job_meta(r)
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._core._close_if_needed(conn)

    async def purge_expired_exports(
        self,
        *,
        now_str: str,
        build_expired_audit: Any,
    ) -> int:
        """Transition expired READY/PROCESSING export jobs to EXPIRED and scrub stored bytes."""
        conn = self._connect()
        purged = 0
        try:
            conn.execute("BEGIN IMMEDIATE")
            expired_rows = conn.execute(
                "SELECT id, requested_by, actor_role, dataset FROM admin_export_jobs WHERE status IN ('READY', 'PROCESSING') AND expires_at < ?",
                (now_str,),
            ).fetchall()
            for er in expired_rows:
                conn.execute(
                    "UPDATE admin_export_jobs SET status = 'EXPIRED', content_bytes = NULL, updated_at = ? WHERE id = ?",
                    (now_str, er["id"]),
                )
                self._insert_audit(conn, build_expired_audit(er["id"], er["dataset"]))
                purged += 1
            conn.commit()
        except Exception:
            if conn.in_transaction:
                conn.rollback()
            raise
        finally:
            self._core._close_if_needed(conn)
        return purged

    async def revalidate_export_download_access(
        self,
        *,
        dataset: str,
        partner_scope_ids: Optional[Sequence[str]],
        allow_sensitive_audit: bool,
        exported_ticket_ids: Sequence[str],
        exported_case_ids: Sequence[str],
        exported_message_ids: Sequence[str] = (),
        exported_attachment_ids: Sequence[str] = (),
    ) -> bool:
        """Verify live partner status, record-level ownership, and message/attachment visibility across ALL exported records."""
        allowed = set(partner_scope_ids) if partner_scope_ids is not None else None
        if allowed is not None and not allowed:
            return False

        with self._connect() as conn:
            allowed_pc_ids: Set[str] = set()
            if allowed is not None:
                if _table_exists(conn, "partner_profiles"):
                    ph = _in_placeholders(list(allowed))
                    prows = conn.execute(
                        f"SELECT partner_id, active FROM partner_profiles WHERE partner_id IN ({ph})",
                        list(allowed),
                    ).fetchall()
                    found_active = {str(pr["partner_id"]): bool(pr["active"]) for pr in prows}
                    for pid in allowed:
                        if pid in found_active and not found_active[pid]:
                            return False
                if exported_case_ids:
                    if not _table_exists(conn, "partner_cases"):
                        return False
                    crows = _fetch_chunked_by_ticket_ids(
                        conn,
                        "SELECT id, partner_id FROM partner_cases WHERE id IN ({IN_CLAUSE})",
                        list(exported_case_ids),
                    )
                    found_cases = {r["id"]: r["partner_id"] for r in crows}
                    for cid in exported_case_ids:
                        if cid not in found_cases or found_cases[cid] not in allowed:
                            return False
                        allowed_pc_ids.add(cid)
                if exported_ticket_ids:
                    t_ok: Set[str] = set()
                    lrows = _fetch_chunked_by_ticket_ids(
                        conn,
                        "SELECT ticket_id, partner_id FROM ticket_entity_links WHERE ticket_id IN ({IN_CLAUSE})",
                        list(exported_ticket_ids),
                    )
                    for lr in lrows:
                        if lr["partner_id"] in allowed:
                            t_ok.add(lr["ticket_id"])
                    if _table_exists(conn, "partner_cases"):
                        pcrows = _fetch_chunked_by_ticket_ids(
                            conn,
                            "SELECT id, ticket_id, partner_id FROM partner_cases WHERE ticket_id IN ({IN_CLAUSE})",
                            list(exported_ticket_ids),
                        )
                        for pr in pcrows:
                            if pr["partner_id"] in allowed:
                                t_ok.add(pr["ticket_id"])
                                allowed_pc_ids.add(pr["id"])
                    if not set(exported_ticket_ids).issubset(t_ok):
                        return False

            if dataset == "CONVERSATIONS" and exported_message_ids:
                mrows = _fetch_chunked_by_ticket_ids(
                    conn,
                    "SELECT id, ticket_id, partner_case_id, visibility FROM ticket_messages WHERE id IN ({IN_CLAUSE})",
                    list(exported_message_ids),
                )
                if len(mrows) != len(set(exported_message_ids)):
                    return False
                for mr in mrows:
                    vis = str(mr["visibility"])
                    if vis == "CLINICAL_RESTRICTED" and not allow_sensitive_audit:
                        return False
                    if allowed is not None:
                        if vis in {"INTERNAL_ONLY", "CLINICAL_RESTRICTED"}:
                            return False
                        pc_id = mr["partner_case_id"]
                        if pc_id and pc_id not in allowed_pc_ids:
                            return False

            if dataset == "EVIDENCE_METADATA" and exported_attachment_ids:
                if not _table_exists(conn, "ticket_attachments"):
                    return False
                arows = _fetch_chunked_by_ticket_ids(
                    conn,
                    "SELECT id, partner_id, partner_case_id, visibility, scan_status FROM ticket_attachments WHERE id IN ({IN_CLAUSE})",
                    list(exported_attachment_ids),
                )
                if len(arows) != len(set(exported_attachment_ids)):
                    return False
                for ar in arows:
                    vis = str(ar["visibility"])
                    if vis == "CLINICAL_RESTRICTED" and not allow_sensitive_audit:
                        return False
                    if str(ar["scan_status"]) == "INFECTED":
                        return False
                    if allowed is not None:
                        if vis == "INTERNAL_ONLY":
                            return False
                        if ar["partner_id"] and ar["partner_id"] not in allowed:
                            return False
                        if ar["partner_case_id"] and ar["partner_case_id"] not in allowed_pc_ids:
                            return False
        return True

    async def extract_export_dataset(
        self,
        *,
        dataset: str,
        filters: Dict[str, Any],
        selected_ids: Sequence[str],
        partner_scope_ids: Optional[Sequence[str]],
        allow_sensitive_audit: bool,
        max_rows: int = 5000,
    ) -> Tuple[List[str], List[Dict[str, Any]], Dict[str, Any]]:
        """Bounded streaming extraction with complete auth manifest and zero pre-filter LIMIT 500 or `if not tids` bypass."""
        selected_set = {s for s in selected_ids if s}
        now_dt = datetime.now(timezone.utc)
        allowed_partners = set(partner_scope_ids) if partner_scope_ids is not None else None
        has_filters = _has_filter_keys(filters, _ALL_TICKET_FILTER_KEYS)
        has_ticket_only = _has_filter_keys(filters, _TICKET_ONLY_FILTER_KEYS)
        is_unfiltered_platform_request = (
            allowed_partners is None and not has_filters and not selected_set
        )

        rows: List[Dict[str, Any]] = []
        manifest_ticket_ids: Set[str] = set()
        manifest_case_ids: Set[str] = set()
        manifest_message_ids: Set[str] = set()
        manifest_attachment_ids: Set[str] = set()

        def _record_and_append(
            row: Dict[str, Any],
            *,
            ticket_id: Optional[str] = None,
            case_id: Optional[str] = None,
            message_id: Optional[str] = None,
            attachment_id: Optional[str] = None,
        ) -> None:
            if len(rows) >= max_rows:
                raise ExportBoundExceededError(len(rows) + 1)
            rows.append(row)
            if ticket_id:
                manifest_ticket_ids.add(ticket_id)
            if case_id:
                manifest_case_ids.add(case_id)
            if message_id:
                manifest_message_ids.add(message_id)
            if attachment_id:
                manifest_attachment_ids.add(attachment_id)

        def _build_meta(matched_tickets_count: int) -> Dict[str, Any]:
            return {
                "source_truncated": False,
                "completeness": "COMPLETE",
                "filters_applied": has_filters,
                "selected_count": len(selected_set),
                "matched_ticket_count": matched_tickets_count,
                "_auth_manifest": {
                    "schema_version": 1,
                    "dataset": dataset,
                    "row_count": len(rows),
                    "ticket_ids": sorted(manifest_ticket_ids),
                    "case_ids": sorted(manifest_case_ids),
                    "message_ids": sorted(manifest_message_ids),
                    "attachment_ids": sorted(manifest_attachment_ids),
                },
            }

        with self._connect() as conn:
            if dataset == "KNOWLEDGE_BASE":
                cols = ["id", "slug", "title", "version", "state", "audience", "domain_category", "updated_at"]
                if not _table_exists(conn, "knowledge_articles"):
                    return cols, [], _build_meta(0)
                offset = 0
                while True:
                    kb_batch = conn.execute(
                        "SELECT id, slug, title, version, state, audience, domain_category, created_at, updated_at FROM knowledge_articles ORDER BY updated_at DESC, rowid DESC LIMIT 250 OFFSET ?",
                        (offset,),
                    ).fetchall()
                    if not kb_batch:
                        break
                    for r in kb_batch:
                        if allowed_partners is not None:
                            if r["state"] != "APPROVED" or r["audience"] not in {"ALL", "PARTNER"}:
                                continue
                        if filters.get("domains") and r["domain_category"] not in set(filters["domains"]):
                            continue
                        if filters.get("created_from") and r["updated_at"] < str(filters["created_from"]):
                            continue
                        if filters.get("created_to") and r["updated_at"] > str(filters["created_to"]):
                            continue
                        q = (filters.get("q") or "").strip().lower()
                        if q and q not in f"{r['slug']} {r['title']} {r['domain_category']}".lower():
                            continue
                        if selected_set and r["id"] not in selected_set:
                            continue
                        _record_and_append({c: r[c] for c in cols})
                    if len(kb_batch) < 250:
                        break
                    offset += 250
                return cols, rows, _build_meta(0)

            if dataset == "CALLBACKS":
                cols = [
                    "record_type",
                    "id",
                    "callback_id",
                    "callback_number",
                    "ticket_id",
                    "contact_masked",
                    "status",
                    "domain_category",
                    "priority",
                    "is_safety_urgent",
                    "customer_timezone",
                    "preferred_window_start",
                    "preferred_window_end",
                    "attempt_number",
                    "attempt_outcome",
                    "attempt_count",
                    "assigned_queue_id",
                    "assigned_agent_id",
                    "notes_sanitized",
                    "occurred_at",
                    "created_at",
                ]
                if allowed_partners is not None or not _table_exists(conn, "callback_requests"):
                    return cols, [], _build_meta(0)

                filtered_tids: Set[str] = set()
                if has_filters:
                    for t_batch in self._iter_enriched_ticket_batches(conn, partner_scope_ids=None, batch_size=250):
                        for t in t_batch:
                            if self._matches_filters(t, filters, now_dt=now_dt) and (not selected_set or t["id"] in selected_set):
                                filtered_tids.add(t["id"])

                def _cb_matches(r: sqlite3.Row) -> bool:
                    tid = r["ticket_id"]
                    if has_ticket_only:
                        if not tid or tid not in filtered_tids:
                            return False
                    elif has_filters and tid:
                        if tid not in filtered_tids:
                            return False
                    if filters.get("domains") and r["domain_category"] not in set(filters["domains"]):
                        return False
                    if filters.get("priorities") and r["priority"] not in set(filters["priorities"]):
                        return False
                    if filters.get("callback_states") and r["status"] not in set(filters["callback_states"]):
                        return False
                    if filters.get("queue_ids") and (r["assigned_queue_id"] or "") not in set(filters["queue_ids"]):
                        return False
                    if filters.get("agent_ids") and (r["assigned_agent_id"] or "") not in set(filters["agent_ids"]):
                        return False
                    if filters.get("created_from") and r["created_at"] < str(filters["created_from"]):
                        return False
                    if filters.get("created_to") and r["created_at"] > str(filters["created_to"]):
                        return False
                    if filters.get("ageing_buckets"):
                        age_s = _age_seconds(r["created_at"], now_dt)
                        if age_s is None:
                            return False
                        bk = "LT_24H" if age_s < 86400 else ("D1_TO_3D" if age_s <= 3 * 86400 else "GT_3D")
                        if bk not in set(filters["ageing_buckets"]):
                            return False
                    q = (filters.get("q") or "").strip().lower()
                    if q:
                        hay = " ".join(
                            [
                                str(r["callback_number"] or ""),
                                str(r["ticket_id"] or ""),
                                str(r["domain_category"] or ""),
                                str(r["issue_summary"] or ""),
                            ]
                        ).lower()
                        if q not in hay:
                            return False
                    if selected_set:
                        if r["id"] not in selected_set and (not tid or tid not in selected_set):
                            return False
                    return True

                has_cb_events = _table_exists(conn, "callback_events")
                offset = 0
                while True:
                    cb_batch = conn.execute(
                        "SELECT * FROM callback_requests ORDER BY created_at DESC, rowid DESC LIMIT 250 OFFSET ?",
                        (offset,),
                    ).fetchall()
                    if not cb_batch:
                        break
                    matched_cbs = [r for r in cb_batch if _cb_matches(r)]
                    if matched_cbs:
                        cb_map = {r["id"]: r for r in matched_cbs}
                        for r in matched_cbs:
                            _record_and_append(
                                {
                                    "record_type": "CALLBACK_REQUEST",
                                    "id": r["id"],
                                    "callback_id": r["id"],
                                    "callback_number": r["callback_number"],
                                    "ticket_id": r["ticket_id"] or "",
                                    "contact_masked": r["contact_masked"],
                                    "status": r["status"],
                                    "domain_category": r["domain_category"],
                                    "priority": r["priority"],
                                    "is_safety_urgent": bool(r["is_safety_urgent"]),
                                    "customer_timezone": r["customer_timezone"],
                                    "preferred_window_start": r["preferred_window_start"] or "",
                                    "preferred_window_end": r["preferred_window_end"] or "",
                                    "attempt_number": "",
                                    "attempt_outcome": r["last_attempt_outcome"] or "",
                                    "attempt_count": r["attempt_count"],
                                    "assigned_queue_id": r["assigned_queue_id"] or "",
                                    "assigned_agent_id": r["assigned_agent_id"] or "",
                                    "notes_sanitized": "",
                                    "occurred_at": r["updated_at"],
                                    "created_at": r["created_at"],
                                },
                                ticket_id=r["ticket_id"] or None,
                            )
                        if has_cb_events:
                            ev_rows = _fetch_chunked_by_ticket_ids(
                                conn,
                                "SELECT * FROM callback_events WHERE callback_id IN ({IN_CLAUSE}) ORDER BY occurred_at DESC, rowid DESC",
                                list(cb_map.keys()),
                            )
                            for ev in ev_rows:
                                parent = cb_map[ev["callback_id"]]
                                _record_and_append(
                                    {
                                        "record_type": "ATTEMPT_HISTORY",
                                        "id": ev["id"],
                                        "callback_id": ev["callback_id"],
                                        "callback_number": parent["callback_number"],
                                        "ticket_id": parent["ticket_id"] or "",
                                        "contact_masked": parent["contact_masked"],
                                        "status": ev["to_status"],
                                        "domain_category": parent["domain_category"],
                                        "priority": parent["priority"],
                                        "is_safety_urgent": bool(parent["is_safety_urgent"]),
                                        "customer_timezone": parent["customer_timezone"],
                                        "preferred_window_start": ev["preferred_window_start"] or "",
                                        "preferred_window_end": ev["preferred_window_end"] or "",
                                        "attempt_number": ev["attempt_number"] if ev["attempt_number"] is not None else "",
                                        "attempt_outcome": ev["attempt_outcome"] or ev["event_type"],
                                        "attempt_count": parent["attempt_count"],
                                        "assigned_queue_id": parent["assigned_queue_id"] or "",
                                        "assigned_agent_id": parent["assigned_agent_id"] or "",
                                        "notes_sanitized": ev["notes_sanitized"] or "",
                                        "occurred_at": ev["occurred_at"],
                                        "created_at": ev["occurred_at"],
                                    },
                                    ticket_id=parent["ticket_id"] or None,
                                )
                    if len(cb_batch) < 250:
                        break
                    offset += 250
                return cols, rows, _build_meta(len(filtered_tids))

            # Unfiltered platform global queries for AUTOMATION_NOTIFICATIONS / AUDIT_HISTORY stream directly in bounded 250-row pages
            if dataset == "AUTOMATION_NOTIFICATIONS" and is_unfiltered_platform_request:
                cols = [
                    "record_type",
                    "id",
                    "ticket_id",
                    "partner_case_id",
                    "channel",
                    "state",
                    "attempts",
                    "provider_ack_status",
                    "delivery_confirmation_status",
                    "rule_or_template_id",
                    "occurred_at",
                ]
                if _table_exists(conn, "notification_deliveries"):
                    offset = 0
                    while True:
                        nd_b = conn.execute(
                            "SELECT id, ticket_id, partner_case_id, template_id, channel, state, attempts, provider_ack_status, delivery_confirmation_status, created_at FROM notification_deliveries ORDER BY created_at DESC, rowid DESC LIMIT 250 OFFSET ?",
                            (offset,),
                        ).fetchall()
                        if not nd_b:
                            break
                        for r in nd_b:
                            _record_and_append(
                                {
                                    "record_type": "NOTIFICATION_DELIVERY",
                                    "id": r["id"],
                                    "ticket_id": r["ticket_id"] or "",
                                    "partner_case_id": r["partner_case_id"] or "",
                                    "channel": r["channel"],
                                    "state": r["state"],
                                    "attempts": r["attempts"],
                                    "provider_ack_status": r["provider_ack_status"] or "",
                                    "delivery_confirmation_status": r["delivery_confirmation_status"] or "",
                                    "rule_or_template_id": r["template_id"] or "",
                                    "occurred_at": r["created_at"],
                                },
                                ticket_id=r["ticket_id"] or None,
                                case_id=r["partner_case_id"] or None,
                            )
                        if len(nd_b) < 250:
                            break
                        offset += 250
                if _table_exists(conn, "automation_runs"):
                    offset = 0
                    while True:
                        ar_b = conn.execute(
                            "SELECT id, rule_id, ticket_id, state, executed_at FROM automation_runs ORDER BY executed_at DESC, rowid DESC LIMIT 250 OFFSET ?",
                            (offset,),
                        ).fetchall()
                        if not ar_b:
                            break
                        for r in ar_b:
                            _record_and_append(
                                {
                                    "record_type": "AUTOMATION_RUN",
                                    "id": r["id"],
                                    "ticket_id": r["ticket_id"] or "",
                                    "partner_case_id": "",
                                    "channel": "AUTOMATION",
                                    "state": r["state"],
                                    "attempts": 1,
                                    "provider_ack_status": "",
                                    "delivery_confirmation_status": "",
                                    "rule_or_template_id": r["rule_id"],
                                    "occurred_at": r["executed_at"],
                                },
                                ticket_id=r["ticket_id"] or None,
                            )
                        if len(ar_b) < 250:
                            break
                        offset += 250
                rows.sort(key=lambda x: str(x["occurred_at"]), reverse=True)
                return cols, rows, _build_meta(len(manifest_ticket_ids))

            if dataset == "AUDIT_HISTORY" and is_unfiltered_platform_request:
                cols = [
                    "record_type",
                    "id",
                    "ticket_id",
                    "action",
                    "from_status",
                    "to_status",
                    "actor_role",
                    "entity_type",
                    "entity_id",
                    "partner_id",
                    "correlation_id",
                    "occurred_at",
                ]
                offset = 0
                while True:
                    au_b = conn.execute(
                        "SELECT id, ticket_id, partner_id, action, actor_role, entity_type, entity_id, correlation_id, occurred_at FROM audit_log ORDER BY occurred_at DESC, rowid DESC LIMIT 250 OFFSET ?",
                        (offset,),
                    ).fetchall()
                    if not au_b:
                        break
                    for r in au_b:
                        if not allow_sensitive_audit and "CLINICAL" in str(r["action"] or "").upper():
                            continue
                        _record_and_append(
                            {
                                "record_type": "AUDIT_LOG",
                                "id": r["id"],
                                "ticket_id": r["ticket_id"] or "",
                                "action": r["action"],
                                "from_status": "",
                                "to_status": "",
                                "actor_role": r["actor_role"],
                                "entity_type": r["entity_type"],
                                "entity_id": r["entity_id"],
                                "partner_id": r["partner_id"] or "",
                                "correlation_id": r["correlation_id"],
                                "occurred_at": r["occurred_at"],
                            },
                            ticket_id=r["ticket_id"] or None,
                        )
                    if len(au_b) < 250:
                        break
                    offset += 250
                offset = 0
                while True:
                    sh_b = conn.execute(
                        "SELECT id, ticket_id, from_status, to_status, actor_role, reason, correlation_id, occurred_at FROM ticket_status_history ORDER BY occurred_at DESC, rowid DESC LIMIT 250 OFFSET ?",
                        (offset,),
                    ).fetchall()
                    if not sh_b:
                        break
                    for r in sh_b:
                        _record_and_append(
                            {
                                "record_type": "STATUS_HISTORY",
                                "id": r["id"],
                                "ticket_id": r["ticket_id"],
                                "action": "STATUS_TRANSITION",
                                "from_status": r["from_status"] or "",
                                "to_status": r["to_status"],
                                "actor_role": r["actor_role"],
                                "entity_type": "TICKET",
                                "entity_id": r["ticket_id"],
                                "partner_id": "",
                                "correlation_id": r["correlation_id"],
                                "occurred_at": r["occurred_at"],
                            },
                            ticket_id=r["ticket_id"],
                        )
                    if len(sh_b) < 250:
                        break
                    offset += 250
                rows.sort(key=lambda x: str(x["occurred_at"]), reverse=True)
                return cols, rows, _build_meta(len(manifest_ticket_ids))

            # Bounded streaming ticket-scoped processing (<= 250 enriched tickets loaded at any time)
            matched_ticket_total = 0
            cols_map: Dict[str, List[str]] = {
                "TICKETS": ["ticket_id", "ticket_number", "domain", "category_id", "status", "priority", "severity", "assigned_queue_id", "assigned_agent_id", "brand_status", "partners", "escalation_level", "resolution_code", "created_at", "updated_at", "resolved_at"],
                "QUEUE_ASSIGNMENTS": ["id", "ticket_id", "queue_id", "agent_id", "assignment_type", "active", "assigned_at", "ended_at"],
                "SLA_CLOCKS": ["id", "ticket_id", "partner_id", "timer_type", "state", "generation", "due_at", "breached_at"],
                "BRAND_PRODUCT_SKU": ["ticket_id", "ticket_number", "entity_type", "entity_id", "brand_id", "brand_name", "product_id", "sku_id", "batch_number", "partner_id"],
                "PARTNER_CASES": ["record_type", "case_id", "ticket_id", "partner_id", "scope_key", "status", "order_id", "fulfilment_unit_id", "provider", "is_blocking", "proposed_action", "linked_recovery_state", "acknowledged_at", "responded_at", "resolved_at", "row_version", "updated_at"],
                "FINANCIAL_RESOLUTIONS": ["record_type", "action_id", "ticket_id", "partner_case_id", "partner_id", "order_id", "action_type", "amount", "currency", "financial_authority", "approval_state", "execution_state", "financial_state", "partner_recovery_state", "canonical_action_id", "operation_id", "created_at"],
                "CONVERSATIONS": ["record_type", "message_id", "ticket_id", "partner_case_id", "sender_type", "visibility", "channel", "content_included", "authorized_content", "created_at"],
                "EVIDENCE_METADATA": ["attachment_id", "ticket_id", "partner_id", "partner_case_id", "filename", "mime_type", "size_bytes", "scan_status", "visibility", "legal_hold", "created_at"],
                "SAFETY_INCIDENTS": ["ticket_id", "ticket_number", "priority", "status", "created_at", "resolved_at"],
                "CSAT": ["id", "ticket_id", "score", "feedback_category", "resolved_confirmed", "created_at"],
                "AUTOMATION_NOTIFICATIONS": ["record_type", "id", "ticket_id", "partner_case_id", "channel", "state", "attempts", "provider_ack_status", "delivery_confirmation_status", "rule_or_template_id", "occurred_at"],
                "AUDIT_HISTORY": ["record_type", "id", "ticket_id", "action", "from_status", "to_status", "actor_role", "entity_type", "entity_id", "partner_id", "correlation_id", "occurred_at"],
            }
            if dataset not in cols_map:
                raise EntityNotFoundError(f"Unsupported export dataset: {dataset}")
            cols = cols_map[dataset]

            for batch in self._iter_enriched_ticket_batches(conn, partner_scope_ids=partner_scope_ids, batch_size=250):
                batch_filtered = [
                    t
                    for t in batch
                    if self._matches_filters(t, filters, now_dt=now_dt)
                    and (not selected_set or t["id"] in selected_set)
                ]
                if not batch_filtered:
                    continue
                matched_ticket_total += len(batch_filtered)
                b_tids = [t["id"] for t in batch_filtered]
                b_tids_set = set(b_tids)
                b_pc_ids = {pc["id"] for t in batch_filtered for pc in t["partner_cases"]}

                if dataset == "TICKETS":
                    for t in batch_filtered:
                        _record_and_append(
                            {
                                "ticket_id": t["id"],
                                "ticket_number": t["ticket_number"],
                                "domain": t["domain_category"],
                                "category_id": t["category_id"],
                                "status": t["status"],
                                "priority": t["priority"],
                                "severity": t["severity"],
                                "assigned_queue_id": t["assigned_queue_id"] or "",
                                "assigned_agent_id": t["assigned_agent_id"] or "",
                                "brand_status": t["brand_status"],
                                "partners": ",".join(t["partner_ids"]),
                                "escalation_level": t["escalation_level"],
                                "resolution_code": t.get("resolution_code") or "",
                                "created_at": t["created_at"],
                                "updated_at": t["updated_at"],
                                "resolved_at": t.get("resolved_at") or "",
                            },
                            ticket_id=t["id"],
                        )
                elif dataset == "QUEUE_ASSIGNMENTS" and _table_exists(conn, "ticket_assignments"):
                    raw = _fetch_chunked_by_ticket_ids(
                        conn,
                        "SELECT id, ticket_id, queue_id, agent_id, assignment_type, assigned_at, ended_at FROM ticket_assignments WHERE ticket_id IN ({IN_CLAUSE}) ORDER BY assigned_at DESC, rowid DESC",
                        b_tids,
                    )
                    for r in raw:
                        if r["ticket_id"] in b_tids_set:
                            _record_and_append(
                                {
                                    "id": r["id"],
                                    "ticket_id": r["ticket_id"],
                                    "queue_id": r["queue_id"] or "",
                                    "agent_id": r["agent_id"] or "",
                                    "assignment_type": r["assignment_type"],
                                    "active": r["ended_at"] is None,
                                    "assigned_at": r["assigned_at"],
                                    "ended_at": r["ended_at"] or "",
                                },
                                ticket_id=r["ticket_id"],
                            )
                elif dataset == "SLA_CLOCKS":
                    for t in batch_filtered:
                        for s in t["slas"]:
                            _record_and_append(
                                {
                                    "id": s["id"],
                                    "ticket_id": t["id"],
                                    "partner_id": s.get("partner_id") or "",
                                    "timer_type": s["timer_type"],
                                    "state": s["state"],
                                    "generation": s["generation"],
                                    "due_at": s.get("deadline_at") or s.get("due_at") or "",
                                    "breached_at": s.get("breached_at") or "",
                                },
                                ticket_id=t["id"],
                                case_id=s.get("partner_case_id") or None,
                            )
                elif dataset == "BRAND_PRODUCT_SKU":
                    for t in batch_filtered:
                        for lnk in (t["entity_links"] or [{"entity_type": "GENERAL", "entity_id": ""}]):
                            _record_and_append(
                                {
                                    "ticket_id": t["id"],
                                    "ticket_number": t["ticket_number"],
                                    "entity_type": lnk["entity_type"],
                                    "entity_id": lnk["entity_id"],
                                    "brand_id": lnk.get("brand_id") or t["brand_status"],
                                    "brand_name": lnk.get("brand_name") or "",
                                    "product_id": lnk.get("product_id") or "",
                                    "sku_id": lnk.get("sku_id") or "",
                                    "batch_number": lnk.get("batch_number") or "",
                                    "partner_id": lnk.get("partner_id") or "",
                                },
                                ticket_id=t["id"],
                            )
                elif dataset == "PARTNER_CASES":
                    for t in batch_filtered:
                        rec_by_pc = {
                            fa.get("partner_case_id"): fa.get("partner_recovery_state")
                            for fa in t["financial_actions"]
                            if fa.get("partner_case_id")
                        }
                        for pc in t["partner_cases"]:
                            _record_and_append(
                                {
                                    "record_type": "PARTNER_CASE",
                                    "case_id": pc["id"],
                                    "ticket_id": pc["ticket_id"],
                                    "partner_id": pc["partner_id"],
                                    "scope_key": pc.get("scope_key") or "",
                                    "status": pc["status"],
                                    "order_id": pc.get("order_id") or "",
                                    "fulfilment_unit_id": pc.get("fulfilment_unit_id") or "",
                                    "provider": pc.get("provider") or "",
                                    "is_blocking": bool(pc.get("is_blocking")),
                                    "proposed_action": pc.get("proposed_action") or "",
                                    "linked_recovery_state": rec_by_pc.get(pc["id"]) or "NONE",
                                    "acknowledged_at": pc.get("acknowledged_at") or "",
                                    "responded_at": pc.get("responded_at") or "",
                                    "resolved_at": pc.get("resolved_at") or "",
                                    "row_version": pc["row_version"],
                                    "updated_at": pc["updated_at"],
                                },
                                ticket_id=pc["ticket_id"],
                                case_id=pc["id"],
                            )
                elif dataset == "FINANCIAL_RESOLUTIONS":
                    for t in batch_filtered:
                        for fa in t["financial_actions"]:
                            _record_and_append(
                                {
                                    "record_type": "RESOLUTION_AND_RECOVERY",
                                    "action_id": fa["id"],
                                    "ticket_id": fa["ticket_id"],
                                    "partner_case_id": fa.get("partner_case_id") or "",
                                    "partner_id": fa.get("partner_id") or "",
                                    "order_id": fa.get("order_id") or "",
                                    "action_type": fa["action_type"],
                                    "amount": fa.get("amount") or "",
                                    "currency": fa.get("currency") or "",
                                    "financial_authority": fa.get("financial_authority") or "",
                                    "approval_state": fa["approval_state"],
                                    "execution_state": fa["execution_state"],
                                    "financial_state": fa["financial_state"],
                                    "partner_recovery_state": fa["partner_recovery_state"],
                                    "canonical_action_id": fa.get("canonical_action_id") or "",
                                    "operation_id": fa.get("operation_id") or "",
                                    "created_at": fa["created_at"],
                                },
                                ticket_id=fa["ticket_id"],
                                case_id=fa.get("partner_case_id") or None,
                            )
                elif dataset == "CONVERSATIONS":
                    raw = _fetch_chunked_by_ticket_ids(
                        conn,
                        "SELECT id AS message_id, ticket_id, partner_case_id, sender_type, visibility, channel, body, created_at FROM ticket_messages WHERE ticket_id IN ({IN_CLAUSE}) ORDER BY created_at DESC, rowid DESC",
                        b_tids,
                    )
                    for r in raw:
                        if r["ticket_id"] not in b_tids_set:
                            continue
                        vis = str(r["visibility"])
                        pc_id = r["partner_case_id"]
                        if allowed_partners is not None:
                            if vis in {"INTERNAL_ONLY", "CLINICAL_RESTRICTED"}:
                                continue
                            if pc_id and pc_id not in b_pc_ids:
                                continue
                        if vis == "CLINICAL_RESTRICTED" and not allow_sensitive_audit:
                            continue
                        include_body = vis != "CLINICAL_RESTRICTED" or allow_sensitive_audit
                        _record_and_append(
                            {
                                "record_type": "AUTHORIZED_CONTENT" if include_body else "CONVERSATION_METADATA",
                                "message_id": r["message_id"],
                                "ticket_id": r["ticket_id"],
                                "partner_case_id": pc_id or "",
                                "sender_type": r["sender_type"],
                                "visibility": vis,
                                "channel": r["channel"],
                                "content_included": include_body,
                                "authorized_content": (r["body"] or "") if include_body else "",
                                "created_at": r["created_at"],
                            },
                            ticket_id=r["ticket_id"],
                            case_id=pc_id or None,
                            message_id=r["message_id"],
                        )
                elif dataset == "EVIDENCE_METADATA" and _table_exists(conn, "ticket_attachments"):
                    raw = _fetch_chunked_by_ticket_ids(
                        conn,
                        "SELECT id AS attachment_id, ticket_id, partner_id, partner_case_id, filename, mime_type, size_bytes, scan_status, visibility, legal_hold, created_at FROM ticket_attachments WHERE ticket_id IN ({IN_CLAUSE}) ORDER BY created_at DESC, rowid DESC",
                        b_tids,
                    )
                    for r in raw:
                        if r["ticket_id"] not in b_tids_set:
                            continue
                        if r["visibility"] == "CLINICAL_RESTRICTED" and not allow_sensitive_audit:
                            continue
                        if allowed_partners is not None:
                            if r["partner_id"] and r["partner_id"] not in allowed_partners:
                                continue
                            if r["partner_case_id"] and r["partner_case_id"] not in b_pc_ids:
                                continue
                            if r["visibility"] == "INTERNAL_ONLY":
                                continue
                        _record_and_append(
                            {c: (r[c] if r[c] is not None else "") for c in cols},
                            ticket_id=r["ticket_id"],
                            case_id=r["partner_case_id"] or None,
                            attachment_id=r["attachment_id"],
                        )
                elif dataset == "SAFETY_INCIDENTS":
                    for t in batch_filtered:
                        if t["priority"] == "P0" or t["domain_category"] == "FOOD_SAFETY":
                            _record_and_append(
                                {
                                    "ticket_id": t["id"],
                                    "ticket_number": t["ticket_number"],
                                    "priority": t["priority"],
                                    "status": t["status"],
                                    "created_at": t["created_at"],
                                    "resolved_at": t.get("resolved_at") or "",
                                },
                                ticket_id=t["id"],
                            )
                elif dataset == "CSAT" and _table_exists(conn, "customer_feedback"):
                    raw = _fetch_chunked_by_ticket_ids(
                        conn,
                        "SELECT id, ticket_id, score, feedback_category, resolved_confirmed, created_at FROM customer_feedback WHERE ticket_id IN ({IN_CLAUSE}) ORDER BY created_at DESC, rowid DESC",
                        b_tids,
                    )
                    for r in raw:
                        if r["ticket_id"] in b_tids_set:
                            _record_and_append({c: r[c] for c in cols}, ticket_id=r["ticket_id"])
                elif dataset == "AUTOMATION_NOTIFICATIONS":
                    if _table_exists(conn, "notification_deliveries"):
                        nd_raw = _fetch_chunked_by_ticket_ids(
                            conn,
                            "SELECT id, ticket_id, partner_case_id, partner_id, template_id, channel, state, attempts, provider_ack_status, delivery_confirmation_status, created_at FROM notification_deliveries WHERE ticket_id IN ({IN_CLAUSE}) ORDER BY created_at DESC, rowid DESC",
                            b_tids,
                        )
                        for r in nd_raw:
                            if not r["ticket_id"] or r["ticket_id"] not in b_tids_set:
                                continue
                            if allowed_partners is not None:
                                if r["partner_id"] and r["partner_id"] not in allowed_partners:
                                    continue
                                if r["partner_case_id"] and r["partner_case_id"] not in b_pc_ids:
                                    continue
                            _record_and_append(
                                {
                                    "record_type": "NOTIFICATION_DELIVERY",
                                    "id": r["id"],
                                    "ticket_id": r["ticket_id"] or "",
                                    "partner_case_id": r["partner_case_id"] or "",
                                    "channel": r["channel"],
                                    "state": r["state"],
                                    "attempts": r["attempts"],
                                    "provider_ack_status": r["provider_ack_status"] or "",
                                    "delivery_confirmation_status": r["delivery_confirmation_status"] or "",
                                    "rule_or_template_id": r["template_id"] or "",
                                    "occurred_at": r["created_at"],
                                },
                                ticket_id=r["ticket_id"],
                                case_id=r["partner_case_id"] or None,
                            )
                    if _table_exists(conn, "automation_runs"):
                        ar_raw = _fetch_chunked_by_ticket_ids(
                            conn,
                            "SELECT id, rule_id, ticket_id, state, executed_at FROM automation_runs WHERE ticket_id IN ({IN_CLAUSE}) ORDER BY executed_at DESC, rowid DESC",
                            b_tids,
                        )
                        for r in ar_raw:
                            if not r["ticket_id"] or r["ticket_id"] not in b_tids_set:
                                continue
                            _record_and_append(
                                {
                                    "record_type": "AUTOMATION_RUN",
                                    "id": r["id"],
                                    "ticket_id": r["ticket_id"] or "",
                                    "partner_case_id": "",
                                    "channel": "AUTOMATION",
                                    "state": r["state"],
                                    "attempts": 1,
                                    "provider_ack_status": "",
                                    "delivery_confirmation_status": "",
                                    "rule_or_template_id": r["rule_id"],
                                    "occurred_at": r["executed_at"],
                                },
                                ticket_id=r["ticket_id"],
                            )
                elif dataset == "AUDIT_HISTORY":
                    au_raw = _fetch_chunked_by_ticket_ids(
                        conn,
                        "SELECT id, ticket_id, partner_id, action, actor_role, entity_type, entity_id, correlation_id, occurred_at FROM audit_log WHERE ticket_id IN ({IN_CLAUSE}) ORDER BY occurred_at DESC, rowid DESC",
                        b_tids,
                    )
                    sh_raw = _fetch_chunked_by_ticket_ids(
                        conn,
                        "SELECT id, ticket_id, from_status, to_status, actor_role, reason, correlation_id, occurred_at FROM ticket_status_history WHERE ticket_id IN ({IN_CLAUSE}) ORDER BY occurred_at DESC, rowid DESC",
                        b_tids,
                    )
                    for r in au_raw:
                        if not r["ticket_id"] or r["ticket_id"] not in b_tids_set:
                            continue
                        if allowed_partners is not None and r["partner_id"] and r["partner_id"] not in allowed_partners:
                            continue
                        if not allow_sensitive_audit and "CLINICAL" in str(r["action"] or "").upper():
                            continue
                        _record_and_append(
                            {
                                "record_type": "AUDIT_LOG",
                                "id": r["id"],
                                "ticket_id": r["ticket_id"] or "",
                                "action": r["action"],
                                "from_status": "",
                                "to_status": "",
                                "actor_role": r["actor_role"],
                                "entity_type": r["entity_type"],
                                "entity_id": r["entity_id"],
                                "partner_id": r["partner_id"] or "",
                                "correlation_id": r["correlation_id"],
                                "occurred_at": r["occurred_at"],
                            },
                            ticket_id=r["ticket_id"],
                        )
                    for r in sh_raw:
                        if r["ticket_id"] not in b_tids_set:
                            continue
                        _record_and_append(
                            {
                                "record_type": "STATUS_HISTORY",
                                "id": r["id"],
                                "ticket_id": r["ticket_id"],
                                "action": "STATUS_TRANSITION",
                                "from_status": r["from_status"] or "",
                                "to_status": r["to_status"],
                                "actor_role": r["actor_role"],
                                "entity_type": "TICKET",
                                "entity_id": r["ticket_id"],
                                "partner_id": "",
                                "correlation_id": r["correlation_id"],
                                "occurred_at": r["occurred_at"],
                            },
                            ticket_id=r["ticket_id"],
                        )

            if dataset in {"AUTOMATION_NOTIFICATIONS", "AUDIT_HISTORY"} and rows:
                rows.sort(key=lambda x: str(x["occurred_at"]), reverse=True)
            return cols, rows, _build_meta(matched_ticket_total)
