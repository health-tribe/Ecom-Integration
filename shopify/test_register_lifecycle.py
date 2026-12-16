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



import time

URI = (
    "https://millennium-persistent-biblical-still"
    ".trycloudflare.com/webhooks/shopify"
)

TOPICS = [
    "ORDERS_UPDATED",
    "ORDERS_CANCELLED",
    "FULFILLMENTS_CREATE",
    "FULFILLMENTS_UPDATE",
    "FULFILLMENT_EVENTS_CREATE",
    "REFUNDS_CREATE",
    "RETURNS_CLOSE"
]

existing = graphql("Audit subscriptions", """
{
  webhookSubscriptions(first: 100) {
    nodes {
      id
      topic
      uri
    }
    pageInfo {
      hasNextPage
    }
  }
}
""")

if not existing or "webhookSubscriptions" not in existing:
    raise SystemExit("Subscription audit failed.")

subscriptions = existing["webhookSubscriptions"]

if subscriptions["pageInfo"]["hasNextPage"]:
    raise SystemExit("Additional subscriptions require review.")

registered = subscriptions["nodes"]

if not any(
    s["topic"] == "INVENTORY_LEVELS_UPDATE"
    and s["uri"] == URI
    for s in registered
):
    raise SystemExit("Expected inventory subscription not found.")

print("Topics to register:")
for topic in TOPICS:
    print(topic)

confirmation = input("Type REGISTER LIFECYCLE WEBHOOKS: ")

if confirmation != "REGISTER LIFECYCLE WEBHOOKS":
    raise SystemExit("Aborted.")

completed = []
failed = []

for topic in TOPICS:

    if any(s["topic"] == topic for s in registered):
        print("SKIPPED: Existing subscription", topic)
        continue

    mutation = """
    mutation {
      webhookSubscriptionCreate(
        topic: %s
        webhookSubscription: {
          uri: "%s"
          includeFields: ["id"]
        }
      ) {
        webhookSubscription {
          id
          topic
          uri
          includeFields
        }
        userErrors {
          field
          message
        }
      }
    }
    """ % (topic, URI)

    result = graphql(
        "Register " + topic,
        mutation
    )

    if result is None:
        print("UNCERTAIN:", topic)
        print("Stopping. Audit before retrying.")
        break

    payload = result.get(
        "webhookSubscriptionCreate"
    ) or {}

    if (
        payload.get("userErrors")
        or not payload.get("webhookSubscription")
    ):
        failed.append(topic)
        print("FAILED:", topic)
    else:
        completed.append(topic)
        print("PASS:", topic)

    time.sleep(1)

print("Registered:", completed)
print("Failed:", failed)
print("Successful registrations:", len(completed))
