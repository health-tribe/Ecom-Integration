"""Moderator detail views: role gate, bounded evidence and safe response shape."""
import ast
from pathlib import Path
from uuid import UUID

import pytest
from fastapi import HTTPException
from routers import moderation as api

SOURCE = Path(__file__).resolve().parents[1] / "routers" / "moderation.py"
UID = "11111111-1111-4111-8111-111111111111"


class Cursor:
    def __init__(self, one=None, many=None):
        self.one = one
        self.many = many or []
        self.calls = []

    def __enter__(self):
        return self

    def __exit__(self, *_):
        return False

    def execute(self, query, args):
        self.calls.append((query, args))

    def fetchone(self):
        return self.one

    def fetchall(self):
        return self.many


class Connection:
    def __init__(self, cursor):
        self.cur = cursor
        self.closed = False

    def cursor(self, **kwargs):
        return self.cur

    def close(self):
        self.closed = True


def test_detail_routes_have_both_server_guards():
    tree = ast.parse(SOURCE.read_text())
    for name in ("moderator_case_detail", "moderator_appeal_detail"):
        node = next(n for n in tree.body if isinstance(n, ast.FunctionDef) and n.name == name)
        assert "Depends(_enabled)" in ast.unparse(node.decorator_list)
        assert "Depends(_require_moderator)" in ast.unparse(node.args)
        assert "_uuid(" in ast.unparse(node)


def test_case_details_paginated_and_reporter_identity_omitted(monkeypatch):
    case = {"id": UID, "status": "OPEN"}
    report = {"id": UID, "category_code": "SPAM", "details_preview": "test"}
    conn = Connection(Cursor(one=case, many=[report, report, report]))
    monkeypatch.setattr(api, "_get_connection", lambda: conn)
    result = api.moderator_case_detail(UID, limit=2, offset=4, moderator_id=UID)
    assert result == {"case": case, "reports": [report, report], "next_offset": 6}
    assert conn.cur.calls[0][1] == (UID,)
    assert conn.cur.calls[1][1] == (UID, 3, 4)
    assert "reporter_user_id" not in conn.cur.calls[1][0]
    assert "LIMIT %s OFFSET %s" in conn.cur.calls[1][0]
    assert conn.closed


def test_missing_case_returns_404_and_closes_connection(monkeypatch):
    conn = Connection(Cursor(one=None))
    monkeypatch.setattr(api, "_get_connection", lambda: conn)
    with pytest.raises(HTTPException) as exc:
        api.moderator_case_detail(UID, limit=30, offset=0, moderator_id=UID)
    assert exc.value.status_code == 404
    assert len(conn.cur.calls) == 1
    assert conn.closed


def test_appeal_detail_only_fetches_expected_fields(monkeypatch):
    appeal = {"id": UID, "status": "PENDING", "appeal_reason": "review"}
    conn = Connection(Cursor(one=appeal))
    monkeypatch.setattr(api, "_get_connection", lambda: conn)
    result = api.moderator_appeal_detail(UID, moderator_id=UID)
    assert result == {"appeal": appeal}
    query, params = conn.cur.calls[0]
    assert params == (UID,)
    assert "appeal_reason" in query
    assert "SELECT *" not in query
    assert conn.closed


def test_invalid_appeal_id_fails_before_connection(monkeypatch):
    def unexpected_connection():
        raise AssertionError("Database connection must not be opened")
    monkeypatch.setattr(api, "_get_connection", unexpected_connection)
    with pytest.raises(HTTPException) as exc:
        api.moderator_appeal_detail("not-a-uuid", moderator_id=UID)
    assert exc.value.status_code == 422
