"""Read-only SQLite monitoring views over the existing local stores. No migrations."""
import gzip
import io
import json
import sqlite3
import time
from pathlib import Path
from contextlib import contextmanager
from connector.phase2c import MonitoringUnavailable

COLS = 'id,created_at,direction,provider,correlation_id,operation_id,partner_id,endpoint,http_status,duration_ms,outcome,expires_at'
# An explorer request must never include its own audit or middleware traffic.
BASE = "partner_id=? AND expires_at>? AND direction IN ('INBOUND','OUTBOUND') AND endpoint NOT LIKE '%/monitoring/%'"
MAX_RECORD = 2*1024*1024
MAX_EXPORT = 1024*1024

@contextmanager
def readonly(path):
    conn = sqlite3.connect(Path(path).resolve().as_uri()+'?mode=ro', uri=True, timeout=2)
    conn.row_factory = sqlite3.Row
    try:
        conn.execute('PRAGMA query_only=ON')
        conn.execute('BEGIN')
        yield conn
    finally:
        conn.close()

class LocalMonitoringRepository:
    def __init__(self, trail, commerce_repository, incident_manager=None, webhook_db=None, lifecycle_projection=None, clock=time.time):
        self.trail = trail
        self.commerce = commerce_repository
        self.incidents = incident_manager
        self.webhook_db = webhook_db
        self.clock = clock
        self.projection = lifecycle_projection

    def where(self, partner, window):
        sql = BASE+' AND created_at>=? AND created_at<=?'
        args = [partner,self.clock(),window.start,window.end]
        for col in ('provider','direction','outcome','endpoint','correlation_id','http_status','operation_id'):
            value = getattr(window,col)
            if value is not None:
                sql += ' AND '+col+'=?'; args.append(value)
        return sql,args

    def list_transactions(self, partner, window, limit, offset):
        sql,args = self.where(partner,window)
        with readonly(self.trail.path) as c:
            rows = c.execute('SELECT '+COLS+' FROM api_transaction_trail WHERE '+sql+' ORDER BY created_at DESC,id DESC LIMIT ? OFFSET ?',args+[limit+1,offset]).fetchall()
        return {'items':[dict(r) for r in rows[:limit]],'has_more':len(rows)>limit,
                'next_offset':offset+limit if len(rows)>limit else None}

    def decode(self, row):
        try:
            with gzip.GzipFile(fileobj=io.BytesIO(row['payload'])) as f:
                raw = f.read(MAX_RECORD+1)
            if len(raw)>MAX_RECORD: raise ValueError('oversize')
            value = json.loads(raw)
            if value['id']!=row['id'] or value['context'].get('partner_id')!=row['partner_id']:
                raise ValueError('scope')
            # Existing payload has already been sanitised at capture time. Do not
            # transform valid business values a second time. Exclude raw headers,
            # arbitrary context and GraphQL source from the diagnostic response.
            result = {key:row[key] for key in row.keys() if key!='payload'}
            for key in ('request','response'):
                p=value.get(key,{})
                if not isinstance(p,dict): raise ValueError('invalid payload')
                capture=p.get('capture')
                if capture not in ('FULL_REDACTED','EMPTY','METADATA_ONLY','OMITTED_SIZE','OMITTED_NON_JSON'):
                    raise ValueError('unknown capture')
                result[key]={k:p[k] for k in ('capture','bytes','body') if k in p and (k!='body' or capture=='FULL_REDACTED')}
            for key in ('method','operation_name','query_sha256','error_type'):
                if key in value: result[key]=value[key]
            for key in ('connection_id','order_id','parent_transaction_id'):
                if key in value['context']: result[key]=value['context'][key]
            return result
        except (KeyError,TypeError,ValueError,OSError,EOFError) as exc:
            raise MonitoringUnavailable('Stored diagnostic record unavailable') from exc

    def transaction(self, partner, transaction_id):
        with readonly(self.trail.path) as c:
            row=c.execute('SELECT '+COLS+',payload FROM api_transaction_trail WHERE '+BASE+' AND id=?',(partner,self.clock(),transaction_id)).fetchone()
        return self.decode(row) if row else None

    def export(self, partner, window, limit, include_payloads):
        sql,args=self.where(partner,window)
        items=[]; size=0; truncated=False
        with readonly(self.trail.path) as c:
            rows=c.execute('SELECT '+COLS+(',payload' if include_payloads else '')+' FROM api_transaction_trail WHERE '+sql+' ORDER BY created_at DESC,id DESC LIMIT ?',args+[limit+1])
            for row in rows:
                if len(items)>=limit: truncated=True; break
                item=self.decode(row) if include_payloads else dict(row)
                n=len(json.dumps(item,ensure_ascii=True,allow_nan=False).encode())+2
                if size+n>MAX_EXPORT: truncated=True; break
                items.append(item); size+=n
        return {'items':items,'truncated':truncated,'payloads_included':include_payloads,'max_payload_bytes':MAX_EXPORT}

    def traffic(self, partner, window):
        sql,args=self.where(partner,window)
        with readonly(self.trail.path) as c:
            counts={r[0]:r[1] for r in c.execute('SELECT outcome,COUNT(*) FROM api_transaction_trail WHERE '+sql+' GROUP BY outcome',args)}
            total=sum(counts.values()); success=counts.get('SUCCESS',0)
            avg=c.execute('SELECT AVG(duration_ms) FROM api_transaction_trail WHERE '+sql,args).fetchone()[0]
        return {'total':total,'success':success,'success_rate':success/total if total else None,'average_duration_ms':avg,
                'outcomes':counts,'start':window.start,'end':window.end,'coverage':'retained_partner_attributed_transactions_only'}

    def failure_summary(self, partner, window):
        sql,args=self.where(partner,window); sql+=" AND outcome NOT IN ('SUCCESS','REDIRECT')"
        with readonly(self.trail.path) as c:
            by_outcome={r[0]:r[1] for r in c.execute('SELECT outcome,COUNT(*) FROM api_transaction_trail WHERE '+sql+' GROUP BY outcome',args)}
            by_endpoint=[dict(r) for r in c.execute('SELECT endpoint,outcome,COUNT(*) AS count FROM api_transaction_trail WHERE '+sql+' GROUP BY endpoint,outcome ORDER BY count DESC,endpoint,outcome LIMIT 50',args)]
        return {'total_failures':sum(by_outcome.values()),'by_outcome':by_outcome,'top_endpoint_failures':by_endpoint,'endpoint_limit':50}

    def groups(self,c,sql,args):
        return {str(r[0]):r[1] for r in c.execute(sql,args)}

    def operational(self, partner):
        # All-time current persisted states, not date-filtered activity metrics.
        with readonly(self.commerce.path) as c:
            order=self.groups(c,'SELECT status,COUNT(*) FROM p2_order_route WHERE partner=? GROUP BY status',(partner,))
            jobs=self.groups(c,'SELECT j.status,COUNT(*) FROM p2_jobs j JOIN p2_connections p ON p.id=j.connection WHERE p.partner=? GROUP BY j.status',(partner,))
            inventory=c.execute('SELECT COUNT(*) FROM p2_inventory_observation i JOIN p2_connections p ON p.id=i.connection WHERE p.partner=?',(partner,)).fetchone()[0]
            maps=self.groups(c,'SELECT m.kind,COUNT(*) FROM p2_mappings m JOIN p2_connections p ON p.id=m.connection WHERE p.partner=? AND m.active=1 GROUP BY m.kind',(partner,))
            stores=[r[0] for r in c.execute("SELECT store FROM p2_connections WHERE partner=? AND provider='SHOPIFY' AND status IN ('VERIFIED','ACTIVE','DRAINING')",(partner,))]
        return {'as_of':self.clock(),'basis':'current_persisted_states','orders_by_state':order,'catalogue_jobs_by_state':jobs,
                'inventory_observation_count':inventory,'active_mappings':maps,'webhooks':self.webhooks(stores),
                'fulfilment':self.fulfilment(partner)}

    def fulfilment(self, partner):
        if self.projection is None: return {'available':False,'reason':'Lifecycle projection source not wired'}
        # Only normalised shipment state counts, never tracking details or addresses.
        with readonly(self.projection.db_path) as c:
            shipments=self.groups(c,"SELECT COALESCE(json_extract(data,'$.shipment_status'),'UNKNOWN'),COUNT(*) FROM lifecycle_projection WHERE partner_id=? AND event_type='SHIPMENT_SNAPSHOT' GROUP BY 1",(partner,))
            orders=self.groups(c,"SELECT COALESCE(json_extract(data,'$.fulfillment_status'),'UNKNOWN'),COUNT(*) FROM lifecycle_projection WHERE partner_id=? AND event_type='ORDER_SNAPSHOT' GROUP BY 1",(partner,))
        return {'available':True,'shipment_states':shipments,'order_fulfilment_states':orders}

    def webhooks(self, stores):
        if self.webhook_db is None: return {'available':False,'reason':'Webhook source not wired'}
        counts={}; retry=0
        with readonly(self.webhook_db) as c:
            for store in stores:
                for state,n in c.execute('SELECT status,COUNT(*) FROM webhook_events WHERE shop_domain=? GROUP BY status',(store,)):
                    counts[state]=counts.get(state,0)+n
                retry+=c.execute("SELECT COUNT(*) FROM webhook_events WHERE shop_domain=? AND status='PENDING' AND attempts>0",(store,)).fetchone()[0]
        return {'available':True,'by_state':counts,'pending_retries':retry,'dead_letters':counts.get('DEAD_LETTER',0)}

    def exceptions(self, partner):
        ops=self.operational(partner)
        incidents={'available':False,'reason':'Incident source not wired'}
        if self.incidents is not None:
            with readonly(self.incidents.db_path) as c:
                counts=self.groups(c,"SELECT severity,COUNT(*) FROM integration_incidents WHERE partner_id=? AND status!='RESOLVED' GROUP BY severity",(partner,))
            incidents={'available':True,'unresolved':sum(counts.values()),'by_severity':counts}
        with readonly(self.commerce.path) as c:
            action=self.groups(c,"SELECT status,COUNT(*) FROM p2_order_action WHERE partner=? AND status IN ('IN_PROGRESS','UNCERTAIN','CANCELLATION_SUBMITTED') GROUP BY status",(partner,))
            claims=c.execute('SELECT COUNT(*) FROM p2_claims cl JOIN p2_connections p ON p.id=cl.connection WHERE p.partner=?',(partner,)).fetchone()[0]
        return {'as_of':self.clock(),'incidents':incidents,'webhooks':ops['webhooks'],
                'order_exceptions':{k:v for k,v in ops['orders_by_state'].items() if k in ('IN_PROGRESS','UNCERTAIN','FAILED')},
                'after_sales_pending':action,'dispatch_claims':claims,'catalogue_exceptions':{k:v for k,v in ops['catalogue_jobs_by_state'].items() if k in ('OPEN','SUPERSEDED','FAILED')}}
