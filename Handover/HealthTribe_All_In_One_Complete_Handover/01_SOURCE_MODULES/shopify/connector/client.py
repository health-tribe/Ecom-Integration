import asyncio
import random
import re
import time

import httpx


class ShopifyError(Exception):
    pass


class AuthenticationError(ShopifyError):
    pass


class APIError(ShopifyError):
    pass


class ReadRetriesExhausted(ShopifyError):
    pass


class UncertainWriteError(ShopifyError):
    pass


class ClientCredentialsAuth:

    def __init__(self, shop, client_id, client_secret):

        if not re.fullmatch(
            r"[a-z0-9][a-z0-9-]*\.myshopify\.com",
            shop
        ):
            raise ValueError("Invalid Shopify domain")

        self.shop = shop
        self.client_id = client_id
        self.client_secret = client_secret

        self._token = None
        self._expires_at = 0
        self._lock = asyncio.Lock()

        self.token_requests = 0

    async def get_token(self, http):

        async with self._lock:

            if (
                self._token
                and time.monotonic() < self._expires_at
            ):
                return self._token

            try:
                response = await http.post(
                    f"https://{self.shop}/admin/oauth/access_token",
                    data={
                        "grant_type": "client_credentials",
                        "client_id": self.client_id,
                        "client_secret": self.client_secret
                    }
                )

                response.raise_for_status()

                data = response.json()

                token = data["access_token"]
                expiry = int(data["expires_in"])

                if not token or expiry <= 0:
                    raise ValueError("Invalid token response")

            except (
                httpx.HTTPError,
                ValueError,
                KeyError,
                TypeError
            ):
                raise AuthenticationError(
                    "Shopify token acquisition failed"
                ) from None

            self._token = token

            self._expires_at = (
                time.monotonic()
                + max(1, expiry - 300)
            )

            self.token_requests += 1

            return self._token

    async def invalidate(self, rejected_token):

        async with self._lock:

            if self._token == rejected_token:
                self._token = None
                self._expires_at = 0


class ShopifyClient:

    def __init__(
        self, auth, api_version="2026-10",
        transport=None, trail=None
    ):

        self.auth = auth
        self.api_version = api_version

        self.url = (
            f"https://{auth.shop}/admin/api/"
            f"{api_version}/graphql.json"
        )

        trail = trail if trail is not None else getattr(getattr(auth, "oauth", None), "trail", None)
        if trail is not None:
            from connector.api_trail import TrailTransport
            transport = TrailTransport(trail, transport, connection=getattr(auth, "connection", None))

        self.http = httpx.AsyncClient(
            timeout=httpx.Timeout(
                connect=5,
                read=15,
                write=10,
                pool=5
            ),
            limits=httpx.Limits(
                max_connections=10,
                max_keepalive_connections=5
            ),
            follow_redirects=False,
            transport=transport
        )

        self.request_count = 0

    async def __aenter__(self):
        return self

    async def __aexit__(self, *args):
        await self.http.aclose()

    async def graphql(self, query, variables=None):

        operation = query.lstrip()

        if operation.startswith("query") or operation.startswith("{"):
            is_write = False

        elif operation.startswith("mutation"):
            is_write = True

        else:
            raise ValueError("Unsupported GraphQL operation")

        attempts = 1 if is_write else 3

        for attempt in range(attempts):

            token = await self.auth.get_token(self.http)

            delay = min(8, 2 ** attempt)
            delay += random.uniform(0, 0.5)

            try:
                self.request_count += 1

                response = await self.http.post(
                    self.url,
                    json={
                        "query": query,
                        "variables": variables or {}
                    },
                    headers={
                        "X-Shopify-Access-Token": token
                    }
                )

                if response.status_code == 401:

                    await self.auth.invalidate(token)

                    if is_write:
                        raise UncertainWriteError(
                            "Write not confirmed. Reconcile first."
                        )

                elif response.status_code == 429:

                    retry_after = response.headers.get(
                        "Retry-After"
                    )

                    if retry_after:
                        try:
                            delay = max(
                                delay, float(retry_after)
                            )
                        except ValueError:
                            pass

                    if is_write:
                        raise UncertainWriteError(
                            "Write throttled. Reconcile first."
                        )

                elif response.status_code >= 500:

                    if is_write:
                        raise UncertainWriteError(
                            "Write outcome uncertain."
                        )

                else:

                    response.raise_for_status()

                    payload = response.json()

                    errors = payload.get("errors") or []

                    if errors:

                        codes = {
                            e.get("extensions", {}).get("code")
                            for e in errors
                        }

                        if is_write:
                            raise UncertainWriteError(
                                "GraphQL write returned errors. "
                                "Reconcile before retrying."
                            )

                        if not codes.issubset({
                            "THROTTLED",
                            "INTERNAL_SERVER_ERROR"
                        }):
                            raise APIError(
                                "GraphQL request rejected"
                            )

                    elif payload.get("data") is not None:

                        return payload["data"]

                    else:
                        raise APIError(
                            "Missing GraphQL response data"
                        )

            except (
                httpx.TransportError,
                ValueError
            ):

                if is_write:
                    raise UncertainWriteError(
                        "Write response unavailable. "
                        "Reconciliation required."
                    ) from None

            except httpx.HTTPStatusError:

                if is_write:
                    raise UncertainWriteError(
                        "Write rejected or unconfirmed."
                    ) from None

                raise APIError(
                    "Shopify HTTP request rejected"
                ) from None

            if attempt + 1 < attempts:

                if delay > 30:
                    raise ReadRetriesExhausted(
                        "Server retry delay exceeds local budget"
                    )

                await asyncio.sleep(delay)

        raise ReadRetriesExhausted(
            "Shopify read attempts exhausted"
        )
