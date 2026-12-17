import json
import sqlite3

from datetime import datetime, timezone
from pathlib import Path

DB = Path(__file__).resolve().parent / "webhook_events.db"
TOPIC = "inventory_levels/update"


def timestamp(value):
    if not isinstance(value, str):
        raise ValueError("Invalid timestamp")
    parsed = datetime.fromisoformat(
        value.replace("Z", "+00:00")
    )

    if parsed.tzinfo is None:
        raise ValueError("Missing timezone")

    return parsed.astimezone(timezone.utc).isoformat(
        timespec="microseconds"
    )


def normalize(row):
    payload = json.loads(row["payload"])

    item_id = payload["inventory_item_id"]
    location_id = payload["location_id"]
    available = payload["available"]

    for value in (item_id, location_id):
        if type(value) is not int or value <= 0:
            raise ValueError("Invalid inventory identifier")

    if type(available) is not int:
        raise ValueError("Invalid available quantity")

    return {
        "provider": "SHOPIFY",
        "external_store_id": row["shop_domain"],
        "external_inventory_item_id": str(item_id),
        "external_location_id": str(location_id),
        "available_quantity": available,
        "source_updated_at": timestamp(
            payload["updated_at"]
        ),
        "source_event_id": (
            row["event_id"] or row["webhook_id"]
        )
    }


def process(db_path=DB, store_id=None, limit=100, worker_mode=False):
    if type(limit) is not int or not 1 <= limit <= 1000:
        raise ValueError("Invalid inventory batch size")
    if worker_mode and not store_id:
        raise ValueError("Store identity required")
    summary = {"inspected": 0, "processed": 0, "reconcile": 0, "failed": 0}
    if not Path(db_path).is_file():
        raise FileNotFoundError("Event database not found")

    conn = sqlite3.connect(str(db_path), timeout=5)
    conn.row_factory = sqlite3.Row

    try:
        conn.executescript("""
            CREATE TABLE IF NOT EXISTS inventory_projection (
                provider TEXT NOT NULL,
                external_store_id TEXT NOT NULL,
                external_inventory_item_id TEXT NOT NULL,
                external_location_id TEXT NOT NULL,
                available_quantity INTEGER NOT NULL,
                source_updated_at TEXT NOT NULL,
                source_event_id TEXT NOT NULL,
                PRIMARY KEY (
                    provider,
                    external_store_id,
                    external_inventory_item_id,
                    external_location_id
                )
            );

            CREATE TABLE IF NOT EXISTS processed_events (
                shop_domain TEXT NOT NULL,
                topic TEXT NOT NULL,
                event_id TEXT NOT NULL,
                PRIMARY KEY (
                    shop_domain,
                    topic,
                    event_id
                )
            );
        """)

        conn.execute("BEGIN IMMEDIATE")

        query = """
            SELECT * FROM webhook_events
            WHERE status = 'PENDING' AND topic = ?
        """
        params = [TOPIC]
        if store_id is not None:
            query += " AND shop_domain = ?"
            params.append(store_id)
        if worker_mode:
            import time
            query += " AND next_attempt_at <= ?"
            params.append(time.time())
        query += " ORDER BY id LIMIT ?"
        params.append(limit)
        rows = conn.execute(query, params).fetchall()
        summary["inspected"] = len(rows)

        for row in rows:
            try:
                event = normalize(row)
            except (ValueError, KeyError, TypeError) as exc:
                conn.execute("""
                    UPDATE webhook_events
                    SET status = ?, attempts = attempts + 1
                    WHERE id = ?
                """, ("DEAD_LETTER" if worker_mode else "FAILED", row["id"]))
                if worker_mode:
                    conn.execute("UPDATE webhook_events SET last_error = ? WHERE id = ?",
                                 ("Invalid inventory payload", row["id"]))
                summary["failed"] += 1
                continue

            event_key = (
                row["shop_domain"],
                row["topic"],
                event["source_event_id"]
            )

            duplicate = conn.execute("""
                SELECT 1 FROM processed_events
                WHERE shop_domain = ?
                  AND topic = ?
                  AND event_id = ?
            """, event_key).fetchone()

            identity = (
                event["provider"],
                event["external_store_id"],
                event["external_inventory_item_id"],
                event["external_location_id"]
            )

            current = conn.execute("""
                SELECT available_quantity,
                       source_updated_at
                FROM inventory_projection
                WHERE provider = ?
                  AND external_store_id = ?
                  AND external_inventory_item_id = ?
                  AND external_location_id = ?
            """, identity).fetchone()

            if duplicate:
                status = "DUPLICATE"

            elif current and (
                event["source_updated_at"]
                < current["source_updated_at"]
            ):
                status = "STALE"

            elif current and (
                event["source_updated_at"]
                == current["source_updated_at"]
            ):
                if (
                    event["available_quantity"]
                    == current["available_quantity"]
                ):
                    status = "PROCESSED"
                else:
                    status = "RECONCILE"

            else:
                conn.execute("""
                    INSERT INTO inventory_projection (
                        provider,
                        external_store_id,
                        external_inventory_item_id,
                        external_location_id,
                        available_quantity,
                        source_updated_at,
                        source_event_id
                    )
                    VALUES (?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT (
                        provider,
                        external_store_id,
                        external_inventory_item_id,
                        external_location_id
                    )
                    DO UPDATE SET
                        available_quantity =
                            excluded.available_quantity,
                        source_updated_at =
                            excluded.source_updated_at,
                        source_event_id =
                            excluded.source_event_id
                """, identity + (
                    event["available_quantity"],
                    event["source_updated_at"],
                    event["source_event_id"]
                ))

                status = "PROCESSED"

            if status not in ("DUPLICATE", "RECONCILE"):
                conn.execute("""
                    INSERT OR IGNORE INTO processed_events
                    VALUES (?, ?, ?)
                """, event_key)

            conn.execute("""
                UPDATE webhook_events
                SET status = ?,
                    attempts = attempts + 1
                WHERE id = ?
            """, (status, row["id"]))

            summary["reconcile" if status == "RECONCILE" else "processed"] += 1

        conn.commit()
        return summary

    except Exception:
        conn.rollback()
        raise

    finally:
        conn.close()


if __name__ == "__main__":
    process()
