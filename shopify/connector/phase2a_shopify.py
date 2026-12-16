"""Read-only Shopify adapter for onboarding before an ACTIVE write adapter exists."""
import re
from decimal import Decimal, InvalidOperation
from connector.phase2a import Page, Conflict
from connector.client import ShopifyClient, ShopifyError
from connector.commerce import ShopifyCommerce
from connector.merchant_auth import MerchantOfflineAuth, MerchantAuthError, scope_set

VERIFY = '''query VerifyMerchant {
  shop { id myshopifyDomain }
  currentAppInstallation { accessScopes { handle } }
}'''
INCREMENTAL = '''query CatalogueIncremental($first: Int!, $after: String, $filter: String!) {
  productVariants(first: $first, after: $after, query: $filter, sortKey: ID) {
    nodes { id title sku price product { id title status } inventoryItem { id tracked } }
    pageInfo { hasNextPage endCursor }
  }
}'''
LOCATIONS = '''query IntegrationLocations($after: String) {
  locations(first: 50, after: $after, includeInactive: true, includeLegacy: true) {
    nodes { id name isActive fulfillsOnlineOrders }
    pageInfo { hasNextPage endCursor }
  }
}'''
LOCATION = '''query IntegrationLocation($id: ID!) {
  location(id: $id) { id name isActive fulfillsOnlineOrders }
}'''


def gid(value, kind):
    if not isinstance(value,str) or not re.fullmatch(r'gid://shopify/'+kind+r'/[0-9]+',value):
        raise Conflict('Invalid provider identifier')
    return value


def variant(row):
    p, i = row['product'], row['inventoryItem']
    price = Decimal(row['price'])
    if not price.is_finite() or price < 0: raise Conflict('Invalid provider price')
    if type(i['tracked']) is not bool or p['status'] not in {'ACTIVE','DRAFT','ARCHIVED','UNLISTED'}: raise Conflict('Invalid provider product status')
    return {'external_variant_id': gid(row['id'],'ProductVariant'), 'external_product_id':gid(p['id'],'Product'),
            'external_inventory_item_id':gid(i['id'],'InventoryItem'), 'partner_sku':row.get('sku'),
            'product_title':p['title'], 'variant_title':row['title'], 'provider_price':str(price),
            'active':p['status']=='ACTIVE', 'tracked':i['tracked']}


def location(row):
    if type(row['isActive']) is not bool or type(row['fulfillsOnlineOrders']) is not bool: raise Conflict('Invalid provider location status')
    return {'external_location_id':gid(row['id'],'Location'), 'location_name':row['name'],
            'active':row['isActive'],'fulfils_online_orders':row['fulfillsOnlineOrders']}


def page(data, normalize):
    info=data['pageInfo']
    if type(info['hasNextPage']) is not bool or not isinstance(data['nodes'],list): raise Conflict('Invalid provider page')
    cursor=info.get('endCursor')
    if cursor is not None and (not isinstance(cursor,str) or len(cursor)>4096): raise Conflict('Invalid provider cursor')
    return Page([normalize(x) for x in data['nodes']],info['hasNextPage'],cursor)


class ShopifyReadProvider:
    def __init__(self, connection, oauth, client_factory=ShopifyClient):
        if connection.provider!='SHOPIFY': raise Conflict('Provider mismatch')
        self.connection,self.oauth,self.client_factory=connection,oauth,client_factory

    def client(self): return self.client_factory(MerchantOfflineAuth(self.oauth,self.connection))

    async def verify(self):
        try:
            async with self.client() as client: data=await client.graphql(VERIFY)
            if data['shop']['myshopifyDomain']!=self.connection.store_id: raise Conflict('Verification unsuccessful')
            granted=scope_set(','.join(x['handle'] for x in data['currentAppInstallation']['accessScopes']))
            if not self.oauth.required_scopes.issubset(granted): raise Conflict('Verification unsuccessful')
            return {'verification':'PASSED','shop_id':gid(data['shop']['id'],'Shop'),'granted_scopes':sorted(granted)}
        except (ShopifyError,MerchantAuthError,KeyError,TypeError,ValueError): raise Conflict('Verification unsuccessful') from None

    async def catalogue_page(self,cursor,since,until):
        try:
            async with self.client() as client:
                if since is None: data=await ShopifyCommerce(client).get_catalogue_page(50,cursor)
                else:
                    # Both timestamps are server-generated, not raw user search strings.
                    data=(await client.graphql(INCREMENTAL,{'first':50,'after':cursor,'filter':f"updated_at:>='{since}' updated_at:<='{until}'"}))['productVariants']
            return page(data,variant)
        except (ShopifyError,MerchantAuthError,KeyError,TypeError,ValueError,InvalidOperation): raise Conflict('Catalogue read unsuccessful') from None

    async def locations(self,cursor):
        try:
            async with self.client() as client: data=await client.graphql(LOCATIONS,{'after':cursor})
            return page(data['locations'],location)
        except (ShopifyError,MerchantAuthError,KeyError,TypeError,ValueError): raise Conflict('Location read unsuccessful') from None

    async def location(self,external_id):
        try:
            async with self.client() as client: data=await client.graphql(LOCATION,{'id':gid(external_id,'Location')})
            return location(data['location']) if data.get('location') else None
        except (ShopifyError,MerchantAuthError,KeyError,TypeError,ValueError): raise Conflict('Location read unsuccessful') from None

    async def inventory(self,external_id):
        from connector.phase2b_inventory import InventoryEvidence
        try:
            async with self.client() as client:
                row=await ShopifyCommerce(client).get_inventory(gid(external_id,'ProductVariant'))
            if row['id']!=external_id: raise Conflict('Variant mismatch')
            item=row['inventoryItem']; central=row['inventoryQuantity']; levels=item['inventoryLevels']; locations={}
            if type(item['tracked']) is not bool or (central is not None and type(central) is not int): raise Conflict('Invalid inventory evidence')
            for node in levels['nodes']:
                key=gid(node['location']['id'],'Location'); values=[x['quantity'] for x in node['quantities'] if x['name']=='available']
                if key in locations or len(values)!=1 or type(values[0]) is not int: raise Conflict('Invalid location evidence')
                locations[key]=values[0]
            more=levels['pageInfo']['hasNextPage']
            if type(more) is not bool: raise Conflict('Invalid inventory pagination')
            return InventoryEvidence(central,item['tracked'],locations,not more)
        except (ShopifyError,MerchantAuthError,KeyError,TypeError,ValueError): raise Conflict('Inventory read unsuccessful') from None
