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



from pathlib import Path

REFERENCE = "HT-TEST-004"
MARKER = Path("HT-TEST-004.attempted")

if MARKER.exists():
    raise SystemExit(
        "Order creation previously attempted. "
        "Reconcile in Shopify before retrying."
    )

query = """
mutation CreateTestOrder(
  $order: OrderCreateOrderInput!,
  $options: OrderCreateOptionsInput
) {
  orderCreate(order: $order, options: $options) {
    order {
      id
      name
      test
      sourceIdentifier
      displayFinancialStatus
      displayFulfillmentStatus
      totalPriceSet {
        shopMoney {
          amount
          currencyCode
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


def money(amount):
    return {
        "shopMoney": {
            "amount": amount,
            "currencyCode": "INR"
        }
    }

def tax(amount):
    return {
        "title": "Test GST",
        "rate": 0.18,
        "priceSet": money(amount)
    }

variables = {
    "order": {
        "test": True,
        "currency": "INR",
        "financialStatus": "PAID",
        "taxesIncluded": False,
        "sourceIdentifier": REFERENCE,
        "tags": [
            "HEALTH_TRIBE",
            "INTEGRATION_TEST",
            "DO_NOT_FULFILL",
            REFERENCE
        ],
        "note": "Integration test. DO NOT SHIP.",
        "shippingAddress": {
            "firstName": "Integration",
            "lastName": "Test",
            "address1": "TEST ADDRESS - DO NOT SHIP",
            "city": "Mumbai",
            "provinceCode": "MH",
            "countryCode": "IN",
            "zip": "400001"
        },
        "lineItems": [
            {
                "variantId":
                    "gid://shopify/ProductVariant/70425737166882",
                "quantity": 2,
                "requiresShipping": True,
                "taxable": True,
                "priceSet": money("500.00"),
                "taxLines": [tax("180.00")]
            },
            {
                "variantId":
                    "gid://shopify/ProductVariant/70425737199650",
                "quantity": 1,
                "requiresShipping": True,
                "taxable": True,
                "priceSet": money("800.00"),
                "taxLines": [tax("144.00")]
            }
        ],
        "shippingLines": [
            {
                "title": "Standard Shipping Test",
                "priceSet": money("50.00"),
                "taxLines": [tax("9.00")]
            }
        ],
        "transactions": [
            {
                "kind": "SALE",
                "status": "SUCCESS",
                "gateway": "Health Tribe Test",
                "test": True,
                "amountSet": money("2183.00")
            }
        ]
    },
    "options": {
        "inventoryBehaviour": "BYPASS",
        "sendReceipt": False,
        "sendFulfillmentReceipt": False
    }
}

existing = graphql(
    "Duplicate order check",
    """
    {
      orders(first: 10, query: "tag:HT-TEST-004") {
        nodes {
          id
          name
          test
        }
      }
    }
    """
)

if existing is None:
    raise SystemExit("Duplicate check failed. Aborting.")

if existing["orders"]["nodes"]:
    raise SystemExit("Existing test order found. Aborting.")

print("\nTEST ORDER CONFIGURATION")
print(json.dumps(variables, indent=2))

confirmation = input(
    "\nType CREATE MULTI PRODUCT TEST ORDER to proceed: "
)

if confirmation != "CREATE MULTI PRODUCT TEST ORDER":
    raise SystemExit("Order creation aborted.")

request = urllib.request.Request(
    f"https://{SHOP}/admin/api/{API_VERSION}/graphql.json",
    data=json.dumps({
        "query": query,
        "variables": variables
    }).encode(),
    headers={
        "Content-Type": "application/json",
        "X-Shopify-Access-Token": TOKEN
    }
)

# Prevent blind retries after an uncertain outcome.
with MARKER.open("x") as marker:
    marker.write(REFERENCE)

try:
    with urllib.request.urlopen(
        request, timeout=60
    ) as response:
        result = json.load(response)

    print(json.dumps(result, indent=2))

    payload = (result.get("data") or {}).get(
        "orderCreate"
    ) or {}

    if result.get("errors") or payload.get("userErrors"):
        print("FAIL: Review Shopify response.")
    elif payload.get("order"):
        order = payload["order"]
        if order.get("test") is True:
            print("PASS: Test order created")
        else:
            print("WARNING: Test flag not confirmed")

        Path("test_multi_product_result.json").write_text(
            json.dumps(order, indent=2)
        )
    else:
        print("UNKNOWN: Reconcile before retrying.")

except Exception as error:
    print("UNKNOWN: Order submission outcome uncertain.")
    print(type(error).__name__)
    print("Check Shopify Orders before any retry.")
