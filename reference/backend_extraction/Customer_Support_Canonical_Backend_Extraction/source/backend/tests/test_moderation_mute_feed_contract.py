"""Source checks for staged feed-only mute filtering contract."""
from pathlib import Path

ROOT = Path(__file__).parents[1]


def test_stories_mute_gated_and_distinct_from_direct_content_authorization():
    stories = (ROOT / 'routers/stories.py').read_text()
    access = (ROOT / 'services/moderation_access.py').read_text()
    assert 'HT_MODERATION_MUTE_FEED_GUARD' in stories
    assert 'get_muted_candidate_ids(viewer, authors)' in stories
    assert 'self._repo.check_mute_exists(viewer_id, target_id)' in access


def test_snapshots_mute_gated_with_author_id():
    snapshots = (ROOT / 'routers/snapshots.py').read_text()
    assert 'HT_MODERATION_MUTE_FEED_GUARD' in snapshots
    assert 'author_id' in snapshots
    assert 'get_muted_candidate_ids' in snapshots


def test_bulk_mute_lookup_directional():
    repo = (ROOT / 'repositories/moderation.py').read_text()
    assert 'def get_muted_candidate_ids(' in repo
    assert 'WHERE muter_user_id=%s::uuid' in repo
