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
        connection
    ):

        if (
            connection.provider != "SHOPIFY"
            or connection.status != "ACTIVE"
        ):
            raise ValueError(
                "Active Shopify connection required"
            )

        if client.auth.shop != connection.store_id:
            raise ValueError(
                "Shop identity mismatch"
            )

        self.connection = connection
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

        return await self.orders.create_order(
            **kwargs
        )

    async def cancel_order(self, **kwargs):

        return await self.cancellations.cancel_order(
            **kwargs
        )

    async def create_refund(self, **kwargs):

        return await self.after_sales.create_refund(
            **kwargs
        )

    async def create_return(self, **kwargs):

        return await self.after_sales.create_return(
            **kwargs
        )

    async def close(self):

        await self.client.http.aclose()
