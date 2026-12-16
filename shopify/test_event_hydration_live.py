import asyncio
import json
import sqlite3

from pathlib import Path

from shopify_config import get_credentials

from connector.client import (
    ShopifyClient,
    ClientCredentialsAuth
)

from connector.event_hydration import (
    ShopifyEventHydrator
)


async def main():

    shop = "earthed-soul.myshopify.com"

    db = Path("webhook_events.db").resolve()

    conn = sqlite3.connect(
        db.as_uri() + "?mode=ro",
        uri=True
    )

    conn.row_factory = sqlite3.Row

    events = conn.execute("""
        SELECT id, topic, payload, shop_domain
        FROM webhook_events
        WHERE status = 'PENDING'
          AND topic != 'inventory_levels/update'
        ORDER BY id
    """).fetchall()

    conn.close()

    client_id, secret = get_credentials()

    auth = ClientCredentialsAuth(
        shop, client_id, secret
    )

    cache = {}
    passed = 0
    failed = 0
    unresolved_parent = 0

    async with ShopifyClient(auth) as client:

        hydrator = ShopifyEventHydrator(client)

        for event in events:

            topic = event["topic"]

            if event["shop_domain"] != shop:
                failed += 1
                print("BLOCKED: Shop mismatch")
                continue

            try:

                payload = json.loads(event["payload"])

                gid = hydrator.resource_id(
                    topic, payload
                )

                if gid not in cache:

                    cache[gid] = await hydrator.hydrate(
                        topic, payload
                    )

                result = cache[gid]
                resource = result["resource"]

                print(
                    "PASS:",
                    "Event", event["id"],
                    "|", topic,
                    "|", result["resource_type"],
                    "|", gid
                )

                if result["resource_type"] == "Order":

                    print(
                        "  Financial:",
                        resource["displayFinancialStatus"]
                    )

                    print(
                        "  Fulfilment:",
                        resource["displayFulfillmentStatus"]
                    )

                elif result["resource_type"] == "Fulfillment":

                    print(
                        "  Shipment:",
                        resource["displayStatus"]
                    )

                    print(
                        "  Parent order:",
                        resource["order"]["id"]
                    )

                elif result["resource_type"] == "Refund":

                    print(
                        "  Refund amount:",
                        resource["totalRefundedSet"][
                            "shopMoney"
                        ]["amount"]
                    )

                    print(
                        "  Parent order:",
                        resource["order"]["id"]
                    )

                elif result["resource_type"] == "Return":

                    print(
                        "  Return status:",
                        resource["status"]
                    )

                    print(
                        "  Parent order:",
                        resource["order"]["id"]
                    )

                elif result["resource_type"] == "FulfillmentEvent":

                    print(
                        "  Delivery status:",
                        resource["status"]
                    )

                    print(
                        "  Parent shipment: UNRESOLVED"
                    )

                    unresolved_parent += 1

                passed += 1

            except Exception as exc:

                failed += 1

                print(
                    "FAIL:",
                    "Event", event["id"],
                    "|", topic,
                    "|", type(exc).__name__
                )

        print("\nHYDRATION SUMMARY")
        print("Pending events inspected:", len(events))
        print("Hydrated events:", passed)
        print("Failed events:", failed)
        print("Unresolved parents:", unresolved_parent)
        print("Unique resources:", len(cache))
        print("GraphQL requests:", client.request_count)
        print("Token acquisitions:", auth.token_requests)
        print("Database changes: NONE")


if __name__ == "__main__":
    asyncio.run(main())
