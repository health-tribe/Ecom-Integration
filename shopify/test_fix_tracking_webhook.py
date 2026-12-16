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



result = graphql("Update tracking webhook subscription", """
mutation {
  webhookSubscriptionUpdate(
    id: "gid://shopify/WebhookSubscription/2139732836386"
    webhookSubscription: {
      includeFields: [
        "id",
        "order_id",
        "updated_at",
        "tracking_number",
        "tracking_numbers",
        "tracking_company",
        "status",
        "shipment_status"
      ]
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
""")

payload = (result or {}).get(
    "webhookSubscriptionUpdate"
) or {}

if (
    payload.get("userErrors")
    or not payload.get("webhookSubscription")
):
    raise SystemExit("Subscription update not confirmed.")

print("PASS: Tracking webhook configuration updated.")
