"""Generate API_REGISTRY.json directly from the mounted local QA FastAPI app routes."""
from __future__ import annotations

from collections import defaultdict
import json
import os
from pathlib import Path
import sys
import tempfile
from typing import Any

from fastapi.routing import APIRoute

REPO_ROOT = Path(__file__).resolve().parent.parent
QA_SERVER_DIR = REPO_ROOT / "Health-Tribe-App-device-qa" / "qa_server"
for p in (str(REPO_ROOT), str(QA_SERVER_DIR)):
    if p not in sys.path:
        sys.path.insert(0, p)


def _classify_route(path: str) -> dict[str, Any]:
    if path.startswith("/api/v1/support/customer"):
        return {
            "service_ownership": "customer_support",
            "auth_roles": ["CUSTOMER"],
            "qa_only": False,
            "canonical_dependency": "canonical customer support gateway (/api/v1/support/customer/*)",
        }
    if path.startswith("/api/v1/support/admin"):
        return {
            "service_ownership": "customer_support",
            "auth_roles": [
                "OPERATIONS_ADMIN",
                "SUPPORT_SUPERVISOR",
                "CUSTOMER_CARE",
                "FINANCE_ADMIN",
                "COMPLIANCE_OFFICER",
                "TECHNICAL_ADMIN",
                "SUPER_ADMIN",
            ],
            "qa_only": False,
            "canonical_dependency": "canonical support admin & resolution APIs (/api/v1/support/admin/*)",
        }
    if path.startswith("/api/v1/support/partners"):
        return {
            "service_ownership": "customer_support",
            "auth_roles": ["PARTNER_ADMIN", "PARTNER_AGENT", "OPERATIONS_ADMIN", "SUPPORT_SUPERVISOR"],
            "qa_only": False,
            "canonical_dependency": "canonical partner case & SLA APIs (/api/v1/support/partners/*)",
        }
    if path.startswith("/api/v1/support"):
        return {
            "service_ownership": "customer_support",
            "auth_roles": ["CUSTOMER", "INTERNAL_ADMIN"],
            "qa_only": False,
            "canonical_dependency": "canonical customer support attachment & messaging routes",
        }
    if path.startswith("/api/commerce/admin") or path.startswith("/api/commerce/webhooks"):
        return {
            "service_ownership": "commerce_qa_simulator",
            "auth_roles": ["OPERATIONS_ADMIN", "SUPER_ADMIN", "PARTNER_ADMIN"]
            if path.startswith("/api/commerce/admin")
            else ["SHOPIFY_HMAC"],
            "qa_only": True,
            "canonical_dependency": "Shopify connector & admin catalogue/fulfilment webhook adapter",
        }
    if path.startswith("/api/commerce") or path.startswith("/api/wallet"):
        return {
            "service_ownership": "commerce",
            "auth_roles": ["CUSTOMER"],
            "qa_only": False,
            "canonical_dependency": "canonical commerce, cart, checkout, payment, order & wallet APIs",
        }
    if path.startswith("/api/auth"):
        return {
            "service_ownership": "qa_synthetic_auth",
            "auth_roles": ["PUBLIC_QA_ONLY"],
            "qa_only": True,
            "canonical_dependency": "Cognito OTP & JWT session lifecycle in production",
        }
    if path.startswith("/local-storage") or path.startswith("/qa-media"):
        return {
            "service_ownership": "qa_sandbox_media_storage",
            "auth_roles": ["PRESIGNED_LOCAL_QA"],
            "qa_only": True,
            "canonical_dependency": "S3 presigned object storage & CDN",
        }
    return {
        "service_ownership": "discover_health_qa",
        "auth_roles": ["CUSTOMER"],
        "qa_only": True,
        "canonical_dependency": "canonical Discover feed, Stories, Challenges, Health sync & profile APIs",
    }


