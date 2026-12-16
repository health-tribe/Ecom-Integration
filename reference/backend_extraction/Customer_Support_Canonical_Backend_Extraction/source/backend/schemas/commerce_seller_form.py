"""Pydantic v2 schemas and configuration validation for Phase O.3A — Dynamic Seller Registration Form."""
from __future__ import annotations

import datetime
import math
import re
from typing import Any, Literal, Optional
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

from services.commerce_field_validators import (
    OPTION_FIELD_TYPES,
    RESTRICTED_DEFAULT_FIELD_TYPES,
    SERVER_MAX_FILE_SIZE_BYTES,
    TEXT_LIKE_FIELD_TYPES,
    UPLOAD_FIELD_TYPES,
    contains_nul,
    validate_allowed_mime_types,
    validate_option_labels,
    validate_rule_ast,
    validate_safe_regex,
)

_CODE_RE = re.compile(r"^[a-z0-9_]{2,64}$")
_OPTION_CODE_RE = re.compile(r"^[A-Za-z0-9_.-]{1,64}$")

SellerFormFieldType = Literal[
    "TEXT",
    "TEXTAREA",
    "NUMBER",
    "BOOLEAN",
    "DROPDOWN",
    "MULTI_SELECT",
    "EMAIL",
    "PHONE",
    "URL",
    "DATE",
    "CHECKBOX",
    "DOCUMENT",
    "IMAGE",
    "SECURE_TEXT",
    "REPEATABLE_GROUP",
]
SellerFormRequirementMode = Literal["MANDATORY", "OPTIONAL", "CONDITIONAL"]
SellerFormSensitivity = Literal["BUSINESS", "PERSONAL", "RESTRICTED"]
SellerFormStatus = Literal["DRAFT", "PUBLISHED", "ARCHIVED"]
SellerFormAuditEntityType = Literal["FORM_VERSION", "SECTION", "FIELD"]

_ALLOWED_VALIDATION_RULE_KEYS: dict[str, set[str]] = {
    "TEXT": {"is_transient", "match_field_code"},
    "TEXTAREA": set(),
    "NUMBER": {"integer_only"},
    "BOOLEAN": set(),
    "DROPDOWN": set(),
    "MULTI_SELECT": {"min_select", "max_select"},
    "EMAIL": set(),
    "PHONE": set(),
    "URL": set(),
    "DATE": {"date_not_future", "date_not_past"},
    "CHECKBOX": {"must_be_true"},
    "DOCUMENT": set(),
    "IMAGE": set(),
    "SECURE_TEXT": {"is_transient", "match_field_code"},
    "REPEATABLE_GROUP": {"min_items", "max_items"},
}


def _clean_text(value: str, field_name: str, *, max_len: int) -> str:
    if "\x00" in value:
        raise ValueError(f"{field_name} contains invalid NUL character")
    cleaned = value.strip()
    if not cleaned:
        raise ValueError(f"{field_name} cannot be blank")
    if len(cleaned) > max_len:
        raise ValueError(f"{field_name} exceeds maximum length of {max_len}")
    return cleaned


def _clean_optional_text(value: Optional[str], field_name: str, *, max_len: int) -> Optional[str]:
    if value is None:
        return None
    if "\x00" in value:
        raise ValueError(f"{field_name} contains invalid NUL character")
    cleaned = value.strip()
    if not cleaned:
        return None
    if len(cleaned) > max_len:
        raise ValueError(f"{field_name} exceeds maximum length of {max_len}")
    return cleaned


def _validate_code(value: str, field_name: str) -> str:
    cleaned = value.strip().lower()
    if not _CODE_RE.match(cleaned):
        raise ValueError(f"{field_name} must match ^[a-z0-9_]{{2,64}}$")
    return cleaned


