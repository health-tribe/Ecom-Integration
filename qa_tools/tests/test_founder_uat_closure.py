"""Isolated Founder UAT Functional Closure E2E Suite (Parts A, C, D, E)."""
from __future__ import annotations

import importlib
import sys
from pathlib import Path
from fastapi.testclient import TestClient

REPO_ROOT = Path(__file__).resolve().parents[2]
QA_SERVER_DIR = REPO_ROOT / "Health-Tribe-App-device-qa" / "qa_server"
if str(QA_SERVER_DIR) not in sys.path:
    sys.path.insert(0, str(QA_SERVER_DIR))


def _client_and_headers(tmp_path: Path, monkeypatch, email: str = "cust1@qa.healthtribe.local"):
    monkeypatch.delenv("GEMINI_API_KEY", raising=False)
    monkeypatch.setenv("HT_SUPPORT_REF_DB", str(tmp_path / "qa_uat_closure.db"))
    monkeypatch.setenv("HT_SUPPORT_SANDBOX_DIR", str(tmp_path / "sandbox"))
    monkeypatch.setenv("HT_QA_COMMERCE_STATE_PATH", str(tmp_path / "commerce.json"))
    monkeypatch.setenv("HT_QA_HEALTH_STATE_PATH", str(tmp_path / "health.json"))
    monkeypatch.setenv("HT_QA_FORME_DEMO_PATH", str(tmp_path / "forme.json"))
    monkeypatch.setenv("HT_QA_UNIFIED_EXTRAS_PATH", str(tmp_path / "extras.json"))

    import run_qa_backend

    importlib.reload(run_qa_backend)
    app = run_qa_backend._build_qa_app()
    client = TestClient(app)
    login = client.post("/api/auth/login", json={"email": email, "password": "qa-local-123"})
    assert login.status_code == 200
    headers = {"Authorization": f"Bearer {login.json()['access_token']}"}
    return client, headers


def test_part_a_besan_roti_dahi_dal_gavar_sabji_english_hinglish_devanagari(tmp_path: Path, monkeypatch) -> None:
    client, headers = _client_and_headers(tmp_path, monkeypatch)

    cases = [
        "Besan ki roti, dahi, 1 katori daal, and gavar sabji",
        "aaj maine 2 besan ki roti, dahi, 1 katori dal aur gavar sabji khai",
        "आज मैंने बेसन की रोटी, दही, एक कटोरी दाल और गवार सब्जी खाई",
    ]
    for prompt in cases:
        res = client.post("/api/nutrition/parse-voice", headers=headers, json={"text": prompt})
        assert res.status_code == 200
        items = res.json()["items"]
        names = [it["name"].lower() for it in items]
        assert any("besan" in n for n in names), f"Missing besan ki roti in {names} for {prompt}"
        assert not any("whole wheat roti" in n for n in names), f"Silent substitution to whole wheat roti in {names}"
        assert any("dahi" in n or "curd" in n for n in names), f"Omitted dahi in {names}"
        assert any("dal" in n or "daal" in n for n in names), f"Missing dal in {names}"
        assert any("gavar" in n for n in names), f"Missing/substituted gavar sabji in {names}"
        assert not any("mixed vegetable" in n for n in names), f"Silent substitution to mixed veg in {names}"

    # Multi-item negation check
    neg = client.post("/api/nutrition/parse-voice", headers=headers, json={"text": "Actually दो रोटी नहीं, एक रोटी खाई थी"}).json()
    assert len(neg["items"]) == 1
    assert neg["items"][0]["quantity"] == 1.0


