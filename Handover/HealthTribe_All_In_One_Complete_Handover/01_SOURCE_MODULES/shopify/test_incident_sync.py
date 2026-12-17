import sqlite3
import pytest

from connector.incident_sync import (
    IncidentSynchronizer
)


SHOP = "test.myshopify.com"


@pytest.fixture
def sync(tmp_path):

    db = tmp_path / "incident_sync.db"

    with sqlite3.connect(db) as conn:

        conn.execute("""
            CREATE TABLE webhook_events (
                id INTEGER PRIMARY KEY,
                shop_domain TEXT NOT NULL,
                topic TEXT NOT NULL,
                status TEXT NOT NULL
            )
        """)

    return IncidentSynchronizer(
        db_path=db,
        partner_id="P1",
        store_id=SHOP
    )


def insert(
    sync,
    event_id=1,
    topic="fulfillments/update",
    status="DEAD_LETTER",
    shop=SHOP
):

    with sqlite3.connect(sync.db_path) as conn:

        conn.execute("""
            INSERT INTO webhook_events
            VALUES (?, ?, ?, ?)
        """, (
            event_id,
            shop,
            topic,
            status
        ))


def test_dead_letter_creates_incident(sync):

    insert(sync)

    result = sync.sync()

    assert result["created"] == 1

    incidents = sync.manager.list_open()

    assert len(incidents) == 1

    assert incidents[0]["error_code"] == (
        "MAX_RETRIES_EXHAUSTED"
    )


def test_reconcile_creates_incident(sync):

    insert(sync, status="RECONCILE")

    assert sync.sync()["created"] == 1

    incident = sync.manager.list_open()[0]

    assert incident["error_code"] == (
        "RESOURCE_STATE_CONFLICT"
    )


def test_duplicate_sync(sync):

    insert(sync)

    sync.sync()

    result = sync.sync()

    assert result["created"] == 0
    assert result["existing"] == 1

    assert len(
        sync.manager.list_open()
    ) == 1


def test_pending_event_ignored(sync):

    insert(sync, status="PENDING")

    assert sync.sync()["inspected"] == 0


def test_processed_event_ignored(sync):

    insert(sync, status="PROCESSED")

    assert sync.sync()["created"] == 0


def test_refund_incident_classification(sync):

    insert(sync, topic="refunds/create")

    sync.sync()

    incident = sync.manager.list_open()[0]

    assert incident["severity"] == "CRITICAL"
    assert incident["responsible_team"] == "FINANCE"


def test_inventory_incident_classification(sync):

    insert(
        sync,
        topic="inventory_levels/update"
    )

    sync.sync()

    incident = sync.manager.list_open()[0]

    assert incident["incident_type"] == (
        "INVENTORY_SYNC_FAILED"
    )

    assert incident["severity"] == "HIGH"


def test_store_isolation(sync):

    insert(
        sync,
        shop="other.myshopify.com"
    )

    assert sync.sync()["created"] == 0


def test_restart_recovery(sync):

    insert(sync)

    restarted = IncidentSynchronizer(
        db_path=sync.db_path,
        partner_id="P1",
        store_id=SHOP
    )

    assert restarted.sync()["created"] == 1


def test_multiple_failed_events(sync):

    insert(sync, event_id=1)

    insert(
        sync,
        event_id=2,
        topic="refunds/create"
    )

    result = sync.sync()

    assert result["created"] == 2

    assert len(
        sync.manager.list_open()
    ) == 2


def test_audit_record_created(sync):

    insert(sync)

    sync.sync()

    incident = sync.manager.list_open()[0]

    history = sync.manager.history(
        incident["id"]
    )

    assert len(history) == 1
    assert history[0]["actor_id"] == "SYSTEM"
    assert history[0]["action"] == "CREATED"


def test_unknown_topic_classification(sync):

    insert(sync, topic="unknown/event")

    sync.sync()

    incident = sync.manager.list_open()[0]

    assert incident["incident_type"] == (
        "UNKNOWN_FAILURE"
    )
