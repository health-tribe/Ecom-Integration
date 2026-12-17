import subprocess
import getpass

credentials = {
    "shopify_client_id": input("Client ID: ").strip(),
    "shopify_client_secret": getpass.getpass("Client secret: ")
}

for name, value in credentials.items():
    if not value:
        raise SystemExit("Credential cannot be empty")

    subprocess.run([
        "security",
        "add-generic-password",
        "-a", "healthtribe",
        "-s", name,
        "-w", value,
        "-U"
    ], check=True)

print("PASS: Credentials stored in macOS Keychain")
