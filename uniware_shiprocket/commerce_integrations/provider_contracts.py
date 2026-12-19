"""Domain-separated provider and authority enums (RV-30).

Enforces separate, non-overlapping enumerations matching canonical PostgreSQL CHECK constraints:
- ConnectionProvider -> commerce_integration_connections.provider
- OperationProvider  -> commerce_integration_operations.provider
- ApiTrailSource     -> commerce_integration_api_trail.provider
- InventoryAuthority -> commerce_integration_internal_inventory.authoritative_source
"""
from enum import Enum
from typing import FrozenSet


class ConnectionProvider(str, Enum):
    SHOPIFY = "SHOPIFY"
    UNIWARE = "UNIWARE"
    SHIPROCKET = "SHIPROCKET"
    HEALTH_TRIBE = "HEALTH_TRIBE"


class OperationProvider(str, Enum):
    SHOPIFY = "SHOPIFY"
    UNIWARE = "UNIWARE"
    SHIPROCKET = "SHIPROCKET"


class ApiTrailSource(str, Enum):
    SHOPIFY = "SHOPIFY"
    UNIWARE = "UNIWARE"
    SHIPROCKET = "SHIPROCKET"
    INTERNAL = "INTERNAL"


class InventoryAuthority(str, Enum):
    INTERNAL = "INTERNAL"
    SHOPIFY = "SHOPIFY"
    UNIWARE = "UNIWARE"


CONNECTION_PROVIDERS: FrozenSet[str] = frozenset(e.value for e in ConnectionProvider)
OMS_PROVIDERS: FrozenSet[str] = frozenset(
    {ConnectionProvider.SHOPIFY.value, ConnectionProvider.UNIWARE.value, ConnectionProvider.HEALTH_TRIBE.value}
)
LOGISTICS_PROVIDERS: FrozenSet[str] = frozenset({ConnectionProvider.SHIPROCKET.value})
OPERATION_PROVIDERS: FrozenSet[str] = frozenset(e.value for e in OperationProvider)
API_TRAIL_SOURCES: FrozenSet[str] = frozenset(e.value for e in ApiTrailSource)
INVENTORY_AUTHORITIES: FrozenSet[str] = frozenset(e.value for e in InventoryAuthority)


def validate_connection_provider(value: str) -> str:
    if not isinstance(value, str) or value not in CONNECTION_PROVIDERS:
        raise ValueError(f"Unsupported connection provider: {value!r}")
    return value


def validate_operation_provider(value: str) -> str:
    if not isinstance(value, str) or value not in OPERATION_PROVIDERS:
        raise ValueError(f"Unsupported external operation provider: {value!r}")
    return value


def validate_api_trail_source(value: str) -> str:
    if not isinstance(value, str) or value not in API_TRAIL_SOURCES:
        raise ValueError(f"Unsupported API trail source: {value!r}")
    return value


def validate_inventory_authority(value: str) -> str:
    if not isinstance(value, str) or value not in INVENTORY_AUTHORITIES:
        raise ValueError(f"Unsupported inventory authority: {value!r}")
    return value


def map_trail_source_for_connection(connection_provider: str) -> str:
    """Deliberately map a connection provider to a valid commerce_integration_api_trail source."""
    conn = validate_connection_provider(connection_provider)
    if conn == ConnectionProvider.HEALTH_TRIBE.value:
        return ApiTrailSource.INTERNAL.value
    return validate_api_trail_source(conn)
