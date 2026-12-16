"""SQLite reference repository for dummy local testing only. Never point at backend DB."""
import sqlite3, json, time, uuid, os
from contextlib import contextmanager, closing
from connector.integration_contracts import IntegrationConnection
from connector.phase2a import Snapshot, Conflict, Missing, utc_iso

SCHEMA = '''
CREATE TABLE IF NOT EXISTS p2_connections(id TEXT PRIMARY KEY, partner TEXT NOT NULL, provider TEXT NOT NULL, store TEXT NOT NULL, status TEXT NOT NULL, credential TEXT NOT NULL DEFAULT '', revision INTEGER NOT NULL DEFAULT 0, generation INTEGER NOT NULL DEFAULT 0, evidence TEXT, UNIQUE(provider,store));
CREATE UNIQUE INDEX IF NOT EXISTS p2_one_active ON p2_connections(partner) WHERE status='ACTIVE';
CREATE TABLE IF NOT EXISTS p2_claims(id TEXT PRIMARY KEY, connection TEXT NOT NULL REFERENCES p2_connections(id), generation INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS p2_audit(id INTEGER PRIMARY KEY, partner TEXT NOT NULL, connection TEXT NOT NULL, actor TEXT NOT NULL, action TEXT NOT NULL, before_json TEXT, after_json TEXT, at REAL NOT NULL);
CREATE TRIGGER IF NOT EXISTS p2_audit_no_update BEFORE UPDATE ON p2_audit BEGIN SELECT RAISE(ABORT,'Append-only audit'); END;
CREATE TRIGGER IF NOT EXISTS p2_audit_no_delete BEFORE DELETE ON p2_audit BEGIN SELECT RAISE(ABORT,'Append-only audit'); END;
CREATE TABLE IF NOT EXISTS p2_jobs(id TEXT PRIMARY KEY, connection TEXT NOT NULL REFERENCES p2_connections(id), mode TEXT NOT NULL, status TEXT NOT NULL, cursor TEXT, since TEXT, until TEXT NOT NULL, revision INTEGER NOT NULL DEFAULT 0, pages INTEGER NOT NULL DEFAULT 0, generation INTEGER NOT NULL, last_error_code TEXT);
CREATE UNIQUE INDEX IF NOT EXISTS p2_one_job ON p2_jobs(connection) WHERE status='OPEN';
CREATE TABLE IF NOT EXISTS p2_stage(job TEXT NOT NULL REFERENCES p2_jobs(id), external TEXT NOT NULL, payload TEXT NOT NULL, PRIMARY KEY(job,external));
CREATE TABLE IF NOT EXISTS p2_catalogue(connection TEXT NOT NULL REFERENCES p2_connections(id), external TEXT NOT NULL, payload TEXT NOT NULL, active INTEGER NOT NULL, PRIMARY KEY(connection,external));
CREATE TABLE IF NOT EXISTS p2_mappings(id TEXT PRIMARY KEY, connection TEXT NOT NULL REFERENCES p2_connections(id), kind TEXT NOT NULL, local TEXT NOT NULL, external TEXT NOT NULL, active INTEGER NOT NULL, priority INTEGER NOT NULL, version INTEGER NOT NULL);
CREATE UNIQUE INDEX IF NOT EXISTS p2_mapping_local ON p2_mappings(connection,kind,local) WHERE active=1;
CREATE UNIQUE INDEX IF NOT EXISTS p2_mapping_external ON p2_mappings(connection,kind,external) WHERE active=1;
'''

