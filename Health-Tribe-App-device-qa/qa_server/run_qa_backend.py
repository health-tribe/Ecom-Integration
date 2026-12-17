"""Isolated Device QA Backend Runner for Health-Tribe-App-device-qa.

Wraps `qa_tools.local_support_ref_server.build_local_reference_app` without
modifying `qa_tools/` or `customer_support/`, binds to 0.0.0.0:8765 so the
physical iPhone on LAN can connect, rewrites loopback upload URLs to the
reachable Host header, and provides synthetic QA auth/profile/onboarding routes.
"""
import json
import os
from pathlib import Path
import sys
from typing import Any, Dict, List, Optional
import uuid

from fastapi import Header, HTTPException, Request, Response

QA_ROOT = Path(__file__).resolve().parent.parent
REPO_ROOT = QA_ROOT.parent
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from customer_support.domain.enums import PrincipalType, SupportRole
from customer_support.domain.models import SupportPrincipal
from qa_tools.local_support_ref_server import build_local_reference_app

for _env_key in ("HT_ENV", "APP_ENV", "FLAVOR", "ENVIRONMENT"):
    _val = (os.environ.get(_env_key) or "").strip().lower()
    if _val in {"prod", "production", "staging", "stage"}:
        raise RuntimeError(
            f"Refusing to boot QA synthetic auth/backend server in {_env_key}={_val!r}"
        )

PORT = int(os.environ.get("HT_SUPPORT_PORT", "8765"))
DB_PATH = Path(
    os.environ.get(
        "HT_SUPPORT_REF_DB",
        str(QA_ROOT / "qa_server" / "qa_device_uat.db"),
    )
)
SANDBOX_DIR = Path(
    os.environ.get(
        "HT_SUPPORT_SANDBOX_DIR",
        str(QA_ROOT / "qa_server" / "sandbox"),
    )
)

_QA_USERS: Dict[str, Dict[str, Any]] = {
    "cust-token-1": {
        "user_id": "cust-demo-1",
        "access_token": "cust-token-1",
        "refresh_token": "cust-refresh-1",
        "email": "cust1@qa.healthtribe.local",
        "mobile": "+919999999991",
        "full_name": "QA Customer One",
        "username": "qa_customer_1",
        "contact_ref": "cref-cust-demo-1",
        "contact_masked": "•••• 4821",
        "roles": ["user"],
        "partner_ids": [],
        "principal_type": PrincipalType.CUSTOMER,
        "support_role": SupportRole.CUSTOMER,
    },
    "partner-demo-token-1": {
        "user_id": "cust-partner-demo-1",
        "access_token": "partner-demo-token-1",
        "refresh_token": "partner-demo-refresh-1",
        "email": "demo@qa.healthtribe.local",
        "mobile": "+919999999998",
        "full_name": "Aarav Mehta",
        "username": "aarav_partner_demo",
        "contact_ref": "cref-partner-demo-1",
        "contact_masked": "•••• 9998",
        "roles": ["user"],
        "partner_ids": [],
        "principal_type": PrincipalType.CUSTOMER,
        "support_role": SupportRole.CUSTOMER,
    },
    "cust-token-2": {
        "user_id": "cust-demo-2",
        "access_token": "cust-token-2",
        "refresh_token": "cust-refresh-2",
        "email": "cust2@qa.healthtribe.local",
        "mobile": "+919999999992",
        "full_name": "QA Customer Two",
        "username": "qa_customer_2",
        "contact_ref": "cref-cust-demo-2",
        "contact_masked": "•••• 9910",
        "roles": ["user"],
        "partner_ids": [],
        "principal_type": PrincipalType.CUSTOMER,
        "support_role": SupportRole.CUSTOMER,
    },
    "ops-token-1": {
        "user_id": "ops-1",
        "access_token": "ops-token-1",
        "refresh_token": "ops-refresh-1",
        "email": "ops@qa.healthtribe.local",
        "mobile": "+919999990001",
        "full_name": "QA Operations Admin",
        "username": "qa_ops_admin",
        "contact_ref": None,
        "contact_masked": None,
        "roles": ["operations_admin", "admin"],
        "partner_ids": [],
        "principal_type": PrincipalType.ADMIN,
        "support_role": SupportRole.OPERATIONS_ADMIN,
    },
    "care-token-1": {
        "user_id": "care-1",
        "access_token": "care-token-1",
        "refresh_token": "care-refresh-1",
        "email": "care@qa.healthtribe.local",
        "mobile": "+919999990002",
        "full_name": "QA Customer Care Agent",
        "username": "qa_care_agent",
        "contact_ref": None,
        "contact_masked": None,
        "roles": ["customer_care"],
        "partner_ids": [],
        "principal_type": PrincipalType.ADMIN,
        "support_role": SupportRole.CUSTOMER_CARE,
    },
    "fin-token-1": {
        "user_id": "fin-1",
        "access_token": "fin-token-1",
        "refresh_token": "fin-refresh-1",
        "email": "finance@qa.healthtribe.local",
        "mobile": "+919999990003",
        "full_name": "QA Finance Admin",
        "username": "qa_finance_admin",
        "contact_ref": None,
        "contact_masked": None,
        "roles": ["finance_admin"],
        "partner_ids": [],
        "principal_type": PrincipalType.ADMIN,
        "support_role": SupportRole.FINANCE_ADMIN,
    },
    "partner-forme-token-1": {
        "user_id": "partner-forme-admin-1",
        "access_token": "partner-forme-token-1",
        "refresh_token": "partner-forme-refresh-1",
        "email": "partner-forme@qa.healthtribe.local",
        "mobile": "+919999990004",
        "full_name": "FORME Partner Admin",
        "username": "qa_partner_forme",
        "contact_ref": None,
        "contact_masked": None,
        "roles": ["partner_admin"],
        "partner_ids": ["partner-forme"],
        "principal_type": PrincipalType.PARTNER,
        "support_role": SupportRole.PARTNER_ADMIN,
    },
    "super-token-1": {
        "user_id": "super-1",
        "access_token": "super-token-1",
        "refresh_token": "super-refresh-1",
        "email": "super@qa.healthtribe.local",
        "mobile": "+919999990005",
        "full_name": "QA Super Admin",
        "username": "qa_super_admin",
        "contact_ref": None,
        "contact_masked": None,
        "roles": ["super_admin", "admin"],
        "partner_ids": [],
        "principal_type": PrincipalType.ADMIN,
        "support_role": SupportRole.SUPER_ADMIN,
    },
}

