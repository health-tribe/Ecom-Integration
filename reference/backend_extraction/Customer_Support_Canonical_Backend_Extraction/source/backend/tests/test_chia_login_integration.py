import asyncio
import uuid
from unittest.mock import patch

import pytest
from fastapi import HTTPException

import otp_login_service as otp

OWNER = str(uuid.uuid4())
ATTEMPT = str(uuid.uuid4())
MOBILE = "919876543210"


def test_missing_proof_rejected_before_identity_resolution(monkeypatch):
    monkeypatch.setenv("OTP_AUTH_MODE", "custom_auth")

    with patch.object(
        otp, "_resolve_or_create_verified_mobile_owner"
    ) as resolver:
        with pytest.raises(HTTPException) as error:
            asyncio.run(otp._complete_phone_login(MOBILE))

    assert error.value.status_code == 503
    resolver.assert_not_called()


def test_verified_proof_provisions_before_session(monkeypatch):
    monkeypatch.setenv("OTP_AUTH_MODE", "custom_auth")
    events = []

    def provision(**kwargs):
        events.append("provision")
        assert kwargs["owner_id"] == OWNER

    def issue(**kwargs):
        events.append("session")
        assert kwargs["verified_attempt_id"] == ATTEMPT
        return {
            "user_id": OWNER,
            "access_token": "mock-access",
            "refresh_token": "mock-refresh",
        }

    with (
        patch.object(
            otp, "_resolve_or_create_verified_mobile_owner",
            return_value=OWNER,
        ),
        patch(
            "services.mobile_cognito_provisioning.ensure_mobile_cognito_principal",
            side_effect=provision,
        ),
        patch(
            "services.cognito_otp_session.issue_mobile_otp_session",
            side_effect=issue,
        ),
        patch.object(otp, "_matching_mobile_profiles", return_value=[]),
        patch.object(otp, "_fetch_roles", return_value=["user"]),
    ):
        result = asyncio.run(
            otp._complete_phone_login(MOBILE, verified_attempt_id=ATTEMPT)
        )

    assert events == ["provision", "session"]
    assert result["user"]["id"] == OWNER


def test_provisioning_failure_prevents_session(monkeypatch):
    monkeypatch.setenv("OTP_AUTH_MODE", "custom_auth")

    with (
        patch.object(
            otp, "_resolve_or_create_verified_mobile_owner",
            return_value=OWNER,
        ),
        patch(
            "services.mobile_cognito_provisioning.ensure_mobile_cognito_principal",
            side_effect=RuntimeError("provisioning unavailable"),
        ),
        patch(
            "services.cognito_otp_session.issue_mobile_otp_session"
        ) as issue,
    ):
        with pytest.raises(HTTPException) as error:
            asyncio.run(
                otp._complete_phone_login(MOBILE, verified_attempt_id=ATTEMPT)
            )

    assert error.value.status_code == 503
    issue.assert_not_called()
