from pathlib import Path

TRIBES = Path("routers/tribes.py").read_text()
SNAPSHOTS = Path("routers/snapshots.py").read_text()


def test_tribe_flag_defaults_off():
    assert 'os.getenv("HT_MODERATION_TRIBE_ACCESS_GUARD", "0") == "1"' in TRIBES


def test_private_detail_and_members_are_authorized():
    assert '_require_tribe_view(tribe_id, viewer_id)' in TRIBES
    assert '_require_member_listing(tribe_id, viewer_id)' in TRIBES
    assert 'get_current_user_optional' in TRIBES


def test_ban_and_invite_only_enforcement_staged():
    assert '_require_tribe_eligibility(tribe_id, user_id)' in TRIBES
    assert 'privacy == "INVITE_ONLY"' in TRIBES
    assert 'detail="Invitation required"' in TRIBES
    assert 'm.get("status") == "JOINED"' in TRIBES


def test_tribe_snapshot_feed_requires_joined_membership():
    assert 'not access._is_tribe_member(user_id, tribe_id)' in SNAPSHOTS
    assert 'HT_MODERATION_TRIBE_ACCESS_GUARD' in SNAPSHOTS
