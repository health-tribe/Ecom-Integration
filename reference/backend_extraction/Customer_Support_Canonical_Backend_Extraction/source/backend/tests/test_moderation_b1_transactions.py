"""B1 transaction guardrail tests. No database connection used."""
from unittest.mock import MagicMock, patch
import pytest
from services import moderation_transactions as b1

U1='11111111-1111-4111-8111-111111111111'
U2='22222222-2222-4222-8222-222222222222'
U3='33333333-3333-4333-8333-333333333333'

@pytest.mark.parametrize('decision', ['CONFIRMED','DISMISSED','NO_ACTION'])
def test_decision_cannot_start_without_db_or_role_caller(decision):
    with patch.object(b1,'_get_connection',side_effect=RuntimeError('No DB connection')):
        with pytest.raises(RuntimeError,match='No DB'):
            b1.decide_case(case_id=U1,moderator_id=U2,decision=decision,reason='Reviewed and verified')

def test_invalid_decision_does_not_open_db():
    with patch.object(b1,'_get_connection') as getter:
        with pytest.raises(ValueError, match='Unsupported'):
            b1.decide_case(case_id=U1, moderator_id=U2, decision='BAN', reason='Reason')
        getter.assert_not_called()

def test_self_report_fails_before_db():
    with patch.object(b1,'_get_connection') as getter:
        with pytest.raises(ValueError,match='Self-report'):
            b1.record_report(reporter_id=U1,subject_id=U1,target_type='STORY',target_id=U3,category_code='HARASSMENT')
        getter.assert_not_called()

def test_report_excess_details_fails_before_db():
    with patch.object(b1,'_get_connection') as getter:
        with pytest.raises(ValueError, match='Details'):
            b1.record_report(reporter_id=U1,subject_id=U2,target_type='STORY',target_id=U3,category_code='HARASSMENT',details='a'*4001)
        getter.assert_not_called()

def test_report_rolls_back_on_database_error():
    conn=MagicMock()
    cur=conn.cursor.return_value.__enter__.return_value
    cur.execute.side_effect=RuntimeError('simulated DB failure')
    with patch.object(b1,'_get_connection',return_value=conn):
        with pytest.raises(RuntimeError,match='simulated DB'):
            b1.record_report(reporter_id=U1,subject_id=U2,target_type='STORY',target_id=U3,category_code='HARASSMENT')
    conn.rollback.assert_called_once()
    conn.close.assert_called_once()
    conn.commit.assert_not_called()

def test_decision_rolls_back_on_database_error():
    conn=MagicMock()
    cur=conn.cursor.return_value.__enter__.return_value
    cur.execute.side_effect=RuntimeError('simulated DB failure')
    with patch.object(b1,'_get_connection',return_value=conn):
        with pytest.raises(RuntimeError,match='simulated DB'):
            b1.decide_case(case_id=U1,moderator_id=U2,decision='CONFIRMED',reason='Reviewed evidence')
    conn.rollback.assert_called_once()
    conn.close.assert_called_once()
    conn.commit.assert_not_called()


def test_strike_ladder_contract():
    assert b1.DURATIONS == {7:1,8:3,9:7}
