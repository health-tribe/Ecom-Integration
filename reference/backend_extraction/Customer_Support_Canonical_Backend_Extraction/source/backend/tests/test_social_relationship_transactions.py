"""Regression tests for atomic relationship transaction infrastructure."""

from uuid import UUID
from unittest.mock import MagicMock, patch

import pytest

from services import social_relationship_transactions as tx


A = "a49fade1-b206-421a-933f-90056ed8ab11"
B = "10f6dffb-ea6c-4322-bc4b-5adfd82d627d"


def test_profile_locks_are_deterministically_ordered():
    cursor = MagicMock()
    cursor.fetchone.return_value = (A,)

    tx.lock_profile_pair(cursor, B, A)

    locked = [
        call.args[1][0]
        for call in cursor.execute.call_args_list
    ]

    assert locked == sorted([A, B], key=UUID)
    assert all("FOR UPDATE" in call.args[0]
               for call in cursor.execute.call_args_list)


def test_missing_profile_rejects_transaction():
    cursor = MagicMock()
    cursor.fetchone.return_value = None

    with pytest.raises(tx.SocialRelationshipNotFound):
        tx.lock_profile_pair(cursor, A, B)


def test_blocked_follow_is_rejected():
    cursor = MagicMock()
    cursor.fetchone.return_value = (1,)

    with pytest.raises(tx.SocialRelationshipBlocked):
        tx.require_not_blocked(cursor, A, B)


def test_transaction_rolls_back_on_write_failure():
    connection = MagicMock()
    cursor = MagicMock()

    connection.cursor.return_value.__enter__.return_value = cursor
    cursor.fetchall.return_value = [(A, A), (B, B)]
    cursor.fetchone.return_value = (A,)

    with patch.object(tx, "_get_connection", return_value=connection):
        with pytest.raises(RuntimeError, match="simulated write failure"):
            with tx.relationship_transaction(A, B):
                raise RuntimeError("simulated write failure")

    connection.rollback.assert_called_once()
    connection.commit.assert_not_called()
    connection.close.assert_called_once()


def test_transaction_commits_on_success():
    connection = MagicMock()
    cursor = MagicMock()

    connection.cursor.return_value.__enter__.return_value = cursor
    cursor.fetchall.return_value = [(A, A), (B, B)]
    cursor.fetchone.return_value = (A,)

    with patch.object(tx, "_get_connection", return_value=connection):
        with tx.relationship_transaction(A, B):
            pass

    connection.commit.assert_called_once()
    connection.rollback.assert_not_called()
    connection.close.assert_called_once()


def test_accept_preserves_canonical_relationship_row():
    """Acceptance must update, not delete, the canonical relationship."""
    from unittest.mock import patch

    statements = []

    class Cursor:
        def execute(self, query, params=None):
            statements.append((" ".join(query.split()), params))

        def fetchall(self):
            return [(A, B, "PENDING")]

        def fetchone(self):
            return None

    from contextlib import contextmanager

    @contextmanager
    def fake_transaction(actor, requester):
        yield Cursor(), actor, requester

    with patch.object(tx, "relationship_transaction", fake_transaction):
        with patch.object(tx, "require_not_blocked"):
            with patch.object(tx, "get_aliases", side_effect=lambda cur, uid: [uid]):
                result = tx.accept_follow_atomic(B, A)

    assert result["status"] == "ACCEPTED"

    relationship_upserts = [
        statement for statement, _ in statements
        if "UPDATE public.user_relationships" in statement
    ]
    assert len(relationship_upserts) == 1
    assert "status = 'PENDING'" in relationship_upserts[0]

    relationship_deletes = [
        (statement, params) for statement, params in statements
        if "DELETE FROM public.user_relationships" in statement
    ]
    assert len(relationship_deletes) == 1
    assert "AND NOT" in relationship_deletes[0][0]
    assert relationship_deletes[0][1][-2:] == (A, B)


def test_accept_second_table_failure_rolls_back():
    """Failure writing legacy follows must abort the whole transaction."""
    connection = MagicMock()
    cursor = MagicMock()

    connection.cursor.return_value.__enter__.return_value = cursor

    def execute(query, params=None):
        normalized = " ".join(query.split())
        if "INSERT INTO public.user_follows" in normalized:
            raise RuntimeError("simulated second-table failure")

    cursor.execute.side_effect = execute
    cursor.fetchall.side_effect = [
        [(B, B), (A, A)],
        [(A,)],
        [(B,)],
        [(A, B, "PENDING")],
    ]
    cursor.fetchone.side_effect = [(A,), (B,), None, None]

    with patch.object(tx, "_get_connection", return_value=connection):
        with pytest.raises(RuntimeError, match="second-table failure"):
            tx.accept_follow_atomic(B, A)

    connection.rollback.assert_called_once()
    connection.commit.assert_not_called()
    connection.close.assert_called_once()


