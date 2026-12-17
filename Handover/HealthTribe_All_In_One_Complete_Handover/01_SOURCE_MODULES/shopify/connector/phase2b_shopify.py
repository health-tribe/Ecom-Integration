"""Shopify-specific order translation. Live writes require explicit test enablement."""
from decimal import Decimal
from connector.phase2a import Conflict
from connector.phase2a_shopify import gid
from connector.shopify_adapter import ShopifyAdapter
from connector.commerce import ShopifyCommerce
from connector.phase2b_orders import key

class ShopifyOrderProvider:
    supports_location_routing=False
    def __init__(self,connection,client_factory,ledger,recovery,*,allow_test_writes=False):
        if connection.provider!='SHOPIFY' or connection.status not in {'ACTIVE','DRAINING'}: raise Conflict('Shopify connection unavailable')
        self.connection,self.client_factory,self.ledger,self.recovery=connection,client_factory,ledger,recovery
        self.allow_test_writes=allow_test_writes is True
    def client(self):
        client=self.client_factory(self.connection)
        if client.auth.shop!=self.connection.store_id: raise Conflict('Shop identity mismatch')
        return client
    async def owned(self,commerce,id,reference):
        row=await commerce.get_order(gid(id,'Order'))
        if row.get('id')!=id or row.get('test') is not True or row.get('sourceIdentifier')!=reference: raise Conflict('Order ownership verification failed')
        return row
    def adapter(self,client):
        if not self.allow_test_writes or self.recovery is None: raise Conflict('Test execution disabled or recovery unavailable')
        return ShopifyAdapter(client,self.ledger,self.connection,self.recovery,historical=self.connection.status=='DRAINING')
    async def dispatch(self,order,lines,reference,operation_id):
        if not self.allow_test_writes or self.connection.status!='ACTIVE' or order.test is not True: raise Conflict('Test dispatch disabled')
        if not order.shipping_address or any(x['location_ids'] for x in lines): raise Conflict('Unsupported fulfilment instructions')
        items=[{'variantId':gid(x['external_variant_id'],'ProductVariant'),'quantity':x['quantity'],'requiresShipping':True,'priceSet':{'shopMoney':{'amount':x['unit_price'],'currencyCode':order.currency}}} for x in lines]
        payload={'test':True,'currency':order.currency,'taxesIncluded':True,'lineItems':items,'shippingAddress':order.shipping_address,'transactions':[{'kind':'SALE','status':'SUCCESS','gateway':'Health Tribe Test','test':True,'amountSet':{'shopMoney':{'amount':order.total,'currencyCode':order.currency}}}]}
        async with self.client() as client:
            return await self.adapter(client).create_order(operation_id=operation_id,order_reference=reference,order=payload,inventory_behaviour='DECREMENT_OBEYING_POLICY',recovery_expected_amount=order.total)
    async def status(self,id,reference):
        async with self.client() as client:
            row=await self.owned(ShopifyCommerce(client),id,reference)
            return {'external_order_id':id,'financial_status':row['displayFinancialStatus'],'fulfilment_status':row['displayFulfillmentStatus'],'cancelled':bool(row['cancelledAt']),'total':row['totalPriceSet']['shopMoney']['amount'],'currency':row['totalPriceSet']['shopMoney']['currencyCode']}
    async def shipments(self,id,reference):
        async with self.client() as client:
            commerce=ShopifyCommerce(client); await self.owned(commerce,id,reference); row=await commerce.get_shipments(id)
            if row['id']!=id: raise Conflict('Order mismatch')
            return {'external_order_id':id,'shipments':[{'external_id':x['id'],'status':x['status'],'shipment_status':x['displayStatus'],'quantity':x['totalQuantity'],'tracking':x['trackingInfo']} for x in row['fulfillments']]}
    async def returns(self,id,reference):
        async with self.client() as client:
            commerce=ShopifyCommerce(client); await self.owned(commerce,id,reference); row=await commerce.get_returns(id)
            return {'external_order_id':id,'returns':[{'external_id':x['id'],'status':x['status'],'quantity':x['totalQuantity']} for x in row['nodes']],'has_more':row['pageInfo']['hasNextPage']}
    async def action(self,route,approval,operation_id):
        if not self.allow_test_writes or approval.test is not True: raise Conflict('Test action disabled')
        ref='HT-TEST-'+key(route['partner_id'],route['order_id']); id=route['external_id']
        async with self.client() as client:
            await self.owned(ShopifyCommerce(client),id,ref); adapter=self.adapter(client)
            common=dict(operation_id=operation_id,order_id=id,reference=ref)
            if approval.kind=='CANCEL': return await adapter.cancel_order(**common,restock=approval.restock,refund=False)
            if approval.kind=='REFUND': return await adapter.create_refund(**common,line_item_id=gid(approval.external_line_id,'LineItem'),quantity=approval.quantity,amount=Decimal(approval.amount))
            if approval.kind=='RETURN': return await adapter.create_return(**common,fulfillment_line_item_id=gid(approval.external_line_id,'FulfillmentLineItem'),quantity=approval.quantity)
            raise Conflict('Unsupported action')
