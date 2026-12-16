"""Pydantic schemas for Company-side Brand & Product Management (reuses schemas/commerce.py validators)."""
from __future__ import annotations

from typing import Any, Literal, Optional
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

from schemas.commerce import (
    _SKU_CODE_RE,
    ProductType,
    SkuDimensions,
    _clean_text,
    _validate_optional_text,
    _validate_product_slug,
)

CompanyBrandStatus = Literal["PENDING", "APPROVED", "REJECTED", "SUSPENDED", "REVOKED"]
ProductApprovalStatus = Literal["DRAFT", "SUBMITTED", "APPROVED", "REJECTED", "CHANGES_REQUESTED"]
CustomAttrSection = Literal[
    "HIGHLIGHTS",
    "SPECIFICATIONS",
    "MANUFACTURER_INFO",
    "NUTRITION",
    "WARRANTY",
    "GUARANTEE",
    "USAGE_AND_CARE",
    "GENERAL",
]


class CustomProductAttributeItem(BaseModel):
    model_config = ConfigDict(extra="allow")

    name: str = Field(min_length=1, max_length=120)
    value: Any
    unit: Optional[str] = Field(default=None, max_length=40)
    display_section: CustomAttrSection = "SPECIFICATIONS"
    source_code: Optional[str] = Field(default=None, max_length=64)

    @field_validator("name")
    @classmethod
    def validate_name(cls, v: str) -> str:
        return _clean_text(v, "custom_attributes.name", max_len=120)

    @field_validator("unit")
    @classmethod
    def validate_unit(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "custom_attributes.unit", max_len=40)

    @field_validator("value")
    @classmethod
    def validate_value(cls, v: Any) -> Any:
        if isinstance(v, list):
            cleaned = [str(item).strip() for item in v if item is not None and str(item).strip()]
            if not cleaned:
                raise ValueError("custom_attributes.value list must contain at least one non-empty item")
            return cleaned
        if v is None:
            raise ValueError("custom_attributes.value is required")
        cleaned_str = str(v).strip()
        if not cleaned_str:
            raise ValueError("custom_attributes.value cannot be blank")
        if len(cleaned_str) > 2000:
            raise ValueError("custom_attributes.value exceeds 2000 characters")
        return cleaned_str


def _validate_custom_attributes_in_details(details: Optional[dict[str, Any]]) -> Optional[dict[str, Any]]:
    if details is None or "custom_attributes" not in details or details.get("custom_attributes") is None:
        return details
    raw_items = details.get("custom_attributes")
    if not isinstance(raw_items, list):
        raise ValueError("details_json.custom_attributes must be a list")
    if len(raw_items) > 100:
        raise ValueError("details_json.custom_attributes cannot exceed 100 items")
    seen_names: set[str] = set()
    normalized: list[dict[str, Any]] = []
    for idx, item in enumerate(raw_items):
        if not isinstance(item, dict):
            raise ValueError(f"details_json.custom_attributes[{idx}] must be an object")
        parsed = CustomProductAttributeItem.model_validate(item)
        key = parsed.name.lower()
        if key in seen_names:
            raise ValueError(f"Duplicate specification '{parsed.name}' is not allowed")
        seen_names.add(key)
        normalized.append(parsed.model_dump(exclude_none=True))
    updated = dict(details)
    updated["custom_attributes"] = normalized
    return updated


class CompanyBrandCreateRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    brand_name: str = Field(min_length=2, max_length=120)
    description: Optional[str] = Field(default=None, max_length=2000)

    @field_validator("brand_name")
    @classmethod
    def validate_brand_name(cls, v: str) -> str:
        return _clean_text(v, "brand_name", max_len=120)

    @field_validator("description")
    @classmethod
    def validate_description(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "description", max_len=2000)


class AdminBrandApproveRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    note: Optional[str] = Field(default=None, max_length=1000)

    @field_validator("note")
    @classmethod
    def validate_note(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "note", max_len=1000)


class AdminBrandRejectRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    reason: str = Field(min_length=2, max_length=1000)

    @field_validator("reason")
    @classmethod
    def validate_reason(cls, v: str) -> str:
        return _clean_text(v, "reason", max_len=1000)


class CompanyProductCreateRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    seller_brand_id: UUID
    category_id: Optional[UUID] = None
    suggested_category_name: Optional[str] = Field(default=None, max_length=120)
    suggested_category_parent_id: Optional[UUID] = None
    suggested_category_description: Optional[str] = Field(default=None, max_length=1000)
    name: str = Field(min_length=1, max_length=200)
    slug: Optional[str] = Field(default=None, max_length=160)
    subtitle: Optional[str] = Field(default=None, max_length=240)
    description: Optional[str] = Field(default=None, max_length=5000)
    product_type: ProductType = "PHYSICAL"
    attributes_json: dict[str, Any] = Field(default_factory=dict)
    tax_rate_bps: int = Field(default=0, ge=0, le=10000)
    hsn_sac_code: Optional[str] = Field(default=None, max_length=32)
    details_json: dict[str, Any] = Field(default_factory=dict)

    @field_validator("suggested_category_name")
    @classmethod
    def validate_suggested_name(cls, v: Optional[str]) -> Optional[str]:
        cleaned = _validate_optional_text(v, "suggested_category_name", max_len=120)
        if cleaned is not None and len(cleaned) < 2:
            raise ValueError("suggested_category_name must be at least 2 characters")
        return cleaned

    @field_validator("suggested_category_description")
    @classmethod
    def validate_suggested_desc(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "suggested_category_description", max_len=1000)

    @field_validator("details_json")
    @classmethod
    def validate_details(cls, v: dict[str, Any]) -> dict[str, Any]:
        return _validate_custom_attributes_in_details(v) or {}

    @model_validator(mode="after")
    def validate_category_or_suggestion(self) -> "CompanyProductCreateRequest":
        if self.category_id is None and not self.suggested_category_name:
            raise ValueError("Select a category or provide suggested_category_name")
        return self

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


class CompanyProductUpdateRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_version: int = Field(ge=1)
    seller_brand_id: Optional[UUID] = None
    category_id: Optional[UUID] = None
    suggested_category_name: Optional[str] = Field(default=None, max_length=120)
    suggested_category_parent_id: Optional[UUID] = None
    suggested_category_description: Optional[str] = Field(default=None, max_length=1000)
    name: Optional[str] = Field(default=None, min_length=1, max_length=200)
    slug: Optional[str] = Field(default=None, min_length=1, max_length=160)
    subtitle: Optional[str] = Field(default=None, max_length=240)
    description: Optional[str] = Field(default=None, max_length=5000)
    product_type: Optional[ProductType] = None
    attributes_json: Optional[dict[str, Any]] = None
    tax_rate_bps: Optional[int] = Field(default=None, ge=0, le=10000)
    hsn_sac_code: Optional[str] = Field(default=None, max_length=32)
    details_json: Optional[dict[str, Any]] = None

    @field_validator("suggested_category_name")
    @classmethod
    def validate_suggested_name(cls, v: Optional[str]) -> Optional[str]:
        cleaned = _validate_optional_text(v, "suggested_category_name", max_len=120)
        if cleaned is not None and len(cleaned) < 2:
            raise ValueError("suggested_category_name must be at least 2 characters")
        return cleaned

    @field_validator("suggested_category_description")
    @classmethod
    def validate_suggested_desc(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "suggested_category_description", max_len=1000)

    @field_validator("details_json")
    @classmethod
    def validate_details(cls, v: Optional[dict[str, Any]]) -> Optional[dict[str, Any]]:
        return _validate_custom_attributes_in_details(v)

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


class CompanySkuCreateRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    sku_code: Optional[str] = Field(default=None, max_length=64)
    barcode: Optional[str] = Field(default=None, max_length=64)
    variant_name: Optional[str] = Field(default=None, max_length=160)
    variant_attributes_json: dict[str, Any] = Field(default_factory=dict)
    sku_attributes_json: dict[str, Any] = Field(default_factory=dict)
    weight_grams: Optional[int] = Field(default=None, gt=0, le=1_000_000)
    dimensions_json: Optional[SkuDimensions] = None
    is_default: bool = False
    mrp_paise: int = Field(gt=0)
    selling_price_paise: int = Field(gt=0)
    initial_stock: int = Field(default=0, ge=0, le=1_000_000)

    @field_validator("sku_code")
    @classmethod
    def validate_sku_code(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return None
        cleaned = v.strip()
        if not cleaned:
            return None
        if not _SKU_CODE_RE.match(cleaned):
            raise ValueError("sku_code must be 2-64 alphanumeric, dot, underscore, or hyphen characters")
        return cleaned

    @field_validator("barcode", "variant_name")
    @classmethod
    def validate_opt_fields(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "field", max_len=160)

    @model_validator(mode="after")
    def validate_prices(self) -> "CompanySkuCreateRequest":
        if self.selling_price_paise > self.mrp_paise:
            raise ValueError("selling_price_paise must be less than or equal to mrp_paise")
        return self


class CompanySkuUpdateRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_sku_version: Optional[int] = Field(default=None, ge=1)
    expected_listing_version: Optional[int] = Field(default=None, ge=1)
    sku_code: Optional[str] = Field(default=None, min_length=2, max_length=64)
    barcode: Optional[str] = Field(default=None, max_length=64)
    variant_name: Optional[str] = Field(default=None, max_length=160)
    variant_attributes_json: Optional[dict[str, Any]] = None
    sku_attributes_json: Optional[dict[str, Any]] = None
    weight_grams: Optional[int] = Field(default=None, gt=0, le=1_000_000)
    dimensions_json: Optional[SkuDimensions] = None
    is_default: Optional[bool] = None
    mrp_paise: Optional[int] = Field(default=None, gt=0)
    selling_price_paise: Optional[int] = Field(default=None, gt=0)
    stock_on_hand: Optional[int] = Field(default=None, ge=0, le=1_000_000)

    @field_validator("sku_code")
    @classmethod
    def validate_sku_code(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return None
        cleaned = v.strip()
        if not _SKU_CODE_RE.match(cleaned):
            raise ValueError("sku_code must be 2-64 alphanumeric, dot, underscore, or hyphen characters")
        return cleaned

    @field_validator("barcode", "variant_name")
    @classmethod
    def validate_opt_fields(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "field", max_len=160)

    @model_validator(mode="after")
    def validate_prices(self) -> "CompanySkuUpdateRequest":
        if self.mrp_paise is not None and self.selling_price_paise is not None:
            if self.selling_price_paise > self.mrp_paise:
                raise ValueError("selling_price_paise must be less than or equal to mrp_paise")
        return self


DeliveryPolicyMode = Literal["FIXED", "ALWAYS_FREE", "FREE_ABOVE_THRESHOLD"]


class DeliveryPolicyInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    mode: DeliveryPolicyMode
    delivery_fee_paise: int = Field(default=0, ge=0, le=500000)
    free_delivery_threshold_paise: Optional[int] = Field(default=None, ge=1, le=50000000)

    @model_validator(mode="after")
    def validate_policy_fields(self) -> "DeliveryPolicyInput":
        if self.mode == "ALWAYS_FREE":
            self.delivery_fee_paise = 0
            self.free_delivery_threshold_paise = None
        elif self.mode == "FIXED":
            self.free_delivery_threshold_paise = None
        elif self.mode == "FREE_ABOVE_THRESHOLD":
            if self.free_delivery_threshold_paise is None or self.free_delivery_threshold_paise <= 0:
                raise ValueError(
                    "free_delivery_threshold_paise must be positive for FREE_ABOVE_THRESHOLD"
                )
        return self


class AdminGlobalDeliveryPolicyUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    mode: DeliveryPolicyMode
    delivery_fee_paise: int = Field(default=0, ge=0, le=500000)
    free_delivery_threshold_paise: Optional[int] = Field(default=None, ge=1, le=50000000)
    platform_fee_paise: int = Field(ge=0, le=100000)

    @model_validator(mode="after")
    def validate_policy_fields(self) -> "AdminGlobalDeliveryPolicyUpdate":
        if self.mode == "ALWAYS_FREE":
            self.delivery_fee_paise = 0
            self.free_delivery_threshold_paise = None
        elif self.mode == "FIXED":
            self.free_delivery_threshold_paise = None
        elif self.mode == "FREE_ABOVE_THRESHOLD":
            if self.free_delivery_threshold_paise is None or self.free_delivery_threshold_paise <= 0:
                raise ValueError(
                    "free_delivery_threshold_paise must be positive for FREE_ABOVE_THRESHOLD"
                )
        return self


class AdminScopedDeliveryPolicyUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    inherit: bool = False
    policy: Optional[DeliveryPolicyInput] = None
    reason: Optional[str] = Field(default=None, max_length=500)

    @field_validator("reason")
    @classmethod
    def validate_reason(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "reason", max_len=500)

    @model_validator(mode="after")
    def validate_choice(self) -> "AdminScopedDeliveryPolicyUpdate":
        if not self.inherit and self.policy is None:
            raise ValueError("Provide a delivery policy or set inherit=true")
        return self


CoinRedemptionMode = Literal["NONE", "PERCENT", "FIXED"]


class CoinRedemptionConfigInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    is_coin_redeemable: bool = False
    mode: CoinRedemptionMode = "NONE"
    max_gold_coins: Optional[int] = Field(default=None, ge=0, le=1_000_000)
    max_coin_discount_bps: Optional[int] = Field(default=None, ge=0, le=10000)

    @model_validator(mode="after")
    def validate_coin_fields(self) -> "CoinRedemptionConfigInput":
        if not self.is_coin_redeemable or self.mode == "NONE":
            self.is_coin_redeemable = False
            self.mode = "NONE"
            self.max_gold_coins = 0
            self.max_coin_discount_bps = 0
            return self
        if self.mode == "FIXED":
            if self.max_gold_coins is None or self.max_gold_coins < 1:
                raise ValueError("max_gold_coins must be at least 1 when mode is FIXED")
            self.max_coin_discount_bps = 0
        elif self.mode == "PERCENT":
            if self.max_coin_discount_bps is None or self.max_coin_discount_bps < 1:
                raise ValueError("max_coin_discount_bps must be at least 1 (0.01%) when mode is PERCENT")
            self.max_gold_coins = 0
        return self


class AdminProductCoinRedemptionUpdate(CoinRedemptionConfigInput):
    reason: Optional[str] = Field(default=None, max_length=500)

    @field_validator("reason")
    @classmethod
    def validate_reason(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "reason", max_len=500)


class PurchaseRewardConfigInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    reward_type: Literal["NONE", "SILVER", "GOLD"] = "NONE"
    reward_mode: Literal["FIXED", "PERCENT"] = "FIXED"
    fixed_coins_per_unit: Optional[int] = Field(default=None, ge=0, le=10_000_000)
    reward_bps: Optional[int] = Field(default=None, ge=0, le=10000)
    max_reward_coins: Optional[int] = Field(default=None, ge=1, le=100_000_000)
    funding_source: Literal["BRAND", "HEALTH_TRIBE", "SHARED"] = "HEALTH_TRIBE"
    brand_contribution_pct: Optional[float] = Field(default=None, ge=0, le=100)
    health_tribe_contribution_pct: Optional[float] = Field(default=None, ge=0, le=100)

    @model_validator(mode="after")
    def validate_reward_fields(self) -> "PurchaseRewardConfigInput":
        if self.reward_type == "NONE":
            self.fixed_coins_per_unit = 0
            self.reward_bps = 0
            self.max_reward_coins = None
            return self
        if self.reward_mode == "FIXED":
            if self.fixed_coins_per_unit is None or self.fixed_coins_per_unit < 1:
                raise ValueError("fixed_coins_per_unit must be at least 1 when reward_mode is FIXED")
            self.reward_bps = 0
        else:
            if self.reward_bps is None or self.reward_bps < 1:
                raise ValueError("reward_bps must be at least 1 (0.01%) when reward_mode is PERCENT")
            self.fixed_coins_per_unit = 0
        if self.funding_source == "SHARED":
            bp = self.brand_contribution_pct
            if bp is None or bp <= 0 or bp >= 100:
                raise ValueError("brand_contribution_pct must be between 0.01 and 99.99 for SHARED funding")
            if self.health_tribe_contribution_pct is None:
                self.health_tribe_contribution_pct = round(100.0 - bp, 2)
            elif round(bp + self.health_tribe_contribution_pct, 2) != 100.0:
                raise ValueError("Brand and Health Tribe funding split must sum to 100%")
        return self


class AdminProductPurchaseRewardUpdate(PurchaseRewardConfigInput):
    reason: Optional[str] = Field(default=None, max_length=500)

    @field_validator("reason")
    @classmethod
    def validate_reason(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "reason", max_len=500)


class AdminProductApproveRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    note: Optional[str] = Field(default=None, max_length=1000)
    resolve_category_id: Optional[UUID] = None
    create_suggested_category: bool = False
    new_category_parent_id: Optional[UUID] = None
    new_category_slug: Optional[str] = Field(default=None, max_length=120)
    confirm_reviewed: bool = True
    delivery_policy_override: Optional[DeliveryPolicyInput] = None
    clear_delivery_policy_override: bool = False
    coin_redemption: Optional[CoinRedemptionConfigInput] = None
    purchase_reward: Optional[PurchaseRewardConfigInput] = None

    @field_validator("note")
    @classmethod
    def validate_note(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "note", max_len=1000)

    @field_validator("new_category_slug")
    @classmethod
    def validate_new_slug(cls, v: Optional[str]) -> Optional[str]:
        return _validate_product_slug(v)

    @model_validator(mode="after")
    def validate_resolution(self) -> "AdminProductApproveRequest":
        if self.resolve_category_id is not None and self.create_suggested_category:
            raise ValueError("Provide either resolve_category_id or create_suggested_category, not both")
        if self.clear_delivery_policy_override and self.delivery_policy_override is not None:
            raise ValueError("Cannot provide both clear_delivery_policy_override and delivery_policy_override")
        return self


class AdminProductFeedbackRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    note: str = Field(min_length=2, max_length=1000)

    @field_validator("note")
    @classmethod
    def validate_note(cls, v: str) -> str:
        return _clean_text(v, "note", max_len=1000)


class CompanyCategoryRequestCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    requested_name: str = Field(min_length=2, max_length=120)
    parent_category_id: Optional[UUID] = None
    description: Optional[str] = Field(default=None, max_length=1000)

    @field_validator("requested_name")
    @classmethod
    def validate_requested_name(cls, v: str) -> str:
        return _clean_text(v, "requested_name", max_len=120)

    @field_validator("description")
    @classmethod
    def validate_description(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "description", max_len=1000)


class AdminCategoryRequestApprove(BaseModel):
    model_config = ConfigDict(extra="forbid")

    map_to_category_id: Optional[UUID] = None
    slug: Optional[str] = Field(default=None, max_length=120)
    note: Optional[str] = Field(default=None, max_length=1000)

    @field_validator("slug")
    @classmethod
    def validate_slug(cls, v: Optional[str]) -> Optional[str]:
        return _validate_product_slug(v)

    @field_validator("note")
    @classmethod
    def validate_note(cls, v: Optional[str]) -> Optional[str]:
        return _validate_optional_text(v, "note", max_len=1000)


class AdminCategoryRequestReject(BaseModel):
    model_config = ConfigDict(extra="forbid")

    reason: str = Field(min_length=2, max_length=1000)

    @field_validator("reason")
    @classmethod
    def validate_reason(cls, v: str) -> str:
        return _clean_text(v, "reason", max_len=1000)


class AdminCommerceMediaConfigUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    max_product_images: int = Field(ge=1, le=50)
    low_stock_threshold: Optional[int] = Field(default=None, ge=1, le=1000)
