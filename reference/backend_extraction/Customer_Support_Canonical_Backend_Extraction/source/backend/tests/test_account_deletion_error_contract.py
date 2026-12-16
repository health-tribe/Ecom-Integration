
import ast
import asyncio
from pathlib import Path
from fastapi import HTTPException, Request
from fastapi.responses import JSONResponse

ROOT = Path(__file__).resolve().parents[1]


def load_handler():
    tree = ast.parse((ROOT / "main.py").read_text())
    function = next(
        n for n in tree.body
        if isinstance(n, ast.AsyncFunctionDef)
        and n.name == "http_exception_handler"
    )
    function.decorator_list = []
    namespace = {
        "JSONResponse": JSONResponse,
        "HTTPException": HTTPException,
        "Request": Request,
    }
    exec(compile(ast.Module(body=[function], type_ignores=[]),
                 "<isolated_handler>", "exec"), namespace)
    return namespace["http_exception_handler"]


def response_for(status, detail):
    handler = load_handler()
    result = asyncio.run(handler(None, HTTPException(status, detail)))
    import json
    return result.status_code, json.loads(result.body)


def test_deletion_pending_preserves_code_message_and_state():
    status, body = response_for(403, {
        "code": "ACCOUNT_DELETION_PENDING",
        "message": "Deletion pending",
        "account_status": "deletion_pending",
    })
    assert status == 403
    assert body["error"] == {
        "code": "ACCOUNT_DELETION_PENDING",
        "message": "Deletion pending",
        "account_status": "deletion_pending",
    }


def test_other_restricted_state_is_distinct():
    status, body = response_for(403, {
        "code": "ACCOUNT_ACCESS_RESTRICTED",
        "message": "Account restricted",
        "account_status": "deactivated",
    })
    assert status == 403
    assert body["error"]["code"] == "ACCOUNT_ACCESS_RESTRICTED"


def test_legacy_authentication_error_unchanged():
    status, body = response_for(403, "Email verification required")
    assert status == 403
    assert body["error"]["code"] == "AUTH_EMAIL_NOT_VERIFIED"


def test_untrusted_structured_code_cannot_override_contract():
    _, body = response_for(403, {
        "code": "ADMIN_ACCESS_GRANTED",
        "message": "ignored",
    })
    assert body["error"]["code"] == "AUTH_EMAIL_NOT_VERIFIED"


def test_pending_paths_emit_dedicated_code():
    source = (ROOT / "auth_deps.py").read_text()
    assert source.count('"code": "ACCOUNT_DELETION_PENDING"') == 2
    assert '"code": "ACCOUNT_ACCESS_RESTRICTED"' in source
