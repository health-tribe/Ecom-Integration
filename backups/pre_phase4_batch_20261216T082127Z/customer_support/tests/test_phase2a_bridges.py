"""Phase 2A Connector Bridge, PartnerResolver, Fail-Closed & Adapter Isolation Tests (Python 3.9)."""
import asyncio
from types import SimpleNamespace
import pytest

from customer_support.domain.errors import (
    CanonicalContractUnavailableError,
    EntityNotFoundError,
    PolicyViolationError,
    ReferenceAdapterMisuseError,
)
from customer_support.integrations.connector_bridges import (
    ConnectorFulfilmentUnitResolver,
    ConnectorHistoricalRoutingBridge,
    ConnectorShipmentTrackingBridge,
    ConnectorTechnicalIncidentBridge,
)
from customer_support.integrations.contracts import (
    FailClosedBusinessCalendarProvider,
    FailClosedCommerceActionBridge,
    FailClosedEscalationPolicyProvider,
    FailClosedFulfilmentUnitResolver,
    FailClosedHistoricalRoutingBridge,
    FailClosedShipmentTrackingBridge,
    FailClosedSlaPolicyProvider,
)
from customer_support.integrations.reference_adapters import (
    InMemoryReferenceDeviceContextBridge,
    InMemoryReferenceDiagnosticsContextBridge,
    InMemoryReferenceFulfilmentResolver,
    InMemoryReferenceHistoricalRoutingBridge,
    InMemoryReferenceOrderContextProvider,
    InMemoryReferencePartnerProvider,
    InMemoryReferencePaymentFinancialBridge,
    InMemoryReferenceRewardsWalletBridge,
    InMemoryReferenceShipmentTrackingBridge,
    reject_test_reference_adapter,
)
from customer_support.middleware.partner_resolver import PartnerResolver


class _Missing(Exception):
    pass


class _StubOrderService:
    def __init__(self, *, route_status="SUCCEEDED", live_shipments=None, raise_live=False):
        self.route_status = route_status
        self.live_shipments = live_shipments or []
        self.raise_live = raise_live
        self.read_calls = 0

    async def route(self, partner_id: str, order_id: str):
        if order_id == "ord-missing":
            raise _Missing("Order route not found")
        return {
            "partner_id": partner_id,
            "order_id": order_id,
            "status": self.route_status,
            "connection_id": "conn-hist-1",
            "provider": "SHOPIFY",
            "store_id": "store-1",
            "external_id": "shop-ord-1",
            "operation_id": "P2B-CREATE-1",
        }

    async def historical(self, partner_id: str, order_id: str):
        row = await self.route(partner_id, order_id)
        return row, SimpleNamespace(connection=SimpleNamespace(status="DRAINING"))

    async def read(self, partner_id: str, order_id: str, kind: str):
        self.read_calls += 1
        if self.raise_live:
            raise RuntimeError("Partner API timeout")
        return {"shipments": self.live_shipments}

    async def actions(self, partner_id: str, order_id: str):
        return [{"action_id": "act-1", "kind": "REFUND", "status": "SUCCEEDED"}]


class _StubPhase2AService:
    def __init__(self, conn_status="DRAINING"):
        self.conn_status = conn_status

    async def partner(self, partner_id: str):
        return SimpleNamespace(partner_id=partner_id, eligible=True)

    async def snapshot(self, partner_id: str, connection_id: str, eligible: bool = True):
        return SimpleNamespace(
            connection=SimpleNamespace(
                connection_id=connection_id,
                partner_id=partner_id,
                provider="SHOPIFY",
                store_id="store-1",
                status=self.conn_status,
            ),
            revision=2,
            generation=1,
        )


class _StubProjection:
    def __init__(self, row=None):
        self.row = row

    def get(self, provider, partner_id, store_id, event_type, resource_id):
        if self.row and event_type == self.row.get("event_type"):
            return self.row
        return None


class _StubIncidentManager:
    def __init__(self):
        self._items = {
            "inc-1": {
                "id": "inc-1",
                "partner_id": "p1",
                "incident_type": "ORDER_CREATION_FAILED",
                "status": "OPEN",
            }
        }

    def get(self, incident_id):
        return self._items.get(incident_id)

    def list_open(self, provider=None, partner_id=None):
        return list(self._items.values())