class SellerFormOptionItem(BaseModel):
    model_config = ConfigDict(extra="forbid")

    code: str = Field(min_length=1, max_length=64)
    label: str = Field(min_length=1, max_length=120)
    display_order: int = Field(default=0, ge=0, le=100_000)
    is_enabled: bool = True

    @field_validator("code")
    @classmethod
    def check_code(cls, v: str) -> str:
        cleaned = v.strip()
        if not _OPTION_CODE_RE.match(cleaned):
            raise ValueError("Option code must match ^[A-Za-z0-9_.-]{1,64}$")
        return cleaned

    @field_validator("label")
    @classmethod
    def check_label(cls, v: str) -> str:
        return _clean_text(v, "option.label", max_len=120)


def validate_field_options(field_type: str, options: list[dict[str, Any]]) -> list[dict[str, Any]]:
    if field_type not in OPTION_FIELD_TYPES:
        if options:
            raise ValueError(f"options_json is only supported for DROPDOWN and MULTI_SELECT, not {field_type}")
        return []
    if not options:
        raise ValueError(f"{field_type} requires at least one option in options_json")

    parsed = [SellerFormOptionItem.model_validate(item) for item in options]
    # Reuse Phase 1B label deduplication/normalization
    validate_option_labels([item.label for item in parsed], max_len=120)

    seen_codes: set[str] = set()
    enabled_count = 0
    out: list[dict[str, Any]] = []
    for item in parsed:
        low_code = item.code.lower()
        if low_code in seen_codes:
            raise ValueError(f"Duplicate option code in options_json: {item.code}")
        seen_codes.add(low_code)
        if item.is_enabled:
            enabled_count += 1
        out.append(item.model_dump())

    if enabled_count == 0:
        raise ValueError(f"{field_type} must have at least one enabled option")
    return out


def validate_validation_rules_json(
    field_type: str,
    field_code: str,
    rules: dict[str, Any],
) -> dict[str, Any]:
    if not isinstance(rules, dict):
        raise ValueError("validation_rules_json must be a JSON object")
    if contains_nul(rules):
        raise ValueError("validation_rules_json must not contain NUL characters")

    allowed = _ALLOWED_VALIDATION_RULE_KEYS[field_type]
    unknown = set(rules.keys()) - allowed
    if unknown:
        raise ValueError(f"Unsupported validation_rules_json keys for {field_type}: {sorted(unknown)}")

    cleaned = dict(rules)

    if field_type == "REPEATABLE_GROUP":
        if "min_items" not in cleaned or "max_items" not in cleaned:
            raise ValueError("REPEATABLE_GROUP requires explicit 'min_items' and 'max_items' bounds in validation_rules_json")
        min_i, max_i = cleaned["min_items"], cleaned["max_items"]
        if type(min_i) is not int or type(max_i) is not int:
            raise ValueError("REPEATABLE_GROUP 'min_items' and 'max_items' must be integers")
        if min_i < 0 or max_i < 1 or max_i > 100 or min_i > max_i:
            raise ValueError("REPEATABLE_GROUP bounds must satisfy 0 <= min_items <= max_items <= 100 and max_items >= 1")

    if field_type == "NUMBER" and "integer_only" in cleaned:
        if type(cleaned["integer_only"]) is not bool:
            raise ValueError("validation_rules_json.integer_only must be a boolean")

    if field_type == "MULTI_SELECT":
        min_s = cleaned.get("min_select")
        max_s = cleaned.get("max_select")
        if min_s is not None and (type(min_s) is not int or min_s < 0):
            raise ValueError("validation_rules_json.min_select must be a non-negative integer")
        if max_s is not None and (type(max_s) is not int or max_s < 1):
            raise ValueError("validation_rules_json.max_select must be a positive integer")
        if min_s is not None and max_s is not None and min_s > max_s:
            raise ValueError("validation_rules_json.min_select must be <= max_select")

    if field_type == "CHECKBOX" and "must_be_true" in cleaned:
        if type(cleaned["must_be_true"]) is not bool:
            raise ValueError("validation_rules_json.must_be_true must be a boolean")

    if field_type == "DATE":
        for k in ("date_not_future", "date_not_past"):
            if k in cleaned and type(cleaned[k]) is not bool:
                raise ValueError(f"validation_rules_json.{k} must be a boolean")

    if field_type in ("TEXT", "SECURE_TEXT"):
        if "is_transient" in cleaned and type(cleaned["is_transient"]) is not bool:
            raise ValueError("validation_rules_json.is_transient must be a boolean")
        if "match_field_code" in cleaned:
            target = cleaned["match_field_code"]
            if not isinstance(target, str) or not _CODE_RE.match(target.strip().lower()):
                raise ValueError("validation_rules_json.match_field_code must be a valid field code")
            target_norm = target.strip().lower()
            if target_norm == field_code.lower():
                raise ValueError("validation_rules_json.match_field_code cannot reference the field itself")
            cleaned["match_field_code"] = target_norm

    return cleaned


