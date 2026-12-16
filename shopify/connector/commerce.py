from connector.client import APIError


class ShopifyCommerce:

    def __init__(self, client):
        self.client = client

    async def get_shop(self):

        data = await self.client.graphql("""
        query {
          shop {
            id
            name
          }
        }
        """)

        return data["shop"]

    async def get_catalogue_page(
        self, first=50, cursor=None
    ):

        if not 1 <= first <= 100:
            raise ValueError("Invalid page size")

        data = await self.client.graphql("""
        query Catalogue($first: Int!, $after: String) {
          productVariants(first: $first, after: $after) {
            nodes {
              id
              title
              sku
              price
              inventoryQuantity
              product {
                id
                title
                status
              }
              inventoryItem {
                id
                tracked
              }
            }
            pageInfo {
              hasNextPage
              endCursor
            }
          }
        }
        """, {
            "first": first,
            "after": cursor
        })

        return data["productVariants"]

    async def get_inventory(self, variant_id):

        data = await self.client.graphql("""
        query Inventory($id: ID!) {
          productVariant(id: $id) {
            id
            sku
            price
            inventoryQuantity
            inventoryItem {
              id
              tracked
              inventoryLevels(first: 50) {
                nodes {
                  location {
                    id
                    name
                  }
                  quantities(names: ["available"]) {
                    name
                    quantity
                  }
                }
                pageInfo {
                  hasNextPage
                  endCursor
                }
              }
            }
          }
        }
        """, {"id": variant_id})

        variant = data.get("productVariant")

        if variant is None:
            raise APIError("Product variant not found")

        return variant

    async def get_order(self, order_id):

        data = await self.client.graphql("""
        query Order($id: ID!) {
          order(id: $id) {
            id
            name
            test
            sourceIdentifier
            cancelledAt
            displayFinancialStatus
            displayFulfillmentStatus
            taxesIncluded
            totalPriceSet {
              shopMoney {
                amount
                currencyCode
              }
            }
            totalReceivedSet {
              shopMoney {
                amount
              }
            }
            totalRefundedSet {
              shopMoney {
                amount
              }
            }
            totalOutstandingSet {
              shopMoney {
                amount
              }
            }
            lineItems(first: 50) {
              nodes {
                id
                name
                quantity
                requiresShipping
                variant {
                  id
                  sku
                }
              }
              pageInfo {
                hasNextPage
                endCursor
              }
            }
          }
        }
        """, {"id": order_id})

        order = data.get("order")

        if order is None:
            raise APIError("Order not found")

        return order

    async def get_shipments(self, order_id):

        data = await self.client.graphql("""
        query Shipments($id: ID!) {
          order(id: $id) {
            id
            displayFulfillmentStatus
            fulfillments {
              id
              status
              displayStatus
              totalQuantity
              updatedAt
              trackingInfo {
                company
                number
                url
              }
              fulfillmentLineItems(first: 50) {
                nodes {
                  quantity
                  lineItem {
                    id
                    name
                  }
                }
                pageInfo {
                  hasNextPage
                  endCursor
                }
              }
              events(first: 50) {
                nodes {
                  id
                  status
                  happenedAt
                }
                pageInfo {
                  hasNextPage
                  endCursor
                }
              }
            }
          }
        }
        """, {"id": order_id})

        if data.get("order") is None:
            raise APIError("Order not found")

        return data["order"]

    async def get_returns(self, order_id):

        data = await self.client.graphql("""
        query Returns($id: ID!) {
          order(id: $id) {
            id
            returns(first: 20) {
              nodes {
                id
                name
                status
                totalQuantity
                refunds(first: 20) {
                  nodes {
                    id
                  }
                }
                reverseFulfillmentOrders(first: 20) {
                  nodes {
                    id
                    status
                  }
                }
              }
              pageInfo {
                hasNextPage
                endCursor
              }
            }
          }
        }
        """, {"id": order_id})

        if data.get("order") is None or data["order"].get("id") != order_id:
            raise APIError("Order identity mismatch")

        return data["order"]["returns"]
