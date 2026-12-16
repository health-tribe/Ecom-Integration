import asyncio
import os
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace
from unittest.mock import MagicMock, patch
import uuid

import pytest
from fastapi import HTTPException
from fastapi.testclient import TestClient
from pydantic import ValidationError

from healthtribe_cache.stories_friends import MARKER, friends_stories_page
from routers import stories as stories_router


def _make_query(data=None, exc=None):
    q = MagicMock()
    for method in ("select", "eq", "in_", "is_", "order", "range", "limit", "insert", "update"):
        getattr(q, method).return_value = q
    if exc is not None:
        q.execute.side_effect = exc
    else:
        q.execute.return_value = SimpleNamespace(data=data if data is not None else [])
    return q


def _story_row(
    *,
    story_id=None,
    user_id=None,
    audience="discover",
    expires_at=None,
    challenge_id=None,
    idempotency_key=None,
):
    return {
        "id": story_id or str(uuid.uuid4()),
        "user_id": user_id or str(uuid.uuid4()),
        "caption": "hello",
        "audience": audience,
        "image_urls": ["story-assets/u/img.jpg"],
        "location": None,
        "likes_count": 0,
        "fire_count": 0,
        "comments_count": 0,
        "created_at": datetime.now(timezone.utc).isoformat(),
        "expires_at": expires_at,
        "deleted_at": None,
        "challenge_id": challenge_id,
        "idempotency_key": idempotency_key,
    }


def test_load_story_for_view_fails_closed_on_privacy_lookup_error():
    owner = str(uuid.uuid4())
    viewer = str(uuid.uuid4())
    sid = str(uuid.uuid4())
    row = _story_row(story_id=sid, user_id=owner, audience="discover")

    with (
        patch.dict(os.environ, {"HT_MODERATION_CONTENT_READ_GUARD": "0"}),
        patch.object(stories_router, "community_table", return_value=_make_query([row])),
        patch.object(stories_router, "resolve_canonical_user_id", side_effect=lambda x: x),
        patch.object(stories_router, "get_linked_user_ids", side_effect=lambda x: [x]),
        patch.object(stories_router, "profile_table", return_value=_make_query(exc=RuntimeError("db down"))),
    ):
        with pytest.raises(HTTPException) as exc_info:
            stories_router._load_story_for_view(sid, viewer)
        assert exc_info.value.status_code == 503


def test_load_story_for_view_denies_missing_profile_privacy():
    owner = str(uuid.uuid4())
    viewer = str(uuid.uuid4())
    sid = str(uuid.uuid4())
    row = _story_row(story_id=sid, user_id=owner, audience="discover")

    with (
        patch.object(stories_router, "community_table", return_value=_make_query([row])),
        patch.object(stories_router, "resolve_canonical_user_id", side_effect=lambda x: x),
        patch.object(stories_router, "get_linked_user_ids", side_effect=lambda x: [x]),
        patch.object(stories_router, "profile_table", return_value=_make_query([])),
        patch.object(stories_router, "social_graph_table", return_value=_make_query([])),
    ):
        with pytest.raises(HTTPException) as exc_info:
            stories_router._load_story_for_view(sid, viewer)
        assert exc_info.value.status_code == 403


def test_load_story_for_view_rejects_expired_story():
    owner = str(uuid.uuid4())
    sid = str(uuid.uuid4())
    past = (datetime.now(timezone.utc) - timedelta(minutes=5)).isoformat()
    row = _story_row(story_id=sid, user_id=owner, expires_at=past)

    with patch.object(stories_router, "community_table", return_value=_make_query([row])):
        with pytest.raises(HTTPException) as exc_info:
            stories_router._load_story_for_view(sid, owner)
        assert exc_info.value.status_code == 404


