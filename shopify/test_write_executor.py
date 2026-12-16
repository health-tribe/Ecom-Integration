import asyncio
import pytest

from types import SimpleNamespace

from connector.operations import (
    OperationLedger,
    OperationConflict
)

from connector.write_executor import (
    ProtectedWriteExecutor
)


MUTATION = """
mutation TestOrder {
  orderCreate {
    order { id }
    userErrors { message }
  }
}
"""

VARIABLES = {
    "reference": "HT-SYNTHETIC-001",
    "amount": "649.00"
}


class FakeClient:

    def __init__(self, mode="success"):

        self.mode = mode
        self.calls = 0

        self.auth = SimpleNamespace(
            shop="test.myshopify.com"
        )

    async def graphql(self, query, variables):

        self.calls += 1

        await asyncio.sleep(0.01)

        if self.mode == "timeout":
            raise TimeoutError("Synthetic timeout")

        if self.mode == "cancelled":
            raise asyncio.CancelledError()

        if self.mode == "invalid":
            return {}

        if self.mode == "business_error":

            return {
                "orderCreate": {
                    "order": None,
                    "userErrors": [
                        {"message": "Invalid order"}
                    ]
                }
            }

        return {
            "orderCreate": {
                "order": {
                    "id": "external-order-001"
                },
                "userErrors": []
            }
        }


@pytest.fixture
def ledger(tmp_path):

    return OperationLedger(
        tmp_path / "operations.db"
    )


async def execute(executor, variables=None):

    return await executor.execute(
        operation_id="OP-001",
        operation_type="CREATE_ORDER",
        mutation=MUTATION,
        variables=(
            VARIABLES
            if variables is None
            else variables
        ),
        result_field="orderCreate",
        resource_field="order"
    )


def test_successful_write(ledger):

    async def run():

        client = FakeClient()

        executor = ProtectedWriteExecutor(
            client, ledger, "P1"
        )

        result = await execute(executor)

        assert result["status"] == "SUCCEEDED"
        assert result["executed"] is True
        assert client.calls == 1

    asyncio.run(run())


def test_duplicate_write(ledger):

    async def run():

        client = FakeClient()

        executor = ProtectedWriteExecutor(
            client, ledger, "P1"
        )

        first = await execute(executor)
        second = await execute(executor)

        assert first["external_id"] == second["external_id"]
        assert second["executed"] is False
        assert client.calls == 1

    asyncio.run(run())


def test_concurrent_writes(ledger):

    async def run():

        client = FakeClient()

        executor = ProtectedWriteExecutor(
            client, ledger, "P1"
        )

        results = await asyncio.gather(
            *[execute(executor) for _ in range(10)]
        )

        assert client.calls == 1

        assert sum(
            r["executed"] for r in results
        ) == 1

    asyncio.run(run())


@pytest.mark.parametrize(
    "mode",
    ["timeout", "invalid", "business_error"]
)
def test_uncertain_write(ledger, mode):

    async def run():

        client = FakeClient(mode)

        executor = ProtectedWriteExecutor(
            client, ledger, "P1"
        )

        first = await execute(executor)
        second = await execute(executor)

        assert first["status"] == "UNCERTAIN"
        assert second["status"] == "UNCERTAIN"
        assert second["executed"] is False
        assert client.calls == 1

    asyncio.run(run())


def test_changed_payload(ledger):

    async def run():

        client = FakeClient()

        executor = ProtectedWriteExecutor(
            client, ledger, "P1"
        )

        await execute(executor)

        with pytest.raises(OperationConflict):

            await execute(
                executor, {"amount": "999.00"}
            )

        assert client.calls == 1

    asyncio.run(run())


def test_restart_protection(ledger):

    async def run():

        first_client = FakeClient()

        first = ProtectedWriteExecutor(
            first_client, ledger, "P1"
        )

        await execute(first)

        second_client = FakeClient()

        restarted = ProtectedWriteExecutor(
            second_client,
            OperationLedger(ledger.db_path),
            "P1"
        )

        result = await execute(restarted)

        assert result["executed"] is False
        assert result["status"] == "SUCCEEDED"
        assert second_client.calls == 0

    asyncio.run(run())


def test_cancelled_write(ledger):

    async def run():

        client = FakeClient("cancelled")

        executor = ProtectedWriteExecutor(
            client, ledger, "P1"
        )

        with pytest.raises(asyncio.CancelledError):
            await execute(executor)

        result = await execute(executor)

        assert result["status"] == "UNCERTAIN"
        assert result["executed"] is False
        assert client.calls == 1

    asyncio.run(run())
