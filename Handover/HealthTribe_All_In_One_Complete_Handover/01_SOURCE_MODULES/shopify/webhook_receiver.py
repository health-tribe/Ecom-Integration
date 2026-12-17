import os
import json
import hmac
import hashlib
import base64
import sqlite3

from pathlib import Path
from datetime import datetime, timezone
from fastapi import FastAPI, Request, HTTPException
from starlette.concurrency import run_in_threadpool

MAX_BODY_SIZE = 5 * 1024 * 1024

def create_app(secret, db_path, allowed_shops, trail=None):

    if not secret:
        raise ValueError("Webhook secret is required")

    app = FastAPI(title="Health Tribe Shopify Webhooks")

    db_path = Path(db_path)
    allowed_shops = set(allowed_shops)

    def connect():
        return sqlite3.connect(str(db_path), timeout=2)

    with connect() as conn:
        conn.execute("PRAGMA journal_mode=WAL")

        conn.execute("""
            CREATE TABLE IF NOT EXISTS webhook_events (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                shop_domain TEXT NOT NULL,
                webhook_id TEXT NOT NULL,
                event_id TEXT,
                topic TEXT NOT NULL,
                api_version TEXT,
                triggered_at TEXT,
                received_at TEXT NOT NULL,
                payload BLOB NOT NULL,
                status TEXT NOT NULL DEFAULT 'PENDING',
                attempts INTEGER NOT NULL DEFAULT 0,
                UNIQUE(shop_domain, webhook_id)
            )
        """)

    os.chmod(db_path, 0o600)

    def store_event(values):
        with connect() as conn:
            cursor = conn.execute("""
                INSERT INTO webhook_events (
                    shop_domain, webhook_id, event_id,
                    topic, api_version, triggered_at,
                    received_at, payload
                )
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(shop_domain, webhook_id)
                DO NOTHING
            """, values)

            return cursor.rowcount == 1

    @app.get("/health")
    def health():
        return {"status": "healthy"}

    @app.post("/webhooks/shopify")
    async def receive_webhook(request: Request):

        signature = request.headers.get(
            "X-Shopify-Hmac-Sha256", ""
        )

        body = bytearray()

        async for chunk in request.stream():
            body.extend(chunk)

            if len(body) > MAX_BODY_SIZE:
                raise HTTPException(413, "Payload too large")

        body = bytes(body)

        expected = base64.b64encode(
            hmac.new(
                secret.encode(),
                body,
                hashlib.sha256
            ).digest()
        ).decode()

        if not hmac.compare_digest(expected, signature):
            raise HTTPException(401, "Invalid signature")

        shop = request.headers.get(
            "X-Shopify-Shop-Domain", ""
        ).lower().strip()

        if shop not in allowed_shops:
            raise HTTPException(403, "Unknown shop")

        webhook_id = request.headers.get(
            "X-Shopify-Webhook-Id"
        )

        event_id = request.headers.get(
            "X-Shopify-Event-Id"
        )

        topic = request.headers.get("X-Shopify-Topic")

        if not webhook_id or not topic:
            raise HTTPException(400, "Missing metadata")

        try:
            payload = json.loads(body)
        except (ValueError, UnicodeError):
            raise HTTPException(400, "Invalid JSON")

        if not isinstance(payload, dict):
            raise HTTPException(400, "Invalid payload")

        values = (
            shop,
            webhook_id,
            event_id,
            topic,
            request.headers.get("X-Shopify-API-Version"),
            request.headers.get("X-Shopify-Triggered-At"),
            datetime.now(timezone.utc).isoformat(),
            body
        )

        try:
            inserted = await run_in_threadpool(
                store_event, values
            )
        except sqlite3.Error:
            raise HTTPException(
                503, "Event storage unavailable"
            )

        return {
            "received": True,
            "duplicate": not inserted
        }

    if trail is not None:
        from connector.api_trail import TrailMiddleware
        app.add_middleware(TrailMiddleware, trail=trail)
    return app


def build_live_app():
    from shopify_config import get_credentials

    _, secret = get_credentials()

    return create_app(
        secret=secret,
        db_path="webhook_events.db",
        allowed_shops={"earthed-soul.myshopify.com"}
    )
