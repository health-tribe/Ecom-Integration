"""Unified Internal Inventory Engine & SQLite reference pool store (Phase 5C / Phase 6A hardened).

Supports both Health Tribe inventory-holding and external-inventory partner pools
with single authoritative inventory source per (partner_id, facility_id, sku_id)
to prevent double-counting across Internal, Shopify, and Uniware.
"""
import os
import sqlite3
import time
import uuid
from contextlib import closing, contextmanager
from dataclasses import dataclass
from datetime import date, timedelta
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

from .provider_contracts import INVENTORY_AUTHORITIES
from .reconciliation import reconcile_inventory_observation


AUTHORITATIVE_SOURCES = INVENTORY_AUTHORITIES
MAX_RESERVATION_TTL_SECONDS = 3600


class InventoryError(ValueError):
    pass


class InsufficientStockError(InventoryError):
    pass


class AuthorityConflictError(InventoryError):
    pass


@dataclass(frozen=True)
class InventoryPoolSnapshot:
    partner_id: str
    facility_id: str
    sku_id: str
    authoritative_source: str
    on_hand_qty: int
    reserved_qty: int
    safety_stock_qty: int
    quarantined_qty: int
    suspended: bool
    available_to_promise: int
    external_observed_qty: Optional[int]
    external_observed_at: Optional[float]
    version: int
    authority_generation: int = 1
    authority_enabled: bool = True
    external_source_version: Optional[str] = None


