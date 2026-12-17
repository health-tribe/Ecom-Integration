"""Inventory extension of the SAME local Phase 2A repository."""
import json
import os
import fcntl
from contextlib import contextmanager
from contextlib import closing
from connector.phase2a_local import LocalPhase2ARepository
from connector.phase2a import Conflict
from connector.phase2b_inventory import MODES

class LocalPhase2BRepository(LocalPhase2ARepository):
    def __init__(self,path, *, webhook_db=None):
        super().__init__(path)
        self.webhook_db = webhook_db
        self.dispatch_lock_path = os.path.realpath(self.path) + ".dispatch.lock"
        with closing(self.connect()) as c:
            c.executescript('''CREATE TABLE IF NOT EXISTS p2_inventory_policy(connection TEXT PRIMARY KEY REFERENCES p2_connections(id), payload TEXT NOT NULL, version INTEGER NOT NULL);
            CREATE TABLE IF NOT EXISTS p2_inventory_observation(connection TEXT REFERENCES p2_connections(id), sku TEXT NOT NULL, context TEXT NOT NULL, payload TEXT NOT NULL, PRIMARY KEY(connection,sku));
            CREATE TABLE IF NOT EXISTS p2_order_route(partner TEXT NOT NULL, order_id TEXT NOT NULL, connection TEXT NOT NULL REFERENCES p2_connections(id), provider TEXT NOT NULL, store TEXT NOT NULL, operation_id TEXT NOT NULL UNIQUE, fingerprint TEXT NOT NULL, status TEXT NOT NULL, external_id TEXT, claim TEXT NOT NULL, lines TEXT NOT NULL, generation INTEGER NOT NULL, PRIMARY KEY(partner,order_id), UNIQUE(connection,external_id));
            CREATE TABLE IF NOT EXISTS p2_order_action(partner TEXT NOT NULL, order_id TEXT NOT NULL, action_id TEXT NOT NULL, kind TEXT NOT NULL, fingerprint TEXT NOT NULL, status TEXT NOT NULL, external_id TEXT, PRIMARY KEY(partner,order_id,action_id), FOREIGN KEY(partner,order_id) REFERENCES p2_order_route(partner,order_id));''')
    @contextmanager
    def dispatch_guard(self, exclusive=False):
        # All Phase 2B writes and recovery share this local process-independent fence.
        fd = os.open(self.dispatch_lock_path, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
        try:
            try:
                fcntl.flock(fd, (fcntl.LOCK_EX if exclusive else fcntl.LOCK_SH) | fcntl.LOCK_NB)
            except BlockingIOError:
                raise Conflict('Dispatch or maintenance in progress') from None
            yield
        finally:
            os.close(fd)

    def inventory_watermark(self,s):
        # Store-wide invalidation is conservative; it avoids relying on complete
        # variant-to-inventory-item mappings or on partial location projections.
        if self.webhook_db is None or s.connection.provider != 'SHOPIFY':
            return None
        from connector.phase2c_local import readonly
        import sqlite3
        try:
            with readonly(self.webhook_db) as c:
                r = c.execute("SELECT COALESCE(MAX(id),0),COUNT(*) FROM webhook_events WHERE shop_domain=? AND topic=?",(s.connection.store_id,'inventory_levels/update')).fetchone()
                return list(r)
        except (OSError,sqlite3.Error):
            raise Conflict('Inventory event source unavailable') from None

    def _policy(self,c,s):
        r=c.execute('SELECT payload,version FROM p2_inventory_policy WHERE connection=?',(s.connection.connection_id,)).fetchone()
        return {'require_location_allocation':False} | json.loads(r['payload']) | {'version':r['version']} if r else {'mode':'CENTRAL','max_age_seconds':300,'overrides':{},'version':0,'require_location_allocation':False}
    async def policy(self,s):
        with self.tx() as c:
            self.checked(c,s); return self._policy(c,s)
    async def save_policy(self,s,policy,expected_version,actor):
        with self.tx() as c:
            self.checked(c,s); old=self._policy(c,s)
            if old['version']!=expected_version: raise Conflict('Inventory policy changed')
            if policy['mode'] not in MODES or any(m not in MODES for m in policy['overrides'].values()) or not 30<=policy['max_age_seconds']<=86400: raise Conflict('Invalid inventory policy')
            policy=dict(policy); policy.setdefault('require_location_allocation',False)
            if type(policy['require_location_allocation']) is not bool: raise Conflict('Invalid allocation policy')
            version=expected_version+1
            c.execute('INSERT INTO p2_inventory_policy VALUES(?,?,?) ON CONFLICT(connection) DO UPDATE SET payload=excluded.payload,version=excluded.version',(s.connection.connection_id,json.dumps(policy),version))
            new=dict(policy,version=version); self.audit(c,s,actor,'INVENTORY_POLICY',old,new); return new
    def _context(self,c,s,sku):
        self.checked(c,s); policy=self._policy(c,s); mode=policy['overrides'].get(sku,policy['mode']); id=s.connection.connection_id
        row=c.execute('SELECT m.external,m.version,m.id FROM p2_mappings m JOIN p2_catalogue v ON v.connection=m.connection AND v.external=m.external AND v.active=1 WHERE m.connection=? AND m.kind=\'SKU\' AND m.local=? AND m.active=1',(id,sku)).fetchone()
        locations={}; versions=[]
        if mode in {'LOCATION_SPECIFIC','AGGREGATED'}:
            rows=c.execute("SELECT id,local,external,version FROM p2_mappings WHERE connection=? AND kind='WAREHOUSE' AND active=1 ORDER BY priority,id",(id,)).fetchall()
            if mode=='LOCATION_SPECIFIC' and len(rows)!=1: raise Conflict('Exactly one approved location required')
            if not rows: raise Conflict('Approved location required')
            locations={r['external']:r['local'] for r in rows}; versions=[tuple(r) for r in rows]
        return {'sku':sku,'mode':mode,'max_age_seconds':policy['max_age_seconds'],'policy_version':policy['version'],'generation':s.generation,'require_location_allocation':policy['require_location_allocation'] and mode in {'LOCATION_SPECIFIC','AGGREGATED'},'variant':row['external'] if row else None,'mapping':list(row) if row else None,'locations':locations,'location_versions':[list(x) for x in versions], **({'event_watermark':self.inventory_watermark(s)} if self.webhook_db is not None and mode!='MANUAL' and s.connection.provider=='SHOPIFY' else {})}
    async def inventory_context(self,s,sku):
        with self.tx() as c: return self._context(c,s,sku)
    async def save_observation(self,s,ctx,result,actor):
        with self.tx() as c:
            if self._context(c,s,ctx['sku'])!=ctx: raise Conflict('Inventory context changed')
            c.execute('INSERT INTO p2_inventory_observation VALUES(?,?,?,?) ON CONFLICT(connection,sku) DO UPDATE SET context=excluded.context,payload=excluded.payload',(s.connection.connection_id,ctx['sku'],json.dumps(ctx,sort_keys=True),json.dumps(result)))
            self.audit(c,s,actor,'INVENTORY_REFRESH',None,result)
    async def observation(self,s,ctx):
        with self.tx() as c:
            if self._context(c,s,ctx['sku'])!=ctx: raise Conflict('Inventory context changed')
            row=c.execute('SELECT context,payload FROM p2_inventory_observation WHERE connection=? AND sku=?',(s.connection.connection_id,ctx['sku'])).fetchone()
            return json.loads(row['payload']) if row and json.loads(row['context'])==ctx else None

    def _order(self,c,p,id):
        row=c.execute('SELECT * FROM p2_order_route WHERE partner=? AND order_id=?',(p,id)).fetchone()
        if not row: return None
        return {'partner_id':row['partner'],'order_id':row['order_id'],'connection_id':row['connection'],'provider':row['provider'],'store_id':row['store'],'operation_id':row['operation_id'],'status':row['status'],'external_id':row['external_id']}
    async def order_route(self,p,id):
        with self.tx() as c: return self._order(c,p,id)
    async def begin_order(self,s,id,op,fingerprint,contexts,lines,actor):
        import uuid,time
        with self.tx() as c:
            p=s.connection.partner_id; old=self._order(c,p,id)
            if old: return old,False
            self.checked(c,s)
            if s.connection.status!='ACTIVE': raise Conflict('Stale route')
            # Recheck mappings, policy and cached quantity atomically before dispatch.
            quantities={}
            for line in lines: quantities[line['sku_id']]=quantities.get(line['sku_id'],0)+line['quantity']
            for sku,ctx in contexts.items():
                if self._context(c,s,sku)!=ctx: raise Conflict('Inventory context changed')
                obs=c.execute('SELECT context,payload FROM p2_inventory_observation WHERE connection=? AND sku=?',(s.connection.connection_id,sku)).fetchone()
                if not obs or json.loads(obs['context'])!=ctx: raise Conflict('Inventory observation missing')
                data=json.loads(obs['payload']); age=time.time()-data['observed_at']
                if age<0 or age>ctx['max_age_seconds'] or data['quantity'] is None or data['quantity']<quantities[sku]: raise Conflict('Inventory changed or stale')
            claim=uuid.uuid4().hex
            c.execute('INSERT INTO p2_claims VALUES (?,?,?)',(claim,s.connection.connection_id,s.generation))
            c.execute('INSERT INTO p2_order_route VALUES(?,?,?,?,?,?,?,?,?,?,?,?)',(p,id,s.connection.connection_id,s.connection.provider,s.connection.store_id,op,fingerprint,'IN_PROGRESS',None,claim,json.dumps(lines),s.generation))
            row=self._order(c,p,id); self.audit(c,s,actor,'ORDER_DISPATCH_BEGIN',None,row); return row,True
    async def finish_order(self,p,id,status,external,actor):
        with self.tx() as c:
            row=self._order(c,p,id)
            if not row or row['status']!='IN_PROGRESS': raise Conflict('Order dispatch state changed')
            s=self.load(c,p,row['connection_id'])
            claim=c.execute('SELECT claim FROM p2_order_route WHERE partner=? AND order_id=?',(p,id)).fetchone()[0]
            c.execute('UPDATE p2_order_route SET status=?,external_id=? WHERE partner=? AND order_id=?',(status,external,p,id))
            # Uncertain requests remain pinned; never reroute. Release only after network call returns.
            c.execute('DELETE FROM p2_claims WHERE id=?',(claim,))
            new=self._order(c,p,id); self.audit(c,s,actor,'ORDER_DISPATCH_END',row,new); return new
    def _action(self,c,p,id,action_id):
        row=c.execute('SELECT action_id,kind,status,external_id FROM p2_order_action WHERE partner=? AND order_id=? AND action_id=?',(p,id,action_id)).fetchone()
        return dict(row) if row else None
    async def begin_action(self,route,action_id,kind,fingerprint,actor):
        p,id=route['partner_id'],route['order_id']
        with self.tx() as c:
            if self._order(c,p,id)!=route: raise Conflict('Order route changed')
            s=self.load(c,p,route['connection_id']); old=self._action(c,p,id,action_id)
            if old:
                stored=c.execute('SELECT fingerprint FROM p2_order_action WHERE partner=? AND order_id=? AND action_id=?',(p,id,action_id)).fetchone()[0]
                if stored!=fingerprint: raise Conflict('Action identity conflict')
                return old,False
            if c.execute("SELECT 1 FROM p2_order_action WHERE partner=? AND order_id=? AND status IN ('IN_PROGRESS','UNCERTAIN','CANCELLATION_SUBMITTED')",(p,id)).fetchone(): raise Conflict('Existing action requires resolution')
            c.execute('INSERT INTO p2_order_action VALUES(?,?,?,?,?,?,?)',(p,id,action_id,kind,fingerprint,'IN_PROGRESS',None))
            result=self._action(c,p,id,action_id); self.audit(c,s,actor,'ORDER_ACTION_BEGIN',None,result); return result,True
    async def finish_action(self,route,action_id,status,external,actor):
        p,id=route['partner_id'],route['order_id']
        with self.tx() as c:
            old=self._action(c,p,id,action_id)
            if not old or old['status']!='IN_PROGRESS': raise Conflict('Action state changed')
            s=self.load(c,p,route['connection_id']); c.execute('UPDATE p2_order_action SET status=?,external_id=? WHERE partner=? AND order_id=? AND action_id=?',(status,external,p,id,action_id))
            new=self._action(c,p,id,action_id); self.audit(c,s,actor,'ORDER_ACTION_END',old,new); return new
    async def actions(self,p,id):
        with self.tx() as c: return [dict(r) for r in c.execute('SELECT action_id,kind,status,external_id FROM p2_order_action WHERE partner=? AND order_id=? ORDER BY rowid',(p,id))]
