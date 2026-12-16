import logging
import os
import secrets
from typing import Any, Optional

import boto3
from botocore.exceptions import ClientError

from canonical_identity import ensure_canonical_login_identity
from cognito_auth import (
    CognitoAuthError,
    is_cognito_token,
    validate_cognito_access_token,
)
from local_auth import (
    LocalAuthError,
    authenticate_local_email_user,
    is_local_token,
    local_auth_enabled,
    provision_local_user,
    refresh_local_session,
    resolve_local_email_account,
    update_local_user_password,
    validate_local_token,
)
# Legacy Supabase clients are loaded only inside legacy-only flows.
def create_transient_client():
    from database import create_transient_client as legacy_client
    return legacy_client()

class _LegacyServiceProxy:
    def __getattr__(self, name):
        from database import service_client
        return getattr(service_client, name)

service_client = _LegacyServiceProxy()
from repositories.profiles import _get_connection, profile_table
from canonical_identity import resolve_canonical_user_id


logger = logging.getLogger("healthtribe.parallel_auth")


class InvalidLoginCredentials(Exception):
    pass


class UserNotConfirmedError(Exception):
    pass


class RefreshFailed(Exception):
    pass


class DuplicateSignupError(Exception):
    pass


class InvalidPasswordError(Exception):
    pass


class SignupRateLimitError(Exception):
    pass


class SignupConfirmationError(Exception):
    pass


def _pool_id() -> str:
    return (os.environ.get("COGNITO_USER_POOL_ID") or "").strip()


def _client_id() -> str:
    return (os.environ.get("COGNITO_CLIENT_ID") or "").strip()


def _region() -> str:
    pool_id = _pool_id()
    if "_" not in pool_id:
        raise RuntimeError("Invalid Cognito pool configuration")
    return pool_id.split("_", 1)[0]


def _cognito():
    return boto3.client("cognito-idp", region_name=_region())


def _get_sub(username: str) -> str:
    response = _cognito().admin_get_user(
        UserPoolId=_pool_id(),
        Username=username,
    )

    for attr in response.get("UserAttributes") or []:
        if attr.get("Name") == "sub":
            value = str(attr.get("Value") or "").strip()
            if value:
                return value

    raise RuntimeError("Cognito user has no sub")


def _identity_for_user(user_id: str) -> Optional[dict[str, Any]]:
    conn = _get_connection()

    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT provider_user_id, email, mobile_no
                FROM public.auth_identities
                WHERE provider = 'cognito'
                  AND user_id = %s
                LIMIT 1
                """,
                (user_id,),
            )
            row = cur.fetchone()

            if not row:
                return None

            return {
                "provider_user_id": str(row[0]),
                "email": row[1],
                "mobile_no": row[2],
            }
    finally:
        conn.close()


def _identity_for_email(email: str) -> Optional[dict[str, Any]]:
    conn = _get_connection()

    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT provider_user_id, user_id, email
                FROM public.auth_identities
                WHERE provider = 'cognito'
                  AND lower(email) = lower(%s)
                LIMIT 1
                """,
                (email,),
            )
            row = cur.fetchone()

            if not row:
                return None

            return {
                "provider_user_id": str(row[0]),
                "user_id": str(row[1]),
                "email": row[2],
            }
    finally:
        conn.close()


