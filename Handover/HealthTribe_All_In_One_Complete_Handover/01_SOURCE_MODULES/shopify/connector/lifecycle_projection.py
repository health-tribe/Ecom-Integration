import sqlite3
import json
import os

from contextlib import closing
from datetime import datetime, timezone


class ProjectionError(Exception):
    pass


EVENT_TYPES = {
    "ORDER_SNAPSHOT",
    "SHIPMENT_SNAPSHOT",
    "DELIVERY_MILESTONE",
    "REFUND_SNAPSHOT",
    "RETURN_SNAPSHOT"
}


class LifecycleProjection:

    def __init__(self, db_path):

        self.db_path = str(db_path)

        with closing(self.connect()) as conn:

            with conn:

                conn.executescript("""
                CREATE TABLE IF NOT EXISTS lifecycle_events (
                    provider TEXT NOT NULL,
                    partner_id TEXT NOT NULL,
                    store_id TEXT NOT NULL,
                    source_topic TEXT NOT NULL,
                    event_id TEXT NOT NULL,
                    event_type TEXT NOT NULL,
                    resource_id TEXT NOT NULL,
                    status TEXT NOT NULL,
                    payload TEXT NOT NULL,
                    PRIMARY KEY (
                        provider,
                        partner_id,
                        store_id,
                        source_topic,
                        event_id
                    )
                );

                CREATE TABLE IF NOT EXISTS lifecycle_projection (
                    provider TEXT NOT NULL,
                    partner_id TEXT NOT NULL,
                    store_id TEXT NOT NULL,
                    event_type TEXT NOT NULL,
                    resource_id TEXT NOT NULL,
                    order_id TEXT NOT NULL,
                    order_reference TEXT NOT NULL,
                    shipment_id TEXT,
                    source_updated_at TEXT,
                    data TEXT NOT NULL,
                    PRIMARY KEY (
                        provider,
                        partner_id,
                        store_id,
                        event_type,
                        resource_id
                    )
                );
                """)

        os.chmod(self.db_path, 0o600)

    def connect(self):

        conn = sqlite3.connect(
            self.db_path, timeout=5
        )

        conn.row_factory = sqlite3.Row

        return conn

    @staticmethod
    def encode(value):

        return json.dumps(
            value,
            sort_keys=True,
            separators=(",", ":"),
            allow_nan=False
        )

    @staticmethod
    def timestamp(value):

        if value is None:
            return None

        try:

            parsed = datetime.fromisoformat(
                value.replace("Z", "+00:00")
            )

            if parsed.tzinfo is None:
                raise ValueError()

            return parsed.astimezone(
                timezone.utc
            ).isoformat(timespec="microseconds")

        except (ValueError, TypeError, AttributeError):

            raise ProjectionError(
                "Invalid source timestamp"
            )

    def apply(self, event):

        required = (
            "provider",
            "partner_id",
            "external_store_id",
            "source_event_id",
            "source_topic",
            "event_type",
            "external_resource_id",
            "external_order_id",
            "order_reference"
        )

        if event.get("schema_version") != 1:
            raise ProjectionError(
                "Unsupported schema version"
            )

        for field in required:

            if (
                not isinstance(event.get(field), str)
                or not event[field]
            ):
                raise ProjectionError(
                    "Missing event identity: " + field
                )

        if event["event_type"] not in EVENT_TYPES:
            raise ProjectionError(
                "Unsupported event type"
            )

        if not isinstance(event.get("data"), dict):
            raise ProjectionError("Invalid event data")

        shipment_id = event.get(
            "external_shipment_id"
        )

        if event["event_type"] in (
            "SHIPMENT_SNAPSHOT",
            "DELIVERY_MILESTONE"
        ) and not shipment_id:

            raise ProjectionError(
                "Shipment identity required"
            )

        source_time = self.timestamp(
            event.get("source_updated_at")
        )

        scope = (
            event["provider"],
            event["partner_id"],
            event["external_store_id"]
        )

        event_key = scope + (
            event["source_topic"],
            event["source_event_id"]
        )

        projection_key = scope + (
            event["event_type"],
            event["external_resource_id"]
        )

        encoded = self.encode(event["data"])

        with closing(self.connect()) as conn:

            with conn:

                conn.execute("BEGIN IMMEDIATE")

                duplicate = conn.execute("""
                    SELECT *
                    FROM lifecycle_events
                    WHERE provider = ?
                      AND partner_id = ?
                      AND store_id = ?
                      AND source_topic = ?
                      AND event_id = ?
                """, event_key).fetchone()

                if duplicate:

                    original = json.loads(
                        duplicate["payload"]
                    )

                    fields = (
                        "event_type",
                        "external_resource_id",
                        "external_order_id",
                        "order_reference",
                        "external_shipment_id"
                    )

                    if any(
                        original.get(field)
                        != event.get(field)
                        for field in fields
                    ):
                        raise ProjectionError(
                            "Event identity conflict"
                        )

                    return {
                        "status": (
                            "RECONCILE"
                            if duplicate["status"] == "RECONCILE"
                            else "DUPLICATE"
                        ),
                        "projection_updated": False
                    }

                existing = conn.execute("""
                    SELECT *
                    FROM lifecycle_projection
                    WHERE provider = ?
                      AND partner_id = ?
                      AND store_id = ?
                      AND event_type = ?
                      AND resource_id = ?
                """, projection_key).fetchone()

                status = "APPLIED"

                if existing:

                    if (
                        existing["order_id"]
                        != event["external_order_id"]

                        or existing["order_reference"]
                        != event["order_reference"]

                        or existing["shipment_id"]
                        != shipment_id
                    ):
                        raise ProjectionError(
                            "Resource ownership conflict"
                        )

                    old_time = existing[
                        "source_updated_at"
                    ]

                    if (
                        old_time is not None
                        and source_time is not None
                    ):

                        if source_time < old_time:

                            status = "STALE"

                        elif source_time == old_time:

                            status = (
                                "UNCHANGED"
                                if existing["data"] == encoded
                                else "RECONCILE"
                            )

                    else:

                        status = (
                            "UNCHANGED"
                            if existing["data"] == encoded
                            else "RECONCILE"
                        )

                if status == "APPLIED":

                    conn.execute("""
                        INSERT INTO lifecycle_projection (
                            provider,
                            partner_id,
                            store_id,
                            event_type,
                            resource_id,
                            order_id,
                            order_reference,
                            shipment_id,
                            source_updated_at,
                            data
                        )
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                        ON CONFLICT (
                            provider,
                            partner_id,
                            store_id,
                            event_type,
                            resource_id
                        )
                        DO UPDATE SET
                            source_updated_at =
                                excluded.source_updated_at,
                            data = excluded.data
                    """, projection_key + (
                        event["external_order_id"],
                        event["order_reference"],
                        shipment_id,
                        source_time,
                        encoded
                    ))

                conn.execute("""
                    INSERT INTO lifecycle_events (
                        provider,
                        partner_id,
                        store_id,
                        source_topic,
                        event_id,
                        event_type,
                        resource_id,
                        status,
                        payload
                    )
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, event_key + (
                    event["event_type"],
                    event["external_resource_id"],
                    status,
                    self.encode(event)
                ))

                return {
                    "status": status,
                    "projection_updated":
                        status == "APPLIED"
                }

    def get(
        self,
        provider,
        partner_id,
        store_id,
        event_type,
        resource_id
    ):

        with closing(self.connect()) as conn:

            row = conn.execute("""
                SELECT *
                FROM lifecycle_projection
                WHERE provider = ?
                  AND partner_id = ?
                  AND store_id = ?
                  AND event_type = ?
                  AND resource_id = ?
            """, (
                provider,
                partner_id,
                store_id,
                event_type,
                resource_id
            )).fetchone()

            if row is None:
                return None

            result = dict(row)

            result["data"] = json.loads(
                result["data"]
            )

            return result
