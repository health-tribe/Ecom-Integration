import asyncio

from shopify_config import get_credentials

from connector.client import (
    ShopifyClient,
    ClientCredentialsAuth
)

from connector.lifecycle_processor import (
    LifecycleProcessor
)


ALLOWED_ORDERS = {
    "gid://shopify/Order/19125209792546":
        "HT-TEST-002",

    "gid://shopify/Order/19125215264802":
        "HT-TEST-004",

    "gid://shopify/Order/19125249212450":
        "HT-TEST-006",

    "gid://shopify/Order/19125379760162":
        "HT-TEST-007"
}


async def main():

    client_id, secret = get_credentials()

    auth = ClientCredentialsAuth(
        "earthed-soul.myshopify.com",
        client_id,
        secret
    )

    async with ShopifyClient(auth) as client:

        processor = LifecycleProcessor(
            client=client,
            db_path="webhook_events.db",
            partner_id="EARTHED-SOUL-TEST",
            allowed_orders=ALLOWED_ORDERS
        )

        first = await processor.process()

        print("\nFIRST PROCESSING SUMMARY")

        for key, value in first.items():
            print(key + ":", value)

        if first["failed"] == 0:

            second = await processor.process()

            print("\nSECOND PROCESSING SUMMARY")

            for key, value in second.items():
                print(key + ":", value)

        print("\nCLIENT SUMMARY")
        print("GraphQL requests:", client.request_count)
        print("Token acquisitions:", auth.token_requests)


if __name__ == "__main__":
    asyncio.run(main())