class _StubFinancialRecovery:
    def get(self, partner_id, operation_id):
        if (partner_id, operation_id) == ("p1", "op-uncertain"):
            return {"partner_id": "p1", "operation_id": "op-uncertain", "status": "UNCERTAIN"}
        return None


class _StubMonitoringService:
    async def invoke(self, partner_id, actor, action, *args):
        return [{"correlation_id": "corr-99", "endpoint": "/orders", "http_status": 502}]


def test_connector_bridges_historical_draining_and_stale_fallback():
    async def _run():
        order_svc = _StubOrderService(
            route_status="SUCCEEDED",
            live_shipments=[{"id": "ship-live-1", "status": "IN_TRANSIT", "tracking_number": "AWB-LIVE"}],
        )
        phase2a_svc = _StubPhase2AService(conn_status="DRAINING")
        routing = ConnectorHistoricalRoutingBridge(order_svc, phase2a_svc)

        route = await routing.get_route("p1", "ord-1")
        assert route is not None
        assert route["connection_status"] == "DRAINING"
        assert route["safe_historical_read"] is True
        assert route["uncertain_route"] is False
        assert await routing.get_route("p1", "ord-missing") is None
        assert len(await routing.list_provider_actions("p1", "ord-1")) == 1

        uncertain_routing = ConnectorHistoricalRoutingBridge(
            _StubOrderService(route_status="UNCERTAIN"), phase2a_svc
        )
        unc = await uncertain_routing.get_route("p1", "ord-u")
        assert unc is not None
        assert unc["uncertain_route"] is True
        assert unc["safe_historical_read"] is False

        proj = _StubProjection(
            row={
                "event_type": "DELIVERY_MILESTONE",
                "shipment_id": "ship-proj-1",
                "source_updated_at": "2026-12-16T05:00:00Z",
                "data": {"delivery_status": "OUT_FOR_DELIVERY", "awb": "AWB-PROJ"},
            }
        )
        tracking = ConnectorShipmentTrackingBridge(
            proj, order_service=order_svc, historical_bridge=routing
        )
        cached = await tracking.get_shipments("p1", "ord-1", refresh=False)
        assert cached[0]["source"] == "PROJECTION"
        assert cached[0]["stale"] is False
        assert order_svc.read_calls == 0

        refreshed = await tracking.get_shipments("p1", "ord-1", refresh=True)
        assert refreshed[0]["source"] == "LIVE_PROVIDER"
        assert refreshed[0]["awb"] == "AWB-LIVE"

        failing_live = _StubOrderService(raise_live=True)
        degraded_tracking = ConnectorShipmentTrackingBridge(
            proj,
            order_service=failing_live,
            historical_bridge=ConnectorHistoricalRoutingBridge(failing_live, phase2a_svc),
        )
        fallback = await degraded_tracking.get_shipments("p1", "ord-1", refresh=True)
        assert fallback[0]["source"] == "PROJECTION"
        assert fallback[0]["stale"] is True

        inc_bridge = ConnectorTechnicalIncidentBridge(
            _StubIncidentManager(),
            financial_recovery=_StubFinancialRecovery(),
            monitoring_service=_StubMonitoringService(),
            monitoring_actor=SimpleNamespace(actor_id="tech-1"),
        )
        assert await inc_bridge.get_incident("p1", "inc-1") is not None
        assert await inc_bridge.get_incident("p2", "inc-1") is None
        rec = await inc_bridge.get_operation_recovery("p1", "op-uncertain")
        assert rec is not None and rec["status"] == "UNCERTAIN"
        assert len(await inc_bridge.find_correlated_transactions("p1", "corr-99")) == 1

    asyncio.run(_run())


