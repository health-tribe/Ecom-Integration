from datetime import datetime, timezone, timedelta
from unittest.mock import Mock
import pytest
import jwt
from cryptography.hazmat.primitives.asymmetric import rsa
from services.chia_pending_jwt import PendingIdentity, PendingIdentityRejected, verify_pending_access_token

KEY = rsa.generate_private_key(public_exponent=65537, key_size=2048)
EXPECTED = PendingIdentity('new-sub', 'ht-123e4567-e89b-42d3-a456-426614174000', 'ap-south-1_GS58zvUjh', 'app-client')
ISS = 'https://cognito-idp.ap-south-1.amazonaws.com/ap-south-1_GS58zvUjh'

def make_token(**overrides):
    now = datetime.now(timezone.utc)
    payload = {'iss': ISS, 'exp': now + timedelta(minutes=5), 'iat': now,
               'sub': 'new-sub', 'username': EXPECTED.username, 'token_use': 'access', 'client_id': 'app-client'}
    payload.update(overrides)
    return jwt.encode(payload, KEY, algorithm='RS256')

def verify(token):
    mock = Mock()
    mock.get_signing_key_from_jwt.return_value.key = KEY.public_key()
    return verify_pending_access_token(token=token, expected=EXPECTED, jwk_client=mock)

def test_valid_pending_subject_only():
    assert verify(make_token()) == 'new-sub'

@pytest.mark.parametrize('field,value', [
    ('sub', 'old-sub'), ('username', 'wrong'), ('client_id', 'other'),
    ('token_use', 'id'), ('iss', 'https://example.com')])
def test_reject_mismatches(field, value):
    with pytest.raises(PendingIdentityRejected):
        verify(make_token(**{field: value}))

def test_expired():
    with pytest.raises(PendingIdentityRejected):
        verify(make_token(exp=datetime.now(timezone.utc) - timedelta(seconds=1)))
