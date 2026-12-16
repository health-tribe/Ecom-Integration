"""Dedicated, opt-in App Review credential; isolated from MSG91 proof ledger."""
import hashlib
import hmac
import logging
import os
import re
import uuid

from fastapi import HTTPException
from repositories.profiles import _get_connection

LOG = logging.getLogger("healthtribe.apple_review_auth")
OWNER = os.getenv("APPLE_REVIEW_CANONICAL_USER_ID", "175801de-8ee1-4dd6-bc1b-be1298fc2ec4")
SUB = os.getenv("APPLE_REVIEW_COGNITO_SUB", "71e31d5a-8071-7016-f6d7-13439595ed95")
USERNAME = os.getenv("APPLE_REVIEW_COGNITO_USERNAME", "ht-b116a8b03dc52905147b88fa43a8f280")
PHONE = "919234567890"

def enabled_for(mobile):
    return (
        os.getenv("APPLE_REVIEW_LOGIN_ENABLED", "").lower() == "true"
        and os.getenv("OTP_AUTH_MODE") == "custom_auth"
        and re.sub(r"\D", "", str(mobile or "")) in (PHONE[-10:], PHONE)
        and re.sub(r"\D", "", os.getenv("APPLE_REVIEW_PHONE_NUMBER", "")) in (PHONE[-10:], PHONE)
    )

def _expected():
    code = os.getenv("APPLE_REVIEW_CODE", "")
    if not re.fullmatch(r"[0-9]{6}", code):
        raise HTTPException(503, "Review login unavailable")
    return code

def _digest(mobile):
    key = os.environ.get("OTP_AUTH_DIGEST_KEY", "")
    if len(key) < 32:
        raise HTTPException(503, "Review login unavailable")
    return hmac.new(key.encode(), ("review-phone:" + mobile).encode(), hashlib.sha256).hexdigest()

def _verify_owner(cur):
    cur.execute("""SELECT p.mobile_no FROM public.profiles p
       JOIN public.auth_identities ai ON ai.user_id=p.id AND ai.provider='cognito'
       JOIN public.chia_manual_identity_usernames m ON m.canonical_user_id=p.id
       WHERE p.id=%s::uuid AND NOT p.is_deleted AND NOT p.is_deactivated
         AND ai.provider_user_id=%s AND m.cognito_sub=%s AND m.cognito_username=%s""",
       (OWNER, SUB, SUB, USERNAME))
    row = cur.fetchone()
    if not row or re.sub(r"\D", "", row[0] or "")[-10:] != PHONE[-10:]:
        raise HTTPException(503, "Review identity unavailable")

def begin(mobile):
    if not enabled_for(mobile):
        raise HTTPException(503, "Review login unavailable")
    _expected()
    digest = _digest(PHONE)
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor() as cur:
                cur.execute("SELECT pg_advisory_xact_lock(hashtextextended(%s,0))", ("apple-review:" + OWNER,))
                _verify_owner(cur)
                cur.execute("""SELECT count(*) FROM public.apple_review_login_attempts
                     WHERE canonical_user_id=%s::uuid AND created_at>clock_timestamp()-interval '15 minutes'""", (OWNER,))
                if cur.fetchone()[0] >= 5:
                    raise HTTPException(429, "Too many review login requests")
                cur.execute("""INSERT INTO public.apple_review_login_attempts
                     (id,canonical_user_id,cognito_sub,mobile_digest,expires_at)
                     VALUES (%s::uuid,%s::uuid,%s,%s,clock_timestamp()+interval '5 minutes')""",
                     (str(uuid.uuid4()), OWNER, SUB, digest))
    finally:
        conn.close()
    LOG.info("apple_review_send_accepted")
    return {"message": "OTP sent successfully", "provider": "apple_review"}

def verify(mobile, code):
    if not enabled_for(mobile):
        raise HTTPException(401, "Invalid or expired OTP")
    expected = _expected()
    supplied = str(code or "").strip()
    ok = hmac.compare_digest(supplied, expected)
    conn = _get_connection()
    attempt_id = None
    try:
        with conn:
            with conn.cursor() as cur:
                cur.execute("SELECT pg_advisory_xact_lock(hashtextextended(%s,0))", ("apple-review:" + OWNER,))
                _verify_owner(cur)
                cur.execute("""SELECT id,failures FROM public.apple_review_login_attempts
                   WHERE canonical_user_id=%s::uuid AND cognito_sub=%s AND mobile_digest=%s
                     AND verified_at IS NULL AND consumed_at IS NULL
                     AND expires_at>clock_timestamp()
                   ORDER BY created_at DESC LIMIT 1 FOR UPDATE""", (OWNER, SUB, _digest(PHONE)))
                row = cur.fetchone()
                if not row:
                    raise HTTPException(401, "Invalid or expired OTP")
                if not ok:
                    cur.execute("UPDATE public.apple_review_login_attempts SET failures=LEAST(5,failures+1) WHERE id=%s", (row[0],))
                elif row[1] < 5:
                    cur.execute("""UPDATE public.apple_review_login_attempts SET verified_at=clock_timestamp()
                       WHERE id=%s AND failures<5 RETURNING id""", (row[0],))
                    accepted = cur.fetchone()
                    attempt_id = str(accepted[0]) if accepted else None
    finally:
        conn.close()
    if not attempt_id:
        LOG.warning("apple_review_code_rejected")
        raise HTTPException(401, "Invalid or expired OTP")
    LOG.info("apple_review_code_accepted")
    from services.apple_review_session import issue_review_session
    session = issue_review_session(attempt_id)
    from otp_login_service import _matching_mobile_profiles, _fetch_roles, national_mobile, e164_mobile
    national = national_mobile(PHONE)
    options = _matching_mobile_profiles(national)
    return {
      "user": {"id": OWNER, "mobile": national, "phone": e164_mobile(PHONE)},
      "profile": {"id": OWNER, "mobile_no": national},
      "profile_options": options,
      "requires_profile_selection": len(options) > 1,
      "session": {"access_token": session["access_token"], "refresh_token": session["refresh_token"]},
      "roles": _fetch_roles(OWNER),
    }
