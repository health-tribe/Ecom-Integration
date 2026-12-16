"""Pydantic schemas for Universal Commerce Engine — Phase 1A (Categories & Brands)."""
from __future__ import annotations

import re
from typing import Any, Literal, Optional
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

from services.commerce_field_validators import validate_option_labels, validate_safe_regex

_SLUG_RE = re.compile(r"^[a-z0-9]+(?:-[a-z0-9]+)*$")
_ATTR_CODE_RE = re.compile(r"^[a-z0-9_]{2,64}$")
_SAFE_KEY_RE = re.compile(r"^[A-Za-z0-9._-]+(?:/[A-Za-z0-9._-]+)+$")
AttributeDataType = Literal["TEXT", "TEXTAREA", "NUMBER", "BOOLEAN", "ENUM", "MULTI_ENUM", "DATE", "LIST"]
AttributeScope = Literal["PRODUCT", "SKU"]
RequirementMode = Literal["MANDATORY", "OPTIONAL", "CONDITIONAL"]
AttributeDisplaySection = Literal[
    "HIGHLIGHTS",
    "SPECIFICATIONS",
    "MANUFACTURER_INFO",
    "NUTRITION",
    "WARRANTY",
    "GUARANTEE",
    "USAGE_AND_CARE",
    "GENERAL",
]
ProductType = Literal["PHYSICAL", "DIGITAL", "BUNDLE"]
ProductStatus = Literal["DRAFT", "ACTIVE", "INACTIVE", "ARCHIVED"]
AllowedCoinType = Literal["GOLD", "SILVER", "BOTH"]
SellerType = Literal["FIRST_PARTY", "THIRD_PARTY"]
SellerStatus = Literal["ACTIVE", "SUSPENDED", "ARCHIVED"]
InventoryAuthority = Literal["LOCAL", "EXTERNAL_ERP", "HYBRID"]
FulfilmentMode = Literal["HEALTH_TRIBE", "PARTNER"]
ListingStatus = Literal["DRAFT", "ACTIVE", "PAUSED", "OUT_OF_STOCK", "ARCHIVED"]


def _clean_text(value: str, field_name: str, *, max_len: int) -> str:
    cleaned = value.strip()
    if not cleaned:
        raise ValueError(f"{field_name} cannot be blank")
    if "\x00" in cleaned:
        raise ValueError(f"{field_name} contains invalid NUL character")
    if len(cleaned) > max_len:
        raise ValueError(f"{field_name} must be at most {max_len} characters")
    return cleaned


def _validate_optional_text(value: Optional[str], field_name: str, *, max_len: int) -> Optional[str]:
    if value is None:
        return None
    cleaned = value.strip()
    if "\x00" in cleaned:
        raise ValueError(f"{field_name} contains invalid NUL character")
    if len(cleaned) > max_len:
        raise ValueError(f"{field_name} must be at most {max_len} characters")
    return cleaned or None


def _validate_slug(value: Optional[str]) -> Optional[str]:
    if value is None:
        return None
    cleaned = value.strip().lower()
    if not cleaned or len(cleaned) > 120 or not _SLUG_RE.match(cleaned):
        raise ValueError("slug must be 1-120 lowercase alphanumeric characters separated by hyphens")
    return cleaned


def _validate_storage_key(value: Optional[str], field_name: str) -> Optional[str]:
    if value is None:
        return None
    cleaned = value.strip()
    if not cleaned:
        return None
    lowered = cleaned.lower()
    if (
        lowered.startswith(("http://", "https://", "/"))
        or ".." in cleaned.split("/")
        or "\\" in cleaned
        or "\x00" in cleaned
        or not _SAFE_KEY_RE.match(cleaned)
    ):
        raise ValueError(f"{field_name} must be a portable relative storage key")
    if len(cleaned) > 512:
        raise ValueError(f"{field_name} must be at most 512 characters")
    return cleaned


def slugify_name(name: str) -> str:
    slug = re.sub(r"[^a-z0-9]+", "-", name.strip().lower()).strip("-")
    if not slug:
        raise ValueError("Cannot derive a valid slug from name")
    return slug[:120].strip("-")


class CommerceVersionRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    expected_version: int = Field(ge=1)


class CommerceCategoryCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    parent_id: Optional[UUID] = None
    name: str = Field(min_length=1, max_length=120)
    slug: Optional[str] = Field(default=None, max_length=120)
    description: Optional[str] = Field(default=None, max_length=2000)
    image_key: Optional[str] = Field(default=None, max_length=512)
    display_order: int = Field(default=0, ge=0, le=100_000)
    is_active: bool = True

    @field_validator("name")
    @classmethod
    def validate_name(cls, v: str) -> str:
        return _clean_text(v, "name", max_len=120)

    @field_validator("slug")
    @classmethod
    def validate_slug(cls, v: Optional[str]) -> Optional[str]:
        return _validate_slug(v)

    @field_validator("description")
    @classmethod
    def validate_description(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "description", max_len=2000)

    @field_validator("image_key")
    @classmethod
    def validate_image_key(cls, v: Optional[str]) -> Optional[str]:
        return _validate_storage_key(v, "image_key")


class CommerceCategoryUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version: int = Field(ge=1)
    parent_id: Optional[UUID] = None
    name: Optional[str] = Field(default=None, min_length=1, max_length=120)
    slug: Optional[str] = Field(default=None, min_length=1, max_length=120)
    description: Optional[str] = Field(default=None, max_length=2000)
    image_key: Optional[str] = Field(default=None, max_length=512)
    display_order: Optional[int] = Field(default=None, ge=0, le=100_000)
    is_active: Optional[bool] = None

    @field_validator("name")
    @classmethod
    def validate_name(cls, v: Optional[str]) -> Optional[str]:
        return None if v is None else _clean_text(v, "name", max_len=120)

    @field_validator("slug")
    @classmethod
    def validate_slug(cls, v: Optional[str]) -> Optional[str]:
        return _validate_slug(v)

    @field_validator("description")
    @classmethod
    def validate_description(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "description", max_len=2000)

    @field_validator("image_key")
    @classmethod
    def validate_image_key(cls, v: Optional[str]) -> Optional[str]:
        return _validate_storage_key(v, "image_key")


class CommerceBrandCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    name: str = Field(min_length=1, max_length=120)
    slug: Optional[str] = Field(default=None, max_length=120)
    description: Optional[str] = Field(default=None, max_length=2000)
    logo_key: Optional[str] = Field(default=None, max_length=512)
    is_active: bool = True

    @field_validator("name")
    @classmethod
    def validate_name(cls, v: str) -> str:
        return _clean_text(v, "name", max_len=120)

    @field_validator("slug")
    @classmethod
    def validate_slug(cls, v: Optional[str]) -> Optional[str]:
        return _validate_slug(v)

    @field_validator("description")
    @classmethod
    def validate_description(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "description", max_len=2000)

    @field_validator("logo_key")
    @classmethod
    def validate_logo_key(cls, v: Optional[str]) -> Optional[str]:
        return _validate_storage_key(v, "logo_key")


class CommerceBrandUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version: int = Field(ge=1)
    name: Optional[str] = Field(default=None, min_length=1, max_length=120)
    slug: Optional[str] = Field(default=None, min_length=1, max_length=120)
    description: Optional[str] = Field(default=None, max_length=2000)
    logo_key: Optional[str] = Field(default=None, max_length=512)
    is_active: Optional[bool] = None

    @field_validator("name")
    @classmethod
    def validate_name(cls, v: Optional[str]) -> Optional[str]:
        return None if v is None else _clean_text(v, "name", max_len=120)

    @field_validator("slug")
    @classmethod
    def validate_slug(cls, v: Optional[str]) -> Optional[str]:
        return _validate_slug(v)

    @field_validator("description")
    @classmethod
    def validate_description(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "description", max_len=2000)

    @field_validator("logo_key")
    @classmethod
    def validate_logo_key(cls, v: Optional[str]) -> Optional[str]:
        return _validate_storage_key(v, "logo_key")


def _validate_options(options: list[str]) -> list[str]:
    return validate_option_labels(options, max_len=120)


def _validate_attr_shape(data_type: str, unit: Optional[str], options: list[str]) -> None:
    if data_type == "BOOLEAN" and unit is not None:
        raise ValueError("unit is not supported for BOOLEAN attributes")
    if data_type in ("ENUM", "MULTI_ENUM") and not options:
        raise ValueError(f"{data_type} requires at least one allowed value in options_json")
    if data_type in ("TEXT", "TEXTAREA", "NUMBER", "BOOLEAN", "DATE", "LIST") and options:
        raise ValueError(f"{data_type} must not define options_json")


