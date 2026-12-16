import asyncio
import json

from decimal import Decimal

from shopify_config import get_credentials

from connector.client import (
    ShopifyClient,
    ClientCredentialsAuth
)
from connector.operations import OperationLedger
from connector.write_executor import ProtectedWriteExecutor
from connector.commerce import ShopifyCommerce
from connector.cancellation import ShopifyCancellation


ORDER_ID = "gid://shopify/Order/19125379760162"
REFERENCE = "HT-TEST-007"
OPERATION_ID = "HT-TEST-007-CANCEL"
PARTNER_ID = "EARTHED-SOUL-TEST"

VARIANT_ID = (
    "gid://shopify/ProductVariant/70425737166882"
)


async def main():

    client_id, secret = get_credentials()

    auth = ClientCredentialsAuth(
        "earthed-soul.myshopify.com",
        client_id,
        secret
    )

    ledger = OperationLedger("live_operations.db")

    async with ShopifyClient(auth) as client:

        commerce = ShopifyCommerce(client)

        executor = ProtectedWriteExecutor(
            client, ledger, PARTNER_ID
        )

        cancellation = ShopifyCancellation(
            executor, commerce
        )

        order = await commerce.get_order(ORDER_ID)

        assert order["test"] is True
        assert order["sourceIdentifier"] == REFERENCE
        assert order["cancelledAt"] is None
        assert order["displayFinancialStatus"] == "PAID"

        assert (
            order["displayFulfillmentStatus"]
            == "UNFULFILLED"
        )

        assert Decimal(
            order["totalReceivedSet"]["shopMoney"]["amount"]
        ) == Decimal("708.00")

        assert Decimal(
            order["totalRefundedSet"]["shopMoney"]["amount"]
        ) == Decimal("0")

        inventory_before = await commerce.get_inventory(
            VARIANT_ID
        )

        print("PASS: Order safety verification")
        print("Order:", order["name"])
        print("Refund requested: INR 708")
        print("Restock: False")

        confirmation = input(
            "Type CANCEL CONNECTOR TEST ORDER: "
        )

        if confirmation != "CANCEL CONNECTOR TEST ORDER":
            raise SystemExit("Aborted.")

        result = await cancellation.cancel_order(
            operation_id=OPERATION_ID,
            order_id=ORDER_ID,
            reference=REFERENCE,
            restock=False,
            refund=True,
            reason="OTHER"
        )

        print("\nCANCELLATION SUBMISSION")
        print(json.dumps(result, indent=2))

        if result["status"] != "CANCELLATION_SUBMITTED":
            raise SystemExit(
                "Cancellation not confirmed. Reconcile first."
            )

        assert result["executed"] is True

        final = None

        for attempt in range(1, 6):

            print(f"Verification attempt {attempt}/5")

            final = await cancellation.verify_cancellation(
                ORDER_ID
            )

            if (
                final["cancelled"]
                and final["financial_status"] == "REFUNDED"
                and Decimal(
                    final["total_refunded"]["amount"]
                ) == Decimal("708.00")
            ):
                break

            if attempt < 5:
                await asyncio.sleep(2)

        print("\nCANCELLATION VERIFICATION")
        print(json.dumps(final, indent=2))

        if not final["cancelled"]:
            raise SystemExit(
                "Cancellation pending. Do not resubmit."
            )

        assert final["financial_status"] == "REFUNDED"

        assert Decimal(
            final["total_refunded"]["amount"]
        ) == Decimal("708.00")

        print("PASS: Cancellation and refund verified")

        duplicate = await cancellation.cancel_order(
            operation_id=OPERATION_ID,
            order_id=ORDER_ID,
            reference=REFERENCE,
            restock=False,
            refund=True,
            reason="OTHER"
        )

        assert duplicate["executed"] is False
        assert duplicate["status"] == "ALREADY_CANCELLED"

        print("PASS: Repeated cancellation blocked")

        inventory_after = await commerce.get_inventory(
            VARIANT_ID
        )

        assert (
            inventory_before["inventoryQuantity"]
            == inventory_after["inventoryQuantity"]
        )

        print("PASS: Inventory unchanged")

        print("\nFINAL SUMMARY")
        print("Order: #1007")
        print("Cancellation: VERIFIED")
        print("Refund: INR 708")
        print("Duplicate cancellation: BLOCKED")
        print("Inventory: UNCHANGED")
        print("Token acquisitions:", auth.token_requests)
        print("PASS: Consolidated cancellation test")


if __name__ == "__main__":
    asyncio.run(main())
