"""Isolated verification tests for Health-Tribe-App-device-qa unified QA extensions."""
from __future__ import annotations

import hashlib
import importlib
from pathlib import Path
import sys
from fastapi.testclient import TestClient

REPO_ROOT = Path(__file__).resolve().parents[2]
QA_SERVER_DIR = REPO_ROOT / "Health-Tribe-App-device-qa" / "qa_server"
if str(QA_SERVER_DIR) not in sys.path:
    sys.path.insert(0, str(QA_SERVER_DIR))


def test_unified_qa_backend_journeys_and_isolation(tmp_path: Path, monkeypatch) -> None:
    # Snapshot baseline interactive QA file hashes to confirm zero mutations.
    protected = [
        QA_SERVER_DIR / "qa_commerce_state.json",
        QA_SERVER_DIR / "qa_health_state.json",
        QA_SERVER_DIR / "qa_device_uat.db",
        QA_SERVER_DIR / "qa_forme_demo.json",
    ]
    before_hashes = {
        p.name: hashlib.sha256(p.read_bytes()).hexdigest()
        for p in protected
    }

    monkeypatch.setenv("HT_SUPPORT_REF_DB", str(tmp_path / "qa_test.db"))
    monkeypatch.setenv("HT_SUPPORT_SANDBOX_DIR", str(tmp_path / "sandbox"))
    monkeypatch.setenv("HT_QA_COMMERCE_STATE_PATH", str(tmp_path / "commerce_state.json"))
    monkeypatch.setenv("HT_QA_HEALTH_STATE_PATH", str(tmp_path / "health_state.json"))
    monkeypatch.setenv("HT_QA_FORME_DEMO_PATH", str(tmp_path / "forme_demo.json"))
    monkeypatch.setenv("HT_QA_UNIFIED_EXTRAS_PATH", str(tmp_path / "extras_state.json"))

    import run_qa_backend

    importlib.reload(run_qa_backend)
    app = run_qa_backend._build_qa_app()
    client = TestClient(app)
    ext_client = client

    # 1. Health & feature flags
    h = client.get("/health")
    assert h.status_code == 200 and h.json()["status"] == "ok"
    ff = client.get("/api/config/features")
    assert ff.status_code == 200 and ff.json()["discover_products_enabled"] is True

    # 2. Local auth (Customer 1, Customer 2, Ops Admin)
    l1 = client.post("/api/auth/login", json={"email": "cust1@qa.healthtribe.local", "password": "qa-local-123"})
    l2 = client.post("/api/auth/login", json={"email": "cust2@qa.healthtribe.local", "password": "qa-local-123"})
    assert l1.status_code == 200 and l2.status_code == 200
    h1 = {"Authorization": f"Bearer {l1.json()['access_token']}"}
    h2 = {"Authorization": f"Bearer {l2.json()['access_token']}"}

    # 3. Discover, Products, Orders & Customer Support
    prods = client.get("/api/commerce/products", headers=h1)
    assert prods.status_code == 200 and len(prods.json().get("items", prods.json().get("products", []))) > 0
    orders = client.get("/api/commerce/orders", headers=h1)
    assert orders.status_code == 200

    # 4. KliK Nutrition, YAP Simulated Voice/Chat, Meals, Wallet & Notifications (isolated per user)
    diary1 = ext_client.get("/api/nutrition/diary", headers=h1)
    assert diary1.status_code == 200 and len(diary1.json()["meals"]["breakfast"]) >= 1

    voice = ext_client.post("/api/nutrition/parse-voice", headers=h1, json={"text": "2 boiled eggs and coffee"})
    assert voice.status_code == 200
    assert voice.json()["simulated_qa_inference"] is True
    assert len(voice.json()["items"]) == 2

    created_meal = ext_client.post(
        "/api/nutrition/meals",
        headers=h1,
        json={"client_key": "idem-k1", "meal_type": "lunch", "items": voice.json()["items"]},
    )
    assert created_meal.status_code == 200
    meal_id = created_meal.json()["meal_id"]
    # Customer 2 must NOT read Customer 1's grouped meal
    assert ext_client.get(f"/api/nutrition/meals/{meal_id}", headers=h2).status_code == 404

    # 5. Official challenge rewards disabled for running & 1000:1 wallet conversion preserved
    rw = ext_client.get("/api/challenges-v2/official/chg-qa-run-1/rewards", headers=h1)
    assert rw.status_code == 200 and rw.json()["is_reward_enabled"] is False
    conv = ext_client.get("/api/wallet/conversion", headers=h1)
    assert conv.status_code == 200 and conv.json()["silver_per_gold"] == 1000

    # 6. Push register/unregister tracks per-account isolation with zero remote dispatch
    reg1 = ext_client.post("/api/push/register", headers=h1, json={"token": "dev-tok-1", "platform": "ios"})
    assert reg1.status_code == 200 and reg1.json()["remote_dispatch_disabled"] is True
    reg2 = ext_client.post("/api/push/register", headers=h2, json={"token": "dev-tok-1", "platform": "ios"})
    assert reg2.status_code == 200 and reg2.json()["reassigned"] is True

    # Verify interactive QA files untouched
    after_hashes = {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in protected}
    assert before_hashes == after_hashes
