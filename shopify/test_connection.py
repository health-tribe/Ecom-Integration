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
    "client_secret": client_secret
}).encode()

try:
    request = urllib.request.Request(
        f"https://{SHOP}/admin/oauth/access_token",
        data=payload,
        headers={
            "Content-Type":
            "application/x-www-form-urlencoded"
        }
    )

    with urllib.request.urlopen(request, timeout=30) as response:
        auth = json.load(response)

    print("\nPASS: Authentication successful")
    print("Token expiry:", auth.get("expires_in"))

    scopes = set(auth.get("scope", "").split(","))

    for scope in [
        "read_products",
        "read_inventory",
        "read_locations",
        "read_orders",
        "write_orders"
    ]:
        print(scope, ":", 
              "GRANTED" if scope in scopes else "MISSING")

    query = """
    {
      shop {
        name
        myshopifyDomain
        currencyCode
      }
    }
    """

    request = urllib.request.Request(
        f"https://{SHOP}/admin/api/{API_VERSION}/graphql.json",
        data=json.dumps({"query": query}).encode(),
        headers={
            "Content-Type": "application/json",
            "X-Shopify-Access-Token": auth["access_token"]
        }
    )

    with urllib.request.urlopen(request, timeout=30) as response:
        result = json.load(response)

    if result.get("errors"):
        print("FAIL: GraphQL query failed")
    else:
        print("\nPASS: Shopify API connected")
        print(json.dumps(result["data"], indent=2))

except urllib.error.HTTPError as error:
    print("FAIL: HTTP status", error.code)

except urllib.error.URLError:
    print("FAIL: Network connection error")

