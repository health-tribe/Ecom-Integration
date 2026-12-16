"""Atomic social-relationship operations for HealthTribe.

All relationship mutations must:
1. Resolve canonical identities strictly.
2. Lock both canonical profile rows in deterministic order.
3. Check authoritative relationship state under those locks.
4. Modify both social-graph tables in one database transaction.
5. Commit before cache invalidation or external notifications.
"""

from contextlib import contextmanager, nullcontext
from uuid import UUID

from repositories.profiles import _get_connection


class SocialRelationshipError(ValueError):
    pass


class SocialRelationshipBlocked(SocialRelationshipError):
    pass


class SocialRelationshipNotFound(SocialRelationshipError):
    pass


def _uuid(value):
    return str(UUID(str(value)))


def lock_profile_pair(cur, user_a, user_b):
    """Collision-free, deterministic PostgreSQL row locks."""
    ids = sorted({_uuid(user_a), _uuid(user_b)})

    if len(ids) != 2:
        raise SocialRelationshipError("Cannot target yourself")

    for user_id in ids:
        cur.execute(
            """
            SELECT id
            FROM public.profiles
            WHERE id = %s::uuid
            FOR UPDATE
            """,
            (user_id,),
        )

        if cur.fetchone() is None:
            raise SocialRelationshipNotFound(
                "Canonical profile not found"
            )

    return tuple(ids)


def resolve_identity_pair(cur, user_a, user_b):
    """Resolve two active auth identities using the current transaction."""
    ids = [_uuid(user_a), _uuid(user_b)]

    cur.execute(
        """
        SELECT auth_user_id, canonical_user_id
        FROM public.user_identity_links
        WHERE auth_user_id = ANY(%s::uuid[])
          AND is_active = true
        """,
        (ids,),
    )

    mappings = {
        str(auth_id): str(canonical_id)
        for auth_id, canonical_id in cur.fetchall()
    }

    if any(user_id not in mappings for user_id in ids):
        raise SocialRelationshipError(
            "Canonical identity mapping unavailable"
        )

    canonical = tuple(mappings[user_id] for user_id in ids)

    if canonical[0] == canonical[1]:
        raise SocialRelationshipError("Cannot target yourself")

    return canonical


def get_aliases(cur, canonical_user_id):
    """Retrieve active identity aliases without opening another connection."""
    canonical_user_id = _uuid(canonical_user_id)

    cur.execute(
        """
        SELECT auth_user_id
        FROM public.user_identity_links
        WHERE canonical_user_id = %s::uuid
          AND is_active = true
        """,
        (canonical_user_id,),
    )

    aliases = {canonical_user_id}
    aliases.update(str(row[0]) for row in cur.fetchall())

    return sorted(aliases)


def check_block_under_lock(cur, user_a, user_b):
    """Inspect both directions while the caller holds both profile locks."""
    cur.execute(
        """
        SELECT 1
        FROM public.user_blocks
        WHERE
            (blocker_user_id = %s::uuid
             AND blocked_user_id = %s::uuid)
            OR
            (blocker_user_id = %s::uuid
             AND blocked_user_id = %s::uuid)
        LIMIT 1
        """,
        (user_a, user_b, user_b, user_a),
    )

    return cur.fetchone() is not None


def require_not_blocked(cur, user_a, user_b):
    if check_block_under_lock(cur, user_a, user_b):
        raise SocialRelationshipBlocked(
            "Follow relationship unavailable"
        )


@contextmanager
def relationship_transaction(user_a, user_b):
    """One PostgreSQL transaction covering the entire relationship mutation.

    Inputs are authenticated UUIDs, not client-selected canonical identities.
    The caller must perform all validation and writes using the yielded cursor.
    No nested repository writes that commit independently are permitted.
    """
    conn = _get_connection()

    try:
        conn.autocommit = False

        with conn.cursor() as cur:
            canonical_a, canonical_b = resolve_identity_pair(
                cur, user_a, user_b
            )

            lock_profile_pair(
                cur, canonical_a, canonical_b
            )

            yield cur, canonical_a, canonical_b

        conn.commit()

    except Exception:
        conn.rollback()
        raise

    finally:
        conn.close()


