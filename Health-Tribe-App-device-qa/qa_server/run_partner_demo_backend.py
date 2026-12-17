"""Standalone Isolated Partner Demo QA Server Launcher.

Leaves all pre-existing interactive founder QA files (`qa_commerce_state.json`,
`qa_health_state.json`, `qa_device_uat.db`, `qa_forme_demo.json`) untouched by
routing all state inside `Health-Tribe-App-device-qa/qa_server/partner_demo_state/`.

Usage:
  ./shopify/.venv/bin/python Health-Tribe-App-device-qa/qa_server/run_partner_demo_backend.py
"""
from __future__ import annotations

import os
from pathlib import Path
import shutil
import sys

QA_SERVER_DIR = Path(__file__).resolve().parent
DEMO_STATE_DIR = QA_SERVER_DIR / "partner_demo_state"
DEMO_STATE_DIR.mkdir(parents=True, exist_ok=True)

# Isolate every stateful file BEFORE importing run_qa_backend or commerce_qa
_COMMERCE_STATE = DEMO_STATE_DIR / "partner_demo_commerce_state.json"
_HEALTH_STATE = DEMO_STATE_DIR / "partner_demo_health_state.json"
_FORME_DEMO = DEMO_STATE_DIR / "partner_demo_forme.json"
_SUPPORT_DB = DEMO_STATE_DIR / "partner_demo_uat.db"
_SANDBOX_DIR = DEMO_STATE_DIR / "sandbox"
_EXT_STATE = DEMO_STATE_DIR / "partner_demo_ext_state.json"

os.environ.setdefault("HT_QA_COMMERCE_STATE_PATH", str(_COMMERCE_STATE))
os.environ.setdefault("HT_QA_HEALTH_STATE_PATH", str(_HEALTH_STATE))
os.environ.setdefault("HT_QA_FORME_DEMO_PATH", str(_FORME_DEMO))
os.environ.setdefault("HT_SUPPORT_REF_DB", str(_SUPPORT_DB))
os.environ.setdefault("HT_SUPPORT_SANDBOX_DIR", str(_SANDBOX_DIR))

if not _FORME_DEMO.exists() and (QA_SERVER_DIR / "qa_forme_demo.json").exists():
    shutil.copy2(QA_SERVER_DIR / "qa_forme_demo.json", _FORME_DEMO)

if str(QA_SERVER_DIR) not in sys.path:
    sys.path.insert(0, str(QA_SERVER_DIR))

from partner_demo_qa import (  # noqa: E402
    register_partner_demo_routes,
    seed_partner_demo_commerce_state,
    seed_partner_demo_support_state,
)
import run_qa_backend  # noqa: E402


def build_partner_demo_app():
    seed_partner_demo_commerce_state(_COMMERCE_STATE)
    app = run_qa_backend._build_qa_app()
    seed_partner_demo_support_state(app, _COMMERCE_STATE)
    register_partner_demo_routes(
        app,
        run_qa_backend._resolve_qa_user,
        ext_state_path=_EXT_STATE,
    )
    return app


if __name__ == "__main__":
    import uvicorn

    port = int(os.environ.get("HT_SUPPORT_PORT", str(run_qa_backend.PORT)))
    app = build_partner_demo_app()
    print(
        f"PARTNER_DEMO_QA_BACKEND: http://0.0.0.0:{port} STATE_DIR={DEMO_STATE_DIR}",
        flush=True,
    )
    uvicorn.run(app, host="0.0.0.0", port=port, log_level="info")
