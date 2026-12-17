import sqlite3

import pytest

from connector.incident_recovery import (
    IncidentRecovery
)

from connector.incident_sync import (
    IncidentSynchronizer
)

from connector.incidents import IncidentError

from connector.event_worker import RetryQueue

from connector.lifecycle_projection import (
    LifecycleProjection
)


SHOP = "test.myshopify.com"


@pytest.fixture
def setup(tmp_path):

    db = tmp_path / "recovery.db"

    with sqlite3.connect(db) as conn:

        conn.execute("""
            CREATE TABLE webhook_events (
                id INTEGER PRIMARY KEY,
                shop_domain TEXT NOT NULL,
                topic TEXT NOT NULL,
                status TEXT NOT NULL,
                attempts INTEGER DEFAULT 5
            )
        """)

        conn.execute("""
            INSERT INTO webhook_events
            VALUES (
                1, ?,
                'fulfillments/update',
                'DEAD_LETTER', 5
            )
        """, (SHOP,))

    recovery = IncidentRecovery(db)

    sync = IncidentSynchronizer(
        db, "P1", SHOP
    )

    sync.sync()

    manager = recovery.manager

    incident_id = manager.list_open()[0]["id"]

    manager.perform_action(
        incident_id,
        "ADMIN1",
        "ASSIGN",
        assigned_to="OPS1"
    )

    manager.perform_action(
        incident_id,
        "OPS1",
        "START"
    )

    return recovery, sync, incident_id


def retry(setup, **overrides):

    recovery, sync, incident_id = setup

    args = {
        "incident_id": incident_id,
        "actor_id": "OPS1",
        "role": "OPERATIONS_ADMIN",
        "partner_id": "P1",
        "remarks": "Partner service restored"
    }

    args.update(overrides)

    return recovery.retry_webhook(**args)


def source_row(setup):

    recovery, _, _ = setup

    with recovery.manager.connect() as conn:

        return dict(conn.execute("""
            SELECT *
            FROM webhook_events
            WHERE id = 1
        """).fetchone())


def set_source(setup, status):

    recovery, _, _ = setup

    with recovery.manager.connect() as conn:

        conn.execute("""
            UPDATE webhook_events
            SET status = ?
            WHERE id = 1
        """, (status,))


def test_manual_retry(setup):

    result = retry(setup)

    assert result["status"] == "RETRY_QUEUED"

    row = source_row(setup)

    assert row["status"] == "PENDING"
    assert row["attempts"] == 0
    assert row["next_attempt_at"] == 0


def test_retry_audit(setup):

    recovery, _, incident_id = setup

    retry(setup)

    history = recovery.manager.history(
        incident_id
    )

    assert history[-1]["action"] == (
        "RETRY_REQUESTED"
    )

    assert "Previous attempts: 5" in (
        history[-1]["remarks"]
    )


def test_duplicate_retry_blocked(setup):

    retry(setup)

    with pytest.raises(IncidentError):
        retry(setup)


def test_unauthorized_role_blocked(setup):

    with pytest.raises(IncidentError):

        retry(setup, role="CUSTOMER_CARE")


def test_wrong_partner_blocked(setup):

    with pytest.raises(IncidentError):

        retry(setup, partner_id="P2")


def test_wrong_assignee_blocked(setup):

    with pytest.raises(IncidentError):

        retry(setup, actor_id="OPS2")


def test_missing_reason_blocked(setup):

    with pytest.raises(IncidentError):

        retry(setup, remarks="")


def test_reconciliation_retry_blocked(setup):

    set_source(setup, "RECONCILE")

    with pytest.raises(IncidentError):

        retry(setup)


def test_inventory_retry_blocked(setup):

    recovery, _, _ = setup

    with recovery.manager.connect() as conn:

        conn.execute("""
            UPDATE webhook_events
            SET topic = 'inventory_levels/update'
            WHERE id = 1
        """)

    with pytest.raises(IncidentError):

        retry(setup)


def test_successful_resolution_after_retry(setup):

    recovery, _, incident_id = setup

    retry(setup)

    set_source(setup, "PROCESSED")

    result = recovery.manager.perform_action(
        incident_id,
        "OPS1",
        "RESOLVE",
        remarks="Processing independently verified"
    )

    assert result["status"] == "RESOLVED"


def test_incident_automatically_reopens(setup):

    recovery, sync, incident_id = setup

    set_source(setup, "PROCESSED")

    recovery.manager.perform_action(
        incident_id,
        "OPS1",
        "RESOLVE",
        remarks="Verified"
    )

    set_source(setup, "DEAD_LETTER")

    result = sync.sync()

    assert result["reopened"] == 1

    incident = recovery.manager.get(
        incident_id
    )

    assert incident["status"] == "OPEN"
    assert incident["assigned_to"] is None

    assert recovery.manager.history(
        incident_id
    )[-1]["action"] == "RECURRENCE_DETECTED"


def test_recurrence_is_not_duplicated(setup):

    recovery, sync, incident_id = setup

    set_source(setup, "PROCESSED")

    recovery.manager.perform_action(
        incident_id,
        "OPS1",
        "RESOLVE",
        remarks="Verified"
    )

    set_source(setup, "DEAD_LETTER")

    assert sync.sync()["reopened"] == 1
    assert sync.sync()["reopened"] == 0

    assert len(
        recovery.manager.list_open()
    ) == 1


def test_store_isolated_retry_queue(setup):

    recovery, _, _ = setup

    retry(setup)

    with recovery.manager.connect() as conn:

        conn.execute("""
            INSERT INTO webhook_events (
                id, shop_domain, topic,
                status, attempts
            )
            VALUES (
                2,
                'other.myshopify.com',
                'orders/updated',
                'PENDING',
                0
            )
        """)

    rows = recovery.queue.due(
        store_id=SHOP
    )

    assert [row["id"] for row in rows] == [1]


def test_reconciliation_conflict_replay(tmp_path):

    projection = LifecycleProjection(
        tmp_path / "projection.db"
    )

    event = {
        "schema_version": 1,
        "provider": "SHOPIFY",
        "partner_id": "P1",
        "external_store_id": SHOP,
        "source_event_id": "E1",
        "source_topic": "fulfillments/update",
        "event_type": "SHIPMENT_SNAPSHOT",
        "external_resource_id": "S1",
        "external_order_id": "O1",
        "external_shipment_id": "S1",
        "order_reference": "HT-TEST-001",
        "source_updated_at":
            "2026-12-15T12:00:00Z",
        "data": {
            "shipment_status": "IN_TRANSIT"
        }
    }

    assert projection.apply(event)[
        "status"
    ] == "APPLIED"

    conflicting = {
        **event,
        "source_event_id": "E2",
        "data": {
            "shipment_status": "DELIVERED"
        }
    }

    assert projection.apply(conflicting)[
        "status"
    ] == "RECONCILE"

    assert projection.apply(conflicting)[
        "status"
    ] == "RECONCILE"
