"""Offline regression tests for moderation report idempotency."""

from unittest.mock import MagicMock, patch

import pytest

from services import moderation_transactions as tx


REPORTER = "11111111-1111-4111-8111-111111111111"
SUBJECT = "22222222-2222-4222-8222-222222222222"
TARGET = "33333333-3333-4333-8333-333333333333"
OTHER_TARGET = "44444444-4444-4444-8444-444444444444"
REQUEST_ID = "55555555-5555-4555-8555-555555555555"
REPORT_ID = "66666666-6666-4666-8666-666666666666"
CASE_ID = "77777777-7777-4777-8777-777777777777"


def connection_with_rows(rows):
    conn = MagicMock()
    cursor = conn.cursor.return_value.__enter__.return_value
    cursor.fetchone.side_effect = rows
    return conn, cursor


def submit(**overrides):
    args = dict(
        reporter_id=REPORTER,
        subject_id=SUBJECT,
        target_type="STORY",
        target_id=TARGET,
        category_code="SPAM",
        details=None,
        client_request_id=REQUEST_ID,
    )
    args.update(overrides)
    return tx.record_report(**args)


def test_identical_request_returns_original_report_and_case():
    conn, cursor = connection_with_rows([
        {
            "id": REPORT_ID,
            "case_id": CASE_ID,
            "subject_user_id": SUBJECT,
            "target_type": "STORY",
            "target_id": TARGET,
            "category_code": "SPAM",
            "details": None,
        },
    ])

    with patch.object(tx, "_get_connection", return_value=conn):
        result = submit()

    assert result == {
        "report_id": REPORT_ID,
        "case_id": CASE_ID,
        "duplicate": True,
    }
    conn.commit.assert_called_once()
    conn.rollback.assert_not_called()
    conn.close.assert_called_once()

    sql = "\n".join(str(call.args[0]) for call in cursor.execute.call_args_list)
    assert "client_request_id=%s::uuid" in sql
    assert "INSERT INTO public.moderation_reports" not in sql
    assert "INSERT INTO public.moderation_audit_log" not in sql


    statements = [str(call.args[0]) for call in cursor.execute.call_args_list]
    request_idx = next(i for i, sql in enumerate(statements)
                       if "client_request_id=%s::uuid" in sql)
    assert not any("FROM public.moderation_categories" in sql
                   for sql in statements[:request_idx + 1])
    assert not any("FROM public.moderation_categories" in sql
                   for sql in statements)


def test_disabled_category_does_not_block_identical_historical_retry():
    conn, cursor = connection_with_rows([{
        "id": REPORT_ID,
        "case_id": CASE_ID,
        "subject_user_id": SUBJECT,
        "target_type": "STORY",
        "target_id": TARGET,
        "category_code": "SPAM",
        "details": None,
    }])

    with patch.object(tx, "_get_connection", return_value=conn):
        result = submit()

    assert result["duplicate"] is True
    assert result["report_id"] == REPORT_ID
    assert result["case_id"] == CASE_ID

    sql = "\n".join(str(call.args[0]) for call in cursor.execute.call_args_list)
    assert "FROM public.moderation_categories" not in sql
    assert "INSERT INTO public.moderation_reports" not in sql
    conn.commit.assert_called_once()


def test_disabled_category_rejects_new_request():
    conn, cursor = connection_with_rows([
        None,
        None,
    ])

    with patch.object(tx, "_get_connection", return_value=conn):
        with pytest.raises(ValueError, match="Reporting category not enabled"):
            submit()

    sql = "\n".join(str(call.args[0]) for call in cursor.execute.call_args_list)
    assert "FROM public.moderation_categories" in sql
    assert "INSERT INTO public.moderation_reports" not in sql
    conn.rollback.assert_called_once()
    conn.commit.assert_not_called()


@pytest.mark.parametrize("changes", [
    {"target_id": OTHER_TARGET},
    {"category_code": "HARASSMENT"},
    {"details": "Changed details"},
])
def test_request_id_reuse_with_changed_payload_is_rejected(changes):
    conn, cursor = connection_with_rows([
        {
            "id": REPORT_ID,
            "case_id": CASE_ID,
            "subject_user_id": SUBJECT,
            "target_type": "STORY",
            "target_id": TARGET,
            "category_code": "SPAM",
            "details": None,
        },
    ])

    with patch.object(tx, "_get_connection", return_value=conn):
        with pytest.raises(tx.ReportIdempotencyConflict):
            submit(**changes)

    conn.commit.assert_not_called()
    conn.rollback.assert_called_once()
    conn.close.assert_called_once()


def test_same_target_with_new_request_id_returns_original_report():
    conn, cursor = connection_with_rows([
        {"severity": "LOW"},
        {"id": REPORT_ID, "case_id": CASE_ID},
    ])

    with patch.object(tx, "_get_connection", return_value=conn):
        result = submit(client_request_id=None)

    assert result == {
        "report_id": REPORT_ID,
        "case_id": CASE_ID,
        "duplicate": True,
    }
    conn.commit.assert_called_once()

    sql = "\n".join(str(call.args[0]) for call in cursor.execute.call_args_list)
    assert "INSERT INTO public.moderation_reports" not in sql


def test_reporter_advisory_lock_precedes_subject_and_target():
    conn, cursor = connection_with_rows([
        {
            "id": REPORT_ID,
            "case_id": CASE_ID,
            "subject_user_id": SUBJECT,
            "target_type": "STORY",
            "target_id": TARGET,
            "category_code": "SPAM",
            "details": None,
        },
    ])

    with patch.object(tx, "_get_connection", return_value=conn):
        submit()

    locks = [
        call.args[1][0]
        for call in cursor.execute.call_args_list
        if "pg_advisory_xact_lock" in str(call.args[0])
    ]

    assert locks == [
        f"reporter:{REPORTER}",
        f"subject:{SUBJECT}",
        f"mod:STORY:{TARGET}",
    ]
