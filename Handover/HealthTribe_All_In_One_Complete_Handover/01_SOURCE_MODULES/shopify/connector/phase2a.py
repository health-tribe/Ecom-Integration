from __future__ import annotations
"""Provider-independent lifecycle and catalogue/mapping contracts.
Persistence must share the authoritative connection repository; no partner registry.
"""
from dataclasses import dataclass
from typing import Protocol
from datetime import datetime, timezone
from connector.integration_contracts import ConnectionRepository, IntegrationConnection, IntegrationContractError


class Conflict(IntegrationContractError): pass
class Missing(IntegrationContractError): pass


@dataclass(frozen=True)
class Snapshot:
    connection: IntegrationConnection
    revision: int
    generation: int


class LifecycleRepository(ConnectionRepository, Protocol):
    async def get_connection(self, partner_id, connection_id): ...
    async def list_connections(self, partner_id): ...
    async def snapshot(self, partner_id, connection_id): ...
    async def transition(self, snapshot, action, actor_id, evidence=None, previous=None): ...
    async def claim_route(self, snapshot): ...
    async def release_route(self, claim): ...


class MasterData(Protocol):
    async def sku_eligible(self, partner_id, sku_id): ...
    async def warehouse_approved(self, partner_id, warehouse_id): ...


class ReadProvider(Protocol):
    async def verify(self): ...
    async def catalogue_page(self, cursor, since, until): ...
    async def locations(self, cursor): ...
    async def location(self, external_id): ...


class Phase2AService:
    def __init__(self, partners, connections, data, masters, readers):
        self.partners, self.connections, self.data = partners, connections, data
        self.masters, self.readers = masters, dict(readers)

    async def partner(self, partner_id):
        p = await self.partners.get_partner(partner_id)
        if p is None or p.partner_id != partner_id: raise Missing('Partner not found')
        return p

    async def snapshot(self, partner_id, connection_id, eligible=True):
        p = await self.partner(partner_id)
        if eligible and not p.eligible: raise Conflict('Partner not eligible')
        s = await self.connections.snapshot(partner_id, connection_id)
        if s is None or s.connection.partner_id != partner_id or s.connection.connection_id != connection_id:
            raise Missing('Connection not found')
        return s

    def reader(self, snapshot):
        factory = self.readers.get(snapshot.connection.provider)
        if factory is None: raise Conflict('Provider unavailable')
        return factory(snapshot.connection)

    async def list_connections(self, partner_id):
        await self.partner(partner_id)
        return await self.connections.list_connections(partner_id)

    async def lifecycle(self, partner_id, connection_id, action, actor, previous_id=None, return_evidence=False):
        s = await self.snapshot(partner_id, connection_id, eligible=action != 'DEACTIVATE')
        previous = None
        if action == 'SWITCH':
            if not previous_id or previous_id == connection_id: raise Conflict('Different previous connection required')
            previous = await self.snapshot(partner_id, previous_id)
        evidence = None
        if action in {'VERIFY','ACTIVATE','SWITCH'}:
            if s.connection.status not in {'PENDING','VERIFIED','ACTIVE','DRAINING'}: raise Conflict('Connection state invalid')
            evidence = await self.reader(s).verify()
            if not isinstance(evidence, dict) or evidence.get('verification') != 'PASSED':
                raise Conflict('Verification unsuccessful')
        if action != 'DEACTIVATE' and not (await self.partner(partner_id)).eligible:
            raise Conflict('Partner not eligible')
        result = await self.connections.transition(s, action, actor, evidence, previous)
        return (result, evidence) if return_evidence else result

    async def ready(self, partner_id, connection_id):
        s = await self.snapshot(partner_id, connection_id)
        if s.connection.status not in {'VERIFIED','ACTIVE'}: raise Conflict('Verified connection required')
        return s

    async def sync(self, partner_id, connection_id, actor, mode, job_id=None):
        s = await self.ready(partner_id, connection_id)
        reader = self.reader(s)
        job = await self.data.start_job(s, mode, actor, job_id)
        if job['status'] == 'COMPLETE': return job
        try:
            page = await reader.catalogue_page(job['cursor'], job['since'], job['until'])
            if page.has_next and (not page.cursor or page.cursor == job['cursor']):
                raise Conflict('Invalid provider pagination')
        except IntegrationContractError:
            await self.data.fail_page(s, job, actor)
            raise
        # Commit one page per request; replay or concurrent requests are fenced by job revision.
        return await self.data.commit_page(s, job, page, actor)

    async def catalogue(self, partner_id, connection_id, offset, limit):
        s = await self.snapshot(partner_id, connection_id, eligible=False)
        return await self.data.catalogue(s, offset, limit)

    async def job(self, partner_id, connection_id, job_id):
        s = await self.snapshot(partner_id, connection_id, eligible=False)
        return await self.data.job(s, job_id)

    async def mappings(self, partner_id, connection_id, kind, offset, limit):
        s = await self.snapshot(partner_id, connection_id, eligible=False)
        return await self.data.mappings(s, kind, offset, limit)

    async def locations(self, partner_id, connection_id, cursor):
        s = await self.ready(partner_id, connection_id)
        page = await self.reader(s).locations(cursor)
        return {'locations': page.items, 'next_cursor': page.cursor if page.has_next else None}

    async def mapping(self, partner_id, connection_id, kind, actor, local_id=None, external_id=None,
                      mapping_id=None, expected_version=None, priority=0, deactivate=False):
        s = await (self.snapshot(partner_id, connection_id, eligible=False) if deactivate else self.ready(partner_id, connection_id))
        if not deactivate:
            if kind == 'SKU':
                if not await self.masters.sku_eligible(partner_id, local_id): raise Conflict('SKU not eligible')
            elif kind == 'WAREHOUSE':
                if not await self.masters.warehouse_approved(partner_id, local_id): raise Conflict('Warehouse not approved')
                location = await self.reader(s).location(external_id)
                if not location or location.get('external_location_id') != external_id or not location.get('active') or not location.get('fulfils_online_orders'):
                    raise Conflict('Provider location not eligible')
            else: raise Conflict('Invalid mapping kind')
        return await self.data.save_mapping(s, kind, actor, local_id, external_id, mapping_id, expected_version, priority, deactivate)


@dataclass(frozen=True)
class Page:
    items: list
    has_next: bool
    cursor: str | None


class CatalogueMappingRepository(Protocol):
    async def start_job(self, snapshot, mode, actor, job_id=None): ...
    async def commit_page(self, snapshot, job, page, actor): ...
    async def fail_page(self, snapshot, job, actor): ...
    async def job(self, snapshot, job_id): ...
    async def catalogue(self, snapshot, offset, limit): ...
    async def mappings(self, snapshot, kind, offset, limit): ...
    async def save_mapping(self, snapshot, kind, actor, local_id, external_id, mapping_id, expected_version, priority, deactivate): ...


def utc_iso(timestamp):
    return datetime.fromtimestamp(timestamp, timezone.utc).isoformat(timespec='seconds').replace('+00:00','Z')
