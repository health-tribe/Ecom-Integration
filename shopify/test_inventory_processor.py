import json
import sqlite3
import pytest

from webhook_receiver import create_app
from inventory_event_processor import process


@pytest.fixture
def db(tmp_path):
    path = tmp_path / "test_inventory.db"

    create_app(
        "synthetic-secret",
        path,
        {"test.myshopify.com"}
    )

    return path


def add_event(
    db, delivery_id, event_id, quantity,
    updated_at="2026-12-15T12:54:30+00:00",
    location=100,
    shop="test.myshopify.com"
):
    payload = {
        "inventory_item_id": 200,
        "location_id": location,
        "available": quantity,
        "updated_at": updated_at
    }

    with sqlite3.connect(str(db)) as conn:
        conn.execute("""
            INSERT INTO webhook_events (
                shop_domain, webhook_id,
                event_id, topic,
                received_at, payload
            )
            VALUES (?, ?, ?, ?, ?, ?)
        """, (
            shop,
            delivery_id,
            event_id,
            "inventory_levels/update",
            updated_at,
            json.dumps(payload).encode()
        ))


def projection(db):
    with sqlite3.connect(str(db)) as conn:
        return conn.execute("""
            SELECT available_quantity
            FROM inventory_projection
            ORDER BY available_quantity
        """).fetchall()


def statuses(db):
    with sqlite3.connect(str(db)) as conn:
        return [
            row[0] for row in conn.execute("""
                SELECT status
                FROM webhook_events
                ORDER BY id
            """)
        ]


def test_sequential_updates(db):
    add_event(
        db, "d1", "e1", 15,
        "2026-12-15T12:53:55+00:00"
    )
    add_event(db, "d2", "e2", 16)

    process(db)

    assert projection(db) == [(16,)]
    assert statuses(db) == [
        "PROCESSED", "PROCESSED"
    ]


def test_duplicate_business_event(db):
    add_event(db, "d1", "e1", 16)
    add_event(db, "d2", "e1", 16)

    process(db)

    assert projection(db) == [(16,)]
    assert statuses(db) == [
        "PROCESSED", "DUPLICATE"
    ]


def test_out_of_order_event(db):
    add_event(db, "d1", "e1", 16)

    add_event(
        db, "d2", "e2", 5,
        "2026-12-15T12:53:00+00:00"
    )

    process(db)

    assert projection(db) == [(16,)]
    assert statuses(db) == [
        "PROCESSED", "STALE"
    ]


def test_conflicting_timestamp(db):
    add_event(db, "d1", "e1", 16)
    add_event(db, "d2", "e2", 99)

    process(db)

    assert projection(db) == [(16,)]
    assert statuses(db) == [
        "PROCESSED", "RECONCILE"
    ]


def test_multiple_warehouses(db):
    add_event(db, "d1", "e1", 16, location=100)
    add_event(db, "d2", "e2", 25, location=101)

    process(db)

    assert projection(db) == [(16,), (25,)]


def test_partner_isolation(db):
    add_event(db, "d1", "e1", 16)

    add_event(
        db, "d2", "e1", 40,
        shop="another.myshopify.com"
    )

    process(db)

    assert projection(db) == [(16,), (40,)]
    assert statuses(db) == [
        "PROCESSED", "PROCESSED"
    ]


def test_invalid_quantity(db):
    add_event(db, "d1", "e1", "invalid")

    process(db)

    assert projection(db) == []
    assert statuses(db) == ["FAILED"]


def test_processor_restart(db):
    add_event(db, "d1", "e1", 16)

    process(db)
    process(db)

    assert projection(db) == [(16,)]
    assert statuses(db) == ["PROCESSED"]
