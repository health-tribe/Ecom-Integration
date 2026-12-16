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



graphql("Tax-inclusive financial verification", """
{
  order(id: "gid://shopify/Order/19125249212450") {
    id
    name
    test
    sourceIdentifier
    taxesIncluded
    displayFinancialStatus
    displayFulfillmentStatus

    subtotalPriceSet {
      shopMoney {
        amount
        currencyCode
      }
    }

    totalTaxSet {
      shopMoney {
        amount
      }
    }

    totalShippingPriceSet {
      shopMoney {
        amount
      }
    }

    totalPriceSet {
      shopMoney {
        amount
      }
    }

    totalReceivedSet {
      shopMoney {
        amount
      }
    }

    totalOutstandingSet {
      shopMoney {
        amount
      }
    }

    lineItems(first: 10) {
      nodes {
        id
        name
        quantity
        requiresShipping
        originalUnitPriceSet {
          shopMoney {
            amount
          }
        }
        taxLines {
          title
          rate
          priceSet {
            shopMoney {
              amount
            }
          }
        }
        variant {
          id
          price
          inventoryQuantity
        }
      }
    }

    shippingLines(first: 10) {
      nodes {
        title
        originalPriceSet {
          shopMoney {
            amount
          }
        }
        taxLines {
          title
          rate
          priceSet {
            shopMoney {
              amount
            }
          }
        }
      }
    }

    transactions {
      kind
      status
      gateway
      test
      amountSet {
        shopMoney {
          amount
        }
      }
    }
  }
}
""")

print("\nTAX-INCLUSIVE VERIFICATION COMPLETED")
