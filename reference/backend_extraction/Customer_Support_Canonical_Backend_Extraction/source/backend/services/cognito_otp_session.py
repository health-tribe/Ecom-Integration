"""Fail-closed Cognito CUSTOM_AUTH exchange for a *durable verified* OTP attempt.

Caller must supply the server-generated ID of an already verified, purpose-bound
attempt. No provider verification, mobile ownership linking, or provisioning is
performed by this adapter. Public OTP routes are intentionally not wired until
that upstream verification state machine is implemented and validated.
"""
import hashlib
import os
import secrets
import uuid


class OTPAuthUnavailable(RuntimeError):
    pass


def _required_env(name):
    value = os.environ.get(name, '').strip()
    if not value:
        raise OTPAuthUnavailable('OTP auth configuration unavailable')
    return value


def _mapped_identity(cur, canonical_user_id):
    from services.cognito_canonical_lookup import (
        CanonicalCognitoMappingError,
        find_canonical_cognito_mapping,
    )

    try:
        mapping = find_canonical_cognito_mapping(cur, canonical_user_id)
    except CanonicalCognitoMappingError as exc:
        raise OTPAuthUnavailable(
            'Canonical Cognito mapping unavailable'
        ) from exc

    if mapping is None:
        raise OTPAuthUnavailable('Cognito mapped login unavailable')

    subject, identity_owner_id, email = mapping
    row = (subject, email)
    # Completed rotations remain usable after migration execution is disabled.
    # The database function exposes only the active username for this mapping.
    cur.execute(
        "SELECT public.chia_active_cognito_username(%s::uuid, %s)",
        (identity_owner_id, row[0]),
    )
    rotated = cur.fetchone()
    if rotated and rotated[0]:
        return str(row[0]), str(rotated[0])

    # Operator-approved UAT mapping, activated with matching Cognito sub.
    cur.execute(
        "SELECT public.chia_manual_cognito_username(%s::uuid, %s)",
        (identity_owner_id, row[0]),
    )
    manual = cur.fetchone()
    if manual and manual[0]:
        return str(row[0]), str(manual[0])

    if row[1]:
        return str(row[0]), str(row[1])

    # Legacy mobile-first accounts retain their existing provisioning mapping.
    cur.execute("""SELECT username FROM public.otp_mobile_provisioning
                   WHERE canonical_user_id=%s::uuid AND cognito_sub=%s
                     AND state='complete'""", (identity_owner_id, row[0]))
    provision = cur.fetchone()
    if not provision:
        raise OTPAuthUnavailable('Mapped Cognito username unavailable')
    return str(row[0]), str(provision[0])


def _claim_and_bind(attempt_id, owner_id, sub, challenge_id, secret, pool, client, mobile):
    from repositories.profiles import _get_connection
    from services.otp_proof_ledger import _digest
    mobile_digest = _digest('phone', '91' + str(mobile)[-10:])
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor() as cur:
                cur.execute("""
                    UPDATE public.otp_auth_verified_attempts
                    SET consumed_at = clock_timestamp()
                    WHERE id = %s::uuid AND canonical_user_id = %s::uuid
                      AND cognito_sub = %s AND mobile_digest = %s AND purpose = 'mobile_login'
                      AND consumed_at IS NULL AND expires_at > clock_timestamp()
                    RETURNING id
                """, (attempt_id, owner_id, sub, mobile_digest))
                if not cur.fetchone():
                    raise OTPAuthUnavailable('OTP proof unavailable or already consumed')
                cur.execute("""
                    INSERT INTO public.otp_auth_grants
                        (id, challenge_id, verified_attempt_id, canonical_user_id,
                         cognito_sub, pool_id, client_id, secret_digest, expires_at)
                    VALUES (%s::uuid, %s::uuid, %s::uuid, %s::uuid,
                            %s, %s, %s, %s,
                            clock_timestamp() + interval '90 seconds')
                """, (str(uuid.uuid4()), challenge_id, attempt_id, owner_id,
                      sub, pool, client, hashlib.sha256(secret.encode()).hexdigest()))
    finally:
        conn.close()


def issue_mobile_otp_session(*, canonical_user_id: str, mobile_no: str,
                             verified_attempt_id: str | None = None) -> dict:
    """Exchange one *server-created* verified attempt for mapped Cognito tokens.

    This function cannot bootstrap a session from an OTP/mobile alone. In
    particular a user-controlled attempt ID is not sufficient proof.
    """
    if os.environ.get('OTP_AUTH_MODE') != 'custom_auth':
        raise OTPAuthUnavailable('OTP CUSTOM_AUTH rollout disabled')
    if not verified_attempt_id:
        raise OTPAuthUnavailable('Verified OTP attempt required')
    try:
        attempt_id = str(uuid.UUID(verified_attempt_id))
        owner_id = str(uuid.UUID(canonical_user_id))
    except (ValueError, TypeError, AttributeError) as exc:
        raise OTPAuthUnavailable('Invalid OTP proof identifier') from exc

    import boto3
    from repositories.profiles import _get_connection
    from cognito_auth import validate_cognito_access_token

    pool, client_id = _required_env('COGNITO_USER_POOL_ID'), _required_env('COGNITO_CLIENT_ID')
    if '_' not in pool:
        raise OTPAuthUnavailable('Invalid Cognito pool')
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            sub, username = _mapped_identity(cur, owner_id)
    finally:
        conn.close()
    sdk = boto3.client('cognito-idp', region_name=pool.split('_', 1)[0])
    user = sdk.admin_get_user(UserPoolId=pool, Username=username)
    attrs = {a.get('Name'): a.get('Value') for a in user.get('UserAttributes', [])}
    if not user.get('Enabled') or user.get('UserStatus') != 'CONFIRMED' or attrs.get('sub') != sub:
        raise OTPAuthUnavailable('Mapped Cognito subject unavailable')
    stable_username = user.get('Username')
    if not stable_username:
        raise OTPAuthUnavailable('Mapped Cognito username unavailable')

    initiated = sdk.initiate_auth(ClientId=client_id, AuthFlow='CUSTOM_AUTH',
                                 AuthParameters={'USERNAME': stable_username})
    if initiated.get('ChallengeName') != 'CUSTOM_CHALLENGE' or not initiated.get('Session'):
        raise OTPAuthUnavailable('Unexpected Cognito challenge')
    params = initiated.get('ChallengeParameters') or {}
    try:
        challenge_id = str(uuid.UUID(params['challenge_id']))
    except (KeyError, ValueError, TypeError) as exc:
        raise OTPAuthUnavailable('Missing challenge binding') from exc

    answer = secrets.token_urlsafe(48)
    _claim_and_bind(attempt_id, owner_id, sub, challenge_id, answer, pool, client_id, mobile_no)
    response = sdk.respond_to_auth_challenge(
        ClientId=client_id, ChallengeName='CUSTOM_CHALLENGE',
        Session=initiated['Session'],
        ChallengeResponses={'USERNAME': stable_username, 'ANSWER': answer})
    tokens = response.get('AuthenticationResult') or {}
    access, refresh = tokens.get('AccessToken'), tokens.get('RefreshToken')
    if not access or not refresh:
        raise OTPAuthUnavailable('Cognito session not issued')
    if str(validate_cognito_access_token(access)) != owner_id:
        raise OTPAuthUnavailable('Cognito token owner mismatch')
    # validate_cognito_access_token verifies issuer/client/subject mapping.
    return {'user_id': owner_id, 'access_token': access, 'refresh_token': refresh}