def _profile_email(user_id: str) -> Optional[str]:
    conn = _get_connection()

    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT email
                FROM public.profiles
                WHERE id = %s
                LIMIT 1
                """,
                (user_id,),
            )
            row = cur.fetchone()
            return str(row[0]).strip() if row and row[0] else None
    finally:
        conn.close()


def _save_mapping(
    *,
    provider_user_id: str,
    user_id: str,
    email: Optional[str],
    mobile_no: Optional[str] = None,
) -> None:
    # Immutable owner/sub binding; never overwrite a Cognito subject on conflict.
    # Serialize writers for this canonical owner (including an absent row).
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT pg_advisory_xact_lock(hashtextextended(%s, 0))",
                ("cognito-owner:" + str(user_id),),
            )
            cur.execute(
                """SELECT provider_user_id FROM public.auth_identities
                   WHERE provider = 'cognito' AND user_id = %s::uuid
                   FOR UPDATE""", (user_id,),
            )
            owner_rows = cur.fetchall()
            if len(owner_rows) > 1 or (owner_rows and str(owner_rows[0][0]) != str(provider_user_id)):
                raise RuntimeError("Cognito owner already has another provider subject")
            cur.execute(
                """SELECT user_id FROM public.auth_identities
                   WHERE provider = 'cognito' AND provider_user_id = %s
                   FOR UPDATE""", (provider_user_id,),
            )
            subject_rows = cur.fetchall()
            if len(subject_rows) > 1 or (subject_rows and str(subject_rows[0][0]) != str(user_id)):
                raise RuntimeError("Cognito provider subject already belongs to another owner")
            cur.execute(
                """INSERT INTO public.auth_identities
                   (provider, provider_user_id, user_id, email, mobile_no, updated_at)
                   VALUES ('cognito', %s, %s::uuid, %s, %s, NOW())
                   ON CONFLICT (provider, user_id) DO UPDATE SET
                     email = COALESCE(EXCLUDED.email, public.auth_identities.email),
                     mobile_no = COALESCE(EXCLUDED.mobile_no, public.auth_identities.mobile_no),
                     updated_at = NOW()
                   WHERE public.auth_identities.provider_user_id = EXCLUDED.provider_user_id""",
                (provider_user_id, user_id, email, mobile_no),
            )
            if cur.rowcount != 1:
                raise RuntimeError("Cognito owner already has another provider subject")
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


def _cognito_login(email: str, password: str) -> Optional[dict[str, Any]]:
    try:
        result = _cognito().initiate_auth(
            ClientId=_client_id(),
            AuthFlow="USER_PASSWORD_AUTH",
            AuthParameters={
                "USERNAME": email,
                "PASSWORD": password,
            },
        )

        auth = result.get("AuthenticationResult") or {}
        access_token = auth.get("AccessToken")
        refresh_token = auth.get("RefreshToken")

        if not access_token or not refresh_token:
            return None

        user_id = validate_cognito_access_token(access_token)

        return {
            "user_id": user_id,
            "email": email,
            "access_token": access_token,
            "refresh_token": refresh_token,
            "provider": "cognito",
        }

    except ClientError as exc:
        code = exc.response.get("Error", {}).get("Code")
        if code == "UserNotConfirmedException":
            raise UserNotConfirmedError("Email not verified") from exc
        return None
    except Exception:
        return None


def _ensure_cognito_user(
    *,
    email: str,
    password: str,
    user_id: str,
    mobile_no: Optional[str] = None,
) -> dict[str, Any]:
    # Reject implicitly reprovisioning any already mapped canonical owner.
    if _identity_for_user(user_id) is not None:
        raise RuntimeError("Existing Cognito principal requires explicit authentication")

    client = _cognito()

    try:
        # This helper is for create-only migration/provisioning. Existing users
        # must authenticate with their own credential or CUSTOM_AUTH; never
        # mutate a password during implicit login or migration.
        client.admin_get_user(
            UserPoolId=_pool_id(),
            Username=email,
        )
        raise RuntimeError("Existing Cognito principal requires explicit authentication")

    except ClientError as exc:
        code = exc.response.get("Error", {}).get("Code")

        if code != "UserNotFoundException":
            raise

        attrs = [
            {"Name": "email", "Value": email},
            {"Name": "email_verified", "Value": "true"},
        ]

        client.admin_create_user(
            UserPoolId=_pool_id(),
            Username=email,
            UserAttributes=attrs,
            MessageAction="SUPPRESS",
        )

    client.admin_set_user_password(
        UserPoolId=_pool_id(),
        Username=email,
        Password=password,
        Permanent=True,
    )

    provider_user_id = _get_sub(email)

    _save_mapping(
        provider_user_id=provider_user_id,
        user_id=user_id,
        email=email,
        mobile_no=mobile_no,
    )

    result = client.initiate_auth(
        ClientId=_client_id(),
        AuthFlow="USER_PASSWORD_AUTH",
        AuthParameters={
            "USERNAME": email,
            "PASSWORD": password,
        },
    )

    auth = result.get("AuthenticationResult") or {}

    access_token = auth.get("AccessToken")
    refresh_token = auth.get("RefreshToken")

    if not access_token or not refresh_token:
        raise RuntimeError("Cognito session was not issued")

    mapped_user_id = validate_cognito_access_token(access_token)

    if mapped_user_id != user_id:
        raise RuntimeError("Cognito identity mapping mismatch")

    return {
        "user_id": user_id,
        "email": email,
        "access_token": access_token,
        "refresh_token": refresh_token,
        "provider": "cognito",
    }



# === ADMIN PROVISIONING HELPERS ===

def provision_cognito_user(
    *,
    email: str,
    password: str,
    user_id: str,
    mobile_no: Optional[str] = None,
) -> dict[str, Any]:
    """
    Provision a Cognito identity for an admin-created HealthTribe user
    without issuing a login session.
    """
    email = (email or "").strip().lower()

    if not email:
        raise ValueError("email is required for Cognito provisioning")

    if local_auth_enabled():
        provision_local_user(
            email=email,
            password=password,
            user_id=user_id,
            mobile_no=mobile_no,
        )
        return {"provider": "local", "user_id": user_id}

    client = _cognito()

    try:
        client.admin_get_user(
            UserPoolId=_pool_id(),
            Username=email,
        )

        raise ValueError(
            "A Cognito user already exists for this email"
        )

    except ClientError as exc:
        code = exc.response.get(
            "Error",
            {},
        ).get("Code")

        if code != "UserNotFoundException":
            raise

    attrs = [
        {
            "Name": "email",
            "Value": email,
        },
        {
            "Name": "email_verified",
            "Value": "true",
        },
    ]

    client.admin_create_user(
        UserPoolId=_pool_id(),
        Username=email,
        UserAttributes=attrs,
        MessageAction="SUPPRESS",
    )

    try:
        client.admin_set_user_password(
            UserPoolId=_pool_id(),
            Username=email,
            Password=password,
            Permanent=True,
        )

        provider_user_id = _get_sub(email)

        _save_mapping(
            provider_user_id=provider_user_id,
            user_id=user_id,
            email=email,
            mobile_no=mobile_no,
        )

    except Exception:
        try:
            client.admin_delete_user(
                UserPoolId=_pool_id(),
                Username=email,
            )
        except Exception:
            logger.exception(
                "Failed to clean up Cognito user after "
                "provisioning failure for %s",
                email,
            )

        raise

    return {
        "user_id": user_id,
        "provider_user_id": provider_user_id,
        "email": email,
        "provider": "cognito",
    }


def rollback_provisioned_cognito_user(
    *,
    email: str,
    user_id: str,
    expected_sub: Optional[str] = None,
) -> None:
    """
    Best-effort compensation for an admin provisioning transaction that
    failed after the Cognito identity was created.
    """
    email = (email or "").strip().lower()

    conn = _get_connection()

    try:
        with conn.cursor() as cur:
            if expected_sub:
                cur.execute(
                    """
                    DELETE FROM public.auth_identities
                    WHERE provider = 'cognito'
                      AND user_id = %s
                      AND provider_user_id = %s
                    """,
                    (user_id, expected_sub),
                )
            else:
                cur.execute(
                    """
                    DELETE FROM public.auth_identities
                    WHERE provider = 'cognito'
                      AND user_id = %s
                    """,
                    (user_id,),
                )

        conn.commit()

    except Exception:
        conn.rollback()
        logger.exception(
            "Failed to remove Cognito identity mapping for %s",
            user_id,
        )

    finally:
        conn.close()

    if not email:
        return

    try:
        client = _cognito()
        if expected_sub:
            existing = client.admin_get_user(
                UserPoolId=_pool_id(),
                Username=email,
            )
            attrs = {
                a.get("Name"): a.get("Value")
                for a in (existing.get("UserAttributes") or [])
            }
            if attrs.get("sub") != expected_sub:
                logger.warning(
                    "Skipping Cognito rollback delete for %s: sub mismatch",
                    email,
                )
                return

        client.admin_delete_user(
            UserPoolId=_pool_id(),
            Username=email,
        )

    except ClientError as exc:
        code = exc.response.get(
            "Error",
            {},
        ).get("Code")

        if code != "UserNotFoundException":
            logger.exception(
                "Failed to delete Cognito user during rollback: %s",
                email,
            )

def ensure_cognito_session_for_existing_user(
    *,
    email: str,
    password: str,
    user_id: str,
    mobile_no: Optional[str] = None,
) -> dict[str, Any]:
    return _ensure_cognito_user(
        email=email.strip().lower(),
        password=password,
        user_id=user_id,
        mobile_no=mobile_no,
    )


def login_with_parallel_auth(email: str, password: str) -> dict[str, Any]:
    email = email.strip().lower()

    if local_auth_enabled():
        try:
            return authenticate_local_email_user(email, password)
        except LocalAuthError as exc:
            raise InvalidLoginCredentials() from exc

    cognito_session = _cognito_login(email, password)

    if cognito_session:
        return cognito_session

    raise InvalidLoginCredentials()


def refresh_with_parallel_auth(refresh_token: str) -> dict[str, Any]:
    if is_local_token(refresh_token) or local_auth_enabled():
        try:
            return refresh_local_session(refresh_token)
        except LocalAuthError as exc:
            raise RefreshFailed() from exc

    # Cognito refresh tokens are opaque, so try Cognito first.
    try:
        result = _cognito().initiate_auth(
            ClientId=_client_id(),
            AuthFlow="REFRESH_TOKEN_AUTH",
            AuthParameters={
                "REFRESH_TOKEN": refresh_token,
            },
        )

        auth = result.get("AuthenticationResult") or {}
        access_token = auth.get("AccessToken")

        if access_token:
            user_id = validate_cognito_access_token(access_token)

            return {
                "user_id": user_id,
                "access_token": access_token,
                # Cognito normally does not rotate the refresh token here.
                "refresh_token": auth.get("RefreshToken") or refresh_token,
                "provider": "cognito",
            }

    except Exception as exc:
        raise RefreshFailed() from exc


def validate_parallel_access_token(token: str) -> dict[str, Any]:
    if is_local_token(token):
        try:
            user_id = validate_local_token(token)
        except LocalAuthError as exc:
            raise CognitoAuthError(str(exc)) from exc
        return {
            "user_id": user_id,
            "email": _profile_email(user_id),
            "provider": "local",
        }

    if is_cognito_token(token):
        user_id = validate_cognito_access_token(token)
        return {
            "user_id": user_id,
            "email": _profile_email(user_id),
            "provider": "cognito",
        }

    raise CognitoAuthError("Invalid or expired token")


def logout_parallel(access_token: str) -> None:
    if not access_token or is_local_token(access_token) or local_auth_enabled():
        return

    if is_cognito_token(access_token):
        try:
            _cognito().global_sign_out(AccessToken=access_token)
        except Exception as exc:
            logger.warning("Cognito logout failed: %s", exc)


def update_password_parallel(user_id: str, new_password: str) -> None:
    if local_auth_enabled():
        if not update_local_user_password(user_id, new_password):
            raise RuntimeError("Password update failed: user not found")
        return

    identity = _identity_for_user(user_id)

    if not identity or not identity.get("email"):
        raise RuntimeError("Password update failed: Cognito identity not found")

    try:
        _cognito().admin_set_user_password(
            UserPoolId=_pool_id(),
            Username=identity["email"],
            Password=new_password,
            Permanent=True,
        )
    except Exception as exc:
        raise RuntimeError(f"Password update failed: cognito={exc}") from exc



def _mobile_in_use(mobile_no: Optional[str]) -> bool:
    mobile = (mobile_no or "").strip()
    if not mobile:
        return False
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT 1
                FROM public.profiles
                WHERE mobile_no = %s
                LIMIT 1
                """,
                (mobile,),
            )
            if cur.fetchone():
                return True
            cur.execute(
                """
                SELECT 1
                FROM public.auth_identities
                WHERE mobile_no = %s
                LIMIT 1
                """,
                (mobile,),
            )
            return cur.fetchone() is not None
    finally:
        conn.close()