def _mock_follow_transaction(*, existing_rows, legacy_exists, private):
    """Record SQL and simulate the authoritative reads for follow_atomic."""
    from contextlib import contextmanager

    statements = []

    class Cursor:
        def __init__(self):
            self.last_query = ""

        def execute(self, query, params=None):
            self.last_query = " ".join(query.split())
            statements.append((self.last_query, params))

        def fetchone(self):
            if "SELECT is_private" in self.last_query:
                return (private,)
            if "SELECT 1 FROM public.user_follows" in self.last_query:
                return (1,) if legacy_exists else None
            return None

        def fetchall(self):
            if "SELECT follower_id, following_id, status::text" in self.last_query:
                return existing_rows
            return []

    @contextmanager
    def transaction(actor, target):
        yield Cursor(), actor, target

    return transaction, statements


@pytest.mark.parametrize(
    "existing_rows,legacy_exists,private,expected_status",
    [
        ([(A, B, "ACCEPTED")], True, True, "ACCEPTED"),
        ([(A, B, "PENDING")], False, False, "PENDING"),
        ([], False, True, "PENDING"),
        ([], False, False, "ACCEPTED"),
        ([], True, True, "ACCEPTED"),
    ],
)
def test_follow_status_transitions(
    existing_rows, legacy_exists, private, expected_status
):
    transaction, statements = _mock_follow_transaction(
        existing_rows=existing_rows,
        legacy_exists=legacy_exists,
        private=private,
    )

    with patch.object(tx, "relationship_transaction", transaction):
        with patch.object(tx, "require_not_blocked"):
            with patch.object(tx, "get_aliases", side_effect=lambda cur, uid: [uid]):
                result = tx.follow_atomic(A, B)

    assert result["status"] == expected_status

    relationship_writes = [
        query for query, _ in statements
        if "INSERT INTO public.user_relationships" in query
    ]

    assert len(relationship_writes) == 1
    assert "IS DISTINCT FROM EXCLUDED.status" in relationship_writes[0]

    if expected_status == "ACCEPTED":
        assert any(
            "INSERT INTO public.user_follows" in query
            for query, _ in statements
        )
    else:
        assert any(
            "DELETE FROM public.user_follows" in query
            for query, _ in statements
        )


def test_follow_consolidates_historical_aliases():
    alias = "175801de-8ee1-4dd6-bc1b-be1298fc2ec4"

    transaction, statements = _mock_follow_transaction(
        existing_rows=[(alias, B, "ACCEPTED")],
        legacy_exists=False,
        private=True,
    )

    with patch.object(tx, "relationship_transaction", transaction):
        with patch.object(tx, "require_not_blocked"):
            with patch.object(
                tx, "get_aliases",
                side_effect=lambda cur, uid: [uid, alias] if uid == A else [uid],
            ):
                result = tx.follow_atomic(A, B)

    assert result["status"] == "ACCEPTED"

    alias_deletes = [
        (query, params) for query, params in statements
        if "DELETE FROM public.user_relationships" in query
    ]

    assert len(alias_deletes) == 1
    assert alias in alias_deletes[0][1][0]
    assert alias_deletes[0][1][-2:] == (A, B)


def test_follow_second_table_failure_rolls_back():
    connection = MagicMock()
    cursor = MagicMock()
    connection.cursor.return_value.__enter__.return_value = cursor

    def execute(query, params=None):
        normalized = " ".join(query.split())
        if "INSERT INTO public.user_follows" in normalized:
            raise RuntimeError("simulated follow-table failure")

    cursor.execute.side_effect = execute
    cursor.fetchall.side_effect = [
        [(A, A), (B, B)],
        [(A,)],
        [(B,)],
        [],
    ]
    cursor.fetchone.side_effect = [
        (A,),
        (B,),
        None,
        (False,),
        None,
    ]

    with patch.object(tx, "_get_connection", return_value=connection):
        with pytest.raises(RuntimeError, match="follow-table failure"):
            tx.follow_atomic(A, B)

    connection.rollback.assert_called_once()
    connection.commit.assert_not_called()
    connection.close.assert_called_once()


def test_new_follow_does_not_enable_reconciliation_suppression():
    transaction, statements = _mock_follow_transaction(
        existing_rows=[],
        legacy_exists=False,
        private=False,
    )

    with patch.object(tx, "relationship_transaction", transaction):
        with patch.object(tx, "require_not_blocked"):
            with patch.object(tx, "get_aliases", side_effect=lambda cur, uid: [uid]):
                result = tx.follow_atomic(A, B)

    assert result["relationship_created"] is True
    assert result["aliases_reconciled"] is False
    assert not any("set_config(" in sql for sql, _ in statements)


