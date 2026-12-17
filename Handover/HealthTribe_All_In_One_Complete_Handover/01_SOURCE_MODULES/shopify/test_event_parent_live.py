import asyncio

from shopify_config import get_credentials

from connector.client import (
    ShopifyClient,
    ClientCredentialsAuth
)

from connector.commerce import ShopifyCommerce


EVENT_ID = (
    "gid://shopify/FulfillmentEvent/45732516626466"
)

ORDER_ID = (
    "gid://shopify/Order/19125249212450"
)


async def main():

    client_id, secret = get_credentials()

    auth = ClientCredentialsAuth(
        "earthed-soul.myshopify.com",
        client_id,
        secret
    )

    async with ShopifyClient(auth) as client:

        commerce = ShopifyCommerce(client)

        result = await commerce.get_shipments(
            ORDER_ID
        )

        matches = []

        for shipment in result["fulfillments"]:

            events = shipment["events"]

            if events["pageInfo"]["hasNextPage"]:
                raise SystemExit(
                    "Incomplete event history. "
                    "Pagination required."
                )

            for event in events["nodes"]:

                if event["id"] != EVENT_ID:
                    continue

                matches.append({
                    "event_id": event["id"],
                    "event_status": event["status"],
                    "shipment_id": shipment["id"],
                    "order_id": result["id"]
                })

        if len(matches) != 1:
            raise SystemExit(
                "Parent relationship not uniquely resolved"
            )

        match = matches[0]

        print("PASS: Delivery event parent resolved")

        for key, value in match.items():
            print(key + ":", value)

        print("\nFINAL SUMMARY")
        print("Matching shipments:", len(matches))
        print("GraphQL requests:", client.request_count)
        print("Token acquisitions:", auth.token_requests)
        print("Database changes: NONE")


if __name__ == "__main__":
    asyncio.run(main())