def validate_complete_field_config(config: dict[str, Any]) -> dict[str, Any]:
    """Validate the full merged configuration of a seller registration field."""
    ftype = config["field_type"]
    code = _validate_code(config["field_code"], "field_code")
    config["field_code"] = code
    config["field_label"] = _clean_text(config["field_label"], "field_label", max_len=160)
    config["help_text"] = _clean_optional_text(config.get("help_text"), "help_text", max_len=1000)
    config["placeholder"] = _clean_optional_text(config.get("placeholder"), "placeholder", max_len=160)
    config["verification_instructions"] = _clean_optional_text(
        config.get("verification_instructions"), "verification_instructions", max_len=2000
    )

    if config.get("parent_field_id") is not None and ftype == "REPEATABLE_GROUP":
        raise ValueError("Nested REPEATABLE_GROUP fields are not supported (single-level groups only)")

    # Requirement mode & conditional rules
    req_mode = config["requirement_mode"]
    req_rule = config.get("required_rule_json")
    vis_rule = config.get("visibility_rule_json")
    if req_mode == "CONDITIONAL":
        if req_rule is None:
            raise ValueError("CONDITIONAL requirement_mode requires required_rule_json")
        config["required_rule_json"] = validate_rule_ast(req_rule, forbid_self_field_code=code)
    else:
        if req_rule is not None:
            raise ValueError(f"required_rule_json must be null when requirement_mode is {req_mode}")
        config["required_rule_json"] = None

    if vis_rule is not None:
        config["visibility_rule_json"] = validate_rule_ast(vis_rule, forbid_self_field_code=code)

    # Options
    config["options_json"] = validate_field_options(ftype, list(config.get("options_json") or []))

    # Text lengths & regex
    min_len = config.get("min_length")
    max_len = config.get("max_length")
    if min_len is not None or max_len is not None:
        if ftype not in TEXT_LIKE_FIELD_TYPES:
            raise ValueError(f"min_length/max_length are not supported for {ftype}")
        if min_len is not None and min_len < 0:
            raise ValueError("min_length must be >= 0")
        if max_len is not None and max_len < 1:
            raise ValueError("max_length must be >= 1")
        if min_len is not None and max_len is not None and min_len > max_len:
            raise ValueError("min_length must be <= max_length")

    regex_pattern = config.get("regex_pattern")
    if regex_pattern is not None:
        if ftype not in TEXT_LIKE_FIELD_TYPES:
            raise ValueError(f"regex_pattern is not supported for {ftype}")
        config["regex_pattern"] = validate_safe_regex(regex_pattern)

    # Numeric bounds
    min_val = config.get("min_value")
    max_val = config.get("max_value")
    if min_val is not None or max_val is not None:
        if ftype != "NUMBER":
            raise ValueError(f"min_value/max_value are only supported for NUMBER, not {ftype}")
        for name, val in (("min_value", min_val), ("max_value", max_val)):
            if val is not None and (isinstance(val, bool) or not math.isfinite(float(val))):
                raise ValueError(f"{name} must be a finite number")
        if min_val is not None and max_val is not None and float(min_val) > float(max_val):
            raise ValueError("min_value must be <= max_value")

    # Upload constraints
    config["allowed_mime_types"] = validate_allowed_mime_types(
        ftype, list(config.get("allowed_mime_types") or [])
    )
    max_size = config.get("max_file_size_bytes")
    req_expiry = bool(config.get("requires_expiry_date", False))
    if ftype in UPLOAD_FIELD_TYPES:
        if max_size is None or isinstance(max_size, bool) or max_size <= 0:
            raise ValueError(f"{ftype} requires a positive max_file_size_bytes")
        if max_size > SERVER_MAX_FILE_SIZE_BYTES:
            raise ValueError(
                f"max_file_size_bytes cannot exceed server security limit of {SERVER_MAX_FILE_SIZE_BYTES} bytes"
            )
    else:
        if max_size is not None:
            raise ValueError(f"max_file_size_bytes is only supported for DOCUMENT and IMAGE, not {ftype}")
        if req_expiry:
            raise ValueError(f"requires_expiry_date is only supported for DOCUMENT and IMAGE, not {ftype}")

    # Validation rules JSON
    config["validation_rules_json"] = validate_validation_rules_json(
        ftype, code, dict(config.get("validation_rules_json") or {})
    )
    if ftype == "REPEATABLE_GROUP":
        min_items = int(config["validation_rules_json"]["min_items"])
        if (req_mode in ("MANDATORY", "CONDITIONAL") or bool(config.get("system_protected", False))) and min_items < 1:
            raise ValueError(
                "REPEATABLE_GROUP requires min_items >= 1 when requirement_mode is MANDATORY/CONDITIONAL or system_protected is true"
            )

    # Sensitivity & system protection
    sensitivity = config.get("sensitivity")
    if sensitivity is None:
        sensitivity = "RESTRICTED" if ftype in RESTRICTED_DEFAULT_FIELD_TYPES else "BUSINESS"
    if ftype in RESTRICTED_DEFAULT_FIELD_TYPES and sensitivity != "RESTRICTED":
        raise ValueError(f"{ftype} fields must use RESTRICTED sensitivity classification")
    config["sensitivity"] = sensitivity

    if bool(config.get("system_protected", False)):
        if not bool(config.get("is_enabled", True)):
            raise ValueError("system_protected fields cannot be disabled (is_enabled must be true)")
        if (
            req_mode == "MANDATORY"
            and config.get("parent_field_id") is None
            and config.get("visibility_rule_json") is not None
        ):
            raise ValueError("Top-level system_protected MANDATORY fields cannot define visibility_rule_json")

    return config


