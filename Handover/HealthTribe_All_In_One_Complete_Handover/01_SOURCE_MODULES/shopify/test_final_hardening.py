import asyncio
import sqlite3
import time
from types import SimpleNamespace
from urllib.parse import parse_qs, urlencode, urlsplit
from unittest.mock import AsyncMock

import httpx
import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from inventory_event_processor import process
from webhook_receiver import create_app
from test_inventory_processor import add_event, statuses
from test_merchant_admin import (
    oauth, authorise, callback_params, api_client, FakePartners,
    FakeConnections, FakeIncidents, BASE
)
from connector.operations import OperationLedger, OperationConflict
from connector.financial_recovery import FinancialRecovery
from connector.write_executor import ProtectedWriteExecutor
from connector.event_worker import AutomaticLifecycleWorker, RetryQueue
from connector.admin_api import create_admin_router, AdminPrincipal
from connector.client import ShopifyClient
from connector import admin_api

SHOP = 'test.myshopify.com'
OTHER = 'other.myshopify.com'

@pytest.fixture
def inbox(tmp_path):
    path = tmp_path / 'inbox.db'
    create_app('synthetic-secret', path, {SHOP, OTHER})
    RetryQueue(path)
    return path


def test_inventory_scoped_batch(inbox):
    add_event(inbox, 'd1', 'e1', 10)
    add_event(inbox, 'd2', 'e2', 20, shop=OTHER)
    add_event(inbox, 'd3', 'e3', 30, location=101)
    assert process(inbox, store_id=SHOP, limit=1, worker_mode=True)['processed'] == 1
    assert statuses(inbox) == ['PROCESSED', 'PENDING', 'PENDING']
    assert process(inbox, store_id=SHOP, worker_mode=True)['processed'] == 1
    assert statuses(inbox) == ['PROCESSED', 'PENDING', 'PROCESSED']


def test_inventory_future_retry_not_processed(inbox):
    add_event(inbox, 'd1', 'e1', 10)
    with sqlite3.connect(inbox) as conn:
        conn.execute('UPDATE webhook_events SET next_attempt_at=?', (time.time()+3600,))
    assert process(inbox, store_id=SHOP, worker_mode=True)['inspected'] == 0
    assert statuses(inbox) == ['PENDING']


def test_invalid_inventory_timestamp(inbox):
    import json
    add_event(inbox, 'd1', 'e1', 10)
    with sqlite3.connect(inbox) as conn:
        payload = json.loads(conn.execute('SELECT payload FROM webhook_events').fetchone()[0])
        payload['updated_at'] = 123
        conn.execute('UPDATE webhook_events SET payload=?', (json.dumps(payload).encode(),))
    assert process(inbox, store_id=SHOP, worker_mode=True)['failed'] == 1
    assert statuses(inbox) == ['DEAD_LETTER']


def test_worker_inventory_incident_and_store_isolation(inbox):
    add_event(inbox, 'd1', 'e1', 'invalid')
    add_event(inbox, 'd2', 'e2', 20, shop=OTHER)
    client = SimpleNamespace(auth=SimpleNamespace(shop=SHOP), graphql=AsyncMock())
    worker = AutomaticLifecycleWorker(client, inbox, 'P1', {})
    summary = asyncio.run(worker.run_once())
    assert summary['inventory']['failed'] == 1
    assert summary['incidents_created'] == 1
    assert statuses(inbox) == ['DEAD_LETTER', 'PENDING']
    client.graphql.assert_not_awaited()
    assert asyncio.run(worker.run_once())['incidents_created'] == 0


@pytest.fixture
def recovery_setup(tmp_path):
    ledger = OperationLedger(tmp_path / 'operations.db')
    recovery = FinancialRecovery(ledger.db_path, tmp_path / 'incidents.db')
    return ledger, recovery


