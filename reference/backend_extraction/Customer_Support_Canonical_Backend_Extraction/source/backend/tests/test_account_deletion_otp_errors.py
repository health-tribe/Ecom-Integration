
import ast
import asyncio
import json
import re
from pathlib import Path
from types import SimpleNamespace

import pytest
from fastapi import HTTPException

ROOT = Path(__file__).resolve().parents[1]


def load_service():
    source = (ROOT / "services/otp_purpose_service.py").read_text()
    tree = ast.parse(source)
    functions = [
        node for node in tree.body
        if isinstance(node, ast.AsyncFunctionDef)
        and node.name in ("send_purpose_otp", "verify_purpose_otp")
    ]
    namespace = {
        "re": re,
        "HTTPException": HTTPException,
        "normalize_mobile_digits": lambda mobile: mobile,
        "begin_send": lambda *args, **kwargs: "attempt",
        "finish_send": lambda *args, **kwargs: None,
        "claim_verify": lambda *args, **kwargs: "attempt",
        "mark_uncertain": lambda *args, **kwargs: None,
        "consume_verified_purpose": lambda *args, **kwargs: None,
        "_msg91_auth_key": lambda: "test-key",
        "_msg91_template_id": lambda: "test-template",
        "confirmed_success": lambda response: response == "success",
    }
    exec(
        compile(ast.Module(body=functions, type_ignores=[]),
                "isolated_otp_service", "exec"),
        namespace,
    )
    return namespace


def capture(coro):
    with pytest.raises(HTTPException) as error:
        asyncio.run(coro)
    return error.value


def test_malformed_deletion_otp():
    s = load_service()
    error = capture(s["verify_purpose_otp"]("9000000000", "1234", "account_deletion"))
    assert error.status_code == 401
    assert error.detail["code"] == "OTP_INVALID_OR_EXPIRED"


def test_missing_deletion_proof():
    s = load_service()
    def missing(*args, **kwargs):
        raise RuntimeError("No usable OTP generation")
    s["claim_verify"] = missing
    error = capture(s["verify_purpose_otp"]("9000000000", "123456", "account_deletion"))
    assert error.status_code == 401
    assert error.detail["code"] == "OTP_INVALID_OR_EXPIRED"


def test_database_failure_not_reported_as_invalid_otp():
    s = load_service()
    def broken(*args, **kwargs):
        raise RuntimeError("database unavailable")
    s["claim_verify"] = broken
    error = capture(s["verify_purpose_otp"]("9000000000", "123456", "account_deletion"))
    assert error.status_code == 503
    assert error.detail["code"] == "OTP_VERIFICATION_UNAVAILABLE"


def test_provider_rejection_is_invalid_otp():
    s = load_service()
    async def reject(**kwargs):
        return "rejected"
    s["get_msg91"] = lambda key: SimpleNamespace(verify_otp=reject)
    error = capture(s["verify_purpose_otp"]("9000000000", "123456", "account_deletion"))
    assert error.status_code == 401
    assert error.detail["code"] == "OTP_INVALID_OR_EXPIRED"


def test_provider_exception_is_unavailable():
    s = load_service()
    async def fail(**kwargs):
        raise ConnectionError("network")
    s["get_msg91"] = lambda key: SimpleNamespace(verify_otp=fail)
    error = capture(s["verify_purpose_otp"]("9000000000", "123456", "account_deletion"))
    assert error.status_code == 503
    assert error.detail["code"] == "OTP_VERIFICATION_UNAVAILABLE"


def test_proof_finalization_failure_is_unavailable():
    s = load_service()
    async def success(**kwargs):
        return "success"
    def fail(*args, **kwargs):
        raise RuntimeError("database unavailable")
    s["get_msg91"] = lambda key: SimpleNamespace(verify_otp=success)
    s["consume_verified_purpose"] = fail
    error = capture(s["verify_purpose_otp"]("9000000000", "123456", "account_deletion"))
    assert error.status_code == 503
    assert error.detail["code"] == "OTP_VERIFICATION_UNAVAILABLE"


def test_active_otp_conflict():
    s = load_service()
    def active(*args, **kwargs):
        raise RuntimeError("An OTP generation is already active")
    s["begin_send"] = active
    error = capture(s["send_purpose_otp"]("9000000000", "account_deletion"))
    assert error.status_code == 409
    assert error.detail["code"] == "OTP_ALREADY_ACTIVE"


def test_legacy_login_purpose_retains_legacy_invalid_message():
    s = load_service()
    error = capture(s["verify_purpose_otp"]("9000000000", "123", "mobile_login"))
    assert error.status_code == 401
    assert error.detail == "Invalid or expired OTP"


def test_account_router_preserves_http_errors():
    router = (ROOT / "routers/account.py").read_text()
    assert "except HTTPException:" + chr(10) + "        raise" in router