def test_part_c_diary_idempotency_and_saved_meals_isolation(tmp_path: Path, monkeypatch) -> None:
    client, headers = _client_and_headers(tmp_path, monkeypatch)

    # Diary payload matches Flutter NutritionLocalStore.saveCompleteMeal nested food_item shape
    payload = {
        "client_entry_id": "client-entry-besan-001",
        "food_item": {
            "name": "Besan ki Roti & Gavar Sabji",
            "calories": 420,
            "protein": 15,
            "carbs": 52,
            "fat": 14,
            "meal_type": "lunch",
            "portion": "2 besan roti + 1 katori gavar sabji",
        },
        "meal_type": "lunch",
        "date": "2026-12-17",
    }
    r1 = client.post("/api/nutrition/diary", headers=headers, json=payload)
    assert r1.status_code == 200
    assert r1.json()["entry"]["calories"] == 420.0

    # Idempotent replay must not duplicate calories or row
    r2 = client.post("/api/nutrition/diary", headers=headers, json=payload)
    assert r2.status_code == 200
    assert r2.json().get("idempotent_replay") is True

    diary = client.get("/api/nutrition/diary?date=2026-12-17", headers=headers).json()
    lunch_entries = diary["meals"]["lunch"]
    matching = [e for e in lunch_entries if e.get("client_entry_id") == "client-entry-besan-001"]
    assert len(matching) == 1
    assert matching[0]["calories"] == 420.0

    # Saved meal template sync without adding a diary entry
    sm = client.post(
        "/api/nutrition/saved-meals",
        headers=headers,
        json={"title": "Besan Lunch Combo", "default_meal_type": "lunch", "total_calories": 420},
    )
    assert sm.status_code == 200
    listed = client.get("/api/nutrition/saved-meals", headers=headers).json()
    assert any(m["title"] == "Besan Lunch Combo" for m in listed["items"])
    diary_after = client.get("/api/nutrition/diary?date=2026-12-17", headers=headers).json()
    assert len(diary_after["meals"]["lunch"]) == len(lunch_entries)


def test_part_d_meal_plans_and_grocery_lists_endpoints(tmp_path: Path, monkeypatch) -> None:
    client, headers = _client_and_headers(tmp_path, monkeypatch)

    mp = client.post(
        "/api/nutrition/meal-plans",
        headers=headers,
        json={
            "plan_id": "plan-uat-1",
            "version": 1,
            "target_daily_calories": 1800,
            "days": [{"day_number": 1, "meals": {}}],
        },
    )
    assert mp.status_code == 200
    assert mp.json()["plan"]["target_daily_calories"] == 1800

    plans = client.get("/api/nutrition/meal-plans", headers=headers).json()
    assert any(p["plan_id"] == "plan-uat-1" for p in plans["items"])

    gl = client.post(
        "/api/nutrition/grocery-lists",
        headers=headers,
        json={"plan_id": "plan-uat-1", "plan_version": 1, "items": [{"name": "Spinach", "qty": "500 g"}]},
    )
    assert gl.status_code == 200
    got_gl = client.get("/api/nutrition/grocery-lists?plan_id=plan-uat-1", headers=headers).json()
    assert any(it["plan_version"] == 1 for it in got_gl["items"])


def test_part_e_health_sync_read_only_protection_and_challenge_integrity(tmp_path: Path, monkeypatch) -> None:
    client, headers = _client_and_headers(tmp_path, monkeypatch)

    # 1. Sync-hub saves Apple Health metrics incl. HRV & sleep stages without overwriting missing metrics
    sync_res = client.post(
        "/api/health/sync-hub",
        headers=headers,
        json={
            "date": "2026-12-17",
            "steps": 6420,
            "has_steps": True,
            "active_calories": 310,
            "hrv_sdnn_ms": 51.5,
            "sleep_minutes": 410,
            "sleep_stages": {"deep": 70, "rem": 95, "light": 245, "awake": 15},
            "sleep_session_count": 1,
            "source_apps": ["Apple Watch"],
        },
    )
    assert sync_res.status_code == 200
    types = sync_res.json()["metric_types"]
    assert "hrv_sdnn" in types
    assert "sleep" in types
    steps_row = next(v for v in sync_res.json()["vitals"] if v["metric_type"] == "steps")
    assert steps_row["is_manual"] is False

    # 2. Manual overwrite or delete of synced Apple Health record is blocked (403)
    bad_edit = client.post(
        "/api/health/vitals",
        headers=headers,
        json={"metric_type": "steps", "value": 99999, "unit": "count", "source": "manual"},
    )
    assert bad_edit.status_code == 403

    bad_del = client.delete(f"/api/health/vitals/{steps_row['id']}", headers=headers)
    assert bad_del.status_code == 403

    # 3. Manual check-in on step/running official challenge is rejected (E5)
    bad_chk = client.post("/api/challenges-v2/official/daily-10k-steps/check-in", headers=headers)
    assert bad_chk.status_code == 400


