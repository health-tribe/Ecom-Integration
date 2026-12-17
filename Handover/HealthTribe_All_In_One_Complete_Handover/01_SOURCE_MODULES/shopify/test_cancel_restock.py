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



import time

verify_query = """
{
  order(id: "gid://shopify/Order/19125241184290") {
    id
    name
    test
    sourceIdentifier
    cancelledAt
    cancelReason
    displayFinancialStatus
    displayFulfillmentStatus
  }
}
"""

result = graphql("Pre-cancellation verification", verify_query)

if not result or not result.get("order"):
    raise SystemExit("Order verification failed.")

order = result["order"]

if (
    order["test"] is not True
    or order["sourceIdentifier"] != "HT-TEST-005"
    or order["displayFinancialStatus"] != "PAID"
    or order["displayFulfillmentStatus"] != "UNFULFILLED"
    or order["cancelledAt"] is not None
):
    raise SystemExit("Safety check failed. Cancellation aborted.")


payment = graphql("Verify simulated payment", """
{
  order(id: "gid://shopify/Order/19125241184290") {
    test
    transactions {
      test
      kind
      status
      gateway
    }
  }
}
""")

if not payment or not payment.get("order"):
    raise SystemExit("Payment verification failed.")

p = payment["order"]
tx = p["transactions"]

if (
    p["test"] is not True
    or len(tx) != 1
    or tx[0]["test"] is not True
    or tx[0]["gateway"] != "Health Tribe Test"
    or tx[0]["kind"] != "SALE"
    or tx[0]["status"] != "SUCCESS"
):
    raise SystemExit("Unsafe payment configuration. Aborting.")


confirmation = input("Type CANCEL AND RESTOCK TEST ORDER to proceed: ")

if confirmation != "CANCEL AND RESTOCK TEST ORDER":
    raise SystemExit("Cancellation aborted.")

result = graphql("Cancel test order", """
mutation {
  orderCancel(
    orderId: "gid://shopify/Order/19125241184290"
    reason: OTHER
    refundMethod: {
      originalPaymentMethodsRefund: true
    }
    restock: true
    notifyCustomer: false
    staffNote: "Health Tribe integration test"
  ) {
    job {
      id
      done
    }
    orderCancelUserErrors {
      field
      message
      code
    }
  }
}
""")

if result is None:
    raise SystemExit(
        "Uncertain cancellation outcome. Verify before retrying."
    )

payload = result["orderCancel"]

if payload["orderCancelUserErrors"]:
    raise SystemExit("Cancellation rejected. Review errors.")

if not payload.get("job"):
    raise SystemExit("No cancellation job returned. Reconcile.")

print("Cancellation request accepted.")

for attempt in range(6):
    result = graphql("Verify cancellation", verify_query)

    if result and result.get("order"):
        if result["order"]["cancelledAt"]:
            print("PASS: Order cancellation confirmed")
            break

    time.sleep(3)
else:
    print("Cancellation not yet confirmed. Reconcile before retry.")

