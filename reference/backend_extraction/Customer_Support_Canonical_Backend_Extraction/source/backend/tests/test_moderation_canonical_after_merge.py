"""Source-contract tests for phone UUID canonical identity migration."""
from pathlib import Path

ROUTER = Path(__file__).parents[1] / "routers" / "moderation.py"
REPO = Path(__file__).parents[1] / "repositories" / "moderation.py"


def test_moderation_uses_canonical_id_for_user_data():
    src = ROUTER.read_text()
    assert "def _canonical(value):" in src
    assert "resolve_canonical_user_id" in src
    assert "viewer = _canonical(user_id)" in src
    assert 'if kind == "USER":' in src
    assert "target = _canonical(target)" in src
    assert "actor, target = _canonical(actor), _canonical(target)" in src
    assert "modrepo.list_blocks(_canonical(user_id)" in src
    assert "modrepo.list_mutes(_canonical(user_id)" in src


def test_auth_roles_stay_tied_to_login_identity():
    src = ROUTER.read_text()
    assert "actor = _uuid(user_id)" in src[src.index("def _require_moderator"):]
    assert "role::text IN ('admin','moderator')" in src


def test_block_listing_has_profile_metadata():
    src = REPO.read_text()
    assert "p.full_name, p.avatar_url" in src
    assert "LEFT JOIN public.profiles p ON p.id = b.blocked_user_id" in src
