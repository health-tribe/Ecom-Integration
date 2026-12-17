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



from datetime import datetime, timezone
import time

ORDER_ID = "gid://shopify/Order/19125215264802"

SHIPMENT_1 = "gid://shopify/Fulfillment/7459983425570"
SHIPMENT_2 = "gid://shopify/Fulfillment/7459986604066"

def create_event(fulfillment_id, status):

    mutation = """
    mutation CreateEvent($event: FulfillmentEventInput!) {
      fulfillmentEventCreate(fulfillmentEvent: $event) {
        fulfillmentEvent {
          id
          status
          happenedAt
          message
        }
        userErrors {
          field
          message
        }
      }
    }
    """

    variables = {
        "event": {
            "fulfillmentId": fulfillment_id,
            "status": status,
            "happenedAt": datetime.now(
                timezone.utc
            ).isoformat(),
            "message": "HEALTH TRIBE SIMULATION: " + status,
            "city": "Mumbai",
            "country": "India"
        }
    }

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
            "Uncertain event outcome. "
            "Reconcile before retrying: "
            + type(error).__name__
        )

    print(json.dumps(result, indent=2))

    payload = (
        result.get("data") or {}
    ).get("fulfillmentEventCreate") or {}

    if (
        result.get("errors")
        or payload.get("userErrors")
        or not payload.get("fulfillmentEvent")
    ):
        raise SystemExit("Event creation not confirmed.")

    print("PASS:", status)
    time.sleep(2)


result = graphql("Verify remaining shipment", """
{
  order(id: "gid://shopify/Order/19125215264802") {
    test
    sourceIdentifier
    cancelledAt
    fulfillments {
      id
      displayStatus
      trackingInfo {
        number
      }
    }
  }
}
""")

if not result or not result.get("order"):
    raise SystemExit("Verification failed.")

order = result["order"]

if (
    order["test"] is not True
    or order["sourceIdentifier"] != "HT-TEST-004"
    or order["cancelledAt"] is not None
):
    raise SystemExit("Safety check failed.")

shipment = next(
    (
        f for f in order["fulfillments"]
        if f["id"] == SHIPMENT_2
    ),
    None
)

if not shipment:
    raise SystemExit("Shipment not found.")

if not any(
    t["number"] == "HTTESTAWB00402"
    for t in shipment["trackingInfo"]
):
    raise SystemExit("AWB mismatch.")

status = shipment["displayStatus"]

if status == "DELIVERED":
    raise SystemExit("Shipment already delivered.")

if status not in ("IN_TRANSIT", "OUT_FOR_DELIVERY"):
    raise SystemExit("Unexpected shipment status.")

confirmation = input("Type COMPLETE DELIVERY: ")

if confirmation != "COMPLETE DELIVERY":
    raise SystemExit("Aborted.")

if status == "IN_TRANSIT":
    create_event(SHIPMENT_2, "OUT_FOR_DELIVERY")

create_event(SHIPMENT_2, "DELIVERED")

print("DELIVERY COMPLETION SIMULATED")
