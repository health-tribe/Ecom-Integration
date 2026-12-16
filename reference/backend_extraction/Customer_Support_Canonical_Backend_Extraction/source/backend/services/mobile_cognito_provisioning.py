"""Create-only Cognito enrollment for a *server-verified* mobile owner.

An enrollment reservation is durable before Cognito is contacted. An ambiguous
AdminCreateUser outcome must be reconciled by an operator: never adopt an
unverified pre-existing Cognito username or reset its password on retry.
"""
import os
import uuid

from botocore.exceptions import ClientError


class MobileProvisioningUnavailable(RuntimeError):
    pass


def reserve_mobile_owner(owner_id: str, mobile: str) -> tuple[str, str, str]:
    from repositories.profiles import _get_connection
    from services.otp_proof_ledger import _digest
    owner_id = str(uuid.UUID(owner_id))
    digest = _digest('phone', mobile)
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor() as cur:
                cur.execute('SELECT pg_advisory_xact_lock(hashtextextended(%s, 0))',
                            ('mobile-provision:' + digest,))
                from services.cognito_canonical_lookup import (
                    find_canonical_cognito_mapping,
                )
                mapping = find_canonical_cognito_mapping(cur, owner_id)
                if mapping is not None:
                    return ('existing', '', '')
                cur.execute("""SELECT id, username, state FROM public.otp_mobile_provisioning
                    WHERE mobile_digest=%s FOR UPDATE""", (digest,))
                record = cur.fetchone()
                if record:
                    cur.execute('''SELECT canonical_user_id FROM public.otp_mobile_provisioning
                        WHERE id=%s::uuid''', (record[0],))
                    if str(cur.fetchone()[0]) != owner_id:
                        raise MobileProvisioningUnavailable('Mobile reserved to another owner')
                    return str(record[0]), record[1], record[2]
                operation_id = str(uuid.uuid4())
                username = 'ht-' + operation_id
                cur.execute("""INSERT INTO public.otp_mobile_provisioning
                    (id, mobile_digest, canonical_user_id, username, state)
                    VALUES (%s::uuid,%s,%s::uuid,%s,'reserved')""",
                    (operation_id, digest, owner_id, username))
                return operation_id, username, 'reserved'
    finally:
        conn.close()



def _commit_new_mobile_mapping(operation_id: str, owner_id: str, sub: str, mobile: str) -> None:
    """Atomically bind a new Cognito sub and complete its exact reservation.

    Never replace either an owner's existing Cognito subject or a sub's owner.
    Unique database constraints are the final concurrency guard.
    """
    from repositories.profiles import _get_connection

    owner_id = str(uuid.UUID(owner_id))
    operation_id = str(uuid.UUID(operation_id))
    if not sub:
        raise MobileProvisioningUnavailable('Missing Cognito subject')
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor() as cur:
                cur.execute(
                    'SELECT pg_advisory_xact_lock(hashtextextended(%s, 0))',
                    ('cognito-owner:' + owner_id,))
                cur.execute("""SELECT state, canonical_user_id, cognito_sub
                    FROM public.otp_mobile_provisioning WHERE id=%s::uuid
                    FOR UPDATE""", (operation_id,))
                reservation = cur.fetchone()
                if (not reservation or reservation[0] != 'creating'
                        or str(reservation[1]) != owner_id
                        or reservation[2] is not None):
                    raise MobileProvisioningUnavailable('Provisioning reservation mismatch')

                from services.cognito_canonical_lookup import (
                    find_canonical_cognito_mapping,
                )
                existing_mapping = find_canonical_cognito_mapping(cur, owner_id)
                if existing_mapping is not None:
                    if existing_mapping[0] != sub:
                        raise MobileProvisioningUnavailable(
                            'Cognito canonical owner/sub conflict'
                        )
                    if existing_mapping[1] != owner_id:
                        raise MobileProvisioningUnavailable(
                            'Historical Cognito mapping requires reconciliation'
                        )

                cur.execute("""SELECT provider_user_id FROM public.auth_identities
                    WHERE provider='cognito' AND user_id=%s::uuid
                    FOR UPDATE""", (owner_id,))
                rows = cur.fetchall()
                if rows and (len(rows) != 1 or str(rows[0][0]) != sub):
                    raise MobileProvisioningUnavailable('Cognito owner/sub conflict')
                cur.execute("""SELECT user_id FROM public.auth_identities
                    WHERE provider='cognito' AND provider_user_id=%s
                    FOR UPDATE""", (sub,))
                subjects = cur.fetchall()
                if subjects and (len(subjects) != 1 or str(subjects[0][0]) != owner_id):
                    raise MobileProvisioningUnavailable('Cognito subject/owner conflict')

                if not rows and not subjects:
                    cur.execute("""INSERT INTO public.auth_identities
                        (provider, provider_user_id, user_id, email, mobile_no, updated_at)
                        VALUES ('cognito', %s, %s::uuid, NULL, %s, NOW())
                        ON CONFLICT DO NOTHING""", (sub, owner_id, mobile[-10:]))
                    if cur.rowcount != 1:
                        raise MobileProvisioningUnavailable('Cognito mapping race')
                elif not rows or not subjects:
                    raise MobileProvisioningUnavailable('Inconsistent Cognito mapping')

                cur.execute("""UPDATE public.otp_mobile_provisioning
                    SET state='complete', cognito_sub=%s
                    WHERE id=%s::uuid AND state='creating'
                    RETURNING id""", (sub, operation_id))
                if cur.fetchone() is None:
                    raise MobileProvisioningUnavailable('Provisioning completion race')
    finally:
        conn.close()



