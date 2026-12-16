"""Internal pending CHIA custom-auth exchange; never expose as an HTTP endpoint.

The grant writer supplied by the isolated runtime must verify and atomically
consume a *new*, independent MSG91 OTP proof for the replacement rotation.
"""
from __future__ import annotations
import secrets
import uuid
from dataclasses import dataclass
from typing import Callable
from services.chia_pending_jwt import PendingIdentity, verify_pending_access_token
from services.chia_environment import assert_chia_environment

class PendingExchangeBlocked(RuntimeError):
    pass

@dataclass(frozen=True)
class PendingRotation:
    rotation_id: str
    canonical_user_id: str
    new_sub: str
    username: str
    pool_id: str
    client_id: str


def exchange_pending_rotation(*, rotation: PendingRotation, verified_attempt_id: str,
                              cognito, authorize_grant: Callable,
                              attest_login: Callable, jwk_client=None) -> str:
    """Return rotation ID, never an application session or tokens.

    `authorize_grant` is a DB-owned, narrowly granted transactional operation
    accepting the verified attempt and challenge binding. It MUST reject a
    proof derived from the original reservation (fresh second OTP required).
    `attest_login` verifies JWT and inserts single-use SQL attestation.
    """
    try:
        rid = str(uuid.UUID(rotation.rotation_id))
        attempt = str(uuid.UUID(verified_attempt_id))
        owner = str(uuid.UUID(rotation.canonical_user_id))
    except (TypeError, ValueError, AttributeError) as exc:
        raise PendingExchangeBlocked('Invalid identity identifiers') from exc
    try:
        assert_chia_environment(rotation.pool_id, rotation.client_id)
    except ValueError as exc:
        raise PendingExchangeBlocked('Unexpected Cognito configuration') from exc
    if not rotation.username.startswith('ht-') or not rotation.new_sub:
        raise PendingExchangeBlocked('Invalid replacement identity')
    # Initiating challenge creates challenge row through the existing Create trigger.
    response = cognito.initiate_auth(
        ClientId=rotation.client_id, AuthFlow='CUSTOM_AUTH',
        AuthParameters={'USERNAME': rotation.username})
    if response.get('ChallengeName') != 'CUSTOM_CHALLENGE' or not response.get('Session'):
        raise PendingExchangeBlocked('Expected custom challenge unavailable')
    try:
        cid = str(uuid.UUID(response['ChallengeParameters']['challenge_id']))
    except (KeyError, TypeError, ValueError, AttributeError) as exc:
        raise PendingExchangeBlocked('Invalid challenge binding') from exc
    answer = secrets.token_urlsafe(48)
    # In a correct deployment this is an isolated DB procedure (not SQS / API).
    authorize_grant(rotation_id=rid, canonical_user_id=owner,
                    verified_attempt_id=attempt, challenge_id=cid,
                    secret_answer=answer)
    result = cognito.respond_to_auth_challenge(
        ClientId=rotation.client_id, ChallengeName='CUSTOM_CHALLENGE',
        Session=response['Session'],
        ChallengeResponses={'USERNAME': rotation.username, 'ANSWER': answer})
    access = (result.get('AuthenticationResult') or {}).get('AccessToken')
    if not access:
        raise PendingExchangeBlocked('Cognito did not issue access token')
    identity = PendingIdentity(subject=rotation.new_sub, username=rotation.username,
                               pool_id=rotation.pool_id, client_id=rotation.client_id)
    verify_pending_access_token(token=access, expected=identity, jwk_client=jwk_client)
    attested = attest_login(rotation_id=rid, access_token=access,
                            pool_id=rotation.pool_id, client_id=rotation.client_id,
                            expected_canary_user_id=owner, jwk_client=jwk_client)
    if attested != rid:
        raise PendingExchangeBlocked('Attestation failed')
    return rid
