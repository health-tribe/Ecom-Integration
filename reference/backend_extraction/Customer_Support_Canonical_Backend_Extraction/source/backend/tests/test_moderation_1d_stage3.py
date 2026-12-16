import ast
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

def source(name):
    content = (ROOT / "routers" / name).read_text()
    ast.parse(content)
    return content

def test_story_interaction_guards_staged():
    s = source("stories.py")
    assert 'HT_MODERATION_SOCIAL_INTERACTION_GUARD", "0"' in s
    for kind in ("LIKE", "FIRE", "COMMENT"):
        assert f'_moderation_check_story_interaction(canonical_user_id, "{kind}")' in s

def test_board_update_guard():
    s = source("board.py")
    fragment = s.split("def update_post(", 1)[1].split("def reorder_posts(", 1)[0]
    assert 'HT_MODERATION_SOCIAL_WRITE_GUARD", "0"' in fragment
    assert "check_can_publish(" in fragment

def test_snapshot_feed_guard_applied_to_all_feeds():
    s = source("snapshots.py")
    for name in ("list_snapshots_from_rds", "get_personal_feed_from_rds", "cached_community_feed", "get_tribe_feed_from_rds"):
        assert f'_moderation_filter_snapshot_feed({"await " if name == "cached_community_feed" else ""}{name}(' in s
    assert 'HT_MODERATION_SNAPSHOT_FEED_GUARD", "0"' in s

def test_snapshot_media_guard_precedes_s3_signature():
    s = source("snapshots.py")
    section = s.split("def get_snapshot_file(", 1)[1].split('@router.post("/upload-url")',1)[0]
    assert section.index("can_view_media(") < section.index("presigned_get_url(")
    assert 'HT_MODERATION_SNAPSHOT_MEDIA_GUARD", "0"' in section


def test_story_media_guard_resolves_legacy_evidence_before_s3_signature():
    s = source("stories.py")
    section = s.split("def get_story_asset(", 1)[1].split('@router.post("/upload"', 1)[0]
    assert "get_attached_story_for_object" in section
    assert section.index("get_attached_story_for_object") < section.index("presigned_get_url(")
    assert "HT_MODERATION_STORY_MEDIA_GUARD" not in section


def test_legacy_story_evidence_repository_requires_verified_provenance():
    text = (ROOT / "repositories" / "moderation.py").read_text()
    section = text.split("def get_attached_story_for_object", 1)[1].split("def get_upload_intent_by_key", 1)[0]
    assert "moderation_legacy_media_attachments" in section
    assert "object_verified_at IS NOT NULL" in section
    assert "owner_verified_at IS NOT NULL" in section
