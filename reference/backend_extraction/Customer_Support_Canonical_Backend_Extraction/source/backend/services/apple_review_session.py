"""Cognito review-only session; does not manufacture MSG91 OTP proof."""
import hashlib
import os
import secrets
import uuid

from services.cognito_otp_session import _mapped_identity, _required_env, OTPAuthUnavailable
from repositories.profiles import _get_connection

OWNER = os.getenv("APPLE_REVIEW_CANONICAL_USER_ID", "175801de-8ee1-4dd6-bc1b-be1298fc2ec4")
SUB = os.getenv("APPLE_REVIEW_COGNITO_SUB", "71e31d5a-8071-7016-f6d7-13439595ed95")

def issue_review_session(attempt_id):
    if os.getenv("APPLE_REVIEW_LOGIN_ENABLED") != "true" or os.getenv("OTP_AUTH_MODE") != "custom_auth":
        raise OTPAuthUnavailable("Review session disabled")
    attempt = str(uuid.UUID(attempt_id))
    import boto3
    from cognito_auth import validate_cognito_access_token
    pool, client = _required_env("COGNITO_USER_POOL_ID"), _required_env("COGNITO_CLIENT_ID")
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            sub, username = _mapped_identity(cur, OWNER)
        if sub != SUB:
            raise OTPAuthUnavailable("Review subject mismatch")
    finally:
        conn.close()
    sdk = boto3.client("cognito-idp", region_name=pool.split("_", 1)[0])
    user = sdk.admin_get_user(UserPoolId=pool, Username=username)
    attrs = {x.get("Name"): x.get("Value") for x in user.get("UserAttributes", [])}
    if not user.get("Enabled") or user.get("UserStatus") != "CONFIRMED" or attrs.get("sub") != SUB:
        raise OTPAuthUnavailable("Review Cognito account unavailable")
    stable = user.get("Username")
    initiated = sdk.initiate_auth(ClientId=client, AuthFlow="CUSTOM_AUTH", AuthParameters={"USERNAME": stable})
    if initiated.get("ChallengeName") != "CUSTOM_CHALLENGE" or not initiated.get("Session"):
        raise OTPAuthUnavailable("Unexpected review challenge")
    try:
        challenge_id = str(uuid.UUID((initiated.get("ChallengeParameters") or {})["challenge_id"]))
    except (ValueError, KeyError, TypeError) as exc:
        raise OTPAuthUnavailable("Missing review challenge") from exc
    answer = secrets.token_urlsafe(48)
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor() as cur:
                cur.execute("""UPDATE public.apple_review_login_attempts SET consumed_at=clock_timestamp()
                   WHERE id=%s::uuid AND canonical_user_id=%s::uuid AND cognito_sub=%s
                     AND verified_at IS NOT NULL AND consumed_at IS NULL AND expires_at>clock_timestamp()
                   RETURNING id""", (attempt, OWNER, SUB))
                if cur.fetchone() is None:
                    raise OTPAuthUnavailable("Review proof already consumed or expired")
                cur.execute("""INSERT INTO public.apple_review_cognito_grants
                   (challenge_id,attempt_id,canonical_user_id,cognito_sub,pool_id,client_id,secret_digest,expires_at)
                   VALUES (%s::uuid,%s::uuid,%s::uuid,%s,%s,%s,%s,clock_timestamp()+interval '90 seconds')""",
                   (challenge_id, attempt, OWNER, SUB, pool, client, hashlib.sha256(answer.encode()).hexdigest()))
    finally:
        conn.close()
    response = sdk.respond_to_auth_challenge(ClientId=client, ChallengeName="CUSTOM_CHALLENGE",
        Session=initiated["Session"], ChallengeResponses={"USERNAME": stable, "ANSWER": answer})
    tokens = response.get("AuthenticationResult") or {}
    if not tokens.get("AccessToken") or not tokens.get("RefreshToken"):
        raise OTPAuthUnavailable("Review session not issued")
    if str(validate_cognito_access_token(tokens["AccessToken"])) != OWNER:
        raise OTPAuthUnavailable("Review token canonical mismatch")
    return {"user_id": OWNER, "access_token": tokens["AccessToken"], "refresh_token": tokens["RefreshToken"]}