# ---------------------------------------------------------------------------
# Draft Form Version Schemas
# ---------------------------------------------------------------------------

class SellerFormDraftCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    form_code: str = Field(default="seller_registration", min_length=2, max_length=64)
    title: str = Field(min_length=1, max_length=160)
    description: Optional[str] = Field(default=None, max_length=2000)
    clone_from_version_id: Optional[UUID] = None
    reason: Optional[str] = Field(default=None, max_length=500)

    @field_validator("form_code")
    @classmethod
    def check_form_code(cls, v: str) -> str:
        return _validate_code(v, "form_code")

    @field_validator("title")
    @classmethod
    def check_title(cls, v: str) -> str:
        return _clean_text(v, "title", max_len=160)

    @field_validator("description")
    @classmethod
    def check_description(cls, v: Optional[str]) -> Optional[str]:
        return _clean_optional_text(v, "description", max_len=2000)

    @field_validator("reason")
    @classmethod
    def check_reason(cls, v: Optional[str]) -> Optional[str]:
        return _clean_optional_text(v, "reason", max_len=500)


class SellerFormDraftUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version_lock: int = Field(ge=1)
    title: Optional[str] = Field(default=None, min_length=1, max_length=160)
    description: Optional[str] = Field(default=None, max_length=2000)
    reason: Optional[str] = Field(default=None, max_length=500)

    @model_validator(mode="after")
    def reject_explicit_null_non_nullable(self) -> "SellerFormDraftUpdate":
        if "title" in self.model_fields_set and self.title is None:
            raise ValueError("title cannot be null")
        return self

    @field_validator("title")
    @classmethod
    def check_title(cls, v: Optional[str]) -> Optional[str]:
        return None if v is None else _clean_text(v, "title", max_len=160)

    @field_validator("description")
    @classmethod
    def check_description(cls, v: Optional[str]) -> Optional[str]:
        return _clean_optional_text(v, "description", max_len=2000)

    @field_validator("reason")
    @classmethod
    def check_reason(cls, v: Optional[str]) -> Optional[str]:
        return _clean_optional_text(v, "reason", max_len=500)