def _delete_follow_direction(cur, follower_aliases, following_aliases):
    """Remove canonical and historical follow rows in one transaction."""
    for table in ("user_relationships", "user_follows"):
        cur.execute(
            f"""
            DELETE FROM public.{table}
            WHERE follower_id = ANY(%s::uuid[])
              AND following_id = ANY(%s::uuid[])
            """,
            (follower_aliases, following_aliases),
        )



@contextmanager
def suppress_reconciliation_notifications(cur):
    """Suppress only the follow-notification trigger during alias reconciliation."""
    cur.execute(
        """
        SELECT set_config(
            'healthtribe.social_relationship_reconciliation',
            'on',
            true
        )
        """
    )
    try:
        yield
    finally:
        cur.execute(
            """
            SELECT set_config(
                'healthtribe.social_relationship_reconciliation',
                'off',
                true
            )
            """
        )


def follow_atomic(actor_id, target_id, requested_status=None):
    """Create or retain a follow using one authoritative transaction."""
    with relationship_transaction(actor_id, target_id) as (
        cur, follower, following
    ):
        require_not_blocked(cur, follower, following)

        follower_aliases = get_aliases(cur, follower)
        following_aliases = get_aliases(cur, following)

        cur.execute(
            "SELECT is_private FROM public.profiles WHERE id=%s::uuid",
            (following,),
        )
        profile = cur.fetchone()
        if profile is None:
            raise SocialRelationshipNotFound("Target profile not found")

        cur.execute(
            """
            SELECT follower_id, following_id, status::text
            FROM public.user_relationships
            WHERE follower_id = ANY(%s::uuid[])
              AND following_id = ANY(%s::uuid[])
            """,
            (follower_aliases, following_aliases),
        )
        rows = cur.fetchall()

        canonical_status = None
        alias_statuses = set()

        for row_follower, row_following, row_status in rows:
            if str(row_follower) == follower and str(row_following) == following:
                canonical_status = row_status
            else:
                alias_statuses.add(row_status)

        if canonical_status == "BLOCKED" or (
            canonical_status is None and "BLOCKED" in alias_statuses
        ):
            raise SocialRelationshipBlocked("Follow relationship unavailable")

        cur.execute(
            """
            SELECT 1 FROM public.user_follows
            WHERE follower_id = ANY(%s::uuid[])
              AND following_id = ANY(%s::uuid[])
            LIMIT 1
            """,
            (follower_aliases, following_aliases),
        )
        legacy_accepted = cur.fetchone() is not None

        if canonical_status == "ACCEPTED":
            status = "ACCEPTED"
        elif canonical_status == "PENDING":
            status = "PENDING"
        elif "ACCEPTED" in alias_statuses or legacy_accepted:
            status = "ACCEPTED"
        elif "PENDING" in alias_statuses:
            status = "PENDING"
        elif profile[0] or str(requested_status or "").upper() == "PENDING":
            status = "PENDING"
        else:
            status = "ACCEPTED"

        existing_relationship = bool(rows) or legacy_accepted
        relationship_created = not existing_relationship
        status_changed = (
            canonical_status is not None
            and canonical_status != status
        )
        aliases_reconciled = (
            canonical_status is None and existing_relationship
        )

        # An existing historical follow is not a new Follow event.
        # Suppress the trigger only during its canonical-row insertion.
        guard = (
            suppress_reconciliation_notifications(cur)
            if aliases_reconciled
            else nullcontext()
        )

        with guard:
            cur.execute(
                """
                INSERT INTO public.user_relationships
                    (follower_id, following_id, status, updated_at)
                VALUES (%s::uuid, %s::uuid, %s::public.follow_status, NOW())
                ON CONFLICT (follower_id, following_id)
                DO UPDATE SET
                    status = EXCLUDED.status,
                    updated_at = NOW()
                WHERE public.user_relationships.status
                      IS DISTINCT FROM EXCLUDED.status
                """,
                (follower, following, status),
            )

        cur.execute(
            """
            DELETE FROM public.user_relationships
            WHERE follower_id = ANY(%s::uuid[])
              AND following_id = ANY(%s::uuid[])
              AND NOT (
                  follower_id = %s::uuid
                  AND following_id = %s::uuid
              )
            """,
            (follower_aliases, following_aliases, follower, following),
        )

        cur.execute(
            """
            DELETE FROM public.user_follows
            WHERE follower_id = ANY(%s::uuid[])
              AND following_id = ANY(%s::uuid[])
              AND NOT (
                  follower_id = %s::uuid
                  AND following_id = %s::uuid
              )
            """,
            (follower_aliases, following_aliases, follower, following),
        )

        if status == "ACCEPTED":
            cur.execute(
                """
                INSERT INTO public.user_follows
                    (follower_id, following_id)
                VALUES (%s::uuid, %s::uuid)
                ON CONFLICT (follower_id, following_id) DO NOTHING
                """,
                (follower, following),
            )
        else:
            cur.execute(
                """
                DELETE FROM public.user_follows
                WHERE follower_id = %s::uuid
                  AND following_id = %s::uuid
                """,
                (follower, following),
            )

    return {
        "status": status,
        "follower_id": follower,
        "following_id": following,
        "changed": relationship_created or status_changed,
        "relationship_created": relationship_created,
        "status_changed": status_changed,
        "aliases_reconciled": aliases_reconciled,
    }