def test_legacy_follow_suppresses_only_canonical_insertion():
    alias = "175801de-8ee1-4dd6-bc1b-be1298fc2ec4"

    transaction, statements = _mock_follow_transaction(
        existing_rows=[(alias, B, "ACCEPTED")],
        legacy_exists=False,
        private=True,
    )

    with patch.object(tx, "relationship_transaction", transaction):
        with patch.object(tx, "require_not_blocked"):
            with patch.object(
                tx,
                "get_aliases",
                side_effect=lambda cur, uid: [uid, alias] if uid == A else [uid],
            ):
                result = tx.follow_atomic(A, B)

    assert result["relationship_created"] is False
    assert result["aliases_reconciled"] is True
    assert result["status"] == "ACCEPTED"

    queries = [sql for sql, _ in statements]

    flag_on = next(
        i for i, (sql, params) in enumerate(statements)
        if "set_config(" in sql and "'on'" in sql
    )
    insert = next(
        i for i, sql in enumerate(queries)
        if "INSERT INTO public.user_relationships" in sql
    )
    flag_off = next(
        i for i, (sql, params) in enumerate(statements)
        if "set_config(" in sql and "'off'" in sql
    )

    assert flag_on < insert < flag_off
    assert sum("set_config(" in sql for sql in queries) == 2


def _mock_accept_transaction(rows, legacy_accepted=False):
    from contextlib import contextmanager

    statements = []

    class Cursor:
        def __init__(self):
            self.last_query = ""

        def execute(self, query, params=None):
            self.last_query = " ".join(query.split())
            statements.append((self.last_query, params))

        def fetchall(self):
            if "SELECT follower_id, following_id, status::text" in self.last_query:
                return rows
            return []

        def fetchone(self):
            if "SELECT 1 FROM public.user_follows" in self.last_query:
                return (1,) if legacy_accepted else None
            return None

    @contextmanager
    def transaction(actor, requester):
        yield Cursor(), actor, requester

    return transaction, statements


def test_accept_alias_only_pending_emits_one_transition():
    alias = "175801de-8ee1-4dd6-bc1b-be1298fc2ec4"

    transaction, statements = _mock_accept_transaction(
        [(alias, B, "PENDING")]
    )

    with patch.object(tx, "relationship_transaction", transaction):
        with patch.object(tx, "require_not_blocked"):
            with patch.object(
                tx, "get_aliases",
                side_effect=lambda cur, uid: [uid, alias] if uid == A else [uid],
            ):
                result = tx.accept_follow_atomic(B, A)

    assert result["accepted_now"] is True
    assert result["aliases_reconciled"] is True

    statements_only = [sql for sql, _ in statements]

    flag_on = next(
        i for i, sql in enumerate(statements_only)
        if "set_config(" in sql and "'on'" in sql
    )
    canonical_insert = next(
        i for i, sql in enumerate(statements_only)
        if "INSERT INTO public.user_relationships" in sql
    )
    flag_off = next(
        i for i, sql in enumerate(statements_only)
        if "set_config(" in sql and "'off'" in sql
    )
    accept_update = next(
        i for i, sql in enumerate(statements_only)
        if "UPDATE public.user_relationships" in sql
    )

    assert flag_on < canonical_insert < flag_off < accept_update
    assert sum("UPDATE public.user_relationships" in sql
               for sql in statements_only) == 1


def test_accept_existing_canonical_pending_without_suppression():
    transaction, statements = _mock_accept_transaction(
        [(A, B, "PENDING")]
    )

    with patch.object(tx, "relationship_transaction", transaction):
        with patch.object(tx, "require_not_blocked"):
            with patch.object(tx, "get_aliases", side_effect=lambda cur, uid: [uid]):
                result = tx.accept_follow_atomic(B, A)

    assert result["accepted_now"] is True
    assert result["aliases_reconciled"] is False
    assert not any("set_config(" in sql for sql, _ in statements)
    assert sum(
        "UPDATE public.user_relationships" in sql
        for sql, _ in statements
    ) == 1


def test_accept_existing_accepted_alias_sends_no_new_event():
    alias = "175801de-8ee1-4dd6-bc1b-be1298fc2ec4"

    transaction, statements = _mock_accept_transaction(
        [(alias, B, "ACCEPTED"), (A, B, "PENDING")]
    )

    with patch.object(tx, "relationship_transaction", transaction):
        with patch.object(tx, "require_not_blocked"):
            with patch.object(
                tx, "get_aliases",
                side_effect=lambda cur, uid: [uid, alias] if uid == A else [uid],
            ):
                result = tx.accept_follow_atomic(B, A)

    assert result["accepted_now"] is False

    queries = [sql for sql, _ in statements]
    flag_on = next(
        i for i, sql in enumerate(queries)
        if "set_config(" in sql and "'on'" in sql
    )
    update = next(
        i for i, sql in enumerate(queries)
        if "UPDATE public.user_relationships" in sql
    )
    flag_off = next(
        i for i, sql in enumerate(queries)
        if "set_config(" in sql and "'off'" in sql
    )

    assert flag_on < update < flag_off


def test_accept_without_pending_or_accepted_relationship_rejected():
    transaction, _ = _mock_accept_transaction([])

    with patch.object(tx, "relationship_transaction", transaction):
        with patch.object(tx, "require_not_blocked"):
            with patch.object(tx, "get_aliases", side_effect=lambda cur, uid: [uid]):
                with pytest.raises(tx.SocialRelationshipNotFound):
                    tx.accept_follow_atomic(B, A)
