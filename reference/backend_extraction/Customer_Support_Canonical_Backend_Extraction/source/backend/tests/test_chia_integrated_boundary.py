from pathlib import Path
from unittest.mock import patch
import pytest

def test_invalid_pending_does_not_authenticate():
    from lambdas.cognito_otp.verify_auth_challenge_response import lambda_handler
    event={'response':{},'request':{'privateChallengeParameters':
           {'challenge_id':'bad','nonce':'bad'},'challengeAnswer':'bad'}}
    with patch('lambdas.cognito_otp.verify_auth_challenge_response.assert_allowed',return_value=
               {'pool_id':'p','client_id':'c','username':'u','sub':'s'}), \
         patch('lambdas.cognito_otp.verify_auth_challenge_response.redeem_pending_grant',return_value=False), \
         patch('lambdas.cognito_otp.verify_auth_challenge_response.redeem_grant',return_value=False):
        assert lambda_handler(event,None)['response']['answerCorrect'] is False

def test_normal_login_fallback():
    from lambdas.cognito_otp.verify_auth_challenge_response import lambda_handler
    with patch('lambdas.cognito_otp.verify_auth_challenge_response.assert_allowed',return_value={}), \
         patch('lambdas.cognito_otp.verify_auth_challenge_response.redeem_pending_grant',return_value=False), \
         patch('lambdas.cognito_otp.verify_auth_challenge_response.redeem_grant',return_value=True):
        assert lambda_handler({'request':{}},None)['response']['answerCorrect'] is True

def test_db_errors_fail_closed():
    from lambdas.cognito_otp.verify_auth_challenge_response import lambda_handler

    event = {"request": {}, "response": {}}

    with patch(
        "lambdas.cognito_otp.verify_auth_challenge_response.assert_allowed",
        return_value={}
    ), patch(
        "lambdas.cognito_otp.verify_auth_challenge_response.redeem_grant",
        return_value=False
    ), patch(
        "lambdas.cognito_otp.verify_auth_challenge_response.redeem_pending_grant",
        side_effect=RuntimeError("db")
    ), patch.dict(
        "os.environ", {"CHIA_PENDING_AUTH_ENABLED": "true"}
    ):
        with pytest.raises(RuntimeError):
            lambda_handler(event, None)

    assert event["response"]["answerCorrect"] is False


def test_disabled_pending_auth_never_queries_pending_database():
    from lambdas.cognito_otp.verify_auth_challenge_response import lambda_handler

    with patch(
        "lambdas.cognito_otp.verify_auth_challenge_response.assert_allowed",
        return_value={}
    ), patch(
        "lambdas.cognito_otp.verify_auth_challenge_response.redeem_grant",
        return_value=False
    ), patch(
        "lambdas.cognito_otp.verify_auth_challenge_response.redeem_pending_grant"
    ) as pending, patch.dict(
        "os.environ", {"CHIA_PENDING_AUTH_ENABLED": "false"}
    ):
        result = lambda_handler({"request": {}}, None)

    assert result["response"]["answerCorrect"] is False
    pending.assert_not_called()


def test_sql_requires_second_consumed_attempt():
    sql=(Path(__file__).resolve().parents[1]/'migrations/20261026_chia_integrated_pending_auth_REVIEW.sql').read_text()
    for part in ['a.id<>r.verified_attempt_id','a.consumed_at IS NOT NULL',
                 'g.consumed_at IS NOT NULL','g.attested_at IS NULL',
                 'c.cognito_sub=r.new_cognito_sub','REVOKE ALL ON FUNCTION']:
        assert part in sql