_QA_REFRESH_TO_USER: Dict[str, str] = {
    str(u["refresh_token"]): k for k, u in _QA_USERS.items()
}
_QA_EMAIL_TO_USER: Dict[str, str] = {
    str(u["email"]).lower(): k for k, u in _QA_USERS.items()
}
_QA_DYNAMIC_TOKENS: Dict[str, str] = {}
_QA_REVOKED_TOKENS: set = set()
_QA_DEV_PASSWORD = os.environ.get("HT_QA_LOGIN_PASS", "qa-local-123")


def _resolve_qa_user(authorization: Optional[str]) -> Dict[str, Any]:
    if not authorization or not authorization.startswith("Bearer "):
        raise HTTPException(status_code=401, detail="Authentication required")
    token = authorization.replace("Bearer ", "", 1).strip()
    if token in _QA_REVOKED_TOKENS:
        raise HTTPException(status_code=401, detail="Session logged out")
    base_key = _QA_DYNAMIC_TOKENS.get(token, token)
    user = _QA_USERS.get(base_key)
    if user is None:
        raise HTTPException(status_code=401, detail="Invalid QA token")
    return user


def _build_qa_app():
    app = build_local_reference_app(DB_PATH, SANDBOX_DIR, PORT)

    def _issue_session_for(base_key: str, *, rotate_access: bool = True) -> Dict[str, Any]:
        u = _QA_USERS[base_key]
        access_tok = (
            f"{base_key}-sess-{uuid.uuid4().hex[:10]}" if rotate_access else str(u["access_token"])
        )
        if rotate_access:
            _QA_DYNAMIC_TOKENS[access_tok] = base_key
            refs = getattr(app.state, "qa_support_refs", {})
            principals = refs.get("principals")
            ident = refs.get("ident")
            pr = SupportPrincipal(
                actor_id=str(u["user_id"]),
                actor_type=u["principal_type"],
                role=u["support_role"],
                partner_ids=frozenset(u["partner_ids"]),
                session_epoch=f"ep-{u['user_id']}" if u["principal_type"] == PrincipalType.CUSTOMER else None,
            )
            if isinstance(principals, dict):
                principals[f"Bearer {access_tok}"] = pr
            if ident is not None and hasattr(ident, "register_token"):
                ident.register_token(access_tok, pr)
        return {
            "success": True,
            "access_token": access_tok,
            "refresh_token": u["refresh_token"],
            "expires_in": 86400,
            "token_type": "bearer",
            "roles": list(u["roles"]),
            "partner_ids": list(u["partner_ids"]),
            "session": {
                "access_token": access_tok,
                "refresh_token": u["refresh_token"],
            },
            "user": {
                "id": u["user_id"],
                "email": u["email"],
                "phone": u["mobile"],
                "full_name": u["full_name"],
                "partner_ids": list(u["partner_ids"]),
                "user_metadata": {"full_name": u["full_name"]},
            },
            "profile": {
                "id": u["user_id"],
                "email": u["email"],
                "full_name": u["full_name"],
                "username": u["username"],
                "mobile_no": u["mobile"],
                "partner_ids": list(u["partner_ids"]),
                "contact_ref": u["contact_ref"],
                "contact_masked": u["contact_masked"],
            },
        }

    @app.middleware("http")
    async def rewrite_upload_host_middleware(request: Request, call_next):
        response = await call_next(request)
        if request.url.path.endswith("/upload-url") and 200 <= response.status_code < 300:
            body = b""
            async for chunk in response.body_iterator:
                body += chunk
            host = request.headers.get("host", f"127.0.0.1:{PORT}")
            text = body.decode("utf-8", errors="replace").replace(
                f"http://127.0.0.1:{PORT}",
                f"http://{host}",
            )
            headers = dict(response.headers)
            headers.pop("content-length", None)
            return Response(
                content=text,
                status_code=response.status_code,
                headers=headers,
                media_type=response.media_type,
            )
        return response

    @app.post("/api/auth/send-otp")
    @app.post("/api/messaging/otp/send")
    async def qa_send_otp(request: Request) -> Dict[str, Any]:
        payload = await request.json()
        return {
            "success": True,
            "message": "QA OTP ready (enter 123456)",
            "mobile": payload.get("mobile", ""),
        }

    @app.post("/api/auth/verify-otp")
    @app.post("/api/messaging/otp/verify")
    async def qa_verify_otp(request: Request) -> Dict[str, Any]:
        payload = await request.json()
        mobile = str(payload.get("mobile", "")).strip()
        otp = str(payload.get("otp", "")).strip()
        if len(otp) < 4:
            raise HTTPException(status_code=400, detail="Invalid QA OTP")
        if mobile.endswith("8"):
            key = "partner-demo-token-1"
        elif mobile.endswith("2"):
            key = "cust-token-2"
        else:
            key = "cust-token-1"
        u = _QA_USERS[key]
        return {
            "success": True,
            "access_token": u["access_token"],
            "refresh_token": u["refresh_token"],
            "expires_in": 86400,
            "token_type": "bearer",
            "user": {
                "id": u["user_id"],
                "phone": u["mobile"],
                "user_metadata": {"full_name": u["full_name"]},
            },
            "profile": {
                "id": u["user_id"],
                "full_name": u["full_name"],
                "username": u["username"],
                "mobile_no": u["mobile"],
                "contact_ref": u["contact_ref"],
                "contact_masked": u["contact_masked"],
            },
        }

    @app.post("/api/auth/login")
    async def qa_login(request: Request) -> Dict[str, Any]:
        payload = await request.json()
        email = str(payload.get("email", "")).strip().lower()
        password = str(payload.get("password", ""))
        base_key = _QA_EMAIL_TO_USER.get(email)
        if not base_key or password != _QA_DEV_PASSWORD:
            raise HTTPException(status_code=401, detail="Invalid QA email or password")
        return _issue_session_for(base_key, rotate_access=True)

    @app.post("/api/auth/refresh")
    async def qa_refresh(request: Request) -> Dict[str, Any]:
        payload = await request.json()
        rt = str(payload.get("refresh_token", "")).strip()
        base_key = _QA_REFRESH_TO_USER.get(rt)
        if not base_key:
            raise HTTPException(status_code=401, detail="Invalid or expired QA refresh token")
        return _issue_session_for(base_key, rotate_access=True)

    @app.post("/api/auth/logout")
    @app.post("/auth/logout")
    async def qa_logout(authorization: Optional[str] = Header(default=None)) -> Dict[str, Any]:
        if authorization and authorization.startswith("Bearer "):
            tok = authorization.replace("Bearer ", "", 1).strip()
            # Only revoke dynamically minted session tokens so shared static reference tokens remain reusable.
            if tok in _QA_DYNAMIC_TOKENS:
                _QA_REVOKED_TOKENS.add(tok)
                refs = getattr(app.state, "qa_support_refs", {})
                principals = refs.get("principals")
                if isinstance(principals, dict):
                    principals.pop(f"Bearer {tok}", None)
                ident = refs.get("ident")
                if ident is not None and hasattr(ident, "_tokens"):
                    ident._tokens.pop(tok, None)
        return {"success": True}

    @app.get("/api/auth/session")
    async def qa_session(
        authorization: Optional[str] = Header(default=None),
    ) -> Dict[str, Any]:
        u = _resolve_qa_user(authorization)
        return {
            "user_id": u["user_id"],
            "roles": list(u["roles"]),
            "partner_ids": list(u["partner_ids"]),
            "user": {
                "id": u["user_id"],
                "email": u["email"],
                "phone": u["mobile"],
                "full_name": u["full_name"],
                "partner_ids": list(u["partner_ids"]),
                "user_metadata": {"full_name": u["full_name"]},
            },
            "profile": {
                "id": u["user_id"],
                "email": u["email"],
                "full_name": u["full_name"],
                "username": u["username"],
                "mobile_no": u["mobile"],
                "partner_ids": list(u["partner_ids"]),
                "contact_ref": u["contact_ref"],
                "contact_masked": u["contact_masked"],
            },
        }

    @app.get("/api/users-v2/profile")
    async def qa_profile(
        authorization: Optional[str] = Header(default=None),
    ) -> Dict[str, Any]:
        u = _resolve_qa_user(authorization)
        return {
            "id": u["user_id"],
            "full_name": u["full_name"],
            "username": u["username"],
            "mobile_no": u["mobile"],
            "contact_ref": u["contact_ref"],
            "contact_masked": u["contact_masked"],
        }

    @app.get("/api/v1/me/onboarding")
    async def qa_onboarding(
        authorization: Optional[str] = Header(default=None),
    ) -> Dict[str, Any]:
        _resolve_qa_user(authorization)
        return {
            "success": True,
            "progress": {
                "ver": 2,
                "answered_count": 10,
                "total_count": 10,
                "completed": True,
            },
            "tribe_matches": [
                {
                    "archetype_key": "metabolic_rebuilder",
                    "tribe_id": "tribe-official-1",
                    "tribe_name": "Health Tribe Official",
                    "match_percentage": 96.0,
                    "match_rank": 1,
                    "recommended": True,
                }
            ],
        }

    @app.get("/api/tribes/me")
    async def qa_my_tribes(
        authorization: Optional[str] = Header(default=None),
    ):
        _resolve_qa_user(authorization)
        return [
            {
                "id": "tribe-official-1",
                "name": "Health Tribe Official",
                "description": "QA Official Tribe",
                "is_official": True,
                "role": "member",
                "status": "active",
            }
        ]

    from commerce_qa import register_qa_commerce_routes
    from discover_health_qa import register_qa_discover_health_routes
    from seed_forme_demo import apply_forme_support_attribution, seed_forme_demo

    seed_forme_demo()
    apply_forme_support_attribution()
    register_qa_commerce_routes(app, _resolve_qa_user)
    register_qa_discover_health_routes(app, _resolve_qa_user)

    return app


if __name__ == "__main__":
    import uvicorn

    app = _build_qa_app()
    print(f"QA_DEVICE_BACKEND: http://0.0.0.0:{PORT} DB={DB_PATH}", flush=True)
    uvicorn.run(app, host="0.0.0.0", port=PORT, log_level="info")
