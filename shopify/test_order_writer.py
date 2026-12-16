import asyncio
import pytest

from connector.order_writer import ShopifyOrderWriter


class FakeExecutor:

    def __init__(self):
        self.calls = []

    async def execute(self, **kwargs):

        self.calls.append(kwargs)

        return {
            "status": "SUCCEEDED",
            "external_id": "synthetic-order",
            "executed": True
        }


def order_payload():

    return {
        "test": True,
        "currency": "INR",
        "shippingAddress": {
            "address1": "Synthetic test address"
        },
        "lineItems": [{
            "variantId": "gid://shopify/ProductVariant/123",
            "quantity": 1,
            "requiresShipping": True,
            "priceSet": {
                "shopMoney": {
                    "amount": "649.00",
                    "currencyCode": "INR"
                }
            }
        }]
    }


def execute(writer, payload, **kwargs):

    return asyncio.run(
        writer.create_order(
            "OP-001",
            "HT-SYNTHETIC-001",
            payload,
            **kwargs
        )
    )


def test_order_creation():

    executor = FakeExecutor()
    writer = ShopifyOrderWriter(executor)

    result = execute(writer, order_payload())

    assert result["status"] == "SUCCEEDED"

    request = executor.calls[0]

    assert request["operation_type"] == "CREATE_ORDER"

    assert request["variables"]["order"][
        "sourceIdentifier"
    ] == "HT-SYNTHETIC-001"

    assert request["variables"]["options"][
        "sendReceipt"
    ] is False


def test_input_not_modified():

    writer = ShopifyOrderWriter(FakeExecutor())

    payload = order_payload()

    execute(writer, payload)

    assert "sourceIdentifier" not in payload


def test_non_test_order_rejected():

    writer = ShopifyOrderWriter(FakeExecutor())

    payload = order_payload()
    payload["test"] = False

    with pytest.raises(ValueError):
        execute(writer, payload)


def test_invalid_quantity():

    writer = ShopifyOrderWriter(FakeExecutor())

    payload = order_payload()
    payload["lineItems"][0]["quantity"] = 0

    with pytest.raises(ValueError):
        execute(writer, payload)


def test_missing_shipping_requirement():

    writer = ShopifyOrderWriter(FakeExecutor())

    payload = order_payload()

    del payload["lineItems"][0]["requiresShipping"]

    with pytest.raises(ValueError):
        execute(writer, payload)


def test_missing_shipping_address():

    writer = ShopifyOrderWriter(FakeExecutor())

    payload = order_payload()

    del payload["shippingAddress"]

    with pytest.raises(ValueError):
        execute(writer, payload)


def test_invalid_inventory_behaviour():

    writer = ShopifyOrderWriter(FakeExecutor())

    with pytest.raises(ValueError):
        execute(
            writer,
            order_payload(),
            inventory_behaviour="INVALID"
        )


def test_inventory_deduction():

    executor = FakeExecutor()
    writer = ShopifyOrderWriter(executor)

    execute(
        writer,
        order_payload(),
        inventory_behaviour="DECREMENT_OBEYING_POLICY"
    )

    assert executor.calls[0]["variables"]["options"][
        "inventoryBehaviour"
    ] == "DECREMENT_OBEYING_POLICY"
