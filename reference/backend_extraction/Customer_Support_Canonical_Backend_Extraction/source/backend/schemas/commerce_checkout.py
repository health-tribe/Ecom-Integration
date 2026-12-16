"""Pydantic schemas for Phase 2B — Cart & Checkout."""
from __future__ import annotations

from typing import Literal, Optional
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator


class CartItemUpsertRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    listing_id: UUID
    sku_id: UUID
    quantity: int = Field(gt=0, le=1000)
    use_gold_coins: Optional[bool] = None


class CartItemUpdateRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    quantity: Optional[int] = Field(default=None, gt=0, le=1000)
    use_gold_coins: Optional[bool] = None

    @model_validator(mode="after")
    def validate_at_least_one_field(self) -> "CartItemUpdateRequest":
        if self.quantity is None and self.use_gold_coins is None:
            raise ValueError("Provide at least one field to update: quantity or use_gold_coins")
        return self


class CartCouponApplyRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    code: str = Field(min_length=1, max_length=64)

    @field_validator("code")
    @classmethod
    def validate_code(cls, v: str) -> str:
        cleaned = v.strip()
        if not cleaned:
            raise ValueError("code cannot be empty")
        return cleaned


class CheckoutCreateRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    idempotency_key: str = Field(min_length=1, max_length=200)
    delivery_address_id: Optional[UUID] = None
    accepted_payable_paise: Optional[int] = Field(default=None, ge=0)
    accepted_quote_hash: Optional[str] = Field(default=None, min_length=1, max_length=128)
    use_coins: bool = False
    coin_type: Optional[Literal["GOLD", "SILVER"]] = None
    max_coins: Optional[int] = Field(default=None, gt=0)

    @field_validator("idempotency_key")
    @classmethod
    def validate_idempotency_key(cls, v: str) -> str:
        cleaned = v.strip()
        if not cleaned or len(cleaned) > 200:
            raise ValueError("idempotency_key must be 1-200 non-whitespace characters")
        return cleaned

    @field_validator("accepted_quote_hash")
    @classmethod
    def validate_accepted_quote_hash(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return None
        cleaned = v.strip()
        return cleaned or None

    @model_validator(mode="after")
    def validate_coin_preferences(self) -> "CheckoutCreateRequest":
        if not self.use_coins and (self.coin_type is not None or self.max_coins is not None):
            raise ValueError("coin_type and max_coins require use_coins=true")
        return self
