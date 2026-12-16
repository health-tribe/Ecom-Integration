"""B2.2 and B2.3 staged API contract tests; no live DB needed."""
import ast
from pathlib import Path

SOURCE = Path(__file__).parents[1] / 'routers/moderation.py'
TREE = ast.parse(SOURCE.read_text())
FUNCTIONS = {n.name: n for n in TREE.body if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))}


def test_moderation_b2_writes_present():
    expected = {'block_user', 'unblock_user', 'mute_user', 'unmute_user',
                'my_blocks', 'my_mutes', 'submit_appeal', 'my_appeals',
                'moderator_decide_case', 'moderator_decide_appeal'}
    assert expected <= FUNCTIONS.keys()


def test_guards_on_new_routes():
    for name in ('block_user','unblock_user','mute_user','unmute_user','my_blocks','my_mutes',
                 'submit_appeal','my_appeals','moderator_decide_case','moderator_decide_appeal'):
        decorators = ast.unparse(FUNCTIONS[name].decorator_list)
        assert 'Depends(_enabled)' in decorators


def test_moderator_routes_use_server_role_dependency():
    for name in ('moderator_decide_case', 'moderator_decide_appeal'):
        assert 'Depends(_require_moderator)' in ast.unparse(FUNCTIONS[name].args)
    lookup = ast.get_source_segment(SOURCE.read_text(), FUNCTIONS['_require_moderator'])
    assert 'public.user_roles' in lookup
    assert "role::text IN ('admin','moderator')" in lookup


def test_relationship_tables_allowlist():
    text = SOURCE.read_text()
    service = (
        Path(__file__).parents[1]
        / "services/social_relationship_transactions.py"
    ).read_text()

    assert "block_atomic(actor, target)" in text
    assert "unblock_atomic(actor, target)" in text
    assert "table = \"user_mutes\"" in text
    assert "Cannot target yourself" in text
    assert "ON CONFLICT DO NOTHING" in text

    assert "INSERT INTO public.user_blocks" in service
    assert "DELETE FROM public.user_blocks" in service


def test_appeal_ownership_and_dedup():
    text = SOURCE.read_text()
    assert 'Appeal target not found' in text
    assert 'pg_advisory_xact_lock' in text
    assert "'PENDING','UNDER_REVIEW'" in text