def test_final_hardening_ai_failure_no_silent_fallback_and_health_zeros_multisource(
    tmp_path: Path, monkeypatch
) -> None:
    import unified_qa_extensions as uqa

    client, headers = _client_and_headers(tmp_path, monkeypatch)

    class _FailingModels:
        def generate_content(self, **_kwargs):
            raise RuntimeError("503 Service Unavailable")

    class _FailingGeminiClient:
        models = _FailingModels()

    monkeypatch.setattr(uqa, "_gemini_live_client", lambda: _FailingGeminiClient())

    # When live Gemini fails, parse-voice & chat MUST surface retryable error — NEVER silent QA simulation!
    r_voice = client.post(
        "/api/nutrition/parse-voice",
        headers=headers,
        json={"text": "Besan ki roti, dahi, 1 katori daal, and gavar sabji"},
    )
    assert r_voice.status_code == 200
    bv = r_voice.json()
    assert bv["error"] == "live_gemini_unavailable"
    assert bv["retryable"] is True
    assert bv["simulated_qa_inference"] is False

    r_chat = client.post(
        "/api/nutrition/chat",
        headers=headers,
        json={"content": "How much protein is in my besan ki roti lunch?"},
    )
    assert r_chat.status_code == 200
    assert r_chat.json()["error"] == "live_gemini_unavailable"
    assert r_chat.json()["simulated_qa_inference"] is False

    # Health sync-hub preserves meaningful zeros & multi-source attribution
    z_res = client.post(
        "/api/health/sync-hub",
        headers=headers,
        json={
            "date": "2026-12-17",
            "day_key": "2026-12-17",
            "steps": 0,
            "has_steps": True,
            "active_calories": 0.0,
            "has_active_calories": True,
            "distance_meters": 0.0,
            "has_distance": True,
            "source_apps": ["Apple Watch", "iPhone"],
        },
    )
    assert z_res.status_code == 200
    z_body = z_res.json()
    assert "active_calories" in z_body["metric_types"]
    assert "distance" in z_body["metric_types"]
    cal_row = next(v for v in z_body["vitals"] if v["metric_type"] == "active_calories")
    assert cal_row["value"] == 0.0
    assert "Apple Watch" in cal_row["source_name"] and "iPhone" in cal_row["source_name"]
    assert cal_row["is_multi_source"] is True

    # Grocery list keeps plan_version strictly separated
    client.post("/api/nutrition/grocery-lists", headers=headers, json={"plan_id": "plan-ver", "plan_version": 1, "categories": {"Produce": ["Spinach"]}})
    client.post("/api/nutrition/grocery-lists", headers=headers, json={"plan_id": "plan-ver", "plan_version": 2, "categories": {"Produce": ["Kale"]}})
    gl_v1 = client.get("/api/nutrition/grocery-lists?plan_id=plan-ver&plan_version=1", headers=headers).json()["items"]
    assert len(gl_v1) == 1 and gl_v1[0]["categories"]["Produce"] == ["Spinach"]
    gl_v2 = client.get("/api/nutrition/grocery-lists?plan_id=plan-ver&plan_version=2", headers=headers).json()["items"]
    assert len(gl_v2) == 1 and gl_v2[0]["categories"]["Produce"] == ["Kale"]
