"""Pydantic contracts, verified Phase 1/2 field registry, and structural rule validation."""
from __future__ import annotations

from typing import Any, Literal, Optional
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

from schemas.onboarding import OPTIONS as ONBOARDING_OPTIONS

ContentType = Literal["PROFILE", "STORY", "CHALLENGE"]
SelectionMode = Literal["MANUAL", "AUTOMATIC", "HYBRID"]
ItemAction = Literal["INCLUDE", "EXCLUDE", "PIN"]

MAX_RULE_DEPTH = 2
MAX_RULE_CONDITIONS = 20
DISCOVERY_RUNTIME_READY = True

_ACTIVITY_SOURCE_TYPES = (
    "WORKOUT_SESSION",
    "NUTRITION_DIARY",
    "STORY",
    "USER_VITAL",
    "STEP_COUNT",
    "RUNNING_DISTANCE",
    "MANUAL",
    "EXTERNAL",
)

REGISTRY: dict[str, Any] = {
    "content_types": ["PROFILE", "STORY", "CHALLENGE"],
    "selection_modes": ["MANUAL", "AUTOMATIC", "HYBRID"],
    "item_actions": ["INCLUDE", "EXCLUDE", "PIN"],
    "max_rule_depth": MAX_RULE_DEPTH,
    "max_conditions": MAX_RULE_CONDITIONS,
    "runtime_ready": DISCOVERY_RUNTIME_READY,
    "activation_blocked_reason": (
        "Discovery runtime and user-facing APIs are not ready yet."
        if not DISCOVERY_RUNTIME_READY
        else None
    ),
    "fields_by_content_type": {
        "PROFILE": {
            "has_active_story": {"type": "boolean", "operators": ["eq"], "values": None},
            "viewer_interest_overlap": {"type": "boolean", "operators": ["eq"], "values": None},
            "fitness_goal": {
                "type": "enum",
                "operators": ["eq", "neq", "in", "not_in"],
                "values": list(ONBOARDING_OPTIONS["fit_goal"]),
            },
            "food_pref": {
                "type": "enum",
                "operators": ["eq", "neq", "in", "not_in"],
                "values": list(ONBOARDING_OPTIONS["food_pref"]),
            },
            "wo_pref": {
                "type": "enum_array",
                "operators": ["contains_any", "contains_all", "not_contains_any"],
                "values": list(ONBOARDING_OPTIONS["wo_pref"]),
            },
            "wo_freq": {
                "type": "enum",
                "operators": ["eq", "neq", "in", "not_in"],
                "values": list(ONBOARDING_OPTIONS["wo_freq"]),
            },
            "join_goals": {
                "type": "enum_array",
                "operators": ["contains_any", "contains_all", "not_contains_any"],
                "values": list(ONBOARDING_OPTIONS["join_goals"]),
            },
        },
        "STORY": {
            "audience": {"type": "enum", "operators": ["eq", "in"], "values": ["discover", "challenges"]},
            "created_at": {"type": "datetime_window", "operators": ["within_hours"], "values": {"min": 1, "max": 2160}},
            "likes_count": {"type": "integer", "operators": ["eq", "neq", "gt", "gte", "lt", "lte", "between"], "values": {"min": 0}},
            "fire_count": {"type": "integer", "operators": ["eq", "neq", "gt", "gte", "lt", "lte", "between"], "values": {"min": 0}},
            "comments_count": {"type": "integer", "operators": ["eq", "neq", "gt", "gte", "lt", "lte", "between"], "values": {"min": 0}},
        },
        "CHALLENGE": {
            "duration_days": {"type": "integer", "operators": ["eq", "neq", "gt", "gte", "lt", "lte", "between"], "values": {"min": 1, "max": 365}},
            "completion_mode": {"type": "enum", "operators": ["eq", "neq", "in"], "values": ["STREAK", "TOTAL_DAYS"]},
            "activity_source_type": {
                "type": "enum_array",
                "operators": ["contains_any", "contains_all", "not_contains_any"],
                "values": list(_ACTIVITY_SOURCE_TYPES),
            },
            "template_intensity": {"type": "enum", "operators": ["eq", "neq", "in", "not_in"], "values": ["LOW", "MEDIUM", "HIGH"]},
            "is_reward_enabled": {"type": "boolean", "operators": ["eq"], "values": None},
            "joined_count": {"type": "integer", "operators": ["eq", "neq", "gt", "gte", "lt", "lte", "between"], "values": {"min": 0}},
        },
    },
    "sort_fields_by_content_type": {
        "PROFILE": ["interest_match", "followers_count", "created_at"],
        "STORY": ["trending_engagement", "created_at", "likes_count", "fire_count", "comments_count"],
        "CHALLENGE": ["published_at", "joined_count", "duration_days", "created_at"],
    },
}


def _contains_nul(value: Any) -> bool:
    if isinstance(value, str):
        return "\x00" in value
    if isinstance(value, dict):
        return any(_contains_nul(k) or _contains_nul(v) for k, v in value.items())
    if isinstance(value, list):
        return any(_contains_nul(item) for item in value)
    return False


