"""Manual and Report-Based Partner Integration Framework (Phase 5D / Phase 6A hardened).

First-class workflow engine supporting fully manual, semi-automated, and
API-integrated partners with preview-before-commit, checksum dedupe, stale
detection, maker/checker approval, canonical transition enforcement, CSV formula
injection protection, RBAC scoping, retention purging, and privacy-minimized exports.
"""
import csv
import hashlib
import io
import json
import os
import re
import sqlite3
import time
import uuid
from contextlib import closing, contextmanager
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Dict, FrozenSet, List, Optional, Tuple

from .reconciliation import (
    PackageFulfilmentStatus,
    TERMINAL_PACKAGE_STATES,
    parse_timestamp,
    reconcile_inventory_observation,
    reconcile_shiprocket_tracking,
)


MAX_REPORT_BYTES = 2 * 1024 * 1024
MAX_REPORT_ROWS = 10_000
DEFAULT_RETENTION_SECONDS = 90 * 86400
_SAFE_REF_RE = re.compile(r"^[A-Za-z0-9_.:-]{1,100}$")
_FORMULA_PREFIXES = ("=", "+", "-", "@", "\t", "\r")

ALLOWED_AFTER_SALES_EVENTS = frozenset({"CANCEL", "NDR", "RTO", "RETURN"})
ALLOWED_SETTLEMENT_ADJUSTMENT_TYPES = frozenset(
    {"WEIGHT_DISCREPANCY", "PROMO_REBATE", "TAX_ROUNDING", "COD_FEE"}
)
ALLOWED_REPORT_WRITE_ROLES = frozenset({"OPERATIONS_ADMIN", "FINANCE_ADMIN", "TECHNICAL_ADMIN", "SUPER_ADMIN"})
FINANCE_REPORT_ROLES = frozenset({"FINANCE_ADMIN", "SUPER_ADMIN"})

WORKFLOW_TEMPLATES: Dict[str, Dict[str, Any]] = {
    "ORDER_REPORT_EXPORT": {
        "direction": "EXPORT",
        "version": "1.0",
        "columns": ("sub_order_id", "sku_id", "quantity", "city", "state", "pincode", "payment_type"),
        "requires_maker_checker": False,
    },
    "PARTNER_PORTAL_UPLOAD": {
        "direction": "PORTAL_EVIDENCE",
        "version": "1.0",
        "columns": ("export_batch_id", "portal_submission_ref", "evidence_sha256"),
        "requires_maker_checker": False,
    },
    "ORDER_ACK_IMPORT": {
        "direction": "IMPORT",
        "version": "1.0",
        "columns": ("sub_order_id", "partner_order_ref", "accepted", "source_timestamp"),
        "requires_maker_checker": False,
    },
    "EXTERNAL_INVENTORY_EXPORT": {
        "direction": "EXPORT",
        "version": "1.0",
        "columns": ("sku_id", "facility_id", "on_hand", "reserved", "atp"),
        "requires_maker_checker": False,
    },
    "INVENTORY_SNAPSHOT_IMPORT": {
        "direction": "IMPORT",
        "version": "1.0",
        "columns": ("sku_id", "quantity", "source_timestamp"),
        "requires_maker_checker": True,
    },
    "AWB_SHIPMENT_IMPORT": {
        "direction": "IMPORT",
        "version": "1.0",
        "columns": ("package_id", "courier_name", "awb", "source_timestamp"),
        "requires_maker_checker": False,
    },
    "SHIPPING_DELIVERY_STATUS_IMPORT": {
        "direction": "IMPORT",
        "version": "1.0",
        "columns": ("package_id", "awb", "normalized_status", "source_timestamp"),
        "requires_maker_checker": True,
    },
    "CANCEL_NDR_RTO_RETURN_IMPORT": {
        "direction": "IMPORT",
        "version": "1.0",
        "columns": ("package_id", "event_type", "reason", "source_timestamp"),
        "requires_maker_checker": True,
    },
    "BILLING_SETTLEMENT_IMPORT": {
        "direction": "IMPORT",
        "version": "1.0",
        "columns": ("sub_order_id", "gross_paise", "shipping_charge_paise", "commission_paise", "net_payable_paise"),
        "requires_maker_checker": True,
    },
}


class ReportFrameworkError(ValueError):
    pass


@dataclass(frozen=True)
class ReportActorPrincipal:
    actor_id: str
    role: str
    partner_ids: FrozenSet[str] = frozenset()
    facility_ids: Optional[FrozenSet[str]] = None
    grant_scope: str = "SELLER"


@dataclass(frozen=True)
class PreviewResult:
    batch_id: str
    checksum: str
    total_rows: int
    valid_rows: int
    failed_rows: int
    stale_rows: int
    duplicate_rows: int
    row_errors: Tuple[dict, ...]
    requires_maker_checker: bool


def _is_formula_payload(val: str) -> bool:
    if not val:
        return False
    if val[0] in _FORMULA_PREFIXES:
        return True
    stripped = val.lstrip(" ")
    return bool(stripped and stripped[0] in ("=", "+", "@"))


def _sanitize_export_cell(val: Any) -> str:
    text = str(val)
    if _is_formula_payload(text):
        return "'" + text
    return text


def _authorize_principal(
    principal: Optional[ReportActorPrincipal],
    actor_id: str,
    partner_id: str,
    facility_id: str,
    workflow_type: str,
) -> str:
    if not actor_id or not actor_id.strip():
        raise ReportFrameworkError("Authenticated actor_id required")
    if principal is None:
        return actor_id.strip()
    if principal.actor_id != actor_id:
        raise ReportFrameworkError("Principal actor_id mismatch")
    if principal.role not in ALLOWED_REPORT_WRITE_ROLES:
        raise ReportFrameworkError("Insufficient role for manual report operation")
    if workflow_type == "BILLING_SETTLEMENT_IMPORT" and principal.role not in FINANCE_REPORT_ROLES:
        raise ReportFrameworkError("BILLING_SETTLEMENT_IMPORT requires FINANCE_ADMIN or SUPER_ADMIN")
    if principal.grant_scope != "GLOBAL" and partner_id not in principal.partner_ids:
        raise ReportFrameworkError("Partner scope denied for actor")
    if principal.facility_ids is not None and facility_id not in principal.facility_ids:
        raise ReportFrameworkError("Facility scope denied for actor")
    return principal.actor_id


