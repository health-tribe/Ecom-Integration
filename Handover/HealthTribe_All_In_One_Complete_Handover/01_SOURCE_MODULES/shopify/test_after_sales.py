import asyncio
import pytest

from types import SimpleNamespace

from connector.after_sales import ShopifyAfterSales


class FakeClient:

    def __init__(self):

        self.auth = SimpleNamespace(
            shop="test.myshopify.com"
        )

        self.gateway = "Health Tribe Test"
        self.delivery_status = "DELIVERED"
        self.return_quantity = 1

    async def graphql(self, query, variables):

        if "returnableFulfillments" in query:

            return {
                "returnableFulfillments": {
                    "pageInfo": {
                        "hasNextPage": False
                    },
                    "nodes": [{
                        "fulfillment": {
                            "id": "F1",
                            "displayStatus":
                                self.delivery_status
                        },
                        "returnableFulfillmentLineItems": {
                            "pageInfo": {
                                "hasNextPage": False
                            },
                            "nodes": [{
                                "quantity":
                                    self.return_quantity,
                                "fulfillmentLineItem": {
                                    "id": "FL1"
                                }
                            }]
                        }
                    }]
                }
            }

        return {
            "order": {
                "test": True,
                "transactions": [{
                    "id": "PAYMENT1",
                    "kind": "SALE",
                    "status": "SUCCESS",
                    "gateway": self.gateway,
                    "test": True,
                    "amountSet": {
                        "shopMoney": {
                            "amount": "708.00",
                            "currencyCode": "INR"
                        }
                    }
                }]
            }
        }


class FakeExecutor:

    def __init__(self):

        self.client = FakeClient()
        self.partner_id = "PARTNER1"
        self.calls = []

    async def execute(self, **kwargs):

        self.calls.append(kwargs)

        return {
            "status": "SUCCEEDED",
            "external_id": "EXTERNAL1",
            "executed": True
        }


class FakeCommerce:

    def __init__(self):

        self.test = True
        self.refunded = "0.00"
        self.cancelled = None

    async def get_order(self, order_id):

        return {
            "test": self.test,
            "sourceIdentifier": "HT-TEST",
            "cancelledAt": self.cancelled,
            "totalPriceSet": {
                "shopMoney": {
                    "amount": "708.00",
                    "currencyCode": "INR"
                }
            },
            "totalReceivedSet": {
                "shopMoney": {
                    "amount": "708.00"
                }
            },
            "totalRefundedSet": {
                "shopMoney": {
                    "amount": self.refunded
                }
            },
            "lineItems": {
                "pageInfo": {
                    "hasNextPage": False
                },
                "nodes": [{
                    "id": "LINE1",
                    "quantity": 1
                }]
            }
        }


@pytest.fixture
def components():

    executor = FakeExecutor()
    commerce = FakeCommerce()

    return (
        ShopifyAfterSales(executor, commerce),
        executor,
        commerce
    )


def refund(service, amount="649.00", quantity=1):

    return asyncio.run(
        service.create_refund(
            "REFUND1", "ORDER1", "HT-TEST",
            "LINE1", quantity, amount
        )
    )


def physical_return(service, quantity=1):

    return asyncio.run(
        service.create_return(
            "RETURN1", "ORDER1", "HT-TEST",
            "FL1", quantity
        )
    )


def test_refund_creation(components):

    service, executor, commerce = components

    assert refund(service)["status"] == "SUCCEEDED"

    request = executor.calls[0]["variables"]["input"]

    assert request["allowOverRefunding"] is False
    assert request["notify"] is False
    assert request["transactions"][0]["amount"] == "649.00"


def test_no_restock(components):

    service, executor, commerce = components

    refund(service)

    assert executor.calls[0]["variables"]["input"][
        "refundLineItems"
    ][0]["restockType"] == "NO_RESTOCK"


def test_stable_idempotency_key(components):

    service, executor, commerce = components

    refund(service)
    refund(service)

    assert executor.calls[0]["variables"]["key"] == (
        executor.calls[1]["variables"]["key"]
    )


def test_over_refund_blocked(components):

    service, executor, commerce = components

    commerce.refunded = "100.00"

    with pytest.raises(ValueError):
        refund(service)

    assert not executor.calls


def test_real_payment_blocked(components):

    service, executor, commerce = components

    executor.client.gateway = "Real Payment Gateway"

    with pytest.raises(ValueError):
        refund(service)


def test_real_order_blocked(components):

    service, executor, commerce = components

    commerce.test = False

    with pytest.raises(ValueError):
        refund(service)


def test_invalid_refund_amount(components):

    service, executor, commerce = components

    with pytest.raises(ValueError):
        refund(service, amount="-1.00")


def test_invalid_refund_quantity(components):

    service, executor, commerce = components

    with pytest.raises(ValueError):
        refund(service, quantity=2)


def test_return_creation(components):

    service, executor, commerce = components

    assert physical_return(service)["status"] == "SUCCEEDED"

    assert executor.calls[0]["operation_type"] == (
        "CREATE_RETURN"
    )


def test_undelivered_return_blocked(components):

    service, executor, commerce = components

    executor.client.delivery_status = "IN_TRANSIT"

    with pytest.raises(ValueError):
        physical_return(service)


def test_excess_return_quantity_blocked(components):

    service, executor, commerce = components

    with pytest.raises(ValueError):
        physical_return(service, quantity=2)


def test_cancelled_order_blocked(components):

    service, executor, commerce = components

    commerce.cancelled = "2026-12-15T00:00:00Z"

    with pytest.raises(ValueError):
        physical_return(service)
