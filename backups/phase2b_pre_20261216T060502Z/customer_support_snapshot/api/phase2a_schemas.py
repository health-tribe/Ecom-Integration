"""Pydantic HTTP schemas for Phase 2A endpoints (Python 3.9)."""
from typing import Any, Dict, List, Optional

from pydantic import BaseModel, ConfigDict, Field

from customer_support.domain.enums import EntityType, Priority


class SelfServiceEntityRefBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    entity_type: EntityType
    entity_id: str = Field(..., min_length=1, max_length=255)
    partner_id: Optional[str] = Field(default=None, max_length=128)


class SelfServiceCheckBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    category_code: str = Field(..., min_length=1, max_length=64)
    entity_links: List[SelfServiceEntityRefBody] = Field(default_factory=list, max_length=20)


class LinkEntityBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    entity_type: EntityType
    entity_id: str = Field(..., min_length=1, max_length=255)
    expected_row_version: int = Field(..., ge=1)
    partner_id: Optional[str] = Field(default=None, max_length=128)
    line_id: Optional[str] = Field(default=None, max_length=255)
    external_ref: Optional[str] = Field(default=None, max_length=255)
    correlation_id: Optional[str] = Field(default=None, max_length=128)


class ReclassifyTicketBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    category_code: str = Field(..., min_length=1, max_length=64)
    priority: Optional[Priority] = None
    reason: str = Field(..., min_length=1, max_length=500)
    expected_row_version: int = Field(..., ge=1)
    correlation_id: Optional[str] = Field(default=None, max_length=128)


class SelfServiceCheckView(BaseModel):
    category_code: str
    safety_bypassed: bool
    self_service_eligible: bool
    advisory_message: str
    live_statuses: List[Dict[str, Any]]
    active_matching_tickets: List[Dict[str, Any]]
    unavailable_bridges: List[str]


class ConnectorTicketContextView(BaseModel):
    ticket_id: str
    partner_scoped: bool
    partner_routes: List[Dict[str, Any]]
    shipments: List[Dict[str, Any]]
    domain_contexts: List[Dict[str, Any]]
    incidents: List[Dict[str, Any]]
    recoveries: List[Dict[str, Any]]
    correlated_transactions: List[Dict[str, Any]]
    unavailable_bridges: List[str]
