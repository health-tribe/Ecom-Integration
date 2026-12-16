"""Server-side, purpose-bound MSG91 login attempts.

This module must not be used for recovery/linking without moving all MSG91
consumers to the same generation authority. No raw phone or OTP is persisted.
"""
import hashlib
import hmac
import os
import uuid


def _digest(kind: str, value: str) -> str:
    key = os.environ.get('OTP_AUTH_DIGEST_KEY', '')
    if len(key) < 32:
        raise RuntimeError('OTP proof HMAC key unavailable')
    return hmac.new(key.encode(), (kind + ':' + value).encode(), hashlib.sha256).hexdigest()


def _db():
    from repositories.profiles import _get_connection
    return _get_connection()


PURPOSES = frozenset({
    'mobile_login', 'mobile_link', 'password_recovery',
    'account_deactivation', 'account_deletion',
})


def _require_purpose(purpose: str) -> None:
    if purpose not in PURPOSES:
        raise ValueError('Unsupported OTP purpose')


def begin_send(mobile: str, *, purpose: str = 'mobile_login') -> str:
    _require_purpose(purpose)
    """Reserve one mobile_login generation; reject concurrent/active generations."""
    phone_hash = _digest('phone', mobile)
    attempt_id = str(uuid.uuid4())
    conn = _db()
    try:
        with conn:
            with conn.cursor() as cur:
                cur.execute('SELECT pg_advisory_xact_lock(hashtextextended(%s, 0))', ('otp:'+phone_hash,))
                cur.execute('''UPDATE public.otp_auth_login_sends
                    SET state='expired' WHERE mobile_digest=%s AND state IN ('sending','sent','verifying')
                    AND expires_at <= clock_timestamp()''', (phone_hash,))
                cur.execute('''SELECT 1 FROM public.otp_auth_login_sends
                    WHERE mobile_digest=%s AND state IN ('sending','sent','verifying')
                    AND expires_at > clock_timestamp() FOR UPDATE''', (phone_hash,))
                if cur.fetchone():
                    raise RuntimeError('An OTP generation is already active')
                cur.execute('''INSERT INTO public.otp_auth_login_sends
                    (id, mobile_digest, purpose, state, expires_at)
                    VALUES (%s::uuid,%s,%s,'sending',clock_timestamp()+interval '5 minutes')''',
                    (attempt_id, phone_hash, purpose))
    finally:
        conn.close()
    return attempt_id


def finish_send(attempt_id: str, *, delivered: bool) -> None:
    conn = _db()
    try:
        with conn:
            with conn.cursor() as cur:
                cur.execute('''UPDATE public.otp_auth_login_sends
                    SET state=%s WHERE id=%s::uuid AND state='sending' ''',
                    ('sent' if delivered else 'failed', attempt_id))
                if cur.rowcount != 1:
                    raise RuntimeError('OTP send attempt unavailable')
    finally:
        conn.close()


def claim_verify(mobile: str, otp: str, *, purpose: str = 'mobile_login') -> str:
    _require_purpose(purpose)
    """Claim the sole live generation atomically; all retries require a new send."""
    _require_purpose(purpose)
    phone_hash, code_hash = _digest('phone', mobile), _digest('code', mobile + ':' + otp)
    conn = _db()
    try:
        with conn:
            with conn.cursor() as cur:
                cur.execute('''UPDATE public.otp_auth_login_sends
                    SET state='verifying', code_digest=%s
                    WHERE id=(SELECT id FROM public.otp_auth_login_sends
                      WHERE mobile_digest=%s AND purpose=%s AND state='sent'
                      AND expires_at>clock_timestamp() FOR UPDATE SKIP LOCKED LIMIT 1)
                    AND state='sent' RETURNING id''', (code_hash, phone_hash, purpose))
                row = cur.fetchone()
                if not row:
                    raise RuntimeError('No usable OTP generation')
                attempt_id = str(row[0])
    finally:
        conn.close()
    return attempt_id


def finalize_verified(attempt_id: str, mobile: str, otp: str, *, owner: str, sub: str) -> str:
    """Persist one verified grant antecedent after authoritative provider success."""
    code_hash = _digest('code', mobile + ':' + otp)
    verified_id = str(uuid.uuid4())
    conn = _db()
    try:
        with conn:
            with conn.cursor() as cur:
                cur.execute('''UPDATE public.otp_auth_login_sends
                    SET state='verified' WHERE id=%s::uuid AND state='verifying'
                    AND code_digest=%s AND expires_at>clock_timestamp()
                    RETURNING mobile_digest''', (attempt_id, code_hash))
                row = cur.fetchone()
                if not row:
                    raise RuntimeError('OTP verification not authoritative')
                cur.execute('''INSERT INTO public.otp_auth_verified_attempts
                    (id,send_id,mobile_digest,code_digest,canonical_user_id,cognito_sub,expires_at)
                    VALUES (%s::uuid,%s::uuid,%s,%s,%s::uuid,%s,
                    clock_timestamp()+interval '90 seconds')''',
                    (verified_id,attempt_id,row[0],code_hash,owner,sub))
    finally:
        conn.close()
    return verified_id


def mark_uncertain(attempt_id: str) -> None:
    conn = _db()
    try:
        with conn:
            with conn.cursor() as cur:
                cur.execute('''UPDATE public.otp_auth_login_sends SET state='uncertain'
                    WHERE id=%s::uuid AND state='verifying' ''', (attempt_id,))
    finally:
        conn.close()


def consume_verified_purpose(attempt_id: str, *, purpose: str) -> None:
    """Finalize a positive provider response for a non-login operation, once."""
    _require_purpose(purpose)
    if purpose == 'mobile_login':
        raise ValueError('Login requires an owner-bound verified attempt')
    conn = _db()
    try:
        with conn:
            with conn.cursor() as cur:
                cur.execute("""UPDATE public.otp_auth_login_sends
                    SET state='verified' WHERE id=%s::uuid AND purpose=%s
                    AND state='verifying' AND expires_at>clock_timestamp()""",
                    (attempt_id, purpose))
                if cur.rowcount != 1:
                    raise RuntimeError('OTP proof unavailable')
    finally:
        conn.close()
