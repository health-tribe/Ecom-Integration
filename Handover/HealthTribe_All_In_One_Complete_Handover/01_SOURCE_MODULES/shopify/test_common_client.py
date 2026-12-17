import asyncio
import httpx
import pytest

from connector.client import (
    ShopifyClient,
    ClientCredentialsAuth,
    APIError,
    UncertainWriteError,
    ReadRetriesExhausted
)

READ = "{ shop { id } }"
WRITE = "mutation { testMutation { id } }"

SHOP = "test.myshopify.com"


def make_client(handler):
    auth = ClientCredentialsAuth(
        SHOP, "dummy-id", "dummy-secret"
    )

    client = ShopifyClient(
        auth,
        transport=httpx.MockTransport(handler)
    )

    return auth, client


def token_response():
    return httpx.Response(
        200,
        json={
            "access_token": "synthetic-token",
            "expires_in": 86400
        }
    )


def success():
    return httpx.Response(
        200,
        json={"data": {"shop": {"id": "test-shop"}}}
    )


@pytest.fixture(autouse=True)
def fast_retries(monkeypatch):

    async def no_sleep(seconds):
        return None

    monkeypatch.setattr(asyncio, "sleep", no_sleep)


def test_token_reuse():

    async def run():
        def handler(request):
            if request.url.path.endswith("access_token"):
                return token_response()
            return success()

        auth, client = make_client(handler)

        async with client:
            for _ in range(3):
                await client.graphql(READ)

            assert auth.token_requests == 1
            assert client.request_count == 3

    asyncio.run(run())


def test_token_expiry():

    async def run():
        def handler(request):
            if request.url.path.endswith("access_token"):
                return token_response()
            return success()

        auth, client = make_client(handler)

        async with client:
            await client.graphql(READ)

            auth._expires_at = 0

            await client.graphql(READ)

            assert auth.token_requests == 2

    asyncio.run(run())


def test_concurrent_authentication():

    async def run():
        def handler(request):
            if request.url.path.endswith("access_token"):
                return token_response()
            return success()

        auth, client = make_client(handler)

        async with client:
            await asyncio.gather(
                *[client.graphql(READ) for _ in range(10)]
            )

            assert auth.token_requests == 1
            assert client.request_count == 10

    asyncio.run(run())


@pytest.mark.parametrize(
    "failure",
    ["timeout", "401", "429", "503", "throttled"]
)
def test_read_recovery(failure):

    async def run():
        calls = 0

        def handler(request):
            nonlocal calls

            if request.url.path.endswith("access_token"):
                return token_response()

            calls += 1

            if calls > 1:
                return success()

            if failure == "timeout":
                raise httpx.ReadTimeout(
                    "Simulated timeout", request=request
                )

            if failure == "throttled":
                return httpx.Response(
                    200,
                    json={
                        "errors": [{
                            "message": "Throttled",
                            "extensions": {
                                "code": "THROTTLED"
                            }
                        }]
                    }
                )

            return httpx.Response(int(failure))

        auth, client = make_client(handler)

        async with client:
            result = await client.graphql(READ)

            assert result["shop"]["id"] == "test-shop"
            assert client.request_count == 2

            if failure == "401":
                assert auth.token_requests == 2
            else:
                assert auth.token_requests == 1

    asyncio.run(run())


def test_permanent_graphql_error():

    async def run():
        def handler(request):
            if request.url.path.endswith("access_token"):
                return token_response()

            return httpx.Response(
                200,
                json={
                    "errors": [{
                        "message": "Access denied",
                        "extensions": {
                            "code": "ACCESS_DENIED"
                        }
                    }]
                }
            )

        auth, client = make_client(handler)

        async with client:
            with pytest.raises(APIError):
                await client.graphql(READ)

            assert client.request_count == 1

    asyncio.run(run())


def test_mutation_timeout_no_retry():

    async def run():
        def handler(request):
            if request.url.path.endswith("access_token"):
                return token_response()

            raise httpx.ReadTimeout(
                "Simulated mutation timeout",
                request=request
            )

        auth, client = make_client(handler)

        async with client:
            with pytest.raises(UncertainWriteError):
                await client.graphql(WRITE)

            assert client.request_count == 1

    asyncio.run(run())


def test_retry_limit():

    async def run():
        def handler(request):
            if request.url.path.endswith("access_token"):
                return token_response()

            raise httpx.ReadTimeout(
                "Persistent timeout",
                request=request
            )

        auth, client = make_client(handler)

        async with client:
            with pytest.raises(ReadRetriesExhausted):
                await client.graphql(READ)

            assert client.request_count == 3

    asyncio.run(run())