def _cognito_email_verified(email: str) -> bool:
    try:
        res = _cognito().admin_get_user(
            UserPoolId=_pool_id(),
            Username=email,
        )
        attrs = {
            a.get("Name"): a.get("Value")
            for a in (res.get("UserAttributes") or [])
        }
        return str(attrs.get("email_verified") or "").lower() == "true"
    except Exception:
        return False


def _has_verified_mobile_link(canonical_user_id: str) -> bool:
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT 1
                FROM public.user_identity_links
                WHERE canonical_user_id = %s::uuid
                  AND identity_type = 'mobile'
                  AND is_verified = true
                  AND is_active = true
                LIMIT 1
                """,
                (canonical_user_id,),
            )
            return cur.fetchone() is not None
    finally:
        conn.close()


def resolve_email_login_account(email: str) -> Optional[dict[str, Any]]:
    normalized_email = (email or "").strip().lower()
    if not normalized_email:
        return None

    if local_auth_enabled():
        return resolve_local_email_account(normalized_email)

    # Preferred path: explicit Cognito/auth identity mapping.
    identity = _identity_for_email(normalized_email)

    auth_user_id: Optional[str] = None

    if identity:
        auth_user_id = str(
            identity.get("user_id")
            or identity.get("provider_user_id")
            or ""
        ).strip()

    if not auth_user_id:
        return None

    canonical_user_id = resolve_canonical_user_id(auth_user_id)

    # Unverified emails cannot initiate recovery unless the account has a
    # verified mobile identity link or verified email in Cognito.
    if not _has_verified_mobile_link(canonical_user_id) and not _cognito_email_verified(normalized_email):
        return None

    conn = _get_connection()

    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT mobile_no
                FROM public.profiles
                WHERE id = %s::uuid
                LIMIT 1
                """,
                (canonical_user_id,),
            )

            row = cur.fetchone()

            if not row or not row[0]:
                return None

            mobile_no = str(row[0]).strip()

    finally:
        conn.close()

    return {
        "user_id": canonical_user_id,
        "auth_user_id": auth_user_id,
        "email": normalized_email,
        "mobile_no": mobile_no,
    }


