"""Pydantic v2 request schemas for Customer Support Admin Extensions (Python 3.9)."""
from typing import Any, Dict, List, Optional

from pydantic import BaseModel, ConfigDict, Field


class AdminTicketSearchBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    q: Optional[str] = Field(default=None, max_length=200)
    brands: List[str] = Field(default_factory=list, max_length=50)
    products: List[str] = Field(default_factory=list, max_length=50)
    skus: List[str] = Field(default_factory=list, max_length=50)
    batches: List[str] = Field(default_factory=list, max_length=50)
    domains: List[str] = Field(default_factory=list, max_length=30)
    category_ids: List[str] = Field(default_factory=list, max_length=50)
    subcategory_ids: List[str] = Field(default_factory=list, max_length=50)
    partner_ids: List[str] = Field(default_factory=list, max_length=50)
    fulfilment_providers: List[str] = Field(default_factory=list, max_length=30)
    order_ids: List[str] = Field(default_factory=list, max_length=50)
    shipment_ids: List[str] = Field(default_factory=list, max_length=50)
    payment_states: List[str] = Field(default_factory=list, max_length=30)
    priorities: List[str] = Field(default_factory=list, max_length=10)
    statuses: List[str] = Field(default_factory=list, max_length=20)
    sla_states: List[str] = Field(default_factory=list, max_length=20)
    sla_timers: List[str] = Field(default_factory=list, max_length=20)
    agent_ids: List[str] = Field(default_factory=list, max_length=50)
    queue_ids: List[str] = Field(default_factory=list, max_length=50)
    assignment_states: List[str] = Field(default_factory=list, max_length=10)
    channels: List[str] = Field(default_factory=list, max_length=20)
    callback_states: List[str] = Field(default_factory=list, max_length=20)
    ageing_buckets: List[str] = Field(default_factory=list, max_length=20)
    resolution_codes: List[str] = Field(default_factory=list, max_length=30)
    unattributed_brand_only: Optional[bool] = None
    created_from: Optional[str] = Field(default=None, max_length=64)
    created_to: Optional[str] = Field(default=None, max_length=64)
    updated_from: Optional[str] = Field(default=None, max_length=64)
    updated_to: Optional[str] = Field(default=None, max_length=64)
    resolved_from: Optional[str] = Field(default=None, max_length=64)
    resolved_to: Optional[str] = Field(default=None, max_length=64)
    sla_due_from: Optional[str] = Field(default=None, max_length=64)
    sla_due_to: Optional[str] = Field(default=None, max_length=64)
    sort_by: str = Field(default="created_at", max_length=32)
    sort_dir: str = Field(default="desc", max_length=8)
    limit: int = Field(default=50, ge=1, le=200)
    offset: int = Field(default=0, ge=0, le=5000)


class BulkItemRef(BaseModel):
    model_config = ConfigDict(extra="forbid")

    ticket_id: str = Field(min_length=1, max_length=80)
    expected_row_version: int = Field(ge=1)


class BulkQueueOperationBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    operation: str = Field(min_length=3, max_length=32)
    items: List[BulkItemRef] = Field(min_length=1, max_length=100)
    queue_id: Optional[str] = Field(default=None, max_length=80)
    agent_id: Optional[str] = Field(default=None, max_length=80)
    target_level: Optional[int] = Field(default=None, ge=1, le=3)
    priority_override: Optional[str] = Field(default=None, max_length=8)
    reason: str = Field(min_length=3, max_length=500)


class SavedViewCreateBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    scope_type: str = Field(min_length=4, max_length=32)
    name: str = Field(min_length=1, max_length=120)
    is_personal_default: bool = False
    filters: Dict[str, Any] = Field(default_factory=dict)
    grouping: Dict[str, Any] = Field(default_factory=dict)
    columns: List[str] = Field(default_factory=list, max_length=40)


class DataExportCreateBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    dataset: str = Field(min_length=2, max_length=40)
    export_format: str = Field(min_length=3, max_length=8)
    filters: Dict[str, Any] = Field(default_factory=dict)
    selected_ids: List[str] = Field(default_factory=list, max_length=200)
    columns: List[str] = Field(default_factory=list, max_length=40)
    ttl_seconds: int = Field(default=3600, ge=60, le=86400)
