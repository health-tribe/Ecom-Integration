import os
from typing import Optional

import jwt
from jwt import PyJWKClient

from repositories.profiles import _get_connection


class CognitoAuthError(Exception):
    pass


def _pool_id() -> str:
    return (os.environ.get("COGNITO_USER_POOL_ID") or "").strip()


def _client_id() -> str:
    return (os.environ.get("COGNITO_CLIENT_ID") or "").strip()


def cognito_configured() -> bool:
    return bool(_pool_id() and _client_id())


def _region() -> str:
    pool_id = _pool_id()
    if "_" not in pool_id:
        raise CognitoAuthError("Invalid Cognito user pool configuration")
    return pool_id.split("_", 1)[0]


def _issuer() -> str:
    return f"https://cognito-idp.{_region()}.amazonaws.com/{_pool_id()}"


def _jwks_url() -> str:
    return f"{_issuer()}/.well-known/jwks.json"


def is_cognito_token(token: str) -> bool:
    """
    Inspect only enough unverified JWT metadata to determine whether this
    token claims to come from our configured Cognito user pool.

    This function does NOT authenticate the token.
    """
    if not cognito_configured():
        return False

    try:
        claims = jwt.decode(
            token,
            options={
                "verify_signature": False,
                "verify_exp": False,
                "verify_aud": False,
            },
        )
    except Exception:
        return False

    return claims.get("iss") == _issuer()


def _mapped_user_id(provider_user_id: str) -> Optional[str]:
    conn = _get_connection()

    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT user_id
                FROM public.auth_identities
                WHERE provider = %s
                  AND provider_user_id = %s
                LIMIT 1
                """,
                ("cognito", provider_user_id),
            )
            row = cur.fetchone()
            return str(row[0]) if row else None
    finally:
        conn.close()


def validate_cognito_access_token(token: str) -> str:
    """
    Validate a Cognito access token and return the existing HealthTribe UUID
    mapped through public.auth_identities.
    """
    if not cognito_configured():
        raise CognitoAuthError("Cognito auth is not configured")

    try:
        jwk_client = PyJWKClient(_jwks_url())
        signing_key = jwk_client.get_signing_key_from_jwt(token)

        claims = jwt.decode(
            token,
            signing_key.key,
            algorithms=["RS256"],
            issuer=_issuer(),
            options={
                "verify_aud": False,
                "require": ["exp", "iss", "sub", "token_use"],
            },
        )
    except Exception as exc:
        raise CognitoAuthError("Invalid or expired Cognito token") from exc

    if claims.get("token_use") != "access":
        raise CognitoAuthError("Cognito token is not an access token")

    if claims.get("client_id") != _client_id():
        raise CognitoAuthError("Cognito token client_id mismatch")

    provider_user_id = str(claims.get("sub") or "").strip()
    if not provider_user_id:
        raise CognitoAuthError("Cognito token missing subject")

    user_id = _mapped_user_id(provider_user_id)
    if not user_id:
        raise CognitoAuthError("Cognito identity is not mapped")

    from canonical_identity import ensure_canonical_login_identity

    try:
        return ensure_canonical_login_identity(user_id)
    except Exception as exc:
        raise CognitoAuthError(
            "Cognito canonical identity resolution failed"
        ) from exc