def _cleanup_failed_signup_records(user_id: str) -> None:
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                DELETE FROM public.user_identity_links
                WHERE auth_user_id = %s::uuid
                  AND canonical_user_id = %s::uuid
                """,
                (user_id, user_id),
            )
            cur.execute(
                """
                DELETE FROM public.profiles
                WHERE id = %s::uuid
                """,
                (user_id,),
            )
        conn.commit()
    except Exception:
        conn.rollback()
        logger.exception("Failed to clean up partial signup DB rows for %s", user_id)
    finally:
        conn.close()


def signup_with_cognito(
    *,
    email: str,
    password: str,
    full_name: Optional[str] = None,
    mobile_no: Optional[str] = None,
) -> dict[str, Any]:
    """Register a public website user via backend-controlled Cognito provisioning."""
    email = (email or "").strip().lower()
    mobile_clean = (mobile_no or "").strip() or None
    if not email or not password:
        raise ValueError("email and password required")

    if _identity_for_email(email) is not None:
        raise DuplicateSignupError("User already registered")

    if mobile_clean and _mobile_in_use(mobile_clean):
        raise DuplicateSignupError("Mobile number already registered")

    client = _cognito()
    try:
        client.admin_get_user(
            UserPoolId=_pool_id(),
            Username=email,
        )
        raise DuplicateSignupError("User already registered")
    except ClientError as exc:
        code = exc.response.get("Error", {}).get("Code")
        if code in ("TooManyRequestsException", "LimitExceededException"):
            raise SignupRateLimitError(
                "Too many signup attempts. Please try again later."
            ) from exc
        if code != "UserNotFoundException":
            raise

    attrs = [
        {"Name": "email", "Value": email},
        {"Name": "email_verified", "Value": "false"},
    ]
    if full_name and full_name.strip():
        attrs.append({"Name": "name", "Value": full_name.strip()})

    try:
        create_res = client.admin_create_user(
            UserPoolId=_pool_id(),
            Username=email,
            UserAttributes=attrs,
            TemporaryPassword="Aa1!" + secrets.token_urlsafe(32),
            MessageAction="SUPPRESS",
        )
    except ClientError as exc:
        err = exc.response.get("Error", {})
        code = err.get("Code")
        msg = err.get("Message") or "Signup failed"
        if code == "UsernameExistsException":
            raise DuplicateSignupError("User already registered") from exc
        if code in ("InvalidPasswordException", "InvalidParameterException"):
            raise InvalidPasswordError(msg) from exc
        if code in ("TooManyRequestsException", "LimitExceededException"):
            raise SignupRateLimitError(
                "Too many signup attempts. Please try again later."
            ) from exc
        raise

    created_attrs = {
        a.get("Name"): a.get("Value")
        for a in ((create_res.get("User") or {}).get("Attributes") or [])
    }
    provider_user_id = str(created_attrs.get("sub") or "").strip()
    if not provider_user_id:
        provider_user_id = _get_sub(email)

    try:
        try:
            client.admin_set_user_password(
                UserPoolId=_pool_id(),
                Username=email,
                Password=password,
                Permanent=True,
            )
        except ClientError as exc:
            err = exc.response.get("Error", {})
            code = err.get("Code")
            msg = err.get("Message") or "Invalid password"
            if code in ("InvalidPasswordException", "InvalidParameterException"):
                raise InvalidPasswordError(msg) from exc
            if code in ("TooManyRequestsException", "LimitExceededException"):
                raise SignupRateLimitError(
                    "Too many signup attempts. Please try again later."
                ) from exc
            raise

        profile_payload = {
            "id": provider_user_id,
            "email": email,
        }
        if full_name and full_name.strip():
            profile_payload["full_name"] = full_name.strip()
        if mobile_clean:
            profile_payload["mobile_no"] = mobile_clean

        profile_table().upsert(
            profile_payload,
            on_conflict="id",
        ).execute()

        _save_mapping(
            provider_user_id=provider_user_id,
            user_id=provider_user_id,
            email=email,
            mobile_no=mobile_clean,
        )

        canonical_user_id = ensure_canonical_login_identity(provider_user_id)

        session = _cognito_login(email, password)
        if not session:
            raise RuntimeError("Failed to establish Cognito login session")

    except Exception:
        rollback_provisioned_cognito_user(
            email=email,
            user_id=provider_user_id,
            expected_sub=provider_user_id,
        )
        _cleanup_failed_signup_records(provider_user_id)
        raise

    return {
        "user_id": canonical_user_id,
        "provider_user_id": provider_user_id,
        "email": email,
        "email_verified": False,
        "access_token": session["access_token"],
        "refresh_token": session["refresh_token"],
    }


def confirm_cognito_signup(*, email: str, code: str) -> dict[str, Any]:
    """Confirm a Cognito self-registered user's email with the verification code."""
    email = (email or "").strip().lower()
    code = (code or "").strip()
    if not email or not code:
        raise SignupConfirmationError("Email and confirmation code are required")

    try:
        _cognito().confirm_sign_up(
            ClientId=_client_id(),
            Username=email,
            ConfirmationCode=code,
        )
    except ClientError as exc:
        err = exc.response.get("Error", {})
        code_str = err.get("Code")
        if code_str in ("CodeMismatchException", "ExpiredCodeException"):
            raise SignupConfirmationError(
                "Invalid or expired confirmation code"
            ) from exc
        if code_str in ("UserNotFoundException", "NotAuthorizedException"):
            raise SignupConfirmationError(
                "Unable to confirm account"
            ) from exc
        if code_str in ("TooManyRequestsException", "LimitExceededException"):
            raise SignupRateLimitError(
                "Too many confirmation attempts. Please try again later."
            ) from exc
        raise

    return {"email": email, "confirmed": True}


