"""Fail-closed Cognito identity lookup for a canonical owner."""

import uuid


class CanonicalCognitoMappingError(RuntimeError):
    pass


def find_canonical_cognito_mapping(cur, canonical_user_id):
    owner = str(uuid.UUID(str(canonical_user_id)))

    cur.execute(
        """
        SELECT p.is_deleted, p.is_deactivated,
               l.canonical_user_id, l.is_active
        FROM public.profiles p
        LEFT JOIN public.user_identity_links l
          ON l.auth_user_id = p.id
        WHERE p.id = %s::uuid
        FOR SHARE OF p
        """,
        (owner,),
    )

    owner_row = cur.fetchone()
    if (
        owner_row is None
        or owner_row[0] is not False
        or owner_row[1] is not False
        or str(owner_row[2]) != owner
        or owner_row[3] is not True
    ):
        raise CanonicalCognitoMappingError(
            "Canonical owner inactive, missing or incorrectly mapped"
        )

    cur.execute(
        """
        SELECT ai.provider_user_id, ai.user_id, ai.email
        FROM public.auth_identities ai
        JOIN public.user_identity_links l
          ON l.auth_user_id = ai.user_id
        WHERE ai.provider = 'cognito'
          AND l.canonical_user_id = %s::uuid
          AND l.is_active = true
        FOR SHARE OF ai, l
        """,
        (owner,),
    )

    rows = cur.fetchall()

    if not rows:
        return None

    if len(rows) != 1 or not rows[0][0]:
        raise CanonicalCognitoMappingError(
            "Ambiguous canonical Cognito identity"
        )

    subject, historical_id, email = rows[0]
    return str(subject), str(historical_id), email