def unfollow_atomic(actor_id, target_id):
    """Delete a caller's outgoing follow and pending request atomically."""
    with relationship_transaction(actor_id, target_id) as (
        cur, follower, following
    ):
        follower_aliases = get_aliases(cur, follower)
        following_aliases = get_aliases(cur, following)

        _delete_follow_direction(cur, follower_aliases, following_aliases)

    return {"follower_id": follower, "following_id": following}


def accept_follow_atomic(actor_id, requester_id):
    """Accept a pending request with exactly one logical transition."""
    with relationship_transaction(actor_id, requester_id) as (
        cur, recipient, requester
    ):
        require_not_blocked(cur, recipient, requester)

        requester_aliases = get_aliases(cur, requester)
        recipient_aliases = get_aliases(cur, recipient)

        cur.execute(
            """
            SELECT follower_id, following_id, status::text
            FROM public.user_relationships
            WHERE follower_id = ANY(%s::uuid[])
              AND following_id = ANY(%s::uuid[])
            """,
            (requester_aliases, recipient_aliases),
        )
        rows = cur.fetchall()

        canonical_status = None
        statuses = set()

        for follower_id, following_id, status in rows:
            statuses.add(status)
            if (str(follower_id), str(following_id)) == (
                requester, recipient
            ):
                canonical_status = status

        if "BLOCKED" in statuses:
            raise SocialRelationshipBlocked(
                "Follow relationship unavailable"
            )

        cur.execute(
            """
            SELECT 1 FROM public.user_follows
            WHERE follower_id = ANY(%s::uuid[])
              AND following_id = ANY(%s::uuid[])
            LIMIT 1
            """,
            (requester_aliases, recipient_aliases),
        )
        legacy_accepted = cur.fetchone() is not None

        already_accepted = (
            "ACCEPTED" in statuses or legacy_accepted
        )
        pending_exists = "PENDING" in statuses

        if not already_accepted and not pending_exists:
            raise SocialRelationshipNotFound(
                "Pending follow request not found"
            )

        accepted_now = not already_accepted
        aliases_reconciled = any(
            (str(follower_id), str(following_id))
            != (requester, recipient)
            for follower_id, following_id, _ in rows
        )

        if canonical_status is None:
            # Reconstruct an existing relationship without emitting
            # a false new-follow or follow-request notification.
            initial_status = (
                "ACCEPTED" if already_accepted else "PENDING"
            )
            with suppress_reconciliation_notifications(cur):
                cur.execute(
                    """
                    INSERT INTO public.user_relationships
                        (follower_id, following_id, status, updated_at)
                    VALUES (
                        %s::uuid, %s::uuid,
                        %s::public.follow_status, NOW()
                    )
                    ON CONFLICT (follower_id, following_id)
                    DO NOTHING
                    """,
                    (requester, recipient, initial_status),
                )

        if canonical_status != "ACCEPTED":
            if already_accepted:
                # An accepted alias must not cause a second acceptance.
                guard = suppress_reconciliation_notifications(cur)
            else:
                guard = nullcontext()

            with guard:
                cur.execute(
                    """
                    UPDATE public.user_relationships
                    SET status = 'ACCEPTED'::public.follow_status,
                        updated_at = NOW()
                    WHERE follower_id = %s::uuid
                      AND following_id = %s::uuid
                      AND status = 'PENDING'::public.follow_status
                    """,
                    (requester, recipient),
                )

        cur.execute(
            """
            DELETE FROM public.user_relationships
            WHERE follower_id = ANY(%s::uuid[])
              AND following_id = ANY(%s::uuid[])
              AND NOT (
                  follower_id = %s::uuid
                  AND following_id = %s::uuid
              )
            """,
            (
                requester_aliases, recipient_aliases,
                requester, recipient,
            ),
        )

        cur.execute(
            """
            DELETE FROM public.user_follows
            WHERE follower_id = ANY(%s::uuid[])
              AND following_id = ANY(%s::uuid[])
              AND NOT (
                  follower_id = %s::uuid
                  AND following_id = %s::uuid
              )
            """,
            (
                requester_aliases, recipient_aliases,
                requester, recipient,
            ),
        )

        cur.execute(
            """
            INSERT INTO public.user_follows
                (follower_id, following_id)
            VALUES (%s::uuid, %s::uuid)
            ON CONFLICT (follower_id, following_id) DO NOTHING
            """,
            (requester, recipient),
        )

    return {
        "status": "ACCEPTED",
        "follower_id": requester,
        "following_id": recipient,
        "accepted_now": accepted_now,
        "aliases_reconciled": aliases_reconciled,
    }


