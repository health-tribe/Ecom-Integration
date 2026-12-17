from decimal import Decimal


ORDER_CANCEL = """
mutation CancelOrder(
  $orderId: ID!,
  $refundMethod: OrderCancelRefundMethodInput!,
  $restock: Boolean!,
  $reason: OrderCancelReason!
) {
  orderCancel(
    orderId: $orderId
    notifyCustomer: false
    refundMethod: $refundMethod
    restock: $restock
    reason: $reason
  ) {
    job {
      id
      done
    }
    orderCancelUserErrors {
      field
      message
      code
    }
  }
}
"""


class ShopifyCancellation:

    def __init__(self, executor, commerce):

        self.executor = executor
        self.commerce = commerce

    async def cancel_order(
        self,
        operation_id,
        order_id,
        reference,
        restock=False,
        refund=False,
        reason="OTHER"
    ):

        if not operation_id or not reference:
            raise ValueError("Operation identity required")

        if type(restock) is not bool:
            raise ValueError("Invalid restock instruction")

        if type(refund) is not bool:
            raise ValueError("Invalid refund instruction")

        if reason not in (
            "CUSTOMER", "DECLINED", "FRAUD",
            "INVENTORY", "OTHER", "STAFF"
        ):
            raise ValueError("Invalid cancellation reason")

        order = await self.commerce.get_order(order_id)

        if order["test"] is not True:
            raise ValueError("Only test orders permitted")

        if order["sourceIdentifier"] != reference:
            raise ValueError("Order reference mismatch")

        if order["cancelledAt"]:
            return {
                "status": "ALREADY_CANCELLED",
                "external_id": order_id,
                "executed": False
            }

        if order["displayFulfillmentStatus"] != "UNFULFILLED":
            raise ValueError("Order already fulfilled")

        if refund:

            data = await self.executor.client.graphql("""
            query VerifyPayment($id: ID!) {
              order(id: $id) {
                test
                transactions {
                  id
                  test
                  gateway
                  kind
                  status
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

            payment_order = data.get("order")

            if not payment_order:
                raise ValueError("Payment verification failed")

            transactions = payment_order["transactions"]

            if (
                payment_order["test"] is not True
                or len(transactions) != 1
            ):
                raise ValueError("Unexpected payment records")

            tx = transactions[0]

            if (
                tx["test"] is not True
                or tx["gateway"] != "Health Tribe Test"
                or tx["kind"] != "SALE"
                or tx["status"] != "SUCCESS"
            ):
                raise ValueError("Unsafe payment configuration")

            if Decimal(
                tx["amountSet"]["shopMoney"]["amount"]
            ) <= 0:
                raise ValueError("Invalid payment amount")

        result = await self.executor.execute(
            operation_id=operation_id,
            operation_type="CANCEL_ORDER",
            mutation=ORDER_CANCEL,
            variables={
                "orderId": order_id,
                "refundMethod": {
                    "originalPaymentMethodsRefund": refund
                },
                "restock": restock,
                "reason": reason
            },
            result_field="orderCancel",
            resource_field="job"
        )

        if result["status"] == "SUCCEEDED":
            result["status"] = "CANCELLATION_SUBMITTED"
            result["job_id"] = result["external_id"]

        return result

    async def verify_cancellation(self, order_id):

        order = await self.commerce.get_order(order_id)

        return {
            "order_id": order_id,
            "cancelled": order["cancelledAt"] is not None,
            "cancelled_at": order["cancelledAt"],
            "financial_status":
                order["displayFinancialStatus"],
            "fulfilment_status":
                order["displayFulfillmentStatus"],
            "total_refunded":
                order["totalRefundedSet"]["shopMoney"]
        }