# ---------------------------------------------------------------------------
# Draft Section Schemas
# ---------------------------------------------------------------------------

class SellerFormSectionCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version_lock: int = Field(ge=1)
    section_code: str = Field(min_length=2, max_length=64)
    title: str = Field(min_length=1, max_length=120)
    description: Optional[str] = Field(default=None, max_length=2000)
    display_order: int = Field(default=0, ge=0, le=100_000)
    is_enabled: bool = True
    visibility_rule_json: Optional[dict[str, Any]] = None
    reason: Optional[str] = Field(default=None, max_length=500)

    @field_validator("section_code")
    @classmethod
    def check_section_code(cls, v: str) -> str:
        return _validate_code(v, "section_code")

    @field_validator("title")
    @classmethod
    def check_title(cls, v: str) -> str:
        return _clean_text(v, "title", max_len=120)

    @field_validator("description")
    @classmethod
    def check_description(cls, v: Optional[str]) -> Optional[str]:
        return _clean_optional_text(v, "description", max_len=2000)

    @field_validator("visibility_rule_json")
    @classmethod
    def check_visibility_rule(cls, v: Optional[dict[str, Any]]) -> Optional[dict[str, Any]]:
        return None if v is None else validate_rule_ast(v)

    @field_validator("reason")
    @classmethod
    def check_reason(cls, v: Optional[str]) -> Optional[str]:
        return _clean_optional_text(v, "reason", max_len=500)


class SellerFormSectionUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version_lock: int = Field(ge=1)
    section_code: Optional[str] = Field(default=None, min_length=2, max_length=64)
    title: Optional[str] = Field(default=None, min_length=1, max_length=120)
    description: Optional[str] = Field(default=None, max_length=2000)
    display_order: Optional[int] = Field(default=None, ge=0, le=100_000)
    is_enabled: Optional[bool] = None
    visibility_rule_json: Optional[dict[str, Any]] = None
    reason: Optional[str] = Field(default=None, max_length=500)

    @model_validator(mode="after")
    def reject_explicit_null_non_nullable(self) -> "SellerFormSectionUpdate":
        for key in ("section_code", "title", "display_order", "is_enabled"):
            if key in self.model_fields_set and getattr(self, key) is None:
                raise ValueError(f"{key} cannot be null")
        return self

    @field_validator("section_code")
    @classmethod
    def check_section_code(cls, v: Optional[str]) -> Optional[str]:
        return None if v is None else _validate_code(v, "section_code")

    @field_validator("title")
    @classmethod
    def check_title(cls, v: Optional[str]) -> Optional[str]:
        return None if v is None else _clean_text(v, "title", max_len=120)

    @field_validator("description")
    @classmethod
    def check_description(cls, v: Optional[str]) -> Optional[str]:
        return _clean_optional_text(v, "description", max_len=2000)

    @field_validator("visibility_rule_json")
    @classmethod
    def check_visibility_rule(cls, v: Optional[dict[str, Any]]) -> Optional[dict[str, Any]]:
        return None if v is None else validate_rule_ast(v)

    @field_validator("reason")
    @classmethod
    def check_reason(cls, v: Optional[str]) -> Optional[str]:
        return _clean_optional_text(v, "reason", max_len=500)


class SellerFormSectionReorderRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version_lock: int = Field(ge=1)
    section_ids: list[UUID] = Field(min_length=1, max_length=200)
    reason: Optional[str] = Field(default=None, max_length=500)

    @field_validator("section_ids")
    @classmethod
    def check_unique_ids(cls, v: list[UUID]) -> list[UUID]:
        if len(set(v)) != len(v):
            raise ValueError("section_ids must not contain duplicates")
        return v

    @field_validator("reason")
    @classmethod
    def check_reason(cls, v: Optional[str]) -> Optional[str]:
        return _clean_optional_text(v, "reason", max_len=500)