def _validate_leaf(leaf: dict[str, Any], fields: dict[str, dict[str, Any]]) -> None:
    if set(leaf) != {"field", "op", "value"}:
        raise ValueError("Rule condition must contain only field, op, and value")
    field_name, op, val = leaf["field"], leaf["op"], leaf["value"]
    spec = fields.get(field_name)
    if spec is None:
        raise ValueError(f"Unsupported rule field: {field_name}")
    if op not in spec["operators"]:
        raise ValueError(f"Unsupported operator '{op}' for field '{field_name}'")

    ftype = spec["type"]
    bounds = spec["values"]

    if ftype == "boolean":
        if type(val) is not bool:
            raise ValueError(f"Field '{field_name}' requires a boolean value")
    elif ftype == "enum":
        allowed = set(bounds)
        if op in ("eq", "neq"):
            if not isinstance(val, str) or val not in allowed:
                raise ValueError(f"Invalid enum value for '{field_name}'")
        else:
            if not isinstance(val, list) or not val or not all(isinstance(x, str) and x in allowed for x in val):
                raise ValueError(f"Field '{field_name}' operator '{op}' requires a non-empty list of allowed values")
    elif ftype == "enum_array":
        allowed = set(bounds)
        if not isinstance(val, list) or not val or not all(isinstance(x, str) and x in allowed for x in val):
            raise ValueError(f"Field '{field_name}' requires a non-empty list of allowed values")
    elif ftype in ("integer", "datetime_window"):
        min_v = bounds.get("min", 0)
        max_v = bounds.get("max")

        def _check_int(num: Any) -> int:
            if type(num) is not int or num < min_v or (max_v is not None and num > max_v):
                raise ValueError(f"Invalid integer value for '{field_name}'")
            return num

        if op == "between":
            if not isinstance(val, list) or len(val) != 2:
                raise ValueError(f"Operator 'between' for '{field_name}' requires [min, max]")
            lo, hi = _check_int(val[0]), _check_int(val[1])
            if lo > hi:
                raise ValueError(f"'between' lower bound exceeds upper bound for '{field_name}'")
        else:
            _check_int(val)


def validate_rules_json(rules_json: dict[str, Any], content_type: str, selection_mode: str) -> dict[str, Any]:
    if _contains_nul(rules_json):
        raise ValueError("NUL characters are not allowed in rules_json")
    if selection_mode == "MANUAL":
        if rules_json:
            raise ValueError("MANUAL selection_mode requires rules_json to be {}")
        return {}
    if not rules_json:
        return {}

    fields = REGISTRY["fields_by_content_type"][content_type]
    leaf_count = 0

    def _walk(node: Any, depth: int) -> None:
        nonlocal leaf_count
        if not isinstance(node, dict):
            raise ValueError("Rule node must be a JSON object")
        if "conditions" in node:
            if depth > MAX_RULE_DEPTH:
                raise ValueError(f"Rule nesting exceeds max_rule_depth={MAX_RULE_DEPTH}")
            if set(node) - {"match", "conditions"}:
                raise ValueError("Rule group supports only 'match' and 'conditions'")
            if node.get("match") not in ("ALL", "ANY"):
                raise ValueError("Rule group 'match' must be ALL or ANY")
            conds = node.get("conditions")
            if not isinstance(conds, list) or not conds:
                raise ValueError("Rule group 'conditions' must be a non-empty list")
            for child in conds:
                _walk(child, depth + 1)
            return
        leaf_count += 1
        if leaf_count > MAX_RULE_CONDITIONS:
            raise ValueError(f"Rule conditions exceed max_conditions={MAX_RULE_CONDITIONS}")
        _validate_leaf(node, fields)

    _walk(rules_json, 1)
    return rules_json


def validate_sort_config(sort_config: dict[str, Any], content_type: str) -> dict[str, Any]:
    if _contains_nul(sort_config):
        raise ValueError("NUL characters are not allowed in sort_config")
    if not sort_config:
        return {}
    allowed_fields = set(REGISTRY["sort_fields_by_content_type"][content_type])
    unsupported_keys = set(sort_config) - {"field", "direction", "window_hours"}
    if unsupported_keys:
        raise ValueError(f"Unsupported sort_config keys: {sorted(unsupported_keys)}")
    field = sort_config.get("field")
    if field not in allowed_fields:
        raise ValueError(f"Unsupported sort field '{field}' for {content_type}")
    direction = sort_config.get("direction", "DESC")
    if direction not in ("ASC", "DESC"):
        raise ValueError("sort_config.direction must be ASC or DESC")
    if "window_hours" in sort_config:
        if field != "trending_engagement":
            raise ValueError("window_hours is only valid for trending_engagement sort")
        wh = sort_config["window_hours"]
        if type(wh) is not int or not 1 <= wh <= 168:
            raise ValueError("window_hours must be an integer between 1 and 168")
    return sort_config


class DiscoveryFilterCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    name: str = Field(min_length=1, max_length=80)
    description: Optional[str] = Field(default=None, max_length=500)
    content_type: ContentType
    selection_mode: SelectionMode
    rules_json: dict[str, Any] = Field(default_factory=dict)
    sort_config: dict[str, Any] = Field(default_factory=dict)
    display_order: int = Field(default=0, ge=0, le=100000)

    @field_validator("name")
    @classmethod
    def clean_name(cls, v: str) -> str:
        if _contains_nul(v):
            raise ValueError("NUL characters are not allowed")
        cleaned = v.strip()
        if not cleaned or len(cleaned) > 80:
            raise ValueError("name must be 1..80 non-blank characters")
        return cleaned

    @field_validator("description")
    @classmethod
    def clean_desc(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return None
        if _contains_nul(v):
            raise ValueError("NUL characters are not allowed")
        return v.strip() or None

    @model_validator(mode="after")
    def check_configs(self) -> "DiscoveryFilterCreate":
        validate_rules_json(self.rules_json, self.content_type, self.selection_mode)
        validate_sort_config(self.sort_config, self.content_type)
        return self


class DiscoveryFilterUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version: int = Field(ge=1)
    name: Optional[str] = Field(default=None, min_length=1, max_length=80)
    description: Optional[str] = Field(default=None, max_length=500)
    content_type: Optional[ContentType] = None
    selection_mode: Optional[SelectionMode] = None
    rules_json: Optional[dict[str, Any]] = None
    sort_config: Optional[dict[str, Any]] = None
    display_order: Optional[int] = Field(default=None, ge=0, le=100000)

    @field_validator("name")
    @classmethod
    def clean_name(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return None
        if _contains_nul(v):
            raise ValueError("NUL characters are not allowed")
        cleaned = v.strip()
        if not cleaned or len(cleaned) > 80:
            raise ValueError("name must be 1..80 non-blank characters")
        return cleaned

    @field_validator("description")
    @classmethod
    def clean_desc(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return None
        if _contains_nul(v):
            raise ValueError("NUL characters are not allowed")
        return v.strip() or None

    @model_validator(mode="after")
    def require_at_least_one_change(self) -> "DiscoveryFilterUpdate":
        if not (self.model_fields_set - {"expected_version"}):
            raise ValueError("At least one updatable field is required")
        return self


class DiscoveryVersionRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version: int = Field(ge=1)


class DiscoveryReorderItem(BaseModel):
    model_config = ConfigDict(extra="forbid")

    filter_id: UUID
    expected_version: int = Field(ge=1)


class DiscoveryReorderRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    filters: list[DiscoveryReorderItem] = Field(min_length=1, max_length=200)

    @model_validator(mode="after")
    def unique_ids(self) -> "DiscoveryReorderRequest":
        ids = [item.filter_id for item in self.filters]
        if len(set(ids)) != len(ids):
            raise ValueError("Duplicate filter_id in reorder payload")
        return self


class DiscoveryFilterItemCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version: int = Field(ge=1)
    entity_type: ContentType
    entity_id: UUID
    item_action: ItemAction
    pin_order: Optional[int] = Field(default=None, ge=0, le=100000)

    @model_validator(mode="after")
    def check_pin_order(self) -> "DiscoveryFilterItemCreate":
        if self.item_action == "PIN" and self.pin_order is None:
            raise ValueError("pin_order is required when item_action is PIN")
        if self.item_action != "PIN" and self.pin_order is not None:
            raise ValueError("pin_order must be null unless item_action is PIN")
        return self


class DiscoveryFilterItemUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version: int = Field(ge=1)
    item_action: ItemAction
    pin_order: Optional[int] = Field(default=None, ge=0, le=100000)

    @model_validator(mode="after")
    def check_pin_order(self) -> "DiscoveryFilterItemUpdate":
        if self.item_action == "PIN" and self.pin_order is None:
            raise ValueError("pin_order is required when item_action is PIN")
        if self.item_action != "PIN" and self.pin_order is not None:
            raise ValueError("pin_order must be null unless item_action is PIN")
        return self


class DiscoverySavedPreviewRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    page: int = Field(default=1, ge=1, le=100)
    limit: int = Field(default=20, ge=1, le=50)


class DiscoveryDraftPreviewRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    name: Optional[str] = Field(default=None, max_length=80)
    content_type: ContentType
    selection_mode: SelectionMode
    rules_json: dict[str, Any] = Field(default_factory=dict)
    sort_config: dict[str, Any] = Field(default_factory=dict)
    page: int = Field(default=1, ge=1, le=100)
    limit: int = Field(default=20, ge=1, le=50)

    @model_validator(mode="after")
    def check_configs(self) -> "DiscoveryDraftPreviewRequest":
        validate_rules_json(self.rules_json, self.content_type, self.selection_mode)
        validate_sort_config(self.sort_config, self.content_type)
        return self
