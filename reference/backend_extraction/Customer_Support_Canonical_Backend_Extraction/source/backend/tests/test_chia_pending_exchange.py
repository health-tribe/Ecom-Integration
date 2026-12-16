import sys
from pathlib import Path
from unittest.mock import Mock
import pytest
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from services.chia_pending_exchange import PendingRotation, PendingExchangeBlocked, exchange_pending_rotation
R = PendingRotation('c7aeaf40-60bb-4356-98ef-bee3ec70c601','a49fade1-b206-421a-933f-90056ed8ab11','new-sub','ht-2e700298-323d-4e75-a10d-a362608a1161','ap-south-1_GS58zvUjh','53oiehd1bqdnk2esug9o6h2n0a')
A='0cebc25a-3317-4848-a7d4-4f346f0f9fc5'
C='ed7bbf51-4caa-48b1-8f89-3fb027b8bf0b'

def sdk(token='token'):
    x=Mock()
    x.initiate_auth.return_value={'ChallengeName':'CUSTOM_CHALLENGE','Session':'session','ChallengeParameters':{'challenge_id':C}}
    x.respond_to_auth_challenge.return_value={'AuthenticationResult':{'AccessToken':token}}
    return x

def test_invalid_owner_blocks_before_aws():
    bad=PendingRotation(R.rotation_id,'invalid',R.new_sub,R.username,R.pool_id,R.client_id)
    client=sdk()
    with pytest.raises(PendingExchangeBlocked):
        exchange_pending_rotation(rotation=bad,verified_attempt_id=A,cognito=client,authorize_grant=Mock(),attest_login=Mock())
    client.initiate_auth.assert_not_called()

def test_no_grant_when_challenge_is_incorrect():
    client=sdk()
    client.initiate_auth.return_value={'ChallengeName':'PASSWORD_VERIFIER','Session':'session'}
    grant=Mock()
    with pytest.raises(PendingExchangeBlocked):
        exchange_pending_rotation(rotation=R,verified_attempt_id=A,cognito=client,authorize_grant=grant,attest_login=Mock())
    grant.assert_not_called()

def test_no_attestation_if_cognito_returns_no_token():
    client=sdk(None)
    attest=Mock()
    with pytest.raises(PendingExchangeBlocked):
        exchange_pending_rotation(rotation=R,verified_attempt_id=A,cognito=client,authorize_grant=Mock(),attest_login=attest)
    attest.assert_not_called()

def test_happy_path_requires_verified_jwt(monkeypatch):
    monkeypatch.setattr('services.chia_pending_exchange.verify_pending_access_token', lambda **kw: R.new_sub)
    grant=Mock()
    attest=Mock(return_value=R.rotation_id)
    assert exchange_pending_rotation(rotation=R,verified_attempt_id=A,cognito=sdk(),authorize_grant=grant,attest_login=attest)==R.rotation_id
    grant.assert_called_once()
    attest.assert_called_once()
