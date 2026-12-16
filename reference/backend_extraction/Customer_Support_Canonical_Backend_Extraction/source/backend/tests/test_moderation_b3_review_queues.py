"""Moderator queues are gated, role-scoped, paginated, and bounded."""
import ast
from pathlib import Path

import pytest
from fastapi import HTTPException
from routers import moderation as api

SOURCE = Path(__file__).resolve().parents[1] / 'routers' / 'moderation.py'


def test_queue_routes_have_flags_and_server_roles():
    tree = ast.parse(SOURCE.read_text())
    functions = {
        n.name: n for n in tree.body
        if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))
    }
    for name in ('moderator_list_cases', 'moderator_list_appeals'):
        node = functions[name]
        assert 'Depends(_enabled)' in ast.unparse(node.decorator_list)
        assert 'Depends(_require_moderator)' in ast.unparse(node.args)
    assert 'auth.uid' not in ast.unparse(functions['_require_moderator'])


def test_unknown_queue_status_fails_closed():
    with pytest.raises(HTTPException) as exc:
        api._moderator_queue_status('unexpected', api._CASE_STATUSES)
    assert exc.value.status_code == 422


class _Cursor:
    def __init__(self, rows):
        self.rows = rows
        self.params = None
        self.query = None

    def __enter__(self):
        return self

    def __exit__(self, *args):
        pass

    def execute(self, query, params):
        self.query = query
        self.params = params

    def fetchall(self):
        return self.rows


class _Connection:
    def __init__(self, rows):
        self.cur = _Cursor(rows)
        self.closed = False

    def cursor(self, **kwargs):
        return self.cur

    def close(self):
        self.closed = True


def test_case_queue_has_bounded_pagination(monkeypatch):
    conn = _Connection([{'id': '1'}, {'id': '2'}, {'id': '3'}])
    monkeypatch.setattr(api, '_get_connection', lambda: conn)
    result = api.moderator_list_cases(status='open', limit=2, offset=4,
                                      moderator_id='test-auth')
    assert result == {'items': [{'id': '1'}, {'id': '2'}], 'next_offset': 6}
    assert conn.cur.params == ('OPEN', 'OPEN', 3, 4)
    assert 'LIMIT %s OFFSET %s' in conn.cur.query
    assert conn.closed


def test_appeal_queue_empty_page(monkeypatch):
    conn = _Connection([])
    monkeypatch.setattr(api, '_get_connection', lambda: conn)
    result = api.moderator_list_appeals(status='pending', limit=5, offset=0,
                                        moderator_id='test-auth')
    assert result == {'items': [], 'next_offset': None}
    assert conn.cur.params == ('PENDING', 'PENDING', 6, 0)
    assert conn.closed


def test_mute_listing_exposes_only_viewer_owned_rows():
    repo = (SOURCE.parents[1] / 'repositories' / 'moderation.py').read_text()
    assert 'WHERE m.muter_user_id = %s::uuid' in repo
    assert 'LEFT JOIN public.profiles p ON p.id = m.muted_user_id' in repo
