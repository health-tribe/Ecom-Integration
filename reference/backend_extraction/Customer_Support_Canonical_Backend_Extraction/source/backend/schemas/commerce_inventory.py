"""Pydantic schemas for Phase 2A — Minimal Inventory Management."""
from __future__ import annotations

from typing import Literal, Optional

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

from schemas.commerce import _validate_optional_text

InventoryAdjustAction = Literal["RESTOCK", "ADJUSTMENT"]


class InventoryAdjustRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    delta: int = Field(ge=-1_000_000, le=1_000_000)
    action: InventoryAdjustAction = "RESTOCK"
    reason: Optional[str] = Field(default=None, max_length=500)
    expected_version: Optional[int] = Field(default=None, ge=1)

    @field_validator("reason")
    @classmethod
    def validate_reason(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "reason", max_len=500)

    @model_validator(mode="after")
    def validate_delta_for_action(self) -> "InventoryAdjustRequest":
        if self.delta == 0:
            raise ValueError("delta cannot be 0")
        if self.action == "RESTOCK" and self.delta < 0:
            raise ValueError("RESTOCK requires delta > 0")
        return self
