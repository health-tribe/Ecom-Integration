import hashlib
import hmac
import logging
import os
import re
from typing import Optional

from fastapi import HTTPException

from cognito_auth import cognito_configured
from env_config import first_env, load_backend_env
from local_auth import (
    ensure_local_auth_user_row,
    issue_local_tokens,
    local_auth_enabled,
)
from msg91_service import get_msg91
from repositories.profiles import profile_table
from canonical_identity import (
    get_linked_user_ids,
    resolve_canonical_user_id,
    ensure_canonical_login_identity,
    CanonicalIdentityLookupError,
)

load_backend_env()

logger = logging.getLogger("healthtribe.otp_login")


def normalize_mobile_digits(mobile: str) -> str:
    digits = re.sub(r"\D", "", mobile or "")
    if len(digits) == 10:
        return f"91{digits}"
    if len(digits) == 12 and digits.startswith("91"):
        return digits
    raise HTTPException(status_code=422, detail="mobile must be a 10-digit Indian number")


def national_mobile(mobile: str) -> str:
    return normalize_mobile_digits(mobile)[-10:]


def e164_mobile(mobile: str) -> str:
    return f"+{normalize_mobile_digits(mobile)}"


def _msg91_template_id() -> str:
    template_id = first_env("MSG91_OTP_TEMPLATE_ID", "MSG91_TEMPLATE_ID")
    if not template_id:
        logger.error("MSG91 OTP template is not configured")
        raise HTTPException(status_code=500, detail="MSG91_OTP_TEMPLATE_ID not configured")
    return template_id


def _msg91_auth_key() -> str:
    auth_key = first_env("MSG91_AUTHKEY")
    if not auth_key:
        logger.error("MSG91 auth key is not configured")
        raise HTTPException(status_code=500, detail="MSG91_AUTHKEY not configured")
    return auth_key


def _phone_email(mobile_digits: str) -> str:
    return f"phone-{mobile_digits}@auth.healthtribe.local"


def _phone_password(mobile_digits: str) -> str:
    secret = first_env("PHONE_AUTH_PASSWORD_SECRET")
    if not secret:
        raise HTTPException(status_code=500, detail="Phone auth secret not configured")
    digest = hmac.new(
        secret.encode("utf-8"),
        mobile_digits.encode("utf-8"),
        hashlib.sha256,
    ).hexdigest()
    return f"Ht1!{digest[:48]}"


def _test_login_enabled() -> bool:
    # Production must never accept a static OTP bypass.
    stage = (first_env("APP_ENV", "ENVIRONMENT", "STAGE", "ENV") or "").lower()
    if stage in {"production", "prod"}:
        return False
    value = first_env("ENABLE_TEST_LOGIN", "ALLOW_TEST_OTP")
    return value.lower() in ("true", "1", "yes")


def _is_test_number(mobile_digits: str) -> bool:
    if not _test_login_enabled():
        return False

    raw_numbers = (
        os.environ.get("TEST_PHONE_NUMBERS")
        or os.environ.get("TEST_PHONE_NUMBER")
        or ""
    )
    if raw_numbers.strip() == "*":
        return True

    allowed_numbers = {
        normalize_mobile_digits(value)
        for value in raw_numbers.split(",")
        if value.strip()
    }

    normalized_mobile = normalize_mobile_digits(mobile_digits)

    return normalized_mobile in allowed_numbers


def _get_test_otp() -> str:
    """Retrieve test OTP from environment variables (defaults to 101010)."""
    return first_env("TEST_OTP", "TEST_LOGIN_OTP") or "101010"


def _strict_provider_success(result: dict) -> bool:
    from services.msg91_otp_response import confirmed_success
    return confirmed_success(result)


def _proof_mode() -> bool:
    return os.environ.get('OTP_AUTH_MODE') == 'custom_auth' and os.environ.get('OTP_PROOF_LEDGER_ENABLED') == 'true'


def _require_complete_otp_mode() -> None:
    if os.environ.get('OTP_AUTH_MODE') == 'custom_auth' and not _proof_mode():
        raise HTTPException(status_code=503, detail='OTP proof storage unavailable')


