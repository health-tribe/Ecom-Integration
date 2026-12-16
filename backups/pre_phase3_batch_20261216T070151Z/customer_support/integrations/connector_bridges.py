"""Provider-neutral connector bridge adapters (Python 3.9, zero shopify imports)."""
import inspect
from typing import Any, Dict, List, Optional, Protocol, Tuple

from customer_support.domain.errors import CanonicalContractUnavailableError
from customer_support.integrations.contracts import OrderContextProvider


async def _maybe_await(value: Any) -> Any:
    if inspect.isawaitable(value):
        return await value
    return value


class ConnectorOrderServicePort(Protocol):
    """Structural interface matching OrderService route/historical/read/actions."""

    async def route(self, partner_id: str, order_id: str) -> Dict[str, Any]:
        ...

    async def historical(
        self, partner_id: str, order_id: str
    ) -> Tuple[Dict[str, Any], Any]:
        ...

    async def read(self, partner_id: str, order_id: str, kind: str) -> Any:
        ...

    async def actions(self, partner_id: str, order_id: str) -> List[Dict[str, Any]]:
        ...


class ConnectorPhase2AServicePort(Protocol):
    """Structural interface matching Phase2AService partner/snapshot reads."""

    async def partner(self, partner_id: str) -> Any:
        ...

    async def snapshot(
        self, partner_id: str, connection_id: str, eligible: bool = True
    ) -> Any:
        ...


class ConnectorLifecycleProjectionPort(Protocol):
    """Structural interface matching LifecycleProjection.get."""

    def get(
        self,
        provider: str,
        partner_id: str,
        store_id: str,
        event_type: str,
        resource_id: str,
    ) -> Optional[Dict[str, Any]]:
        ...


class ConnectorIncidentManagerPort(Protocol):
    """Structural interface matching IncidentManager.get/list_open."""

    def get(self, incident_id: str) -> Optional[Dict[str, Any]]:
        ...

    def list_open(
        self, provider: Optional[str] = None, partner_id: Optional[str] = None
    ) -> List[Dict[str, Any]]:
        ...


class ConnectorFinancialRecoveryPort(Protocol):
    """Structural interface matching FinancialRecovery.get."""

    def get(self, partner_id: str, operation_id: str) -> Optional[Dict[str, Any]]:
        ...


class ConnectorMonitoringServicePort(Protocol):
    """Structural interface matching MonitoringService.invoke."""

    async def invoke(
        self, partner_id: str, actor: Any, action: str, *args: Any
    ) -> Any:
        ...


def _connection_snapshot_to_dict(snapshot: Any) -> Dict[str, Any]:
    conn = getattr(snapshot, "connection", snapshot)
    return {
        "connection_id": getattr(conn, "connection_id", None),
        "partner_id": getattr(conn, "partner_id", None),
        "provider": getattr(conn, "provider", None),
        "store_id": getattr(conn, "store_id", None),
        "status": getattr(conn, "status", None),
        "revision": getattr(snapshot, "revision", None),
        "generation": getattr(snapshot, "generation", None),
    }


def _is_missing_exception(exc: BaseException) -> bool:
    return exc.__class__.__name__ == "Missing" or "not found" in str(exc).lower()


class ConnectorHistoricalRoutingBridge:
    """Wraps OrderService.route/historical/actions & Phase2AService.snapshot safely."""

    def __init__(
        self,
        order_service: ConnectorOrderServicePort,
        phase2a_service: Optional[ConnectorPhase2AServicePort] = None,
    ) -> None:
        self._order_service = order_service
        self._phase2a = phase2a_service

    async def get_route(
        self, partner_id: str, partner_order_id: str
    ) -> Optional[Dict[str, Any]]:
        try:
            row = await _maybe_await(
                self._order_service.route(partner_id, partner_order_id)
            )
        except Exception as exc:
            if _is_missing_exception(exc):
                return None
            raise CanonicalContractUnavailableError(
                "Connector historical route lookup failed: " + str(exc)
            ) from exc
        if not isinstance(row, dict):
            return None
        route_status = str(row.get("status", "UNKNOWN"))
        connection_id = row.get("connection_id")
        conn_state: Optional[Dict[str, Any]] = None
        if connection_id and self._phase2a is not None:
            conn_state = await self.get_connection_state(partner_id, str(connection_id))
        conn_status = (conn_state or {}).get("status")
        safe_historical_read = route_status == "SUCCEEDED" and conn_status in {
            None,
            "ACTIVE",
            "DRAINING",
        }
        return {
            "partner_id": partner_id,
            "partner_order_id": partner_order_id,
            "status": route_status,
            "connection_id": connection_id,
            "provider": row.get("provider"),
            "store_id": row.get("store_id"),
            "external_id": row.get("external_id"),
            "operation_id": row.get("operation_id"),
            "connection_status": conn_status,
            "safe_historical_read": safe_historical_read,
            "uncertain_route": route_status in {"IN_PROGRESS", "UNCERTAIN"},
        }

    async def get_connection_state(
        self, partner_id: str, connection_id: str
    ) -> Optional[Dict[str, Any]]:
        if self._phase2a is None:
            return None
        try:
            snap = await _maybe_await(
                self._phase2a.snapshot(partner_id, connection_id, eligible=False)
            )
        except Exception as exc:
            if _is_missing_exception(exc):
                return None
            raise CanonicalContractUnavailableError(
                "Connector connection state lookup failed: " + str(exc)
            ) from exc
        if snap is None:
            return None
        if isinstance(snap, dict):
            return dict(snap)
        return _connection_snapshot_to_dict(snap)

    async def list_provider_actions(
        self, partner_id: str, partner_order_id: str
    ) -> List[Dict[str, Any]]:
        try:
            rows = await _maybe_await(
                self._order_service.actions(partner_id, partner_order_id)
            )
        except Exception as exc:
            if _is_missing_exception(exc):
                return []
            raise CanonicalContractUnavailableError(
                "Connector provider action history lookup failed: " + str(exc)
            ) from exc
        return [dict(r) for r in (rows or [])]