# ---------------------------------------------------------------------------
# Draft Field Schemas
# ---------------------------------------------------------------------------

class SellerFormFieldCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version_lock: int = Field(ge=1)
    section_id: UUID
    parent_field_id: Optional[UUID] = None
    field_code: str = Field(min_length=2, max_length=64)
    field_label: str = Field(min_length=1, max_length=160)
    field_type: SellerFormFieldType
    requirement_mode: SellerFormRequirementMode = "OPTIONAL"
    required_rule_json: Optional[dict[str, Any]] = None
    visibility_rule_json: Optional[dict[str, Any]] = None
    is_enabled: bool = True
    display_order: int = Field(default=0, ge=0, le=100_000)
    help_text: Optional[str] = Field(default=None, max_length=1000)
    placeholder: Optional[str] = Field(default=None, max_length=160)
    options_json: list[SellerFormOptionItem] = Field(default_factory=list)
    min_length: Optional[int] = Field(default=None, ge=0, le=100_000)
    max_length: Optional[int] = Field(default=None, ge=1, le=100_000)
    min_value: Optional[float] = None
    max_value: Optional[float] = None
    regex_pattern: Optional[str] = Field(default=None, max_length=256)
    validation_rules_json: dict[str, Any] = Field(default_factory=dict)
    allowed_mime_types: list[str] = Field(default_factory=list)
    max_file_size_bytes: Optional[int] = Field(default=None, ge=1, le=SERVER_MAX_FILE_SIZE_BYTES)
    requires_expiry_date: bool = False
    requires_manual_verification: bool = False
    verification_instructions: Optional[str] = Field(default=None, max_length=2000)
    sensitivity: Optional[SellerFormSensitivity] = None
    system_protected: bool = False
    reason: Optional[str] = Field(default=None, max_length=500)

    @field_validator("reason")
    @classmethod
    def check_reason(cls, v: Optional[str]) -> Optional[str]:
        return _clean_optional_text(v, "reason", max_len=500)

    @model_validator(mode="after")
    def validate_shape(self) -> "SellerFormFieldCreate":
        payload = self.model_dump()
        payload["options_json"] = [o.model_dump() for o in self.options_json]
        validated = validate_complete_field_config(payload)
        self.field_code = validated["field_code"]
        self.field_label = validated["field_label"]
        self.help_text = validated["help_text"]
        self.placeholder = validated["placeholder"]
        self.verification_instructions = validated["verification_instructions"]
        self.required_rule_json = validated["required_rule_json"]
        self.visibility_rule_json = validated["visibility_rule_json"]
        self.options_json = [SellerFormOptionItem.model_validate(o) for o in validated["options_json"]]
        self.allowed_mime_types = validated["allowed_mime_types"]
        self.validation_rules_json = validated["validation_rules_json"]
        self.sensitivity = validated["sensitivity"]
        return self


_FIELD_NON_NULLABLE_PATCH_KEYS: frozenset[str] = frozenset(
    {
        "section_id",
        "field_code",
        "field_label",
        "field_type",
        "requirement_mode",
        "is_enabled",
        "display_order",
        "options_json",
        "validation_rules_json",
        "allowed_mime_types",
        "requires_expiry_date",
        "requires_manual_verification",
        "sensitivity",
        "system_protected",
    }
)


class SellerFormFieldUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version_lock: int = Field(ge=1)
    section_id: Optional[UUID] = None
    parent_field_id: Optional[UUID] = None
    field_code: Optional[str] = Field(default=None, min_length=2, max_length=64)
    field_label: Optional[str] = Field(default=None, min_length=1, max_length=160)
    field_type: Optional[SellerFormFieldType] = None
    requirement_mode: Optional[SellerFormRequirementMode] = None
    required_rule_json: Optional[dict[str, Any]] = None
    visibility_rule_json: Optional[dict[str, Any]] = None
    is_enabled: Optional[bool] = None
    display_order: Optional[int] = Field(default=None, ge=0, le=100_000)
    help_text: Optional[str] = Field(default=None, max_length=1000)
    placeholder: Optional[str] = Field(default=None, max_length=160)
    options_json: Optional[list[SellerFormOptionItem]] = None
    min_length: Optional[int] = Field(default=None, ge=0, le=100_000)
    max_length: Optional[int] = Field(default=None, ge=1, le=100_000)
    min_value: Optional[float] = None
    max_value: Optional[float] = None
    regex_pattern: Optional[str] = Field(default=None, max_length=256)
    validation_rules_json: Optional[dict[str, Any]] = None
    allowed_mime_types: Optional[list[str]] = None
    max_file_size_bytes: Optional[int] = Field(default=None, ge=1, le=SERVER_MAX_FILE_SIZE_BYTES)
    requires_expiry_date: Optional[bool] = None
    requires_manual_verification: Optional[bool] = None
    verification_instructions: Optional[str] = Field(default=None, max_length=2000)
    sensitivity: Optional[SellerFormSensitivity] = None
    system_protected: Optional[bool] = None
    reason: Optional[str] = Field(default=None, max_length=500)

    @model_validator(mode="after")
    def reject_explicit_null_non_nullable(self) -> "SellerFormFieldUpdate":
        for key in _FIELD_NON_NULLABLE_PATCH_KEYS:
            if key in self.model_fields_set and getattr(self, key) is None:
                raise ValueError(f"{key} cannot be null")
        return self

    @field_validator("field_code")
    @classmethod
    def check_field_code(cls, v: Optional[str]) -> Optional[str]:
        return None if v is None else _validate_code(v, "field_code")

    @field_validator("field_label")
    @classmethod
    def check_field_label(cls, v: Optional[str]) -> Optional[str]:
        return None if v is None else _clean_text(v, "field_label", max_len=160)

    @field_validator("reason")
    @classmethod
    def check_reason(cls, v: Optional[str]) -> Optional[str]:
        return _clean_optional_text(v, "reason", max_len=500)


class SellerFormFieldReorderRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version_lock: int = Field(ge=1)
    parent_field_id: Optional[UUID] = None
    field_ids: list[UUID] = Field(min_length=1, max_length=500)
    reason: Optional[str] = Field(default=None, max_length=500)

    @field_validator("field_ids")
    @classmethod
    def check_unique_ids(cls, v: list[UUID]) -> list[UUID]:
        if len(set(v)) != len(v):
            raise ValueError("field_ids must not contain duplicates")
        return v

    @field_validator("reason")
    @classmethod
    def check_reason(cls, v: Optional[str]) -> Optional[str]:
        return _clean_optional_text(v, "reason", max_len=500)


# ---------------------------------------------------------------------------
# Phase O.3B Preview & Publication Schemas
# ---------------------------------------------------------------------------

class SellerFormPreviewRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    answers: dict[str, Any] = Field(default_factory=dict)
    as_of_date: Optional[str] = Field(default=None, max_length=10)

    @field_validator("answers")
    @classmethod
    def check_answers(cls, v: dict[str, Any]) -> dict[str, Any]:
        if contains_nul(v):
            raise ValueError("answers must not contain NUL characters")
        return v

    @field_validator("as_of_date")
    @classmethod
    def check_as_of_date(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return None
        cleaned = v.strip()
        try:
            datetime.date.fromisoformat(cleaned)
        except ValueError as exc:
            raise ValueError("as_of_date must be a valid ISO date (YYYY-MM-DD)") from exc
        return cleaned


class SellerFormPublishRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version_lock: int = Field(ge=1)
    reason: Optional[str] = Field(default=None, max_length=500)

    @field_validator("reason")
    @classmethod
    def check_reason(cls, v: Optional[str]) -> Optional[str]:
        return _clean_optional_text(v, "reason", max_len=500)