def test_partner_resolver_preserves_attribution_and_fails_closed_on_missing():
    async def _run():
        orders = InMemoryReferenceOrderContextProvider(allow_test_reference=True)
        orders.register_order(
            "cust-1",
            "ord-100",
            order_reference="HT-ORD-100",
            lines=[
                {"line_id": "l1", "partner_id": "p-orig", "sku_id": "sku1"},
                {"line_id": "l2", "partner_id": "p-other", "sku_id": "sku2"},
            ],
        )
        routing = ConnectorHistoricalRoutingBridge(
            _StubOrderService(route_status="SUCCEEDED"),
            _StubPhase2AService(conn_status="ACTIVE"),
        )
        fulfilment = ConnectorFulfilmentUnitResolver(orders, routing)
        partners = InMemoryReferencePartnerProvider(allow_test_reference=True)
        partners.register_partner("p-orig", name="Original Partner", connection_id="conn-hist-1")
        partners.register_partner("p-other", name="Second Partner", connection_id="conn-hist-2")

        resolver = PartnerResolver(
            fulfilment_resolver=fulfilment,
            historical_routing=routing,
            partner_registry=partners,
        )
        units = await resolver.resolve_order_units("ord-100", customer_id="cust-1")
        assert [u.partner_id for u in units] == ["p-orig", "p-other"]
        assert units[0].connection_id == "conn-hist-1"

        pinned = await resolver.resolve_order_units(
            "ord-100", customer_id="cust-1", pinned_partner_id="p-orig"
        )
        assert len(pinned) == 1 and pinned[0].partner_id == "p-orig"

        bad_fulfilment = InMemoryReferenceFulfilmentResolver(allow_test_reference=True)
        bad_fulfilment.register_units("ord-no-p", [{"line_ids": ("l1",), "partner_id": ""}])
        bad_resolver = PartnerResolver(
            fulfilment_resolver=bad_fulfilment,
            historical_routing=routing,
            partner_registry=partners,
        )
        with pytest.raises(PolicyViolationError):
            await bad_resolver.resolve_order_units("ord-no-p")

    asyncio.run(_run())


def test_phase2a_fail_closed_defaults_and_reference_adapter_guards(monkeypatch):
    async def _run():
        for fn in (
            lambda: FailClosedFulfilmentUnitResolver().resolve_units("o1"),
            lambda: FailClosedHistoricalRoutingBridge().get_route("p1", "o1"),
            lambda: FailClosedShipmentTrackingBridge().get_shipments("p1", "o1"),
            lambda: FailClosedCommerceActionBridge().execute_provider_action(),
            lambda: FailClosedBusinessCalendarProvider().get_calendar("IST"),
            lambda: FailClosedSlaPolicyProvider().get_active_sla_policy("P1"),
            lambda: FailClosedEscalationPolicyProvider().get_escalation_rules("s1", "RESOLUTION"),
        ):
            with pytest.raises(CanonicalContractUnavailableError):
                await fn()

        pay = InMemoryReferencePaymentFinancialBridge(allow_test_reference=True)
        rew = InMemoryReferenceRewardsWalletBridge(allow_test_reference=True)
        with pytest.raises(CanonicalContractUnavailableError):
            await pay.execute_customer_refund()
        with pytest.raises(CanonicalContractUnavailableError):
            await rew.apply_credit_adjustment()

        for adapter in (
            InMemoryReferenceOrderContextProvider(allow_test_reference=True),
            InMemoryReferenceFulfilmentResolver(allow_test_reference=True),
            InMemoryReferenceHistoricalRoutingBridge(allow_test_reference=True),
            InMemoryReferenceShipmentTrackingBridge(allow_test_reference=True),
            pay,
            rew,
            InMemoryReferenceDiagnosticsContextBridge(allow_test_reference=True),
            InMemoryReferenceDeviceContextBridge(allow_test_reference=True),
        ):
            with pytest.raises(ReferenceAdapterMisuseError):
                reject_test_reference_adapter(adapter, "Phase2AContract")

    asyncio.run(_run())

    with pytest.raises(ReferenceAdapterMisuseError):
        InMemoryReferenceOrderContextProvider()
    monkeypatch.setenv("HT_ENV", "production")
    with pytest.raises(ReferenceAdapterMisuseError):
        InMemoryReferenceDeviceContextBridge(allow_test_reference=True)
