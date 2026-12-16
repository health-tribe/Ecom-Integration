"""Mocked transaction contract checks; not a live DB concurrency test."""
from services.moderation_follow_sync import remove_follow_edges_in_transaction


class Cursor:
    def __init__(self, fail_at=None):
        self.calls = []
        self.fail_at = fail_at

    def execute(self, query, args):
        self.calls.append((query, args))
        if self.fail_at == len(self.calls):
            raise RuntimeError("db write failure")


def test_both_tables_and_both_directions():
    cur = Cursor()
    remove_follow_edges_in_transaction(cur, "a", "b")
    assert len(cur.calls) == 2
    assert "public.user_relationships" in cur.calls[0][0]
    assert "public.user_follows" in cur.calls[1][0]
    for sql, args in cur.calls:
        assert "follower_id" in sql and "following_id" in sql
        assert args == ("a", "b", "b", "a")


def test_database_errors_propagate_for_caller_rollback():
    import pytest
    with pytest.raises(RuntimeError, match="db write failure"):
        remove_follow_edges_in_transaction(Cursor(fail_at=2), "a", "b")


def test_block_routes_use_atomic_relationship_transactions():
    from pathlib import Path

    router = Path("routers/moderation.py").read_text()
    service = Path("services/social_relationship_transactions.py").read_text()

    assert "block_atomic(actor, target)" in router
    assert "unblock_atomic(actor, target)" in router
    assert "await _after_relationship_change" in router

    assert "with relationship_transaction(actor_id, target_id)" in service
    assert "_delete_follow_direction(" in service
    assert "INSERT INTO public.user_blocks" in service
    assert "DELETE FROM public.user_blocks" in service
