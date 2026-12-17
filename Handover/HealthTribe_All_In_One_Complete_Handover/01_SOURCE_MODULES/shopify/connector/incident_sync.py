import sqlite3

from contextlib import closing

from connector.incidents import IncidentManager


TOPIC_CLASSIFICATION = {
    "inventory_levels/update":
        "INVENTORY_SYNC_FAILED",

    "orders/updated":
        "UNKNOWN_FAILURE",

    "orders/cancelled":
        "CANCELLATION_FAILED",

    "fulfillments/create":
        "SHIPMENT_UPDATE_FAILED",

    "fulfillments/update":
        "SHIPMENT_UPDATE_FAILED",

    "fulfillment_events/create":
        "TRACKING_UPDATE_FAILED",

    "refunds/create":
        "REFUND_MISMATCH",

    "returns/close":
        "RETURN_SYNC_FAILED"
}


class IncidentSynchronizer:

    def __init__(
        self,
        db_path,
        partner_id,
        store_id
    ):

        if not partner_id or not store_id:
            raise ValueError(
                "Partner and store identity required"
            )

        self.db_path = str(db_path)
        self.partner_id = partner_id
        self.store_id = store_id

        self.manager = IncidentManager(
            self.db_path
        )

    def connect(self):

        conn = sqlite3.connect(
            self.db_path, timeout=5
        )

        conn.row_factory = sqlite3.Row

        return conn

    def sync(self):

        summary = {
            "inspected": 0,
            "created": 0,
            "existing": 0,
            "reopened": 0
        }

        with closing(self.connect()) as conn:

            events = conn.execute("""
                SELECT id, topic, status
                FROM webhook_events
                WHERE status IN (
                    'DEAD_LETTER',
                    'RECONCILE'
                )
                AND shop_domain = ?
                ORDER BY id
            """, (self.store_id,)).fetchall()

        for event in events:

            summary["inspected"] += 1

            incident_type = TOPIC_CLASSIFICATION.get(
                event["topic"],
                "UNKNOWN_FAILURE"
            )

            error_code = (
                "MAX_RETRIES_EXHAUSTED"
                if event["status"] == "DEAD_LETTER"
                else "RESOURCE_STATE_CONFLICT"
            )

            result = self.manager.create(
                provider="SHOPIFY",
                partner_id=self.partner_id,
                store_id=self.store_id,
                source_type="WEBHOOK",
                source_id=str(event["id"]),
                incident_type=incident_type,
                error_code=error_code
            )

            if result["created"]:

                summary["created"] += 1

            else:

                if self.reopen_if_required(result["id"]):
                    summary["reopened"] += 1

                else:
                    summary["existing"] += 1

        return summary

    def reopen_if_required(self, incident_id):

        with closing(self.manager.connect()) as conn:

            with conn:

                conn.execute("BEGIN IMMEDIATE")

                row = conn.execute("""
                    SELECT *
                    FROM integration_incidents
                    WHERE id = ?
                      AND partner_id = ?
                      AND store_id = ?
                      AND status = 'RESOLVED'
                """, (
                    incident_id,
                    self.partner_id,
                    self.store_id
                )).fetchone()

                if not row:
                    return False

                status = self.manager.source_status(
                    conn, row
                )

                if status not in (
                    "DEAD_LETTER", "RECONCILE"
                ):
                    return False

                conn.execute("""
                    UPDATE integration_incidents
                    SET status = 'OPEN',
                        assigned_to = NULL,
                        resolved_at = NULL,
                        resolution_note = NULL,
                        updated_at = ?
                    WHERE id = ?
                """, (
                    self.manager.now(),
                    incident_id
                ))

                self.manager.audit(
                    conn,
                    incident_id,
                    "SYSTEM",
                    "RECURRENCE_DETECTED",
                    "RESOLVED",
                    "OPEN",
                    "Underlying integration failure recurred"
                )

                return True
