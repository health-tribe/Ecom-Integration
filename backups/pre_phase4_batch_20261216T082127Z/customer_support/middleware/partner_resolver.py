"""PartnerResolver middleware preserving purchase-time attribution (Python 3.9)."""
import inspect
from typing import Any, Dict, List, Optional, Tuple, cast

from customer_support.domain.errors import (
    CanonicalContractUnavailableError,
    EntityNotFoundError,
    PolicyViolationError,
)
from customer_support.domain.phase2a_models import FulfilmentUnit
from customer_support.integrations.contracts import (
    FulfilmentUnitResolver,
    HistoricalRoutingBridge,
    PartnerRegistryProvider,
)


class PartnerResolver:
    """Determines historical partner ownership and route/connection metadata (ROU-03, PAR-07)."""

    def __init__(
        self,
        *,
        fulfilment_resolver: FulfilmentUnitResolver,
        historical_routing: HistoricalRoutingBridge,
        partner_registry: PartnerRegistryProvider,
    ) -> None:
        self._fulfilment = fulfilment_resolver
        self._routing = historical_routing
        self._partners = partner_registry

    async def resolve_order_units(
        self,
        order_id: str,
        *,
        customer_id: Optional[str] = None,
        line_ids: Optional[Tuple[str, ...]] = None,
        pinned_partner_id: Optional[str] = None,
    ) -> List[FulfilmentUnit]:
        """Resolve order-line partner attribution without substituting current catalog owners."""
        if customer_id is not None:
            sig = inspect.signature(self._fulfilment.resolve_units)
            if "customer_id" in sig.parameters:
                raw_units = await cast(Any, self._fulfilment).resolve_units(
                    order_id, line_ids=line_ids, customer_id=customer_id
                )
            else:
                raw_units = await self._fulfilment.resolve_units(order_id, line_ids=line_ids)
        else:
            raw_units = await self._fulfilment.resolve_units(order_id, line_ids=line_ids)

        if not raw_units:
            # Check explicit partner attribution fallback if pinned or registry provides historical route.
            if pinned_partner_id:
                attr = await self._partners.get_order_partner_attribution(
                    order_id, pinned_partner_id
                )
                if attr is not None:
                    route = await self._safe_get_route(
                        str(attr["partner_id"]), order_id
                    )
                    return [
                        FulfilmentUnit(
                            partner_id=str(attr["partner_id"]),
                            partner_order_id=order_id,
                            line_ids=line_ids or (),
                            connection_id=(route or attr).get("connection_id"),
                            provider=(route or attr).get("provider"),
                            store_id=(route or {}).get("store_id"),
                            historical_route_status=(route or {}).get("status"),
                            external_order_id=(route or {}).get("external_id"),
                        )
                    ]
            return []

        resolved: List[FulfilmentUnit] = []
        for raw in raw_units:
            pid = str(raw.get("partner_id") or "")
            if not pid:
                # Never silently map missing partner resolution to an unrelated partner (RTE-04).
                raise PolicyViolationError(
                    "Fulfilment unit is missing authoritative partner_id attribution"
                )
            if pinned_partner_id and pid != pinned_partner_id:
                # Preserve pinned historical attribution rather than reassigning to another partner (PAR-07).
                continue
            partner_meta = await self._partners.get_partner(pid)
            if partner_meta is None:
                raise EntityNotFoundError(
                    "Attributed partner does not exist in registry: " + pid
                )
            route = await self._safe_get_route(
                pid, str(raw.get("partner_order_id") or order_id)
            )
            resolved.append(
                FulfilmentUnit(
                    partner_id=pid,
                    partner_order_id=str(raw.get("partner_order_id") or order_id),
                    line_ids=tuple(str(x) for x in raw.get("line_ids", ())),
                    connection_id=(route or {}).get("connection_id")
                    or raw.get("connection_id"),
                    provider=(route or {}).get("provider") or raw.get("provider"),
                    store_id=(route or {}).get("store_id") or raw.get("store_id"),
                    historical_route_status=(route or {}).get("status")
                    or raw.get("historical_route_status"),
                    external_order_id=(route or {}).get("external_id")
                    or raw.get("external_order_id"),
                )
            )
        return resolved

    async def _safe_get_route(
        self, partner_id: str, partner_order_id: str
    ) -> Optional[Dict[str, Any]]:
        try:
            return await self._routing.get_route(partner_id, partner_order_id)
        except CanonicalContractUnavailableError:
            return None

    async def get_historical_route_snapshot(
        self, partner_id: str, partner_order_id: str
    ) -> Dict[str, Any]:
        route = await self._routing.get_route(partner_id, partner_order_id)
        if route is None:
            raise EntityNotFoundError("Historical partner order route not found")
        actions = await self._routing.list_provider_actions(partner_id, partner_order_id)
        return {
            "route": dict(route),
            "provider_actions": [dict(a) for a in actions],
        }
