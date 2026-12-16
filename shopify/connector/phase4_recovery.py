"""Offline ledger recovery and read-only diagnostics. No mutation retries."""
from contextlib import closing
from connector.phase2a import Conflict
from connector.api_trail import SAFE_ID
from connector.phase4 import worker_guard


def quarantine_abandoned(ledger, partner, provider, operation, actor, *, writers_stopped=False):
    """Offline maintenance ONLY: stop ALL processes using ledger first.
    No inference from age. Preserve operation identity and recovery evidence.
    """
    if writers_stopped is not True or any(not isinstance(x,str) or not SAFE_ID.fullmatch(x) for x in (partner,provider,operation,actor)) or actor=='SYSTEM':
        raise Conflict('Explicit offline maintenance confirmation required')
    with worker_guard(ledger.db_path), closing(ledger.connect()) as c,c:
        c.execute('BEGIN IMMEDIATE')
        row=c.execute('SELECT status FROM operations WHERE partner_id=? AND provider=? AND operation_id=?',(partner,provider,operation)).fetchone()
        if row is None: raise Conflict('Operation not found')
        if row[0]!='IN_PROGRESS': return {'status':row[0],'retry_allowed':False,'changed':False}
        c.execute('CREATE TABLE IF NOT EXISTS p4_ledger_audit(id INTEGER PRIMARY KEY,partner TEXT NOT NULL,provider TEXT NOT NULL,operation TEXT NOT NULL,actor TEXT NOT NULL,at TEXT NOT NULL,action TEXT NOT NULL)')
        now=ledger.now()
        c.execute("UPDATE operations SET status='UNCERTAIN',updated_at=? WHERE partner_id=? AND provider=? AND operation_id=? AND status='IN_PROGRESS'",(now,partner,provider,operation))
        c.execute('INSERT INTO p4_ledger_audit(partner,provider,operation,actor,at,action) VALUES(?,?,?,?,?,?)',(partner,provider,operation,actor,now,'QUARANTINE_ABANDONED'))
        return {'status':'UNCERTAIN','retry_allowed':False,'changed':True}


def after_sales_evidence(recovery, partner, operation):
    """Read existing evidence only. Unknown IDs cannot prove refund/return identity."""
    row=recovery.get(partner,operation)
    if row['partner_id']!=partner or row['operation_id']!=operation or row['operation_type'] not in {'CREATE_REFUND','CREATE_RETURN','CANCEL_ORDER'}:
        raise Conflict('Action identity mismatch')
    return {'operation_id':operation,'status':row['execution_status'],'recovery_status':row['recovery_status'],'external_id':row['external_resource_id'],'requires_review':row['execution_status']!='SUCCEEDED' or not row['external_resource_id'] or (row['operation_type']=='CANCEL_ORDER' and row['recovery_status']!='CANCELLATION_VERIFIED'),'retry_allowed':False}

async def inspect_after_sales_candidate(order_service, recovery, partner, order_id, action_id, candidate_id):
    """Read-only provider evidence for an operator-supplied candidate ID.
    Matching parent and amount/quantity is NOT sufficient to prove action identity.
    Never marks success, releases a block, or resends an action.
    """
    from connector.phase2b_orders import key, money
    from connector.phase2a_shopify import gid
    from connector.api_trail import trace_context
    from connector.event_hydration import ShopifyEventHydrator
    route,s=await order_service.historical(partner,order_id)
    actions=await order_service.repository.actions(partner,order_id)
    matches=[a for a in actions if a['action_id']==action_id and a['kind'] in {'REFUND','RETURN'} and a['status'] in {'IN_PROGRESS','UNCERTAIN'}]
    if len(matches)!=1 or route['provider']!='SHOPIFY': raise Conflict('Uncertain Shopify action required')
    kind=matches[0]['kind']; op='P2B-'+kind+'-'+key(partner,order_id,action_id); reference='HT-TEST-'+key(partner,order_id)
    record=recovery.get(partner,op)
    if (record['partner_id'],record['provider'],record['operation_id'],record['operation_type'],record['store_id'],record['external_order_id'],record['order_reference'])!=(partner,'SHOPIFY',op,'CREATE_'+kind,route['store_id'],route['external_id'],reference): raise Conflict('Recovery identity mismatch')
    approval=await order_service.source.approved_action(partner,order_id,action_id)
    if approval is None or (approval.partner_id,approval.order_id,approval.action_id,approval.kind,approval.test)!=(partner,order_id,action_id,kind,True): raise Conflict('Approved test action required')
    # No untrusted adapter selection; use pinned historical connection.
    provider=order_service.provider(s); resource_type='Refund' if kind=='REFUND' else 'Return'
    candidate_id=gid(candidate_id,resource_type)
    with trace_context(partner_id=partner,connection_id=s.connection.connection_id,order_id=order_id,operation_id=op):
        async with provider.client() as client:
            if client.auth.shop!=route['store_id']: raise Conflict('Store identity mismatch')
            result=await ShopifyEventHydrator(client).hydrate('refunds/create' if kind=='REFUND' else 'returns/close',{'id':candidate_id})
    node=result['resource']; parent=node['order']
    if parent['id']!=route['external_id'] or parent['sourceIdentifier']!=reference or parent['test'] is not True: raise Conflict('Candidate order identity mismatch')
    if kind=='REFUND':
        amount=node['totalRefundedSet']['shopMoney']; expected=money(approval.amount)
        matches_value=money(amount['amount'])==expected and amount['currencyCode']==record['expected_currency'] and record['expected_amount'] is not None and money(str(record['expected_amount']))==expected
    else:
        matches_value=type(node['totalQuantity']) is int and node['totalQuantity']==approval.quantity
    return {'operation_id':op,'candidate_id':candidate_id,'parent_verified':True,'value_matches':matches_value,'ledger_id_matches':record['external_resource_id']==candidate_id,'requires_review':True,'retry_allowed':False}
