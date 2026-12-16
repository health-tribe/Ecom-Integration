"""Cryptographic verification of a pending replacement token, without mapping it.

This verifier is intentionally not an application-session validator: it returns
only the authenticated Cognito subject and cannot grant API access.
"""
from __future__ import annotations

import hmac
from dataclasses import dataclass

import jwt
from jwt import PyJWKClient


class PendingIdentityRejected(RuntimeError):
    pass


@dataclass(frozen=True)
class PendingIdentity:
    subject: str
    username: str
    pool_id: str
    client_id: str


def verify_pending_access_token(*, token: str, expected: PendingIdentity,
                                jwk_client=None) -> str:
    """Validate Cognito access token against immutable, server-loaded reservation.

    The caller MUST derive `expected` from locked/verified DB state, never from
    request metadata. Do not return this token to an application client.
    """
    if not all((token, expected.subject, expected.username,
                expected.pool_id, expected.client_id)):
        raise PendingIdentityRejected('Pending identity incomplete')
    if not expected.username.startswith('ht-'):
        raise PendingIdentityRejected('Unexpected pending username')
    region = expected.pool_id.split('_', 1)[0]
    if not region or '_' not in expected.pool_id:
        raise PendingIdentityRejected('Invalid pool')
    issuer = f'https://cognito-idp.{region}.amazonaws.com/{expected.pool_id}'
    keys = jwk_client or PyJWKClient(f'{issuer}/.well-known/jwks.json')
    try:
        key = keys.get_signing_key_from_jwt(token).key
        claims = jwt.decode(
            token, key, algorithms=['RS256'], issuer=issuer,
            options={'verify_aud': False, 'require': ['exp', 'iss', 'sub', 'token_use', 'iat']},
        )
    except Exception as exc:
        raise PendingIdentityRejected('Pending JWT verification failed') from exc
    claims_match = (
        claims.get('token_use') == 'access'
        and hmac.compare_digest(str(claims.get('client_id', '')), expected.client_id)
        and hmac.compare_digest(str(claims.get('sub', '')), expected.subject)
        and hmac.compare_digest(str(claims.get('username', '')), expected.username)
    )
    if not claims_match:
        raise PendingIdentityRejected('Pending JWT identity mismatch')
    return expected.subject
