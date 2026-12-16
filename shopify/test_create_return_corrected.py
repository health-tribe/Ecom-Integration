import socket
import json
import getpass
import urllib.request
import urllib.parse
import urllib.error

SHOP = "earthed-soul.myshopify.com"
API_VERSION = "2026-10"

from shopify_config import get_credentials
client_id, secret = get_credentials()
client_secret = secret

payload = urllib.parse.urlencode({
    "grant_type": "client_credentials",
    "client_id": client_id,
    "client_secret": secret
}).encode()

request = urllib.request.Request(
    f"https://{SHOP}/admin/oauth/access_token",
    data=payload,
    headers={
        "Content-Type": "application/x-www-form-urlencoded"
    }
)

with urllib.request.urlopen(request, timeout=15) as response:
    auth = json.load(response)

TOKEN = auth["access_token"]
print("\nPASS: Authentication successful")


def graphql(name, query):
    print(f"\n--- {name} ---")

    request = urllib.request.Request(
        f"https://{SHOP}/admin/api/{API_VERSION}/graphql.json",
        data=json.dumps({"query": query}).encode(),
        headers={
            "Content-Type": "application/json",
            "X-Shopify-Access-Token": TOKEN
        }
    )

    try:
        with urllib.request.urlopen(request, timeout=15) as response:
            result = json.load(response)

        if result.get("errors"):
            print("FAIL")
            print(json.dumps(result["errors"], indent=2))
            return None

        print("PASS")
        print(json.dumps(result["data"], indent=2))
        return result["data"]

    except (socket.timeout, TimeoutError):
        print("TIMEOUT: Continuing to next test")
    except urllib.error.HTTPError as error:
        print("FAIL: HTTP", error.code)
    except urllib.error.URLError:
        print("FAIL: Network connection error")

    return None



from pathlib import Path
from decimal import Decimal

ORDER_ID = "gid://shopify/Order/19125215264802"
ITEM_ID = "gid://shopify/FulfillmentLineItem/18966240854050"

result = graphql("Verify return safety", """
{
  order(id: "gid://shopify/Order/19125215264802") {
    id
    test
    sourceIdentifier
    cancelledAt
    totalRefundedSet {
      shopMoney { amount }
    }
    returns(first: 10) {
      nodes {
        id
        status
      }
      pageInfo {
        hasNextPage
      }
    }
    fulfillments {
      id
      displayStatus
      fulfillmentLineItems(first: 20) {
        nodes {
          id
          quantity
        }
      }
    }
  }
}
""")

if not result or not result.get("order"):
    raise SystemExit("Order verification failed.")

order = result["order"]

if (
    order["test"] is not True
    or order["sourceIdentifier"] != "HT-TEST-004"
    or order["cancelledAt"] is not None
    or Decimal(
        order["totalRefundedSet"]["shopMoney"]["amount"]
    ) != Decimal("944.00")
):
    raise SystemExit("Order safety check failed.")

if (
    order["returns"]["nodes"]
    or order["returns"]["pageInfo"]["hasNextPage"]
):
    raise SystemExit("Existing return found. Reconcile first.")

eligible = any(
    f["displayStatus"] == "DELIVERED"
    and any(
        item["id"] == ITEM_ID
        and item["quantity"] == 2
        for item in f["fulfillmentLineItems"]["nodes"]
    )
    for f in order["fulfillments"]
)

if not eligible:
    raise SystemExit("Expected delivered item not found.")

marker = Path("HT-TEST-004-RETURN-001-CORRECTED.attempted")

if marker.exists():
    raise SystemExit(
        "Return already attempted. Reconcile before retry."
    )

mutation = """
mutation CreateReturn($input: ReturnInput!) {
  returnCreate(returnInput: $input) {
    return {
      id
      name
      status
      order {
        id
        name
      }
      returnLineItems(first: 10) {
        nodes {
          id
          quantity
          returnReasonNote
        }
      }
    }
    userErrors {
      field
      message
    }
  }
}
"""

variables = {
    "input": {
        "orderId": ORDER_ID,
        "notifyCustomer": False,
        "returnLineItems": [
            {
                "fulfillmentLineItemId": ITEM_ID,
                "quantity": 1,
                "returnReason": "DEFECTIVE",
                "returnReasonNote":
                    "HT-TEST-004-RETURN-001: Simulated defective item"
            }
        ]
    }
}

print(json.dumps(variables, indent=2))

confirmation = input("Type CREATE TEST RETURN: ")

if confirmation != "CREATE TEST RETURN":
    raise SystemExit("Return aborted.")

with marker.open("x") as f:
    json.dump(variables, f)

request = urllib.request.Request(
    f"https://{SHOP}/admin/api/{API_VERSION}/graphql.json",
    data=json.dumps({
        "query": mutation,
        "variables": variables
    }).encode(),
    headers={
        "Content-Type": "application/json",
        "X-Shopify-Access-Token": TOKEN
    }
)

try:
    with urllib.request.urlopen(
        request, timeout=15
    ) as response:
        result = json.load(response)
except Exception as error:
    raise SystemExit(
        "Return outcome uncertain. Reconcile first: "
        + type(error).__name__
    )

print(json.dumps(result, indent=2))

payload = (
    result.get("data") or {}
).get("returnCreate") or {}

if (
    result.get("errors")
    or payload.get("userErrors")
    or not payload.get("return")
):
    raise SystemExit("Return creation not confirmed.")

Path("test_return_result.json").write_text(
    json.dumps(payload["return"], indent=2)
)

print("PASS: Return created successfully.")
