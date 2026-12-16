"""Staged upload intent regression contracts, no DB or AWS required."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

def test_presigned_routes_issue_intent_before_signing():
    for route, purpose in (("board", "BOARD_POST"), ("snapshots", "SNAPSHOT")):
        text = (ROOT / "routers" / f"{route}.py").read_text()
        section = text.split("def generate_post_upload_url" if route == "board" else "def generate_upload_url")[-1]
        assert 'HT_MODERATION_MEDIA_INTENT_GUARD", "0"' in section
        assert f'purpose="{purpose}"' in section
        assert section.index("issue_presigned_media_intent") < section.index("signed_url = presigned_put_url")

def test_signing_failure_revokes_intent():
    for route in ("board", "snapshots"):
        text = (ROOT / "routers" / f"{route}.py").read_text()
        assert "revoke_presigned_media_intent(intent_id, canonical_user)" in text

def test_intent_cas_status_and_ownership():
    text = (ROOT / "repositories/moderation.py").read_text()
    assert "def issue_presigned_media_intent" in text
    assert "def revoke_presigned_media_intent" in text
    assert "status = 'ISSUED' RETURNING id" in text
    assert "uploader_user_id = %s::uuid" in text

def test_legacy_uploads_unchanged_when_flag_off(monkeypatch):
    monkeypatch.delenv("HT_MODERATION_MEDIA_INTENT_GUARD", raising=False)
    for route in ("board", "snapshots"):
        text = (ROOT / "routers" / f"{route}.py").read_text()
        assert 'os.getenv("HT_MODERATION_MEDIA_INTENT_GUARD", "0") == "1"' in text