class InternalInventoryStore:
    def __init__(self, path: Any):
        self.path = str(path)
        if self.path == ":memory:":
            raise ValueError("Use an isolated local fixture DB file")
        Path(self.path).parent.mkdir(parents=True, exist_ok=True)
        fd = os.open(self.path, os.O_CREAT | os.O_RDWR, 0o600)
        os.close(fd)
        os.chmod(self.path, 0o600)
        with self._db() as c:
            c.executescript(
                """
                CREATE TABLE IF NOT EXISTS inventory_pools (
                    partner_id TEXT NOT NULL,
                    facility_id TEXT NOT NULL,
                    sku_id TEXT NOT NULL,
                    authoritative_source TEXT NOT NULL,
                    on_hand_qty INTEGER NOT NULL DEFAULT 0,
                    reserved_qty INTEGER NOT NULL DEFAULT 0,
                    safety_stock_qty INTEGER NOT NULL DEFAULT 0,
                    quarantined_qty INTEGER NOT NULL DEFAULT 0,
                    suspended INTEGER NOT NULL DEFAULT 0,
                    suspended_reason TEXT,
                    authority_generation INTEGER NOT NULL DEFAULT 1,
                    authority_enabled INTEGER NOT NULL DEFAULT 1,
                    external_observed_qty INTEGER,
                    external_observed_at REAL,
                    external_source_version TEXT,
                    version INTEGER NOT NULL DEFAULT 1,
                    updated_at REAL NOT NULL,
                    PRIMARY KEY (partner_id, facility_id, sku_id)
                );
                CREATE TABLE IF NOT EXISTS inventory_authority_generations (
                    partner_id TEXT NOT NULL,
                    facility_id TEXT NOT NULL,
                    sku_id TEXT NOT NULL,
                    generation INTEGER NOT NULL,
                    authoritative_source TEXT NOT NULL,
                    status TEXT NOT NULL,
                    last_observed_at REAL,
                    last_source_version TEXT,
                    switched_at REAL NOT NULL,
                    actor_id TEXT NOT NULL,
                    PRIMARY KEY (partner_id, facility_id, sku_id, generation)
                );
                CREATE TABLE IF NOT EXISTS sku_shelf_life_rules (
                    partner_id TEXT NOT NULL,
                    sku_id TEXT NOT NULL,
                    min_shelf_life_days INTEGER NOT NULL DEFAULT 0,
                    updated_by TEXT NOT NULL,
                    updated_at REAL NOT NULL,
                    PRIMARY KEY (partner_id, sku_id)
                );
                CREATE TABLE IF NOT EXISTS inventory_batches (
                    partner_id TEXT NOT NULL,
                    facility_id TEXT NOT NULL,
                    sku_id TEXT NOT NULL,
                    batch_code TEXT NOT NULL,
                    expiry_date TEXT,
                    quantity INTEGER NOT NULL,
                    quarantined INTEGER NOT NULL DEFAULT 0,
                    recalled INTEGER NOT NULL DEFAULT 0,
                    quarantined_by TEXT,
                    released_by TEXT,
                    release_reason TEXT,
                    updated_at REAL NOT NULL DEFAULT 0,
                    PRIMARY KEY (partner_id, facility_id, sku_id, batch_code)
                );
                CREATE TABLE IF NOT EXISTS inventory_reservations (
                    id TEXT PRIMARY KEY,
                    partner_id TEXT NOT NULL,
                    facility_id TEXT NOT NULL,
                    sku_id TEXT NOT NULL,
                    checkout_id TEXT NOT NULL,
                    quantity INTEGER NOT NULL,
                    status TEXT NOT NULL,
                    authority_generation INTEGER NOT NULL DEFAULT 1,
                    pool_version INTEGER NOT NULL DEFAULT 1,
                    payment_ref TEXT,
                    expires_at REAL NOT NULL,
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL DEFAULT 0,
                    UNIQUE (partner_id, facility_id, sku_id, checkout_id)
                );
                CREATE TABLE IF NOT EXISTS late_payment_exceptions (
                    id TEXT PRIMARY KEY,
                    reservation_id TEXT NOT NULL UNIQUE,
                    partner_id TEXT NOT NULL,
                    facility_id TEXT NOT NULL,
                    sku_id TEXT NOT NULL,
                    checkout_id TEXT NOT NULL,
                    quantity INTEGER NOT NULL,
                    payment_ref TEXT,
                    resolution_status TEXT NOT NULL DEFAULT 'PENDING_REVIEW',
                    resolution_action TEXT,
                    resolved_by TEXT,
                    reason TEXT NOT NULL,
                    created_at REAL NOT NULL,
                    resolved_at REAL
                );
                CREATE TABLE IF NOT EXISTS batch_recall_impacts (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    partner_id TEXT NOT NULL,
                    facility_id TEXT NOT NULL,
                    sku_id TEXT NOT NULL,
                    batch_code TEXT NOT NULL,
                    impact_type TEXT NOT NULL,
                    entity_id TEXT NOT NULL,
                    quantity INTEGER NOT NULL,
                    fulfilment_blocked INTEGER NOT NULL DEFAULT 1,
                    status TEXT NOT NULL DEFAULT 'OPEN_REVIEW',
                    created_at REAL NOT NULL
                );
                CREATE TABLE IF NOT EXISTS inventory_ledger (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    partner_id TEXT NOT NULL,
                    facility_id TEXT NOT NULL,
                    sku_id TEXT NOT NULL,
                    action TEXT NOT NULL,
                    delta_on_hand INTEGER NOT NULL,
                    delta_reserved INTEGER NOT NULL,
                    actor_id TEXT NOT NULL,
                    reason TEXT NOT NULL,
                    created_at REAL NOT NULL
                );
                """
            )

    @contextmanager
    def _db(self):
        with closing(sqlite3.connect(self.path, timeout=5)) as c:
            c.row_factory = sqlite3.Row
            with c:
                yield c

    @staticmethod
    def _atp(row: sqlite3.Row, *, effective_quarantined: Optional[int] = None) -> int:
        if row["suspended"] or not row["authority_enabled"]:
            return 0
        q_qty = row["quarantined_qty"] if effective_quarantined is None else effective_quarantined
        return max(0, row["on_hand_qty"] - row["reserved_qty"] - row["safety_stock_qty"] - q_qty)

    def _compute_batch_ineligible_qty(
        self,
        c: sqlite3.Connection,
        partner_id: str,
        facility_id: str,
        sku_id: str,
        *,
        as_of_date: Optional[date] = None,
    ) -> int:
        ref_date = as_of_date or date.today()
        rule = c.execute(
            "SELECT min_shelf_life_days FROM sku_shelf_life_rules WHERE partner_id=? AND sku_id=?",
            (partner_id, sku_id),
        ).fetchone()
        min_days = rule["min_shelf_life_days"] if rule else 0
        cutoff_iso = (ref_date + timedelta(days=min_days)).isoformat()
        total = c.execute(
            """SELECT COALESCE(SUM(quantity), 0)
                 FROM inventory_batches
                WHERE partner_id=? AND facility_id=? AND sku_id=?
                  AND (quarantined=1 OR recalled=1 OR (expiry_date IS NOT NULL AND expiry_date <= ?))""",
            (partner_id, facility_id, sku_id, cutoff_iso),
        ).fetchone()[0]
        return int(total)

    def _row_to_snapshot(
        self,
        row: sqlite3.Row,
        *,
        effective_quarantined: Optional[int] = None,
    ) -> InventoryPoolSnapshot:
        q_qty = row["quarantined_qty"] if effective_quarantined is None else min(row["on_hand_qty"], effective_quarantined)
        return InventoryPoolSnapshot(
            partner_id=row["partner_id"],
            facility_id=row["facility_id"],
            sku_id=row["sku_id"],
            authoritative_source=row["authoritative_source"],
            on_hand_qty=row["on_hand_qty"],
            reserved_qty=row["reserved_qty"],
            safety_stock_qty=row["safety_stock_qty"],
            quarantined_qty=q_qty,
            suspended=bool(row["suspended"]),
            available_to_promise=self._atp(row, effective_quarantined=q_qty),
            external_observed_qty=row["external_observed_qty"],
            external_observed_at=row["external_observed_at"],
            version=row["version"],
            authority_generation=row["authority_generation"],
            authority_enabled=bool(row["authority_enabled"]),
            external_source_version=row["external_source_version"],
        )

    def configure_sku_shelf_life_rule(
        self,
        partner_id: str,
        sku_id: str,
        *,
        min_shelf_life_days: int,
        actor_id: str,
    ) -> None:
        if type(min_shelf_life_days) is not int or min_shelf_life_days < 0 or min_shelf_life_days > 3650:
            raise InventoryError("min_shelf_life_days must be an integer between 0 and 3650")
        if not actor_id or not actor_id.strip():
            raise InventoryError("actor_id required")
        now = time.time()
        with self._db() as c:
            c.execute(
                "INSERT OR REPLACE INTO sku_shelf_life_rules VALUES (?, ?, ?, ?, ?)",
                (partner_id, sku_id, min_shelf_life_days, actor_id.strip(), now),
            )

    def configure_pool(
        self,
        partner_id: str,
        facility_id: str,
        sku_id: str,
        authoritative_source: str,
        *,
        on_hand_qty: int = 0,
        safety_stock_qty: int = 0,
        actor_id: str = "system",
    ) -> InventoryPoolSnapshot:
        if authoritative_source not in AUTHORITATIVE_SOURCES:
            raise InventoryError("Unsupported authoritative inventory source")
        if type(on_hand_qty) is not int or on_hand_qty < 0 or type(safety_stock_qty) is not int or safety_stock_qty < 0:
            raise InventoryError("Quantities must be non-negative integers")
        now = time.time()
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            existing = c.execute(
                "SELECT * FROM inventory_pools WHERE partner_id=? AND facility_id=? AND sku_id=?",
                (partner_id, facility_id, sku_id),
            ).fetchone()
            if existing is None:
                c.execute(
                    """INSERT INTO inventory_pools(
                        partner_id, facility_id, sku_id, authoritative_source, on_hand_qty,
                        safety_stock_qty, authority_generation, authority_enabled, updated_at
                    ) VALUES (?, ?, ?, ?, ?, ?, 1, 1, ?)""",
                    (partner_id, facility_id, sku_id, authoritative_source, on_hand_qty, safety_stock_qty, now),
                )
                c.execute(
                    """INSERT INTO inventory_authority_generations(
                        partner_id, facility_id, sku_id, generation, authoritative_source, status, switched_at, actor_id
                    ) VALUES (?, ?, ?, 1, ?, 'ACTIVE', ?, ?)""",
                    (partner_id, facility_id, sku_id, authoritative_source, now, actor_id),
                )
                c.execute(
                    """INSERT INTO inventory_ledger(
                        partner_id, facility_id, sku_id, action, delta_on_hand, delta_reserved, actor_id, reason, created_at
                    ) VALUES (?, ?, ?, 'INIT', ?, 0, ?, 'Pool initialized', ?)""",
                    (partner_id, facility_id, sku_id, on_hand_qty, actor_id, now),
                )
            elif existing["authoritative_source"] != authoritative_source:
                active_res = c.execute(
                    "SELECT COUNT(*) FROM inventory_reservations WHERE partner_id=? AND facility_id=? AND sku_id=? AND status='RESERVED'",
                    (partner_id, facility_id, sku_id),
                ).fetchone()[0]
                if existing["reserved_qty"] > 0 or active_res > 0:
                    raise AuthorityConflictError("Cannot switch inventory authority while reservations are active")
                new_gen = existing["authority_generation"] + 1
                c.execute(
                    "UPDATE inventory_authority_generations SET status='SUPERSEDED' WHERE partner_id=? AND facility_id=? AND sku_id=? AND generation=?",
                    (partner_id, facility_id, sku_id, existing["authority_generation"]),
                )
                c.execute(
                    """INSERT INTO inventory_authority_generations(
                        partner_id, facility_id, sku_id, generation, authoritative_source, status, switched_at, actor_id
                    ) VALUES (?, ?, ?, ?, ?, 'AWAITING_SNAPSHOT', ?, ?)""",
                    (partner_id, facility_id, sku_id, new_gen, authoritative_source, now, actor_id),
                )
                # Freeze ATP (authority_enabled=0) and wipe prior provider stock/watermarks on switch (RV-19).
                c.execute(
                    """UPDATE inventory_pools
                       SET authoritative_source=?,
                           authority_generation=?,
                           authority_enabled=0,
                           on_hand_qty=0,
                           safety_stock_qty=?,
                           external_observed_qty=NULL,
                           external_observed_at=NULL,
                           external_source_version=NULL,
                           version=version+1,
                           updated_at=?
                       WHERE partner_id=? AND facility_id=? AND sku_id=?""",
                    (authoritative_source, new_gen, safety_stock_qty, now, partner_id, facility_id, sku_id),
                )
                c.execute(
                    """INSERT INTO inventory_ledger(
                        partner_id, facility_id, sku_id, action, delta_on_hand, delta_reserved, actor_id, reason, created_at
                    ) VALUES (?, ?, ?, 'AUTHORITY_SWITCH_FREEZE', ?, 0, ?, ?, ?)""",
                    (
                        partner_id,
                        facility_id,
                        sku_id,
                        -existing["on_hand_qty"],
                        actor_id,
                        f"Switched {existing['authoritative_source']} -> {authoritative_source} gen={new_gen}",
                        now,
                    ),
                )
            else:
                c.execute(
                    """UPDATE inventory_pools
                       SET safety_stock_qty=?, version=version+1, updated_at=?
                       WHERE partner_id=? AND facility_id=? AND sku_id=?""",
                    (safety_stock_qty, now, partner_id, facility_id, sku_id),
                )
            row = c.execute(
                "SELECT * FROM inventory_pools WHERE partner_id=? AND facility_id=? AND sku_id=?",
                (partner_id, facility_id, sku_id),
            ).fetchone()
            ineligible = self._compute_batch_ineligible_qty(c, partner_id, facility_id, sku_id)
            return self._row_to_snapshot(row, effective_quarantined=max(row["quarantined_qty"], ineligible))

    def complete_authority_switch(
        self,
        partner_id: str,
        facility_id: str,
        sku_id: str,
        *,
        expected_generation: int,
        actor_id: str,
        internal_on_hand_qty: Optional[int] = None,
    ) -> InventoryPoolSnapshot:
        """Explicitly enable a newly switched authority generation after fresh stock verification (RV-19)."""
        if not actor_id or not actor_id.strip():
            raise InventoryError("actor_id required")
        now = time.time()
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            row = c.execute(
                "SELECT * FROM inventory_pools WHERE partner_id=? AND facility_id=? AND sku_id=?",
                (partner_id, facility_id, sku_id),
            ).fetchone()
            if not row:
                raise InventoryError("Inventory pool not found")
            if row["authority_generation"] != expected_generation:
                raise AuthorityConflictError("Authority generation mismatch")
            if row["authoritative_source"] == "INTERNAL":
                if type(internal_on_hand_qty) is not int or internal_on_hand_qty < row["reserved_qty"]:
                    raise InventoryError("Valid non-negative internal_on_hand_qty required to enable INTERNAL authority")
                new_on_hand = internal_on_hand_qty
            else:
                if row["external_observed_at"] is None:
                    raise AuthorityConflictError("External authority cannot be enabled before fresh authoritative snapshot")
                new_on_hand = row["on_hand_qty"]
            c.execute(
                "UPDATE inventory_pools SET on_hand_qty=?, authority_enabled=1, version=version+1, updated_at=? WHERE partner_id=? AND facility_id=? AND sku_id=?",
                (new_on_hand, now, partner_id, facility_id, sku_id),
            )
            c.execute(
                "UPDATE inventory_authority_generations SET status='ACTIVE' WHERE partner_id=? AND facility_id=? AND sku_id=? AND generation=?",
                (partner_id, facility_id, sku_id, expected_generation),
            )
            c.execute(
                """INSERT INTO inventory_ledger(
                    partner_id, facility_id, sku_id, action, delta_on_hand, delta_reserved, actor_id, reason, created_at
                ) VALUES (?, ?, ?, 'AUTHORITY_ENABLED', ?, 0, ?, ?, ?)""",
                (partner_id, facility_id, sku_id, new_on_hand - row["on_hand_qty"], actor_id, f"gen={expected_generation}", now),
            )
            updated = c.execute(
                "SELECT * FROM inventory_pools WHERE partner_id=? AND facility_id=? AND sku_id=?",
                (partner_id, facility_id, sku_id),
            ).fetchone()
            ineligible = self._compute_batch_ineligible_qty(c, partner_id, facility_id, sku_id)
            return self._row_to_snapshot(updated, effective_quarantined=max(updated["quarantined_qty"], ineligible))

    def get_snapshot(
        self,
        partner_id: str,
        facility_id: str,
        sku_id: str,
        *,
        as_of_date: Optional[date] = None,
    ) -> InventoryPoolSnapshot:
        with self._db() as c:
            row = c.execute(
                "SELECT * FROM inventory_pools WHERE partner_id=? AND facility_id=? AND sku_id=?",
                (partner_id, facility_id, sku_id),
            ).fetchone()
            if not row:
                raise InventoryError("Inventory pool not found")
            ineligible = self._compute_batch_ineligible_qty(c, partner_id, facility_id, sku_id, as_of_date=as_of_date)
        return self._row_to_snapshot(row, effective_quarantined=max(row["quarantined_qty"], ineligible))

    def manual_adjustment(
        self,
        partner_id: str,
        facility_id: str,
        sku_id: str,
        delta: int,
        *,
        actor_id: str,
        reason: str,
        expected_version: Optional[int] = None,
    ) -> InventoryPoolSnapshot:
        if type(delta) is not int or not reason.strip():
            raise InventoryError("Integer delta and reason required")
        now = time.time()
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            row = c.execute(
                "SELECT * FROM inventory_pools WHERE partner_id=? AND facility_id=? AND sku_id=?",
                (partner_id, facility_id, sku_id),
            ).fetchone()
            if not row:
                raise InventoryError("Inventory pool not found")
            if row["authoritative_source"] != "INTERNAL":
                raise AuthorityConflictError("Manual stock adjustment rejected: pool authority is " + row["authoritative_source"])
            if not row["authority_enabled"]:
                raise AuthorityConflictError("Manual stock adjustment rejected: INTERNAL authority awaiting enablement")
            if expected_version is not None and row["version"] != expected_version:
                raise AuthorityConflictError("Version conflict on inventory adjustment")
            new_on_hand = row["on_hand_qty"] + delta
            if new_on_hand < row["reserved_qty"] or new_on_hand < row["quarantined_qty"]:
                raise InsufficientStockError("Adjustment would breach active reservations or quarantine")
            c.execute(
                "UPDATE inventory_pools SET on_hand_qty=?, version=version+1, updated_at=? WHERE partner_id=? AND facility_id=? AND sku_id=?",
                (new_on_hand, now, partner_id, facility_id, sku_id),
            )
            c.execute(
                """INSERT INTO inventory_ledger(
                    partner_id, facility_id, sku_id, action, delta_on_hand, delta_reserved, actor_id, reason, created_at
                ) VALUES (?, ?, ?, 'ADJUSTMENT', ?, 0, ?, ?, ?)""",
                (partner_id, facility_id, sku_id, delta, actor_id, reason.strip(), now),
            )
            updated = c.execute(
                "SELECT * FROM inventory_pools WHERE partner_id=? AND facility_id=? AND sku_id=?",
                (partner_id, facility_id, sku_id),
            ).fetchone()
            ineligible = self._compute_batch_ineligible_qty(c, partner_id, facility_id, sku_id)
            return self._row_to_snapshot(updated, effective_quarantined=max(updated["quarantined_qty"], ineligible))

    def apply_external_observation(
        self,
        partner_id: str,
        facility_id: str,
        sku_id: str,
        source_provider: str,
        observed_qty: int,
        observed_at: float,
        *,
        source_version: Optional[str] = None,
        source_generation: Optional[int] = None,
    ) -> str:
        """Apply external stock observation ONLY if pool authority matches source_provider.

        Prevents double-counting: an INTERNAL pool records external advisory metrics
        without altering authoritative `on_hand_qty`. Enforces authority_generation fencing (RV-19).
        """
        if source_provider not in AUTHORITATIVE_SOURCES or source_provider == "INTERNAL":
            raise AuthorityConflictError("Invalid external source provider")
        now = time.time()
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            row = c.execute(
                "SELECT * FROM inventory_pools WHERE partner_id=? AND facility_id=? AND sku_id=?",
                (partner_id, facility_id, sku_id),
            ).fetchone()
            if not row:
                raise InventoryError("Inventory pool not found")
            if source_generation is not None and source_generation != row["authority_generation"]:
                raise AuthorityConflictError("Stale authority generation rejected")
            if row["authoritative_source"] == "INTERNAL":
                # Never double-count or add external quantities to INTERNAL stock
                c.execute(
                    """UPDATE inventory_pools
                       SET external_observed_qty=?, external_observed_at=?, external_source_version=?, updated_at=?
                       WHERE partner_id=? AND facility_id=? AND sku_id=?""",
                    (observed_qty, observed_at, source_version, now, partner_id, facility_id, sku_id),
                )
                return "ADVISORY_ONLY_INTERNAL_AUTHORITATIVE"
            if row["authoritative_source"] != source_provider:
                raise AuthorityConflictError(
                    f"Pool authority {row['authoritative_source']} rejects update from {source_provider}"
                )
            cur_qty = row["external_observed_qty"] if row["external_observed_at"] is not None else None
            decision = reconcile_inventory_observation(
                current_quantity=cur_qty,
                last_observed_at=row["external_observed_at"],
                observed_quantity=observed_qty,
                observed_at=observed_at,
                source_version=source_version,
                last_source_version=row["external_source_version"],
            )
            if decision.outcome in {"APPLIED", "UNCHANGED"}:
                if row["external_observed_at"] is None or decision.observed_at > row["external_observed_at"] or decision.outcome == "APPLIED":
                    new_on_hand = max(row["reserved_qty"], decision.quantity or 0) if decision.outcome == "APPLIED" else row["on_hand_qty"]
                    c.execute(
                        """UPDATE inventory_pools
                           SET on_hand_qty=?, external_observed_qty=?, external_observed_at=?,
                               external_source_version=?, authority_enabled=1, version=version+1, updated_at=?
                           WHERE partner_id=? AND facility_id=? AND sku_id=?""",
                        (new_on_hand, decision.quantity, decision.observed_at, source_version, now, partner_id, facility_id, sku_id),
                    )
                    c.execute(
                        """UPDATE inventory_authority_generations
                           SET status='ACTIVE', last_observed_at=?, last_source_version=?
                           WHERE partner_id=? AND facility_id=? AND sku_id=? AND generation=?""",
                        (decision.observed_at, source_version, partner_id, facility_id, sku_id, row["authority_generation"]),
                    )
            return decision.outcome

    def _expire_lapsed_for_pool(self, c: sqlite3.Connection, partner_id: str, facility_id: str, sku_id: str, ts: float) -> int:
        rows = c.execute(
            "SELECT * FROM inventory_reservations WHERE partner_id=? AND facility_id=? AND sku_id=? AND status='RESERVED' AND expires_at<=?",
            (partner_id, facility_id, sku_id, ts),
        ).fetchall()
        count = 0
        for res in rows:
            c.execute("UPDATE inventory_reservations SET status='EXPIRED', updated_at=? WHERE id=?", (ts, res["id"]))
            c.execute(
                "UPDATE inventory_pools SET reserved_qty=MAX(0, reserved_qty-?), version=version+1, updated_at=? WHERE partner_id=? AND facility_id=? AND sku_id=?",
                (res["quantity"], ts, partner_id, facility_id, sku_id),
            )
            c.execute(
                """INSERT INTO inventory_ledger(
                    partner_id, facility_id, sku_id, action, delta_on_hand, delta_reserved, actor_id, reason, created_at
                ) VALUES (?, ?, ?, 'EXPIRE', 0, ?, 'worker', 'Reservation TTL expired', ?)""",
                (partner_id, facility_id, sku_id, -res["quantity"], ts),
            )
            count += 1
        return count

    def reserve(
        self,
        partner_id: str,
        facility_id: str,
        sku_id: str,
        checkout_id: str,
        quantity: int,
        *,
        ttl_seconds: int = 900,
        now: Optional[float] = None,
        as_of_date: Optional[date] = None,
        expected_authority_generation: Optional[int] = None,
    ) -> dict:
        if not checkout_id or not str(checkout_id).strip():
            raise InventoryError("checkout_id required")
        if type(quantity) is not int or quantity <= 0:
            raise InventoryError("Positive integer quantity required")
        if type(ttl_seconds) is not int or ttl_seconds <= 0 or ttl_seconds > MAX_RESERVATION_TTL_SECONDS:
            raise InventoryError(f"Reservation ttl_seconds must be between 1 and {MAX_RESERVATION_TTL_SECONDS}")
        ts = now if now is not None else time.time()
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            self._expire_lapsed_for_pool(c, partner_id, facility_id, sku_id, ts)
            existing = c.execute(
                "SELECT * FROM inventory_reservations WHERE partner_id=? AND facility_id=? AND sku_id=? AND checkout_id=?",
                (partner_id, facility_id, sku_id, checkout_id),
            ).fetchone()
            if existing:
                if existing["status"] in {"EXPIRED", "RELEASED"}:
                    raise AuthorityConflictError("Cannot replay expired or released checkout reservation")
                if existing["quantity"] != quantity:
                    raise AuthorityConflictError("Checkout reservation quantity conflict")
                return {"reservation_id": existing["id"], "status": existing["status"], "replayed": True}
            row = c.execute(
                "SELECT * FROM inventory_pools WHERE partner_id=? AND facility_id=? AND sku_id=?",
                (partner_id, facility_id, sku_id),
            ).fetchone()
            if not row:
                raise InventoryError("Inventory pool not found")
            if expected_authority_generation is not None and row["authority_generation"] != expected_authority_generation:
                raise AuthorityConflictError("Pool authority generation mismatch")
            if row["suspended"] or not row["authority_enabled"]:
                raise InsufficientStockError("Inventory pool is suspended or awaiting authoritative snapshot")
            ineligible = self._compute_batch_ineligible_qty(c, partner_id, facility_id, sku_id, as_of_date=as_of_date)
            eff_q = max(row["quarantined_qty"], ineligible)
            if self._atp(row, effective_quarantined=eff_q) < quantity:
                raise InsufficientStockError("Insufficient available-to-promise stock")
            res_id = uuid.uuid4().hex
            c.execute(
                """INSERT INTO inventory_reservations(
                    id, partner_id, facility_id, sku_id, checkout_id, quantity, status,
                    authority_generation, pool_version, expires_at, created_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, 'RESERVED', ?, ?, ?, ?, ?)""",
                (res_id, partner_id, facility_id, sku_id, checkout_id, quantity, row["authority_generation"], row["version"], ts + ttl_seconds, ts, ts),
            )
            c.execute(
                "UPDATE inventory_pools SET reserved_qty=reserved_qty+?, version=version+1, updated_at=? WHERE partner_id=? AND facility_id=? AND sku_id=?",
                (quantity, ts, partner_id, facility_id, sku_id),
            )
            c.execute(
                """INSERT INTO inventory_ledger(
                    partner_id, facility_id, sku_id, action, delta_on_hand, delta_reserved, actor_id, reason, created_at
                ) VALUES (?, ?, ?, 'RESERVE', 0, ?, ?, ?, ?)""",
                (partner_id, facility_id, sku_id, quantity, checkout_id, "Checkout reservation", ts),
            )
            return {"reservation_id": res_id, "status": "RESERVED", "replayed": False}

    def commit_reservation(
        self,
        reservation_id: str,
        *,
        now: Optional[float] = None,
        payment_verified: bool = True,
        payment_ref: Optional[str] = None,
        as_of_date: Optional[date] = None,
    ) -> None:
        if not payment_verified:
            raise AuthorityConflictError("Verified payment required to commit reservation")
        ts = now if now is not None else time.time()
        deferred_error: Optional[Exception] = None
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            res = c.execute("SELECT * FROM inventory_reservations WHERE id=?", (reservation_id,)).fetchone()
            if not res:
                raise InventoryError("Reservation not found")
            if res["status"] == "COMMITTED":
                return
            if res["status"] != "RESERVED":
                raise AuthorityConflictError("Cannot commit reservation in state " + res["status"])
            if ts >= res["expires_at"]:
                # Fail closed on expired TTL even if background worker has not run yet (RV-17).
                # Persist EXPIRED transition + late_payment_exceptions before raising.
                c.execute("UPDATE inventory_reservations SET status='EXPIRED', updated_at=? WHERE id=?", (ts, reservation_id))
                c.execute(
                    "UPDATE inventory_pools SET reserved_qty=MAX(0, reserved_qty-?), version=version+1, updated_at=? WHERE partner_id=? AND facility_id=? AND sku_id=?",
                    (res["quantity"], ts, res["partner_id"], res["facility_id"], res["sku_id"]),
                )
                c.execute(
                    """INSERT INTO inventory_ledger(
                        partner_id, facility_id, sku_id, action, delta_on_hand, delta_reserved, actor_id, reason, created_at
                    ) VALUES (?, ?, ?, 'EXPIRE', 0, ?, 'checkout_commit_guard', 'Expired reservation blocked at commit', ?)""",
                    (res["partner_id"], res["facility_id"], res["sku_id"], -res["quantity"], ts),
                )
                c.execute(
                    """INSERT OR IGNORE INTO late_payment_exceptions(
                        id, reservation_id, partner_id, facility_id, sku_id, checkout_id, quantity, payment_ref, reason, created_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'Reservation expired before payment confirmation; requires reallocation or approved refund', ?)""",
                    (uuid.uuid4().hex, reservation_id, res["partner_id"], res["facility_id"], res["sku_id"], res["checkout_id"], res["quantity"], payment_ref, ts),
                )
                deferred_error = AuthorityConflictError(
                    "Reservation expired before commit; late payment routed to exception/reallocation/refund"
                )
            else:
                pool = c.execute(
                    "SELECT * FROM inventory_pools WHERE partner_id=? AND facility_id=? AND sku_id=?",
                    (res["partner_id"], res["facility_id"], res["sku_id"]),
                ).fetchone()
                if not pool:
                    raise InventoryError("Inventory pool not found")
                if pool["authority_generation"] != res["authority_generation"] or not pool["authority_enabled"]:
                    raise AuthorityConflictError("Authority generation changed before reservation commit")
                ineligible = self._compute_batch_ineligible_qty(c, res["partner_id"], res["facility_id"], res["sku_id"], as_of_date=as_of_date)
                eff_q = max(pool["quarantined_qty"], ineligible)
                sellable_on_hand = pool["on_hand_qty"] - eff_q
                if pool["suspended"] or sellable_on_hand < res["quantity"] or pool["on_hand_qty"] < res["quantity"]:
                    c.execute(
                        """INSERT OR IGNORE INTO late_payment_exceptions(
                            id, reservation_id, partner_id, facility_id, sku_id, checkout_id, quantity, payment_ref, reason, created_at
                        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'Stock suspended/recalled/insufficient on commit; requires reallocation or approved refund', ?)""",
                        (uuid.uuid4().hex, reservation_id, res["partner_id"], res["facility_id"], res["sku_id"], res["checkout_id"], res["quantity"], payment_ref, ts),
                    )
                    deferred_error = InsufficientStockError("Pool suspended or insufficient sellable stock on commit")
                else:
                    c.execute(
                        "UPDATE inventory_reservations SET status='COMMITTED', payment_ref=?, updated_at=? WHERE id=?",
                        (payment_ref, ts, reservation_id),
                    )
                    c.execute(
                        "UPDATE inventory_pools SET on_hand_qty=on_hand_qty-?, reserved_qty=MAX(0, reserved_qty-?), version=version+1, updated_at=? WHERE partner_id=? AND facility_id=? AND sku_id=?",
                        (res["quantity"], res["quantity"], ts, res["partner_id"], res["facility_id"], res["sku_id"]),
                    )
                    c.execute(
                        """INSERT INTO inventory_ledger(
                            partner_id, facility_id, sku_id, action, delta_on_hand, delta_reserved, actor_id, reason, created_at
                        ) VALUES (?, ?, ?, 'COMMIT', ?, ?, 'checkout', 'Payment confirmed commit', ?)""",
                        (res["partner_id"], res["facility_id"], res["sku_id"], -res["quantity"], -res["quantity"], ts),
                    )
        if deferred_error is not None:
            raise deferred_error

    def release_reservation(
        self,
        reservation_id: str,
        *,
        actor_id: str = "checkout",
        reason: str = "Reservation released",
        now: Optional[float] = None,
    ) -> dict:
        ts = now if now is not None else time.time()
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            res = c.execute("SELECT * FROM inventory_reservations WHERE id=?", (reservation_id,)).fetchone()
            if not res:
                raise InventoryError("Reservation not found")
            if res["status"] == "RELEASED":
                return {"reservation_id": reservation_id, "status": "RELEASED", "replayed": True}
            if res["status"] != "RESERVED":
                raise AuthorityConflictError("Cannot release reservation in state " + res["status"])
            c.execute("UPDATE inventory_reservations SET status='RELEASED', updated_at=? WHERE id=?", (ts, reservation_id))
            c.execute(
                "UPDATE inventory_pools SET reserved_qty=MAX(0, reserved_qty-?), version=version+1, updated_at=? WHERE partner_id=? AND facility_id=? AND sku_id=?",
                (res["quantity"], ts, res["partner_id"], res["facility_id"], res["sku_id"]),
            )
            c.execute(
                """INSERT INTO inventory_ledger(
                    partner_id, facility_id, sku_id, action, delta_on_hand, delta_reserved, actor_id, reason, created_at
                ) VALUES (?, ?, ?, 'RELEASE', 0, ?, ?, ?, ?)""",
                (res["partner_id"], res["facility_id"], res["sku_id"], -res["quantity"], actor_id, reason, ts),
            )
            return {"reservation_id": reservation_id, "status": "RELEASED", "replayed": False}

    def resolve_late_payment_exception(
        self,
        reservation_id: str,
        *,
        action: str,
        actor_id: str,
    ) -> dict:
        if action not in {"REALLOCATED", "APPROVED_REFUND", "CANCELLED"}:
            raise InventoryError("Invalid late payment resolution action")
        if not actor_id or not actor_id.strip():
            raise InventoryError("actor_id required")
        now = time.time()
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            row = c.execute("SELECT * FROM late_payment_exceptions WHERE reservation_id=?", (reservation_id,)).fetchone()
            if not row:
                raise InventoryError("Late payment exception not found")
            c.execute(
                "UPDATE late_payment_exceptions SET resolution_status='RESOLVED', resolution_action=?, resolved_by=?, resolved_at=? WHERE reservation_id=?",
                (action, actor_id.strip(), now, reservation_id),
            )
            return {"reservation_id": reservation_id, "resolution_action": action, "status": "RESOLVED"}

    def expire_reservations(self, *, now: Optional[float] = None) -> int:
        ts = now if now is not None else time.time()
        expired = 0
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            rows = c.execute(
                "SELECT * FROM inventory_reservations WHERE status='RESERVED' AND expires_at<=?",
                (ts,),
            ).fetchall()
            for res in rows:
                c.execute("UPDATE inventory_reservations SET status='EXPIRED', updated_at=? WHERE id=?", (ts, res["id"]))
                c.execute(
                    "UPDATE inventory_pools SET reserved_qty=MAX(0, reserved_qty-?), version=version+1, updated_at=? WHERE partner_id=? AND facility_id=? AND sku_id=?",
                    (res["quantity"], ts, res["partner_id"], res["facility_id"], res["sku_id"]),
                )
                c.execute(
                    """INSERT INTO inventory_ledger(
                        partner_id, facility_id, sku_id, action, delta_on_hand, delta_reserved, actor_id, reason, created_at
                    ) VALUES (?, ?, ?, 'EXPIRE', 0, ?, 'worker', 'Reservation TTL expired', ?)""",
                    (res["partner_id"], res["facility_id"], res["sku_id"], -res["quantity"], ts),
                )
                expired += 1
        return expired

    def register_batch_and_quarantine(
        self,
        partner_id: str,
        facility_id: str,
        sku_id: str,
        batch_code: str,
        quantity: int,
        *,
        expiry_date: Optional[date] = None,
        recall: bool = False,
        quarantine: bool = False,
        suspend_sku: bool = False,
        actor_id: str = "qa",
        as_of_date: Optional[date] = None,
    ) -> InventoryPoolSnapshot:
        if type(quantity) is not int or quantity < 0 or not batch_code.strip():
            raise InventoryError("Valid batch_code and non-negative integer quantity required")
        now = time.time()
        ref_date = as_of_date or date.today()
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            row = c.execute(
                "SELECT * FROM inventory_pools WHERE partner_id=? AND facility_id=? AND sku_id=?",
                (partner_id, facility_id, sku_id),
            ).fetchone()
            if not row:
                raise InventoryError("Inventory pool not found")
            is_q = bool(quarantine or recall)
            c.execute(
                """INSERT OR REPLACE INTO inventory_batches(
                    partner_id, facility_id, sku_id, batch_code, expiry_date, quantity,
                    quarantined, recalled, quarantined_by, released_by, release_reason, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, NULL, ?)""",
                (
                    partner_id,
                    facility_id,
                    sku_id,
                    batch_code.strip(),
                    expiry_date.isoformat() if expiry_date else None,
                    quantity,
                    int(is_q),
                    int(recall),
                    actor_id if is_q else None,
                    now,
                ),
            )
            ineligible_total = self._compute_batch_ineligible_qty(c, partner_id, facility_id, sku_id, as_of_date=ref_date)
            quarantined_stored = min(row["on_hand_qty"], ineligible_total)
            overlaps_reserved = ineligible_total > max(0, row["on_hand_qty"] - row["reserved_qty"])
            should_suspend = bool(suspend_sku or row["suspended"] or (recall and overlaps_reserved))
            c.execute(
                """UPDATE inventory_pools
                   SET quarantined_qty=?, suspended=?, suspended_reason=?, version=version+1, updated_at=?
                   WHERE partner_id=? AND facility_id=? AND sku_id=?""",
                (
                    quarantined_stored,
                    int(should_suspend),
                    "RECALL_OR_QUARANTINE" if should_suspend else row["suspended_reason"],
                    now,
                    partner_id,
                    facility_id,
                    sku_id,
                ),
            )
            if recall or is_q or (expiry_date is not None and ineligible_total > 0):
                impacted = c.execute(
                    "SELECT id, checkout_id, quantity, status FROM inventory_reservations WHERE partner_id=? AND facility_id=? AND sku_id=? AND status IN ('RESERVED', 'COMMITTED')",
                    (partner_id, facility_id, sku_id),
                ).fetchall()
                for imp in impacted:
                    c.execute(
                        """INSERT INTO batch_recall_impacts(
                            partner_id, facility_id, sku_id, batch_code, impact_type, entity_id, quantity, fulfilment_blocked, created_at
                        ) VALUES (?, ?, ?, ?, ?, ?, ?, 1, ?)""",
                        (
                            partner_id,
                            facility_id,
                            sku_id,
                            batch_code.strip(),
                            "AFFECTED_" + imp["status"],
                            imp["id"],
                            imp["quantity"],
                            now,
                        ),
                    )
            c.execute(
                """INSERT INTO inventory_ledger(
                    partner_id, facility_id, sku_id, action, delta_on_hand, delta_reserved, actor_id, reason, created_at
                ) VALUES (?, ?, ?, 'QUARANTINE_UPDATE', 0, 0, ?, ?, ?)""",
                (partner_id, facility_id, sku_id, actor_id, f"Batch {batch_code} recall={recall} suspend={should_suspend}", now),
            )
            updated = c.execute(
                "SELECT * FROM inventory_pools WHERE partner_id=? AND facility_id=? AND sku_id=?",
                (partner_id, facility_id, sku_id),
            ).fetchone()
            return self._row_to_snapshot(updated, effective_quarantined=ineligible_total)

    def release_batch_quarantine(
        self,
        partner_id: str,
        facility_id: str,
        sku_id: str,
        batch_code: str,
        *,
        actor_id: str,
        reason: str,
        unsuspend_sku: bool = False,
        as_of_date: Optional[date] = None,
    ) -> InventoryPoolSnapshot:
        """Explicitly authorized release of non-recalled, non-expired quarantined batch (RV-18)."""
        if not actor_id or not actor_id.strip() or not reason or not reason.strip():
            raise InventoryError("Authorized actor_id and reason required")
        now = time.time()
        ref_date = as_of_date or date.today()
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            batch = c.execute(
                "SELECT * FROM inventory_batches WHERE partner_id=? AND facility_id=? AND sku_id=? AND batch_code=?",
                (partner_id, facility_id, sku_id, batch_code.strip()),
            ).fetchone()
            if not batch:
                raise InventoryError("Batch not found")
            if batch["recalled"]:
                raise AuthorityConflictError("Recalled batch cannot be released back to sellable stock")
            if batch["quarantined_by"] and batch["quarantined_by"] == actor_id.strip():
                raise AuthorityConflictError("Release requires independent QA authorization")
            if batch["expiry_date"] and batch["expiry_date"] <= ref_date.isoformat():
                raise AuthorityConflictError("Expired batch cannot be released")
            c.execute(
                "UPDATE inventory_batches SET quarantined=0, released_by=?, release_reason=?, updated_at=? WHERE partner_id=? AND facility_id=? AND sku_id=? AND batch_code=?",
                (actor_id.strip(), reason.strip(), now, partner_id, facility_id, sku_id, batch_code.strip()),
            )
            ineligible_total = self._compute_batch_ineligible_qty(c, partner_id, facility_id, sku_id, as_of_date=ref_date)
            row = c.execute(
                "SELECT * FROM inventory_pools WHERE partner_id=? AND facility_id=? AND sku_id=?",
                (partner_id, facility_id, sku_id),
            ).fetchone()
            new_suspended = 0 if (unsuspend_sku and ineligible_total == 0) else row["suspended"]
            c.execute(
                "UPDATE inventory_pools SET quarantined_qty=?, suspended=?, version=version+1, updated_at=? WHERE partner_id=? AND facility_id=? AND sku_id=?",
                (min(row["on_hand_qty"], ineligible_total), new_suspended, now, partner_id, facility_id, sku_id),
            )
            c.execute(
                """INSERT INTO inventory_ledger(
                    partner_id, facility_id, sku_id, action, delta_on_hand, delta_reserved, actor_id, reason, created_at
                ) VALUES (?, ?, ?, 'QUARANTINE_RELEASE', 0, 0, ?, ?, ?)""",
                (partner_id, facility_id, sku_id, actor_id.strip(), reason.strip(), now),
            )
            updated = c.execute(
                "SELECT * FROM inventory_pools WHERE partner_id=? AND facility_id=? AND sku_id=?",
                (partner_id, facility_id, sku_id),
            ).fetchone()
            return self._row_to_snapshot(updated, effective_quarantined=ineligible_total)

    def transfer_stock(
        self,
        partner_id: str,
        from_facility: str,
        to_facility: str,
        sku_id: str,
        quantity: int,
        *,
        actor_id: str,
        batch_code: Optional[str] = None,
        as_of_date: Optional[date] = None,
    ) -> None:
        if from_facility == to_facility or type(quantity) is not int or quantity <= 0:
            raise InventoryError("Distinct facilities and positive integer quantity required")
        now = time.time()
        ref_date = as_of_date or date.today()
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            src = c.execute(
                "SELECT * FROM inventory_pools WHERE partner_id=? AND facility_id=? AND sku_id=?",
                (partner_id, from_facility, sku_id),
            ).fetchone()
            dst = c.execute(
                "SELECT * FROM inventory_pools WHERE partner_id=? AND facility_id=? AND sku_id=?",
                (partner_id, to_facility, sku_id),
            ).fetchone()
            if not src or not dst:
                raise InventoryError("Source and destination pools required")
            if src["authoritative_source"] != "INTERNAL" or dst["authoritative_source"] != "INTERNAL":
                raise AuthorityConflictError("Internal transfer requires INTERNAL authority on both pools")
            if not src["authority_enabled"] or not dst["authority_enabled"]:
                raise AuthorityConflictError("Both pools must have enabled authority for transfer")
            ineligible = self._compute_batch_ineligible_qty(c, partner_id, from_facility, sku_id, as_of_date=ref_date)
            if self._atp(src, effective_quarantined=max(src["quarantined_qty"], ineligible)) < quantity:
                raise InsufficientStockError("Insufficient ATP in source facility")
            if batch_code is not None:
                b = c.execute(
                    "SELECT * FROM inventory_batches WHERE partner_id=? AND facility_id=? AND sku_id=? AND batch_code=?",
                    (partner_id, from_facility, sku_id, batch_code.strip()),
                ).fetchone()
                if not b or b["quantity"] < quantity:
                    raise InsufficientStockError("Insufficient batch quantity for transfer")
                if b["quarantined"] or b["recalled"]:
                    raise AuthorityConflictError("Cannot transfer quarantined or recalled batch")
                rule = c.execute(
                    "SELECT min_shelf_life_days FROM sku_shelf_life_rules WHERE partner_id=? AND sku_id=?",
                    (partner_id, sku_id),
                ).fetchone()
                cutoff = (ref_date + timedelta(days=(rule["min_shelf_life_days"] if rule else 0))).isoformat()
                if b["expiry_date"] and b["expiry_date"] <= cutoff:
                    raise AuthorityConflictError("Cannot transfer expired or below-shelf-life batch")
                c.execute(
                    "UPDATE inventory_batches SET quantity=quantity-?, updated_at=? WHERE partner_id=? AND facility_id=? AND sku_id=? AND batch_code=?",
                    (quantity, now, partner_id, from_facility, sku_id, batch_code.strip()),
                )
                dst_b = c.execute(
                    "SELECT quantity FROM inventory_batches WHERE partner_id=? AND facility_id=? AND sku_id=? AND batch_code=?",
                    (partner_id, to_facility, sku_id, batch_code.strip()),
                ).fetchone()
                if dst_b:
                    c.execute(
                        "UPDATE inventory_batches SET quantity=quantity+?, updated_at=? WHERE partner_id=? AND facility_id=? AND sku_id=? AND batch_code=?",
                        (quantity, now, partner_id, to_facility, sku_id, batch_code.strip()),
                    )
                else:
                    c.execute(
                        """INSERT INTO inventory_batches(
                            partner_id, facility_id, sku_id, batch_code, expiry_date, quantity, quarantined, recalled, updated_at
                        ) VALUES (?, ?, ?, ?, ?, ?, 0, 0, ?)""",
                        (partner_id, to_facility, sku_id, batch_code.strip(), b["expiry_date"], quantity, now),
                    )
            c.execute(
                "UPDATE inventory_pools SET on_hand_qty=on_hand_qty-?, version=version+1, updated_at=? WHERE partner_id=? AND facility_id=? AND sku_id=?",
                (quantity, now, partner_id, from_facility, sku_id),
            )
            c.execute(
                "UPDATE inventory_pools SET on_hand_qty=on_hand_qty+?, version=version+1, updated_at=? WHERE partner_id=? AND facility_id=? AND sku_id=?",
                (quantity, now, partner_id, to_facility, sku_id),
            )
            lot_note = f" batch={batch_code.strip()}" if batch_code else ""
            c.execute(
                """INSERT INTO inventory_ledger(
                    partner_id, facility_id, sku_id, action, delta_on_hand, delta_reserved, actor_id, reason, created_at
                ) VALUES (?, ?, ?, 'TRANSFER_OUT', ?, 0, ?, ?, ?)""",
                (partner_id, from_facility, sku_id, -quantity, actor_id, f"Transfer to {to_facility}{lot_note}", now),
            )
            c.execute(
                """INSERT INTO inventory_ledger(
                    partner_id, facility_id, sku_id, action, delta_on_hand, delta_reserved, actor_id, reason, created_at
                ) VALUES (?, ?, ?, 'TRANSFER_IN', ?, 0, ?, ?, ?)""",
                (partner_id, to_facility, sku_id, quantity, actor_id, f"Transfer from {from_facility}{lot_note}", now),
            )
