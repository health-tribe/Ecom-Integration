"""Pydantic HTTP schemas for Phase 2C Group 9 & Group 10 endpoints (Python 3.9)."""
from typing import Any, Dict, List, Optional

from pydantic import BaseModel, ConfigDict, Field

from customer_support.domain.enums import EntityType, EventSource


class AutomationRuleCreateBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    code: str = Field(..., min_length=2, max_length=64)
    name: str = Field(..., min_length=1, max_length=160)
    event_type: str = Field(..., min_length=2, max_length=64)
    conditions: Dict[str, Any]
    actions: List[Dict[str, Any]] = Field(..., min_length=1, max_length=20)
    cooldown_seconds: int = Field(default=0, ge=0, le=86400)
    max_executions_per_ticket: int = Field(default=5, ge=1, le=100)


class AutomationRulePublishBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_row_version: Optional[int] = Field(default=None, ge=1)


class AutomationSimulateBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    sample_events: Optional[List[Dict[str, Any]]] = Field(default=None, max_length=50)
    limit: int = Field(default=25, ge=1, le=100)


class AutomationKillSwitchBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    enabled: bool
    reason: Optional[str] = Field(default=None, max_length=500)
    expected_row_version: Optional[int] = Field(default=None, ge=1)


class InternalEventIngestBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    source: EventSource
    source_event_id: Optional[str] = Field(default=None, min_length=1, max_length=255)
    event_id: Optional[str] = Field(default=None, min_length=1, max_length=255)
    event_type: str = Field(..., min_length=2, max_length=64)
    schema_version: int = Field(default=1, ge=1, le=100)
    entity_type: EntityType
    entity_id: str = Field(..., min_length=1, max_length=255)
    partner_id: Optional[str] = Field(default=None, max_length=128)
    source_version: Optional[int] = Field(default=None, ge=0)
    source_occurred_at: Optional[str] = Field(default=None, max_length=64)
    occurred_at: Optional[str] = Field(default=None, max_length=64)
    correlation_id: Optional[str] = Field(default=None, max_length=128)
    payload: Dict[str, Any] = Field(default_factory=dict)


class WorkerRunOnceBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    worker_id: str = Field(default="support-worker-1", min_length=1, max_length=64)
    lease_ttl_seconds: int = Field(default=60, ge=5, le=3600)
    limit: int = Field(default=50, ge=1, le=200)
    include_sla_recovery: bool = True


class ReconciliationTriggerBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    limit: int = Field(default=100, ge=1, le=500)
