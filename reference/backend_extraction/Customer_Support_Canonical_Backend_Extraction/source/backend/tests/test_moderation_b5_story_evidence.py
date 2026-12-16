"""B5: moderator-only story evidence; media delivery uses bounded, short-lived URLs."""
import ast
from pathlib import Path

import pytest
from fastapi import HTTPException, Response
from routers import moderation as api

CASE_ID = "11111111-1111-4111-8111-111111111111"
STORY_ID = "22222222-2222-4222-8222-222222222222"
OWNER = "33333333-3333-4333-8333-333333333333"


class Cursor:
    def __init__(self, results):
        self.results = iter(results)
        self.queries = []
    def __enter__(self): return self
    def __exit__(self, *args): return False
    def execute(self, sql, args): self.queries.append((sql, args))
    def fetchone(self): return next(self.results)


class Connection:
    def __init__(self, results):
        self.cur = Cursor(results)
        self.closed = False
    def cursor(self, **kwargs): return self.cur
    def close(self): self.closed = True


def fake_story(**changes):
    return {
        'id': STORY_ID, 'user_id': OWNER, 'caption': 'Reported caption',
        'audience': 'friends', 'image_urls': ['story/one.jpg'],
        'created_at': '2026-10-17T09:00:00Z', 'deleted_at': None,
        **changes,
    }


def test_role_and_feature_flag_guard_are_both_required():
    tree = ast.parse((Path(__file__).resolve().parents[1] / 'routers/moderation.py').read_text())
    fn = next(n for n in tree.body if isinstance(n, ast.FunctionDef) and n.name == 'moderator_case_evidence')
    assert 'Depends(_enabled)' in ast.unparse(fn.decorator_list)
    assert 'Depends(_require_moderator)' in ast.unparse(fn.args)
    assert '_uuid(case_id)' in ast.unparse(fn)


def test_story_evidence_signed_and_noncacheable(monkeypatch):
    import storage_service
    connection = Connection([{'target_type': 'STORY', 'target_id': STORY_ID}, fake_story()])
    monkeypatch.setattr(api, '_get_connection', lambda: connection)
    signed = []
    monkeypatch.setattr(storage_service, 'extract_object_path', lambda ref, bucket: ref)
    def sign(bucket, key, *, private, expires_in):
        signed.append((bucket, key, private, expires_in))
        return 'https://s3.example.test/signed'
    monkeypatch.setattr(storage_service, 'presigned_get_url', sign)
    response = Response()
    result = api.moderator_case_evidence(CASE_ID, response, moderator_id=OWNER)
    assert connection.closed
    assert 'no-store' in response.headers['Cache-Control']
    assert response.headers['Referrer-Policy'] == 'no-referrer'
    assert result['caption'] == 'Reported caption'
    assert result['author_user_id'] == OWNER
    assert result['audience'] == 'friends'
    assert result['media'] == [{'url': 'https://s3.example.test/signed', 'expires_in': 120}]
    assert signed == [('story-assets', 'story/one.jpg', True, 120)]
    assert 'story/one.jpg' not in str(result)
    assert connection.cur.queries[0][1] == (CASE_ID,)
    assert connection.cur.queries[1][1] == (STORY_ID,)


def test_deleted_story_never_signs_media(monkeypatch):
    import storage_service
    connection = Connection([{'target_type': 'STORY', 'target_id': STORY_ID}, fake_story(deleted_at='2026-10-18')])
    monkeypatch.setattr(api, '_get_connection', lambda: connection)
    monkeypatch.setattr(storage_service, 'presigned_get_url', lambda *a, **k: pytest.fail('deleted media signed'))
    result = api.moderator_case_evidence(CASE_ID, Response(), moderator_id=OWNER)
    assert result['deleted'] and not result['available']
    assert result['media'] == [] and result['caption'] is None
    assert connection.closed


def test_case_not_found_does_not_query_story(monkeypatch):
    connection = Connection([None])
    monkeypatch.setattr(api, '_get_connection', lambda: connection)
    with pytest.raises(HTTPException) as exc:
        api.moderator_case_evidence(CASE_ID, Response(), moderator_id=OWNER)
    assert exc.value.status_code == 404
    assert len(connection.cur.queries) == 1 and connection.closed


def test_unsupported_type_fails_closed(monkeypatch):
    connection = Connection([{'target_type': 'BOARD_POST', 'target_id': STORY_ID}])
    monkeypatch.setattr(api, '_get_connection', lambda: connection)
    result = api.moderator_case_evidence(CASE_ID, Response(), moderator_id=OWNER)
    assert not result['available'] and result['media'] == []
    assert len(connection.cur.queries) == 1 and connection.closed


def test_unsafe_media_references_fail_closed(monkeypatch):
    import storage_service
    story = fake_story(image_urls=['unknown-image', '../bad', 'images/good.jpg'])
    connection = Connection([{'target_type': 'STORY', 'target_id': STORY_ID}, story])
    monkeypatch.setattr(api, '_get_connection', lambda: connection)
    monkeypatch.setattr(storage_service, 'extract_object_path', lambda ref, bucket: None if ref == 'unknown-image' else ref)
    monkeypatch.setattr(storage_service, 'presigned_get_url', lambda *a, **k: 'http://insecure.test/file')
    result = api.moderator_case_evidence(CASE_ID, Response(), moderator_id=OWNER)
    assert result['media'] == []
    assert result['unavailable_media_count'] == 3
    assert 'unknown-image' not in str(result) and '../bad' not in str(result)