def test_challenges_feed_filters_private_and_expired_before_pagination():
    viewer = str(uuid.uuid4())
    pub_author = str(uuid.uuid4())
    priv_author = str(uuid.uuid4())
    past = (datetime.now(timezone.utc) - timedelta(hours=1)).isoformat()

    rows = [
        _story_row(story_id=str(uuid.uuid4()), user_id=priv_author, audience="challenges"),
        _story_row(story_id=str(uuid.uuid4()), user_id=pub_author, audience="challenges", expires_at=past),
        _story_row(story_id=str(uuid.uuid4()), user_id=pub_author, audience="challenges"),
    ]
    profiles = [
        {"id": pub_author, "is_private": False},
        {"id": priv_author, "is_private": True},
    ]

    with (
        patch.object(stories_router, "community_table", return_value=_make_query(rows)),
        patch.object(stories_router, "profile_table", return_value=_make_query(profiles)),
        patch.object(stories_router, "resolve_canonical_user_id", side_effect=lambda x: x),
        patch.object(stories_router, "_serialize_rows", side_effect=lambda r, u: r),
    ):
        result = stories_router.get_challenges_stories(page=1, limit=20, user_id=viewer)
        assert len(result) == 1
        assert result[0]["id"] == rows[2]["id"]


def test_friends_cache_supports_discover_and_filters_visibility():
    class FakeCache:
        def __init__(self, members):
            self.members = members
            self.settings = SimpleNamespace(enabled=True)
            self.client = object()
            self.keys = SimpleNamespace(feed=lambda k: f"feed:{k}")

        async def get_feed_ids(self, key, limit):
            return self.members

        async def replace_feed_candidates(self, key, items, **kw):
            pass

    past = (datetime.now(timezone.utc) - timedelta(minutes=10)).isoformat()
    s1 = _story_row(story_id="s1", user_id="u1", audience="friends")
    s2 = _story_row(story_id="s2", user_id="u1", audience="discover")
    s3 = _story_row(story_id="s3", user_id="u1", audience="discover", expires_at=past)
    cache = FakeCache(["s1", "s2", "s3", MARKER])

    with patch.dict(os.environ, {"HT_STORIES_FRIENDS_CACHE_ENABLED": "true"}):
        result = asyncio.run(
            friends_stories_page(
                cache,
                viewer="v1",
                page=1,
                limit=20,
                canonical=lambda **kw: [],
                raw_candidates=lambda v, c: [],
                hydrate=lambda ids: [s1, s2, s3],
                authorized=lambda v: {"u1"},
                visible=lambda rows, v: [r for r in rows if not r.get("expires_at")],
                serialize=lambda rows, v: rows,
            )
        )
    assert [r["id"] for r in result] == ["s1", "s2"]


def test_create_story_idempotency_returns_existing_without_duplicate_insert():
    user = str(uuid.uuid4())
    existing = _story_row(user_id=user, audience="friends", idempotency_key="idem-123")
    req = SimpleNamespace(app=SimpleNamespace(state=SimpleNamespace(ht_cache=None)), headers={})
    body = stories_router.StoryCreate(
        caption="hi",
        audience=stories_router.StoryAudience.FRIENDS,
        image_urls=[f"story-assets/{user}/a.jpg"],
        idempotency_key="idem-123",
    )
    table_q = _make_query([existing])

    with (
        patch.object(stories_router, "resolve_canonical_user_id", return_value=user),
        patch.object(stories_router, "community_table", return_value=table_q),
        patch.object(stories_router, "_serialize_rows", side_effect=lambda r, u: r),
    ):
        out = stories_router.create_story(body=body, request=req, user_id=user)
        assert out["id"] == existing["id"]
        table_q.insert.assert_not_called()


