from types import SimpleNamespace

import pytest
from fastapi import HTTPException

from routers import stories


def test_comment_like_is_idempotent_and_checked_against_its_story(monkeypatch):
    story_id = "00000000-0000-0000-0000-000000000001"
    comment_id = "00000000-0000-0000-0000-000000000002"
    viewer_id = "00000000-0000-0000-0000-000000000003"
    rows = {"story_comments": [{"story_id": story_id, "id": comment_id}],
            "story_comment_likes": []}

    class Table:
        def __init__(self, name):
            self.name = name
            self.filters = {}
            self.remove = False
            self.insert = None

        def select(self, fields):
            return self

        def eq(self, field, value):
            self.filters[field] = [value]
            return self

        def in_(self, field, values):
            self.filters[field] = values
            return self

        def limit(self, count):
            return self

        def delete(self):
            self.remove = True
            return self

        def upsert(self, row, on_conflict):
            assert on_conflict == "comment_id,user_id"
            self.insert = row
            return self

        def execute(self):
            table = rows[self.name]
            matching = [
                row for row in table
                if all(row[field] in values for field, values in self.filters.items())
            ]
            if self.remove:
                rows[self.name] = [row for row in table if row not in matching]
            if self.insert is not None and self.insert not in table:
                table.append(self.insert)
            return SimpleNamespace(data=matching)

    monkeypatch.setattr(stories, "community_table", Table)
    monkeypatch.setattr(stories, "resolve_canonical_user_id", lambda value: value)
    monkeypatch.setattr(stories, "get_linked_user_ids", lambda value: [value])
    monkeypatch.setattr(stories, "_moderation_check_story_interaction", lambda *_: None)
    monkeypatch.setattr(stories, "_load_story_for_view", lambda *_: {})

    like = stories.StoryCommentLikeUpdate(liked=True)
    unlike = stories.StoryCommentLikeUpdate(liked=False)
    assert stories.set_comment_like(story_id, comment_id, like, viewer_id) == {
        "isLiked": True, "likesCount": 1,
    }
    assert stories.set_comment_like(story_id, comment_id, like, viewer_id) == {
        "isLiked": True, "likesCount": 1,
    }
    with pytest.raises(HTTPException) as failure:
        stories.set_comment_like(viewer_id, comment_id, unlike, viewer_id)
    assert failure.value.status_code == 404
    assert stories.set_comment_like(story_id, comment_id, unlike, viewer_id) == {
        "isLiked": False, "likesCount": 0,
    }