def validate_new_cognito_principal(user: dict) -> str:
    """Accept only a fully confirmed and enabled Cognito identity.

    A temporary-password principal must not be committed as a completed
    passwordless provisioning operation.
    """
    attributes = {
        item.get("Name"): item.get("Value")
        for item in user.get("UserAttributes", [])
    }
    sub = attributes.get("sub")

    if (
        not sub
        or not user.get("Enabled")
        or user.get("UserStatus") != "CONFIRMED"
    ):
        raise MobileProvisioningUnavailable(
            "Cognito principal is not confirmed"
        )

    return str(sub)


def verified_mobile_e164(mobile: str) -> str:
    """Format an already MSG91-verified Indian mobile for Cognito."""
    import re

    digits = str(mobile or '')
    if not re.fullmatch(r'(?:91)?[6-9][0-9]{9}', digits):
        raise MobileProvisioningUnavailable(
            'Invalid verified mobile format'
        )
    return '+91' + digits[-10:]



def ensure_mobile_cognito_principal(owner_id: str, mobile: str) -> str:
    """Called ONLY after a fresh, accepted MSG91 login proof.

    No credential mutation is permitted on an existing Cognito account.
    An interrupted create is a reconciliation error, not a password reset.
    """
    import boto3
    from repositories.profiles import _get_connection

    op_id, username, state = reserve_mobile_owner(owner_id, mobile)
    if op_id == 'existing':
        conn = _get_connection()
        try:
            with conn.cursor() as cur:
                from services.cognito_canonical_lookup import (
                    find_canonical_cognito_mapping,
                )
                mapping = find_canonical_cognito_mapping(cur, owner_id)
                if mapping is None:
                    raise MobileProvisioningUnavailable(
                        'Existing mapping disappeared'
                    )
                return mapping[0]
        finally:
            conn.close()
    if state != 'reserved':
        if state == 'complete':
            return ensure_existing_mapped_subject(owner_id)
        raise MobileProvisioningUnavailable('Provisioning requires reconciliation')

    # Reserve the sole winner before making a non-transactional AWS API call.
    conn = _get_connection()
    try:
        with conn:
            with conn.cursor() as cur:
                cur.execute("""UPDATE public.otp_mobile_provisioning
                    SET state='creating' WHERE id=%s::uuid AND state='reserved'""", (op_id,))
                if cur.rowcount != 1:
                    raise MobileProvisioningUnavailable('Provisioning already in progress')
    finally:
        conn.close()

    pool = os.environ.get('COGNITO_USER_POOL_ID', '')
    if '_' not in pool:
        raise MobileProvisioningUnavailable('Cognito pool unavailable')
    cognito = boto3.client('cognito-idp', region_name=pool.split('_', 1)[0])
    # New mobile-only principals are not assigned a permanent password here.
    # Cognito may leave AdminCreateUser accounts in FORCE_CHANGE_PASSWORD state;
    # isolated UAT must prove CUSTOM_AUTH works in that state before rollout.
    try:
        cognito.admin_create_user(
            UserPoolId=pool,
            Username=username,
            MessageAction='SUPPRESS',
            UserAttributes=[
                {
                    'Name': 'phone_number',
                    'Value': verified_mobile_e164(mobile),
                },
                {
                    'Name': 'phone_number_verified',
                    'Value': 'true',
                },
            ],
        )
        user = cognito.admin_get_user(UserPoolId=pool, Username=username)
        sub = validate_new_cognito_principal(user)
    except (ClientError, MobileProvisioningUnavailable):
        # The reservation remains in 'creating'; no retry creates a second user.
        raise MobileProvisioningUnavailable('Provisioning requires reconciliation') from None

    try:
        _commit_new_mobile_mapping(op_id, owner_id, sub, mobile)
    except Exception as exc:
        # Cognito may already have created this principal. Leave reservation
        # in `creating` for explicit reconciliation; never re-create/reset.
        raise MobileProvisioningUnavailable('Provisioning requires reconciliation') from exc
    return sub


def ensure_existing_mapped_subject(owner_id: str) -> str:
    """Return the sole approved Cognito subject for a canonical owner."""
    from repositories.profiles import _get_connection
    from services.cognito_canonical_lookup import (
        CanonicalCognitoMappingError,
        find_canonical_cognito_mapping,
    )

    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            try:
                mapping = find_canonical_cognito_mapping(cur, owner_id)
            except CanonicalCognitoMappingError as exc:
                raise MobileProvisioningUnavailable(
                    "Canonical Cognito mapping unavailable"
                ) from exc

            if mapping is None:
                raise MobileProvisioningUnavailable(
                    "Provisioning mapping unavailable"
                )

            return mapping[0]
    finally:
        conn.close()