def metadata(**changes):
    result = dict(store_id=SHOP, order_reference='HT-TEST-001',
                  expected_amount='708.00', expected_currency='INR')
    result.update(changes)
    return result


def test_claim_and_recovery_atomic(recovery_setup):
    ledger, recovery = recovery_setup
    claim = ledger.claim('P1', 'SHOPIFY', 'OP1', 'CREATE_ORDER', {'shop': SHOP}, recovery=metadata())
    assert claim['claimed']
    assert recovery.get('P1', 'OP1')['execution_status'] == 'IN_PROGRESS'
    ledger.transition('P1', 'SHOPIFY', 'OP1', 'SUCCEEDED', 'gid://shopify/Order/1')
    assert recovery.get('P1', 'OP1')['external_resource_id'] == 'gid://shopify/Order/1'


def test_claim_rolls_back_without_recovery_table(tmp_path):
    ledger = OperationLedger(tmp_path / 'ops.db')
    with pytest.raises(sqlite3.OperationalError):
        ledger.claim('P1', 'SHOPIFY', 'OP1', 'CREATE_ORDER', {'shop': SHOP}, recovery=metadata())
    with ledger.connect() as conn:
        assert conn.execute('SELECT COUNT(*) FROM operations').fetchone()[0] == 0


def test_recovery_metadata_conflict(recovery_setup):
    ledger, recovery = recovery_setup
    ledger.claim('P1', 'SHOPIFY', 'OP1', 'CREATE_ORDER', {'shop': SHOP}, recovery=metadata())
    changed = metadata()
    changed['expected_amount'] = '999.00'
    with pytest.raises(OperationConflict):
        ledger.claim('P1', 'SHOPIFY', 'OP1', 'CREATE_ORDER', {'shop': SHOP}, recovery=changed)


def test_uncertain_write_recovery_exists_before_network(recovery_setup):
    ledger, recovery = recovery_setup
    observed = []
    async def graphql(*args):
        observed.append(recovery.get('P1', 'OP1')['execution_status'])
        raise httpx.ReadTimeout('synthetic timeout')
    client = SimpleNamespace(auth=SimpleNamespace(shop=SHOP), graphql=AsyncMock(side_effect=graphql))
    executor = ProtectedWriteExecutor(client, ledger, 'P1')
    async def run():
        token = executor.recovery_context.set(metadata())
        try:
            args = ('OP1', 'CREATE_ORDER', 'mutation Test { test }', {}, 'test', 'order')
            result = await executor.execute(*args)
            assert result['status'] == 'UNCERTAIN'
            assert (await executor.execute(*args))['executed'] is False
        finally:
            executor.recovery_context.reset(token)
    asyncio.run(run())
    client.graphql.assert_awaited_once()
    assert observed == ['IN_PROGRESS']
    assert recovery.sync_incidents('P1', SHOP)['created'] == 1


def test_oauth_browser_roundtrip(oauth):
    with api_client(oauth, 'OPERATIONS_ADMIN') as client:
        url = client.post(BASE+'/integrations/C1/authorize').json()['authorization_url']
        start = client.get(url, follow_redirects=False)
        assert start.status_code == 302
        state = parse_qs(urlsplit(start.headers['location']).query)['state'][0]
        assert 'httponly' in start.headers['set-cookie'].lower()
        callback = '/api/v1/integration/oauth/shopify/callback?' + urlencode(callback_params(state))
        response = client.get(callback)
        assert response.status_code == 200
        assert response.json()['status'] == 'AUTHORISED'
        assert client.get(callback).status_code == 400


def test_verify_connection_route(oauth, monkeypatch):
    authorise(oauth)
    transport = httpx.MockTransport(lambda req: httpx.Response(200, json={'data': {
        'shop': {'id': 'gid://shopify/Shop/1', 'myshopifyDomain': SHOP},
        'currentAppInstallation': {'accessScopes': [{'handle': 'write_orders'}]}
    }}))
    monkeypatch.setattr(admin_api, 'ShopifyClient', lambda auth: ShopifyClient(auth, transport=transport))
    with api_client(oauth, 'TECHNICAL_ADMIN') as client:
        response = client.post(BASE+'/integrations/C1/verify')
        assert response.status_code == 200
        assert response.json()['verification'] == 'PASSED'


