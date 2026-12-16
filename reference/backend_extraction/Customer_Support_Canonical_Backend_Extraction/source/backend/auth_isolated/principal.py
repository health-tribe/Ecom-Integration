"""Isolated, fail-closed Cognito provisioning for preverified regular users.

The caller MUST already have validated a fresh MSG91 proof, resolved canonical
ownership, and persisted a unique provisioning reservation. This module never
creates canonical users, resolves mobile ownership, sends SMS, or logs PII.
"""
from __future__ import annotations

import re
import uuid
from dataclasses import dataclass
from typing import Callable


class ProvisioningBlocked(RuntimeError):
    """Generic failure suitable for a sanitized API response."""


@dataclass(frozen=True)
class Reservation:
    operation_id: str
    canonical_user_id: str
    username: str
    state: str


def e164_indian_mobile(verified_mobile_digits: str) -> str:
    digits = str(verified_mobile_digits)
    if not re.fullmatch(r"(?:91)?[6-9][0-9]{9}", digits):
        raise ProvisioningBlocked("Invalid verified mobile format")
    return "+91" + digits[-10:]


def require_passwordless_pool(cognito, pool_id: str, app_client_id: str) -> None:
    """Read-only prerequisites, NOT proof of pool-wide absence of bypass paths.

    Enabling SMS_OTP at pool level allows native SMS sign-in on other clients
    that enable USER_AUTH. Inventory/limit ALL clients and relevant IAM rights
    before considering a live rollout. This preflight intentionally fails
    closed if mobile app flows are not exactly CUSTOM_AUTH + REFRESH.
    """
    try:
        pool = cognito.describe_user_pool(UserPoolId=pool_id)["UserPool"]
        factors = pool.get("Policies", {}).get("SignInPolicy", {}).get(
            "AllowedFirstAuthFactors", []
        )
        client = cognito.describe_user_pool_client(
            UserPoolId=pool_id, ClientId=app_client_id
        )["UserPoolClient"]
    except Exception:
        raise ProvisioningBlocked("Cognito configuration preflight unavailable") from None
    if "SMS_OTP" not in factors:
        raise ProvisioningBlocked("Pool lacks mobile passwordless provisioning")
    if client.get("GenerateSecret"):
        raise ProvisioningBlocked("Unexpected app client secret")
    if set(client.get("ExplicitAuthFlows") or []) != {
        "ALLOW_CUSTOM_AUTH", "ALLOW_REFRESH_TOKEN_AUTH"
    }:
        raise ProvisioningBlocked("Mobile client has unexpected authentication flows")
    if pool.get("MfaConfiguration") == "ON":
        raise ProvisioningBlocked("Mandatory MFA incompatible with planned flow")
    required = {
        a.get("Name") for a in pool.get("SchemaAttributes", []) if a.get("Required")
    }
    if required - {"phone_number"}:
        raise ProvisioningBlocked("Pool requires unsupported registration attributes")


def confirmed_subject(user: dict) -> str:
    attrs = {x.get("Name"): x.get("Value") for x in user.get("UserAttributes", [])}
    sub = attrs.get("sub")
    if not (user.get("Enabled") and user.get("UserStatus") == "CONFIRMED" and sub):
        raise ProvisioningBlocked("New principal is not CONFIRMED")
    try:
        return str(uuid.UUID(str(sub)))
    except (ValueError, TypeError, AttributeError):
        raise ProvisioningBlocked("Invalid Cognito subject") from None


def provision_reserved(
    *,
    cognito,
    pool_id: str,
    app_client_id: str,
    reservation: Reservation,
    verified_mobile_digits: str,
    mark_creating: Callable[[str], None],
    commit_mapping: Callable[[str, str, str, str], None],
) -> str:
    """Create exactly one new user, after a read-only configuration preflight.

    mark_creating must atomically enforce reserved->creating; commit_mapping
    must enforce immutable Cognito sub/owner uniqueness in one DB transaction.
    Ambiguous AWS operations intentionally require manual reconciliation.
    """
    if reservation.state != "reserved":
        raise ProvisioningBlocked("Provisioning requires reconciliation")
    try:
        op_id = str(uuid.UUID(reservation.operation_id))
        owner_id = str(uuid.UUID(reservation.canonical_user_id))
    except (ValueError, TypeError, AttributeError):
        raise ProvisioningBlocked("Invalid reservation identifiers") from None
    if reservation.username != "ht-mobile-" + op_id:
        raise ProvisioningBlocked("Unexpected reserved username")
    mobile_e164 = e164_indian_mobile(verified_mobile_digits)

    # Crucially: configuration failure does NOT strand a reservation in creating.
    require_passwordless_pool(cognito, pool_id, app_client_id)

    # Must commit the transition before contacting Cognito.
    try:
        mark_creating(op_id)
    except Exception:
        raise ProvisioningBlocked("Provisioning reservation unavailable") from None
    try:
        cognito.admin_create_user(
            UserPoolId=pool_id,
            Username=reservation.username,
            MessageAction="SUPPRESS",
            ForceAliasCreation=False,
            UserAttributes=[
                {"Name": "phone_number", "Value": mobile_e164},
                {"Name": "phone_number_verified", "Value": "true"},
            ],
            # No TemporaryPassword -- Cognito must provision CONFIRMED or fail.
        )
        user = cognito.admin_get_user(
            UserPoolId=pool_id, Username=reservation.username
        )
        sub = confirmed_subject(user)
        commit_mapping(op_id, owner_id, sub, verified_mobile_digits)
        return sub
    except Exception:
        # Never auto-retry AdminCreateUser or take over pre-existing username.
        raise ProvisioningBlocked("Provisioning requires operator reconciliation") from None
