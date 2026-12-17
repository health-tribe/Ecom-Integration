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

with urllib.request.urlopen(request, timeout=60) as response:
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
        with urllib.request.urlopen(request, timeout=60) as response:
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



from decimal import Decimal
from pathlib import Path
import uuid

ORDER_ID = "gid://shopify/Order/19125215264802"
LINE_ID = "gid://shopify/LineItem/51191185604642"
AMOUNT = "944.00"

result = graphql("Verify refundable test order", """
{
  order(id: "gid://shopify/Order/19125215264802") {
    id
    test
    sourceIdentifier
    cancelledAt
    displayFinancialStatus

    totalRefundedSet {
      shopMoney { amount }
    }

    totalReceivedSet {
      shopMoney { amount }
    }

    transactions {
      id
      kind
      status
      gateway
      test
      amountSet {
        shopMoney {
          amount
          currencyCode
        }
      }
    }

    lineItems(first: 10) {
      nodes {
        id
        name
        quantity
      }
    }

    fulfillments {
      displayStatus
      fulfillmentLineItems(first: 20) {
        nodes {
          quantity
          lineItem { id }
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
    or order["displayFinancialStatus"] != "PAID"
    or Decimal(
        order["totalRefundedSet"]["shopMoney"]["amount"]
    ) != Decimal("0")
    or Decimal(
        order["totalReceivedSet"]["shopMoney"]["amount"]
    ) != Decimal("2183.00")
):
    raise SystemExit("Order safety check failed.")

transactions = order["transactions"]

if len(transactions) != 1:
    raise SystemExit("Unexpected payment transactions.")

payment = transactions[0]

if (
    payment["test"] is not True
    or payment["gateway"] != "Health Tribe Test"
    or payment["kind"] != "SALE"
    or payment["status"] != "SUCCESS"
    or payment["amountSet"]["shopMoney"]["currencyCode"]
       != "INR"
    or Decimal(
        payment["amountSet"]["shopMoney"]["amount"]
    ) != Decimal("2183.00")
):
    raise SystemExit("Payment safety check failed.")

delivered = any(
    f["displayStatus"] == "DELIVERED"
    and any(
        item["lineItem"]["id"] == LINE_ID
        and item["quantity"] == 1
        for item in f["fulfillmentLineItems"]["nodes"]
    )
    for f in order["fulfillments"]
)

if not delivered:
    raise SystemExit("Expected delivered item not found.")

marker = Path("HT-TEST-004-REFUND-001.attempted")

if marker.exists():
    raise SystemExit(
        "Refund previously attempted. Reconcile first."
    )

key = str(uuid.uuid4())

mutation = """
mutation RefundTest(
  $input: RefundInput!,
  $key: String!
) {
  refundCreate(input: $input)
    @idempotent(key: $key) {
    refund {
      id
      totalRefundedSet {
        shopMoney {
          amount
          currencyCode
        }
      }
      transactions(first: 10) {
        nodes {
          id
          kind
          status
          gateway
          test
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
    "key": key,
    "input": {
        "orderId": ORDER_ID,
        "currency": "INR",
        "notify": False,
        "allowOverRefunding": False,
        "note": "HT-TEST-004-REFUND-001: Simulated damaged item",
        "refundLineItems": [
            {
                "lineItemId": LINE_ID,
                "quantity": 1,
                "restockType": "NO_RESTOCK"
            }
        ],
        "transactions": [
            {
                "orderId": ORDER_ID,
                "parentId": payment["id"],
                "gateway": "Health Tribe Test",
                "kind": "REFUND",
                "amount": AMOUNT
            }
        ]
    }
}

print(json.dumps(variables, indent=2))

confirmation = input(
    "Type REFUND TEST ITEM to proceed: "
)

if confirmation != "REFUND TEST ITEM":
    raise SystemExit("Refund aborted.")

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
        request, timeout=60
    ) as response:
        result = json.load(response)

    print(json.dumps(result, indent=2))

    payload = (result.get("data") or {}).get(
        "refundCreate"
    ) or {}

    if (
        result.get("errors")
        or payload.get("userErrors")
        or not payload.get("refund")
    ):
        raise SystemExit(
            "Refund not confirmed. Reconcile before retry."
        )

    Path("test_partial_refund_result.json").write_text(
        json.dumps(payload["refund"], indent=2)
    )

    print("PASS: Refund record created.")
    print("Verify refund transaction status separately.")

except Exception as error:
    print("Refund outcome uncertain:", type(error).__name__)
    print("Do not retry before reconciliation.")
