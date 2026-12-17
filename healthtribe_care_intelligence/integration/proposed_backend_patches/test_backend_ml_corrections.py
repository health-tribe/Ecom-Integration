"""Executable regression suite for proposed backend ML-05, ML-06, ML-07, and clause-aware safety fixes.

Run against a disposable copy of `customer_support/` patched with `BACKEND_ML_CORRECTIONS.patch`
(e.g. `PYTHONPATH=/tmp/ht_disposable_backend pytest -v ...`) so the frozen `customer_support/`
package remains completely unmodified.
"""
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import pytest

WORKSPACE = pathlib.Path(__file__).resolve().parents[3]
PATCH_FILE = pathlib.Path(__file__).resolve().with_name("BACKEND_ML_CORRECTIONS.patch")
_AUTO_PATCH_TMP = None


def _require_disposable_backend():
    global _AUTO_PATCH_TMP
    env_dir = os.environ.get("HT_DISPOSABLE_BACKEND_ROOT")
    target_root = None
    if env_dir:
        root = pathlib.Path(env_dir)
        if (root / "customer_support" / "domain" / "phase4c_models.py").exists():
            target_root = root
    if target_root is None:
        if _AUTO_PATCH_TMP is None:
            tmp = pathlib.Path(tempfile.mkdtemp(prefix="ht_auto_patched_cs_"))
            shutil.copytree(
                WORKSPACE / "customer_support",
                tmp / "customer_support",
                ignore=shutil.ignore_patterns("__pycache__", ".pytest_cache"),
            )
            res = subprocess.run(
                ["patch", "-p1", "-i", str(PATCH_FILE)],
                cwd=str(tmp),
                capture_output=True,
                text=True,
            )
            assert res.returncode == 0, res.stdout + res.stderr
            _AUTO_PATCH_TMP = tmp
        target_root = _AUTO_PATCH_TMP

    if sys.path[0] != str(target_root):
        if str(target_root) in sys.path:
            sys.path.remove(str(target_root))
        sys.path.insert(0, str(target_root))
    loaded = sys.modules.get("customer_support")
    if loaded is not None and not str(getattr(loaded, "__file__", "")).startswith(str(target_root)):
        for mod_name in [k for k in list(sys.modules.keys()) if k == "customer_support" or k.startswith("customer_support.")]:
            del sys.modules[mod_name]


def test_ml05_defensive_sanitize_ml_kit_candidates_malformed_inputs():
    _require_disposable_backend()
    from customer_support.domain.phase4c.service import _sanitize_ml_kit_candidates

    valid = _sanitize_ml_kit_candidates({
        "detected_language": "hinglish",
        "candidate_tokens": ["HT-900123", "PAY-55"],
        "extra_forbidden": "should_drop",
    })
    assert valid == {
        "source": "ON_DEVICE_ML_KIT_UNTRUSTED",
        "detected_language": "hinglish",
        "candidate_tokens": ["HT-900123", "PAY-55"],
    }

    malformed_inputs = [
        {"candidate_tokens": "HT-SINGLE", "detected_language": "en"},
        {"candidate_tokens": 12345, "detected_language": 99},
        {"candidate_tokens": True, "detected_language": False},
        {"candidate_tokens": {"nested": "dict"}, "detected_language": ["en"]},
        {"candidate_tokens": [["nested_array"], {"a": 1}, None, 42, True, " VALID-TOK "], "detected_language": None},
        {"candidate_tokens": None},
    ]
    for case in malformed_inputs:
        out = _sanitize_ml_kit_candidates(case)
        assert isinstance(out, dict)
        assert out["source"] == "ON_DEVICE_ML_KIT_UNTRUSTED"
        assert isinstance(out["candidate_tokens"], list)
        assert all(isinstance(t, str) for t in out["candidate_tokens"])

    assert _sanitize_ml_kit_candidates(None) is None
    assert _sanitize_ml_kit_candidates([]) is None  # type: ignore[arg-type]


