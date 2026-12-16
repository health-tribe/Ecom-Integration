"""Phase B1.1 isolated service tests, no live DB access."""
from unittest.mock import MagicMock, patch
import pytest
from services import moderation_transactions as tx

U1="11111111-1111-4111-8111-111111111111"
U2="22222222-2222-4222-8222-222222222222"

def _connection_error(fn, **kwargs):
    conn=MagicMock()
    conn.cursor.return_value.__enter__.return_value.execute.side_effect=RuntimeError("DB failure")
    with patch.object(tx,"_get_connection",return_value=conn):
        with pytest.raises(RuntimeError,match="DB failure"):
            fn(**kwargs)
    conn.rollback.assert_called_once()
    conn.commit.assert_not_called()
    conn.close.assert_called_once()

def test_warning_delivery_rolls_back():
    _connection_error(tx.record_first_warning_delivery,user_id=U1,notification_id=U2)

def test_appeal_rolls_back():
    _connection_error(tx.decide_appeal,appeal_id=U1,reviewer_id=U2,approved=True,reason="Evidence accepted")

def test_appeal_invalid_decision_no_db():
    with patch.object(tx,"_get_connection") as db:
        with pytest.raises(ValueError,match="boolean"):
            tx.decide_appeal(appeal_id=U1,reviewer_id=U2,approved="yes",reason="Valid reason")
        db.assert_not_called()

def test_first_warning_rejects_invalid_uuid():
    with patch.object(tx,"_get_connection") as db:
        with pytest.raises(ValueError):
            tx.record_first_warning_delivery(user_id="bad",notification_id=U2)
        db.assert_not_called()

def test_applied_code_contains_scope_and_warning_checks():
    import inspect
    report=inspect.getsource(tx.record_report)
    appeal=inspect.getsource(tx.decide_appeal)
    assert "and target_type in CONTENT_TYPES" in report
    assert "target_type in POST_TYPES" in report
    assert "Shared warning batch requires batch-wide adjudication" in appeal
    assert "FOR UPDATE" in appeal
