import uuid

from decimal import Decimal, InvalidOperation


REFUND_CREATE = """
mutation CreateRefund(
  $input: RefundInput!,
  $key: String!
) {
  refundCreate(input: $input)
    @idempotent(key: $key) {
    refund {
      id
      totalRefundedSet {
        shopMoney {
          amount
          currencyCode
        }
      }
      transactions(first: 10) {
        nodes {
          id
          kind
          status
          gateway
          test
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


RETURN_CREATE = """
mutation CreateReturn($input: ReturnInput!) {
  returnCreate(returnInput: $input) {
    return {
      id
      name
      status
      order {
        id
        name
      }
      returnLineItems(first: 10) {
        nodes {
          id
          quantity
          returnReasonNote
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


class ShopifyAfterSales:

    def __init__(self, executor, commerce):
        self.executor = executor
        self.commerce = commerce

    @staticmethod
    def validate_identity(operation_id, reference):

        if not operation_id or not reference:
            raise ValueError("Operation identity required")

    @staticmethod
    def validate_quantity(quantity):

        if type(quantity) is not int or quantity <= 0:
            raise ValueError("Invalid quantity")

    @staticmethod
    def validate_amount(amount):

        try:
            value = Decimal(str(amount))
        except (InvalidOperation, ValueError):
            raise ValueError("Invalid refund amount")

        if not value.is_finite() or value <= 0:
            raise ValueError("Invalid refund amount")

        if value != value.quantize(Decimal("0.01")):
            raise ValueError("Invalid currency precision")

        return value

    async def verify_test_order(
        self, order_id, reference
    ):

        order = await self.commerce.get_order(order_id)

        if order["test"] is not True:
            raise ValueError("Only test orders permitted")

        if order["sourceIdentifier"] != reference:
            raise ValueError("Order reference mismatch")

        if order["cancelledAt"]:
            raise ValueError("Order already cancelled")

        return order

    async def get_payment(self, order_id):

        data = await self.executor.client.graphql("""
        query Payment($id: ID!) {
          order(id: $id) {
            test
            transactions {
              id
              kind
              status
              gateway
              test
              amountSet {
                shopMoney {
                  amount
                  currencyCode
                }
              }
            }
          }
        }
        """, {"id": order_id})

        order = data.get("order")

        if not order or order["test"] is not True:
            raise ValueError("Unsafe order")

        sales = [
            tx for tx in order["transactions"]
            if tx["kind"] == "SALE"
            and tx["status"] == "SUCCESS"
        ]

        if len(sales) != 1:
            raise ValueError("Unsupported payment structure")

        payment = sales[0]

        if (
            payment["test"] is not True
            or payment["gateway"] != "Health Tribe Test"
        ):
            raise ValueError("Unsafe payment gateway")

        return payment

    async def create_refund(
        self,
        operation_id,
        order_id,
        reference,
        line_item_id,
        quantity,
        amount
    ):

        self.validate_identity(operation_id, reference)
        self.validate_quantity(quantity)

        value = self.validate_amount(amount)

        order = await self.verify_test_order(
            order_id, reference
        )

        currency = order["totalPriceSet"][
            "shopMoney"
        ]["currencyCode"]

        if currency != "INR":
            raise ValueError("Unsupported currency")

        items = order["lineItems"]

        if items["pageInfo"]["hasNextPage"]:
            raise ValueError("Incomplete order item records")

        matching = [
            item for item in items["nodes"]
            if item["id"] == line_item_id
        ]

        if (
            len(matching) != 1
            or quantity > matching[0]["quantity"]
        ):
            raise ValueError("Invalid order item or quantity")

        received = Decimal(
            order["totalReceivedSet"]["shopMoney"]["amount"]
        )

        refunded = Decimal(
            order["totalRefundedSet"]["shopMoney"]["amount"]
        )

        if value > received - refunded:
            raise ValueError("Refund exceeds remaining balance")

        payment = await self.get_payment(order_id)

        if payment["amountSet"]["shopMoney"][
            "currencyCode"
        ] != currency:
            raise ValueError("Payment currency mismatch")

        key = str(uuid.uuid5(
            uuid.NAMESPACE_URL,
            "|".join([
                self.executor.partner_id,
                self.executor.client.auth.shop,
                "REFUND",
                operation_id
            ])
        ))

        variables = {
            "key": key,
            "input": {
                "orderId": order_id,
                "currency": currency,
                "notify": False,
                "allowOverRefunding": False,
                "note": operation_id,
                "refundLineItems": [{
                    "lineItemId": line_item_id,
                    "quantity": quantity,
                    "restockType": "NO_RESTOCK"
                }],
                "transactions": [{
                    "orderId": order_id,
                    "parentId": payment["id"],
                    "gateway": "Health Tribe Test",
                    "kind": "REFUND",
                    "amount": format(value, ".2f")
                }]
            }
        }

        return await self.executor.execute(
            operation_id=operation_id,
            operation_type="CREATE_REFUND",
            mutation=REFUND_CREATE,
            variables=variables,
            result_field="refundCreate",
            resource_field="refund"
        )

    async def create_return(
        self,
        operation_id,
        order_id,
        reference,
        fulfillment_line_item_id,
        quantity
    ):

        self.validate_identity(operation_id, reference)
        self.validate_quantity(quantity)

        await self.verify_test_order(order_id, reference)

        data = await self.executor.client.graphql("""
        query ReturnEligibility($id: ID!) {
          returnableFulfillments(orderId: $id, first: 20) {
            nodes {
              fulfillment {
                id
                displayStatus
              }
              returnableFulfillmentLineItems(first: 50) {
                nodes {
                  quantity
                  fulfillmentLineItem {
                    id
                  }
                }
                pageInfo {
                  hasNextPage
                }
              }
            }
            pageInfo {
              hasNextPage
            }
          }
        }
        """, {"id": order_id})

        connection = data["returnableFulfillments"]

        if connection["pageInfo"]["hasNextPage"]:
            raise ValueError("Incomplete return records")

        eligible = 0

        for item in connection["nodes"]:

            if item["fulfillment"][
                "displayStatus"
            ] != "DELIVERED":
                continue

            lines = item["returnableFulfillmentLineItems"]

            if lines["pageInfo"]["hasNextPage"]:
                raise ValueError("Incomplete return items")

            for line in lines["nodes"]:

                if line["fulfillmentLineItem"][
                    "id"
                ] == fulfillment_line_item_id:
                    eligible += line["quantity"]

        if quantity > eligible:
            raise ValueError("Item not eligible for return")

        return await self.executor.execute(
            operation_id=operation_id,
            operation_type="CREATE_RETURN",
            mutation=RETURN_CREATE,
            variables={
                "input": {
                    "orderId": order_id,
                    "notifyCustomer": False,
                    "returnLineItems": [{
                        "fulfillmentLineItemId":
                            fulfillment_line_item_id,
                        "quantity": quantity,
                        "returnReason": "DEFECTIVE",
                        "returnReasonNote": operation_id
                    }]
                }
            },
            result_field="returnCreate",
            resource_field="return"
        )
