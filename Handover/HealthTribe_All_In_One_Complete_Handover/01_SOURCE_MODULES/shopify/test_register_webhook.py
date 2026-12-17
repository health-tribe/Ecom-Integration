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



existing = graphql("Check existing subscriptions", """
{
  webhookSubscriptions(first: 50) {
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
    raise SystemExit("Subscription verification failed.")

subscriptions = existing["webhookSubscriptions"]

if subscriptions["pageInfo"]["hasNextPage"]:
    raise SystemExit("Additional subscriptions require review.")

if any(
    node["topic"] == "INVENTORY_LEVELS_UPDATE"
    for node in subscriptions["nodes"]
):
    raise SystemExit("Inventory webhook already exists.")

confirmation = input(
    "Type REGISTER INVENTORY WEBHOOK: "
)

if confirmation != "REGISTER INVENTORY WEBHOOK":
    raise SystemExit("Registration aborted.")

result = graphql("Register inventory webhook", """
mutation {
  webhookSubscriptionCreate(
    topic: INVENTORY_LEVELS_UPDATE
    webhookSubscription: {
      uri: "https://millennium-persistent-biblical-still.trycloudflare.com/webhooks/shopify"
    }
  ) {
    webhookSubscription {
      id
      topic
      uri
    }
    userErrors {
      field
      message
    }
  }
}
""")

if not result:
    raise SystemExit(
        "Registration outcome uncertain. Run audit before retry."
    )

payload = result.get("webhookSubscriptionCreate") or {}

if (
    payload.get("userErrors")
    or not payload.get("webhookSubscription")
):
    raise SystemExit("Subscription creation not confirmed.")

print("PASS: Inventory webhook registered.")
