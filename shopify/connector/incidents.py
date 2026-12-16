import sqlite3
import uuid
import os

from contextlib import closing
from datetime import datetime, timezone


class IncidentError(Exception):
    pass


CLASSIFICATION = {
    "ORDER_CREATION_FAILED": ("CRITICAL", "TECHNICAL"),
    "ORDER_OUTCOME_UNCERTAIN": ("CRITICAL", "TECHNICAL"),
    "REFUND_MISMATCH": ("CRITICAL", "FINANCE"),
    "CANCELLATION_FAILED": ("HIGH", "OPERATIONS"),
    "INVENTORY_SYNC_FAILED": ("HIGH", "OPERATIONS"),
    "SHIPMENT_UPDATE_FAILED": ("MEDIUM", "OPERATIONS"),
    "TRACKING_UPDATE_FAILED": ("MEDIUM", "CUSTOMER_CARE"),
    "RETURN_SYNC_FAILED": ("HIGH", "OPERATIONS"),
    "UNKNOWN_FAILURE": ("MEDIUM", "TECHNICAL")
}


class IncidentManager:

    def __init__(self, db_path):

        self.db_path = str(db_path)

        with closing(self.connect()) as conn:
            with conn:

                conn.executescript("""
                CREATE TABLE IF NOT EXISTS integration_incidents (
                    id TEXT PRIMARY KEY,
                    provider TEXT NOT NULL,
                    partner_id TEXT NOT NULL,
                    store_id TEXT NOT NULL,
                    source_type TEXT NOT NULL,
                    source_id TEXT NOT NULL,
                    incident_type TEXT NOT NULL,
                    severity TEXT NOT NULL,
                    responsible_team TEXT NOT NULL,
                    status TEXT NOT NULL,
                    assigned_to TEXT,
                    order_reference TEXT,
                    error_code TEXT NOT NULL,
                    created_at TEXT NOT NULL,
                    updated_at TEXT NOT NULL,
                    resolved_at TEXT,
                    resolution_note TEXT,
                    UNIQUE (
                        provider,
                        partner_id,
                        store_id,
                        source_type,
                        source_id,
                        incident_type
                    )
                );

                CREATE TABLE IF NOT EXISTS integration_incident_actions (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    incident_id TEXT NOT NULL,
                    actor_id TEXT NOT NULL,
                    action TEXT NOT NULL,
                    previous_status TEXT,
                    new_status TEXT,
                    remarks TEXT,
                    created_at TEXT NOT NULL,
                    FOREIGN KEY (incident_id)
                        REFERENCES integration_incidents(id)
                );

                CREATE INDEX IF NOT EXISTS
                    idx_incident_status
                ON integration_incidents (
                    status, severity, responsible_team
                );

                CREATE TRIGGER IF NOT EXISTS
                    prevent_incident_action_update
                BEFORE UPDATE ON integration_incident_actions
                BEGIN
                    SELECT RAISE(
                        ABORT, 'Audit history is immutable'
                    );
                END;

                CREATE TRIGGER IF NOT EXISTS
                    prevent_incident_action_delete
                BEFORE DELETE ON integration_incident_actions
                BEGIN
                    SELECT RAISE(
                        ABORT, 'Audit history is immutable'
                    );
                END;
                """)

        os.chmod(self.db_path, 0o600)

    def connect(self):

        conn = sqlite3.connect(
            self.db_path, timeout=5
        )

        conn.row_factory = sqlite3.Row
        conn.execute("PRAGMA foreign_keys = ON")

        return conn

    @staticmethod
    def now():

        return datetime.now(
            timezone.utc
        ).isoformat()

    def audit(
        self, conn, incident_id, actor_id,
        action, previous, current, remarks=None
    ):

        conn.execute("""
            INSERT INTO integration_incident_actions (
                incident_id,
                actor_id,
                action,
                previous_status,
                new_status,
                remarks,
                created_at
            )
            VALUES (?, ?, ?, ?, ?, ?, ?)
        """, (
            incident_id,
            actor_id,
            action,
            previous,
            current,
            remarks,
            self.now()
        ))

    def create(
        self,
        provider,
        partner_id,
        store_id,
        source_type,
        source_id,
        incident_type,
        error_code,
        order_reference=None
    ):

        if provider not in ("SHOPIFY", "UNIWARE"):
            raise IncidentError("Unsupported provider")

        if source_type not in (
            "WEBHOOK", "OPERATION"
        ):
            raise IncidentError("Invalid incident source")

        if not all((
            partner_id, store_id,
            source_id, error_code
        )):
            raise IncidentError("Missing incident identity")

        if incident_type not in CLASSIFICATION:
            raise IncidentError("Unknown incident type")

        severity, team = CLASSIFICATION[incident_type]

        key = (
            provider, partner_id, store_id,
            source_type, source_id, incident_type
        )

        with closing(self.connect()) as conn:

            with conn:

                conn.execute("BEGIN IMMEDIATE")

                existing = conn.execute("""
                    SELECT id
                    FROM integration_incidents
                    WHERE provider = ?
                      AND partner_id = ?
                      AND store_id = ?
                      AND source_type = ?
                      AND source_id = ?
                      AND incident_type = ?
                """, key).fetchone()

                if existing:

                    return {
                        "id": existing["id"],
                        "created": False
                    }

                incident_id = str(uuid.uuid4())
                now = self.now()

                conn.execute("""
                    INSERT INTO integration_incidents (
                        id, provider, partner_id,
                        store_id, source_type,
                        source_id, incident_type,
                        severity, responsible_team,
                        status, order_reference,
                        error_code, created_at,
                        updated_at
                    )
                    VALUES (
                        ?, ?, ?, ?, ?, ?, ?,
                        ?, ?, ?, ?, ?, ?, ?
                    )
                """, (
                    incident_id,
                    *key,
                    severity,
                    team,
                    "OPEN",
                    order_reference,
                    error_code,
                    now,
                    now
                ))

                self.audit(
                    conn, incident_id, "SYSTEM",
                    "CREATED", None, "OPEN"
                )

                return {
                    "id": incident_id,
                    "created": True
                }

    def get(self, incident_id):

        with closing(self.connect()) as conn:

            row = conn.execute("""
                SELECT *
                FROM integration_incidents
                WHERE id = ?
            """, (incident_id,)).fetchone()

            if not row:
                raise IncidentError("Incident not found")

            return dict(row)

    def list_open(
        self,
        provider=None,
        partner_id=None
    ):

        query = """
            SELECT *
            FROM integration_incidents
            WHERE status != 'RESOLVED'
        """

        values = []

        if provider:
            query += " AND provider = ?"
            values.append(provider)

        if partner_id:
            query += " AND partner_id = ?"
            values.append(partner_id)

        query += """
            ORDER BY
                CASE severity
                    WHEN 'CRITICAL' THEN 1
                    WHEN 'HIGH' THEN 2
                    WHEN 'MEDIUM' THEN 3
                    ELSE 4
                END,
                created_at
        """

        with closing(self.connect()) as conn:

            return [
                dict(row)
                for row in conn.execute(query, values)
            ]

    def perform_action(
        self,
        incident_id,
        actor_id,
        action,
        remarks=None,
        assigned_to=None
    ):

        if not actor_id or actor_id == "SYSTEM":
            raise IncidentError("Admin actor required")

        with closing(self.connect()) as conn:

            with conn:

                conn.execute("BEGIN IMMEDIATE")

                row = conn.execute("""
                    SELECT *
                    FROM integration_incidents
                    WHERE id = ?
                """, (incident_id,)).fetchone()

                if not row:
                    raise IncidentError("Incident not found")

                previous = row["status"]
                current = previous
                owner = row["assigned_to"]

                resolved_at = row["resolved_at"]
                resolution_note = row["resolution_note"]

                if action == "ASSIGN":

                    if previous == "RESOLVED":
                        raise IncidentError(
                            "Reopen incident first"
                        )

                    if not assigned_to:
                        raise IncidentError(
                            "Assignee required"
                        )

                    owner = assigned_to

                    if previous == "OPEN":
                        current = "ASSIGNED"

                elif action == "START":

                    if previous != "ASSIGNED":
                        raise IncidentError(
                            "Assign incident first"
                        )

                    current = "IN_PROGRESS"

                elif action == "ADD_NOTE":

                    if not remarks or not remarks.strip():
                        raise IncidentError(
                            "Remarks required"
                        )

                elif action == "RESOLVE":

                    if previous != "IN_PROGRESS":
                        raise IncidentError(
                            "Investigation required"
                        )

                    if not remarks or not remarks.strip():
                        raise IncidentError(
                            "Resolution note required"
                        )

                    # Closing an incident must not silently
                    # close its underlying failed operation.
                    source_status = self.source_status(
                        conn, row
                    )

                    if source_status != "PROCESSED":
                        raise IncidentError(
                            "Underlying source unresolved"
                        )

                    current = "RESOLVED"
                    resolved_at = self.now()
                    resolution_note = remarks

                elif action == "REOPEN":

                    if previous != "RESOLVED":
                        raise IncidentError(
                            "Incident is not resolved"
                        )

                    if not remarks or not remarks.strip():
                        raise IncidentError(
                            "Reopening reason required"
                        )

                    current = "OPEN"
                    owner = None
                    resolved_at = None
                    resolution_note = None

                else:

                    raise IncidentError(
                        "Unsupported incident action"
                    )

                conn.execute("""
                    UPDATE integration_incidents
                    SET status = ?,
                        assigned_to = ?,
                        resolved_at = ?,
                        resolution_note = ?,
                        updated_at = ?
                    WHERE id = ?
                """, (
                    current,
                    owner,
                    resolved_at,
                    resolution_note,
                    self.now(),
                    incident_id
                ))

                self.audit(
                    conn,
                    incident_id,
                    actor_id,
                    action,
                    previous,
                    current,
                    remarks
                )

                return {
                    "id": incident_id,
                    "status": current
                }

    def source_status(self, conn, incident):

        # Outgoing financial operation resolution
        # requires a separate reconciliation service.
        if incident["source_type"] != "WEBHOOK":
            return None

        if incident["provider"] != "SHOPIFY":
            return None

        source = conn.execute("""
            SELECT status
            FROM webhook_events
            WHERE CAST(id AS TEXT) = ?
              AND shop_domain = ?
        """, (
            incident["source_id"],
            incident["store_id"]
        )).fetchone()

        return source["status"] if source else None

    def history(self, incident_id):

        with closing(self.connect()) as conn:

            return [
                dict(row)
                for row in conn.execute("""
                    SELECT *
                    FROM integration_incident_actions
                    WHERE incident_id = ?
                    ORDER BY id
                """, (incident_id,))
            ]