def generate_api_registry(
    base_url: str = "http://192.168.1.16:8765",
    *,
    output_path: Path | None = None,
) -> dict[str, Any]:
    with tempfile.TemporaryDirectory(prefix="ht_openapi_reg_") as td:
        tmp = Path(td)
        old_env = {
            "HT_SUPPORT_REF_DB": os.environ.get("HT_SUPPORT_REF_DB"),
            "HT_SUPPORT_SANDBOX_DIR": os.environ.get("HT_SUPPORT_SANDBOX_DIR"),
            "HT_QA_COMMERCE_STATE_PATH": os.environ.get("HT_QA_COMMERCE_STATE_PATH"),
            "HT_QA_HEALTH_STATE_PATH": os.environ.get("HT_QA_HEALTH_STATE_PATH"),
            "HT_QA_FORME_DEMO_PATH": os.environ.get("HT_QA_FORME_DEMO_PATH"),
        }
        os.environ["HT_SUPPORT_REF_DB"] = str(tmp / "reg_support.db")
        os.environ["HT_SUPPORT_SANDBOX_DIR"] = str(tmp / "sandbox")
        os.environ["HT_QA_COMMERCE_STATE_PATH"] = str(tmp / "commerce.json")
        os.environ["HT_QA_HEALTH_STATE_PATH"] = str(tmp / "health.json")
        os.environ["HT_QA_FORME_DEMO_PATH"] = str(tmp / "forme.json")
        try:
            import run_qa_backend

            app = run_qa_backend._build_qa_app()
        finally:
            for k, v in old_env.items():
                if v is None:
                    os.environ.pop(k, None)
                else:
                    os.environ[k] = v

    openapi_schema = app.openapi()
    openapi_paths = sorted((openapi_schema.get("paths") or {}).keys())

    routes: list[dict[str, Any]] = []
    by_service: dict[str, int] = defaultdict(int)
    for route in app.routes:
        if not isinstance(route, APIRoute):
            continue
        meta = _classify_route(route.path)
        methods = sorted(m for m in (route.methods or set()) if m not in {"HEAD", "OPTIONS"})
        by_service[meta["service_ownership"]] += 1
        routes.append(
            {
                "path": route.path,
                "methods": methods,
                "name": route.name,
                "service_ownership": meta["service_ownership"],
                "auth_roles": meta["auth_roles"],
                "qa_only": meta["qa_only"],
                "local_url": f"{base_url.rstrip('/')}{route.path}",
                "canonical_dependency": meta["canonical_dependency"],
            }
        )

    routes.sort(key=lambda r: (r["path"], ",".join(r["methods"])))
    support_routes = [r for r in routes if r["service_ownership"] == "customer_support"]
    commerce_routes = [
        r
        for r in routes
        if r["service_ownership"] in {"commerce", "commerce_qa_simulator"}
    ]

    registry = {
        "local_base_url": base_url.rstrip("/"),
        "web_admin_preview_url": "http://127.0.0.1:4173",
        "total_mounted_routes": len(routes),
        "support_route_count": len(support_routes),
        "commerce_route_count": len(commerce_routes),
        "counts_by_service": dict(sorted(by_service.items())),
        "openapi_path_count": len(openapi_paths),
        "support_openapi_paths": [p for p in openapi_paths if p.startswith("/api/v1/support")],
        "commerce_openapi_paths": [
            p for p in openapi_paths if p.startswith("/api/commerce") or p.startswith("/api/wallet")
        ],
        "routes": routes,
    }

    if output_path is not None:
        output_path.parent.mkdir(parents=True, exist_ok=True)
        output_path.write_text(json.dumps(registry, indent=2), encoding="utf-8")
    return registry


if __name__ == "__main__":
    out = Path(
        sys.argv[1]
        if len(sys.argv) > 1
        else str(REPO_ROOT / "Handover/HealthTribe_Unified_E2E_Hardened_Final/API_REGISTRY.json")
    )
    reg = generate_api_registry(output_path=out)
    print(
        f"GENERATED_API_REGISTRY total={reg['total_mounted_routes']} "
        f"support={reg['support_route_count']} commerce={reg['commerce_route_count']} path={out}"
    )
