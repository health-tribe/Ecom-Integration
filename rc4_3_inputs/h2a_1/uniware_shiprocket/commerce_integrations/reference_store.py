"""SQLite-backed offline reference repositories for shipments, durable tracking, and reconciliation.

NEVER mount these SQLite stores in staging or production; production data belongs
in the canonical PostgreSQL schema.
"""
import asyncio
import hashlib
import json
import os
import sqlite3
import time
from contextlib import asynccontextmanager, closing, contextmanager
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

from .fulfilment import ReversePlan, ShipmentPlan
from .provider_contracts import OMS_PROVIDERS, validate_inventory_authority
from .reconciliation import (
    PackageFulfilmentStatus,
    parse_timestamp,
    reconcile_inventory_observation,
    reconcile_shiprocket_tracking,
    summarize_suborder_packages,
)
from .shipping_webhook import TrackingBinding
from .shiprocket import ReconciliationRequired, Scope


def _canonical_json(value: Any) -> str:
    return json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False)


class PersistentShipmentRepository:
    """Offline SQLite implementation of ShipmentRepository with strict transactional fencing."""

    def __init__(self, path: Any, uniware_store: Any = None, uniware_seller: Any = None):
        self.path = str(path)
        if self.path == ":memory:":
            raise ValueError("Use an isolated local fixture DB file")
        Path(self.path).parent.mkdir(parents=True, exist_ok=True)
        fd = os.open(self.path, os.O_CREAT | os.O_RDWR, 0o600)
        os.close(fd)
        os.chmod(self.path, 0o600)
        self.uniware_store = uniware_store
        self.uniware_seller = uniware_seller
        self._locks: Dict[Tuple[str, str], asyncio.Lock] = {}
        with self._db() as c:
            c.executescript(
                """
                CREATE TABLE IF NOT EXISTS package_plans (
                    partner_id TEXT NOT NULL,
                    package_id TEXT NOT NULL,
                    account_id TEXT NOT NULL,
                    facility_id TEXT NOT NULL,
                    direction TEXT NOT NULL,
                    generation INTEGER NOT NULL,
                    plan_hash TEXT NOT NULL,
                    courier_id INTEGER,
                    item_ids_json TEXT NOT NULL,
                    external_order_id INTEGER,
                    external_shipment_id INTEGER,
                    awb TEXT,
                    awb_assigned INTEGER NOT NULL DEFAULT 0,
                    label_sha256 TEXT,
                    label_ready INTEGER NOT NULL DEFAULT 0,
                    pickup_approved INTEGER NOT NULL DEFAULT 0,
                    pickup_requested INTEGER NOT NULL DEFAULT 0,
                    manifest_ready INTEGER NOT NULL DEFAULT 0,
                    cancellation_submitted INTEGER NOT NULL DEFAULT 0,
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL,
                    PRIMARY KEY (partner_id, package_id)
                );
                CREATE UNIQUE INDEX IF NOT EXISTS uq_package_plans_account_awb
                    ON package_plans(account_id, awb) WHERE awb IS NOT NULL;
                CREATE TABLE IF NOT EXISTS label_blobs (
                    partner_id TEXT NOT NULL,
                    package_id TEXT NOT NULL,
                    pdf BLOB NOT NULL,
                    PRIMARY KEY (partner_id, package_id)
                );
                """
            )

    @contextmanager
    def _db(self):
        with closing(sqlite3.connect(self.path, timeout=5)) as c:
            c.row_factory = sqlite3.Row
            with c:
                yield c

    @asynccontextmanager
    async def package_lease(self, scope: Scope):
        key = (scope.partner_id, scope.package_id)
        lock = self._locks.setdefault(key, asyncio.Lock())
        async with lock:
            yield

    @staticmethod
    def _plan_fingerprint(plan: Any) -> str:
        if isinstance(plan, ShipmentPlan):
            payload = {
                "kind": "FORWARD",
                "partner_id": plan.scope.partner_id,
                "account_id": plan.scope.account_id,
                "facility_id": plan.scope.facility_id,
                "package_id": plan.scope.package_id,
                "generation": plan.scope.generation,
                "courier_id": plan.courier_id,
                "items": list(plan.order_item_ids),
            }
        elif isinstance(plan, ReversePlan):
            payload = {
                "kind": "REVERSE",
                "partner_id": plan.scope.partner_id,
                "account_id": plan.scope.account_id,
                "facility_id": plan.scope.facility_id,
                "package_id": plan.scope.package_id,
                "generation": plan.scope.generation,
                "return_id": plan.return_id,
                "courier_id": plan.courier_id,
                "items": list(plan.order_item_ids),
            }
        else:
            raise ValueError("Unsupported plan type")
        return hashlib.sha256(_canonical_json(payload).encode()).hexdigest()

    def set_pickup_approved(self, scope: Scope, approved: bool = True) -> None:
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            cur = c.execute(
                "UPDATE package_plans SET pickup_approved=?, updated_at=? WHERE partner_id=? AND package_id=?",
                (int(bool(approved)), time.time(), scope.partner_id, scope.package_id),
            )
            if cur.rowcount != 1:
                raise ReconciliationRequired("Package plan not initialized")

    async def assert_plan(self, plan: Any) -> None:
        s = plan.scope
        fp = self._plan_fingerprint(plan)
        courier_id = plan.courier_id
        item_ids_json = _canonical_json(list(plan.order_item_ids))
        now = time.time()
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            row = c.execute(
                "SELECT * FROM package_plans WHERE partner_id=? AND package_id=?",
                (s.partner_id, s.package_id),
            ).fetchone()
            if row is None:
                c.execute(
                    """INSERT INTO package_plans(
                        partner_id, package_id, account_id, facility_id, direction, generation,
                        plan_hash, courier_id, item_ids_json, created_at, updated_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)""",
                    (
                        s.partner_id,
                        s.package_id,
                        s.account_id,
                        s.facility_id,
                        s.direction,
                        s.generation,
                        fp,
                        courier_id,
                        item_ids_json,
                        now,
                        now,
                    ),
                )
                return
            if (
                row["account_id"] != s.account_id
                or row["facility_id"] != s.facility_id
                or row["direction"] != s.direction
                or row["generation"] != s.generation
                or row["plan_hash"] != fp
            ):
                raise ReconciliationRequired("Conflicting package plan or route generation drift")

    async def bind_order(self, scope: Scope, order_id: int, shipment_id: int) -> None:
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            row = c.execute(
                "SELECT external_order_id, external_shipment_id FROM package_plans WHERE partner_id=? AND package_id=?",
                (scope.partner_id, scope.package_id),
            ).fetchone()
            if row is None:
                raise ReconciliationRequired("Package plan missing before bind_order")
            if row["external_order_id"] is not None:
                if row["external_order_id"] != order_id or row["external_shipment_id"] != shipment_id:
                    raise ReconciliationRequired("Conflicting external order/shipment binding")
                return
            c.execute(
                """UPDATE package_plans
                   SET external_order_id=?, external_shipment_id=?, updated_at=?
                   WHERE partner_id=? AND package_id=?""",
                (order_id, shipment_id, time.time(), scope.partner_id, scope.package_id),
            )

    async def bind_awb(self, scope: Scope, shipment_id: int, awb: str, *, allow_rebind: bool = False) -> None:
        """Bind AWB only; explicitly does NOT mark label_ready (RV-06, RV-13)."""
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            row = c.execute(
                "SELECT account_id, external_shipment_id, awb, pickup_requested FROM package_plans WHERE partner_id=? AND package_id=?",
                (scope.partner_id, scope.package_id),
            ).fetchone()
            if row is None or row["external_shipment_id"] != shipment_id or row["account_id"] != scope.account_id:
                raise ReconciliationRequired("Shipment or account binding mismatch before AWB bind")
            dup = c.execute(
                "SELECT package_id FROM package_plans WHERE account_id=? AND awb=? AND NOT (partner_id=? AND package_id=?)",
                (scope.account_id, awb, scope.partner_id, scope.package_id),
            ).fetchone()
            if dup:
                raise ReconciliationRequired("Duplicate AWB already assigned on logistics account")
            if row["awb"] is not None:
                if row["awb"] != awb:
                    if not allow_rebind or row["pickup_requested"]:
                        raise ReconciliationRequired("Conflicting AWB binding")
                    c.execute(
                        "UPDATE package_plans SET awb=?, awb_assigned=1, label_sha256=NULL, label_ready=0, updated_at=? WHERE partner_id=? AND package_id=?",
                        (awb, time.time(), scope.partner_id, scope.package_id),
                    )
                    c.execute("DELETE FROM label_blobs WHERE partner_id=? AND package_id=?", (scope.partner_id, scope.package_id))
                return
            c.execute(
                "UPDATE package_plans SET awb=?, awb_assigned=1, label_ready=0, updated_at=? WHERE partner_id=? AND package_id=?",
                (awb, time.time(), scope.partner_id, scope.package_id),
            )

    async def publish_label(self, plan: ShipmentPlan, shipment_id: int, awb: str, pdf: bytes) -> None:
        """Mark label_ready ONLY after valid PDF bytes and SHA-256 are stored and linked (RV-06)."""
        if not isinstance(pdf, bytes) or not pdf.startswith(b"%PDF-") or len(pdf) > 5 * 1024 * 1024:
            raise ReconciliationRequired("Invalid shipping label PDF")
        s = plan.scope
        pdf_hash = hashlib.sha256(pdf).hexdigest()
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            row = c.execute(
                "SELECT external_shipment_id, awb, label_sha256 FROM package_plans WHERE partner_id=? AND package_id=?",
                (s.partner_id, s.package_id),
            ).fetchone()
            if row is None or row["external_shipment_id"] != shipment_id or row["awb"] != awb:
                raise ReconciliationRequired("Label binding mismatch")
            if row["label_sha256"] is not None and row["label_sha256"] != pdf_hash:
                raise ReconciliationRequired("Conflicting label PDF already published")
            c.execute(
                "INSERT OR IGNORE INTO label_blobs(partner_id, package_id, pdf) VALUES(?, ?, ?)",
                (s.partner_id, s.package_id, pdf),
            )
            c.execute(
                "UPDATE package_plans SET label_sha256=?, label_ready=1, updated_at=? WHERE partner_id=? AND package_id=?",
                (pdf_hash, time.time(), s.partner_id, s.package_id),
            )
        if self.uniware_store is not None and self.uniware_seller is not None:
            self.uniware_store.seed_artifact(
                self.uniware_seller,
                list(plan.order_item_ids),
                {
                    "awbNo": awb,
                    "courierCode": plan.channel_courier_code,
                    "courierName": plan.channel_courier_name,
                },
                pdf,
            )

    async def confirmed_package(self, scope: Scope) -> Optional[dict]:
        with self._db() as c:
            row = c.execute(
                "SELECT * FROM package_plans WHERE partner_id=? AND package_id=?",
                (scope.partner_id, scope.package_id),
            ).fetchone()
            blob = c.execute(
                "SELECT pdf FROM label_blobs WHERE partner_id=? AND package_id=?",
                (scope.partner_id, scope.package_id),
            ).fetchone()
        if row is None:
            return None
        pdf_bytes = bytes(blob["pdf"]) if blob is not None and blob["pdf"] is not None else b""
        verified_pdf = (
            len(pdf_bytes) > 0
            and pdf_bytes.startswith(b"%PDF-")
            and row["label_sha256"] is not None
            and hashlib.sha256(pdf_bytes).hexdigest() == row["label_sha256"]
        )
        return {
            "order_id": row["external_order_id"],
            "shipment_id": row["external_shipment_id"],
            "awb": row["awb"],
            "awb_assigned": bool(row["awb_assigned"]),
            "label_sha256": row["label_sha256"],
            "label_ready": bool(row["label_ready"]) and verified_pdf,
            "pickup_approved": bool(row["pickup_approved"]),
            "pickup_requested": bool(row["pickup_requested"]),
            "manifest_ready": bool(row["manifest_ready"]),
            "cancellation_submitted": bool(row["cancellation_submitted"]),
        }

    async def record_pickup(self, scope: Scope, shipment_id: int) -> None:
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            row = c.execute(
                "SELECT external_shipment_id, label_ready FROM package_plans WHERE partner_id=? AND package_id=?",
                (scope.partner_id, scope.package_id),
            ).fetchone()
            if row is None or row["external_shipment_id"] != shipment_id or not row["label_ready"]:
                raise ReconciliationRequired("Shipment or label-ready mismatch on record_pickup")
            c.execute(
                "UPDATE package_plans SET pickup_requested=1, updated_at=? WHERE partner_id=? AND package_id=?",
                (time.time(), scope.partner_id, scope.package_id),
            )

    async def record_manifest(self, scope: Scope, shipment_id: int) -> None:
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            row = c.execute(
                "SELECT external_shipment_id FROM package_plans WHERE partner_id=? AND package_id=?",
                (scope.partner_id, scope.package_id),
            ).fetchone()
            if row is None or row["external_shipment_id"] != shipment_id:
                raise ReconciliationRequired("Shipment mismatch on record_manifest")
            c.execute(
                "UPDATE package_plans SET manifest_ready=1, updated_at=? WHERE partner_id=? AND package_id=?",
                (time.time(), scope.partner_id, scope.package_id),
            )

    async def record_cancellation_submission(self, scope: Scope, external_id: str) -> None:
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            c.execute(
                "UPDATE package_plans SET cancellation_submitted=1, updated_at=? WHERE partner_id=? AND package_id=?",
                (time.time(), scope.partner_id, scope.package_id),
            )


