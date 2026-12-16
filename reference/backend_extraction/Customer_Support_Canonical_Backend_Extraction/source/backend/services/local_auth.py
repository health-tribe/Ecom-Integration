import hashlib
import hmac
import json
import os
import secrets
from datetime import datetime, timedelta, timezone
from typing import Any, Optional
from uuid import uuid4

import jwt

from cognito_auth import cognito_configured
from env_config import first_env, load_backend_env
from repositories.profiles import _get_connection

LOCAL_JWT_ISSUER = "healthtribe-local"
ACCESS_TOKEN_TTL = timedelta(hours=24)
REFRESH_TOKEN_TTL = timedelta(days=30)


class LocalAuthError(Exception):
    pass


def local_auth_enabled() -> bool:
    load_backend_env()
    explicit = first_env("LOCAL_AUTH_ENABLED").lower()
    if explicit in {"true", "1", "yes"}:
        return True
    if explicit in {"false", "0", "no"}:
        return False
    return first_env("APP_ENV").lower() == "local" and not cognito_configured()


def _jwt_secret() -> str:
    load_backend_env()
    secret = first_env("LOCAL_JWT_SECRET", "JWT_SECRET")
    if not secret:
        raise LocalAuthError("LOCAL_JWT_SECRET environment variable is required")
    return secret


def hash_password(password: str) -> str:
    salt = secrets.token_hex(16)
    digest = hashlib.scrypt(
        password.encode("utf-8"),
        salt=salt.encode("utf-8"),
        n=16384,
        r=8,
        p=1,
    ).hex()
    return f"scrypt${salt}${digest}"


def verify_password(password: str, stored_hash: str) -> bool:
    parts = (stored_hash or "").split("$")
    if len(parts) != 3 or parts[0] != "scrypt":
        return False
    _, salt, expected_hex = parts
    digest = hashlib.scrypt(
        password.encode("utf-8"),
        salt=salt.encode("utf-8"),
        n=16384,
        r=8,
        p=1,
    ).hex()
    return hmac.compare_digest(digest, expected_hex)


def issue_local_tokens(user_id: str) -> dict[str, str]:
    secret = _jwt_secret()
    now = datetime.now(timezone.utc)
    access_token = jwt.encode(
        {
            "sub": user_id,
            "iss": LOCAL_JWT_ISSUER,
            "type": "access",
            "iat": now,
            "exp": now + ACCESS_TOKEN_TTL,
        },
        secret,
        algorithm="HS256",
    )
    refresh_token = jwt.encode(
        {
            "sub": user_id,
            "iss": LOCAL_JWT_ISSUER,
            "type": "refresh",
            "iat": now,
            "exp": now + REFRESH_TOKEN_TTL,
        },
        secret,
        algorithm="HS256",
    )
    return {"access_token": access_token, "refresh_token": refresh_token}


def is_local_token(token: str) -> bool:
    if not local_auth_enabled():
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
    return claims.get("iss") == LOCAL_JWT_ISSUER


def validate_local_token(token: str, expected_type: str = "access") -> str:
    if not local_auth_enabled():
        raise LocalAuthError("Local auth is disabled")
    try:
        claims = jwt.decode(
            token,
            _jwt_secret(),
            algorithms=["HS256"],
            issuer=LOCAL_JWT_ISSUER,
            options={"require": ["sub", "exp", "iss", "type"]},
        )
    except jwt.PyJWTError as exc:
        raise LocalAuthError("Invalid or expired local token") from exc

    if claims.get("type") != expected_type:
        raise LocalAuthError("Invalid token type")
    sub = str(claims.get("sub") or "").strip()
    if not sub:
        raise LocalAuthError("Local token missing sub")
    return sub


def ensure_local_auth_user_row(
    cur,
    user_id: str,
    *,
    email: Optional[str] = None,
    encrypted_password: Optional[str] = None,
    raw_user_meta_data: Optional[dict[str, Any]] = None,
) -> None:
    """Ensure auth.users has a row so public FK constraints to auth.users(id) succeed."""
    cur.execute(
        """
        INSERT INTO auth.users (
            id,
            aud,
            role,
            email,
            encrypted_password,
            email_confirmed_at,
            raw_app_meta_data,
            raw_user_meta_data,
            is_sso_user,
            is_anonymous,
            created_at,
            updated_at
        )
        VALUES (
            %s::uuid,
            'authenticated',
            'authenticated',
            %s,
            %s,
            CASE WHEN %s IS NOT NULL THEN now() ELSE NULL END,
            '{"provider":"local"}'::jsonb,
            %s::jsonb,
            false,
            false,
            now(),
            now()
        )
        ON CONFLICT (id) DO NOTHING
        """,
        (
            user_id,
            email,
            encrypted_password,
            email,
            json.dumps(raw_user_meta_data or {}),
        ),
    )


