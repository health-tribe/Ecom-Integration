"""B2 staged security contract tests (do not require app DB)."""
import ast
from pathlib import Path
from fastapi import HTTPException
from routers import moderation as api


def test_gate_defaults_off(monkeypatch):
    monkeypatch.delenv("HT_MODERATION_B2_API_ENABLED", raising=False)
    try:
        api._enabled()
    except HTTPException as e:
        assert e.status_code == 503
    else:
        assert False, "expected disabled API"


def test_gate_enabled(monkeypatch):
    monkeypatch.setenv("HT_MODERATION_B2_API_ENABLED", "1")
    assert api._enabled() is None


def test_unsupported_target_fails_closed():
    try:
        api._subject_for_report("OTHER_CONTENT", "00000000-0000-0000-0000-000000000001")
    except HTTPException as e:
        assert e.status_code == 422
    else:
        assert False


def test_invalid_uuid_fails():
    try:
        api._uuid("not-a-uuid")
    except HTTPException as e:
        assert e.status_code == 422
    else:
        assert False


def test_no_client_subject_and_flagged_snapshot_hook():
    root = Path(__file__).resolve().parents[1]
    router = (root / "routers/moderation.py").read_text()
    snapshot = (root / "routers/snapshots.py").read_text()
    main = (root / "main.py").read_text()
    ast.parse(router); ast.parse(snapshot); ast.parse(main)
    assert "subject_id=body." not in router
    assert "subject_id=_uuid(owner)" in router
    assert 'HT_MODERATION_SNAPSHOT_READ_GUARD' in snapshot
    assert 'HT_MODERATION_B2_API_ENABLED' in router
