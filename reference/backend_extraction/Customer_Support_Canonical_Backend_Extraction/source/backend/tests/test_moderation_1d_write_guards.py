"""Stage 1D guard contract; DB-driven and live route tests still required."""
import ast
from pathlib import Path


def _source(relative):
    return Path(relative).read_text()


def _function(relative, name):
    tree = ast.parse(_source(relative))
    node = next(n for n in tree.body if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef)) and n.name == name)
    return ast.get_source_segment(_source(relative), node)


def test_follow_uses_mandatory_transactional_block_guard():
    route = _function("routers/users.py", "follow_user")
    service = _function(
        "services/social_relationship_transactions.py",
        "follow_atomic",
    )
    transaction = _function(
        "services/social_relationship_transactions.py",
        "relationship_transaction",
    )
    block_check = _function(
        "services/social_relationship_transactions.py",
        "check_block_under_lock",
    )

    assert "follow_atomic(" in route
    assert "SocialRelationshipBlocked" in route
    assert "status_code=403" in route

    assert "with relationship_transaction(" in service
    assert "require_not_blocked(" in service
    assert service.index("require_not_blocked(") < service.index(
        "INSERT INTO public.user_relationships"
    )

    assert "lock_profile_pair(" in transaction
    assert "yield cur, canonical_a, canonical_b" in transaction
    assert transaction.index("lock_profile_pair(") < transaction.index(
        "yield cur, canonical_a, canonical_b"
    )

    assert "blocker_user_id" in block_check
    assert "blocked_user_id" in block_check
    assert "(user_a, user_b, user_b, user_a)" in block_check



def test_social_publish_guards_precede_persisting_posts():
    for path, function in [('routers/stories.py','create_story'), ('routers/board.py','create_post'), ('routers/board.py','create_post_with_upload'), ('routers/snapshots.py','create_snapshot')]:
        src = _function(path, function)
        assert 'HT_MODERATION_SOCIAL_WRITE_GUARD' in src
        assert 'check_can_publish' in src
        assert 'status_code=403' in src
        assert src.index('check_can_publish') < src.index('insert(') if 'insert(' in src else True


def test_private_snapshot_exemption_explicit():
    src = _function('routers/snapshots.py', 'create_snapshot')
    assert 'body.target != PostTarget.PERSONAL' in src


def test_flags_default_disabled():
    for path in ('routers/users.py','routers/stories.py','routers/board.py','routers/snapshots.py'):
        for line in _source(path).splitlines():
            if 'HT_MODERATION_FOLLOW_GUARD' in line or 'HT_MODERATION_SOCIAL_WRITE_GUARD' in line:
                assert '"0"' in line
