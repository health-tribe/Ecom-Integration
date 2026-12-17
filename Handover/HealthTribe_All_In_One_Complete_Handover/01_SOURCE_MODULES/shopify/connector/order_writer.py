import copy

from connector.write_executor import ProtectedWriteExecutor


ORDER_CREATE = """
mutation CreateOrder(
  $order: OrderCreateOrderInput!,
  $options: OrderCreateOptionsInput
) {
  orderCreate(order: $order, options: $options) {
    order {
      id
      name
      test
      sourceIdentifier
      displayFinancialStatus
      displayFulfillmentStatus
      totalPriceSet {
        shopMoney {
          amount
          currencyCode
        }
      }
    }
    userErrors {
      field
      message
    }
  }
}
"""


class ShopifyOrderWriter:

    def __init__(self, executor, test_mode=True):
        self.executor = executor
        self.test_mode = test_mode

    async def create_order(
        self, operation_id, order_reference,
        order, inventory_behaviour=None
    ):

        if not operation_id or not order_reference:
            raise ValueError("Order identity required")

        order = copy.deepcopy(order)

        if self.test_mode is not True:
            raise ValueError(
                "Production order creation not enabled"
            )

        if order.get("test") is not True:
            raise ValueError("Only test orders permitted")

        existing_reference = order.get("sourceIdentifier")

        if (
            existing_reference
            and existing_reference != order_reference
        ):
            raise ValueError("Order reference mismatch")

        order["sourceIdentifier"] = order_reference

        items = order.get("lineItems")

        if not isinstance(items, list) or not items:
            raise ValueError("Order items required")

        for item in items:

            if not item.get("variantId"):
                raise ValueError("Variant ID required")

            quantity = item.get("quantity")

            if type(quantity) is not int or quantity <= 0:
                raise ValueError("Invalid quantity")

            if type(item.get("requiresShipping")) is not bool:
                raise ValueError(
                    "Explicit shipping requirement required"
                )

            if not item.get("priceSet"):
                raise ValueError("Approved price required")

        if any(
            item["requiresShipping"] for item in items
        ) and not order.get("shippingAddress"):
            raise ValueError("Shipping address required")

        for transaction in order.get("transactions", []):

            if (
                transaction.get("test") is not True
                or transaction.get("gateway")
                   != "Health Tribe Test"
            ):
                raise ValueError(
                    "Only simulated transactions permitted"
                )

        behaviour = (
            inventory_behaviour
            if inventory_behaviour is not None
            else "BYPASS"
        )

        if behaviour not in (
            "BYPASS",
            "DECREMENT_OBEYING_POLICY"
        ):
            raise ValueError("Unsupported inventory behaviour")

        variables = {
            "order": order,
            "options": {
                "inventoryBehaviour": behaviour,
                "sendReceipt": False,
                "sendFulfillmentReceipt": False
            }
        }

        return await self.executor.execute(
            operation_id=operation_id,
            operation_type="CREATE_ORDER",
            mutation=ORDER_CREATE,
            variables=variables,
            result_field="orderCreate",
            resource_field="order"
        )
