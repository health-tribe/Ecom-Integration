"""Pydantic schemas for PRD-042 Delivery Address Management."""
from __future__ import annotations

import re
from typing import Literal, Optional

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

_MOBILE_RE = re.compile(r"^[6-9][0-9]{9}$")
_PIN_RE = re.compile(r"^[1-9][0-9]{5}$")


class DeliveryAddressUpsertRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    full_name: str = Field(min_length=2, max_length=120)
    mobile: str
    address_line: Optional[str] = Field(default=None, max_length=300)
    house: str = Field(default="", max_length=160)
    street: str = Field(default="", max_length=160)
    landmark: str = Field(default="", max_length=160)
    locality: str = Field(default="", max_length=160)
    city: str = Field(min_length=2, max_length=100)
    state: str = Field(min_length=2, max_length=100)
    pin_code: str
    latitude: Optional[float] = Field(default=None, ge=-90.0, le=90.0)
    longitude: Optional[float] = Field(default=None, ge=-180.0, le=180.0)
    type: Literal["HOME", "OFFICE"] = "HOME"
    is_default: bool = False
    select: bool = False

    @field_validator("full_name", "city", "state", mode="before")
    @classmethod
    def _strip_required_text(cls, value: object) -> str:
        if not isinstance(value, str):
            raise ValueError("Must be a non-empty string")
        cleaned = re.sub(r"\s+", " ", value).strip()
        if len(cleaned) < 2:
            raise ValueError("Must be at least 2 characters")
        return cleaned

    @field_validator("house", "street", "landmark", "locality", mode="before")
    @classmethod
    def _strip_optional_text(cls, value: object) -> str:
        if value is None:
            return ""
        return re.sub(r"\s+", " ", str(value)).strip()

    @field_validator("mobile", mode="before")
    @classmethod
    def _normalize_mobile(cls, value: object) -> str:
        digits = re.sub(r"[^0-9]", "", str(value or ""))
        if len(digits) == 12 and digits.startswith("91"):
            digits = digits[2:]
        if not _MOBILE_RE.fullmatch(digits):
            raise ValueError("Enter a valid 10-digit Indian mobile number starting with 6-9")
        return digits

    @field_validator("pin_code", mode="before")
    @classmethod
    def _validate_pin(cls, value: object) -> str:
        cleaned = str(value or "").strip()
        if not _PIN_RE.fullmatch(cleaned):
            raise ValueError("Enter a valid 6-digit Indian PIN code")
        return cleaned

    @field_validator("type", mode="before")
    @classmethod
    def _normalize_type(cls, value: object) -> str:
        cleaned = str(value or "HOME").strip().upper()
        if cleaned not in ("HOME", "OFFICE"):
            raise ValueError("Address type must be HOME or OFFICE")
        return cleaned

    @model_validator(mode="after")
    def _finalize_address_line(self) -> "DeliveryAddressUpsertRequest":
        raw_line = re.sub(r"\s+", " ", (self.address_line or "")).strip()
        if not raw_line:
            raw_line = ", ".join(p for p in (self.house, self.street) if p)
        if len(raw_line) < 3:
            raise ValueError("Address must be at least 3 characters")
        self.address_line = raw_line[:300]
        if not self.locality and self.street:
            self.locality = self.street
        return self
