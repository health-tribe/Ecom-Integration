from connector.commerce import ShopifyCommerce
from connector.order_writer import ShopifyOrderWriter
from connector.cancellation import ShopifyCancellation
from connector.after_sales import ShopifyAfterSales
from connector.write_executor import ProtectedWriteExecutor


class ShopifyAdapter:

    def __init__(
        self,
        client,
        ledger,
        connection,
        financial_recovery=None,
        *, historical=False
    ):

        if (
            connection.provider != "SHOPIFY"
            or (connection.status != "ACTIVE" and not (historical is True and connection.status == "DRAINING"))
        ):
            raise ValueError(
                "Active Shopify connection required"
            )

        if client.auth.shop != connection.store_id:
            raise ValueError(
                "Shop identity mismatch"
            )

        self.connection = connection
        self.financial_recovery = financial_recovery
        if financial_recovery is not None:
            from pathlib import Path
            if Path(financial_recovery.operation_db).resolve() != Path(ledger.db_path).resolve():
                raise ValueError("Recovery and operation ledger must share a database")
        self.client = client

        self.commerce = ShopifyCommerce(client)

        self.executor = ProtectedWriteExecutor(
            client,
            ledger,
            connection.partner_id
        )

        self.orders = ShopifyOrderWriter(
            self.executor,
            test_mode=True
        )

        self.cancellations = ShopifyCancellation(
            self.executor,
            self.commerce
        )

        self.after_sales = ShopifyAfterSales(
            self.executor,
            self.commerce
        )

    async def get_shop(self):

        return await self.commerce.get_shop()

    async def get_catalogue_page(
        self, first=50, cursor=None
    ):

        return await self.commerce.get_catalogue_page(
            first, cursor
        )

    async def get_inventory(self, variant_id):

        return await self.commerce.get_inventory(
            variant_id
        )

    async def get_order(self, order_id):

        return await self.commerce.get_order(
            order_id
        )

    async def get_shipments(self, order_id):

        return await self.commerce.get_shipments(
            order_id
        )

    async def get_returns(self, order_id):

        return await self.commerce.get_returns(
            order_id
        )

    async def create_order(self, **kwargs):

        if self.connection.status != "ACTIVE":
            raise ValueError("Historical connection cannot create orders")

        return await self._protected_call(self.orders.create_order, "order_reference", kwargs)

    async def cancel_order(self, **kwargs):

        return await self._protected_call(self.cancellations.cancel_order, "reference", kwargs)

    async def create_refund(self, **kwargs):

        return await self._protected_call(self.after_sales.create_refund, "reference", kwargs)

    async def create_return(self, **kwargs):

        return await self._protected_call(self.after_sales.create_return, "reference", kwargs)

    async def _protected_call(self, method, reference_key, kwargs):
        if self.financial_recovery is None:
            return await method(**kwargs)
        kwargs = dict(kwargs)
        # Only trusted backend callers may provide the approved cumulative amount.
        expected = kwargs.pop("recovery_expected_amount", None)
        if "amount" in kwargs:
            if expected is not None and str(expected) != str(kwargs["amount"]):
                raise ValueError("Conflicting refund recovery amount")
            expected = kwargs["amount"]
        metadata = {
            "store_id": self.connection.store_id,
            "order_reference": kwargs[reference_key],
            "external_order_id": kwargs.get("order_id"),
            "expected_amount": expected,
            "expected_currency": "INR"
        }
        token = self.executor.recovery_context.set(metadata)
        try:
            return await method(**kwargs)
        finally:
            self.executor.recovery_context.reset(token)

    async def close(self):

        await self.client.http.aclose()