async def send_login_otp(mobile: str, otp_length: int = 6, otp_expiry: int = 5) -> dict:
    _require_complete_otp_mode()
    mobile_digits = normalize_mobile_digits(mobile)
    from services.apple_review_login import enabled_for, begin
    if enabled_for(mobile_digits):
        return begin(mobile_digits)

    if os.environ.get("OTP_AUTH_MODE") != "custom_auth" and _is_test_number(mobile_digits):
        logger.info("Test login OTP send bypassed")
        return {"message": "OTP sent successfully", "provider": "test_bypass"}

    attempt_id = None
    if _proof_mode():
        from services.otp_proof_ledger import begin_send
        try:
            attempt_id = begin_send(mobile_digits)
        except Exception as exc:
            raise HTTPException(status_code=503, detail='OTP send unavailable') from exc
    svc = get_msg91(_msg91_auth_key())
    try:
        result = await svc.send_otp(
        mobile=mobile_digits,
        template_id=_msg91_template_id(),
        otp_length=otp_length,
        otp_expiry=otp_expiry,
        )
    except Exception:
        if attempt_id:
            from services.otp_proof_ledger import finish_send
            finish_send(attempt_id, delivered=False)
        raise HTTPException(status_code=503, detail='OTP provider unavailable')
    if attempt_id:
        from services.otp_proof_ledger import finish_send
        finish_send(attempt_id, delivered=_strict_provider_success(result))
    if (not _strict_provider_success(result) if attempt_id else result.get("status_code") not in (200, 201)):
        logger.error("MSG91 send OTP failed; provider_status=%s", result.get("status_code"))
        raise HTTPException(status_code=400, detail="Failed to send OTP")
    return {"message": "OTP sent successfully", "provider": "msg91"}


async def resend_login_otp(mobile: str, retrytype: str = "text") -> dict:
    _require_complete_otp_mode()
    mobile_digits = normalize_mobile_digits(mobile)
    from services.apple_review_login import enabled_for, begin
    if enabled_for(mobile_digits):
        return begin(mobile_digits)
    if _proof_mode():
        # Provider resend generation semantics are not yet proven safe.
        raise HTTPException(status_code=503, detail='Request a fresh OTP')

    if os.environ.get("OTP_AUTH_MODE") != "custom_auth" and _is_test_number(mobile_digits):
        logger.info("Test login OTP resend bypassed")
        return {"message": "OTP resent", "provider": "test_bypass"}

    msg91_retrytype = "voice" if retrytype == "voice" else "text"
    svc = get_msg91(_msg91_auth_key())
    result = await svc.resend_otp(mobile=mobile_digits, retrytype=msg91_retrytype)
    if result.get("status_code") not in (200, 201):
        logger.error("MSG91 resend OTP failed; provider_status=%s", result.get("status_code"))
        raise HTTPException(status_code=400, detail="Failed to resend OTP")
    return {"message": "OTP resent", "provider": "msg91"}


