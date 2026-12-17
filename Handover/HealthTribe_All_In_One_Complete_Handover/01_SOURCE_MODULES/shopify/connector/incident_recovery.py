from contextlib import closing

from connector.incidents import (
    IncidentManager,
    IncidentError
)

from connector.event_worker import RetryQueue


class IncidentRecovery:

    RETRY_ROLES = {
        "OPERATIONS_ADMIN",
        "TECHNICAL_ADMIN",
        "SUPER_ADMIN"
    }

    SUPPORTED_TOPICS = {
        "orders/updated",
        "orders/cancelled",
        "fulfillments/create",
        "fulfillments/update",
        "fulfillment_events/create",
        "refunds/create",
        "returns/close"
    }

    def __init__(self, db_path):

        self.manager = IncidentManager(db_path)

        # Ensure retry scheduling columns exist.
        self.queue = RetryQueue(db_path)

    def retry_webhook(
        self,
        incident_id,
        actor_id,
        role,
        partner_id,
        remarks
    ):

        if role not in self.RETRY_ROLES:
            raise IncidentError(
                "Retry permission denied"
            )

        if not actor_id or actor_id == "SYSTEM":
            raise IncidentError(
                "Authenticated admin required"
            )

        if not remarks or not remarks.strip():
            raise IncidentError(
                "Retry reason required"
            )

        with closing(self.manager.connect()) as conn:

            with conn:

                conn.execute("BEGIN IMMEDIATE")

                incident = conn.execute("""
                    SELECT *
                    FROM integration_incidents
                    WHERE id = ?
                      AND partner_id = ?
                """, (
                    incident_id,
                    partner_id
                )).fetchone()

                if not incident:
                    raise IncidentError(
                        "Incident not accessible"
                    )

                if incident["status"] != "IN_PROGRESS":
                    raise IncidentError(
                        "Investigation must be started"
                    )

                if (
                    incident["assigned_to"] != actor_id
                    and role != "SUPER_ADMIN"
                ):
                    raise IncidentError(
                        "Incident assigned to another admin"
                    )

                if (
                    incident["provider"] != "SHOPIFY"
                    or incident["source_type"] != "WEBHOOK"
                ):
                    raise IncidentError(
                        "Source requires reconciliation"
                    )

                event = conn.execute("""
                    SELECT *
                    FROM webhook_events
                    WHERE CAST(id AS TEXT) = ?
                      AND shop_domain = ?
                """, (
                    incident["source_id"],
                    incident["store_id"]
                )).fetchone()

                if not event:
                    raise IncidentError(
                        "Underlying event not found"
                    )

                if event["status"] == "RECONCILE":
                    raise IncidentError(
                        "Resolve resource conflict first"
                    )

                if event["status"] != "DEAD_LETTER":
                    raise IncidentError(
                        "Event is not eligible for retry"
                    )

                if event["topic"] not in self.SUPPORTED_TOPICS:
                    raise IncidentError(
                        "Unsupported retry topic"
                    )

                previous_attempts = event["attempts"]

                conn.execute("""
                    UPDATE webhook_events
                    SET status = 'PENDING',
                        attempts = 0,
                        next_attempt_at = 0
                    WHERE id = ?
                      AND status = 'DEAD_LETTER'
                """, (event["id"],))

                self.manager.audit(
                    conn,
                    incident_id,
                    actor_id,
                    "RETRY_REQUESTED",
                    incident["status"],
                    incident["status"],
                    (
                        remarks.strip()
                        + f" | Previous attempts: "
                        + str(previous_attempts)
                    )
                )

                return {
                    "incident_id": incident_id,
                    "status": "RETRY_QUEUED",
                    "event_id": event["id"],
                    "previous_attempts":
                        previous_attempts
                }
