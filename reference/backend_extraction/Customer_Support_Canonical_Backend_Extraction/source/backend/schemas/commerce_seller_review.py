"""Pydantic v2 schemas for Phase O.5 — Admin Application Review & Verification."""
from __future__ import annotations

import re
from typing import Literal, Optional
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field, field_validator

from schemas.commerce import FulfilmentMode, InventoryAuthority
from services.commerce_field_validators import contains_nul

VerificationStatus = Literal[
    "PENDING",
    "VERIFIED",
    "REJECTED",
    "CORRECTION_REQUIRED",
    "NOT_APPLICABLE",
]
VerificationTargetType = Literal["FIELD", "DOCUMENT"]
_FIELD_PATH_RE = re.compile(r"^[a-z0-9_]{2,64}(\[[A-Za-z0-9_-]{1,64}\]\.[a-z0-9_]{2,64})?$")


def _clean_text(v: str, *, field_name: str) -> str:
    if contains_nul(v):
        raise ValueError(f"{field_name} must not contain NUL characters")
    cleaned = v.strip()
    if not cleaned:
        raise ValueError(f"{field_name} must not be blank")
    return cleaned


class AdminSensitiveRevealRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    field_path: str = Field(..., min_length=2, max_length=140)
    reason: str = Field(..., min_length=5, max_length=500)

    @field_validator("field_path")
    @classmethod
    def check_field_path(cls, v: str) -> str:
        cleaned = v.strip()
        if not _FIELD_PATH_RE.match(cleaned):
            raise ValueError("Invalid field_path format")
        return cleaned

    @field_validator("reason")
    @classmethod
    def check_reason(cls, v: str) -> str:
        return _clean_text(v, field_name="reason")


class AdminVerificationUpdateRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    target_type: VerificationTargetType
    field_path: str = Field(..., min_length=2, max_length=140)
    document_id: Optional[UUID] = None
    status: VerificationStatus
    notes: Optional[str] = Field(default=None, max_length=1000)
    expected_version: Optional[int] = Field(default=None, ge=1)

    @field_validator("field_path")
    @classmethod
    def check_field_path(cls, v: str) -> str:
        cleaned = v.strip()
        if not _FIELD_PATH_RE.match(cleaned):
            raise ValueError("Invalid field_path format")
        return cleaned

    @field_validator("notes")
    @classmethod
    def check_notes(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return None
        if contains_nul(v):
            raise ValueError("notes must not contain NUL characters")
        cleaned = v.strip()
        return cleaned or None


class AdminStartReviewRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version: int = Field(ge=1)


class AdminCorrectionItem(BaseModel):
    model_config = ConfigDict(extra="forbid")

    target_type: VerificationTargetType
    field_path: str = Field(..., min_length=2, max_length=140)
    notes: str = Field(..., min_length=3, max_length=500)

    @field_validator("field_path")
    @classmethod
    def check_field_path(cls, v: str) -> str:
        cleaned = v.strip()
        if not _FIELD_PATH_RE.match(cleaned):
            raise ValueError("Invalid field_path format")
        return cleaned

    @field_validator("notes")
    @classmethod
    def check_notes(cls, v: str) -> str:
        return _clean_text(v, field_name="notes")


class AdminRequestCorrectionsRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version: int = Field(ge=1)
    reason: str = Field(..., min_length=5, max_length=500)
    items: list[AdminCorrectionItem] = Field(default_factory=list, max_length=100)

    @field_validator("reason")
    @classmethod
    def check_reason(cls, v: str) -> str:
        return _clean_text(v, field_name="reason")


class AdminRejectApplicationRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version: int = Field(ge=1)
    reason: str = Field(..., min_length=5, max_length=500)

    @field_validator("reason")
    @classmethod
    def check_reason(cls, v: str) -> str:
        return _clean_text(v, field_name="reason")


class AdminApproveApplicationRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version: int = Field(ge=1)
    seller_code: Optional[str] = Field(default=None, min_length=3, max_length=64)
    display_name: Optional[str] = Field(default=None, min_length=2, max_length=160)
    default_inventory_authority: InventoryAuthority = "LOCAL"
    default_fulfilment_mode: FulfilmentMode = "PARTNER"
    notes: Optional[str] = Field(default=None, max_length=500)

    @field_validator("seller_code")
    @classmethod
    def check_seller_code(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return None
        cleaned = _clean_text(v, field_name="seller_code").upper()
        if not re.match(r"^[A-Z0-9][A-Z0-9_-]{2,63}$", cleaned):
            raise ValueError("seller_code must be 3-64 uppercase alphanumeric, '_' or '-' characters")
        return cleaned

    @field_validator("display_name")
    @classmethod
    def check_display_name(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return None
        return _clean_text(v, field_name="display_name")

    @field_validator("notes")
    @classmethod
    def check_notes(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return None
        if contains_nul(v):
            raise ValueError("notes must not contain NUL characters")
        return v.strip() or None
