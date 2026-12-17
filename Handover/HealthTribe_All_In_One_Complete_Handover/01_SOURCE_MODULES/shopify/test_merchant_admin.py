import asyncio
import hashlib
import hmac
import time

import httpx
import pytest

from cryptography.fernet import Fernet

from fastapi import FastAPI
from fastapi.testclient import TestClient

from types import SimpleNamespace

from connector.merchant_auth import (
    MerchantCredentialStore,
    MerchantOAuth,
    MerchantAuthError
)

from connector.admin_api import (
    create_admin_router,
    AdminPrincipal
)

from connector.integration_contracts import (
    IntegrationConnection,
    PartnerIdentity
)


SHOP = "test.myshopify.com"
SECRET = "synthetic-secret"


def connection():

    return IntegrationConnection(
        "C1",
        "P1",
        "SHOPIFY",
        SHOP,
        "PENDING",
        ""
    )


def token_response():

    return {
        "access_token": "synthetic-access-token",
        "refresh_token": "synthetic-refresh-token",
        "expires_in": 3600,
        "refresh_token_expires_in": 7776000,
        "scope": "write_orders"
    }


@pytest.fixture
def oauth(tmp_path):

    store = MerchantCredentialStore(
        tmp_path / "credentials.db",
        Fernet.generate_key()
    )

    return MerchantOAuth(
        "synthetic-client",
        SECRET,
        "https://integration.example.test",
        {"write_orders"},
        store,
        transport=httpx.MockTransport(
            lambda request: httpx.Response(
                200, json=token_response()
            )
        )
    )


def callback_params(state, shop=SHOP):

    params = {
        "shop": shop,
        "state": state,
        "code": "synthetic-code",
        "timestamp": str(int(time.time()))
    }

    message = "&".join(
        f"{key}={value}"
        for key, value in sorted(params.items())
    )

    params["hmac"] = hmac.new(
        SECRET.encode(),
        message.encode(),
        hashlib.sha256
    ).hexdigest()

    return list(params.items())


def new_state(oauth):

    invite = oauth.invite(connection())

    ticket = invite.split("ticket=")[1]

    url, state = oauth.start(ticket)

    return state


async def load_connection(partner_id, connection_id):

    return connection()


def authorise(oauth):

    state = new_state(oauth)

    return asyncio.run(
        oauth.callback(
            callback_params(state),
            state,
            load_connection
        )
    )


def test_invite_and_start(oauth):

    invite = oauth.invite(connection())

    url, state = oauth.start(
        invite.split("ticket=")[1]
    )

    assert url.startswith(
        f"https://{SHOP}/admin/oauth/authorize?"
    )

    assert state


def test_invite_single_use(oauth):

    invite = oauth.invite(connection())

    ticket = invite.split("ticket=")[1]

    oauth.start(ticket)

    with pytest.raises(MerchantAuthError):
        oauth.start(ticket)


def test_valid_callback(oauth):

    result = authorise(oauth)

    assert result["status"] == "AUTHORISED"

    assert "access_token" not in result


def test_invalid_hmac(oauth):

    state = new_state(oauth)

    params = dict(callback_params(state))

    params["hmac"] = "invalid"

    with pytest.raises(MerchantAuthError):

        oauth.validate_callback(
            list(params.items()), state
        )


def test_wrong_browser_state(oauth):

    state = new_state(oauth)

    with pytest.raises(MerchantAuthError):

        oauth.validate_callback(
            callback_params(state),
            "wrong-state"
        )


def test_wrong_shop(oauth):

    state = new_state(oauth)

    with pytest.raises(MerchantAuthError):

        asyncio.run(
            oauth.callback(
                callback_params(
                    state,
                    "other.myshopify.com"
                ),
                state,
                load_connection
            )
        )


def test_duplicate_callback_parameters(oauth):

    state = new_state(oauth)

    params = callback_params(state)

    params.append(("shop", SHOP))

    with pytest.raises(MerchantAuthError):

        oauth.validate_callback(params, state)


def test_callback_replay_blocked(oauth):

    state = new_state(oauth)

    async def run():

        await oauth.callback(
            callback_params(state),
            state,
            load_connection
        )

        with pytest.raises(MerchantAuthError):

            await oauth.callback(
                callback_params(state),
                state,
                load_connection
            )

    asyncio.run(run())


def test_missing_scope(oauth):

    data = token_response()
    data["scope"] = "read_products"

    with pytest.raises(MerchantAuthError):

        oauth.parse_tokens(data)


def test_expiring_token_required(oauth):

    data = token_response()

    del data["refresh_token"]

    with pytest.raises(MerchantAuthError):

        oauth.parse_tokens(data)


def test_credential_encryption(oauth):

    authorise(oauth)

    with oauth.store.connect() as conn:

        raw = conn.execute("""
            SELECT encrypted_payload
            FROM merchant_credentials
        """).fetchone()[0]

    assert b"synthetic-access-token" not in raw
    assert b"synthetic-refresh-token" not in raw


def test_credential_partner_isolation(oauth):

    authorise(oauth)

    with pytest.raises(MerchantAuthError):

        oauth.store.load(
            "C1", "OTHER-PARTNER", SHOP
        )