def test_create_story_validates_and_reconciles_selected_challenge():
    user = str(uuid.uuid4())
    cid = str(uuid.uuid4())
    created = _story_row(user_id=user, audience="challenges", challenge_id=cid)
    req = SimpleNamespace(app=SimpleNamespace(state=SimpleNamespace(ht_cache=None)), headers={})
    body = stories_router.StoryCreate(
        caption="workout",
        audience=stories_router.StoryAudience.CHALLENGES,
        image_urls=[f"story-assets/{user}/a.jpg"],
        challenge_id=cid,
    )

    challenges_q = _make_query([{"id": cid}])
    participants_q = _make_query([{"id": str(uuid.uuid4())}])

    def _challenge_table(name):
        return challenges_q if name == "challenges" else participants_q

    stories_q = _make_query([created])

    with (
        patch.dict(os.environ, {"HT_MODERATION_SOCIAL_WRITE_GUARD": "0", "HT_MODERATION_STORY_MEDIA_WRITE_GUARD": "0"}),
        patch.object(stories_router, "resolve_canonical_user_id", return_value=user),
        patch.object(stories_router, "get_linked_user_ids", return_value=[user]),
        patch.object(stories_router, "community_table", return_value=stories_q),
        patch("repositories.challenges.challenge_table", side_effect=_challenge_table),
        patch("repositories.moderation.get_upload_intent_by_key", return_value=None),
        patch("services.activity_adapters.reconcile_story_challenges") as mock_reconcile,
        patch.object(stories_router, "_serialize_rows", side_effect=lambda r, u: [{"id": r[0]["id"], "challengeId": r[0].get("challenge_id")}]),
    ):
        out = stories_router.create_story(body=body, request=req, user_id=user)
        assert out["challengeId"] == cid
        mock_reconcile.assert_called_once_with(user_id=user, story_id=created["id"], challenge_id=cid)


def test_caption_limit_50000_on_create_and_update():
    user = str(uuid.uuid4())
    long_ok = "a" * 50000
    too_long = "a" * 50001
    m = stories_router.StoryCreate(
        caption=long_ok,
        audience=stories_router.StoryAudience.FRIENDS,
        image_urls=[f"story-assets/{user}/a.jpg"],
    )
    assert len(m.caption) == 50000
    u = stories_router.StoryUpdate(caption=long_ok)
    assert len(u.caption) == 50000

    with pytest.raises(ValidationError):
        stories_router.StoryCreate(
            caption=too_long,
            audience=stories_router.StoryAudience.FRIENDS,
            image_urls=[f"story-assets/{user}/a.jpg"],
        )
    with pytest.raises(ValidationError):
        stories_router.StoryUpdate(caption=too_long)


def test_get_story_by_id_route_and_delete_upload_route():
    from fastapi import FastAPI

    app = FastAPI()
    app.include_router(stories_router.router, prefix="/api/stories")
    user = str(uuid.uuid4())
    sid = str(uuid.uuid4())
    app.dependency_overrides[stories_router.get_current_user] = lambda: user
    client = TestClient(app)

    row = _story_row(story_id=sid, user_id=user, audience="friends")
    with (
        patch.object(stories_router, "_load_story_for_view", return_value=row),
        patch.object(stories_router, "_serialize_rows", return_value=[{"id": sid, "caption": "hello"}]),
    ):
        resp = client.get(f"/api/stories/{sid}")
        assert resp.status_code == 200
        assert resp.json()["id"] == sid

    with (
        patch.object(stories_router, "resolve_canonical_user_id", return_value=user),
        patch.object(stories_router, "get_linked_user_ids", return_value=[user]),
        patch("repositories.moderation.get_upload_intent_by_key", return_value=None),
        patch("repositories.moderation.get_attached_story_for_object", return_value=None),
        patch.object(stories_router, "community_table", return_value=_make_query([])),
        patch.object(stories_router, "delete_object") as mock_del,
    ):
        del_resp = client.request(
            "DELETE",
            "/api/stories/upload",
            json={"url": f"story-assets/{user}/temp.jpg"},
        )
        assert del_resp.status_code == 200
        mock_del.assert_called_once_with("story-assets", f"{user}/temp.jpg", private=True)
