"""Pydantic v2 schemas for Phase O.3C — Seller Registration Application Foundation."""
from __future__ import annotations

import re
from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator

from services.commerce_field_validators import contains_nul

_CODE_RE = re.compile(r"^[a-z0-9_]{2,64}$")

SellerApplicationStatus = Literal[
    "DRAFT",
    "SUBMITTED",
    "UNDER_REVIEW",
    "CHANGES_REQUESTED",
    "APPROVED",
    "REJECTED",
    "WITHDRAWN",
]


class SellerApplicationCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    form_code: str = Field(default="seller_registration", min_length=2, max_length=64)
    answers: dict[str, Any] = Field(default_factory=dict)

    @field_validator("form_code")
    @classmethod
    def check_form_code(cls, v: str) -> str:
        cleaned = v.strip().lower()
        if not _CODE_RE.match(cleaned):
            raise ValueError("form_code must match ^[a-z0-9_]{2,64}$")
        return cleaned

    @field_validator("answers")
    @classmethod
    def check_answers(cls, v: dict[str, Any]) -> dict[str, Any]:
        if contains_nul(v):
            raise ValueError("answers must not contain NUL characters")
        return v


class SellerApplicationDraftUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version: int = Field(ge=1)
    answers: dict[str, Any] = Field(default_factory=dict)

    @field_validator("answers")
    @classmethod
    def check_answers(cls, v: dict[str, Any]) -> dict[str, Any]:
        if contains_nul(v):
            raise ValueError("answers must not contain NUL characters")
        return v


class SellerApplicationSubmitRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version: int = Field(ge=1)