def test_cached_token(oauth):

    authorise(oauth)

    token = asyncio.run(
        oauth.access_token("C1", "P1", SHOP)
    )

    assert token == "synthetic-access-token"


def test_expired_token_refresh(oauth):

    authorise(oauth)

    record = oauth.store.load(
        "C1", "P1", SHOP
    )

    record["expires_at"] = 0

    oauth.store.save(
        "C1", "P1", SHOP, record
    )

    calls = []

    def handler(request):

        calls.append(request)

        data = token_response()

        data["access_token"] = (
            "refreshed-access-token"
        )

        return httpx.Response(200, json=data)

    oauth.transport = httpx.MockTransport(handler)

    token = asyncio.run(
        oauth.access_token("C1", "P1", SHOP)
    )

    assert token == "refreshed-access-token"
    assert len(calls) == 1


def test_refresh_expiry_requires_reauth(oauth):

    authorise(oauth)

    record = oauth.store.load(
        "C1", "P1", SHOP
    )

    record["expires_at"] = 0
    record["refresh_expires_at"] = 0

    oauth.store.save(
        "C1", "P1", SHOP, record
    )

    with pytest.raises(MerchantAuthError):

        asyncio.run(
            oauth.access_token(
                "C1", "P1", SHOP
            )
        )


class FakePartners:

    async def get_partner(self, partner_id):

        if partner_id == "P1":
            return PartnerIdentity("P1", True)

        return None


class FakeConnections:

    async def get_connection(
        self, partner_id, connection_id
    ):

        if (
            partner_id == "P1"
            and connection_id == "C1"
        ):
            return connection()

        return None

    async def register_pending(
        self, request, actor_id
    ):

        return IntegrationConnection(
            "C1",
            request.partner_id,
            request.provider,
            request.store_id,
            "PENDING",
            ""
        )


class FakeIncidents:

    def list_open(self, partner_id=None):

        return [{
            "id": "INC1",
            "partner_id": partner_id,
            "status": "OPEN"
        }]

    def get(self, incident_id):

        return {
            "id": incident_id,
            "partner_id": "P1",
            "assigned_to": "ADMIN1",
            "responsible_team": "OPERATIONS"
        }

    def history(self, incident_id):

        return []


def api_client(
    oauth,
    role=None,
    partner_ids=frozenset({"P1"})
):

    kwargs = {}

    if role is not None:

        async def identity():

            return AdminPrincipal(
                "ADMIN1",
                role,
                partner_ids
            )

        kwargs["admin_dependency"] = identity

    app = FastAPI()

    app.include_router(
        create_admin_router(
            partners=FakePartners(),
            connections=FakeConnections(),
            oauth=oauth,
            incidents=FakeIncidents(),
            recovery=SimpleNamespace(),
            **kwargs
        )
    )

    return TestClient(
        app,
        base_url="https://integration.example.test"
    )


BASE = "/api/v1/integration/partners/P1"


def test_default_admin_access_denied(oauth):

    with api_client(oauth) as client:

        response = client.get(
            BASE + "/incidents"
        )

        assert response.status_code == 401


def test_admin_registration(oauth):

    with api_client(
        oauth, "OPERATIONS_ADMIN"
    ) as client:

        response = client.post(
            BASE + "/integrations",
            json={
                "provider": "SHOPIFY",
                "store_id": SHOP
            }
        )

        assert response.status_code == 201

        assert response.json()["status"] == (
            "PENDING"
        )


def test_customer_care_cannot_register(oauth):

    with api_client(
        oauth, "CUSTOMER_CARE"
    ) as client:

        response = client.post(
            BASE + "/integrations",
            json={
                "provider": "SHOPIFY",
                "store_id": SHOP
            }
        )

        assert response.status_code == 403


def test_cross_partner_access_blocked(oauth):

    with api_client(
        oauth,
        "SUPER_ADMIN",
        frozenset({"P2"})
    ) as client:

        response = client.get(
            BASE + "/incidents"
        )

        assert response.status_code == 403


def test_incident_listing(oauth):

    with api_client(
        oauth, "OPERATIONS_ADMIN"
    ) as client:

        response = client.get(
            BASE + "/incidents"
        )

        assert response.status_code == 200

        assert response.json()[0]["id"] == (
            "INC1"
        )


def test_authorization_url(oauth):

    with api_client(
        oauth, "OPERATIONS_ADMIN"
    ) as client:

        response = client.post(
            BASE + "/integrations/C1/authorize"
        )

        assert response.status_code == 200

        assert "authorization_url" in (
            response.json()
        )


def test_status_does_not_expose_tokens(oauth):

    authorise(oauth)

    with api_client(
        oauth, "TECHNICAL_ADMIN"
    ) as client:

        response = client.get(
            BASE + "/integrations/C1/status"
        )

        assert response.status_code == 200

        assert response.json()[
            "merchant_authorised"
        ] is True

        assert "synthetic-access-token" not in (
            response.text
        )


def test_invalid_connection(oauth):

    with api_client(
        oauth, "OPERATIONS_ADMIN"
    ) as client:

        response = client.get(
            BASE + "/integrations/UNKNOWN/status"
        )

        assert response.status_code == 404
