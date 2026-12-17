import asyncio
import pytest

from connector.reconciliation import (
    ShopifyReconciliation
)


def order():
    return {
        "id": "EXTERNAL1",
        "name": "#1007",
        "test": True,
        "sourceIdentifier": "HT-TEST-007",
        "cancelledAt": None,
        "displayFinancialStatus": "PAID",
        "totalPriceSet": {
            "shopMoney": {
                "amount": "708.00",
                "currencyCode": "INR"
            }
        }
    }


class FakeClient:

    def __init__(self, rows, more=False):
        self.rows = rows
        self.more = more
        self.calls = 0

    async def graphql(self, query, variables):

        self.calls += 1

        return {
            "orders": {
                "nodes": self.rows,
                "pageInfo": {
                    "hasNextPage": self.more
                }
            }
        }


def inspect(rows, more=False, reference="HT-TEST-007"):

    client = FakeClient(rows, more)

    service = ShopifyReconciliation(client)

    result = asyncio.run(
        service.inspect_order(reference, "708.00")
    )

    assert result["retry_allowed"] is False

    return result


def test_unique_match():

    result = inspect([order()])

    assert result["status"] == "MATCH_FOUND"
    assert result["external_id"] == "EXTERNAL1"


def test_missing_order():

    assert inspect([])["status"] == "NOT_FOUND"


def test_multiple_matches():

    second = order()
    second["id"] = "EXTERNAL2"

    assert inspect(
        [order(), second]
    )["status"] == "MULTIPLE_MATCHES"


def test_amount_mismatch():

    item = order()

    item["totalPriceSet"]["shopMoney"][
        "amount"
    ] = "999.00"

    assert inspect(
        [item]
    )["status"] == "FINANCIAL_MISMATCH"


def test_currency_mismatch():

    item = order()

    item["totalPriceSet"]["shopMoney"][
        "currencyCode"
    ] = "USD"

    assert inspect(
        [item]
    )["status"] == "FINANCIAL_MISMATCH"


def test_real_order_blocked():

    item = order()
    item["test"] = False

    assert inspect(
        [item]
    )["status"] == "UNSAFE_ORDER"


def test_reference_mismatch():

    item = order()
    item["sourceIdentifier"] = "OTHER-ORDER"

    assert inspect(
        [item]
    )["status"] == "NOT_FOUND"


def test_incomplete_search():

    assert inspect(
        [order()], more=True
    )["status"] == "INCOMPLETE_SEARCH"


def test_cancelled_order_identified():

    item = order()

    item["cancelledAt"] = "2026-12-15T13:37:36Z"
    item["displayFinancialStatus"] = "REFUNDED"

    result = inspect([item])

    assert result["status"] == "MATCH_FOUND"
    assert result["cancelled"] is True
    assert result["financial_status"] == "REFUNDED"


def test_invalid_reference():

    with pytest.raises(ValueError):

        inspect([], reference="invalid reference")
