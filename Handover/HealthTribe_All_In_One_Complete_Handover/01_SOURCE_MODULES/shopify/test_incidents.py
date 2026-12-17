import sqlite3
import pytest

from connector.incidents import (
    IncidentManager,
    IncidentError
)


@pytest.fixture
def manager(tmp_path):

    manager = IncidentManager(
        tmp_path / "incidents.db"
    )

    with manager.connect() as conn:

        conn.execute("""
            CREATE TABLE webhook_events (
                id INTEGER PRIMARY KEY,
                shop_domain TEXT NOT NULL,
                status TEXT NOT NULL
            )
        """)

        conn.execute("""
            INSERT INTO webhook_events
            VALUES (
                1,
                'test.myshopify.com',
                'DEAD_LETTER'
            )
        """)

    return manager


def create(
    manager,
    partner="P1",
    provider="SHOPIFY",
    source="1",
    incident_type="SHIPMENT_UPDATE_FAILED"
):

    return manager.create(
        provider=provider,
        partner_id=partner,
        store_id="test.myshopify.com",
        source_type="WEBHOOK",
        source_id=source,
        incident_type=incident_type,
        error_code="API_FAILURE"
    )


def start(manager, incident_id):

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


def recover_source(manager):

    with manager.connect() as conn:

        conn.execute("""
            UPDATE webhook_events
            SET status = 'PROCESSED'
            WHERE id = 1
        """)


def test_create_incident(manager):

    result = create(manager)

    assert result["created"] is True

    incident = manager.get(result["id"])

    assert incident["status"] == "OPEN"
    assert incident["severity"] == "MEDIUM"


def test_duplicate_incident(manager):

    first = create(manager)
    second = create(manager)

    assert first["id"] == second["id"]
    assert second["created"] is False


def test_critical_classification(manager):

    result = create(
        manager,
        incident_type="REFUND_MISMATCH"
    )

    incident = manager.get(result["id"])

    assert incident["severity"] == "CRITICAL"
    assert incident["responsible_team"] == "FINANCE"


def test_partner_isolation(manager):

    create(manager, partner="P1")
    create(manager, partner="P2")

    assert len(
        manager.list_open(partner_id="P1")
    ) == 1


def test_provider_independence(manager):

    create(manager, provider="SHOPIFY")
    create(manager, provider="UNIWARE")

    assert len(
        manager.list_open(provider="UNIWARE")
    ) == 1


def test_assignment(manager):

    incident_id = create(manager)["id"]

    manager.perform_action(
        incident_id,
        "ADMIN1",
        "ASSIGN",
        assigned_to="OPS1"
    )

    record = manager.get(incident_id)

    assert record["status"] == "ASSIGNED"
    assert record["assigned_to"] == "OPS1"


def test_investigation(manager):

    incident_id = create(manager)["id"]

    start(manager, incident_id)

    assert manager.get(incident_id)[
        "status"
    ] == "IN_PROGRESS"


def test_resolution_blocked_while_failed(manager):

    incident_id = create(manager)["id"]

    start(manager, incident_id)

    with pytest.raises(IncidentError):

        manager.perform_action(
            incident_id,
            "OPS1",
            "RESOLVE",
            remarks="Checked"
        )


def test_verified_resolution(manager):

    incident_id = create(manager)["id"]

    start(manager, incident_id)
    recover_source(manager)

    manager.perform_action(
        incident_id,
        "OPS1",
        "RESOLVE",
        remarks="Source processing verified"
    )

    assert manager.get(incident_id)[
        "status"
    ] == "RESOLVED"

    assert manager.list_open() == []


def test_resolution_note_required(manager):

    incident_id = create(manager)["id"]

    start(manager, incident_id)
    recover_source(manager)

    with pytest.raises(IncidentError):

        manager.perform_action(
            incident_id,
            "OPS1",
            "RESOLVE"
        )


def test_reopen_incident(manager):

    incident_id = create(manager)["id"]

    start(manager, incident_id)
    recover_source(manager)

    manager.perform_action(
        incident_id,
        "OPS1",
        "RESOLVE",
        remarks="Verified"
    )

    manager.perform_action(
        incident_id,
        "ADMIN1",
        "REOPEN",
        remarks="Further investigation required"
    )

    assert manager.get(incident_id)[
        "status"
    ] == "OPEN"


def test_audit_history(manager):

    incident_id = create(manager)["id"]

    start(manager, incident_id)

    manager.perform_action(
        incident_id,
        "OPS1",
        "ADD_NOTE",
        remarks="Investigation underway"
    )

    actions = manager.history(incident_id)

    assert [
        row["action"] for row in actions
    ] == [
        "CREATED",
        "ASSIGN",
        "START",
        "ADD_NOTE"
    ]


def test_audit_update_blocked(manager):

    create(manager)

    with pytest.raises(sqlite3.IntegrityError):

        with manager.connect() as conn:

            conn.execute("""
                UPDATE integration_incident_actions
                SET remarks = 'Modified'
            """)


def test_audit_delete_blocked(manager):

    create(manager)

    with pytest.raises(sqlite3.IntegrityError):

        with manager.connect() as conn:

            conn.execute("""
                DELETE FROM integration_incident_actions
            """)


def test_unknown_action_blocked(manager):

    incident_id = create(manager)["id"]

    with pytest.raises(IncidentError):

        manager.perform_action(
            incident_id,
            "ADMIN1",
            "FORCE_CLOSE"
        )


def test_restart_persistence(manager):

    incident_id = create(manager)["id"]

    restarted = IncidentManager(
        manager.db_path
    )

    assert restarted.get(incident_id)[
        "status"
    ] == "OPEN"