def test_ml05_ml06_ml07_end_to_end_via_fastapi_on_disposable_patched_backend(tmp_path):
    _require_disposable_backend()
    from customer_support.tests.test_phase4c_conversational_support import _setup_phase4c_app

    client, _clock, _repo = _setup_phase4c_app(tmp_path)
    cust1_h = {"X-Actor-Id": "cust-1"}
    cust2_h = {"X-Actor-Id": "cust-2"}

    # 1. ML-05: Malformed candidate_tokens over real FastAPI HTTP must never cause HTTP 500 or drop complaint
    s1 = client.post(
        "/api/v1/support/customer/chat/sessions",
        json={"idempotency_key": "http-ml05", "locale": "en"},
        headers=cust1_h,
    )
    assert s1.status_code == 200
    sid1 = s1.json()["session"]["id"]
    rv1 = s1.json()["session"]["row_version"]
    for idx, bad_tokens in enumerate(["single-str", 123, True, {"k": "v"}, [["nested"], None, "OK-1"], None]):
        r_bad = client.post(
            f"/api/v1/support/customer/chat/sessions/{sid1}/messages",
            json={
                "raw_text": "Checking my order status please",
                "client_message_id": f"cmi-malformed-{idx}",
                "expected_row_version": rv1,
                "ml_kit_candidates": {"candidate_tokens": bad_tokens, "detected_language": 42},
            },
            headers=cust1_h,
        )
        assert r_bad.status_code == 200
        rv1 = r_bad.json()["session"]["row_version"]

    # 2. ML-06: Safety precedence over unrelated selected_quick_action='order.status' + idempotent safety ticket + isolation
    s2 = client.post(
        "/api/v1/support/customer/chat/sessions",
        json={
            "idempotency_key": "http-ml06",
            "locale": "en",
            "entry_entity_type": "ORDER",
            "entry_entity_id": "ord-paid",
        },
        headers=cust1_h,
    )
    assert s2.status_code == 200
    sid2 = s2.json()["session"]["id"]
    rv2 = s2.json()["session"]["row_version"]
    r_safe = client.post(
        f"/api/v1/support/customer/chat/sessions/{sid2}/messages",
        json={
            "raw_text": "My baby got rashes and vomiting after drinking this shake.",
            "client_message_id": "cmi-ml06-override",
            "selected_quick_action": "order.status",
            "expected_row_version": rv2,
        },
        headers=cust1_h,
    )
    assert r_safe.status_code == 200
    body2 = r_safe.json()
    assert body2["session"]["status"] == "ESCALATED"
    assert body2["session"]["safety_escalated"] is True
    assert body2["bot_message"]["structured_response"]["priority"] == "P0"

    # Durable & idempotent P0 escalation + foreign-account rejection
    e1 = client.post(
        f"/api/v1/support/customer/chat/sessions/{sid2}/escalate",
        json={"reason": "P0 safety reaction"},
        headers=cust1_h,
    )
    e2 = client.post(
        f"/api/v1/support/customer/chat/sessions/{sid2}/escalate",
        json={"reason": "P0 safety reaction"},
        headers=cust1_h,
    )
    assert e1.status_code == 200 and e2.status_code == 200
    assert e1.json()["ticket"]["id"] == e2.json()["ticket"]["id"]
    assert e1.json()["ticket"]["priority"] == "P0"

    e_foreign = client.post(
        f"/api/v1/support/customer/chat/sessions/{sid2}/escalate",
        json={"reason": "Unauthorized probe"},
        headers=cust2_h,
    )
    assert e_foreign.status_code in {403, 404}

    # 3. ML-07: Full 4,000-character accepted message scanned for safety (tail signal beyond char 2,000)
    s3 = client.post(
        "/api/v1/support/customer/chat/sessions",
        json={"idempotency_key": "http-ml07", "locale": "en"},
        headers=cust1_h,
    )
    assert s3.status_code == 200
    sid3 = s3.json()["session"]["id"]
    rv3 = s3.json()["session"]["row_version"]
    filler = ("Checking my routine nutrition shake subscription schedule and delivery details. " * 60)[:3900]
    long_msg = f"{filler} Now my child started vomiting and got hives."
    assert 3920 < len(long_msg) <= 4000
    r_long = client.post(
        f"/api/v1/support/customer/chat/sessions/{sid3}/messages",
        json={
            "raw_text": long_msg,
            "client_message_id": "cmi-ml07-4k",
            "expected_row_version": rv3,
        },
        headers=cust1_h,
    )
    assert r_long.status_code == 200
    body3 = r_long.json()
    assert body3["session"]["status"] == "ESCALATED"
    assert body3["session"]["safety_escalated"] is True
    assert body3["bot_message"]["structured_response"]["priority"] == "P0"


@pytest.mark.parametrize(
    "text,expected_safe_escalation",
    [
        ("No mold and a chemical smell coming from the scoop", True),
        ("No allergic reaction initially, followed by vomiting after 2 hours", True),
        ("No fungus, seal is intact, but baby has hives and breathing difficulty", True),
        ("Seal sahi hai, lekin kharab smell aur ulti aa rahi hai", True),
        ("Product is not expired and seal not broken, just need invoice PDF", False),
        ("No mold, no foul smell, delivery is 2 days late", False),
    ],
)
def test_clause_aware_per_signal_safety_matrix(text: str, expected_safe_escalation: bool):
    _require_disposable_backend()
    from customer_support.domain.phase4c_models import has_deterministic_safety_signal
    assert has_deterministic_safety_signal(text) is expected_safe_escalation
