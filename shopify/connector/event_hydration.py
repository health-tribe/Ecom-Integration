import re


RESOURCE_TYPES = {
    "orders/updated": "Order",
    "orders/cancelled": "Order",
    "fulfillments/create": "Fulfillment",
    "fulfillments/update": "Fulfillment",
    "fulfillment_events/create": "FulfillmentEvent",
    "refunds/create": "Refund",
    "returns/close": "Return"
}


RESOURCE_FIELDS = {
    "Order": """
        id
        name
        test
        sourceIdentifier
        cancelledAt
        updatedAt
        displayFinancialStatus
        displayFulfillmentStatus
        totalRefundedSet {
          shopMoney {
            amount
            currencyCode
          }
        }
    """,

    "Fulfillment": """
        id
        status
        displayStatus
        updatedAt
        totalQuantity
        order {
          id
          sourceIdentifier
          test
        }
        trackingInfo {
          company
          number
        }
    """,

    "FulfillmentEvent": """
        id
        status
        happenedAt
        createdAt
    """,

    "Refund": """
        id
        createdAt
        order {
          id
          sourceIdentifier
          test
        }
        totalRefundedSet {
          shopMoney {
            amount
            currencyCode
          }
        }
        transactions(first: 20) {
          nodes {
            id
            kind
            status
            test
            amountSet {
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
    """,

    "Return": """
        id
        name
        status
        totalQuantity
        order {
          id
          sourceIdentifier
          test
        }
    """
}


class EventHydrationError(Exception):
    pass


class ShopifyEventHydrator:

    def __init__(self, client):
        self.client = client

    @staticmethod
    def resource_id(topic, payload):

        resource_type = RESOURCE_TYPES.get(topic)

        if resource_type is None:
            raise EventHydrationError(
                "Unsupported lifecycle topic"
            )

        value = payload.get("id")

        if type(value) is int and value > 0:
            value = str(value)

        if not isinstance(value, str):
            raise EventHydrationError(
                "Missing resource identity"
            )

        if re.fullmatch(r"[1-9][0-9]*", value):
            return (
                f"gid://shopify/"
                f"{resource_type}/{value}"
            )

        pattern = (
            rf"gid://shopify/"
            rf"{resource_type}/[1-9][0-9]*"
        )

        if re.fullmatch(pattern, value):
            return value

        raise EventHydrationError(
            "Invalid resource identity"
        )

    async def hydrate(self, topic, payload):

        gid = self.resource_id(topic, payload)

        resource_type = RESOURCE_TYPES[topic]
        fields = RESOURCE_FIELDS[resource_type]

        query = """
        query HydrateResource($id: ID!) {
          node(id: $id) {
            __typename
            ... on %s {
              %s
            }
          }
        }
        """ % (resource_type, fields)

        result = await self.client.graphql(
            query, {"id": gid}
        )

        node = result.get("node")

        if not isinstance(node, dict):
            raise EventHydrationError(
                "Resource unavailable"
            )

        if node.get("__typename") != resource_type:
            raise EventHydrationError(
                "Resource type mismatch"
            )

        if node.get("id") != gid:
            raise EventHydrationError(
                "Resource identity mismatch"
            )

        return {
            "provider": "SHOPIFY",
            "external_store_id":
                self.client.auth.shop,
            "resource_type": resource_type,
            "external_resource_id": gid,
            "source_topic": topic,
            "resource": node
        }