class ConnectorShipmentTrackingBridge:
    """Reads LifecycleProjection first; optionally refreshes via OrderService.read."""

    def __init__(
        self,
        lifecycle_projection: Optional[ConnectorLifecycleProjectionPort] = None,
        *,
        order_service: Optional[ConnectorOrderServicePort] = None,
        historical_bridge: Optional[ConnectorHistoricalRoutingBridge] = None,
        default_provider: str = "SHOPIFY",
    ) -> None:
        if lifecycle_projection is None and order_service is None:
            raise CanonicalContractUnavailableError(
                "ShipmentTrackingBridge requires LifecycleProjection or OrderService"
            )
        self._projection = lifecycle_projection
        self._order_service = order_service
        self._historical = historical_bridge or (
            ConnectorHistoricalRoutingBridge(order_service)
            if order_service is not None
            else None
        )
        self._default_provider = default_provider

    def _from_projection_row(
        self,
        partner_id: str,
        row: Dict[str, Any],
        *,
        stale: bool,
    ) -> Dict[str, Any]:
        data = row.get("data") if isinstance(row.get("data"), dict) else {}
        return {
            "shipment_id": str(
                row.get("shipment_id")
                or row.get("resource_id")
                or data.get("shipment_id")
                or ""
            ),
            "partner_id": partner_id,
            "status": str(
                data.get("shipment_status")
                or data.get("delivery_status")
                or data.get("status")
                or row.get("event_type")
                or "UNKNOWN"
            ),
            "courier": data.get("courier") or data.get("tracking_company"),
            "awb": data.get("awb") or data.get("tracking_number"),
            "tracking_url": data.get("tracking_url"),
            "delivered_at": data.get("delivered_at"),
            "proof_of_delivery_ref": data.get("proof_of_delivery_ref"),
            "source": "PROJECTION",
            "observed_at": str(row.get("source_updated_at") or data.get("updated_at") or ""),
            "stale": stale,
        }

    async def get_shipments(
        self, partner_id: str, partner_order_id: str, refresh: bool = False
    ) -> List[Dict[str, Any]]:
        route_info: Optional[Dict[str, Any]] = None
        if self._historical is not None:
            route_info = await self._historical.get_route(partner_id, partner_order_id)

        projected: List[Dict[str, Any]] = []
        if self._projection is not None and route_info is not None:
            provider = str(route_info.get("provider") or self._default_provider).upper()
            store_id = str(route_info.get("store_id") or "")
            resource_id = str(route_info.get("external_id") or partner_order_id)
            if store_id:
                for ev_type in ("DELIVERY_MILESTONE", "SHIPMENT_SNAPSHOT"):
                    row = self._projection.get(
                        provider, partner_id, store_id, ev_type, resource_id
                    )
                    if row is not None:
                        projected.append(
                            self._from_projection_row(partner_id, row, stale=False)
                        )
                        break

        if not refresh and projected:
            return projected

        if refresh and self._order_service is not None:
            if route_info is not None and not route_info.get("safe_historical_read", False):
                if projected:
                    return [dict(item, stale=True) for item in projected]
                return []
            try:
                live_raw = await _maybe_await(
                    self._order_service.read(partner_id, partner_order_id, "shipments")
                )
                live_items = (
                    live_raw.get("shipments", [])
                    if isinstance(live_raw, dict)
                    else list(live_raw or [])
                )
                return [
                    {
                        "shipment_id": str(s.get("shipment_id") or s.get("id") or ""),
                        "partner_id": partner_id,
                        "status": str(s.get("status") or "UNKNOWN"),
                        "courier": s.get("courier") or s.get("tracking_company"),
                        "awb": s.get("awb") or s.get("tracking_number"),
                        "tracking_url": s.get("tracking_url"),
                        "delivered_at": s.get("delivered_at"),
                        "proof_of_delivery_ref": s.get("proof_of_delivery_ref"),
                        "source": "LIVE_PROVIDER",
                        "observed_at": str(s.get("observed_at") or s.get("updated_at") or ""),
                        "stale": False,
                    }
                    for s in live_items
                    if isinstance(s, dict)
                ]
            except Exception:
                if projected:
                    return [dict(item, stale=True) for item in projected]
                raise CanonicalContractUnavailableError(
                    "Live shipment tracking read failed and no projection available"
                )
        return projected


