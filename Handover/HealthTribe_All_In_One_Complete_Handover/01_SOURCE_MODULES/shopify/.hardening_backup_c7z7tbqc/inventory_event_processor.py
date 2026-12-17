import json
import sqlite3

from datetime import datetime, timezone
from pathlib import Path

DB = Path(__file__).resolve().parent / "webhook_events.db"
TOPIC = "inventory_levels/update"


def timestamp(value):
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


def process(db_path=DB):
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

        rows = conn.execute("""
            SELECT *
            FROM webhook_events
            WHERE status = 'PENDING'
              AND topic = ?
            ORDER BY id
        """, (TOPIC,)).fetchall()

        print("Pending inventory events:", len(rows))

        for row in rows:
            try:
                event = normalize(row)
            except (ValueError, KeyError, TypeError) as exc:
                conn.execute("""
                    UPDATE webhook_events
                    SET status = 'FAILED',
                        attempts = attempts + 1
                    WHERE id = ?
                """, (row["id"],))

                print("INVALID EVENT:", row["id"])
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

            print("EVENT", row["id"], status)
            print(json.dumps(event, indent=2))

        conn.commit()

        print("\nCURRENT INVENTORY PROJECTION")

        for row in conn.execute("""
            SELECT * FROM inventory_projection
        """):
            print(json.dumps(dict(row), indent=2))

        print("\nINVENTORY EVENT PROCESSING COMPLETED")

    except Exception:
        conn.rollback()
        raise

    finally:
        conn.close()


if __name__ == "__main__":
    process()
