"""Provider-independent monitoring contracts and service. Python 3.9."""
from dataclasses import dataclass
from typing import Optional, Protocol, Any
import asyncio
import hashlib
import json
import time
from connector.api_trail import base_record, trace_context

@dataclass(frozen=True)
class Window:
    start: float
    end: float
    provider: Optional[str] = None
    direction: Optional[str] = None
    outcome: Optional[str] = None
    endpoint: Optional[str] = None
    correlation_id: Optional[str] = None
    http_status: Optional[int] = None
    operation_id: Optional[str] = None

class MonitoringRepository(Protocol):
    def list_transactions(self, partner: str, window: Window, limit: int, offset: int) -> dict: ...
    def transaction(self, partner: str, transaction_id: str) -> Optional[dict]: ...
    def export(self, partner: str, window: Window, limit: int, include_payloads: bool) -> dict: ...
    def failure_summary(self, partner: str, window: Window) -> dict: ...
    def traffic(self, partner: str, window: Window) -> dict: ...
    def operational(self, partner: str) -> dict: ...
    def exceptions(self, partner: str) -> dict: ...

class MonitoringUnavailable(RuntimeError):
    pass

class MonitoringService:
    def __init__(self, repository: MonitoringRepository, trail: Any):
        self.repository = repository
        self.trail = trail

    async def audit(self, partner, actor, action, arguments=()):
        # Log access, never the exported bodies, search terms or credentials.
        with trace_context(partner_id=partner):
            record = base_record('AUDIT', 'INTERNAL', 'MONITORING/'+action, 'READ')
        record['context']['actor_sha256'] = hashlib.sha256(actor.encode()).hexdigest()
        # Hash the canonical access parameters so an access can be investigated
        # without persisting free text or exporting it as another payload.
        record['context']['access_scope_sha256'] = hashlib.sha256(json.dumps(arguments, default=lambda x: vars(x), sort_keys=True).encode()).hexdigest()
        record.update(http_status=None, duration_ms=0,
                      outcome='ACCESS_ATTEMPT', request={'capture':'METADATA_ONLY','bytes':0},
                      response={'capture':'METADATA_ONLY','bytes':0})
        if not await asyncio.to_thread(self.trail.record, record):
            raise MonitoringUnavailable('Monitoring audit unavailable')

    async def invoke(self, partner, actor, action, *args):
        # Audit before access; an audit entry is an authorised access attempt.
        await self.audit(partner, actor, action, args)
        try:
            return await asyncio.to_thread(getattr(self.repository, action), partner, *args)
        except MonitoringUnavailable:
            raise
        except Exception as exc:
            raise MonitoringUnavailable('Monitoring data unavailable') from exc

    async def overview(self, partner, actor, window, connections):
        await self.audit(partner, actor, 'overview', (window,))
        try:
            rows = await connections.list_connections(partner)
            if any(row.partner_id != partner for row in rows):
                raise MonitoringUnavailable('Connection scope mismatch')
            counts = {}
            for row in rows:
                key = row.status
                counts[key] = counts.get(key, 0)+1
            traffic = await asyncio.to_thread(self.repository.traffic, partner, window)
            return {'as_of':time.time(), 'connection_states':counts,
                    'connections':[{'connection_id':x.connection_id,'provider':x.provider,'status':x.status} for x in rows],
                    'traffic':traffic,'health_basis':'stored_connection_state_not_live_probe'}
        except MonitoringUnavailable:
            raise
        except Exception as exc:
            raise MonitoringUnavailable('Monitoring data unavailable') from exc
