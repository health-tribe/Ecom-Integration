import asyncio
import hashlib
import hmac
import json
import os
import re
import secrets
import sqlite3
import time

from contextlib import closing
from urllib.parse import urlencode, urlsplit

import httpx

from cryptography.fernet import Fernet, InvalidToken

from connector.client import AuthenticationError


class MerchantAuthError(Exception):
    pass


def valid_shop(shop):

    return isinstance(shop, str) and bool(
        re.fullmatch(
            r"[a-z0-9][a-z0-9-]*\.myshopify\.com",
            shop
        )
    )


def digest(value):

    return hashlib.sha256(
        value.encode()
    ).hexdigest()


def scope_set(value):

    if not isinstance(value, str):
        raise MerchantAuthError("Invalid scopes")

    result = {
        item.strip()
        for item in value.split(",")
        if item.strip()
    }

    result.update({
        "read_" + item[6:]
        for item in list(result)
        if item.startswith("write_")
    })

    return result


class MerchantCredentialStore:

    def __init__(self, db_path, encryption_key):

        self.db_path = str(db_path)
        self.cipher = Fernet(encryption_key)

        fd = os.open(
            self.db_path,
            os.O_CREAT | os.O_RDWR,
            0o600
        )

        os.close(fd)
        os.chmod(self.db_path, 0o600)

        with closing(self.connect()) as conn:
            with conn:

                conn.executescript("""
                CREATE TABLE IF NOT EXISTS oauth_sessions (
                    nonce_hash TEXT PRIMARY KEY,
                    connection_id TEXT NOT NULL,
                    partner_id TEXT NOT NULL,
                    shop TEXT NOT NULL,
                    phase TEXT NOT NULL,
                    expires_at REAL NOT NULL
                );

                CREATE TABLE IF NOT EXISTS merchant_credentials (
                    connection_id TEXT PRIMARY KEY,
                    partner_id TEXT NOT NULL,
                    shop TEXT NOT NULL UNIQUE,
                    encrypted_payload BLOB NOT NULL,
                    updated_at REAL NOT NULL
                );
                """)

    def connect(self):

        conn = sqlite3.connect(
            self.db_path, timeout=5
        )

        conn.row_factory = sqlite3.Row

        return conn

    def create_session(
        self, connection_id,
        partner_id, shop, phase
    ):

        nonce = secrets.token_urlsafe(32)

        with closing(self.connect()) as conn:
            with conn:

                conn.execute("""
                    DELETE FROM oauth_sessions
                    WHERE expires_at < ?
                       OR (
                           connection_id = ?
                           AND phase = ?
                       )
                """, (
                    time.time(),
                    connection_id,
                    phase
                ))

                conn.execute("""
                    INSERT INTO oauth_sessions
                    VALUES (?, ?, ?, ?, ?, ?)
                """, (
                    digest(nonce),
                    connection_id,
                    partner_id,
                    shop,
                    phase,
                    time.time() + 900
                ))

        return nonce

    def consume_session(
        self, nonce, phase, shop=None
    ):

        if not nonce or len(nonce) > 200:

            raise MerchantAuthError(
                "Invalid authorisation session"
            )

        with closing(self.connect()) as conn:
            with conn:

                conn.execute("BEGIN IMMEDIATE")

                row = conn.execute("""
                    SELECT *
                    FROM oauth_sessions
                    WHERE nonce_hash = ?
                      AND phase = ?
                      AND expires_at >= ?
                """, (
                    digest(nonce),
                    phase,
                    time.time()
                )).fetchone()

                if not row:

                    raise MerchantAuthError(
                        "Expired or consumed session"
                    )

                if shop is not None and row["shop"] != shop:

                    raise MerchantAuthError(
                        "Merchant shop mismatch"
                    )

                conn.execute("""
                    DELETE FROM oauth_sessions
                    WHERE nonce_hash = ?
                """, (digest(nonce),))

                return dict(row)

    def save(
        self,
        connection_id,
        partner_id,
        shop,
        credentials
    ):

        payload = {
            "connection_id": connection_id,
            "partner_id": partner_id,
            "shop": shop,
            "credentials": credentials
        }

        encrypted = self.cipher.encrypt(
            json.dumps(payload).encode()
        )

        with closing(self.connect()) as conn:
            with conn:

                cursor = conn.execute("""
                    INSERT INTO merchant_credentials (
                        connection_id,
                        partner_id,
                        shop,
                        encrypted_payload,
                        updated_at
                    )
                    VALUES (?, ?, ?, ?, ?)
                    ON CONFLICT(connection_id)
                    DO UPDATE SET
                        encrypted_payload =
                            excluded.encrypted_payload,
                        updated_at = excluded.updated_at
                    WHERE partner_id = excluded.partner_id
                      AND shop = excluded.shop
                """, (
                    connection_id,
                    partner_id,
                    shop,
                    encrypted,
                    time.time()
                ))

                if cursor.rowcount != 1:
                    raise MerchantAuthError(
                        "Credential ownership conflict"
                    )

    def load(
        self, connection_id, partner_id, shop
    ):

        with closing(self.connect()) as conn:

            row = conn.execute("""
                SELECT encrypted_payload
                FROM merchant_credentials
                WHERE connection_id = ?
                  AND partner_id = ?
                  AND shop = ?
            """, (
                connection_id,
                partner_id,
                shop
            )).fetchone()

        if row is None:
            raise MerchantAuthError(
                "Merchant not authorised"
            )

        try:
            payload = json.loads(self.cipher.decrypt(row["encrypted_payload"]))
        except (InvalidToken, ValueError, TypeError):
            raise MerchantAuthError("Credential decryption failed") from None
        if not isinstance(payload, dict) or not isinstance(payload.get("credentials"), dict):
            raise MerchantAuthError("Invalid credential record")

        if (
            payload["connection_id"] != connection_id
            or payload["partner_id"] != partner_id
            or payload["shop"] != shop
        ):
            raise MerchantAuthError(
                "Credential identity conflict"
            )

        return payload["credentials"]