def _validate_attr_rules_json(rules: Optional[dict[str, Any]]) -> Optional[dict[str, Any]]:
    if rules is None:
        return None
    allowed = {"min_length", "max_length", "min_value", "max_value", "regex_pattern"}
    unknown = set(rules.keys()) - allowed
    if unknown:
        raise ValueError(f"Unsupported validation_rules_json keys: {sorted(unknown)}")
    cleaned = dict(rules)
    if cleaned.get("regex_pattern"):
        cleaned["regex_pattern"] = validate_safe_regex(str(cleaned["regex_pattern"]))
    return cleaned


class CommerceAttributeCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    code: str = Field(min_length=2, max_length=64)
    label: str = Field(min_length=1, max_length=120)
    data_type: AttributeDataType
    unit: Optional[str] = Field(default=None, max_length=32)
    options_json: list[str] = Field(default_factory=list, max_length=200)
    validation_rules_json: dict[str, Any] = Field(default_factory=dict)
    default_display_section: AttributeDisplaySection = "SPECIFICATIONS"
    is_active: bool = True

    @field_validator("validation_rules_json")
    @classmethod
    def validate_rules_json(cls, v: dict[str, Any]) -> dict[str, Any]:
        return _validate_attr_rules_json(v) or {}

    @field_validator("code")
    @classmethod
    def validate_code(cls, v: str) -> str:
        cleaned = v.strip().lower()
        if not _ATTR_CODE_RE.match(cleaned):
            raise ValueError("code must be 2-64 lowercase alphanumeric or underscore characters")
        return cleaned

    @field_validator("label")
    @classmethod
    def validate_label(cls, v: str) -> str:
        return _clean_text(v, "label", max_len=120)

    @field_validator("unit")
    @classmethod
    def validate_unit(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "unit", max_len=32)

    @field_validator("options_json")
    @classmethod
    def validate_options(cls, v: list[str]) -> list[str]:
        return _validate_options(v)

    @model_validator(mode="after")
    def validate_combination(self) -> "CommerceAttributeCreate":
        _validate_attr_shape(self.data_type, self.unit, self.options_json)
        return self


class CommerceAttributeUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version: int = Field(ge=1)
    label: Optional[str] = Field(default=None, min_length=1, max_length=120)
    data_type: Optional[AttributeDataType] = None
    unit: Optional[str] = Field(default=None, max_length=32)
    options_json: Optional[list[str]] = Field(default=None, max_length=200)
    validation_rules_json: Optional[dict[str, Any]] = None
    default_display_section: Optional[AttributeDisplaySection] = None
    is_active: Optional[bool] = None

    @field_validator("validation_rules_json")
    @classmethod
    def validate_rules_json(cls, v: Optional[dict[str, Any]]) -> Optional[dict[str, Any]]:
        return _validate_attr_rules_json(v)

    @field_validator("label")
    @classmethod
    def validate_label(cls, v: Optional[str]) -> Optional[str]:
        return None if v is None else _clean_text(v, "label", max_len=120)

    @field_validator("unit")
    @classmethod
    def validate_unit(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "unit", max_len=32)

    @field_validator("options_json")
    @classmethod
    def validate_options(cls, v: Optional[list[str]]) -> Optional[list[str]]:
        return None if v is None else _validate_options(v)


class CategoryAttributeMappingItem(BaseModel):
    model_config = ConfigDict(extra="forbid")

    attribute_id: UUID
    is_required: bool = False
    is_filterable: bool = False
    is_variant_axis: bool = False
    display_order: int = Field(default=0, ge=0, le=100_000)
    attribute_scope: AttributeScope = "PRODUCT"
    requirement_mode: Optional[RequirementMode] = None
    display_section: Optional[AttributeDisplaySection] = None
    is_enabled: bool = True
    visibility_rule_json: Optional[dict[str, Any]] = None
    required_rule_json: Optional[dict[str, Any]] = None

    @model_validator(mode="after")
    def normalize_scope_and_requirement(self) -> "CategoryAttributeMappingItem":
        if self.is_variant_axis:
            self.attribute_scope = "SKU"
        if self.requirement_mode is None:
            self.requirement_mode = "MANDATORY" if self.is_required else "OPTIONAL"
        self.is_required = self.requirement_mode == "MANDATORY"
        return self


