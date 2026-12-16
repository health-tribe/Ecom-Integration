"""UAT Apple Review configuration and isolation regression tests."""

import importlib.util
import os
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
UAT_SUB = "e1a3ddca-1061-70d1-7611-7eeef859f6a4"
PROD_SUB = "71e31d5a-8071-7016-f6d7-13439595ed95"
OWNER = "175801de-8ee1-4dd6-bc1b-be1298fc2ec4"


def load_module(relative, module_name):
    spec = importlib.util.spec_from_file_location(
        module_name, ROOT / relative
    )
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def test_apple_review_disabled_by_default():
    with patch.dict(os.environ, {
        "APPLE_REVIEW_LOGIN_ENABLED": "false",
        "OTP_AUTH_MODE": "custom_auth",
        "APPLE_REVIEW_PHONE_NUMBER": "919234567890",
    }):
        module = load_module(
            "services/apple_review_login.py",
            "_test_review_disabled"
        )
        assert module.enabled_for("9234567890") is False


def test_apple_review_requires_custom_auth():
    with patch.dict(os.environ, {
        "APPLE_REVIEW_LOGIN_ENABLED": "true",
        "OTP_AUTH_MODE": "legacy",
        "APPLE_REVIEW_PHONE_NUMBER": "919234567890",
    }):
        module = load_module(
            "services/apple_review_login.py",
            "_test_review_auth_mode"
        )
        assert module.enabled_for("9234567890") is False


def test_apple_review_rejects_other_phone():
    with patch.dict(os.environ, {
        "APPLE_REVIEW_LOGIN_ENABLED": "true",
        "OTP_AUTH_MODE": "custom_auth",
        "APPLE_REVIEW_PHONE_NUMBER": "919234567890",
    }):
        module = load_module(
            "services/apple_review_login.py",
            "_test_review_phone"
        )
        assert module.enabled_for("9999999999") is False
        assert module.enabled_for("9234567890") is True


def test_uat_subject_is_environment_specific():
    with patch.dict(os.environ, {
        "APPLE_REVIEW_CANONICAL_USER_ID": OWNER,
        "APPLE_REVIEW_COGNITO_SUB": UAT_SUB,
        "APPLE_REVIEW_COGNITO_USERNAME":
            "healthtribe-uat-apple-review",
    }):
        login = load_module(
            "services/apple_review_login.py",
            "_test_review_uat_login"
        )
        session = load_module(
            "services/apple_review_session.py",
            "_test_review_uat_session"
        )
        assert login.OWNER == OWNER
        assert login.SUB == UAT_SUB
        assert session.SUB == UAT_SUB
        assert login.USERNAME == "healthtribe-uat-apple-review"
        assert login.SUB != PROD_SUB


def test_production_defaults_preserved():
    with patch.dict(os.environ, {}, clear=True):
        module = load_module(
            "services/apple_review_login.py",
            "_test_review_prod_defaults"
        )
        assert module.SUB == PROD_SUB
        assert module.enabled_for("9234567890") is False


def test_uat_sql_isolated_from_production():
    sql = (
        ROOT / "migrations/20261027_apple_review_grant_uat.sql"
    ).read_text()
    assert UAT_SUB in sql
    assert "ap-south-1_2VgUbt450" in sql
    assert "healthtribe_otp_lambda_uat" in sql
    assert PROD_SUB not in sql
    assert "healthtribe_otp_lambda_prod" not in sql
    assert "ap-south-1_GS58zvUjh" not in sql


def test_lambda_package_includes_review_and_chia():
    script = (
        ROOT / "scripts/deploy_uat_cognito_otp_lambdas.sh"
    ).read_text()
    assert "apple_review_verify.py" in script
    assert "pending_verify_adapter.py" in script
    assert "DEPLOY_VERIFY_ONLY" in script