async def verify_login_otp(mobile: str, otp: str) -> dict:
    _require_complete_otp_mode()
    mobile_digits = normalize_mobile_digits(mobile)
    from services.apple_review_login import enabled_for, verify
    if enabled_for(mobile_digits):
        return verify(mobile_digits, otp)

    if os.environ.get("OTP_AUTH_MODE") != "custom_auth" and _is_test_number(mobile_digits):
        expected_otp = _get_test_otp()
        if str(otp or "").strip() == expected_otp.strip():
            logger.info("Test login OTP verification succeeded")
            return await _complete_phone_login(mobile_digits)
        logger.warning("Test login OTP mismatch")
        raise HTTPException(status_code=401, detail="Invalid or expired OTP")

    claimed_id = None
    if _proof_mode():
        if not re.fullmatch(r'[0-9]{6}', str(otp or '')):
            raise HTTPException(status_code=401, detail='Invalid or expired OTP')
        from services.otp_proof_ledger import claim_verify
        try:
            claimed_id = claim_verify(mobile_digits, otp)
        except Exception as exc:
            raise HTTPException(status_code=401, detail='Invalid or expired OTP') from exc
    svc = get_msg91(_msg91_auth_key())
    try:
        result = await svc.verify_otp(mobile=mobile_digits, otp=otp)
    except Exception as exc:
        if claimed_id:
            from services.otp_proof_ledger import mark_uncertain
            mark_uncertain(claimed_id)
        raise HTTPException(status_code=503, detail='OTP provider unavailable') from exc
    if claimed_id:
        from services.otp_proof_ledger import mark_uncertain, finalize_verified
        if not _strict_provider_success(result):
            mark_uncertain(claimed_id)
            raise HTTPException(status_code=401, detail='Invalid or expired OTP')
        # At this boundary an *existing* canonical Cognito mapping is mandatory;
        # new-user provisioning needs a separate, idempotent onboarding operation.
        from services.cognito_otp_session import _mapped_identity
        from repositories.profiles import _get_connection
        try:
            owner = _resolve_or_create_verified_mobile_owner(mobile_digits)
            from services.mobile_cognito_provisioning import ensure_mobile_cognito_principal
            ensure_mobile_cognito_principal(owner, mobile_digits)
            conn = _get_connection()
            try:
                with conn.cursor() as cur:
                    sub, _username = _mapped_identity(cur, owner)
            finally:
                conn.close()
            verified_id = finalize_verified(claimed_id, mobile_digits, otp, owner=owner, sub=sub)
            return await _complete_phone_login(mobile_digits, verified_attempt_id=verified_id)
        except Exception as exc:
            mark_uncertain(claimed_id)
            raise HTTPException(status_code=503, detail='Authentication unavailable') from exc


    if result.get("status_code") not in (200, 201):
        raise HTTPException(status_code=401, detail="Invalid or expired OTP")

    response = result.get("response")
    if isinstance(response, dict):
        response_type = str(response.get("type") or response.get("status") or "").lower()
        message = str(response.get("message") or "").lower()
        if response_type in {"error", "failed", "failure"} or "invalid" in message:
            raise HTTPException(status_code=401, detail="Invalid or expired OTP")

    return await _complete_phone_login(mobile_digits)


def _resolve_existing_verified_mobile_owner(mobile_no: str) -> str:
    """Fail closed if there is no established mobile profile; do not provision."""
    from repositories.profiles import _get_connection
    normalized = national_mobile(mobile_no)
    aliases = [normalized, '91' + normalized, '+91' + normalized]
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute('SELECT COUNT(*) FROM public.profiles WHERE mobile_no=ANY(%s::text[])', (aliases,))
            count = cur.fetchone()[0]
        if count != 1:
            raise RuntimeError('Existing verified mobile association required')
    finally:
        conn.close()
    return _resolve_or_create_verified_mobile_owner(mobile_no)