class ManualReportFramework:
    def __init__(self, path: Any, *, retention_seconds: int = DEFAULT_RETENTION_SECONDS):
        self.path = str(path)
        self.retention_seconds = retention_seconds
        if self.path == ":memory:":
            raise ValueError("Use an isolated local fixture DB file")
        Path(self.path).parent.mkdir(parents=True, exist_ok=True)
        fd = os.open(self.path, os.O_CREAT | os.O_RDWR, 0o600)
        os.close(fd)
        os.chmod(self.path, 0o600)
        with self._db() as c:
            c.executescript(
                """
                CREATE TABLE IF NOT EXISTS report_batches (
                    batch_id TEXT PRIMARY KEY,
                    partner_id TEXT NOT NULL,
                    facility_id TEXT NOT NULL,
                    workflow_type TEXT NOT NULL,
                    direction TEXT NOT NULL,
                    template_version TEXT NOT NULL,
                    file_sha256 TEXT NOT NULL,
                    status TEXT NOT NULL,
                    total_rows INTEGER NOT NULL,
                    valid_rows INTEGER NOT NULL,
                    failed_rows INTEGER NOT NULL,
                    created_by TEXT NOT NULL,
                    approved_by TEXT,
                    raw_csv TEXT NOT NULL,
                    retention_expires_at REAL NOT NULL DEFAULT 0,
                    created_at REAL NOT NULL,
                    applied_at REAL,
                    UNIQUE (partner_id, facility_id, workflow_type, direction, file_sha256)
                );
                CREATE TABLE IF NOT EXISTS portal_submission_evidence (
                    id TEXT PRIMARY KEY,
                    export_batch_id TEXT NOT NULL UNIQUE,
                    partner_id TEXT NOT NULL,
                    facility_id TEXT NOT NULL,
                    portal_submission_ref TEXT NOT NULL,
                    evidence_sha256 TEXT NOT NULL,
                    submitted_by TEXT NOT NULL,
                    submitted_at REAL NOT NULL,
                    UNIQUE (partner_id, portal_submission_ref)
                );
                CREATE TABLE IF NOT EXISTS partner_suborder_acks (
                    partner_id TEXT NOT NULL,
                    sub_order_id TEXT NOT NULL,
                    facility_id TEXT,
                    partner_order_ref TEXT,
                    state TEXT NOT NULL,
                    last_source_ts TEXT,
                    updated_at REAL NOT NULL,
                    PRIMARY KEY (partner_id, sub_order_id)
                );
                CREATE UNIQUE INDEX IF NOT EXISTS uq_partner_suborder_ref
                    ON partner_suborder_acks(partner_id, partner_order_ref)
                    WHERE partner_order_ref IS NOT NULL;
                CREATE TABLE IF NOT EXISTS suborder_commercial_snapshots (
                    partner_id TEXT NOT NULL,
                    sub_order_id TEXT NOT NULL,
                    gross_paise INTEGER NOT NULL,
                    discount_paise INTEGER NOT NULL DEFAULT 0,
                    tax_paise INTEGER NOT NULL DEFAULT 0,
                    commission_bps INTEGER NOT NULL DEFAULT 0,
                    shipping_charge_paise INTEGER NOT NULL DEFAULT 0,
                    shipping_payer TEXT NOT NULL DEFAULT 'BRAND',
                    approved_adjustment_paise INTEGER NOT NULL DEFAULT 0,
                    adjustment_type TEXT,
                    snapshot_hash TEXT NOT NULL,
                    PRIMARY KEY (partner_id, sub_order_id)
                );
                CREATE TABLE IF NOT EXISTS manual_inventory_watermarks (
                    partner_id TEXT NOT NULL,
                    facility_id TEXT NOT NULL,
                    sku_id TEXT NOT NULL,
                    quantity INTEGER NOT NULL,
                    observed_at REAL NOT NULL,
                    PRIMARY KEY (partner_id, facility_id, sku_id)
                );
                CREATE TABLE IF NOT EXISTS manual_package_states (
                    partner_id TEXT NOT NULL,
                    package_id TEXT NOT NULL,
                    facility_id TEXT,
                    account_id TEXT,
                    direction TEXT NOT NULL DEFAULT 'FORWARD',
                    awb TEXT,
                    awb_assigned INTEGER NOT NULL DEFAULT 0,
                    courier_name TEXT,
                    label_storage_key TEXT,
                    label_sha256 TEXT,
                    label_ready INTEGER NOT NULL DEFAULT 0,
                    rebind_approved_awb TEXT,
                    rebind_approved_by TEXT,
                    status TEXT NOT NULL,
                    last_source_ts TEXT,
                    updated_at REAL NOT NULL,
                    PRIMARY KEY (partner_id, package_id)
                );
                CREATE UNIQUE INDEX IF NOT EXISTS uq_manual_package_partner_awb
                    ON manual_package_states(partner_id, awb)
                    WHERE awb IS NOT NULL;
                CREATE TABLE IF NOT EXISTS manual_after_sales_evidence (
                    id TEXT PRIMARY KEY,
                    batch_id TEXT NOT NULL,
                    partner_id TEXT NOT NULL,
                    facility_id TEXT NOT NULL,
                    package_id TEXT NOT NULL,
                    event_type TEXT NOT NULL,
                    reason TEXT NOT NULL,
                    source_timestamp TEXT NOT NULL,
                    review_status TEXT NOT NULL DEFAULT 'PENDING_REVIEW',
                    requires_support INTEGER NOT NULL DEFAULT 1,
                    requires_finance INTEGER NOT NULL DEFAULT 0,
                    refund_triggered INTEGER NOT NULL DEFAULT 0,
                    reward_adjusted INTEGER NOT NULL DEFAULT 0,
                    wallet_debited INTEGER NOT NULL DEFAULT 0,
                    created_at REAL NOT NULL
                );
                CREATE TABLE IF NOT EXISTS manual_settlement_records (
                    id TEXT PRIMARY KEY,
                    batch_id TEXT NOT NULL,
                    partner_id TEXT NOT NULL,
                    facility_id TEXT NOT NULL,
                    sub_order_id TEXT NOT NULL,
                    gross_paise INTEGER NOT NULL,
                    shipping_charge_paise INTEGER NOT NULL,
                    commission_paise INTEGER NOT NULL,
                    approved_adjustment_paise INTEGER NOT NULL DEFAULT 0,
                    net_payable_paise INTEGER NOT NULL,
                    review_status TEXT NOT NULL DEFAULT 'RECONCILED_PENDING_PAYOUT',
                    payout_triggered INTEGER NOT NULL DEFAULT 0,
                    refund_triggered INTEGER NOT NULL DEFAULT 0,
                    wallet_debited INTEGER NOT NULL DEFAULT 0,
                    created_at REAL NOT NULL,
                    UNIQUE (partner_id, sub_order_id)
                );
                CREATE TABLE IF NOT EXISTS manual_exceptions (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    batch_id TEXT NOT NULL,
                    partner_id TEXT NOT NULL,
                    row_number INTEGER NOT NULL,
                    error_code TEXT NOT NULL,
                    detail TEXT NOT NULL,
                    phase TEXT NOT NULL DEFAULT 'PREVIEW',
                    resolved INTEGER NOT NULL DEFAULT 0,
                    created_at REAL NOT NULL
                );
                CREATE TABLE IF NOT EXISTS manual_audit_log (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    batch_id TEXT NOT NULL,
                    partner_id TEXT NOT NULL,
                    actor_id TEXT NOT NULL,
                    action TEXT NOT NULL,
                    detail TEXT NOT NULL,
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

    def seed_suborder(
        self,
        partner_id: str,
        sub_order_id: str,
        *,
        state: str = "EXPORTED_AWAITING_ACK",
        facility_id: Optional[str] = None,
    ) -> None:
        with self._db() as c:
            c.execute(
                "INSERT OR REPLACE INTO partner_suborder_acks(partner_id, sub_order_id, facility_id, partner_order_ref, state, last_source_ts, updated_at) VALUES (?, ?, ?, NULL, ?, NULL, ?)",
                (partner_id, sub_order_id, facility_id, state, time.time()),
            )

    def seed_suborder_commercial_snapshot(
        self,
        partner_id: str,
        sub_order_id: str,
        *,
        gross_paise: int,
        commission_bps: int,
        shipping_charge_paise: int,
        discount_paise: int = 0,
        tax_paise: int = 0,
        shipping_payer: str = "BRAND",
        approved_adjustment_paise: int = 0,
        adjustment_type: Optional[str] = None,
    ) -> None:
        if adjustment_type is not None and adjustment_type not in ALLOWED_SETTLEMENT_ADJUSTMENT_TYPES:
            raise ReportFrameworkError("Unsupported settlement adjustment type")
        snap_payload = json.dumps(
            {
                "partner_id": partner_id,
                "sub_order_id": sub_order_id,
                "gross_paise": gross_paise,
                "commission_bps": commission_bps,
                "shipping_charge_paise": shipping_charge_paise,
                "approved_adjustment_paise": approved_adjustment_paise,
                "adjustment_type": adjustment_type,
            },
            sort_keys=True,
        )
        snap_hash = hashlib.sha256(snap_payload.encode()).hexdigest()
        with self._db() as c:
            c.execute(
                """INSERT OR REPLACE INTO suborder_commercial_snapshots(
                    partner_id, sub_order_id, gross_paise, discount_paise, tax_paise, commission_bps,
                    shipping_charge_paise, shipping_payer, approved_adjustment_paise, adjustment_type, snapshot_hash
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)""",
                (
                    partner_id,
                    sub_order_id,
                    gross_paise,
                    discount_paise,
                    tax_paise,
                    commission_bps,
                    shipping_charge_paise,
                    shipping_payer,
                    approved_adjustment_paise,
                    adjustment_type,
                    snap_hash,
                ),
            )

    def seed_package(
        self,
        partner_id: str,
        package_id: str,
        *,
        status: str = "CREATED",
        awb: Optional[str] = None,
        facility_id: Optional[str] = None,
        account_id: Optional[str] = None,
        direction: str = "FORWARD",
        label_storage_key: Optional[str] = None,
        label_sha256: Optional[str] = None,
        label_ready: bool = False,
        last_source_ts: Optional[str] = None,
    ) -> None:
        if label_ready and (not awb or not label_storage_key or not label_sha256):
            raise ReportFrameworkError("label_ready requires awb, label_storage_key, and label_sha256")
        with self._db() as c:
            c.execute(
                """INSERT OR REPLACE INTO manual_package_states(
                    partner_id, package_id, facility_id, account_id, direction, awb, awb_assigned,
                    courier_name, label_storage_key, label_sha256, label_ready, rebind_approved_awb,
                    rebind_approved_by, status, last_source_ts, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, NULL, ?, ?, ?, NULL, NULL, ?, ?, ?)""",
                (
                    partner_id,
                    package_id,
                    facility_id,
                    account_id,
                    direction,
                    awb,
                    1 if awb else 0,
                    label_storage_key,
                    label_sha256,
                    int(label_ready),
                    status,
                    last_source_ts,
                    time.time(),
                ),
            )

    def approve_awb_rebind(
        self,
        partner_id: str,
        facility_id: str,
        package_id: str,
        new_awb: str,
        *,
        requested_by: str,
        approved_by: str,
        principal: Optional[ReportActorPrincipal] = None,
    ) -> None:
        _authorize_principal(principal, approved_by, partner_id, facility_id, "AWB_SHIPMENT_IMPORT")
        if not requested_by.strip() or not approved_by.strip() or requested_by == approved_by:
            raise ReportFrameworkError("AWB rebind requires independent approver != requester")
        if not _SAFE_REF_RE.fullmatch(new_awb) or _is_formula_payload(new_awb):
            raise ReportFrameworkError("Invalid new_awb")
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            pkg = c.execute(
                "SELECT * FROM manual_package_states WHERE partner_id=? AND package_id=?",
                (partner_id, package_id),
            ).fetchone()
            if not pkg:
                raise ReportFrameworkError("Package not found")
            if pkg["facility_id"] is not None and pkg["facility_id"] != facility_id:
                raise ReportFrameworkError("Facility scope mismatch")
            if pkg["status"] not in {"CREATED", "PACKED", "LABEL_READY", "EXCEPTION"}:
                raise ReportFrameworkError("Cannot approve AWB rebind in state " + pkg["status"])
            c.execute(
                "UPDATE manual_package_states SET rebind_approved_awb=?, rebind_approved_by=?, updated_at=? WHERE partner_id=? AND package_id=?",
                (new_awb, approved_by, time.time(), partner_id, package_id),
            )

    def publish_package_label(
        self,
        partner_id: str,
        facility_id: str,
        package_id: str,
        *,
        awb: str,
        storage_key: str,
        pdf_bytes: bytes,
    ) -> str:
        """Promote a package to LABEL_READY only after verified PDF bytes and SHA-256 (RV-13)."""
        if not isinstance(pdf_bytes, bytes) or not pdf_bytes.startswith(b"%PDF-") or len(pdf_bytes) > 5 * 1024 * 1024:
            raise ReportFrameworkError("Valid PDF bytes required for label readiness")
        if not storage_key or not storage_key.strip():
            raise ReportFrameworkError("storage_key required")
        digest = hashlib.sha256(pdf_bytes).hexdigest()
        now = time.time()
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            pkg = c.execute(
                "SELECT * FROM manual_package_states WHERE partner_id=? AND package_id=?",
                (partner_id, package_id),
            ).fetchone()
            if not pkg or pkg["awb"] != awb:
                raise ReportFrameworkError("Package AWB mismatch for label publish")
            if pkg["facility_id"] is not None and pkg["facility_id"] != facility_id:
                raise ReportFrameworkError("Facility scope mismatch for label publish")
            if pkg["status"] not in {"CREATED", "PACKED", "LABEL_READY"}:
                raise ReportFrameworkError("Cannot publish label in state " + pkg["status"])
            c.execute(
                "UPDATE manual_package_states SET label_storage_key=?, label_sha256=?, label_ready=1, status='LABEL_READY', updated_at=? WHERE partner_id=? AND package_id=?",
                (storage_key.strip(), digest, now, partner_id, package_id),
            )
        return digest

    def export_orders_csv(
        self,
        partner_id: str,
        facility_id: str,
        orders: List[dict],
        *,
        actor_id: str,
        principal: Optional[ReportActorPrincipal] = None,
        reject_duplicate: bool = False,
    ) -> Tuple[str, str]:
        """Generate privacy-minimized order CSV; exported orders stay EXPORTED_AWAITING_ACK."""
        _authorize_principal(principal, actor_id, partner_id, facility_id, "ORDER_REPORT_EXPORT")
        if not orders or len(orders) > MAX_REPORT_ROWS:
            raise ReportFrameworkError("Order export requires 1 to 10,000 rows")
        buf = io.StringIO()
        cols = WORKFLOW_TEMPLATES["ORDER_REPORT_EXPORT"]["columns"]
        writer = csv.DictWriter(buf, fieldnames=cols, extrasaction="ignore")
        writer.writeheader()
        now = time.time()
        clean_rows: List[dict] = []
        for row in orders:
            clean = {
                "sub_order_id": _sanitize_export_cell(row["sub_order_id"]),
                "sku_id": _sanitize_export_cell(row["sku_id"]),
                "quantity": int(row["quantity"]),
                "city": _sanitize_export_cell(row["city"]),
                "state": _sanitize_export_cell(row["state"]),
                "pincode": _sanitize_export_cell(row["pincode"]),
                "payment_type": _sanitize_export_cell(row["payment_type"]),
            }
            writer.writerow(clean)
            clean_rows.append(clean)
        csv_text = buf.getvalue()
        sha = hashlib.sha256(csv_text.encode()).hexdigest()

        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            dup = c.execute(
                "SELECT batch_id, raw_csv FROM report_batches WHERE partner_id=? AND facility_id=? AND workflow_type='ORDER_REPORT_EXPORT' AND direction='EXPORT' AND file_sha256=?",
                (partner_id, facility_id, sha),
            ).fetchone()
            if dup:
                if reject_duplicate:
                    raise ReportFrameworkError("Duplicate export replay rejected: " + dup["batch_id"])
                return dup["batch_id"], dup["raw_csv"]
            for row in orders:
                c.execute(
                    "INSERT OR IGNORE INTO partner_suborder_acks(partner_id, sub_order_id, facility_id, partner_order_ref, state, last_source_ts, updated_at) VALUES (?, ?, ?, NULL, 'EXPORTED_AWAITING_ACK', NULL, ?)",
                    (partner_id, str(row["sub_order_id"]), facility_id, now),
                )
            batch_id = uuid.uuid4().hex
            c.execute(
                """INSERT INTO report_batches(
                    batch_id, partner_id, facility_id, workflow_type, direction, template_version,
                    file_sha256, status, total_rows, valid_rows, failed_rows, created_by, raw_csv, retention_expires_at, created_at, applied_at
                ) VALUES (?, ?, ?, 'ORDER_REPORT_EXPORT', 'EXPORT', '1.0', ?, 'APPLIED', ?, ?, 0, ?, ?, ?, ?, ?)""",
                (batch_id, partner_id, facility_id, sha, len(clean_rows), len(clean_rows), actor_id, csv_text, now + self.retention_seconds, now, now),
            )
            c.execute(
                "INSERT INTO manual_audit_log(batch_id, partner_id, actor_id, action, detail, created_at) VALUES (?, ?, ?, 'EXPORT', 'Order report exported', ?)",
                (batch_id, partner_id, actor_id, now),
            )
        return batch_id, csv_text

    def export_inventory_csv(
        self,
        partner_id: str,
        facility_id: str,
        snapshots: List[dict],
        *,
        actor_id: str,
        principal: Optional[ReportActorPrincipal] = None,
        reject_duplicate: bool = False,
    ) -> Tuple[str, str]:
        """Generate EXTERNAL_INVENTORY_EXPORT CSV (RV-23)."""
        _authorize_principal(principal, actor_id, partner_id, facility_id, "EXTERNAL_INVENTORY_EXPORT")
        if not snapshots or len(snapshots) > MAX_REPORT_ROWS:
            raise ReportFrameworkError("Inventory export requires 1 to 10,000 rows")
        buf = io.StringIO()
        cols = WORKFLOW_TEMPLATES["EXTERNAL_INVENTORY_EXPORT"]["columns"]
        writer = csv.DictWriter(buf, fieldnames=cols, extrasaction="ignore")
        writer.writeheader()
        for row in snapshots:
            writer.writerow(
                {
                    "sku_id": _sanitize_export_cell(row["sku_id"]),
                    "facility_id": _sanitize_export_cell(row.get("facility_id", facility_id)),
                    "on_hand": int(row["on_hand"]),
                    "reserved": int(row["reserved"]),
                    "atp": int(row["atp"]),
                }
            )
        csv_text = buf.getvalue()
        sha = hashlib.sha256(csv_text.encode()).hexdigest()
        now = time.time()
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            dup = c.execute(
                "SELECT batch_id, raw_csv FROM report_batches WHERE partner_id=? AND facility_id=? AND workflow_type='EXTERNAL_INVENTORY_EXPORT' AND direction='EXPORT' AND file_sha256=?",
                (partner_id, facility_id, sha),
            ).fetchone()
            if dup:
                if reject_duplicate:
                    raise ReportFrameworkError("Duplicate inventory export replay rejected: " + dup["batch_id"])
                return dup["batch_id"], dup["raw_csv"]
            batch_id = uuid.uuid4().hex
            c.execute(
                """INSERT INTO report_batches(
                    batch_id, partner_id, facility_id, workflow_type, direction, template_version,
                    file_sha256, status, total_rows, valid_rows, failed_rows, created_by, raw_csv, retention_expires_at, created_at, applied_at
                ) VALUES (?, ?, ?, 'EXTERNAL_INVENTORY_EXPORT', 'EXPORT', '1.0', ?, 'APPLIED', ?, ?, 0, ?, ?, ?, ?, ?)""",
                (batch_id, partner_id, facility_id, sha, len(snapshots), len(snapshots), actor_id, csv_text, now + self.retention_seconds, now, now),
            )
            c.execute(
                "INSERT INTO manual_audit_log(batch_id, partner_id, actor_id, action, detail, created_at) VALUES (?, ?, ?, 'EXPORT_INVENTORY', 'External inventory exported', ?)",
                (batch_id, partner_id, actor_id, now),
            )
        return batch_id, csv_text

    def record_portal_submission_evidence(
        self,
        partner_id: str,
        facility_id: str,
        export_batch_id: str,
        *,
        portal_submission_ref: str,
        evidence_sha256: str,
        actor_id: str,
        principal: Optional[ReportActorPrincipal] = None,
    ) -> dict:
        """Record partner portal upload acknowledgement/evidence for PARTNER_PORTAL_UPLOAD (RV-23)."""
        _authorize_principal(principal, actor_id, partner_id, facility_id, "PARTNER_PORTAL_UPLOAD")
        if not _SAFE_REF_RE.fullmatch(portal_submission_ref) or _is_formula_payload(portal_submission_ref):
            raise ReportFrameworkError("Invalid portal_submission_ref")
        if not re.fullmatch(r"[0-9a-f]{64}", evidence_sha256):
            raise ReportFrameworkError("64-hex evidence_sha256 required")
        now = time.time()
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            batch = c.execute(
                "SELECT * FROM report_batches WHERE batch_id=? AND partner_id=? AND facility_id=? AND workflow_type='ORDER_REPORT_EXPORT'",
                (export_batch_id, partner_id, facility_id),
            ).fetchone()
            if not batch:
                raise ReportFrameworkError("Matching ORDER_REPORT_EXPORT batch not found")
            existing = c.execute(
                "SELECT * FROM portal_submission_evidence WHERE export_batch_id=?",
                (export_batch_id,),
            ).fetchone()
            if existing:
                if existing["portal_submission_ref"] == portal_submission_ref and existing["evidence_sha256"] == evidence_sha256:
                    return {"evidence_id": existing["id"], "replayed": True}
                raise ReportFrameworkError("Conflicting portal submission evidence already recorded")
            ev_id = uuid.uuid4().hex
            c.execute(
                """INSERT INTO portal_submission_evidence(
                    id, export_batch_id, partner_id, facility_id, portal_submission_ref, evidence_sha256, submitted_by, submitted_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)""",
                (ev_id, export_batch_id, partner_id, facility_id, portal_submission_ref, evidence_sha256, actor_id, now),
            )
            c.execute(
                "INSERT INTO manual_audit_log(batch_id, partner_id, actor_id, action, detail, created_at) VALUES (?, ?, ?, 'PORTAL_UPLOAD_ACK', ?, ?)",
                (export_batch_id, partner_id, actor_id, portal_submission_ref, now),
            )
            return {"evidence_id": ev_id, "replayed": False}

    def preview_import(
        self,
        partner_id: str,
        facility_id: str,
        workflow_type: str,
        template_version: str,
        csv_text: str,
        *,
        actor_id: str,
        principal: Optional[ReportActorPrincipal] = None,
    ) -> PreviewResult:
        _authorize_principal(principal, actor_id, partner_id, facility_id, workflow_type)
        spec = WORKFLOW_TEMPLATES.get(workflow_type)
        if not spec or spec["direction"] != "IMPORT":
            raise ReportFrameworkError("Unsupported import workflow")
        if spec["version"] != template_version:
            raise ReportFrameworkError("Template version mismatch")
        if not csv_text or len(csv_text.encode()) > MAX_REPORT_BYTES:
            raise ReportFrameworkError("Empty or oversized report")

        reader = csv.DictReader(io.StringIO(csv_text))
        if not reader.fieldnames or tuple(reader.fieldnames) != spec["columns"]:
            raise ReportFrameworkError("CSV header mismatch; expected " + ",".join(spec["columns"]))

        rows = list(reader)
        if not rows:
            raise ReportFrameworkError("Report contains no data rows")
        if len(rows) > MAX_REPORT_ROWS:
            raise ReportFrameworkError(f"Report exceeds maximum row limit ({MAX_REPORT_ROWS})")

        sha = hashlib.sha256(csv_text.encode()).hexdigest()
        now = time.time()
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            dup_batch = c.execute(
                "SELECT batch_id FROM report_batches WHERE partner_id=? AND facility_id=? AND workflow_type=? AND direction='IMPORT' AND file_sha256=?",
                (partner_id, facility_id, workflow_type, sha),
            ).fetchone()
            if dup_batch:
                raise ReportFrameworkError("Duplicate report checksum already submitted: " + dup_batch["batch_id"])

            errors: List[dict] = []
            seen_keys = set()
            seen_secondary = set()
            valid = 0
            stale = 0
            dups = 0
            for idx, row in enumerate(rows, start=2):
                err = self._validate_row(
                    c, partner_id, facility_id, workflow_type, row, seen_keys, seen_secondary
                )
                if err:
                    code, msg = err
                    if code == "STALE_DATA":
                        stale += 1
                    elif code in {"DUPLICATE_ROW", "DUPLICATE_AWB", "DUPLICATE_PARTNER_REF"}:
                        dups += 1
                    errors.append({"row": idx, "code": code, "message": msg})
                else:
                    valid += 1

            batch_id = uuid.uuid4().hex
            status = "PENDING_APPROVAL" if spec["requires_maker_checker"] else "PREVIEWED"
            c.execute(
                """INSERT INTO report_batches(
                    batch_id, partner_id, facility_id, workflow_type, direction, template_version,
                    file_sha256, status, total_rows, valid_rows, failed_rows, created_by, raw_csv, retention_expires_at, created_at
                ) VALUES (?, ?, ?, ?, 'IMPORT', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)""",
                (
                    batch_id,
                    partner_id,
                    facility_id,
                    workflow_type,
                    template_version,
                    sha,
                    status,
                    len(rows),
                    valid,
                    len(errors),
                    actor_id,
                    csv_text,
                    now + self.retention_seconds,
                    now,
                ),
            )
            for e in errors:
                c.execute(
                    "INSERT INTO manual_exceptions(batch_id, partner_id, row_number, error_code, detail, phase, created_at) VALUES (?, ?, ?, ?, ?, 'PREVIEW', ?)",
                    (batch_id, partner_id, e["row"], e["code"], e["message"], now),
                )
            c.execute(
                "INSERT INTO manual_audit_log(batch_id, partner_id, actor_id, action, detail, created_at) VALUES (?, ?, ?, 'PREVIEW', ?, ?)",
                (batch_id, partner_id, actor_id, f"valid={valid} failed={len(errors)}", now),
            )

        return PreviewResult(
            batch_id=batch_id,
            checksum=sha,
            total_rows=len(rows),
            valid_rows=valid,
            failed_rows=len(errors),
            stale_rows=stale,
            duplicate_rows=dups,
            row_errors=tuple(errors),
            requires_maker_checker=spec["requires_maker_checker"],
        )

    def _validate_row(
        self,
        c: sqlite3.Connection,
        partner_id: str,
        facility_id: str,
        workflow_type: str,
        row: dict,
        seen_keys: set,
        seen_secondary: Optional[set] = None,
    ) -> Optional[Tuple[str, str]]:
        if None in row or any(v is None or not str(v).strip() for v in row.values()):
            return ("MISSING_FIELD", "Empty or malformed column value")
        for k, v in row.items():
            if _is_formula_payload(str(v).strip()):
                return ("CSV_FORMULA_INJECTION", f"Unsafe formula prefix in column {k}")

        secondary = seen_secondary if seen_secondary is not None else set()

        if workflow_type == "ORDER_ACK_IMPORT":
            key = row["sub_order_id"].strip()
            ref = row["partner_order_ref"].strip()
            if key in seen_keys:
                return ("DUPLICATE_ROW", "Duplicate sub_order_id in batch")
            seen_keys.add(key)
            if not _SAFE_REF_RE.fullmatch(ref):
                return ("INVALID_VALUE", "Invalid partner_order_ref")
            if ref in secondary:
                return ("DUPLICATE_PARTNER_REF", "Duplicate partner_order_ref in batch")
            secondary.add(ref)
            acc = row["accepted"].strip().lower()
            if acc not in {"true", "false"}:
                return ("INVALID_VALUE", "accepted must be true or false")
            ts = parse_timestamp(row["source_timestamp"])
            if not ts:
                return ("INVALID_TIMESTAMP", "Valid ISO timestamp required")
            ack = c.execute(
                "SELECT facility_id, partner_order_ref, state, last_source_ts FROM partner_suborder_acks WHERE partner_id=? AND sub_order_id=?",
                (partner_id, key),
            ).fetchone()
            if not ack:
                return ("UNKNOWN_ORDER", "Unknown sub_order_id for partner")
            if ack["facility_id"] is not None and ack["facility_id"] != facility_id:
                return ("FACILITY_SCOPE_MISMATCH", "Sub-order belongs to another facility")
            if ack["state"] not in {"EXPORTED_AWAITING_ACK", "ACCEPTED", "REJECTED"}:
                return ("INVALID_STATE", "Sub-order not in export/ack state")
            ref_owner = c.execute(
                "SELECT sub_order_id FROM partner_suborder_acks WHERE partner_id=? AND partner_order_ref=? AND sub_order_id<>?",
                (partner_id, ref, key),
            ).fetchone()
            if ref_owner:
                return ("DUPLICATE_PARTNER_REF", "partner_order_ref already bound to another sub-order")
            new_state = "ACCEPTED" if acc == "true" else "REJECTED"
            last_ts = parse_timestamp(ack["last_source_ts"])
            if last_ts is not None:
                if ts < last_ts:
                    return ("STALE_DATA", "Order ACK timestamp older than existing ACK")
                if ts == last_ts and (ack["state"] != new_state or ack["partner_order_ref"] != ref):
                    return ("CONFLICT_DATA", "Same-timestamp conflicting order ACK")
            if ack["state"] == "ACCEPTED" and (new_state != "ACCEPTED" or (ack["partner_order_ref"] and ack["partner_order_ref"] != ref)):
                return ("CONFLICT_DATA", "Accepted order cannot be overwritten with rejected or different partner_order_ref")

        elif workflow_type == "INVENTORY_SNAPSHOT_IMPORT":
            sku = row["sku_id"].strip()
            if sku in seen_keys:
                return ("DUPLICATE_ROW", "Duplicate SKU in batch")
            seen_keys.add(sku)
            try:
                qty = int(row["quantity"])
                if qty < 0:
                    raise ValueError()
            except ValueError:
                return ("INVALID_QUANTITY", "Quantity must be non-negative integer")
            ts = parse_timestamp(row["source_timestamp"])
            if not ts:
                return ("INVALID_TIMESTAMP", "Valid ISO timestamp required")
            cur = c.execute(
                "SELECT quantity, observed_at FROM manual_inventory_watermarks WHERE partner_id=? AND facility_id=? AND sku_id=?",
                (partner_id, facility_id, sku),
            ).fetchone()
            if cur:
                dec = reconcile_inventory_observation(
                    current_quantity=cur["quantity"],
                    last_observed_at=cur["observed_at"],
                    observed_quantity=qty,
                    observed_at=ts.timestamp(),
                )
                if dec.outcome == "STALE_IGNORED":
                    return ("STALE_DATA", dec.reason)
                if dec.outcome == "CONFLICT_REVIEW":
                    return ("CONFLICT_DATA", dec.reason)

        elif workflow_type == "AWB_SHIPMENT_IMPORT":
            pid = row["package_id"].strip()
            awb = row["awb"].strip()
            if pid in seen_keys:
                return ("DUPLICATE_ROW", "Duplicate package_id in batch")
            seen_keys.add(pid)
            if not _SAFE_REF_RE.fullmatch(awb):
                return ("INVALID_VALUE", "Invalid AWB format")
            if awb in secondary:
                return ("DUPLICATE_AWB", "Duplicate AWB in batch")
            secondary.add(awb)
            ts = parse_timestamp(row["source_timestamp"])
            if not ts:
                return ("INVALID_TIMESTAMP", "Valid ISO timestamp required")
            pkg = c.execute(
                "SELECT facility_id, awb, status, last_source_ts, rebind_approved_awb, rebind_approved_by FROM manual_package_states WHERE partner_id=? AND package_id=?",
                (partner_id, pid),
            ).fetchone()
            if not pkg:
                return ("UNKNOWN_PACKAGE", "Unknown package_id for partner")
            if pkg["facility_id"] is not None and pkg["facility_id"] != facility_id:
                return ("FACILITY_SCOPE_MISMATCH", "Package belongs to a different facility")
            cur_status = PackageFulfilmentStatus(pkg["status"])
            if cur_status in TERMINAL_PACKAGE_STATES:
                return ("TERMINAL_STATE_IMMUTABLE", "Cannot bind or alter AWB on terminal package state " + cur_status.value)
            if pkg["status"] not in {"CREATED", "PACKED", "LABEL_READY", "EXCEPTION"}:
                return ("INVALID_STATE", "Cannot assign AWB in state " + pkg["status"])
            last_ts = parse_timestamp(pkg["last_source_ts"])
            if last_ts is not None and ts < last_ts:
                return ("STALE_DATA", "AWB import timestamp older than package watermark")
            dup_awb = c.execute(
                "SELECT package_id FROM manual_package_states WHERE partner_id=? AND awb=? AND package_id<>?",
                (partner_id, awb, pid),
            ).fetchone()
            if dup_awb:
                return ("DUPLICATE_AWB", "AWB already assigned to another package")
            if pkg["awb"] is not None and pkg["awb"] != awb:
                if pkg["rebind_approved_awb"] != awb or not pkg["rebind_approved_by"]:
                    return ("AWB_IMMUTABLE", "Existing AWB cannot be replaced without explicit approved rebind")

        elif workflow_type == "SHIPPING_DELIVERY_STATUS_IMPORT":
            pid = row["package_id"].strip()
            awb = row["awb"].strip()
            key = (pid, row["normalized_status"].strip(), row["source_timestamp"].strip())
            if key in seen_keys:
                return ("DUPLICATE_ROW", "Duplicate status row")
            seen_keys.add(key)
            ts = parse_timestamp(row["source_timestamp"])
            if not ts:
                return ("INVALID_TIMESTAMP", "Valid ISO timestamp required")
            pkg = c.execute(
                "SELECT facility_id, awb, direction, status, last_source_ts FROM manual_package_states WHERE partner_id=? AND package_id=?",
                (partner_id, pid),
            ).fetchone()
            if not pkg:
                return ("UNKNOWN_PACKAGE", "Unknown package_id for partner")
            if pkg["facility_id"] is not None and pkg["facility_id"] != facility_id:
                return ("FACILITY_SCOPE_MISMATCH", "Package belongs to a different facility")
            if not pkg["awb"] or pkg["awb"] != awb:
                return ("AWB_MISMATCH", "Tracking row AWB does not match mapped package AWB")
            dec = reconcile_shiprocket_tracking(
                current_status=PackageFulfilmentStatus(pkg["status"]),
                last_source_ts=parse_timestamp(pkg["last_source_ts"]),
                normalized_status=row["normalized_status"].strip(),
                source_timestamp_raw=row["source_timestamp"].strip(),
                direction=pkg["direction"] or "FORWARD",
            )
            if dec.outcome == "STALE_IGNORED":
                return ("STALE_DATA", dec.reason)
            if dec.outcome == "CONFLICT_REVIEW":
                return ("CONFLICT_DATA", dec.reason)
            if dec.outcome == "MANUAL_REVIEW":
                return ("INVALID_TRANSITION", dec.reason)

        elif workflow_type == "CANCEL_NDR_RTO_RETURN_IMPORT":
            pid = row["package_id"].strip()
            evt = row["event_type"].strip().upper()
            reason = row["reason"].strip()
            key = (pid, evt, row["source_timestamp"].strip())
            if key in seen_keys:
                return ("DUPLICATE_ROW", "Duplicate after-sales event row")
            seen_keys.add(key)
            if evt not in ALLOWED_AFTER_SALES_EVENTS:
                return ("INVALID_EVENT_TYPE", "Unsupported after-sales event_type: " + evt)
            if len(reason) > 500:
                return ("INVALID_VALUE", "Reason exceeds 500 chars")
            ts = parse_timestamp(row["source_timestamp"])
            if not ts:
                return ("INVALID_TIMESTAMP", "Valid ISO timestamp required")
            pkg = c.execute(
                "SELECT facility_id, direction, status, last_source_ts FROM manual_package_states WHERE partner_id=? AND package_id=?",
                (partner_id, pid),
            ).fetchone()
            if not pkg:
                return ("UNKNOWN_PACKAGE", "Unknown package_id for partner")
            if pkg["facility_id"] is not None and pkg["facility_id"] != facility_id:
                return ("FACILITY_SCOPE_MISMATCH", "Package belongs to a different facility")
            last_ts = parse_timestamp(pkg["last_source_ts"])
            if last_ts is not None and ts < last_ts:
                return ("STALE_DATA", "After-sales event timestamp older than package watermark")
            st = pkg["status"]
            if evt == "CANCEL" and st in {"PICKED_UP", "IN_TRANSIT", "OUT_FOR_DELIVERY", "DELIVERED", "RTO_DELIVERED", "LOST", "DAMAGED", "CANCELLED"}:
                return ("INVALID_STATE", "Cannot apply CANCEL in state " + st)
            if evt == "NDR" and st not in {"PICKED_UP", "IN_TRANSIT", "OUT_FOR_DELIVERY", "NDR", "EXCEPTION"}:
                return ("INVALID_STATE", "Cannot apply NDR in state " + st)
            if evt == "RTO" and st not in {"PICKED_UP", "IN_TRANSIT", "OUT_FOR_DELIVERY", "NDR", "RTO_INITIATED", "RTO_IN_TRANSIT", "EXCEPTION"}:
                return ("INVALID_STATE", "Cannot apply RTO in state " + st)
            if evt == "RETURN" and st != "DELIVERED" and pkg["direction"] != "REVERSE":
                return ("INVALID_STATE", "RETURN requires DELIVERED forward or REVERSE package")

        elif workflow_type == "BILLING_SETTLEMENT_IMPORT":
            sid = row["sub_order_id"].strip()
            if sid in seen_keys:
                return ("DUPLICATE_ROW", "Duplicate settlement sub_order_id")
            seen_keys.add(sid)
            ack = c.execute(
                "SELECT facility_id, state FROM partner_suborder_acks WHERE partner_id=? AND sub_order_id=?",
                (partner_id, sid),
            ).fetchone()
            if not ack:
                return ("UNKNOWN_ORDER", "Unknown sub_order_id for partner")
            if ack["facility_id"] is not None and ack["facility_id"] != facility_id:
                return ("FACILITY_SCOPE_MISMATCH", "Sub-order belongs to another facility")
            try:
                gross = int(row["gross_paise"])
                ship = int(row["shipping_charge_paise"])
                comm = int(row["commission_paise"])
                net = int(row["net_payable_paise"])
            except ValueError:
                return ("INVALID_MONEY", "Integer paise required")
            if gross < 0 or ship < 0 or comm < 0 or net < 0 or net > gross:
                return ("SETTLEMENT_MISMATCH", "Invalid negative or over-gross settlement amounts")
            snap = c.execute(
                "SELECT * FROM suborder_commercial_snapshots WHERE partner_id=? AND sub_order_id=?",
                (partner_id, sid),
            ).fetchone()
            adj = 0
            if snap:
                expected_comm = (snap["gross_paise"] * snap["commission_bps"] + 5000) // 10000
                if gross != snap["gross_paise"] or comm != expected_comm or ship != snap["shipping_charge_paise"]:
                    return ("POLICY_SNAPSHOT_MISMATCH", "Settlement figures deviate from snapshotted commercial policy")
                adj = snap["approved_adjustment_paise"]
            if net != gross - ship - comm + adj:
                return ("SETTLEMENT_MISMATCH", "Net payable fails settlement arithmetic against policy and approved adjustments")
        return None

    def commit_import(
        self,
        batch_id: str,
        *,
        actor_id: str,
        principal: Optional[ReportActorPrincipal] = None,
    ) -> dict:
        now = time.time()
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            batch = c.execute("SELECT * FROM report_batches WHERE batch_id=?", (batch_id,)).fetchone()
            if not batch:
                raise ReportFrameworkError("Batch not found")
            _authorize_principal(principal, actor_id, batch["partner_id"], batch["facility_id"], batch["workflow_type"])
            if batch["status"] in {"APPLIED", "PARTIAL_APPLIED", "REJECTED", "FAILED"}:
                return {"batch_id": batch_id, "status": batch["status"], "replayed": True}
            spec = WORKFLOW_TEMPLATES[batch["workflow_type"]]
            if spec["requires_maker_checker"] and actor_id == batch["created_by"]:
                raise ReportFrameworkError("Maker/checker violation: creator cannot approve own batch")

            rows = list(csv.DictReader(io.StringIO(batch["raw_csv"])))
            seen = set()
            seen_secondary = set()
            applied = 0
            failed = 0
            commit_errors: List[dict] = []
            for idx, row in enumerate(rows, start=2):
                err = self._validate_row(
                    c, batch["partner_id"], batch["facility_id"], batch["workflow_type"], row, seen, seen_secondary
                )
                if err:
                    failed += 1
                    code, msg = err
                    commit_errors.append({"row": idx, "code": code, "message": msg})
                    c.execute(
                        "INSERT INTO manual_exceptions(batch_id, partner_id, row_number, error_code, detail, phase, created_at) VALUES (?, ?, ?, ?, ?, 'COMMIT', ?)",
                        (batch_id, batch["partner_id"], idx, code, msg, now),
                    )
                    continue
                wf = batch["workflow_type"]
                if wf == "ORDER_ACK_IMPORT":
                    state = "ACCEPTED" if row["accepted"].strip().lower() == "true" else "REJECTED"
                    ts = parse_timestamp(row["source_timestamp"])
                    c.execute(
                        "UPDATE partner_suborder_acks SET partner_order_ref=?, state=?, last_source_ts=?, updated_at=? WHERE partner_id=? AND sub_order_id=?",
                        (row["partner_order_ref"].strip(), state, ts.isoformat(), now, batch["partner_id"], row["sub_order_id"].strip()),
                    )
                elif wf == "INVENTORY_SNAPSHOT_IMPORT":
                    ts = parse_timestamp(row["source_timestamp"])
                    c.execute(
                        "INSERT OR REPLACE INTO manual_inventory_watermarks VALUES (?, ?, ?, ?, ?)",
                        (batch["partner_id"], batch["facility_id"], row["sku_id"].strip(), int(row["quantity"]), ts.timestamp()),
                    )
                elif wf == "AWB_SHIPMENT_IMPORT":
                    ts = parse_timestamp(row["source_timestamp"])
                    new_awb = row["awb"].strip()
                    pkg_row = c.execute(
                        "SELECT awb FROM manual_package_states WHERE partner_id=? AND package_id=?",
                        (batch["partner_id"], row["package_id"].strip()),
                    ).fetchone()
                    is_rebind = pkg_row["awb"] is not None and pkg_row["awb"] != new_awb
                    if is_rebind:
                        c.execute(
                            """UPDATE manual_package_states
                               SET awb=?, awb_assigned=1, courier_name=?, label_storage_key=NULL,
                                   label_sha256=NULL, label_ready=0, rebind_approved_awb=NULL,
                                   rebind_approved_by=NULL, last_source_ts=?, updated_at=?
                               WHERE partner_id=? AND package_id=?""",
                            (new_awb, row["courier_name"].strip(), ts.isoformat(), now, batch["partner_id"], row["package_id"].strip()),
                        )
                    else:
                        # AWB assignment does NOT mark label_ready (requires verified PDF + SHA-256) (RV-13).
                        c.execute(
                            """UPDATE manual_package_states
                               SET awb=?, awb_assigned=1, courier_name=?, last_source_ts=?, updated_at=?
                               WHERE partner_id=? AND package_id=?""",
                            (new_awb, row["courier_name"].strip(), ts.isoformat(), now, batch["partner_id"], row["package_id"].strip()),
                        )
                elif wf == "SHIPPING_DELIVERY_STATUS_IMPORT":
                    pkg = c.execute(
                        "SELECT direction, status, last_source_ts FROM manual_package_states WHERE partner_id=? AND package_id=?",
                        (batch["partner_id"], row["package_id"].strip()),
                    ).fetchone()
                    dec = reconcile_shiprocket_tracking(
                        current_status=PackageFulfilmentStatus(pkg["status"]),
                        last_source_ts=parse_timestamp(pkg["last_source_ts"]),
                        normalized_status=row["normalized_status"].strip(),
                        source_timestamp_raw=row["source_timestamp"].strip(),
                        direction=pkg["direction"] or "FORWARD",
                    )
                    ts_str = dec.effective_source_ts.isoformat() if dec.effective_source_ts else pkg["last_source_ts"]
                    if dec.outcome == "APPLIED":
                        c.execute(
                            "UPDATE manual_package_states SET status=?, last_source_ts=?, updated_at=? WHERE partner_id=? AND package_id=?",
                            (dec.new_status.value, ts_str, now, batch["partner_id"], row["package_id"].strip()),
                        )
                    elif dec.outcome == "UNCHANGED" and ts_str != pkg["last_source_ts"]:
                        # RV-14: Persist advanced watermark even when normalized_status is unchanged.
                        c.execute(
                            "UPDATE manual_package_states SET last_source_ts=?, updated_at=? WHERE partner_id=? AND package_id=?",
                            (ts_str, now, batch["partner_id"], row["package_id"].strip()),
                        )
                elif wf == "CANCEL_NDR_RTO_RETURN_IMPORT":
                    evt = row["event_type"].strip().upper()
                    ts = parse_timestamp(row["source_timestamp"])
                    c.execute(
                        """INSERT INTO manual_after_sales_evidence(
                            id, batch_id, partner_id, facility_id, package_id, event_type, reason,
                            source_timestamp, review_status, requires_support, requires_finance,
                            refund_triggered, reward_adjusted, wallet_debited, created_at
                        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'PENDING_REVIEW', 1, ?, 0, 0, 0, ?)""",
                        (
                            uuid.uuid4().hex,
                            batch_id,
                            batch["partner_id"],
                            batch["facility_id"],
                            row["package_id"].strip(),
                            evt,
                            row["reason"].strip(),
                            ts.isoformat(),
                            1 if evt in {"CANCEL", "RTO", "RETURN"} else 0,
                            now,
                        ),
                    )
                elif wf == "BILLING_SETTLEMENT_IMPORT":
                    sid = row["sub_order_id"].strip()
                    snap = c.execute(
                        "SELECT approved_adjustment_paise FROM suborder_commercial_snapshots WHERE partner_id=? AND sub_order_id=?",
                        (batch["partner_id"], sid),
                    ).fetchone()
                    adj = snap["approved_adjustment_paise"] if snap else 0
                    c.execute(
                        """INSERT OR REPLACE INTO manual_settlement_records(
                            id, batch_id, partner_id, facility_id, sub_order_id, gross_paise,
                            shipping_charge_paise, commission_paise, approved_adjustment_paise, net_payable_paise,
                            review_status, payout_triggered, refund_triggered, wallet_debited, created_at
                        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'RECONCILED_PENDING_PAYOUT', 0, 0, 0, ?)""",
                        (
                            uuid.uuid4().hex,
                            batch_id,
                            batch["partner_id"],
                            batch["facility_id"],
                            sid,
                            int(row["gross_paise"]),
                            int(row["shipping_charge_paise"]),
                            int(row["commission_paise"]),
                            adj,
                            int(row["net_payable_paise"]),
                            now,
                        ),
                    )
                applied += 1

            if applied == 0:
                final_status = "REJECTED"
            elif failed == 0:
                final_status = "APPLIED"
            else:
                final_status = "PARTIAL_APPLIED"

            c.execute(
                "UPDATE report_batches SET status=?, approved_by=?, applied_at=? WHERE batch_id=?",
                (final_status, actor_id, now, batch_id),
            )
            c.execute(
                "INSERT INTO manual_audit_log(batch_id, partner_id, actor_id, action, detail, created_at) VALUES (?, ?, ?, 'COMMIT', ?, ?)",
                (batch_id, batch["partner_id"], actor_id, f"status={final_status} applied={applied} failed={failed}", now),
            )
            return {
                "batch_id": batch_id,
                "status": final_status,
                "applied": applied,
                "failed": failed,
                "commit_errors": commit_errors,
                "replayed": False,
            }

    def retry_failed_rows(
        self,
        batch_id: str,
        *,
        actor_id: str,
        principal: Optional[ReportActorPrincipal] = None,
    ) -> PreviewResult:
        """Build a new retry preview batch containing only previously failed rows (RV-23)."""
        with self._db() as c:
            batch = c.execute("SELECT * FROM report_batches WHERE batch_id=?", (batch_id,)).fetchone()
            if not batch:
                raise ReportFrameworkError("Batch not found")
            if batch["status"] not in {"PARTIAL_APPLIED", "REJECTED", "FAILED"}:
                raise ReportFrameworkError("Only PARTIAL_APPLIED, REJECTED, or FAILED batches can be retried")
            failed_rows = c.execute(
                "SELECT DISTINCT row_number FROM manual_exceptions WHERE batch_id=? AND resolved=0 ORDER BY row_number ASC",
                (batch_id,),
            ).fetchall()
            if not failed_rows:
                raise ReportFrameworkError("No unresolved failed rows to retry")
            all_rows = list(csv.DictReader(io.StringIO(batch["raw_csv"])))
            target_indices = {r["row_number"] for r in failed_rows}
            subset = [row for idx, row in enumerate(all_rows, start=2) if idx in target_indices]
            if not subset:
                raise ReportFrameworkError("Failed rows could not be extracted from batch")
            cols = WORKFLOW_TEMPLATES[batch["workflow_type"]]["columns"]
            buf = io.StringIO()
            writer = csv.DictWriter(buf, fieldnames=cols)
            writer.writeheader()
            for r in subset:
                writer.writerow(r)
        return self.preview_import(
            batch["partner_id"],
            batch["facility_id"],
            batch["workflow_type"],
            batch["template_version"],
            buf.getvalue(),
            actor_id=actor_id,
            principal=principal,
        )

    def purge_expired_raw_csv(self, *, as_of: Optional[float] = None) -> int:
        """Scrub expired raw CSV payloads after retention period while keeping SHA-256 and audit logs (RV-23)."""
        ts = as_of if as_of is not None else time.time()
        with self._db() as c:
            c.execute("BEGIN IMMEDIATE")
            cur = c.execute(
                "UPDATE report_batches SET raw_csv='' WHERE retention_expires_at <= ? AND raw_csv <> ''",
                (ts,),
            )
            return cur.rowcount