def resend_cognito_confirmation(*, email: str) -> dict[str, Any]:
    """Resend the Cognito email verification code for an unconfirmed user."""
    email = (email or "").strip().lower()
    if not email:
        raise SignupConfirmationError("Email is required")

    try:
        res = _cognito().resend_confirmation_code(
            ClientId=_client_id(),
            Username=email,
        )
    except ClientError as exc:
        err = exc.response.get("Error", {})
        code_str = err.get("Code")
        if code_str in ("TooManyRequestsException", "LimitExceededException"):
            raise SignupRateLimitError(
                "Too many attempts. Please try again later."
            ) from exc
        if code_str in ("UserNotFoundException", "InvalidParameterException"):
            raise SignupConfirmationError(
                "Unable to resend confirmation code"
            ) from exc
        raise

    return {
        "email": email,
        "code_delivery_details": res.get("CodeDeliveryDetails"),
    }


def request_password_reset_parallel(
    email: str,
    redirect_to: Optional[str] = None,
) -> None:
    if local_auth_enabled():
        return

    email = email.strip().lower()
    if not _cognito_email_verified(email):
        logger.info("Skipping Cognito password reset for unverified email")
        return

    try:
        _cognito().forgot_password(
            ClientId=_client_id(),
            Username=email,
        )
    except Exception as exc:
        # Caller intentionally returns generic success.
        logger.warning("Cognito forgot-password failed: %s", exc)
