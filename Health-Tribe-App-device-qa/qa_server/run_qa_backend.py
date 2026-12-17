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
from typing import Any, Dict, Optional

from fastapi import Header, HTTPException, Request, Response

QA_ROOT = Path(__file__).resolve().parent.parent
REPO_ROOT = QA_ROOT.parent
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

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
        "mobile": "+919999999991",
        "full_name": "QA Customer One",
        "username": "qa_customer_1",
        "contact_ref": "cref-cust-demo-1",
        "contact_masked": "•••• 4821",
    },
    "cust-token-2": {
        "user_id": "cust-demo-2",
        "access_token": "cust-token-2",
        "refresh_token": "cust-refresh-2",
        "mobile": "+919999999992",
        "full_name": "QA Customer Two",
        "username": "qa_customer_2",
        "contact_ref": "cref-cust-demo-2",
        "contact_masked": "•••• 9910",
    },
}


def _resolve_qa_user(authorization: Optional[str]) -> Dict[str, Any]:
    if not authorization or not authorization.startswith("Bearer "):
        raise HTTPException(status_code=401, detail="Authentication required")
    token = authorization.replace("Bearer ", "", 1).strip()
    user = _QA_USERS.get(token)
    if user is None:
        raise HTTPException(status_code=401, detail="Invalid QA token")
    return user


def _build_qa_app():
    app = build_local_reference_app(DB_PATH, SANDBOX_DIR, PORT)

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
        key = "cust-token-2" if mobile.endswith("2") else "cust-token-1"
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

    @app.post("/api/auth/refresh")
    async def qa_refresh(request: Request) -> Dict[str, Any]:
        payload = await request.json()
        rt = str(payload.get("refresh_token", "")).strip()
        key = "cust-token-2" if rt == "cust-refresh-2" else "cust-token-1"
        u = _QA_USERS[key]
        return {
            "access_token": u["access_token"],
            "refresh_token": u["refresh_token"],
            "expires_in": 86400,
            "user": {"id": u["user_id"]},
        }

    @app.post("/api/auth/logout")
    @app.post("/auth/logout")
    async def qa_logout() -> Dict[str, Any]:
        return {"success": True}

    @app.get("/api/auth/session")
    async def qa_session(
        authorization: Optional[str] = Header(default=None),
    ) -> Dict[str, Any]:
        u = _resolve_qa_user(authorization)
        return {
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