class ConnectorTechnicalIncidentBridge:
    """Wraps IncidentManager, FinancialRecovery, and MonitoringService safely."""

    def __init__(
        self,
        incident_manager: ConnectorIncidentManagerPort,
        *,
        financial_recovery: Optional[ConnectorFinancialRecoveryPort] = None,
        monitoring_service: Optional[ConnectorMonitoringServicePort] = None,
        monitoring_actor: Optional[Any] = None,
    ) -> None:
        self._incidents = incident_manager
        self._recovery = financial_recovery
        self._monitoring = monitoring_service
        self._actor = monitoring_actor

    async def get_incident(
        self, partner_id: str, incident_id: str
    ) -> Optional[Dict[str, Any]]:
        rec = await _maybe_await(self._incidents.get(incident_id))
        if rec is None:
            return None
        rec_partner = rec.get("partner_id")
        if partner_id not in ("PLATFORM", str(rec_partner)):
            return None
        return dict(rec)

    async def get_operation_recovery(
        self, partner_id: str, operation_id: str
    ) -> Optional[Dict[str, Any]]:
        if self._recovery is None:
            raise CanonicalContractUnavailableError(
                "FinancialRecovery service is not wired"
            )
        rec = await _maybe_await(self._recovery.get(partner_id, operation_id))
        return dict(rec) if rec is not None else None

    async def find_correlated_transactions(
        self, partner_id: str, correlation_id: str
    ) -> List[Dict[str, Any]]:
        if self._monitoring is None or self._actor is None:
            raise CanonicalContractUnavailableError(
                "MonitoringService transaction trail is unavailable"
            )
        result = await _maybe_await(
            self._monitoring.invoke(
                partner_id,
                self._actor,
                "list_transactions",
                {"correlation_id": correlation_id},
            )
        )
        if isinstance(result, dict):
            return [dict(x) for x in result.get("items", []) if isinstance(x, dict)]
        if isinstance(result, list):
            return [dict(x) for x in result if isinstance(x, dict)]
        return []


class ConnectorFulfilmentUnitResolver:
    """Resolves purchase-time partner units using canonical order lines + pinned route."""

    def __init__(
        self,
        order_context_provider: OrderContextProvider,
        historical_routing: ConnectorHistoricalRoutingBridge,
    ) -> None:
        self._orders = order_context_provider
        self._routing = historical_routing

    async def resolve_units(
        self,
        order_id: str,
        line_ids: Optional[Tuple[str, ...]] = None,
        *,
        customer_id: Optional[str] = None,
    ) -> List[Dict[str, Any]]:
        if not customer_id:
            raise CanonicalContractUnavailableError(
                "Canonical customer_id required to resolve order fulfilment units"
            )
        order = await self._orders.get_customer_order(customer_id, order_id)
        if order is None:
            return []
        wanted = set(line_ids) if line_ids else None
        grouped: Dict[str, List[str]] = {}
        for line in order.get("lines", []):
            lid = str(line.get("line_id") or "")
            if wanted is not None and lid not in wanted:
                continue
            pid = str(line.get("partner_id") or "")
            if not pid:
                continue
            grouped.setdefault(pid, []).append(lid)

        units: List[Dict[str, Any]] = []
        for pid, lids in sorted(grouped.items()):
            route = await self._routing.get_route(pid, order_id)
            units.append(
                {
                    "partner_id": pid,
                    "partner_order_id": order_id,
                    "line_ids": tuple(lids),
                    "connection_id": (route or {}).get("connection_id"),
                    "provider": (route or {}).get("provider"),
                    "store_id": (route or {}).get("store_id"),
                    "external_order_id": (route or {}).get("external_id"),
                    "historical_route_status": (route or {}).get("status"),
                }
            )
        return units