def test_expired_credential_status(oauth):
    authorise(oauth)
    data = oauth.store.load('C1', 'P1', SHOP)
    data['expires_at'] = data['refresh_expires_at'] = 0
    oauth.store.save('C1', 'P1', SHOP, data)
    with api_client(oauth, 'TECHNICAL_ADMIN') as client:
        response = client.get(BASE+'/integrations/C1/status')
        assert response.json()['credential_state'] == 'REAUTHORISATION_REQUIRED'


class Actions(FakeIncidents):
    def perform_action(self, incident_id, actor_id, action, **kwargs):
        return {'id': incident_id, 'action': action, 'actor': actor_id}


def action_client(oauth, role, validator=None):
    async def principal():
        return AdminPrincipal('ADMIN1', role, frozenset({'P1'}))
    app = FastAPI()
    app.include_router(create_admin_router(FakePartners(), FakeConnections(), oauth,
        Actions(), SimpleNamespace(retry_webhook=lambda **kw: {'status': 'RETRY_QUEUED'}),
        admin_dependency=principal, assignee_validator=validator))
    return TestClient(app, base_url='https://integration.example.test')


def test_incident_details_and_history(oauth):
    with action_client(oauth, 'CUSTOMER_CARE') as client:
        assert client.get(BASE+'/incidents/INC1').status_code == 200
        assert client.get(BASE+'/incidents/INC1/history').json() == []


def test_incident_assignment_and_retry(oauth):
    async def validator(*args): return True
    with action_client(oauth, 'OPERATIONS_ADMIN', validator) as client:
        assert client.post(BASE+'/incidents/INC1/actions', json={'action':'ASSIGN','assigned_to':'ADMIN1'}).status_code == 200
        assert client.post(BASE+'/incidents/INC1/retry', json={'remarks':'Verified failure'}).json()['status'] == 'RETRY_QUEUED'


def test_finance_cannot_modify_operations_incident(oauth):
    with action_client(oauth, 'FINANCE_ADMIN') as client:
        assert client.post(BASE+'/incidents/INC1/actions', json={'action':'START'}).status_code == 403


def test_adapter_registers_recovery_before_order_write(recovery_setup):
    from connector.integration_contracts import IntegrationConnection
    from connector.shopify_adapter import ShopifyAdapter
    ledger, recovery = recovery_setup
    observed = []
    async def graphql(*args):
        observed.append(recovery.get('P1', 'OP1')['execution_status'])
        return {'orderCreate': {'userErrors': [], 'order': {'id': 'gid://shopify/Order/1'}}}
    client = SimpleNamespace(auth=SimpleNamespace(shop=SHOP), graphql=AsyncMock(side_effect=graphql))
    connection = IntegrationConnection('C1', 'P1', 'SHOPIFY', SHOP, 'ACTIVE', 'test-reference')
    adapter = ShopifyAdapter(client, ledger, connection, financial_recovery=recovery)
    order = {'test': True, 'lineItems': [{'variantId':'gid://shopify/ProductVariant/1',
        'quantity':1, 'requiresShipping':False,
        'priceSet':{'shopMoney':{'amount':'708.00','currencyCode':'INR'}}}]}
    result = asyncio.run(adapter.create_order(operation_id='OP1', order_reference='HT-TEST-001',
        order=order, recovery_expected_amount='708.00'))
    assert result['status'] == 'SUCCEEDED'
    assert observed == ['IN_PROGRESS']
    assert recovery.get('P1', 'OP1')['external_resource_id'] == 'gid://shopify/Order/1'
