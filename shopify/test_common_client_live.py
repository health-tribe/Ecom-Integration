import asyncio
import json
import time

from shopify_config import get_credentials

from connector.client import (
    ShopifyClient,
    ClientCredentialsAuth
)


async def main():

    client_id, secret = get_credentials()

    auth = ClientCredentialsAuth(
        shop="earthed-soul.myshopify.com",
        client_id=client_id,
        client_secret=secret
    )

    async with ShopifyClient(auth) as client:

        queries = [
            """
            {
              shop {
                id
                name
              }
            }
            """,
            """
            {
              productVariant(
                id: "gid://shopify/ProductVariant/70425737166882"
              ) {
                id
                price
                inventoryQuantity
              }
            }
            """,
            """
            {
              order(
                id: "gid://shopify/Order/19125215264802"
              ) {
                id
                name
                test
                displayFinancialStatus
                displayFulfillmentStatus
              }
            }
            """
        ]

        for i, query in enumerate(queries, 1):

            started = time.monotonic()

            result = await client.graphql(query)

            elapsed = time.monotonic() - started

            print(f"\nPASS: Request {i}")
            print(f"Response time: {elapsed:.2f}s")
            print(json.dumps(result, indent=2))

        print("\nCLIENT SUMMARY")
        print("Token acquisitions:", auth.token_requests)
        print("GraphQL requests:", client.request_count)

        assert auth.token_requests == 1

        print("PASS: Access token reuse verified")


asyncio.run(main())
