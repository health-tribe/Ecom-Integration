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
        operation_id, operation_type, payload
    ):
        key = (
            partner_id,
            provider,
            operation_id
        )

        if not all(key) or not operation_type:
            raise ValueError("Missing operation identity")

        digest = self.fingerprint(payload)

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

                return {
                    "claimed": True,
                    "status": "IN_PROGRESS",
                    "external_id": None
                }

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