class LocalPhase2ARepository:
    def __init__(self,path):
        self.path=str(path)
        if not self.path.endswith('.phase2a.sqlite3'): raise ValueError('Use dedicated *.phase2a.sqlite3 test database')
        fd=os.open(self.path,os.O_CREAT|os.O_RDWR,0o600); os.close(fd)
        with closing(self.connect()) as c:
            c.executescript(SCHEMA)
            if "last_error_code" not in [r[1] for r in c.execute("PRAGMA table_info(p2_jobs)")]:
                c.execute("ALTER TABLE p2_jobs ADD COLUMN last_error_code TEXT")
    def connect(self):
        c=sqlite3.connect(self.path,timeout=5); c.row_factory=sqlite3.Row; c.execute('PRAGMA foreign_keys=ON'); return c
    @contextmanager
    def tx(self):
        with closing(self.connect()) as c,c:
            c.execute('BEGIN IMMEDIATE')
            try: yield c
            except sqlite3.IntegrityError: raise Conflict('Uniqueness or ownership conflict') from None
    def snap(self,row):
        if row is None: return None
        return Snapshot(IntegrationConnection(row['id'],row['partner'],row['provider'],row['store'],row['status'],row['credential']),row['revision'],row['generation'])
    def load(self,c,partner,id): return self.snap(c.execute('SELECT * FROM p2_connections WHERE partner=? AND id=?',(partner,id)).fetchone())
    def checked(self,c,s,exact=True):
        a=self.load(c,s.connection.partner_id,s.connection.connection_id)
        if a is None or (exact and a!=s): raise Conflict('Connection changed; reload')
        return a
    def audit(self,c,s,actor,action,before,after):
        if not actor: raise Conflict('Actor required')
        c.execute('INSERT INTO p2_audit(partner,connection,actor,action,before_json,after_json,at) VALUES (?,?,?,?,?,?,?)',(s.connection.partner_id,s.connection.connection_id,actor,action,json.dumps(before),json.dumps(after),time.time()))
    async def snapshot(self,partner_id,connection_id):
        with closing(self.connect()) as c: return self.load(c,partner_id,connection_id)
    async def get_connection(self,partner_id,connection_id):
        s=await self.snapshot(partner_id,connection_id); return s.connection if s else None
    async def list_connections(self,partner_id):
        with closing(self.connect()) as c: return [self.snap(r).connection for r in c.execute('SELECT * FROM p2_connections WHERE partner=? ORDER BY id',(partner_id,))]
    async def get_active_connections(self,partner_id): return [r for r in await self.list_connections(partner_id) if r.status=='ACTIVE']
    async def register_pending(self,request,actor_id):
        with self.tx() as c:
            row=c.execute('SELECT * FROM p2_connections WHERE provider=? AND store=?',(request.provider,request.store_id)).fetchone()
            if row:
                s=self.snap(row)
                if s.connection.partner_id!=request.partner_id or s.connection.status!='PENDING': raise Conflict('Registration conflict')
                return s.connection
            id=uuid.uuid4().hex
            c.execute('INSERT INTO p2_connections(id,partner,provider,store,status) VALUES (?,?,?,?,?)',(id,request.partner_id,request.provider,request.store_id,'PENDING'))
            s=self.load(c,request.partner_id,id); self.audit(c,s,actor_id,'REGISTER',None,{'status':'PENDING'}); return s.connection
    def no_claims(self,c,id):
        if c.execute('SELECT 1 FROM p2_claims WHERE connection=?',(id,)).fetchone(): raise Conflict('Order dispatch in progress')
    def change(self,c,s,status,actor,action,evidence=None):
        id=s.connection.connection_id
        if status!=s.connection.status:
            self.no_claims(c,id)
            c.execute("DELETE FROM p2_stage WHERE job IN (SELECT id FROM p2_jobs WHERE connection=? AND status='OPEN')",(id,))
            c.execute("UPDATE p2_jobs SET status='SUPERSEDED' WHERE connection=? AND status='OPEN'",(id,))
        credential=s.connection.credential_reference or (id if evidence else '')
        c.execute('UPDATE p2_connections SET status=?,credential=?,revision=revision+1,generation=generation+?,evidence=COALESCE(?,evidence) WHERE id=?',(status,credential,int(status!=s.connection.status),json.dumps(evidence) if evidence else None,id))
        self.audit(c,s,actor,action,{'status':s.connection.status},{'status':status,'verification':evidence})
        return self.load(c,s.connection.partner_id,id).connection
    async def transition(self,s,action,actor,evidence=None,previous=None):
        with self.tx() as c:
            self.checked(c,s); state=s.connection.status
            if action in {'VERIFY','ACTIVATE','SWITCH'} and (not evidence or evidence.get('verification')!='PASSED'): raise Conflict('Verification required')
            if action=='VERIFY': return self.change(c,s,'VERIFIED' if state=='PENDING' else state,actor,action,evidence)
            if action=='DEACTIVATE':
                if state=='DRAINING': return s.connection
                return self.change(c,s,'DRAINING',actor,action)
            if action=='SWITCH':
                if previous is None or previous.connection.partner_id!=s.connection.partner_id or previous.connection.connection_id==s.connection.connection_id: raise Conflict('Invalid previous connection')
                self.checked(c,previous)
                if previous.connection.status!='ACTIVE' or state=='ACTIVE': raise Conflict('Invalid switch state')
                self.change(c,previous,'DRAINING',actor,'SWITCH_OUT')
            elif action!='ACTIVATE': raise Conflict('Unknown lifecycle action')
            return self.change(c,s,'ACTIVE',actor,action,evidence)
    async def claim_route(self,s):
        with self.tx() as c:
            current=self.checked(c,s,False)
            if current.generation!=s.generation or current.connection.status!='ACTIVE': raise Conflict('Stale route')
            claim=uuid.uuid4().hex; c.execute('INSERT INTO p2_claims VALUES (?,?,?)',(claim,s.connection.connection_id,s.generation)); return claim
    async def release_route(self,claim):
        with self.tx() as c: c.execute('DELETE FROM p2_claims WHERE id=?',(claim,))
    def jobrow(self,c,id,connection):
        row=c.execute('SELECT * FROM p2_jobs WHERE id=? AND connection=?',(id,connection)).fetchone()
        if not row: raise Missing('Sync job not found')
        return dict(row)
    async def start_job(self,s,mode,actor,job_id=None):
        with self.tx() as c:
            self.checked(c,s); id=s.connection.connection_id
            if job_id:
                j=self.jobrow(c,job_id,id)
                if j['mode']!=mode or j['status']=='SUPERSEDED': raise Conflict('Sync job unavailable')
                return j
            row=c.execute("SELECT * FROM p2_jobs WHERE connection=? AND status='OPEN'",(id,)).fetchone()
            if row:
                if row['mode']!=mode: raise Conflict('Another sync is open')
                return dict(row)
            if mode not in {'INITIAL','INCREMENTAL'}: raise Conflict('Invalid sync mode')
            since=None
            if mode=='INCREMENTAL':
                row=c.execute("SELECT MAX(until) FROM p2_jobs WHERE connection=? AND status='COMPLETE'",(id,)).fetchone()
                if not row[0]: raise Conflict('Initial import required')
                from datetime import datetime
                since=utc_iso(datetime.fromisoformat(row[0].replace('Z','+00:00')).timestamp()-300)
            job_id=uuid.uuid4().hex
            c.execute('INSERT INTO p2_jobs(id,connection,mode,status,since,until,generation) VALUES (?,?,?,?,?,?,?)',(job_id,id,mode,'OPEN',since,utc_iso(time.time()),s.generation))
            self.audit(c,s,actor,'SYNC_START',None,{'job_id':job_id,'mode':mode}); return self.jobrow(c,job_id,id)
    async def fail_page(self,s,job,actor):
        with self.tx() as c:
            self.checked(c,s)
            j=self.jobrow(c,job['id'],s.connection.connection_id)
            if j['revision']!=job['revision'] or j['status']!='OPEN': return
            c.execute("UPDATE p2_jobs SET last_error_code='PROVIDER_READ_FAILED',revision=revision+1 WHERE id=?",(j['id'],))
            self.audit(c,s,actor,'SYNC_READ_FAILED',{'job_id':j['id']},{'code':'PROVIDER_READ_FAILED'})
    async def commit_page(self,s,job,page,actor):
        with self.tx() as c:
            self.checked(c,s); id=s.connection.connection_id; j=self.jobrow(c,job['id'],id)
            if j['revision']!=job['revision'] or j['status']!='OPEN' or j['generation']!=s.generation: raise Conflict('Sync checkpoint changed; reload')
            for item in page.items:
                c.execute('INSERT INTO p2_stage VALUES (?,?,?) ON CONFLICT(job,external) DO UPDATE SET payload=excluded.payload',(j['id'],item['external_variant_id'],json.dumps(item)))
            if not page.has_next:
                if j['mode']=='INITIAL': c.execute('UPDATE p2_catalogue SET active=0 WHERE connection=?',(id,))
                for row in c.execute('SELECT external,payload FROM p2_stage WHERE job=?',(j['id'],)).fetchall():
                    item=json.loads(row['payload']); c.execute('INSERT INTO p2_catalogue VALUES (?,?,?,?) ON CONFLICT(connection,external) DO UPDATE SET payload=excluded.payload,active=excluded.active',(id,row['external'],row['payload'],int(item['active'])))
                c.execute('DELETE FROM p2_stage WHERE job=?',(j['id'],))
            c.execute('UPDATE p2_jobs SET status=?,cursor=?,revision=revision+1,pages=pages+1,last_error_code=NULL WHERE id=?',('OPEN' if page.has_next else 'COMPLETE',page.cursor if page.has_next else None,j['id']))
            self.audit(c,s,actor,'SYNC_PAGE',{'job_id':j['id'],'pages':j['pages']},{'pages':j['pages']+1,'complete':not page.has_next}); return self.jobrow(c,j['id'],id)
    async def job(self,s,job_id):
        with closing(self.connect()) as c: return self.jobrow(c,job_id,s.connection.connection_id)
    async def catalogue(self,s,offset,limit):
        with closing(self.connect()) as c:
            rows=c.execute('SELECT payload,active FROM p2_catalogue WHERE connection=? ORDER BY external LIMIT ? OFFSET ?',(s.connection.connection_id,limit,offset)); return [dict(json.loads(r['payload']),active=bool(r['active'])) for r in rows]
    def mappingrow(self,c,id,connection,kind):
        row=c.execute('SELECT * FROM p2_mappings WHERE id=? AND connection=? AND kind=?',(id,connection,kind)).fetchone()
        if not row: raise Missing('Mapping not found')
        return dict(row)
    async def mappings(self,s,kind,offset,limit):
        with closing(self.connect()) as c: return [dict(r) for r in c.execute('SELECT * FROM p2_mappings WHERE connection=? AND kind=? ORDER BY id LIMIT ? OFFSET ?',(s.connection.connection_id,kind,limit,offset))]
    async def save_mapping(self,s,kind,actor,local_id,external_id,mapping_id,expected_version,priority,deactivate):
        with self.tx() as c:
            self.checked(c,s); id=s.connection.connection_id; old=None
            if mapping_id:
                old=self.mappingrow(c,mapping_id,id,kind)
                if old['version']!=expected_version or not old['active']: raise Conflict('Mapping changed or inactive')
            if deactivate:
                if old is None: raise Conflict('Mapping required')
                c.execute('UPDATE p2_mappings SET active=0,version=version+1 WHERE id=?',(mapping_id,))
            else:
                if kind=='SKU' and not c.execute('SELECT 1 FROM p2_catalogue WHERE connection=? AND external=? AND active=1',(id,external_id)).fetchone(): raise Conflict('Variant not in active catalogue')
                if old: c.execute('UPDATE p2_mappings SET local=?,external=?,priority=?,version=version+1 WHERE id=?',(local_id,external_id,priority,mapping_id))
                else:
                    mapping_id=uuid.uuid4().hex; c.execute('INSERT INTO p2_mappings VALUES (?,?,?,?,?,1,?,1)',(mapping_id,id,kind,local_id,external_id,priority))
            new=self.mappingrow(c,mapping_id,id,kind); self.audit(c,s,actor,'MAPPING_'+('DEACTIVATE' if deactivate else 'UPDATE' if old else 'CREATE'),old,new); return new
