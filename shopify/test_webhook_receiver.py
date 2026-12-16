import json
import hmac
import hashlib
import base64
import sqlite3

import pytest

from fastapi.testclient import TestClient
from webhook_receiver import create_app

SECRET = "local-test-secret-only"
SHOP = "earthed-soul.myshopify.com"

BODY = json.dumps({
    "inventory_item_id": 123456,
    "location_id": 119863967778,
    "available": 10
}).encode()


def headers(body=BODY, webhook_id="test-event-001"):
    signature = base64.b64encode(
        hmac.new(
            SECRET.encode(),
            body,
            hashlib.sha256
        ).digest()
    ).decode()

    return {
        "Content-Type": "application/json",
        "X-Shopify-Hmac-Sha256": signature,
        "X-Shopify-Shop-Domain": SHOP,
        "X-Shopify-Webhook-Id": webhook_id,
        "X-Shopify-Event-Id": "business-event-001",
        "X-Shopify-Topic": "inventory_levels/update",
        "X-Shopify-API-Version": "2026-10"
    }


@pytest.fixture
def environment(tmp_path):
    db = tmp_path / "events.db"

    app = create_app(SECRET, db, {SHOP})

    return TestClient(app), db


def count(db):
    with sqlite3.connect(str(db)) as conn:
        return conn.execute(
            "SELECT COUNT(*) FROM webhook_events"
        ).fetchone()[0]


def test_valid_signature(environment):
    client, db = environment

    response = client.post(
        "/webhooks/shopify",
        content=BODY,
        headers=headers()
    )

    assert response.status_code == 200
    assert count(db) == 1


def test_invalid_signature(environment):
    client, db = environment

    h = headers()
    h["X-Shopify-Hmac-Sha256"] = "invalid"

    response = client.post(
        "/webhooks/shopify", content=BODY, headers=h
    )

    assert response.status_code == 401
    assert count(db) == 0


def test_modified_payload(environment):
    client, db = environment

    response = client.post(
        "/webhooks/shopify",
        content=b'{"available":9999}',
        headers=headers()
    )

    assert response.status_code == 401
    assert count(db) == 0


def test_duplicate_delivery(environment):
    client, db = environment

    for _ in range(2):
        response = client.post(
            "/webhooks/shopify",
            content=BODY,
            headers=headers()
        )

    assert response.status_code == 200
    assert response.json()["duplicate"] is True
    assert count(db) == 1


def test_unknown_shop(environment):
    client, db = environment

    h = headers()
    h["X-Shopify-Shop-Domain"] = "unknown.myshopify.com"

    response = client.post(
        "/webhooks/shopify", content=BODY, headers=h
    )

    assert response.status_code == 403
    assert count(db) == 0


def test_missing_webhook_id(environment):
    client, db = environment

    h = headers()
    del h["X-Shopify-Webhook-Id"]

    response = client.post(
        "/webhooks/shopify", content=BODY, headers=h
    )

    assert response.status_code == 400
    assert count(db) == 0


def test_invalid_json(environment):
    client, db = environment

    body = b"invalid json"

    response = client.post(
        "/webhooks/shopify",
        content=body,
        headers=headers(body)
    )

    assert response.status_code == 400
    assert count(db) == 0


def test_persistent_deduplication(environment):
    client, db = environment

    client.post(
        "/webhooks/shopify",
        content=BODY,
        headers=headers()
    )

    restarted = TestClient(
        create_app(SECRET, db, {SHOP})
    )

    response = restarted.post(
        "/webhooks/shopify",
        content=BODY,
        headers=headers()
    )

    assert response.json()["duplicate"] is True
    assert count(db) == 1


def test_pending_event_storage(environment):
    client, db = environment

    client.post(
        "/webhooks/shopify",
        content=BODY,
        headers=headers()
    )

    with sqlite3.connect(str(db)) as conn:
        row = conn.execute("""
            SELECT status, topic, payload
            FROM webhook_events
        """).fetchone()

    assert row[0] == "PENDING"
    assert row[1] == "inventory_levels/update"
    assert json.loads(row[2])["available"] == 10


def test_distinct_deliveries(environment):
    client, db = environment

    for delivery_id in ["delivery-001", "delivery-002"]:
        client.post(
            "/webhooks/shopify",
            content=BODY,
            headers=headers(webhook_id=delivery_id)
        )

    assert count(db) == 2
