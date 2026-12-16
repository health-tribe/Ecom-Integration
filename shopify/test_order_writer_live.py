import asyncio
import json
from decimal import Decimal

from shopify_config import get_credentials

from connector.client import (
    ShopifyClient,
    ClientCredentialsAuth
)

from connector.operations import OperationLedger
from connector.write_executor import ProtectedWriteExecutor
from connector.order_writer import ShopifyOrderWriter
from connector.commerce import ShopifyCommerce

REFERENCE = "HT-TEST-007"
OPERATION_ID = "HT-TEST-007-CREATE"
PARTNER_ID = "E ARTHED-SOUL-TEST".replace(" ", "")

VARIANT_ID = (
    "gid://shopify/ProductVariant/70425737166882"
)


def money(amount):
    return {
        "shopMoney": {
            "amount": amount,
            "currencyCode": "INR"
        }
    }


def tax(amount):
    return {
        "title": "Test GST",
        "rate": 0.18,
        "priceSet": money(amount)
    }


async def find_orders(client):

    result = await client.graphql("""
    query FindOrder($search: String!) {
      orders(first: 10, query: $search) {
        nodes {
          id
          name
          test
          sourceIdentifier
        }
        pageInfo {
          hasNextPage
        }
      }
    }
    """, {
        "search": "source_identifier:" + REFERENCE
    })

    connection = result["orders"]

    if connection["pageInfo"]["hasNextPage"]:
        raise RuntimeError("Unexpected additional orders")

    return [
        order for order in connection["nodes"]
        if order["sourceIdentifier"] == REFERENCE
    ]


async def main():

    client_id, secret = get_credentials()

    auth = ClientCredentialsAuth(
        "earthed-soul.myshopify.com",
        client_id,
        secret
    )

    ledger = OperationLedger(
        "live_operations.db"
    )

    async with ShopifyClient(auth) as client:

        commerce = ShopifyCommerce(client)

        executor = ProtectedWriteExecutor(
            client, ledger, PARTNER_ID
        )

        writer = ShopifyOrderWriter(
            executor, test_mode=True
        )

        existing = await find_orders(client)

        if existing:
            print(json.dumps(existing, indent=2))
            raise SystemExit(
                "Existing order found. Reconcile first."
            )

        inventory_before = await commerce.get_inventory(
            VARIANT_ID
        )

        order = {
            "test": True,
            "currency": "INR",
            "financialStatus": "PAID",
            "taxesIncluded": True,
            "tags": [
                "HEALTH_TRIBE",
                "INTEGRATION_TEST",
                "DO_NOT_FULFILL",
                REFERENCE
            ],
            "note": "Connector test. DO NOT SHIP.",
            "shippingAddress": {
                "firstName": "Integration",
                "lastName": "Test",
                "address1": "TEST ADDRESS - DO NOT SHIP",
                "city": "Mumbai",
                "provinceCode": "MH",
                "countryCode": "IN",
                "zip": "400001"
            },
            "lineItems": [{
                "variantId": VARIANT_ID,
                "quantity": 1,
                "requiresShipping": True,
                "taxable": True,
                "priceSet": money("649.00"),
                "taxLines": [tax("99.00")]
            }],
            "shippingLines": [{
                "title": "Standard Shipping Test",
                "priceSet": money("59.00"),
                "taxLines": [tax("9.00")]
            }],
            "transactions": [{
                "kind": "SALE",
                "status": "SUCCESS",
                "gateway": "Health Tribe Test",
                "test": True,
                "amountSet": money("708.00")
            }]
        }

        print("TEST ORDER CONFIGURATION")
        print(json.dumps(order, indent=2))

        confirmation = input(
            "Type CREATE CONNECTOR TEST ORDER: "
        )

        if confirmation != "CREATE CONNECTOR TEST ORDER":
            raise SystemExit("Aborted.")

        first = await writer.create_order(
            OPERATION_ID,
            REFERENCE,
            order,
            inventory_behaviour="BYPASS"
        )

        print("\nFIRST SUBMISSION")
        print(json.dumps(first, indent=2))

        if (
            first["status"] != "SUCCEEDED"
            or not first["executed"]
        ):
            raise SystemExit(
                "Creation not confirmed. Reconcile first."
            )

        external_id = first["external_id"]

        requests_before = client.request_count

        second = await writer.create_order(
            OPERATION_ID,
            REFERENCE,
            order,
            inventory_behaviour="BYPASS"
        )

        print("\nDUPLICATE SUBMISSION")
        print(json.dumps(second, indent=2))

        assert second["status"] == "SUCCEEDED"
        assert second["executed"] is False
        assert second["external_id"] == external_id

        assert client.request_count == requests_before

        print("PASS: Duplicate blocked without API call")

        verified = await commerce.get_order(external_id)

        assert verified["test"] is True
        assert verified["sourceIdentifier"] == REFERENCE

        assert verified[
            "displayFinancialStatus"
        ] == "PAID"

        assert Decimal(
            verified["totalPriceSet"]["shopMoney"]["amount"]
        ) == Decimal("708.00")

        assert Decimal(
            verified["totalOutstandingSet"]["shopMoney"]["amount"]
        ) == Decimal("0")

        print("PASS: Order financial verification")

        inventory_after = await commerce.get_inventory(
            VARIANT_ID
        )

        assert (
            inventory_before["inventoryQuantity"]
            == inventory_after["inventoryQuantity"]
        )

        print("PASS: Inventory unchanged")

        matched = []

        for attempt in range(3):

            matched = await find_orders(client)

            if matched:
                break

            if attempt < 2:
                await asyncio.sleep(2)

        assert len(matched) == 1
        assert matched[0]["id"] == external_id

        print("PASS: Exactly one matching Shopify order")

        print("\nFINAL SUMMARY")
        print("Order:", verified["name"])
        print("External ID:", external_id)
        print("Order amount: INR 708")
        print("Duplicate API requests: 0")
        print("Matching Shopify orders:", len(matched))
        print("Token acquisitions:", auth.token_requests)
        print("PASS: Consolidated order creation")


if __name__ == "__main__":
    asyncio.run(main())
