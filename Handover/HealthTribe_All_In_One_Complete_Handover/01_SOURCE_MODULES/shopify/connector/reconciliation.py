import re

from decimal import Decimal, InvalidOperation


FIND_ORDER = """
query ReconcileOrder($search: String!) {
  orders(first: 50, query: $search) {
    nodes {
      id
      name
      test
      sourceIdentifier
      cancelledAt
      displayFinancialStatus
      totalPriceSet {
        shopMoney {
          amount
          currencyCode
        }
      }
    }
    pageInfo {
      hasNextPage
    }
  }
}
"""


class ShopifyReconciliation:

    def __init__(self, client):
        self.client = client

    async def inspect_order(
        self,
        reference,
        expected_amount,
        expected_currency="INR"
    ):

        if not isinstance(reference, str):
            raise ValueError("Invalid order reference")

        if not re.fullmatch(
            r"[A-Za-z0-9_-]{1,128}", reference
        ):
            raise ValueError("Invalid order reference")

        try:
            amount = Decimal(str(expected_amount))
        except (InvalidOperation, ValueError):
            raise ValueError("Invalid expected amount")

        if not amount.is_finite() or amount < 0:
            raise ValueError("Invalid expected amount")

        data = await self.client.graphql(
            FIND_ORDER,
            {
                "search":
                    "source_identifier:" + reference
            }
        )

        connection = data["orders"]

        if connection["pageInfo"]["hasNextPage"]:
            return {
                "status": "INCOMPLETE_SEARCH",
                "retry_allowed": False
            }

        matches = [
            order for order in connection["nodes"]
            if order.get("sourceIdentifier") == reference
        ]

        if not matches:
            return {
                "status": "NOT_FOUND",
                "retry_allowed": False
            }

        if len(matches) > 1:
            return {
                "status": "MULTIPLE_MATCHES",
                "external_ids": [
                    order["id"] for order in matches
                ],
                "retry_allowed": False
            }

        order = matches[0]

        money = order["totalPriceSet"]["shopMoney"]

        if order["test"] is not True:
            return {
                "status": "UNSAFE_ORDER",
                "retry_allowed": False
            }

        if (
            Decimal(money["amount"]) != amount
            or money["currencyCode"] != expected_currency
        ):
            return {
                "status": "FINANCIAL_MISMATCH",
                "external_id": order["id"],
                "retry_allowed": False
            }

        return {
            "status": "MATCH_FOUND",
            "external_id": order["id"],
            "order_name": order["name"],
            "cancelled": order["cancelledAt"] is not None,
            "financial_status":
                order["displayFinancialStatus"],
            "retry_allowed": False
        }
