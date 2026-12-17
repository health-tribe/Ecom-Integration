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



from datetime import datetime, timezone
import time

ORDER_ID = "gid://shopify/Order/19125215264802"

SHIPMENT_1 = "gid://shopify/Fulfillment/7459983425570"
SHIPMENT_2 = "gid://shopify/Fulfillment/7459986604066"

verify = graphql("Verify test shipments", """
{
  order(id: "gid://shopify/Order/19125215264802") {
    id
    test
    sourceIdentifier
    fulfillments {
      id
      trackingInfo {
        number
      }
      events(first: 20) {
        nodes {
          status
          message
        }
        pageInfo {
          hasNextPage
        }
      }
    }
  }
}
""")

if not verify or not verify.get("order"):
    raise SystemExit("Order verification failed.")

order = verify["order"]

if (
    order["test"] is not True
    or order["sourceIdentifier"] != "HT-TEST-004"
):
    raise SystemExit("Safety check failed.")

shipments = {
    f["id"]: f for f in order["fulfillments"]
}

expected = {
    SHIPMENT_1: "HTTESTAWB00401",
    SHIPMENT_2: "HTTESTAWB00402"
}

for shipment_id, awb in expected.items():
    shipment = shipments.get(shipment_id)

    if not shipment:
        raise SystemExit("Expected shipment not found.")

    numbers = [
        t["number"] for t in shipment["trackingInfo"]
    ]

    if awb not in numbers:
        raise SystemExit("Tracking number mismatch.")

    if shipment["events"]["pageInfo"]["hasNextPage"]:
        raise SystemExit("Unexpected event pagination.")

    if shipment["events"]["nodes"]:
        raise SystemExit(
            "Events already exist. Reconcile before retrying."
        )

confirmation = input(
    "Type SIMULATE DELIVERY to proceed: "
)

if confirmation != "SIMULATE DELIVERY":
    raise SystemExit("Simulation aborted.")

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
            request, timeout=60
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

create_event(SHIPMENT_1, "IN_TRANSIT")
create_event(SHIPMENT_2, "IN_TRANSIT")
create_event(SHIPMENT_1, "OUT_FOR_DELIVERY")
create_event(SHIPMENT_1, "DELIVERED")

print("DELIVERY SIMULATION COMPLETED")
