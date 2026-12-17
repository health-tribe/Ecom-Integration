"""Evaluation suite verifying QA server behavior against P0 AI regression cases."""
from __future__ import annotations

import importlib
from pathlib import Path
import sys
from fastapi.testclient import TestClient

REPO_ROOT = Path(__file__).resolve().parents[2]
QA_SERVER_DIR = REPO_ROOT / "Health-Tribe-App-device-qa" / "qa_server"
if str(QA_SERVER_DIR) not in sys.path:
    sys.path.insert(0, str(QA_SERVER_DIR))


def test_p0_ai_regression_server_honesty_voice_and_chat(tmp_path: Path, monkeypatch) -> None:
    monkeypatch.delenv("GEMINI_API_KEY", raising=False)
    monkeypatch.setenv("HT_SUPPORT_REF_DB", str(tmp_path / "qa_ai.db"))
    monkeypatch.setenv("HT_SUPPORT_SANDBOX_DIR", str(tmp_path / "sandbox"))
    monkeypatch.setenv("HT_QA_COMMERCE_STATE_PATH", str(tmp_path / "commerce.json"))
    monkeypatch.setenv("HT_QA_HEALTH_STATE_PATH", str(tmp_path / "health.json"))
    monkeypatch.setenv("HT_QA_FORME_DEMO_PATH", str(tmp_path / "forme.json"))
    monkeypatch.setenv("HT_QA_UNIFIED_EXTRAS_PATH", str(tmp_path / "extras.json"))

    import run_qa_backend

    importlib.reload(run_qa_backend)
    app = run_qa_backend._build_qa_app()
    client = TestClient(app)

    login = client.post("/api/auth/login", json={"email": "cust1@qa.healthtribe.local", "password": "qa-local-123"})
    headers = {"Authorization": f"Bearer {login.json()['access_token']}"}

    # 1. Image scan without GEMINI_API_KEY never hallucinates Masala Oats / Boiled Eggs
    scan_res = client.post(
        "/api/nutrition/scan-food",
        headers=headers,
        files={"image": ("shoe.jpg", b"\xff\xd8\xff\xe0" + b"\x00" * 200, "image/jpeg")},
    )
    assert scan_res.status_code == 200
    body = scan_res.json()
    assert body["error"] == "inference_unavailable"
    assert body["items"] == []
    assert body["requires_gemini_key"] is True

    # 2. Voice accuracy on Indian, fractional, and Hinglish inputs
    v1 = client.post("/api/nutrition/parse-voice", headers=headers, json={"text": "Two rotis and one bowl of dal"}).json()
    assert len(v1["items"]) == 2
    assert v1["items"][0]["name"] == "Whole Wheat Roti" and v1["items"][0]["quantity"] == 2.0
    assert v1["items"][1]["name"] == "Dal" and v1["items"][1]["quantity"] == 1.0
    assert v1["total"]["calories"] == 430.0

    v2 = client.post("/api/nutrition/parse-voice", headers=headers, json={"text": "Half a banana and black coffee"}).json()
    assert [i["name"] for i in v2["items"]] == ["Banana", "Black Coffee"]
    assert v2["items"][0]["quantity"] == 0.5

    v3 = client.post("/api/nutrition/parse-voice", headers=headers, json={"text": "One and a half bowls of poha"}).json()
    assert len(v3["items"]) == 1
    assert v3["items"][0]["name"] == "Vegetable Poha" and v3["items"][0]["quantity"] == 1.5
    assert v3["total"]["calories"] == 375.0

    v_hinglish = client.post("/api/nutrition/parse-voice", headers=headers, json={"text": "Do roti aur ek katori dal"}).json()
    assert v_hinglish["items"][0]["quantity"] == 2.0 and v_hinglish["items"][1]["quantity"] == 1.0

    # 3. Non-food utterance rejects cleanly without fabricating Paneer Bowl / Filter Coffee
    v_nonfood = client.post("/api/nutrition/parse-voice", headers=headers, json={"text": "Hello testing my microphone background noise"}).json()
    assert v_nonfood["error"] == "no_food_detected"
    assert v_nonfood["items"] == []

    # 4. Multi-turn chat preserves meal context & edits across conversation_id
    c1 = client.post("/api/nutrition/chat", headers=headers, json={"content": "2 rotis and 1 bowl of dal"}).json()
    cid = c1["conversation_id"]
    assert len(c1["items"]) == 2 and c1["total"]["calories"] == 430.0

    c2 = client.post("/api/nutrition/chat", headers=headers, json={"conversation_id": cid, "content": "I ate half"}).json()
    assert c2["total"]["calories"] == 215.0

    c3 = client.post("/api/nutrition/chat", headers=headers, json={"conversation_id": cid, "content": "How much protein is in that?"}).json()
    assert "protein" in c3["message"].lower()
    assert "paneer" not in c3["message"].lower()

    # 5. Off-topic non-health chat redirects without inventing food
    c4 = client.post("/api/nutrition/chat", headers=headers, json={"conversation_id": cid, "content": "What is bitcoin price today?"}).json()
    assert c4["items"] == []
    assert "Health Tribe nutrition" in c4["message"]

    # 6. Focus Switch canonical contract returns {response, zenChange, influenceChange, feedback, npcReply}
    pb = client.post(
        "/api/pattern-break/ai/chat",
        headers=headers,
        json={
            "npc_role": "calm mentor",
            "category": "conflict",
            "history": [{"role": "user", "text": "Deadlines are piling up"}],
            "user_msg": "Let us pause and clarify the priority order",
        },
    )
    assert pb.status_code == 200
    pbd = pb.json()
    assert pbd["response"] and pbd["npcReply"] == pbd["response"]
    assert pbd["zenChange"] > 0

    # 7. Food search matches Indian dishes cleanly
    fs = client.get("/api/nutrition/food-search?q=roti", headers=headers)
    assert fs.status_code == 200
    assert any("Roti" in it["name"] for it in fs.json()["items"])

    # 8. Genuine Devanagari Hindi & code-switched Hinglish utterances
    hi_cases = [
        ("आज मैंने दो रोटी और एक कटोरी दाल खाई।", [("Whole Wheat Roti", 2.0, "pieces"), ("Dal", 1.0, "katori")]),
        ("आधी कटोरी पोहा और एक कप चाय।", [("Vegetable Poha", 0.5, "katori"), ("Tea / Chai", 1.0, "cup")]),
        ("दो अंडे और आधा केला।", [("Boiled Eggs", 2.0, "eggs"), ("Banana", 0.5, "piece")]),
        ("मैंने सुबह one bowl oats खाया था।", [("Masala Oats Bowl", 1.0, "bowl")]),
        ("Actually दो रोटी नहीं, एक रोटी खाई थी।", [("Whole Wheat Roti", 1.0, "piece")]),
        ("Two rotis and one bowl of dal.", [("Whole Wheat Roti", 2.0, "pieces"), ("Dal", 1.0, "bowl")]),
    ]
    for utterance, expected_items in hi_cases:
        hi_res = client.post("/api/nutrition/parse-voice", headers=headers, json={"text": utterance}).json()
        got = [(it["name"], it["quantity"], it["unit"]) for it in hi_res.get("items", [])]
        assert got == expected_items, f"Mismatch for {utterance!r}: got={got}, expected={expected_items}"

    # 9. Mid-sentence Hindi negation replaces previous roti item cleanly without summing 2+1=3
    hi_corr = client.post(
        "/api/nutrition/parse-voice",
        headers=headers,
        json={
            "text": "Actually दो रोटी नहीं, एक रोटी खाई थी।",
            "previous_items": [
                {"name": "Whole Wheat Roti", "calories": 240.0, "protein": 7.2, "carbs": 44.0, "fat": 3.6, "fiber": 5.4, "quantity": 2.0, "serving_description": "2 pieces"},
                {"name": "Dal", "calories": 190.0, "protein": 11.0, "carbs": 26.0, "fat": 4.5, "fiber": 6.0, "quantity": 1.0, "serving_description": "1 bowl"},
            ],
        },
    ).json()
    roti_items = [it for it in hi_corr["items"] if it["name"] == "Whole Wheat Roti"]
    assert len(roti_items) == 1 and roti_items[0]["quantity"] == 1.0
    assert any(it["name"] == "Dal" for it in hi_corr["items"])
