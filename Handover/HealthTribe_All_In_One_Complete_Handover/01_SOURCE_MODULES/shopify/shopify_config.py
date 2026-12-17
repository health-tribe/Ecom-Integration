import subprocess

SHOP = "earthed-soul.myshopify.com"
API_VERSION = "2026-10"

def get_credential(name):
    return subprocess.check_output([
        "security",
        "find-generic-password",
        "-a", "healthtribe",
        "-s", name,
        "-w"
    ], text=True).strip()

def get_credentials():
    return (
        get_credential("shopify_client_id"),
        get_credential("shopify_client_secret")
    )
