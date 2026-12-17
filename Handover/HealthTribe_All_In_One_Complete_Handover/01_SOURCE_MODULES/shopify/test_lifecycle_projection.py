import pytest

from concurrent.futures import ThreadPoolExecutor

from connector.lifecycle_projection import (
    LifecycleProjection,
    ProjectionError
)


@pytest.fixture
def projection(tmp_path):

    return LifecycleProjection(
        tmp_path / "projection.db"
    )


def event(
    event_id="E1",
    status="IN_TRANSIT",
    timestamp="2026-12-15T12:00:00Z"
):

    return {
        "schema_version": 1,
        "provider": "SHOPIFY",
        "partner_id": "PARTNER1",
        "external_store_id": "test.myshopify.com",
        "source_event_id": event_id,
        "source_topic": "fulfillments/update",
        "event_type": "SHIPMENT_SNAPSHOT",
        "external_resource_id": "SHIPMENT1",
        "external_order_id": "ORDER1",
        "external_shipment_id": "SHIPMENT1",
        "order_reference": "HT-TEST-001",
        "source_updated_at": timestamp,
        "data": {
            "shipment_status": status
        }
    }


def get(projection):

    return projection.get(
        "SHOPIFY",
        "PARTNER1",
        "test.myshopify.com",
        "SHIPMENT_SNAPSHOT",
        "SHIPMENT1"
    )


def test_first_event(projection):

    result = projection.apply(event())

    assert result["status"] == "APPLIED"
    assert get(projection)["data"][
        "shipment_status"
    ] == "IN_TRANSIT"


def test_duplicate_event(projection):

    projection.apply(event())

    result = projection.apply(event())

    assert result["status"] == "DUPLICATE"
    assert result["projection_updated"] is False


def test_newer_event(projection):

    projection.apply(event())

    result = projection.apply(event(
        "E2",
        "DELIVERED",
        "2026-12-15T13:00:00Z"
    ))

    assert result["status"] == "APPLIED"

    assert get(projection)["data"][
        "shipment_status"
    ] == "DELIVERED"


def test_stale_event(projection):

    projection.apply(event(
        "E1",
        "DELIVERED",
        "2026-12-15T13:00:00Z"
    ))

    result = projection.apply(event(
        "E2",
        "IN_TRANSIT"
    ))

    assert result["status"] == "STALE"

    assert get(projection)["data"][
        "shipment_status"
    ] == "DELIVERED"


def test_same_timestamp_conflict(projection):

    projection.apply(event())

    result = projection.apply(event(
        "E2", "DELIVERED"
    ))

    assert result["status"] == "RECONCILE"
    assert result["projection_updated"] is False


def test_unchanged_snapshot(projection):

    projection.apply(event())

    result = projection.apply(event("E2"))

    assert result["status"] == "UNCHANGED"


def test_unversioned_conflict(projection):

    projection.apply(event(timestamp=None))

    result = projection.apply(event(
        "E2",
        "DELIVERED",
        timestamp=None
    ))

    assert result["status"] == "RECONCILE"


def test_partner_isolation(projection):

    projection.apply(event())

    other = event()
    other["partner_id"] = "PARTNER2"
    other["data"]["shipment_status"] = "DELIVERED"

    assert projection.apply(other)[
        "status"
    ] == "APPLIED"

    assert get(projection)["data"][
        "shipment_status"
    ] == "IN_TRANSIT"


def test_resource_ownership_conflict(projection):

    projection.apply(event())

    other = event("E2")
    other["external_order_id"] = "ORDER2"

    with pytest.raises(ProjectionError):

        projection.apply(other)


def test_restart_persistence(projection):

    projection.apply(event())

    restarted = LifecycleProjection(
        projection.db_path
    )

    assert restarted.apply(event())[
        "status"
    ] == "DUPLICATE"

    assert get(restarted) is not None


def test_concurrent_duplicates(projection):

    with ThreadPoolExecutor(max_workers=8) as pool:

        results = list(pool.map(
            lambda _: projection.apply(event()),
            range(10)
        ))

    assert sum(
        r["status"] == "APPLIED"
        for r in results
    ) == 1

    assert sum(
        r["status"] == "DUPLICATE"
        for r in results
    ) == 9


def test_delivery_history_separate(projection):

    projection.apply(event())

    delivery = event("E2")

    delivery["event_type"] = "DELIVERY_MILESTONE"
    delivery["external_resource_id"] = "DELIVERY1"
    delivery["data"] = {
        "delivery_status": "DELIVERED"
    }

    projection.apply(delivery)

    assert get(projection)["data"][
        "shipment_status"
    ] == "IN_TRANSIT"

    assert projection.get(
        "SHOPIFY",
        "PARTNER1",
        "test.myshopify.com",
        "DELIVERY_MILESTONE",
        "DELIVERY1"
    )["data"]["delivery_status"] == "DELIVERED"
