import json
import sqlite3

from contextlib import closing
from datetime import datetime, timezone
from decimal import Decimal

from connector.incidents import IncidentManager


class RecoveryError(Exception):
    pass


CLASSIFICATION = {
    "CREATE_ORDER": "ORDER_OUTCOME_UNCERTAIN",
    "CREATE_REFUND": "REFUND_MISMATCH",
    "CANCEL_ORDER": "CANCELLATION_FAILED",
    "CREATE_RETURN": "RETURN_SYNC_FAILED"
}


class FinancialRecovery:

    def __init__(self, operation_db, incident_db):

        self.operation_db = str(operation_db)
        self.incident_db = str(incident_db)

        self.incidents = IncidentManager(
            self.incident_db
        )

        with closing(self.connect()) as conn:
            with conn:

                conn.execute("""
                    CREATE TABLE IF NOT EXISTS operation_recovery (
                        partner_id TEXT NOT NULL,
                        provider TEXT NOT NULL,
                        operation_id TEXT NOT NULL,
                        store_id TEXT NOT NULL,
                        operation_type TEXT NOT NULL,
                        order_reference TEXT NOT NULL,
                        external_order_id TEXT,
                        external_resource_id TEXT,
                        expected_amount TEXT,
                        expected_currency TEXT NOT NULL,
                        recovery_status TEXT NOT NULL,
                        evidence TEXT,
                        updated_at TEXT NOT NULL,
                        PRIMARY KEY (
                            partner_id,
                            provider,
                            operation_id
                        ),
                        FOREIGN KEY (
                            partner_id,
                            provider,
                            operation_id
                        )
                        REFERENCES operations (
                            partner_id,
                            provider,
                            operation_id
                        )
                    )
                """)

    def connect(self):

        conn = sqlite3.connect(
            self.operation_db, timeout=5
        )

        conn.row_factory = sqlite3.Row
        conn.execute("PRAGMA foreign_keys = ON")

        return conn

    @staticmethod
    def now():

        return datetime.now(
            timezone.utc
        ).isoformat()

    def register(
        self,
        partner_id,
        operation_id,
        store_id,
        order_reference,
        external_order_id=None,
        expected_amount=None,
        expected_currency="INR"
    ):

        if not all((
            partner_id, operation_id,
            store_id, order_reference
        )):
            raise RecoveryError(
                "Recovery identity required"
            )

        if not order_reference.startswith(
            "HT-TEST-"
        ):
            raise RecoveryError(
                "Only test operations permitted"
            )

        if expected_amount is not None:

            amount = Decimal(str(expected_amount))

            if not amount.is_finite() or amount < 0:
                raise RecoveryError(
                    "Invalid expected amount"
                )

            expected_amount = format(amount, "f")

        if expected_currency != "INR":
            raise RecoveryError(
                "Unsupported currency"
            )

        key = (
            partner_id,
            "SHOPIFY",
            operation_id
        )

        with closing(self.connect()) as conn:
            with conn:

                conn.execute("BEGIN IMMEDIATE")

                operation = conn.execute("""
                    SELECT *
                    FROM operations
                    WHERE partner_id = ?
                      AND provider = ?
                      AND operation_id = ?
                """, key).fetchone()

                if not operation:
                    raise RecoveryError(
                        "Operation not found"
                    )

                if operation["operation_type"] not in (
                    CLASSIFICATION
                ):
                    raise RecoveryError(
                        "Unsupported operation"
                    )

                existing = conn.execute("""
                    SELECT *
                    FROM operation_recovery
                    WHERE partner_id = ?
                      AND provider = ?
                      AND operation_id = ?
                """, key).fetchone()

                identity = (
                    store_id,
                    order_reference,
                    external_order_id,
                    expected_amount,
                    expected_currency
                )

                if existing:

                    previous = (
                        existing["store_id"],
                        existing["order_reference"],
                        existing["external_order_id"],
                        existing["expected_amount"],
                        existing["expected_currency"]
                    )

                    if previous != identity:
                        raise RecoveryError(
                            "Recovery identity conflict"
                        )

                    return False

                conn.execute("""
                    INSERT INTO operation_recovery (
                        partner_id,
                        provider,
                        operation_id,
                        store_id,
                        operation_type,
                        order_reference,
                        external_order_id,
                        external_resource_id,
                        expected_amount,
                        expected_currency,
                        recovery_status,
                        updated_at
                    )
                    VALUES (
                        ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?
                    )
                """, key + (
                    store_id,
                    operation["operation_type"],
                    order_reference,
                    external_order_id,
                    operation["external_id"],
                    expected_amount,
                    expected_currency,
                    "REGISTERED",
                    self.now()
                ))

                return True

    def get(self, partner_id, operation_id):

        with closing(self.connect()) as conn:

            row = conn.execute("""
                SELECT r.*,
                       o.status AS execution_status
                FROM operation_recovery r
                JOIN operations o
                  ON r.partner_id = o.partner_id
                 AND r.provider = o.provider
                 AND r.operation_id = o.operation_id
                WHERE r.partner_id = ?
                  AND r.provider = 'SHOPIFY'
                  AND r.operation_id = ?
            """, (
                partner_id,
                operation_id
            )).fetchone()

            if not row:
                raise RecoveryError(
                    "Recovery record not found"
                )

            result = dict(row)

            if result["evidence"]:
                result["evidence"] = json.loads(
                    result["evidence"]
                )

            return result

    def sync_incidents(
        self, partner_id, store_id
    ):

        with closing(self.connect()) as conn:

            rows = conn.execute("""
                SELECT r.*, o.status AS execution_status
                FROM operation_recovery r
                JOIN operations o
                  ON r.partner_id = o.partner_id
                 AND r.provider = o.provider
                 AND r.operation_id = o.operation_id
                WHERE r.partner_id = ?
                  AND r.store_id = ?
                  AND r.provider = 'SHOPIFY'
                  AND o.status = 'UNCERTAIN'
            """, (
                partner_id,
                store_id
            )).fetchall()

        summary = {
            "inspected": len(rows),
            "created": 0,
            "existing": 0
        }

        for row in rows:

            result = self.incidents.create(
                provider=row["provider"],
                partner_id=row["partner_id"],
                store_id=row["store_id"],
                source_type="OPERATION",
                source_id=row["operation_id"],
                incident_type=CLASSIFICATION[
                    row["operation_type"]
                ],
                error_code="UNCERTAIN_MUTATION_OUTCOME",
                order_reference=row["order_reference"]
            )

            if result["created"]:
                summary["created"] += 1
            else:
                summary["existing"] += 1

        return summary

    def save_evidence(
        self,
        partner_id,
        operation_id,
        status,
        evidence
    ):

        if status not in (
            "MATCH_FOUND",
            "NOT_FOUND",
            "MANUAL_REVIEW",
            "CANCELLATION_PENDING",
            "CANCELLATION_VERIFIED"
        ):
            raise RecoveryError(
                "Invalid recovery state"
            )

        # Evidence is persisted separately from the
        # original execution outcome.
        with closing(self.connect()) as conn:
            with conn:

                cursor = conn.execute("""
                    UPDATE operation_recovery
                    SET recovery_status = ?,
                        evidence = ?,
                        updated_at = ?
                    WHERE partner_id = ?
                      AND provider = 'SHOPIFY'
                      AND operation_id = ?
                      AND recovery_status
                          != 'CANCELLATION_VERIFIED'
                """, (
                    status,
                    json.dumps(
                        evidence,
                        sort_keys=True,
                        allow_nan=False
                    ),
                    self.now(),
                    partner_id,
                    operation_id
                ))

                if cursor.rowcount != 1:
                    raise RecoveryError(
                        "Recovery update blocked"
                    )

        return status

    async def inspect_order_creation(
        self,
        partner_id,
        operation_id,
        reconciliation
    ):

        record = self.get(
            partner_id, operation_id
        )

        if (
            record["operation_type"] != "CREATE_ORDER"
            or record["execution_status"] != "UNCERTAIN"
        ):
            raise RecoveryError(
                "Not an uncertain order creation"
            )

        if (
            reconciliation.client.auth.shop
            != record["store_id"]
        ):
            raise RecoveryError(
                "Store identity mismatch"
            )

        if record["expected_amount"] is None:
            raise RecoveryError(
                "Expected amount required"
            )

        result = await reconciliation.inspect_order(
            record["order_reference"],
            record["expected_amount"],
            record["expected_currency"]
        )

        status = result["status"]

        if status not in (
            "MATCH_FOUND", "NOT_FOUND"
        ):
            status = "MANUAL_REVIEW"

        self.save_evidence(
            partner_id,
            operation_id,
            status,
            result
        )

        return {
            "status": status,
            "retry_allowed": False,
            "evidence": result
        }

    async def verify_cancellation(
        self,
        partner_id,
        operation_id,
        commerce
    ):

        record = self.get(
            partner_id, operation_id
        )

        if record["operation_type"] != "CANCEL_ORDER":
            raise RecoveryError(
                "Not a cancellation operation"
            )

        if record["execution_status"] not in (
            "SUCCEEDED", "UNCERTAIN"
        ):
            raise RecoveryError(
                "Cancellation outcome unavailable"
            )

        if (
            commerce.client.auth.shop
            != record["store_id"]
        ):
            raise RecoveryError(
                "Store identity mismatch"
            )

        if not record["external_order_id"]:
            raise RecoveryError(
                "External order identity required"
            )

        if record["recovery_status"] == (
            "CANCELLATION_VERIFIED"
        ):
            return record

        order = await commerce.get_order(
            record["external_order_id"]
        )

        if (
            order["id"] != record["external_order_id"]
            or order["test"] is not True
            or order["sourceIdentifier"]
               != record["order_reference"]
        ):
            raise RecoveryError(
                "Order ownership verification failed"
            )

        refunded = Decimal(
            order["totalRefundedSet"][
                "shopMoney"
            ]["amount"]
        )

        expected = record["expected_amount"]

        status = "CANCELLATION_PENDING"

        if order["cancelledAt"]:

            if expected is None:

                status = "MANUAL_REVIEW"

            elif refunded == Decimal(expected):

                if (
                    Decimal(expected) == 0
                    or order["displayFinancialStatus"]
                       == "REFUNDED"
                ):

                    status = "CANCELLATION_VERIFIED"

                else:

                    status = "MANUAL_REVIEW"

            else:

                status = "MANUAL_REVIEW"

        evidence = {
            "external_order_id": order["id"],
            "cancelled_at": order["cancelledAt"],
            "financial_status":
                order["displayFinancialStatus"],
            "total_refunded":
                format(refunded, "f")
        }

        self.save_evidence(
            partner_id,
            operation_id,
            status,
            evidence
        )

        return {
            "status": status,
            "evidence": evidence,
            "retry_allowed": False
        }