class LocalReconciliationStore:
    """Offline SQLite durable tracking inbox, inventory snapshot authority, and multi-package state."""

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
                CREATE TABLE IF NOT EXISTS webhook_credentials (
                    endpoint_id TEXT PRIMARY KEY,
                    account_id TEXT NOT NULL,
                    secret TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS sub_orders (
                    partner_id TEXT NOT NULL,
                    sub_order_id TEXT NOT NULL,
                    oms_provider TEXT NOT NULL,
                    status TEXT NOT NULL,
                    has_exceptions INTEGER NOT NULL DEFAULT 0,
                    PRIMARY KEY (partner_id, sub_order_id)
                );
                CREATE TABLE IF NOT EXISTS packages (
                    partner_id TEXT NOT NULL,
                    sub_order_id TEXT NOT NULL,
                    package_id TEXT NOT NULL,
                    direction TEXT NOT NULL DEFAULT 'FORWARD',
                    account_id TEXT NOT NULL,
                    awb TEXT,
                    status TEXT NOT NULL,
                    last_source_ts TEXT,
                    updated_at REAL NOT NULL,
                    PRIMARY KEY (partner_id, package_id)
                );
                CREATE UNIQUE INDEX IF NOT EXISTS uq_packages_account_awb
                    ON packages(account_id, awb) WHERE awb IS NOT NULL;
                CREATE TABLE IF NOT EXISTS tracking_inbox (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    account_id TEXT NOT NULL,
                    partner_id TEXT NOT NULL,
                    package_id TEXT NOT NULL,
                    awb TEXT NOT NULL,
                    event_hash TEXT NOT NULL,
                    payload_json TEXT NOT NULL,
                    state TEXT NOT NULL DEFAULT 'PENDING',
                    received_at REAL NOT NULL,
                    UNIQUE (account_id, awb, event_hash)
                );
                CREATE TABLE IF NOT EXISTS unmapped_webhook_quarantine (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    account_id TEXT NOT NULL,
                    awb TEXT NOT NULL,
                    event_hash TEXT NOT NULL,
                    payload_json TEXT NOT NULL,
                    state TEXT NOT NULL DEFAULT 'UNMAPPED_AWB',
                    received_at REAL NOT NULL,
                    UNIQUE (account_id, awb, event_hash)
                );
                CREATE TABLE IF NOT EXISTS inventory_snapshots (
                    partner_id TEXT NOT NULL,
                    facility_id TEXT NOT NULL,
                    sku_id TEXT NOT NULL,
                    quantity INTEGER NOT NULL,
                    observed_at REAL NOT NULL,
                    authoritative_source TEXT NOT NULL DEFAULT 'INTERNAL',
                    source_version TEXT,
                    PRIMARY KEY (partner_id, facility_id, sku_id)
                );
                CREATE TABLE IF NOT EXISTS provider_exceptions (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    partner_id TEXT NOT NULL,
                    entity_type TEXT NOT NULL,
                    entity_id TEXT NOT NULL,
                    exception_code TEXT NOT NULL,
                    detail TEXT NOT NULL,
                    requires_support INTEGER NOT NULL DEFAULT 0,
                    requires_finance INTEGER NOT NULL DEFAULT 0,
                    refund_triggered INTEGER NOT NULL DEFAULT 0,
                    status TEXT NOT NULL DEFAULT 'OPEN',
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

    def seed_webhook_credential(self, endpoint_id: str, account_id: str, secret: str) -> None:
        with self._db() as c:
            c.execute(
                "INSERT OR REPLACE INTO webhook_credentials VALUES (?, ?, ?)",
                (endpoint_id, account_id, secret),
            )

    def seed_package(
        self,
        partner_id: str,
        sub_order_id: str,
        package_id: str,
        account_id: str,
        awb: Optional[str],
        *,
        oms_provider: str = "UNIWARE",
        direction: str = "FORWARD",
        status: str = PackageFulfilmentStatus.CREATED.value,
    ) -> None:
        if oms_provider not in OMS_PROVIDERS:
            raise ValueError("Unsupported OMS connection provider")
        if direction not in ("FORWARD", "REVERSE"):
            raise ValueError("Invalid package direction")
        with self._db() as c:
            c.execute(
                "INSERT OR IGNORE INTO sub_orders(partner_id, sub_order_id, oms_provider, status) VALUES (?, ?, ?, ?)",
                (partner_id, sub_order_id, oms_provider, "CONFIRMED"),
            )
            c.execute(
                """INSERT INTO packages(partner_id, sub_order_id, package_id, direction, account_id, awb, status, updated_at)
                   VALUES (?, ?, ?, ?, ?, ?, ?, ?)""",
                (partner_id, sub_order_id, package_id, direction, account_id, awb, status, time.time()),
            )

    def bind_package_awb(self, partner_id: str, package_id: str, account_id: str, awb: str) -> int:
        """Authoritatively bind an AWB to a package and promote any quarantined events for replay."""
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            cur = c.execute(
                "UPDATE packages SET awb=?, updated_at=? WHERE partner_id=? AND package_id=? AND account_id=? AND (awb IS NULL OR awb=?)",
                (awb, time.time(), partner_id, package_id, account_id, awb),
            )
            if cur.rowcount != 1:
                raise ReconciliationRequired("Cannot bind AWB: missing package or conflicting AWB")
            quarantined = c.execute(
                "SELECT * FROM unmapped_webhook_quarantine WHERE account_id=? AND awb=? AND state='UNMAPPED_AWB' ORDER BY id ASC",
                (account_id, awb),
            ).fetchall()
            promoted = 0
            for q in quarantined:
                c.execute(
                    """INSERT OR IGNORE INTO tracking_inbox(
                        account_id, partner_id, package_id, awb, event_hash, payload_json, state, received_at
                    ) VALUES (?, ?, ?, ?, ?, ?, 'PENDING', ?)""",
                    (account_id, partner_id, package_id, awb, q["event_hash"], q["payload_json"], q["received_at"]),
                )
                c.execute("UPDATE unmapped_webhook_quarantine SET state='PROMOTED' WHERE id=?", (q["id"],))
                promoted += 1
            return promoted

    # InboxBackend implementation for shipping_webhook.create_tracking_router
    def credential(self, endpoint_id: str) -> Optional[tuple]:
        with self._db() as c:
            row = c.execute(
                "SELECT account_id, secret FROM webhook_credentials WHERE endpoint_id=?",
                (endpoint_id,),
            ).fetchone()
        return (row["account_id"], row["secret"]) if row else None

    def lookup_awb(self, account_id: str, awb: str) -> Optional[TrackingBinding]:
        with self._db() as c:
            row = c.execute(
                "SELECT account_id, partner_id, package_id, awb FROM packages WHERE account_id=? AND awb=?",
                (account_id, awb),
            ).fetchone()
        if not row:
            return None
        return TrackingBinding(row["account_id"], row["partner_id"], row["package_id"], row["awb"])

    def quarantine_unmapped_awb(self, account_id: str, awb: str, observation: dict) -> None:
        payload_json = _canonical_json(observation)
        event_hash = hashlib.sha256(payload_json.encode()).hexdigest()
        with self._db() as c:
            c.execute(
                """INSERT OR IGNORE INTO unmapped_webhook_quarantine(
                    account_id, awb, event_hash, payload_json, state, received_at
                ) VALUES (?, ?, ?, ?, 'UNMAPPED_AWB', ?)""",
                (account_id, awb, event_hash, payload_json, time.time()),
            )

    def enqueue_tracking(self, binding: TrackingBinding, observation: dict) -> None:
        payload_json = _canonical_json(observation)
        event_hash = hashlib.sha256(payload_json.encode()).hexdigest()
        with self._db() as c:
            c.execute(
                """INSERT OR IGNORE INTO tracking_inbox(
                    account_id, partner_id, package_id, awb, event_hash, payload_json, state, received_at
                ) VALUES (?, ?, ?, ?, ?, ?, 'PENDING', ?)""",
                (
                    binding.account_id,
                    binding.partner_id,
                    binding.package_id,
                    binding.awb,
                    event_hash,
                    payload_json,
                    time.time(),
                ),
            )

    def process_pending_tracking(self) -> List[dict]:
        """Process pending tracking inbox entries using durable directional reconciliation rules."""
        results: List[dict] = []
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            rows = c.execute(
                "SELECT * FROM tracking_inbox WHERE state='PENDING' ORDER BY id ASC"
            ).fetchall()
            for row in rows:
                obs = json.loads(row["payload_json"])
                pkg = c.execute(
                    "SELECT * FROM packages WHERE partner_id=? AND package_id=?",
                    (row["partner_id"], row["package_id"]),
                ).fetchone()
                if not pkg or pkg["account_id"] != row["account_id"] or pkg["awb"] != row["awb"]:
                    c.execute("UPDATE tracking_inbox SET state='DEAD_LETTER' WHERE id=?", (row["id"],))
                    c.execute(
                        """INSERT INTO provider_exceptions(
                            partner_id, entity_type, entity_id, exception_code, detail,
                            requires_support, requires_finance, refund_triggered, created_at
                        ) VALUES (?, 'PACKAGE', ?, 'AWB_ACCOUNT_MISMATCH', 'Tracking event failed strict account/AWB/package match', 1, 0, 0, ?)""",
                        (row["partner_id"], row["package_id"], time.time()),
                    )
                    continue
                decision = reconcile_shiprocket_tracking(
                    current_status=PackageFulfilmentStatus(pkg["status"]),
                    last_source_ts=parse_timestamp(pkg["last_source_ts"]),
                    normalized_status=obs["status"],
                    source_timestamp_raw=obs.get("source_timestamp"),
                    direction=pkg["direction"],
                )
                assert decision.refund_triggered is False
                ts_to_store = (
                    decision.effective_source_ts.isoformat()
                    if decision.effective_source_ts is not None
                    else pkg["last_source_ts"]
                )
                if decision.outcome == "APPLIED":
                    c.execute(
                        "UPDATE packages SET status=?, last_source_ts=?, updated_at=? WHERE partner_id=? AND package_id=?",
                        (decision.new_status.value, ts_to_store, time.time(), pkg["partner_id"], pkg["package_id"]),
                    )
                    fwd_rows = c.execute(
                        "SELECT direction, status FROM packages WHERE partner_id=? AND sub_order_id=? AND direction='FORWARD'",
                        (pkg["partner_id"], pkg["sub_order_id"]),
                    ).fetchall()
                    if fwd_rows:
                        agg = summarize_suborder_packages(
                            (r["direction"], PackageFulfilmentStatus(r["status"])) for r in fwd_rows
                        )
                        c.execute(
                            "UPDATE sub_orders SET status=?, has_exceptions=? WHERE partner_id=? AND sub_order_id=?",
                            (agg.status.value, int(agg.has_exceptions), pkg["partner_id"], pkg["sub_order_id"]),
                        )
                elif decision.outcome == "UNCHANGED" and ts_to_store != pkg["last_source_ts"]:
                    c.execute(
                        "UPDATE packages SET last_source_ts=?, updated_at=? WHERE partner_id=? AND package_id=?",
                        (ts_to_store, time.time(), pkg["partner_id"], pkg["package_id"]),
                    )
                if (
                    decision.requires_support_review
                    or decision.requires_finance_review
                    or decision.outcome in {"MANUAL_REVIEW", "CONFLICT_REVIEW"}
                ):
                    c.execute(
                        """INSERT INTO provider_exceptions(
                            partner_id, entity_type, entity_id, exception_code, detail,
                            requires_support, requires_finance, refund_triggered, created_at
                        ) VALUES (?, 'PACKAGE', ?, ?, ?, ?, ?, 0, ?)""",
                        (
                            pkg["partner_id"],
                            pkg["package_id"],
                            decision.outcome,
                            decision.reason,
                            int(decision.requires_support_review),
                            int(decision.requires_finance_review),
                            time.time(),
                        ),
                    )
                final_state = "PROCESSED" if decision.outcome in {"APPLIED", "UNCHANGED"} else decision.outcome
                c.execute("UPDATE tracking_inbox SET state=? WHERE id=?", (final_state, row["id"]))
                results.append(
                    {
                        "inbox_id": row["id"],
                        "package_id": pkg["package_id"],
                        "outcome": decision.outcome,
                        "package_status": decision.new_status.value,
                        "refund_triggered": False,
                    }
                )
        return results

    def apply_inventory_observation(
        self,
        partner_id: str,
        facility_id: str,
        sku_id: str,
        quantity: int,
        observed_at: float,
        *,
        authoritative_source: str = "INTERNAL",
        source_version: Optional[str] = None,
        used_receipt_time_only: bool = False,
    ) -> str:
        authoritative_source = validate_inventory_authority(authoritative_source)
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            row = c.execute(
                "SELECT quantity, observed_at, authoritative_source, source_version FROM inventory_snapshots WHERE partner_id=? AND facility_id=? AND sku_id=?",
                (partner_id, facility_id, sku_id),
            ).fetchone()
            decision = reconcile_inventory_observation(
                current_quantity=row["quantity"] if row else None,
                last_observed_at=row["observed_at"] if row else None,
                observed_quantity=quantity,
                observed_at=observed_at,
                source_version=source_version,
                last_source_version=row["source_version"] if row else None,
                used_receipt_time_only=used_receipt_time_only,
            )
            # RV-01: Advance watermark on BOTH APPLIED and UNCHANGED whenever observed_at advances!
            if decision.outcome in {"APPLIED", "UNCHANGED"}:
                if row is None or decision.observed_at > row["observed_at"] or decision.outcome == "APPLIED":
                    c.execute(
                        """INSERT OR REPLACE INTO inventory_snapshots(
                            partner_id, facility_id, sku_id, quantity, observed_at, authoritative_source, source_version
                        ) VALUES (?, ?, ?, ?, ?, ?, ?)""",
                        (
                            partner_id,
                            facility_id,
                            sku_id,
                            decision.quantity,
                            decision.observed_at,
                            authoritative_source,
                            source_version,
                        ),
                    )
            elif decision.outcome == "CONFLICT_REVIEW":
                c.execute(
                    """INSERT INTO provider_exceptions(
                        partner_id, entity_type, entity_id, exception_code, detail, created_at
                    ) VALUES (?, 'INVENTORY', ?, 'INVENTORY_CONFLICT', ?, ?)""",
                    (partner_id, f"{facility_id}:{sku_id}", decision.reason, time.time()),
                )
            return decision.outcome
