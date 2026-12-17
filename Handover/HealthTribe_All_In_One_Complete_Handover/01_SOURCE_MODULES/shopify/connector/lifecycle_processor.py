import asyncio
import json
import sqlite3

from contextlib import closing

from connector.event_hydration import (
    ShopifyEventHydrator,
    RESOURCE_TYPES
)

from connector.event_normalizer import (
    ShopifyEventNormalizer
)

from connector.lifecycle_projection import (
    LifecycleProjection
)


class LifecycleProcessor:

    def __init__(
        self, client, db_path,
        partner_id, allowed_orders
    ):

        self.client = client
        self.db_path = str(db_path)
        self.partner_id = partner_id
        self.allowed_orders = allowed_orders

        self.hydrator = ShopifyEventHydrator(client)

        self.normalizer = ShopifyEventNormalizer()

        self.projection = LifecycleProjection(
            self.db_path
        )

    def connect(self):

        conn = sqlite3.connect(
            self.db_path, timeout=5
        )

        conn.row_factory = sqlite3.Row

        return conn

    def pending(self):

        with closing(self.connect()) as conn:

            return [
                dict(row)
                for row in conn.execute("""
                    SELECT *
                    FROM webhook_events
                    WHERE status = 'PENDING'
                      AND topic != 'inventory_levels/update'
                      AND shop_domain = ?
                    ORDER BY id
                    LIMIT 100
                """, (self.client.auth.shop,)).fetchall()
            ]

    def acknowledge(self, row_id, status):

        with closing(self.connect()) as conn:

            with conn:

                cursor = conn.execute("""
                    UPDATE webhook_events
                    SET status = ?,
                        attempts = attempts + 1
                    WHERE id = ?
                      AND status = 'PENDING'
                """, (status, row_id))

                return cursor.rowcount == 1

    def verify_ownership(self, order):

        order_id = order.get("id")

        reference = order.get("sourceIdentifier")

        if order.get("test") is not True:
            raise ValueError("Non-test order blocked")

        if (not order_id or not reference or
                order_id not in self.allowed_orders or
                self.allowed_orders[order_id] != reference):
            raise ValueError("Unknown test order")

    async def resolve_delivery_parent(
        self, event_id
    ):

        matches = []

        for order_id, reference in (
            self.allowed_orders.items()
        ):

            data = await self.client.graphql("""
            query DeliveryParent($id: ID!) {
              order(id: $id) {
                id
                test
                sourceIdentifier
                fulfillments {
                  id
                  events(first: 50) {
                    nodes {
                      id
                    }
                    pageInfo {
                      hasNextPage
                    }
                  }
                }
              }
            }
            """, {"id": order_id})

            order = data.get("order")

            if not order:
                raise ValueError(
                    "Candidate order unavailable"
                )

            self.verify_ownership(order)

            for shipment in order["fulfillments"]:

                events = shipment["events"]

                if events["pageInfo"]["hasNextPage"]:
                    raise ValueError(
                        "Incomplete delivery history"
                    )

                for event in events["nodes"]:

                    if event["id"] == event_id:

                        matches.append({
                            "verified": True,
                            "external_store_id":
                                self.client.auth.shop,
                            "event_id": event_id,
                            "shipment_id": shipment["id"],
                            "order": {
                                "id": order["id"],
                                "test": order["test"],
                                "sourceIdentifier":
                                    order["sourceIdentifier"]
                            }
                        })

        if len(matches) != 1:
            raise ValueError(
                "Delivery parent not uniquely resolved"
            )

        return matches[0]

    async def process(self):

        events = await asyncio.to_thread(
            self.pending
        )

        summary = {
            "inspected": len(events),
            "processed": 0,
            "reconcile": 0,
            "failed": 0
        }

        for event in events:

            try:

                if (
                    event["shop_domain"]
                    != self.client.auth.shop
                ):
                    raise ValueError(
                        "Shop ownership mismatch"
                    )

                if event["topic"] not in RESOURCE_TYPES:
                    raise ValueError(
                        "Unsupported topic"
                    )

                payload = json.loads(
                    event["payload"]
                )

                hydrated = await self.hydrator.hydrate(
                    event["topic"],
                    payload
                )

                resource = hydrated["resource"]

                parent = None

                if hydrated["resource_type"] == "Order":

                    self.verify_ownership(resource)

                elif (
                    hydrated["resource_type"]
                    == "FulfillmentEvent"
                ):

                    parent = (
                        await self.resolve_delivery_parent(
                            resource["id"]
                        )
                    )

                else:

                    self.verify_ownership(
                        resource["order"]
                    )

                normalized = self.normalizer.normalize(
                    hydrated,
                    event_id=(
                        event["event_id"]
                        or event["webhook_id"]
                    ),
                    partner_id=self.partner_id,
                    received_at=event["received_at"],
                    parent=parent
                )

                result = await asyncio.to_thread(
                    self.projection.apply,
                    normalized
                )

                status = result["status"]

                if status == "RECONCILE":

                    await asyncio.to_thread(
                        self.acknowledge,
                        event["id"],
                        "RECONCILE"
                    )

                    summary["reconcile"] += 1

                elif status in (
                    "APPLIED",
                    "DUPLICATE",
                    "UNCHANGED",
                    "STALE"
                ):

                    await asyncio.to_thread(
                        self.acknowledge,
                        event["id"],
                        "PROCESSED"
                    )

                    summary["processed"] += 1

                else:

                    raise ValueError(
                        "Unexpected projection outcome"
                    )

                print(
                    "PASS:",
                    event["id"],
                    "|", event["topic"],
                    "|", status
                )

            except Exception as exc:

                summary["failed"] += 1

                print(
                    "FAIL:",
                    event["id"],
                    "|", event["topic"],
                    "|", type(exc).__name__
                )

        return summary