def create_local_email_user(
    *,
    email: str,
    password: str,
    full_name: Optional[str] = None,
    mobile_no: Optional[str] = None,
) -> dict[str, Any]:
    normalized_email = (email or "").strip().lower()
    if not normalized_email or not password:
        raise ValueError("email and password required")

    user_id = str(uuid4())
    pw_hash = hash_password(password)
    meta: dict[str, Any] = {}
    if full_name:
        meta["full_name"] = full_name
    if mobile_no:
        meta["mobile_no"] = mobile_no

    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT id FROM auth.users WHERE lower(email) = %s AND deleted_at IS NULL LIMIT 1",
                (normalized_email,),
            )
            if cur.fetchone():
                raise ValueError("User already registered")

            ensure_local_auth_user_row(
                cur,
                user_id,
                email=normalized_email,
                encrypted_password=pw_hash,
                raw_user_meta_data=meta,
            )
            cur.execute(
                """
                INSERT INTO public.profiles (id, email, full_name, mobile_no)
                VALUES (%s::uuid, %s, %s, %s)
                ON CONFLICT (id) DO UPDATE SET
                    email = COALESCE(EXCLUDED.email, public.profiles.email),
                    full_name = COALESCE(EXCLUDED.full_name, public.profiles.full_name),
                    mobile_no = COALESCE(EXCLUDED.mobile_no, public.profiles.mobile_no)
                """,
                (user_id, normalized_email, full_name, mobile_no),
            )
            cur.execute(
                """
                INSERT INTO public.user_identity_links (
                    auth_user_id, canonical_user_id, identity_type, is_verified, is_active
                )
                VALUES (%s::uuid, %s::uuid, 'canonical', true, true)
                ON CONFLICT (auth_user_id) DO NOTHING
                """,
                (user_id, user_id),
            )
            cur.execute(
                """
                INSERT INTO public.account_lifecycle (user_id, status)
                VALUES (%s::uuid, 'active')
                ON CONFLICT (user_id) DO NOTHING
                """,
                (user_id,),
            )
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()

    tokens = issue_local_tokens(user_id)
    return {"user_id": user_id, "email": normalized_email, **tokens}


def authenticate_local_email_user(email: str, password: str) -> dict[str, Any]:
    normalized_email = (email or "").strip().lower()
    if not normalized_email or not password:
        raise LocalAuthError("Invalid credentials")

    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT id, email, encrypted_password
                FROM auth.users
                WHERE lower(email) = %s AND deleted_at IS NULL
                LIMIT 1
                """,
                (normalized_email,),
            )
            row = cur.fetchone()
            if not row or not row[2] or not verify_password(password, str(row[2])):
                raise LocalAuthError("Invalid credentials")

            user_id = str(row[0])
            user_email = str(row[1] or normalized_email)

            cur.execute(
                """
                INSERT INTO public.user_identity_links (
                    auth_user_id, canonical_user_id, identity_type, is_verified, is_active
                )
                VALUES (%s::uuid, %s::uuid, 'canonical', true, true)
                ON CONFLICT (auth_user_id) DO NOTHING
                """,
                (user_id, user_id),
            )
            cur.execute(
                "UPDATE auth.users SET last_sign_in_at = now(), updated_at = now() WHERE id = %s::uuid",
                (user_id,),
            )
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()

    tokens = issue_local_tokens(user_id)
    return {"user_id": user_id, "email": user_email, "provider": "local", **tokens}


def refresh_local_session(refresh_token: str) -> dict[str, Any]:
    user_id = validate_local_token(refresh_token, expected_type="refresh")
    tokens = issue_local_tokens(user_id)
    return {"user_id": user_id, "provider": "local", **tokens}


def update_local_user_password(user_id: str, new_password: str) -> bool:
    pw_hash = hash_password(new_password)
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                UPDATE auth.users
                SET encrypted_password = %s, updated_at = now()
                WHERE id = %s::uuid AND deleted_at IS NULL
                """,
                (pw_hash, user_id),
            )
            updated = cur.rowcount > 0
        conn.commit()
        return updated
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


def resolve_local_email_account(email: str) -> Optional[dict[str, Any]]:
    normalized_email = (email or "").strip().lower()
    if not normalized_email:
        return None
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT u.id, p.mobile_no
                FROM auth.users u
                LEFT JOIN public.profiles p ON p.id = u.id
                WHERE lower(u.email) = %s AND u.deleted_at IS NULL
                LIMIT 1
                """,
                (normalized_email,),
            )
            row = cur.fetchone()
            if not row or not row[1]:
                return None
            return {
                "user_id": str(row[0]),
                "auth_user_id": str(row[0]),
                "email": normalized_email,
                "mobile_no": str(row[1]).strip(),
            }
    finally:
        conn.close()


def provision_local_user(
    *,
    email: str,
    password: str,
    user_id: str,
    mobile_no: Optional[str] = None,
) -> None:
    normalized_email = (email or "").strip().lower()
    pw_hash = hash_password(password)
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            ensure_local_auth_user_row(
                cur,
                user_id,
                email=normalized_email,
                encrypted_password=pw_hash,
                raw_user_meta_data={"mobile_no": mobile_no} if mobile_no else {},
            )
            cur.execute(
                """
                INSERT INTO public.user_identity_links (
                    auth_user_id, canonical_user_id, identity_type, is_verified, is_active
                )
                VALUES (%s::uuid, %s::uuid, 'canonical', true, true)
                ON CONFLICT (auth_user_id) DO NOTHING
                """,
                (user_id, user_id),
            )
            cur.execute(
                """
                INSERT INTO public.account_lifecycle (user_id, status)
                VALUES (%s::uuid, 'active')
                ON CONFLICT (user_id) DO NOTHING
                """,
                (user_id,),
            )
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()

