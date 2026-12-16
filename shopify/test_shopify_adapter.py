import asyncio
import pytest

from dataclasses import replace
from types import SimpleNamespace
from unittest.mock import AsyncMock

from connector.integration_contracts import (
    IntegrationConnection
)
from connector.shopify_adapter import ShopifyAdapter
from connector.operations import OperationLedger


@pytest.fixture
def connection():

    return IntegrationConnection(
        connection_id="C1",
        partner_id="P1",
        provider="SHOPIFY",
        store_id="test.myshopify.com",
        status="ACTIVE",
        credential_reference="TEST-SECRET-REFERENCE"
    )


@pytest.fixture
def client():

    return SimpleNamespace(
        auth=SimpleNamespace(
            shop="test.myshopify.com"
        ),
        graphql=AsyncMock(),
        http=SimpleNamespace(
            aclose=AsyncMock()
        )
    )


@pytest.fixture
def adapter(tmp_path, connection, client):

    ledger = OperationLedger(
        tmp_path / "operations.db"
    )

    return ShopifyAdapter(
        client, ledger, connection
    )


@pytest.mark.parametrize(
    "method,args",
    [
        ("get_shop", ()),
        ("get_catalogue_page", (25, "CURSOR1")),
        ("get_inventory", ("VARIANT1",)),
        ("get_order", ("ORDER1",)),
        ("get_shipments", ("ORDER1",)),
        ("get_returns", ("ORDER1",))
    ]
)
def test_read_delegation(adapter, method, args):

    expected = {"result": "OK"}

    mocked = AsyncMock(return_value=expected)

    setattr(adapter.commerce, method, mocked)

    result = asyncio.run(
        getattr(adapter, method)(*args)
    )

    assert result == expected

    mocked.assert_awaited_once_with(*args)


@pytest.mark.parametrize(
    "component,method,kwargs",
    [
        (
            "orders",
            "create_order",
            {
                "operation_id": "OP1",
                "order_reference": "HT-TEST-001",
                "order": {}
            }
        ),
        (
            "cancellations",
            "cancel_order",
            {
                "operation_id": "OP2",
                "order_id": "ORDER1",
                "reference": "HT-TEST-001",
                "restock": True,
                "refund": True
            }
        ),
        (
            "after_sales",
            "create_refund",
            {
                "operation_id": "OP3",
                "order_id": "ORDER1",
                "reference": "HT-TEST-001",
                "line_item_id": "LINE1",
                "quantity": 1,
                "amount": "649.00"
            }
        ),
        (
            "after_sales",
            "create_return",
            {
                "operation_id": "OP4",
                "order_id": "ORDER1",
                "reference": "HT-TEST-001",
                "fulfillment_line_item_id": "LINE1",
                "quantity": 1
            }
        )
    ]
)
def test_write_delegation(
    adapter, component, method, kwargs
):

    expected = {"status": "SUCCEEDED"}

    mocked = AsyncMock(return_value=expected)

    setattr(
        getattr(adapter, component),
        method,
        mocked
    )

    result = asyncio.run(
        getattr(adapter, method)(**kwargs)
    )

    assert result == expected

    mocked.assert_awaited_once_with(**kwargs)


def test_inactive_connection_blocked(
    tmp_path, connection, client
):

    with pytest.raises(ValueError):

        ShopifyAdapter(
            client,
            OperationLedger(tmp_path / "ops.db"),
            replace(connection, status="DRAINING")
        )


def test_wrong_provider_blocked(
    tmp_path, connection, client
):

    with pytest.raises(ValueError):

        ShopifyAdapter(
            client,
            OperationLedger(tmp_path / "ops.db"),
            replace(connection, provider="UNIWARE")
        )


def test_wrong_store_blocked(
    tmp_path, connection, client
):

    with pytest.raises(ValueError):

        ShopifyAdapter(
            client,
            OperationLedger(tmp_path / "ops.db"),
            replace(
                connection,
                store_id="other.myshopify.com"
            )
        )


def test_client_close(adapter, client):

    asyncio.run(adapter.close())

    client.http.aclose.assert_awaited_once()


def test_shared_protected_executor(adapter):

    assert adapter.orders.executor is adapter.executor

    assert (
        adapter.cancellations.executor
        is adapter.executor
    )

    assert (
        adapter.after_sales.executor
        is adapter.executor
    )


def test_adapter_blocks_real_order_reference(adapter):

    with pytest.raises(ValueError):

        asyncio.run(
            adapter.create_order(
                operation_id="OP-REAL",
                order_reference="REAL-ORDER-001",
                order={}
            )
        )

    adapter.client.graphql.assert_not_awaited()
