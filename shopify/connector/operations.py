import hashlib
import json
import os
import sqlite3

from datetime import datetime, timezone
from contextlib import closing


class OperationConflict(Exception):
    pass


class OperationLedger:

    def __init__(self, db_path):
        self.db_path = str(db_path)

        with closing(self.connect()) as conn:
            with conn:
                conn.execute("""
                    CREATE TABLE IF NOT EXISTS operations (
                        partner_id TEXT NOT NULL,
                        provider TEXT NOT NULL,
                        operation_id TEXT NOT NULL,
                        operation_type TEXT NOT NULL,
                        payload_hash TEXT NOT NULL,
                        status TEXT NOT NULL,
                        external_id TEXT,
                        created_at TEXT NOT NULL,
                        updated_at TEXT NOT NULL,
                        PRIMARY KEY (
                            partner_id,
                            provider,
                            operation_id
                        )
                    )
                """)

        os.chmod(self.db_path, 0o600)

    def connect(self):
        conn = sqlite3.connect(
            self.db_path, timeout=5
        )
        conn.row_factory = sqlite3.Row
        return conn

    @staticmethod
    def now():
        return datetime.now(timezone.utc).isoformat()

    @staticmethod
    def fingerprint(payload):
        encoded = json.dumps(
            payload,
            sort_keys=True,
            separators=(",", ":"),
            allow_nan=False
        ).encode()

        return hashlib.sha256(encoded).hexdigest()

    def claim(
        self, partner_id, provider,
        operation_id, operation_type, payload, recovery=None
    ):
        key = (
            partner_id,
            provider,
            operation_id
        )

        if not all(key) or not operation_type:
            raise ValueError("Missing operation identity")

        digest = self.fingerprint(payload)
        if recovery is not None and recovery.get("store_id") != payload.get("shop"):
            raise ValueError("Recovery store mismatch")

        with closing(self.connect()) as conn:
            with conn:
                conn.execute("BEGIN IMMEDIATE")

                existing = conn.execute("""
                    SELECT * FROM operations
                    WHERE partner_id = ?
                      AND provider = ?
                      AND operation_id = ?
                """, key).fetchone()

                if existing:

                    if (
                        existing["payload_hash"] != digest
                        or existing["operation_type"]
                           != operation_type
                    ):
                        raise OperationConflict(
                            "Operation ID reused with "
                            "different request"
                        )

                    if recovery is not None:
                        self._register_recovery(conn, key, operation_type, recovery, existing["external_id"])
                    return {
                        "claimed": False,
                        "status": existing["status"],
                        "external_id":
                            existing["external_id"]
                    }

                now = self.now()

                conn.execute("""
                    INSERT INTO operations (
                        partner_id,
                        provider,
                        operation_id,
                        operation_type,
                        payload_hash,
                        status,
                        created_at,
                        updated_at
                    )
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                """, key + (
                    operation_type,
                    digest,
                    "IN_PROGRESS",
                    now,
                    now
                ))

                if recovery is not None:
                    self._register_recovery(conn, key, operation_type, recovery, None)
                return {
                    "claimed": True,
                    "status": "IN_PROGRESS",
                    "external_id": None
                }

    def _register_recovery(self, conn, key, operation_type, metadata, external_id):
        from decimal import Decimal
        store = metadata["store_id"]
        reference = metadata["order_reference"]
        order_id = metadata.get("external_order_id")
        amount = metadata.get("expected_amount")
        currency = metadata.get("expected_currency", "INR")
        if not store or not reference.startswith("HT-TEST-") or currency != "INR":
            raise ValueError("Invalid test recovery identity")
        if key[1] != "SHOPIFY" or operation_type not in {
            "CREATE_ORDER", "CANCEL_ORDER", "CREATE_REFUND", "CREATE_RETURN"
        }:
            raise ValueError("Unsupported recovery operation")
        if amount is not None:
            value = Decimal(str(amount))
            if not value.is_finite() or value < 0:
                raise ValueError("Invalid recovery amount")
            amount = format(value, "f")
        identity = (store, reference, order_id, amount, currency)
        existing = conn.execute("""
            SELECT store_id, order_reference, external_order_id,
                   expected_amount, expected_currency
            FROM operation_recovery
            WHERE partner_id=? AND provider=? AND operation_id=?
        """, key).fetchone()
        if existing:
            if tuple(existing) != identity:
                raise OperationConflict("Recovery metadata changed")
            return
        conn.execute("""
            INSERT INTO operation_recovery (
                partner_id, provider, operation_id, store_id, operation_type,
                order_reference, external_order_id, external_resource_id,
                expected_amount, expected_currency, recovery_status, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """, key + (store, operation_type, reference, order_id, external_id,
                    amount, currency, "REGISTERED", self.now()))

    def transition(
        self, partner_id, provider,
        operation_id, status, external_id=None
    ):
        if status not in (
            "SUCCEEDED",
            "UNCERTAIN",
            "REJECTED"
        ):
            raise ValueError("Invalid transition")

        if status == "SUCCEEDED" and not external_id:
            raise ValueError(
                "External reference required"
            )

        with closing(self.connect()) as conn:
            with conn:
                cursor = conn.execute("""
                    UPDATE operations
                    SET status = ?,
                        external_id = ?,
                        updated_at = ?
                    WHERE partner_id = ?
                      AND provider = ?
                      AND operation_id = ?
                      AND status = 'IN_PROGRESS'
                """, (
                    status,
                    external_id,
                    self.now(),
                    partner_id,
                    provider,
                    operation_id
                ))

                if cursor.rowcount != 1:
                    raise OperationConflict(
                        "Operation transition rejected"
                    )
                if external_id and conn.execute(
                    "SELECT 1 FROM sqlite_master WHERE type='table' AND name='operation_recovery'"
                ).fetchone():
                    conn.execute("""
                        UPDATE operation_recovery SET external_resource_id=?, updated_at=?
                        WHERE partner_id=? AND provider=? AND operation_id=?
                    """, (external_id, self.now(), partner_id, provider, operation_id))
