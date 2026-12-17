"""Opt-in local automation. Trusted composition root only; no provider mutations."""
import asyncio
import fcntl
import os
import time
from contextlib import contextmanager
from connector.phase2a import Conflict
from connector.api_trail import SAFE_ID, trace_context

@contextmanager
def worker_guard(path):
    fd = os.open(os.path.realpath(path)+'.phase4.lock', os.O_CREAT|os.O_RDWR|os.O_NOFOLLOW, 0o600)
    try:
        try: fcntl.flock(fd, fcntl.LOCK_EX|fcntl.LOCK_NB)
        except BlockingIOError: raise Conflict('Automation already running') from None
        yield
    finally: os.close(fd)

class LocalAutomation:
    """One bounded tick; caller schedules ticks. Persistent state shares existing repository.
    Configure from trusted backend/operator, never from untrusted request data.
    """
    def __init__(self, phase2a, inventory, clock=time.time):
        if phase2a.data is not phase2a.connections or inventory.repository is not phase2a.data or inventory.phase2a is not phase2a:
            raise ValueError('Shared repository required')
        self.a, self.inventory, self.repo, self.clock = phase2a, inventory, phase2a.data, clock
        with self.repo.tx() as c:
            c.execute('''CREATE TABLE IF NOT EXISTS p4_schedule(connection TEXT NOT NULL REFERENCES p2_connections(id), kind TEXT NOT NULL, sku TEXT NOT NULL, interval_seconds INTEGER NOT NULL, next_due REAL NOT NULL, failures INTEGER NOT NULL DEFAULT 0, last_status TEXT, PRIMARY KEY(connection,kind,sku))''')
    async def configure(self,p,connection,actor,kind,interval,sku='',enabled=True):
        if not isinstance(actor,str) or not SAFE_ID.fullmatch(actor) or actor=='SYSTEM' or kind not in {'CATALOGUE','INVENTORY'} or type(interval) is not int or not 30<=interval<=86400 or type(enabled) is not bool:
            raise ValueError('Invalid schedule')
        if kind=='CATALOGUE' and sku or kind=='INVENTORY' and (not isinstance(sku,str) or not SAFE_ID.fullmatch(sku)):
            raise ValueError('Invalid schedule SKU')
        s=await self.a.snapshot(p,connection,eligible=enabled)
        if enabled and kind=='INVENTORY' and not await self.a.masters.sku_eligible(p,sku): raise Conflict('SKU not eligible')
        with worker_guard(self.repo.path),self.repo.tx() as c:
            self.repo.checked(c,s)
            if enabled:
                c.execute('INSERT INTO p4_schedule(connection,kind,sku,interval_seconds,next_due) VALUES(?,?,?,?,?) ON CONFLICT(connection,kind,sku) DO UPDATE SET interval_seconds=excluded.interval_seconds,next_due=excluded.next_due,failures=0,last_status=NULL',(connection,kind,sku,interval,self.clock()))
            else: c.execute('DELETE FROM p4_schedule WHERE connection=? AND kind=? AND sku=?',(connection,kind,sku))
            self.repo.audit(c,s,actor,'AUTOMATION_CONFIGURATION',None,{'kind':kind,'sku_id':sku,'interval_seconds':interval,'active':enabled})
    async def tick(self,limit=25):
        if type(limit) is not int or not 1<=limit<=100: raise ValueError('Invalid tick limit')
        results=[]
        with worker_guard(self.repo.path):
            with self.repo.tx() as c:
                rows=[dict(r) for r in c.execute('SELECT j.*,p.partner FROM p4_schedule j JOIN p2_connections p ON p.id=j.connection WHERE p.status=\'ACTIVE\' AND next_due<=? ORDER BY next_due,connection,kind,sku LIMIT ?',(self.clock(),limit))]
            for row in rows:
                p,conn,kind,sku=(row[k] for k in ('partner','connection','kind','sku'))
                status='SUCCESS'; failures=0; delay=row['interval_seconds']
                try:
                    with trace_context(partner_id=p,connection_id=conn):
                        s=await self.a.ready(p,conn)
                        if s.connection.status!='ACTIVE': raise Conflict('Inactive connection')
                        if kind=='CATALOGUE':
                            with self.repo.tx() as c:
                                self.repo.checked(c,s)
                                job=c.execute("SELECT id,mode FROM p2_jobs WHERE connection=? AND status='OPEN'",(conn,)).fetchone()
                                completed=c.execute("SELECT 1 FROM p2_jobs WHERE connection=? AND status='COMPLETE'",(conn,)).fetchone()
                            j=await self.a.sync(p,conn,'AUTOMATION',job['mode'] if job else 'INCREMENTAL' if completed else 'INITIAL',job['id'] if job else None)
                            if j['status']!='COMPLETE': delay=1; status='CONTINUE'
                        else:
                            current=await self.inventory.get(p,conn,sku)
                            if current['status'] in {'UNKNOWN','STALE'}:
                                current=await self.inventory.refresh(p,conn,sku,'AUTOMATION')
                            if current['status']=='UNKNOWN': status='UNKNOWN'
                except Exception:
                    status='FAILED'; failures=row['failures']+1; delay=min(86400,max(30,row['interval_seconds'])*2**min(failures,8))
                with self.repo.tx() as c:
                    s=self.repo.load(c,p,conn)
                    if s is None: raise Conflict('Connection disappeared')
                    c.execute('UPDATE p4_schedule SET next_due=?,failures=?,last_status=? WHERE connection=? AND kind=? AND sku=?',(self.clock()+delay,failures,status,conn,kind,sku))
                    self.repo.audit(c,s,'AUTOMATION','AUTOMATION_TICK',None,{'kind':kind,'sku_id':sku,'status':status})
                results.append({'partner_id':p,'connection_id':conn,'kind':kind,'sku_id':sku,'status':status})
        return results

    async def run_forever(self, poll_seconds=5, *, trail=None, maintenance_seconds=3600):
        """Explicit foreground worker; application owns lifecycle and cancellation.
        Optional trail maintenance only purges expired records, not business data.
        """
        if type(poll_seconds) is not int or not 1<=poll_seconds<=300 or type(maintenance_seconds) is not int or not 60<=maintenance_seconds<=86400:
            raise ValueError('Invalid polling interval')
        next_maintenance=0
        while True:
            try:
                await self.tick()
            except Conflict:
                # Another local worker owns the lock; never steal work.
                pass
            if trail is not None and self.clock()>=next_maintenance:
                await asyncio.to_thread(trail.purge)
                next_maintenance=self.clock()+maintenance_seconds
            await asyncio.sleep(poll_seconds)
