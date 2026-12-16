import os
from pathlib import Path
from unittest.mock import patch
import pytest

from services.chia_environment import assert_chia_environment
from lambdas.cognito_otp.verify_auth_challenge_response import lambda_handler


@pytest.mark.parametrize('pool,client', [
    ('ap-south-1_2VgUbt450', '7edqre6h7kr3p8g2kubtgg3t0e'),
    ('ap-south-1_GS58zvUjh', '53oiehd1bqdnk2esug9o6h2n0a'),
])
def test_approved_cognito_pairs(pool, client):
    assert_chia_environment(pool, client)


def test_cross_environment_pair_rejected():
    with pytest.raises(ValueError):
        assert_chia_environment('ap-south-1_2VgUbt450', '53oiehd1bqdnk2esug9o6h2n0a')


def _verify(normal=False, pending=False, enabled=None):
    event = {'request': {'privateChallengeParameters': {'challenge_id': 'id', 'nonce': 'n'}, 'challengeAnswer': 'a'}}
    env = {} if enabled is None else {'CHIA_PENDING_AUTH_ENABLED': enabled}
    with patch.dict(os.environ, env, clear=True), \
        patch('lambdas.cognito_otp.verify_auth_challenge_response.assert_allowed', return_value={}), \
        patch('lambdas.cognito_otp.verify_auth_challenge_response.redeem_grant', return_value=normal) as main, \
        patch('lambdas.cognito_otp.verify_auth_challenge_response.redeem_pending_grant', return_value=pending) as pend:
        result = lambda_handler(event, None)
    return result, main, pend


def test_normal_login_works_without_pending_sql():
    result, main, pend = _verify(normal=True)
    assert result['response']['answerCorrect'] is True
    main.assert_called_once()
    pend.assert_not_called()


def test_pending_sql_never_called_by_default():
    result, _, pend = _verify(normal=False)
    assert result['response']['answerCorrect'] is False
    pend.assert_not_called()


def test_pending_enabled_explicitly():
    result, _, pend = _verify(normal=False, pending=True, enabled='true')
    assert result['response']['answerCorrect'] is True
    pend.assert_called_once()


def test_enabled_pending_db_error_cannot_authenticate():
    with patch.dict(os.environ, {'CHIA_PENDING_AUTH_ENABLED':'true'}, clear=True), \
         patch('lambdas.cognito_otp.verify_auth_challenge_response.assert_allowed', return_value={}), \
         patch('lambdas.cognito_otp.verify_auth_challenge_response.redeem_grant', return_value=False), \
         patch('lambdas.cognito_otp.verify_auth_challenge_response.redeem_pending_grant', side_effect=RuntimeError('db down')):
        with pytest.raises(RuntimeError):
            lambda_handler({'request': {}}, None)


def test_sql_versions_pin_distinct_cognito_pairs():
    root = Path(__file__).resolve().parents[1] / 'migrations'
    uat = (root / '20261026_chia_integrated_pending_auth_uat_REVIEW.sql').read_text()
    prod = (root / '20261026_chia_integrated_pending_auth_production_REVIEW.sql').read_text()
    assert 'ap-south-1_2VgUbt450' in uat
    assert '7edqre6h7kr3p8g2kubtgg3t0e' in uat
    assert 'ap-south-1_GS58zvUjh' not in uat
    assert 'ap-south-1_GS58zvUjh' in prod
    assert '53oiehd1bqdnk2esug9o6h2n0a' in prod
    assert 'ap-south-1_2VgUbt450' not in prod
