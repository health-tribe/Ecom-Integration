"""Trusted local maintenance service. No HTTP routes or provider writes.
Call only from authenticated operator tooling with canonical partner scope.
All writers must run the patched version before maintenance is enabled.
"""
from connector.phase2a import Conflict, Missing
from connector.phase2b_orders import key
from connector.phase2a_shopify import gid
from connector.financial_recovery import RecoveryError
from decimal import Decimal
import json

class LocalRecoveryService:
    def __init__(self, repository, financial_recovery):
        self.repo = repository
        self.recovery = financial_recovery

    def _record(self, p, route, op, kind):
        if route['provider'] != 'SHOPIFY':
            return None
        try:
            r = self.recovery.get(p, op)
        except RecoveryError:
            return None
        if (r['partner_id'], r['provider'], r['operation_id'], r['store_id'], r['operation_type'], r['order_reference']) != (p, route['provider'], op, route['store_id'], kind, 'HT-TEST-'+key(p, route['order_id'])):
            raise Conflict('Recovery identity mismatch')
        if kind != 'CREATE_ORDER' and r['external_order_id'] != route['external_id']:
            raise Conflict('Recovery order mismatch')
        return r

    def recover(self, partner_id, order_id, actor, *, writers_upgraded=False):
        """Close abandoned Phase 2B claims, never retry writes or reroute.
        The exclusive OS lock prevents overlap with patched dispatch/action calls.
        Caller must confirm no legacy/unpatched writers are running.
        """
        if writers_upgraded is not True or not actor or not partner_id or not order_id:
            raise Conflict('Operator and upgraded writers confirmation required')
        with self.repo.dispatch_guard(exclusive=True), self.repo.tx() as c:
            route = self.repo._order(c,partner_id,order_id)
            if not route: raise Missing('Order route not found')
            s = self.repo.load(c,partner_id,route['connection_id'])
            if s is None or (s.connection.provider,s.connection.store_id)!=(route['provider'],route['store_id']):
                raise Conflict('Pinned connection mismatch')
            if route['operation_id'] != 'P2B-CREATE-'+key(partner_id,order_id):
                raise Conflict('Unsupported legacy route')
            if route['status'] in {'IN_PROGRESS','UNCERTAIN'}:
                raw=c.execute('SELECT claim,lines FROM p2_order_route WHERE partner=? AND order_id=?',(partner_id,order_id)).fetchone()
                record=self._record(partner_id,route,route['operation_id'],'CREATE_ORDER')
                external=None
                if record:
                    total=sum(Decimal(x['unit_price'])*x['quantity'] for x in json.loads(raw['lines']))
                    if record['expected_amount'] is None or Decimal(record['expected_amount']) != total or record['expected_currency']!='INR':
                        raise Conflict('Recovery amount mismatch')
                    if record['execution_status']=='SUCCEEDED': external=record['external_resource_id']
                    elif record['recovery_status']=='MATCH_FOUND':
                        evidence=record.get('evidence') or {}
                        if evidence.get('status')=='MATCH_FOUND': external=evidence.get('external_id')
                    if external is not None: gid(external,'Order')
                status='SUCCEEDED' if external else 'UNCERTAIN'
                if route['status']!=status or route['external_id']!=external:
                    c.execute('UPDATE p2_order_route SET status=?,external_id=? WHERE partner=? AND order_id=?',(status,external,partner_id,order_id))
                    # Only the claim explicitly owned by this route may be released.
                    c.execute('DELETE FROM p2_claims WHERE id=? AND connection=?',(raw['claim'],route['connection_id']))
                    self.repo.audit(c,s,actor,'ABANDONED_ORDER_RECOVERY',route,self.repo._order(c,partner_id,order_id))
                route=self.repo._order(c,partner_id,order_id)
            actions=[]
            for row in c.execute("SELECT action_id,kind,status,external_id FROM p2_order_action WHERE partner=? AND order_id=? AND status IN ('IN_PROGRESS','UNCERTAIN','CANCELLATION_SUBMITTED')",(partner_id,order_id)).fetchall():
                old=dict(row); kind=old['kind']; op='P2B-'+kind+'-'+key(partner_id,order_id,old['action_id'])
                types={'REFUND':'CREATE_REFUND','RETURN':'CREATE_RETURN','CANCEL':'CANCEL_ORDER'}
                if kind not in types: raise Conflict('Unknown action type')
                r=self._record(partner_id,route,op,types[kind]); status='UNCERTAIN'; external=old['external_id']
                if r:
                    if kind=='CANCEL':
                        if r['recovery_status']=='CANCELLATION_VERIFIED' and (r.get('evidence') or {}).get('external_order_id')==route['external_id']:
                            status='SUCCEEDED'; external=r['external_resource_id'] or route['external_id']
                        elif r['execution_status']=='SUCCEEDED' and r['external_resource_id']:
                            status='CANCELLATION_SUBMITTED'; external=r['external_resource_id']
                    elif r['execution_status']=='SUCCEEDED' and r['external_resource_id']:
                        external=gid(r['external_resource_id'], 'Refund' if kind=='REFUND' else 'Return'); status='SUCCEEDED'
                if old['status']=='CANCELLATION_SUBMITTED' and status=='UNCERTAIN': status=old['status']
                if (status,external)!=(old['status'],old['external_id']):
                    c.execute('UPDATE p2_order_action SET status=?,external_id=? WHERE partner=? AND order_id=? AND action_id=?',(status,external,partner_id,order_id,old['action_id']))
                    self.repo.audit(c,s,actor,'ABANDONED_ACTION_RECOVERY',old,self.repo._action(c,partner_id,order_id,old['action_id']))
                actions.append(self.repo._action(c,partner_id,order_id,old['action_id']))
            return {'route':route,'actions':actions,'retry_allowed':False}