def _resolve_or_create_verified_mobile_owner(mobile_no: str) -> str:
    """Select one established canonical owner, or atomically create a new owner.

    Called only *after* successful MSG91 OTP verification. Strictly deny
    ambiguous ownership, inactive links, and deactivated profiles.
    """
    from uuid import uuid4
    from repositories.profiles import _get_connection
    from canonical_identity import CanonicalIdentityLookupError

    normalized = national_mobile(mobile_no)
    aliases = [normalized, f"91{normalized}", f"+91{normalized}"]
    conn = None
    try:
        conn = _get_connection()
        conn.autocommit = False
        with conn.cursor() as cur:
            cur.execute("SET LOCAL statement_timeout = '10000ms'")
            cur.execute(
                "SELECT pg_advisory_xact_lock(hashtextextended(%s, 0))",
                ("verified-mobile:" + normalized,),
            )
            cur.execute(
                """SELECT p.id, p.is_deactivated,
                          l.canonical_user_id, l.is_active, p.is_deleted
                   FROM public.profiles p
                   LEFT JOIN public.user_identity_links l
                     ON l.auth_user_id = p.id
                   WHERE p.mobile_no = ANY(%s::text[])
                   FOR UPDATE OF p""",
                (aliases,),
            )
            rows = cur.fetchall()
            if rows:
                if any(row[1] or row[2] is None or row[3] is not True or row[4] for row in rows):
                    raise CanonicalIdentityLookupError("Mobile identity inactive or unmapped")
                owners = {str(row[2]) for row in rows}
                if len(owners) != 1:
                    raise CanonicalIdentityLookupError("Ambiguous mobile ownership")
                owner = owners.pop()
                cur.execute(
                    """SELECT is_deactivated, is_deleted FROM public.profiles
                       WHERE id = %s::uuid FOR UPDATE""",
                    (owner,),
                )
                canonical_profile = cur.fetchone()
                if not canonical_profile or canonical_profile[0] or canonical_profile[1]:
                    raise CanonicalIdentityLookupError("Canonical profile unavailable")
                # Lifecycle, not the pending deletion request, determines login eligibility.
                cur.execute(
                    """SELECT status FROM public.account_lifecycle
                       WHERE user_id = %s::uuid FOR UPDATE""",
                    (owner,),
                )
                lifecycle = cur.fetchone()
                if lifecycle and lifecycle[0] not in ("active", "deletion_pending"):
                    raise CanonicalIdentityLookupError("Account lifecycle blocks login")
                if local_auth_enabled():
                    ensure_local_auth_user_row(
                        cur,
                        owner,
                        raw_user_meta_data={"mobile_no": normalized},
                    )
            else:
                owner = str(uuid4())
                if local_auth_enabled():
                    ensure_local_auth_user_row(
                        cur,
                        owner,
                        raw_user_meta_data={"mobile_no": normalized},
                    )
                cur.execute(
                    """INSERT INTO public.profiles (id, mobile_no)
                       VALUES (%s::uuid, %s)""", (owner, normalized),
                )
                cur.execute(
                    """INSERT INTO public.user_identity_links
                       (auth_user_id, canonical_user_id, identity_type,
                        is_verified, is_active)
                       VALUES (%s::uuid, %s::uuid, 'canonical', true, true)""",
                    (owner, owner),
                )
        conn.commit()
        return owner
    except CanonicalIdentityLookupError:
        if conn is not None:
            conn.rollback()
        raise
    except Exception as exc:
        if conn is not None:
            conn.rollback()
        logger.error("Verified mobile ownership unavailable: %s", type(exc).__name__)
        raise CanonicalIdentityLookupError("Mobile identity lookup unavailable") from exc
    finally:
        if conn is not None:
            conn.close()


async def _complete_phone_login(mobile_digits: str, verified_attempt_id: str | None = None) -> dict:
    from canonical_identity import CanonicalIdentityLookupError

    # Never resolve/create identities or provision Cognito principals
    # without a server-issued verified OTP attempt in CUSTOM_AUTH mode.
    if os.environ.get("OTP_AUTH_MODE") == "custom_auth" and not verified_attempt_id:
        raise HTTPException(
            status_code=503,
            detail="Verified OTP proof required",
        )

    mobile_no = national_mobile(mobile_digits)
    phone = e164_mobile(mobile_digits)

    try:
        canonical_user_id = _resolve_or_create_verified_mobile_owner(mobile_no)
    except CanonicalIdentityLookupError as exc:
        raise HTTPException(status_code=503, detail="Identity service unavailable") from exc

    if local_auth_enabled() and not cognito_configured():
        tokens = issue_local_tokens(canonical_user_id)
        access_token = tokens["access_token"]
        refresh_token = tokens["refresh_token"]
    else:
        try:
            # Deliberate fail-closed boundary until the secure Cognito CUSTOM_AUTH
            # grant exchange is installed. No synthetic email/password fallback.
            from services.cognito_otp_session import issue_mobile_otp_session
            from services.mobile_cognito_provisioning import ensure_mobile_cognito_principal

            ensure_mobile_cognito_principal(
                owner_id=canonical_user_id,
                mobile=mobile_digits,
            )

            session = issue_mobile_otp_session(
                canonical_user_id=canonical_user_id,
                mobile_no=mobile_no,
                verified_attempt_id=verified_attempt_id,
            )
            if str(session.get("user_id")) != canonical_user_id:
                raise RuntimeError("Cognito application owner mismatch")
            access_token = session["access_token"]
            refresh_token = session["refresh_token"]
            if not access_token or not refresh_token:
                raise RuntimeError("Cognito session incomplete")
        except Exception as exc:
            known_failures = {
                "Cognito owner already has another provider subject":
                    "COGNITO_OWNER_SUB_CONFLICT",
                "Cognito provider subject already belongs to another owner":
                    "COGNITO_SUB_OWNER_CONFLICT",
                "Cognito identity mapping mismatch":
                    "COGNITO_MAPPING_MISMATCH",
                "Cognito application owner mismatch":
                    "COGNITO_APPLICATION_OWNER_MISMATCH",
                "Cognito session incomplete":
                    "COGNITO_SESSION_INCOMPLETE",
                "Cognito session was not issued":
                    "COGNITO_SESSION_NOT_ISSUED",
                "Cognito user has no sub":
                    "COGNITO_SUB_MISSING",
                "Invalid Cognito pool configuration":
                    "COGNITO_CONFIGURATION_INVALID",
            }
            error_code = known_failures.get(str(exc))
            if error_code is None:
                error_code = {
                    "CognitoAuthError": "COGNITO_TOKEN_VALIDATION_FAILED",
                    "ClientError": "COGNITO_AWS_PROVIDER_ERROR",
                }.get(type(exc).__name__, "COGNITO_UNCLASSIFIED_ERROR")
            logger.error("Cognito OTP session failed: code=%s", error_code)
            raise HTTPException(status_code=503, detail="Authentication unavailable") from exc

    profile_options = _matching_mobile_profiles(mobile_no)
    roles = _fetch_roles(canonical_user_id)
    return {
        "user": {"id": canonical_user_id, "mobile": mobile_no, "phone": phone},
        "profile": {"id": canonical_user_id, "mobile_no": mobile_no},
        "profile_options": profile_options,
        "requires_profile_selection": len(profile_options) > 1,
        "session": {"access_token": access_token, "refresh_token": refresh_token},
        "roles": roles,
    }

