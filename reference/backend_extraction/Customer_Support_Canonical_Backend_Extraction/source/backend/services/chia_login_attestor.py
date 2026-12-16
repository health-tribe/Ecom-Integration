"""Restricted attestation writer. Never expose as HTTP API or SQS event handler.

Caller must have already completed the pending replacement Cognito CUSTOM_AUTH
exchange and must supply its access token. The rotation data is always loaded
from the database; no caller-supplied subject or canonical owner is trusted.
"""
from __future__ import annotations

from uuid import UUID
from services.chia_pending_jwt import PendingIdentity, verify_pending_access_token
from services.chia_environment import assert_chia_environment


class AttestationBlocked(RuntimeError):
    pass


def attest_pending_login(*, connection_factory, rotation_id: str,
                         access_token: str, pool_id: str, client_id: str,
                         expected_canary_user_id: str,
                         jwk_client=None) -> str:
    """Validate JWT and write 120-second attestation through restricted DB function.

    No token is stored or returned. This function does NOT create the CUSTOM_AUTH
    session. It MUST be invoked only from the isolated trusted exchange runtime.
    """
    rid = str(UUID(rotation_id))
    owner = str(UUID(expected_canary_user_id))
    try:
        assert_chia_environment(pool_id, client_id)
    except ValueError as exc:
        raise AttestationBlocked('Unexpected Cognito configuration') from exc
    conn = connection_factory()
    try:
        with conn:
            with conn.cursor() as cur:
                cur.execute('''SELECT canonical_user_id, old_cognito_sub,
                                      new_cognito_sub, new_cognito_username, state
                                 FROM public.cognito_identity_rotations
                                WHERE id = %s::uuid''', (rid,))
                row = cur.fetchone()
        if not row or str(row[0]) != owner or row[4] != 'created' or not row[2]:
            raise AttestationBlocked('Rotation not ready')
        pending = PendingIdentity(subject=str(row[2]), username=str(row[3]),
                                  pool_id=pool_id, client_id=client_id)
        verify_pending_access_token(token=access_token, expected=pending,
                                    jwk_client=jwk_client)
        # SQL rechecks live rotation, active old mapping and fresh verified OTP.
        conn2 = connection_factory()
        try:
            with conn2:
                with conn2.cursor() as cur:
                    cur.execute('SELECT public.chia_write_pending_login_attestation(%s::uuid,%s::text,%s::text,%s::text)',
                                (rid, pending.subject, pool_id, client_id))
                    result = cur.fetchone()
                    if not result or result[0] is not True:
                        raise AttestationBlocked('Attestation rejected')
        finally:
            conn2.close()
        return rid
    finally:
        conn.close()