class CategoryAttributeMappingPut(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version: int = Field(ge=1)
    attributes: list[CategoryAttributeMappingItem] = Field(default_factory=list, max_length=100)

    @model_validator(mode="after")
    def ensure_unique_attributes(self) -> "CategoryAttributeMappingPut":
        seen: set[str] = set()
        for item in self.attributes:
            aid = str(item.attribute_id)
            if aid in seen:
                raise ValueError(f"Duplicate attribute_id in mapping: {aid}")
            seen.add(aid)
        return self


class CategoryAttributeValidateRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    attributes: dict[str, Any] = Field(default_factory=dict)
    variant_attributes: dict[str, Any] = Field(default_factory=dict)


def _validate_product_slug(value: Optional[str]) -> Optional[str]:
    if value is None:
        return None
    cleaned = value.strip().lower()
    if not cleaned or len(cleaned) > 160 or not _SLUG_RE.match(cleaned):
        raise ValueError("slug must be 1-160 lowercase alphanumeric characters separated by hyphens")
    return cleaned


class CommerceProductCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    category_id: UUID
    brand_id: Optional[UUID] = None
    name: str = Field(min_length=1, max_length=200)
    slug: Optional[str] = Field(default=None, max_length=160)
    subtitle: Optional[str] = Field(default=None, max_length=240)
    description: Optional[str] = Field(default=None, max_length=5000)
    product_type: ProductType = "PHYSICAL"
    status: Literal["DRAFT", "ACTIVE", "INACTIVE"] = "DRAFT"
    attributes_json: dict[str, Any] = Field(default_factory=dict)
    tax_rate_bps: int = Field(default=0, ge=0, le=10000)
    hsn_sac_code: Optional[str] = Field(default=None, max_length=32)
    is_coin_redeemable: bool = False
    allowed_coin_type: AllowedCoinType = "BOTH"
    max_coin_discount_bps: int = Field(default=0, ge=0, le=10000)

    @field_validator("name")
    @classmethod
    def validate_name(cls, v: str) -> str:
        return _clean_text(v, "name", max_len=200)

    @field_validator("slug")
    @classmethod
    def validate_slug(cls, v: Optional[str]) -> Optional[str]:
        return _validate_product_slug(v)

    @field_validator("subtitle")
    @classmethod
    def validate_subtitle(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "subtitle", max_len=240)

    @field_validator("description")
    @classmethod
    def validate_description(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "description", max_len=5000)

    @field_validator("hsn_sac_code")
    @classmethod
    def validate_hsn(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "hsn_sac_code", max_len=32)


class CommerceProductUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version: int = Field(ge=1)
    category_id: Optional[UUID] = None
    brand_id: Optional[UUID] = None
    name: Optional[str] = Field(default=None, min_length=1, max_length=200)
    slug: Optional[str] = Field(default=None, min_length=1, max_length=160)
    subtitle: Optional[str] = Field(default=None, max_length=240)
    description: Optional[str] = Field(default=None, max_length=5000)
    product_type: Optional[ProductType] = None
    attributes_json: Optional[dict[str, Any]] = None
    tax_rate_bps: Optional[int] = Field(default=None, ge=0, le=10000)
    hsn_sac_code: Optional[str] = Field(default=None, max_length=32)
    is_coin_redeemable: Optional[bool] = None
    allowed_coin_type: Optional[AllowedCoinType] = None
    max_coin_discount_bps: Optional[int] = Field(default=None, ge=0, le=10000)

    @model_validator(mode="after")
    def reject_explicit_null_non_nullable_fields(self) -> "CommerceProductUpdate":
        if "allowed_coin_type" in self.model_fields_set and self.allowed_coin_type is None:
            raise ValueError("allowed_coin_type cannot be null; must be GOLD, SILVER, or BOTH")
        return self

    @field_validator("name")
    @classmethod
    def validate_name(cls, v: Optional[str]) -> Optional[str]:
        return None if v is None else _clean_text(v, "name", max_len=200)

    @field_validator("slug")
    @classmethod
    def validate_slug(cls, v: Optional[str]) -> Optional[str]:
        return _validate_product_slug(v)

    @field_validator("subtitle")
    @classmethod
    def validate_subtitle(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "subtitle", max_len=240)

    @field_validator("description")
    @classmethod
    def validate_description(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "description", max_len=5000)

    @field_validator("hsn_sac_code")
    @classmethod
    def validate_hsn(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "hsn_sac_code", max_len=32)


class CommerceProductStatusUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version: int = Field(ge=1)
    status: Literal["DRAFT", "ACTIVE", "INACTIVE"]


_SKU_CODE_RE = re.compile(r"^[A-Za-z0-9._-]{2,64}$")


class SkuDimensions(BaseModel):
    model_config = ConfigDict(extra="forbid")

    length_mm: Optional[int] = Field(default=None, gt=0, le=100_000)
    width_mm: Optional[int] = Field(default=None, gt=0, le=100_000)
    height_mm: Optional[int] = Field(default=None, gt=0, le=100_000)


class CommerceSkuCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    sku_code: str = Field(min_length=2, max_length=64)
    barcode: Optional[str] = Field(default=None, max_length=64)
    variant_name: Optional[str] = Field(default=None, max_length=160)
    variant_attributes_json: dict[str, Any] = Field(default_factory=dict)
    sku_attributes_json: dict[str, Any] = Field(default_factory=dict)
    weight_grams: Optional[int] = Field(default=None, gt=0, le=1_000_000)
    dimensions_json: Optional[SkuDimensions] = None
    is_default: bool = False
    status: Literal["DRAFT", "ACTIVE", "INACTIVE"] = "DRAFT"

    @field_validator("sku_code")
    @classmethod
    def validate_sku_code(cls, v: str) -> str:
        cleaned = v.strip()
        if not _SKU_CODE_RE.match(cleaned):
            raise ValueError("sku_code must be 2-64 alphanumeric, dot, underscore, or hyphen characters")
        return cleaned

    @field_validator("barcode")
    @classmethod
    def validate_barcode(cls, v: Optional[str]) -> Optional[str]:
        cleaned = _validate_optional_text(v, "barcode", max_len=64)
        if cleaned is not None and len(cleaned) < 2:
            raise ValueError("barcode must be at least 2 characters")
        return cleaned

    @field_validator("variant_name")
    @classmethod
    def validate_variant_name(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "variant_name", max_len=160)


class CommerceSkuUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version: int = Field(ge=1)
    sku_code: Optional[str] = Field(default=None, min_length=2, max_length=64)
    barcode: Optional[str] = Field(default=None, max_length=64)
    variant_name: Optional[str] = Field(default=None, max_length=160)
    variant_attributes_json: Optional[dict[str, Any]] = None
    sku_attributes_json: Optional[dict[str, Any]] = None
    weight_grams: Optional[int] = Field(default=None, gt=0, le=1_000_000)
    dimensions_json: Optional[SkuDimensions] = None
    is_default: Optional[bool] = None

    @field_validator("sku_code")
    @classmethod
    def validate_sku_code(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return None
        cleaned = v.strip()
        if not _SKU_CODE_RE.match(cleaned):
            raise ValueError("sku_code must be 2-64 alphanumeric, dot, underscore, or hyphen characters")
        return cleaned

    @field_validator("barcode")
    @classmethod
    def validate_barcode(cls, v: Optional[str]) -> Optional[str]:
        cleaned = _validate_optional_text(v, "barcode", max_len=64)
        if cleaned is not None and len(cleaned) < 2:
            raise ValueError("barcode must be at least 2 characters")
        return cleaned

    @field_validator("variant_name")
    @classmethod
    def validate_variant_name(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "variant_name", max_len=160)


class CommerceSkuStatusUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version: int = Field(ge=1)
    status: Literal["DRAFT", "ACTIVE", "INACTIVE"]


class CommerceMediaUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    alt_text: Optional[str] = Field(default=None, max_length=240)
    display_order: Optional[int] = Field(default=None, ge=0, le=100_000)
    is_primary: Optional[bool] = None

    @field_validator("alt_text")
    @classmethod
    def validate_alt_text(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "alt_text", max_len=240)


class CommerceMediaReorderRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    media_ids: list[UUID] = Field(min_length=1, max_length=100)

    @model_validator(mode="after")
    def ensure_unique_media_ids(self) -> "CommerceMediaReorderRequest":
        seen: set[str] = set()
        for mid in self.media_ids:
            s = str(mid)
            if s in seen:
                raise ValueError(f"Duplicate media_id in reorder list: {s}")
            seen.add(s)
        return self


class CommerceSellerCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    seller_code: str = Field(min_length=2, max_length=64)
    display_name: str = Field(min_length=1, max_length=160)
    seller_type: SellerType = "FIRST_PARTY"
    default_inventory_authority: InventoryAuthority = "LOCAL"
    default_fulfilment_mode: FulfilmentMode = "HEALTH_TRIBE"
    status: Literal["ACTIVE", "SUSPENDED"] = "ACTIVE"
    metadata_json: dict[str, Any] = Field(default_factory=dict)

    @field_validator("seller_code")
    @classmethod
    def validate_seller_code(cls, v: str) -> str:
        cleaned = v.strip()
        if not _SKU_CODE_RE.match(cleaned):
            raise ValueError("seller_code must be 2-64 alphanumeric, dot, underscore, or hyphen characters")
        return cleaned

    @field_validator("display_name")
    @classmethod
    def validate_display_name(cls, v: str) -> str:
        return _clean_text(v, "display_name", max_len=160)


class CommerceSellerUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version: int = Field(ge=1)
    display_name: Optional[str] = Field(default=None, min_length=1, max_length=160)
    seller_type: Optional[SellerType] = None
    default_inventory_authority: Optional[InventoryAuthority] = None
    default_fulfilment_mode: Optional[FulfilmentMode] = None
    metadata_json: Optional[dict[str, Any]] = None

    @model_validator(mode="after")
    def reject_explicit_null_non_nullable_fields(self) -> "CommerceSellerUpdate":
        for field_name in (
            "display_name",
            "seller_type",
            "default_inventory_authority",
            "default_fulfilment_mode",
            "metadata_json",
        ):
            if field_name in self.model_fields_set and getattr(self, field_name) is None:
                raise ValueError(f"{field_name} cannot be null")
        return self

    @field_validator("display_name")
    @classmethod
    def validate_display_name(cls, v: Optional[str]) -> Optional[str]:
        return None if v is None else _clean_text(v, "display_name", max_len=160)


class CommerceSellerStatusUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version: int = Field(ge=1)
    status: Literal["ACTIVE", "SUSPENDED"]


class CommerceListingCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    seller_id: UUID
    sku_id: UUID
    seller_sku_code: Optional[str] = Field(default=None, max_length=64)
    mrp_paise: int = Field(ge=0, le=1_000_000_000)
    selling_price_paise: int = Field(ge=0, le=1_000_000_000)
    currency: Literal["INR"] = "INR"
    is_coin_redeemable: bool = False
    max_coin_redemption_silver: int = Field(default=0, ge=0, le=1_000_000_000)
    inventory_authority: Optional[InventoryAuthority] = None
    fulfilment_mode: Optional[FulfilmentMode] = None
    lead_time_hours: int = Field(default=24, ge=0, le=8760)
    is_default_offer: bool = False
    listing_status: Literal["DRAFT", "ACTIVE", "PAUSED", "OUT_OF_STOCK"] = "DRAFT"

    @field_validator("seller_sku_code")
    @classmethod
    def validate_seller_sku_code(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "seller_sku_code", max_len=64)

    @model_validator(mode="after")
    def validate_prices(self) -> "CommerceListingCreate":
        if self.selling_price_paise > self.mrp_paise:
            raise ValueError("selling_price_paise cannot exceed mrp_paise")
        return self


class CommerceListingUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version: int = Field(ge=1)
    seller_sku_code: Optional[str] = Field(default=None, max_length=64)
    mrp_paise: Optional[int] = Field(default=None, ge=0, le=1_000_000_000)
    selling_price_paise: Optional[int] = Field(default=None, ge=0, le=1_000_000_000)
    is_coin_redeemable: Optional[bool] = None
    max_coin_redemption_silver: Optional[int] = Field(default=None, ge=0, le=1_000_000_000)
    inventory_authority: Optional[InventoryAuthority] = None
    fulfilment_mode: Optional[FulfilmentMode] = None
    lead_time_hours: Optional[int] = Field(default=None, ge=0, le=8760)
    is_default_offer: Optional[bool] = None

    @model_validator(mode="after")
    def reject_explicit_null_non_nullable_fields(self) -> "CommerceListingUpdate":
        for field_name in (
            "mrp_paise",
            "selling_price_paise",
            "is_coin_redeemable",
            "max_coin_redemption_silver",
            "inventory_authority",
            "fulfilment_mode",
            "lead_time_hours",
            "is_default_offer",
        ):
            if field_name in self.model_fields_set and getattr(self, field_name) is None:
                raise ValueError(f"{field_name} cannot be null")
        return self

    @field_validator("seller_sku_code")
    @classmethod
    def validate_seller_sku_code(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "seller_sku_code", max_len=64)


class CommerceListingStatusUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version: int = Field(ge=1)
    listing_status: Literal["DRAFT", "ACTIVE", "PAUSED", "OUT_OF_STOCK"]