def _matching_mobile_profiles(mobile_no: str) -> list[dict]:
    digits = re.sub(r"\D", "", mobile_no or "")[-10:]
    if not digits:
        return []
    try:
        res = (
            profile_table()
            .select("id, full_name, email, mobile_no, avatar_url, created_at")
            .in_("mobile_no", [digits, f"91{digits}", f"+91{digits}"])
            .order("created_at", desc=False)
            .execute()
        )
    except Exception as e:
        logger.warning(
            "Shared mobile profile lookup failed; exception_type=%s",
            type(e).__name__,
        )
        return []

    profiles = []
    for row in res.data or []:
        profiles.append(
            {
                "id": str(row.get("id") or ""),
                "full_name": row.get("full_name"),
                "name": row.get("full_name") or row.get("email") or "Profile",
                "email": row.get("email"),
                "mobile_no": row.get("mobile_no"),
                "avatar_url": row.get("avatar_url"),
                "created_at": row.get("created_at"),
            }
        )
    return profiles


def _upsert_phone_profile(user_id: str, mobile_no: str, email: Optional[str]) -> None:
    if not user_id:
        return
    try:
        payload = {"id": user_id, "mobile_no": mobile_no}
        if email:
            payload["email"] = email
        
        # Check if user was previously deactivated and auto-reactivate
        existing = profile_table().select("is_deactivated").eq("id", user_id).execute()
        if existing.data and existing.data[0].get("is_deactivated"):
            payload["is_deactivated"] = False
            payload["deactivated_at"] = None

        profile_table().upsert(payload, on_conflict="id").execute()
    except Exception as e:
        logger.error("Phone profile provisioning failed: %s", type(e).__name__)
        raise HTTPException(status_code=503, detail="Profile provisioning unavailable") from e



def _fetch_roles(user_id: str) -> list[str]:
    """Return roles from PostgreSQL; do not grant admin on lookup failures."""
    from repositories.profiles import _get_connection
    from canonical_identity import get_linked_user_ids
    conn = None
    try:
        linked = get_linked_user_ids(user_id)
        conn = _get_connection()
        with conn.cursor() as cur:
            cur.execute(
                "SELECT DISTINCT role FROM public.user_roles WHERE user_id = ANY(%s::uuid[])",
                (linked,),
            )
            return sorted({str(row[0]) for row in cur.fetchall()}) or ["user"]
    except Exception as exc:
        logger.warning("Role lookup unavailable: %s", type(exc).__name__)
        return ["user"]
    finally:
        if conn is not None:
            conn.close()