def decline_follow_atomic(actor_id, requester_id):
    """Decline an incoming request without removing accepted follows."""
    with relationship_transaction(actor_id, requester_id) as (
        cur, recipient, requester
    ):
        requester_aliases = get_aliases(cur, requester)
        recipient_aliases = get_aliases(cur, recipient)

        cur.execute(
            """
            DELETE FROM public.user_relationships
            WHERE follower_id = ANY(%s::uuid[])
              AND following_id = ANY(%s::uuid[])
              AND status = 'PENDING'
            """,
            (requester_aliases, recipient_aliases),
        )

    return {
        "status": "DECLINED",
        "follower_id": requester,
        "following_id": recipient,
    }


def remove_follower_atomic(actor_id, follower_id):
    """Remove the specified user's incoming relationship."""
    with relationship_transaction(actor_id, follower_id) as (
        cur, recipient, follower
    ):
        follower_aliases = get_aliases(cur, follower)
        recipient_aliases = get_aliases(cur, recipient)

        _delete_follow_direction(
            cur, follower_aliases, recipient_aliases
        )

    return {
        "follower_id": follower,
        "following_id": recipient,
    }


def block_atomic(actor_id, target_id):
    """Block a user and remove all follows in both directions atomically."""
    with relationship_transaction(actor_id, target_id) as (
        cur, actor, target
    ):
        actor_aliases = get_aliases(cur, actor)
        target_aliases = get_aliases(cur, target)

        cur.execute(
            """
            INSERT INTO public.user_blocks
                (blocker_user_id, blocked_user_id)
            VALUES (%s::uuid, %s::uuid)
            ON CONFLICT DO NOTHING
            """,
            (actor, target),
        )

        _delete_follow_direction(
            cur, actor_aliases, target_aliases
        )
        _delete_follow_direction(
            cur, target_aliases, actor_aliases
        )

    return {"user_id": target, "active": True}


def unblock_atomic(actor_id, target_id):
    """Remove only the caller's directional block."""
    with relationship_transaction(actor_id, target_id) as (
        cur, actor, target
    ):
        cur.execute(
            """
            DELETE FROM public.user_blocks
            WHERE blocker_user_id = %s::uuid
              AND blocked_user_id = %s::uuid
            """,
            (actor, target),
        )

    return {"user_id": target, "active": False}