class MerchantOAuth:

    def __init__(
        self,
        client_id,
        client_secret,
        public_base_url,
        required_scopes,
        store,
        transport=None, trail=None
    ):

        parsed = urlsplit(public_base_url)

        if (
            parsed.scheme != "https"
            or not parsed.netloc
            or parsed.username
            or parsed.password
            or parsed.query
            or parsed.fragment
            or parsed.path not in ("", "/")
        ):
            raise ValueError(
                "HTTPS public origin required"
            )

        self.client_id = client_id
        self.client_secret = client_secret
        self.base_url = public_base_url.rstrip("/")
        self.required_scopes = set(required_scopes)
        self.store = store
        self.transport = transport
        self.trail = trail
        self.locks = {}

        if not self.required_scopes:
            raise ValueError("Scopes required")

        self.callback_url = (
            self.base_url
            + "/api/v1/integration/oauth/shopify/callback"
        )

    def lock(self, shop):

        return self.locks.setdefault(
            shop, asyncio.Lock()
        )

    def invite(self, connection):

        if (
            connection.provider != "SHOPIFY"
            or connection.status not in ("PENDING", "VERIFIED", "ACTIVE", "DRAINING")
            or not valid_shop(connection.store_id)
        ):
            raise MerchantAuthError(
                "Eligible Shopify connection required"
            )

        ticket = self.store.create_session(
            connection.connection_id,
            connection.partner_id,
            connection.store_id,
            "INVITE"
        )

        return (
            self.base_url
            + "/api/v1/integration/oauth/shopify/start?"
            + urlencode({"ticket": ticket})
        )

    def start(self, ticket):

        session = self.store.consume_session(
            ticket, "INVITE"
        )

        state = self.store.create_session(
            session["connection_id"],
            session["partner_id"],
            session["shop"],
            "CALLBACK"
        )

        params = {
            "client_id": self.client_id,
            "scope": ",".join(
                sorted(self.required_scopes)
            ),
            "redirect_uri": self.callback_url,
            "state": state
        }

        url = (
            f"https://{session['shop']}"
            "/admin/oauth/authorize?"
            + urlencode(params)
        )

        return url, state

    def validate_callback(
        self, pairs, browser_state
    ):

        params = dict(pairs)

        if len(params) != len(pairs):
            raise MerchantAuthError(
                "Duplicate callback parameters"
            )

        required = {
            "shop", "code", "state",
            "timestamp", "hmac"
        }

        if not required.issubset(params):
            raise MerchantAuthError(
                "Incomplete OAuth callback"
            )

        provided = params.pop("hmac")

        message = "&".join(
            f"{key}={value}"
            for key, value in sorted(params.items())
        )

        expected = hmac.new(
            self.client_secret.encode(),
            message.encode(),
            hashlib.sha256
        ).hexdigest()

        if not hmac.compare_digest(
            expected, provided
        ):
            raise MerchantAuthError(
                "Invalid callback signature"
            )

        if not valid_shop(params["shop"]):
            raise MerchantAuthError(
                "Invalid merchant shop"
            )

        if (
            not browser_state
            or not hmac.compare_digest(
                params["state"], browser_state
            )
        ):
            raise MerchantAuthError(
                "OAuth state mismatch"
            )

        try:

            timestamp = int(params["timestamp"])

        except ValueError:

            raise MerchantAuthError(
                "Invalid callback timestamp"
            )

        if abs(time.time() - timestamp) > 900:

            raise MerchantAuthError(
                "Expired callback"
            )

        return params

    def parse_tokens(self, response):

        try:

            access = response["access_token"]
            refresh = response["refresh_token"]

            expiry = int(response["expires_in"])

            refresh_expiry = int(
                response["refresh_token_expires_in"]
            )

            scopes = response["scope"]

        except (KeyError, ValueError, TypeError):

            raise MerchantAuthError(
                "Incomplete expiring token response"
            )

        if (
            not isinstance(access, str)
            or not access
            or not isinstance(refresh, str)
            or not refresh
            or expiry <= 0
            or refresh_expiry <= 0
        ):
            raise MerchantAuthError(
                "Invalid token response"
            )

        if not self.required_scopes.issubset(
            scope_set(scopes)
        ):
            raise MerchantAuthError(
                "Required permissions not granted"
            )

        return {
            "access_token": access,
            "refresh_token": refresh,
            "expires_at": time.time() + expiry,
            "refresh_expires_at":
                time.time() + refresh_expiry,
            "scope": scopes
        }

    async def token_request(self, shop, params):

        if not valid_shop(shop):
            raise MerchantAuthError(
                "Invalid Shopify shop"
            )

        try:

            async with httpx.AsyncClient(
                timeout=15,
                follow_redirects=False,
                transport=(self.transport if self.trail is None else
                           __import__("connector.api_trail", fromlist=["TrailTransport"]).TrailTransport(self.trail, self.transport))
            ) as client:

                response = await client.post(
                    f"https://{shop}"
                    "/admin/oauth/access_token",
                    data={
                        "client_id": self.client_id,
                        "client_secret":
                            self.client_secret,
                        **params
                    }
                )

                response.raise_for_status()

                data = response.json()

        except (httpx.HTTPError, ValueError):

            raise MerchantAuthError(
                "Token request failed; "
                "reauthorisation may be required"
            ) from None

        return self.parse_tokens(data)

    async def callback(
        self, pairs, browser_state,
        connection_loader
    ):

        params = self.validate_callback(
            pairs, browser_state
        )

        session = self.store.consume_session(
            params["state"],
            "CALLBACK",
            params["shop"]
        )

        connection = await connection_loader(
            session["partner_id"],
            session["connection_id"]
        )

        if (
            connection is None
            or connection.partner_id
                != session["partner_id"]
            or connection.connection_id
                != session["connection_id"]
            or connection.store_id
                != session["shop"]
            or connection.provider != "SHOPIFY"
            or connection.status not in ("PENDING", "VERIFIED", "ACTIVE", "DRAINING")
        ):
            raise MerchantAuthError(
                "Connection is no longer eligible"
            )

        async with self.lock(session["shop"]):

            from connector.api_trail import trace_context
            with trace_context(partner_id=session["partner_id"], connection_id=session["connection_id"]):
                credentials = await self.token_request(
                    session["shop"], {"code": params["code"], "expiring": "1"}
                )

            current = await connection_loader(session["partner_id"], session["connection_id"])
            if current != connection:
                raise MerchantAuthError("Connection changed during authorisation")

            self.store.save(
                session["connection_id"],
                session["partner_id"],
                session["shop"],
                credentials
            )

        return {
            "connection_id":
                session["connection_id"],
            "partner_id": session["partner_id"],
            "status": "AUTHORISED"
        }

    async def access_token(
        self,
        connection_id,
        partner_id,
        shop,
        rejected_token=None
    ):

        async with self.lock(shop):

            record = self.store.load(
                connection_id, partner_id, shop
            )

            rejected = (
                rejected_token is not None
                and record["access_token"]
                    == rejected_token
            )

            if (
                record["expires_at"]
                    > time.time() + 60
                and not rejected
            ):
                return record["access_token"]

            if (
                record["refresh_expires_at"]
                <= time.time()
            ):
                raise MerchantAuthError(
                    "Merchant reauthorisation required"
                )

            from connector.api_trail import trace_context
            with trace_context(partner_id=partner_id, connection_id=connection_id):
                updated = await self.token_request(
                    shop, {"grant_type": "refresh_token", "refresh_token": record["refresh_token"]}
                )

            self.store.save(
                connection_id,
                partner_id,
                shop,
                updated
            )

            return updated["access_token"]


class MerchantOfflineAuth:

    # Compatible with the existing ShopifyClient.

    def __init__(self, oauth, connection):

        self.oauth = oauth
        self.connection = connection
        self.shop = connection.store_id
        self.rejected_token = None

    async def get_token(self, http):

        try:

            token = await self.oauth.access_token(
                self.connection.connection_id,
                self.connection.partner_id,
                self.shop,
                self.rejected_token
            )

            self.rejected_token = None

            return token

        except MerchantAuthError as exc:

            raise AuthenticationError(
                "Merchant authentication unavailable"
            ) from exc

    async def invalidate(self, rejected_token):

        self.rejected_token = rejected_token
