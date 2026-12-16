"""Pydantic schemas for Phase 2C — Order Management & Payment Finalization."""
from __future__ import annotations

from typing import Literal, Optional
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field, field_validator


def _clean_optional_str(value: Optional[str], field_name: str, max_len: int) -> Optional[str]:
    if value is None:
        return None
    cleaned = value.strip()
    if not cleaned:
        return None
    if len(cleaned) > max_len:
        raise ValueError(f"{field_name} must be at most {max_len} characters")
    return cleaned


class CheckoutConfirmRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    payment_ref: Optional[str] = Field(default=None, max_length=200)
    razorpay_payment_id: Optional[str] = Field(default=None, max_length=200)
    razorpay_order_id: Optional[str] = Field(default=None, max_length=200)
    razorpay_signature: Optional[str] = Field(default=None, max_length=256)

    @field_validator("payment_ref")
    @classmethod
    def validate_payment_ref(cls, v: Optional[str]) -> Optional[str]:
        return _clean_optional_str(v, "payment_ref", 200)

    @field_validator("razorpay_payment_id")
    @classmethod
    def validate_razorpay_payment_id(cls, v: Optional[str]) -> Optional[str]:
        return _clean_optional_str(v, "razorpay_payment_id", 200)

    @field_validator("razorpay_order_id")
    @classmethod
    def validate_razorpay_order_id(cls, v: Optional[str]) -> Optional[str]:
        return _clean_optional_str(v, "razorpay_order_id", 200)

    @field_validator("razorpay_signature")
    @classmethod
    def validate_razorpay_signature(cls, v: Optional[str]) -> Optional[str]:
        return _clean_optional_str(v, "razorpay_signature", 256)


class CheckoutPaymentInitiateRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    idempotency_key: Optional[str] = Field(default=None, max_length=200)

    @field_validator("idempotency_key")
    @classmethod
    def validate_idempotency_key(cls, v: Optional[str]) -> Optional[str]:
        return _clean_optional_str(v, "idempotency_key", 200)


class CheckoutPaymentProcessingRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    razorpay_payment_id: Optional[str] = Field(default=None, max_length=200)

    @field_validator("razorpay_payment_id")
    @classmethod
    def validate_razorpay_payment_id(cls, v: Optional[str]) -> Optional[str]:
        return _clean_optional_str(v, "razorpay_payment_id", 200)


class CheckoutPaymentFailedRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    reason: Optional[str] = Field(default=None, max_length=500)
    error_code: Optional[str] = Field(default=None, max_length=100)
    razorpay_payment_id: Optional[str] = Field(default=None, max_length=200)
    cancelled: bool = False

    @field_validator("reason")
    @classmethod
    def validate_reason(cls, v: Optional[str]) -> Optional[str]:
        return _clean_optional_str(v, "reason", 500)

    @field_validator("error_code")
    @classmethod
    def validate_error_code(cls, v: Optional[str]) -> Optional[str]:
        return _clean_optional_str(v, "error_code", 100)

    @field_validator("razorpay_payment_id")
    @classmethod
    def validate_razorpay_payment_id(cls, v: Optional[str]) -> Optional[str]:
        return _clean_optional_str(v, "razorpay_payment_id", 200)


class CheckoutCancelRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    reason: Optional[str] = Field(default=None, max_length=500)

    @field_validator("reason")
    @classmethod
    def validate_reason(cls, v: Optional[str]) -> Optional[str]:
        return _clean_optional_str(v, "reason", 500)


class OrderCancelRequest(CheckoutCancelRequest):
    pass


OrderStatusLiteral = Literal["PAID", "PACKED", "SHIPPED", "DELIVERED", "CANCELLED"]
SellerFulfilmentStatusLiteral = Literal["PACKED", "SHIPPED"]
ReturnStatusLiteral = Literal["REQUESTED", "APPROVED", "REJECTED", "RECEIVED", "REFUNDED"]


class ReturnCreateRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    order_item_id: UUID
    quantity: int = Field(ge=1)
    reason: str = Field(min_length=1, max_length=1000)

    @field_validator("reason")
    @classmethod
    def validate_reason(cls, v: str) -> str:
        cleaned = _clean_optional_str(v, "reason", 1000)
        if cleaned is None:
            raise ValueError("reason must not be blank")
        return cleaned


class AdminReturnUpdateRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    status: ReturnStatusLiteral
    restock_approved: Optional[bool] = None
    admin_note: Optional[str] = Field(default=None, max_length=1000)

    @field_validator("admin_note")
    @classmethod
    def validate_admin_note(cls, v: Optional[str]) -> Optional[str]:
        return _clean_optional_str(v, "admin_note", 1000)


class OrderStatusUpdateRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    status: OrderStatusLiteral
    reason: Optional[str] = Field(default=None, max_length=500)

    @field_validator("reason")
    @classmethod
    def validate_reason(cls, v: Optional[str]) -> Optional[str]:
        return _clean_optional_str(v, "reason", 500)


class SellerOrderStatusUpdateRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    status: SellerFulfilmentStatusLiteral
    reason: Optional[str] = Field(default=None, max_length=500)
    courier_name: Optional[str] = Field(default=None, max_length=100)
    awb_number: Optional[str] = Field(default=None, max_length=100)
    tracking_url: Optional[str] = Field(default=None, max_length=500)

    @field_validator("reason")
    @classmethod
    def validate_reason(cls, v: Optional[str]) -> Optional[str]:
        return _clean_optional_str(v, "reason", 500)

    @field_validator("courier_name")
    @classmethod
    def validate_courier_name(cls, v: Optional[str]) -> Optional[str]:
        return _clean_optional_str(v, "courier_name", 100)

    @field_validator("awb_number")
    @classmethod
    def validate_awb_number(cls, v: Optional[str]) -> Optional[str]:
        return _clean_optional_str(v, "awb_number", 100)

    @field_validator("tracking_url")
    @classmethod
    def validate_tracking_url(cls, v: Optional[str]) -> Optional[str]:
        cleaned = _clean_optional_str(v, "tracking_url", 500)
        if cleaned is not None and not (cleaned.startswith("https://") or cleaned.startswith("http://")):
            raise ValueError("tracking_url must start with http:// or https://")
        return cleaned
