"""Standardized domain exceptions and error codes for Customer Support."""
from enum import Enum
from typing import Optional, Dict, Any


class ErrorCode(str, Enum):
    AUTH_REQUIRED = "AUTH_REQUIRED"
    ACCESS_DENIED = "ACCESS_DENIED"
    OWNERSHIP_MISMATCH = "OWNERSHIP_MISMATCH"
    RESOURCE_NOT_FOUND = "RESOURCE_NOT_FOUND"
    VALIDATION_ERROR = "VALIDATION_ERROR"
    IDEMPOTENCY_CONFLICT = "IDEMPOTENCY_CONFLICT"
    CONCURRENCY_CONFLICT = "CONCURRENCY_CONFLICT"
    INVALID_STATE_TRANSITION = "INVALID_STATE_TRANSITION"
    POLICY_VIOLATION = "POLICY_VIOLATION"
    FINANCIAL_SAFETY_BLOCK = "FINANCIAL_SAFETY_BLOCK"
    CANONICAL_UNAVAILABLE = "CANONICAL_UNAVAILABLE"
    REFERENCE_ADAPTER_MISUSE = "REFERENCE_ADAPTER_MISUSE"
    SESSION_INVALID = "SESSION_INVALID"


class SupportError(Exception):
    """Base exception for all Customer Support domain and middleware failures."""

    code = ErrorCode.VALIDATION_ERROR
    http_status = 400

    def __init__(
        self,
        message: str,
        *,
        code: Optional[ErrorCode] = None,
        details: Optional[Dict[str, Any]] = None
    ) -> None:
        super().__init__(message)
        self.message = message
        if code is not None:
            self.code = code
        self.details = dict(details or {})


class AuthenticationRequiredError(SupportError):
    code = ErrorCode.AUTH_REQUIRED
    http_status = 401


class SessionInvalidError(SupportError):
    code = ErrorCode.SESSION_INVALID
    http_status = 401


class AuthorizationDeniedError(SupportError):
    code = ErrorCode.ACCESS_DENIED
    http_status = 403


class OwnershipMismatchError(SupportError):
    code = ErrorCode.OWNERSHIP_MISMATCH
    http_status = 403


class EntityNotFoundError(SupportError):
    code = ErrorCode.RESOURCE_NOT_FOUND
    http_status = 404


class ValidationError(SupportError):
    code = ErrorCode.VALIDATION_ERROR
    http_status = 422


class IdempotencyConflictError(SupportError):
    code = ErrorCode.IDEMPOTENCY_CONFLICT
    http_status = 409


class ConcurrencyConflictError(SupportError):
    code = ErrorCode.CONCURRENCY_CONFLICT
    http_status = 409


class InvalidTransitionError(SupportError):
    code = ErrorCode.INVALID_STATE_TRANSITION
    http_status = 409


class PolicyViolationError(SupportError):
    code = ErrorCode.POLICY_VIOLATION
    http_status = 409


class FinancialSafetyError(SupportError):
    code = ErrorCode.FINANCIAL_SAFETY_BLOCK
    http_status = 409


class CanonicalContractUnavailableError(SupportError):
    code = ErrorCode.CANONICAL_UNAVAILABLE
    http_status = 503


class ReferenceAdapterMisuseError(SupportError):
    code = ErrorCode.REFERENCE_ADAPTER_MISUSE
    http_status = 500
