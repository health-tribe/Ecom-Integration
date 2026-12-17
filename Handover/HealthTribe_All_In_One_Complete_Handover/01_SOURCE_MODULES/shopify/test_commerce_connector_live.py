import asyncio
import time

from decimal import Decimal

from shopify_config import get_credentials
from connector.client import (
    ShopifyClient,
    ClientCredentialsAuth
)
from connector.commerce import ShopifyCommerce

ORDER_ID = "gid://shopify/Order/19125215264802"

VARIANT_ID = (
    "gid://shopify/ProductVariant/70425737166882"
)


async def main():

    started = time.monotonic()

    client_id, secret = get_credentials()

    auth = ClientCredentialsAuth(
        "earthed-soul.myshopify.com",
        client_id,
        secret
    )

    async with ShopifyClient(auth) as client:

        commerce = ShopifyCommerce(client)

        shop = await commerce.get_shop()
        print("PASS: Shop:", shop["name"])

        page = await commerce.get_catalogue_page(first=5)
        assert page["nodes"]
        print("PASS: Catalogue page:",
              len(page["nodes"]), "variants")

        if page["pageInfo"]["hasNextPage"]:

            second = await commerce.get_catalogue_page(
                first=5,
                cursor=page["pageInfo"]["endCursor"]
            )

            first_ids = {v["id"] for v in page["nodes"]}
            second_ids = {v["id"] for v in second["nodes"]}

            assert second_ids
            assert not first_ids.intersection(second_ids)

            print("PASS: Catalogue pagination")
        else:
            print("SKIP: No additional catalogue page")

        inventory = await commerce.get_inventory(VARIANT_ID)

        assert inventory["id"] == VARIANT_ID
        print("PASS: Inventory:",
              inventory["inventoryQuantity"])

        order = await commerce.get_order(ORDER_ID)

        assert order["test"] is True
        assert order["sourceIdentifier"] == "HT-TEST-004"

        assert Decimal(
            order["totalRefundedSet"]["shopMoney"]["amount"]
        ) == Decimal("1593.00")

        print("PASS: Order financial reconciliation")

        shipments = await commerce.get_shipments(ORDER_ID)

        assert len(shipments["fulfillments"]) == 2

        assert all(
            f["displayStatus"] == "DELIVERED"
            for f in shipments["fulfillments"]
        )

        print("PASS: Multiple shipments and delivery")

        returns = await commerce.get_returns(ORDER_ID)

        assert any(
            r["status"] == "CLOSED"
            for r in returns["nodes"]
        )

        print("PASS: Return retrieval")

        assert auth.token_requests == 1

        print("\nCONNECTOR SUMMARY")
        print("Token acquisitions:", auth.token_requests)
        print("GraphQL requests:", client.request_count)
        print("Total seconds:",
              round(time.monotonic() - started, 2))

        print("PASS: Commerce connector live test")


asyncio.run(main())
