"""Core moderation repository — parameterized SQL against v5 tables.

Follows the established pattern from ``repositories/snapshots.py``:
- Direct psycopg2 via ``_get_connection()`` from ``repositories/profiles``
- ``RealDictCursor`` for dict rows
- Parameterized queries only — never interpolate user input
- Connections closed in ``finally`` blocks

**Important**: v5 tables are NOT yet installed.  All methods will raise
``psycopg2.errors.UndefinedTable`` (or similar) until the DDL is applied.
Service and router layers must handle this gracefully in tests via mocks.

Only methods required by the three shared services (policy, access, media)
are implemented here.  Additional repository methods for router handlers
will be added in Phase 1B.
"""

from __future__ import annotations

import logging
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional, Tuple

from psycopg2.extras import RealDictCursor

from repositories.profiles import _get_connection

logger = logging.getLogger("healthtribe.moderation.repository")


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

def _serialize_row(row: dict) -> dict:
    """Normalize psycopg2 dict row for JSON serialization."""
    from datetime import date
    from decimal import Decimal
    from uuid import UUID as _UUID

    result = {}
    for key, value in row.items():
        if isinstance(value, _UUID):
            result[key] = str(value)
        elif isinstance(value, (datetime, date)):
            result[key] = value.isoformat()
        elif isinstance(value, Decimal):
            result[key] = str(value)
        else:
            result[key] = value
    return result


# ---------------------------------------------------------------------------
# Block / Mute queries (used by ModerationAccessService)
# ---------------------------------------------------------------------------

def check_block_exists(user_a: str, user_b: str) -> bool:
    """Check whether a block exists in EITHER direction between two users.

    Returns ``True`` if user_a blocked user_b OR user_b blocked user_a.
    Fails closed: database errors raise rather than returning False.
    """
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT 1 FROM public.user_blocks
                WHERE (blocker_user_id = %s::uuid AND blocked_user_id = %s::uuid)
                   OR (blocker_user_id = %s::uuid AND blocked_user_id = %s::uuid)
                LIMIT 1
                """,
                (user_a, user_b, user_b, user_a),
            )
            return cur.fetchone() is not None
    finally:
        conn.close()



def get_blocked_candidate_ids(
    viewer_id: str,
    candidate_ids: list[str],
) -> set[str]:
    """Find candidates blocked in either direction relative to viewer.

    Inputs must already be canonical user IDs. This is an authoritative
    PostgreSQL lookup; errors propagate to the caller.
    """
    candidates = sorted({str(uid) for uid in candidate_ids if uid})
    candidates = [uid for uid in candidates if uid != str(viewer_id)]
    if not candidates:
        return set()

    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT blocker_user_id::text, blocked_user_id::text
                FROM public.user_blocks
                WHERE (
                    blocker_user_id = %s::uuid
                    AND blocked_user_id = ANY(%s::uuid[])
                )
                OR (
                    blocked_user_id = %s::uuid
                    AND blocker_user_id = ANY(%s::uuid[])
                )
                """,
                (viewer_id, candidates, viewer_id, candidates),
            )
            blocked = set()
            for blocker, blocked_user in cur.fetchall():
                candidate = (
                    blocked_user if blocker == str(viewer_id)
                    else blocker
                )
                blocked.add(candidate)
            return blocked
    finally:
        conn.close()


def check_block_directional(blocker_id: str, blocked_id: str) -> bool:
    """Check whether ``blocker_id`` has blocked ``blocked_id`` (one direction)."""
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT 1 FROM public.user_blocks
                WHERE blocker_user_id = %s::uuid
                  AND blocked_user_id = %s::uuid
                LIMIT 1
                """,
                (blocker_id, blocked_id),
            )
            return cur.fetchone() is not None
    finally:
        conn.close()


def list_blocks(user_id: str, *, limit: int = 50, offset: int = 0) -> List[dict]:
    """Return the caller's block list (outbound only)."""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT b.blocked_user_id, b.created_at,
                       p.full_name, p.avatar_url
                FROM public.user_blocks b
                LEFT JOIN public.profiles p ON p.id = b.blocked_user_id
                WHERE b.blocker_user_id = %s::uuid
                ORDER BY b.created_at DESC
                LIMIT %s OFFSET %s
                """,
                (user_id, limit, offset),
            )
            return [_serialize_row(dict(r)) for r in cur.fetchall()]
    finally:
        conn.close()


def get_muted_candidate_ids(viewer_id: str, candidate_ids: list[str]) -> set[str]:
    """Directional DB-authoritative mute check for one feed page, not N+1."""
    ids = sorted({str(value) for value in candidate_ids if value})
    ids = [value for value in ids if value != str(viewer_id)]
    if not ids:
        return set()
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """SELECT muted_user_id::text FROM public.user_mutes
                   WHERE muter_user_id=%s::uuid
                     AND muted_user_id=ANY(%s::uuid[])""",
                (viewer_id, ids),
            )
            return {row[0] for row in cur.fetchall()}
    finally:
        conn.close()


def check_mute_exists(muter_id: str, muted_id: str) -> bool:
    """Check whether ``muter_id`` has muted ``muted_id`` (directional)."""
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT 1 FROM public.user_mutes
                WHERE muter_user_id = %s::uuid
                  AND muted_user_id = %s::uuid
                LIMIT 1
                """,
                (muter_id, muted_id),
            )
            return cur.fetchone() is not None
    finally:
        conn.close()


def list_mutes(user_id: str, *, limit: int = 50, offset: int = 0) -> List[dict]:
    """Return the caller's mute list (outbound only)."""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT m.muted_user_id, m.created_at,
                       p.full_name, p.avatar_url
                FROM public.user_mutes m
                LEFT JOIN public.profiles p ON p.id = m.muted_user_id
                WHERE m.muter_user_id = %s::uuid
                ORDER BY m.created_at DESC
                LIMIT %s OFFSET %s
                """,
                (user_id, limit, offset),
            )
            return [_serialize_row(dict(r)) for r in cur.fetchall()]
    finally:
        conn.close()


# ---------------------------------------------------------------------------
# Content state queries (used by ModerationAccessService)
# ---------------------------------------------------------------------------

def get_content_state(
    target_type: str,
    target_id: str,
) -> Optional[dict]:
    """Return the current moderation content state row, or None.

    Absence of a row means no moderation action has been taken — it does
    NOT mean the content is publicly entitled.
    """
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT id, target_type, target_id, owner_user_id,
                       state, reason_code, changed_at, version
                FROM public.moderation_content_state
                WHERE target_type = %s AND target_id = %s::uuid
                """,
                (target_type, target_id),
            )
            row = cur.fetchone()
            return _serialize_row(dict(row)) if row else None
    finally:
        conn.close()


def get_hidden_content_ids_for_owner(
    owner_user_id: str,
    target_type: Optional[str] = None,
) -> List[str]:
    """Return target_ids of content that is SOFT_HIDDEN or BLOCKED for an owner."""
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            if target_type:
                cur.execute(
                    """
                    SELECT target_id FROM public.moderation_content_state
                    WHERE owner_user_id = %s::uuid
                      AND target_type = %s
                      AND state IN ('SOFT_HIDDEN', 'BLOCKED')
                    """,
                    (owner_user_id, target_type),
                )
            else:
                cur.execute(
                    """
                    SELECT target_id FROM public.moderation_content_state
                    WHERE owner_user_id = %s::uuid
                      AND state IN ('SOFT_HIDDEN', 'BLOCKED')
                    """,
                    (owner_user_id,),
                )
            return [str(row[0]) for row in cur.fetchall()]
    finally:
        conn.close()


# ---------------------------------------------------------------------------
# Restriction queries (used by ModerationPolicyService)
# ---------------------------------------------------------------------------

def get_active_restrictions(user_id: str) -> List[dict]:
    """Return all ACTIVE restrictions for a user, evaluated at DB time.

    Expired rows (``expires_at <= now()``) with ``status='ACTIVE'`` are
    still returned — the caller interprets expiry semantically.  The
    authoritative filter is::

        status = 'ACTIVE' AND (expires_at IS NULL OR expires_at > now())
    """
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT id, user_id, restriction_type, status,
                       source_rule, reason_code, starts_at, expires_at,
                       case_id, strike_id, created_at
                FROM public.moderation_restrictions
                WHERE user_id = %s::uuid
                  AND status = 'ACTIVE'
                  AND starts_at <= now()
                  AND (expires_at IS NULL OR expires_at > now())
                ORDER BY starts_at DESC
                """,
                (user_id,),
            )
            return [_serialize_row(dict(r)) for r in cur.fetchall()]
    finally:
        conn.close()


def get_active_restriction_types(user_id: str) -> set[str]:
    """Return the set of active restriction type strings for a user."""
    restrictions = get_active_restrictions(user_id)
    return {r["restriction_type"] for r in restrictions}


# ---------------------------------------------------------------------------
# Strike queries (used by ModerationPolicyService)
# ---------------------------------------------------------------------------

def get_active_strikes_count(user_id: str) -> int:
    """Count active, non-expired strikes for a user."""
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT count(*) FROM public.moderation_strikes
                WHERE user_id = %s::uuid
                  AND status = 'ACTIVE'
                  AND expires_at > now()
                """,
                (user_id,),
            )
            row = cur.fetchone()
            return int(row[0]) if row else 0
    finally:
        conn.close()


# ---------------------------------------------------------------------------
# Tribe access queries (used by ModerationAccessService)
# ---------------------------------------------------------------------------

def get_tribe_access_policy(tribe_id: str) -> Optional[dict]:
    """Return the explicit tribe_access_policy row, or None.

    When None, the service must fall back to ``tribes.privacy``.
    """
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT tribe_id, discovery_visibility, content_visibility,
                       join_policy, posting_policy, comment_policy,
                       media_visibility, status, updated_by,
                       created_at, updated_at
                FROM public.tribe_access_policy
                WHERE tribe_id = %s::uuid
                """,
                (tribe_id,),
            )
            row = cur.fetchone()
            return _serialize_row(dict(row)) if row else None
    finally:
        conn.close()


def get_tribe_privacy(tribe_id: str) -> Optional[str]:
    """Return the legacy ``tribes.privacy`` value (PUBLIC/PRIVATE/INVITE_ONLY)."""
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT privacy FROM public.tribes WHERE id = %s::uuid",
                (tribe_id,),
            )
            row = cur.fetchone()
            return str(row[0]) if row else None
    finally:
        conn.close()


def get_tribe_membership(tribe_id: str, user_id: str) -> Optional[dict]:
    """Return the tribe_members row for a user, or None."""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT user_id, tribe_id, role, status
                FROM public.tribe_members
                WHERE tribe_id = %s::uuid AND user_id = %s::uuid
                """,
                (tribe_id, user_id),
            )
            row = cur.fetchone()
            return _serialize_row(dict(row)) if row else None
    finally:
        conn.close()


def get_active_tribe_sanctions(
    tribe_id: str,
    user_id: str,
) -> List[dict]:
    """Return active, non-expired sanctions for a user in a tribe."""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT id, tribe_id, user_id, action, status,
                       effective_at, expires_at, reason, actor_user_id
                FROM public.tribe_member_moderation
                WHERE tribe_id = %s::uuid
                  AND user_id = %s::uuid
                  AND status = 'ACTIVE'
                  AND (expires_at IS NULL OR expires_at > now())
                ORDER BY effective_at DESC
                """,
                (tribe_id, user_id),
            )
            return [_serialize_row(dict(r)) for r in cur.fetchall()]
    finally:
        conn.close()


# ---------------------------------------------------------------------------
# Content ownership resolution (used by ModerationAccessService / MediaService)
# ---------------------------------------------------------------------------

def get_snapshot_owner_and_scope(
    snapshot_id: str,
) -> Optional[Tuple[str, str, Optional[str]]]:
    """Return (author_id, target_scope, target_id) for a snapshot.

    Returns None if the snapshot does not exist.
    """
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT author_id, target, target_id
                FROM public.snapshots
                WHERE id = %s::uuid
                """,
                (snapshot_id,),
            )
            row = cur.fetchone()
            if row is None:
                return None
            return (str(row[0]), str(row[1]), str(row[2]) if row[2] else None)
    finally:
        conn.close()


def get_story_owner(story_id: str) -> Optional[str]:
    """Return the canonical owner user_id for a story, or None."""
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT user_id FROM public.stories
                WHERE id = %s::uuid AND deleted_at IS NULL
                """,
                (story_id,),
            )
            row = cur.fetchone()
            return str(row[0]) if row else None
    finally:
        conn.close()


def get_board_post_owner(post_id: str) -> Optional[str]:
    """Return the owner user_id for a board post, or None."""
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT user_id FROM public.board_posts WHERE id = %s::uuid",
                (post_id,),
            )
            row = cur.fetchone()
            return str(row[0]) if row else None
    finally:
        conn.close()


# ---------------------------------------------------------------------------
# Upload intent queries (used by ModerationMediaService)
# ---------------------------------------------------------------------------

def get_attached_story_for_object(bucket_name: str, object_key: str) -> Optional[str]:
    """Resolve exactly one valid attachment with canonical Story ownership.

    Reject collision/ambiguity across new intents and verified legacy rows.
    Story-level audience, privacy, moderation and media-reference checks must
    be performed by the caller before issuing a signed GET URL.
    """
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute("""
                WITH candidates AS (
                    SELECT i.attached_target_id AS story_id
                    FROM public.moderation_media_upload_intents i
                    JOIN public.stories s ON s.id = i.attached_target_id
                      AND (
                          s.user_id = i.uploader_user_id
                          OR EXISTS (
                              SELECT 1 FROM public.user_identity_links uil
                              WHERE uil.auth_user_id = s.user_id
                                AND uil.canonical_user_id = i.uploader_user_id
                                AND uil.is_active = TRUE
                          )
                      )
                    WHERE i.bucket_name = %s AND i.object_key = %s
                      AND i.purpose = 'STORY' AND i.status = 'ATTACHED'
                      AND i.attached_target_type = 'STORY'
                      AND s.deleted_at IS NULL
                    UNION ALL
                    SELECT l.story_id
                    FROM public.moderation_legacy_media_attachments l
                    JOIN public.stories s ON s.id = l.story_id
                      AND (
                          s.user_id = l.owner_user_id
                          OR EXISTS (
                              SELECT 1 FROM public.user_identity_links uil
                              WHERE uil.auth_user_id = s.user_id
                                AND uil.canonical_user_id = l.owner_user_id
                                AND uil.is_active = TRUE
                          )
                      )
                    WHERE l.bucket_name = %s AND l.object_key = %s
                      AND l.object_verified_at IS NOT NULL
                      AND l.owner_verified_at IS NOT NULL
                      AND l.purged_at IS NULL
                      AND s.deleted_at IS NULL
                )
                SELECT story_id FROM candidates
                WHERE (SELECT COUNT(*) FROM candidates) = 1 LIMIT 1
            """, (bucket_name, object_key, bucket_name, object_key))
            row = cur.fetchone()
            return str(row[0]) if row and row[0] else None
    finally:
        conn.close()


def get_upload_intent_by_key(
    bucket_name: str,
    object_key: str,
) -> Optional[dict]:
    """Look up an upload intent by its S3 coordinates."""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT id, uploader_user_id, bucket_name, object_key,
                       purpose, destination_type, destination_id,
                       status, content_type, expected_byte_size,
                       issued_at, expires_at, uploaded_at,
                       attached_target_type, attached_target_id
                FROM public.moderation_media_upload_intents
                WHERE bucket_name = %s AND object_key = %s
                """,
                (bucket_name, object_key),
            )
            row = cur.fetchone()
            return _serialize_row(dict(row)) if row else None
    finally:
        conn.close()


# ---------------------------------------------------------------------------
# Report threshold queries (used by ModerationPolicyService)
# ---------------------------------------------------------------------------

def count_distinct_reporters_for_target(
    target_type: str,
    target_id: str,
) -> int:
    """Count distinct canonical reporters for one content target."""
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT count(DISTINCT reporter_user_id)
                FROM public.moderation_reports
                WHERE target_type = %s AND target_id = %s::uuid
                """,
                (target_type, target_id),
            )
            row = cur.fetchone()
            return int(row[0]) if row else 0
    finally:
        conn.close()


def count_distinct_reported_posts_for_user(
    user_id: str,
    window_hours: int = 24,
) -> int:
    """Count distinct content items reported against a user in a rolling window."""
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT count(DISTINCT (target_type, target_id))
                FROM public.moderation_reports
                WHERE subject_user_id = %s::uuid
                  AND target_type IN ('STORY', 'TRIBE_POST', 'BOARD_POST', 'SNAPSHOT')
                  AND status IN ('OPEN', 'UNDER_REVIEW', 'CONFIRMED')
                  AND (
                        target_type <> 'SNAPSHOT'
                        OR EXISTS (
                            SELECT 1 FROM public.snapshots AS s
                            WHERE s.id = moderation_reports.target_id
                              AND s.author_id = moderation_reports.subject_user_id
                              AND s.target IN ('COMMUNITY', 'TRIBE')
                        )
                      )
                  AND submitted_at > now() - make_interval(hours => %s)
                """,
                (user_id, window_hours),
            )
            row = cur.fetchone()
            return int(row[0]) if row else 0
    finally:
        conn.close()


def check_rule_firing_exists(decision_key: str) -> bool:
    """Check whether a rule firing with this decision_key already exists."""
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT 1 FROM public.moderation_rule_firings
                WHERE decision_key = %s
                LIMIT 1
                """,
                (decision_key,),
            )
            return cur.fetchone() is not None
    finally:
        conn.close()


def get_user_moderation_state(user_id: str) -> Optional[dict]:
    """Return the moderation_user_state row, or None."""
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT user_id, first_warning_delivered_at,
                       last_30_day_restriction_ended_at,
                       probation_expires_at, last_review_at, updated_at
                FROM public.moderation_user_state
                WHERE user_id = %s::uuid
                """,
                (user_id,),
            )
            row = cur.fetchone()
            return _serialize_row(dict(row)) if row else None
    finally:
        conn.close()


def get_attached_board_post_for_object(bucket_name: str, object_key: str) -> Optional[str]:
    """Return only a BOARD_POST that an ATTACHED intent binds to this exact S3 key."""
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute("""
                SELECT attached_target_id
                FROM public.moderation_media_upload_intents
                WHERE bucket_name = %s AND object_key = %s
                  AND purpose = 'BOARD_POST' AND status = 'ATTACHED'
                  AND attached_target_type = 'BOARD_POST'
                  AND attached_target_id IS NOT NULL
                LIMIT 1
            """, (bucket_name, object_key))
            row = cur.fetchone()
            return str(row[0]) if row else None
    finally:
        conn.close()


def _viewer_is_connected_to_owner(cur, canonical_viewer_id: str, canonical_owner_id: str) -> bool:
    if canonical_viewer_id == canonical_owner_id:
        return True
    cur.execute(
        """
        WITH viewer_ids AS (
            SELECT %s::uuid AS id UNION
            SELECT auth_user_id FROM public.user_identity_links WHERE canonical_user_id = %s::uuid
        ),
        owner_ids AS (
            SELECT %s::uuid AS id UNION
            SELECT auth_user_id FROM public.user_identity_links WHERE canonical_user_id = %s::uuid
        )
        SELECT (
            EXISTS (
                SELECT 1 FROM public.user_relationships
                WHERE status = 'ACCEPTED'
                  AND follower_id IN (SELECT id FROM viewer_ids)
                  AND following_id IN (SELECT id FROM owner_ids)
            )
            OR EXISTS (
                SELECT 1 FROM public.user_follows
                WHERE follower_id IN (SELECT id FROM viewer_ids)
                  AND following_id IN (SELECT id FROM owner_ids)
            )
            OR EXISTS (
                SELECT 1 FROM public.buddies
                WHERE status = 'ACCEPTED'
                  AND (
                      (user_id IN (SELECT id FROM viewer_ids) AND buddy_id IN (SELECT id FROM owner_ids))
                      OR (buddy_id IN (SELECT id FROM viewer_ids) AND user_id IN (SELECT id FROM owner_ids))
                  )
            )
        ) AS connected
        """,
        (canonical_viewer_id, canonical_viewer_id, canonical_owner_id, canonical_owner_id),
    )
    row = cur.fetchone()
    return bool(row and row["connected"])


def authorize_board_asset(bucket_name: str, object_key: str, canonical_viewer_id: str) -> bool:
    """Purpose-aware authorization for Board post and background private assets."""
    from uuid import UUID
    from integrations.storage import extract_object_path
    from services.moderation_access import ModerationAccessService

    clean_key = (object_key or "").strip().lstrip("/")
    if not clean_key or ".." in clean_key or "\\" in clean_key:
        return False

    parts = clean_key.split("/", 2)
    if len(parts) != 3 or parts[0] not in ("backgrounds", "posts") or not parts[2]:
        return False
    purpose_dir, owner_seg = parts[0], parts[1]
    try:
        owner_uuid = str(UUID(owner_seg))
    except ValueError:
        return False

    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """
                SELECT COALESCE(
                    (SELECT canonical_user_id::text FROM public.user_identity_links
                     WHERE auth_user_id = %s::uuid AND is_active = TRUE LIMIT 1),
                    %s
                ) AS canonical_owner_id
                """,
                (owner_uuid, owner_uuid),
            )
            canonical_owner_id = cur.fetchone()["canonical_owner_id"]

            cur.execute(
                """
                SELECT p.id::text AS id, p.is_private, p.is_deleted, p.is_deactivated,
                       COALESCE(al.status::text, 'active') AS lifecycle_status,
                       EXISTS (
                           SELECT 1 FROM public.user_identity_links l
                           WHERE l.canonical_user_id = p.id AND l.is_active = TRUE
                       ) AS has_active_link,
                       EXISTS (
                           SELECT 1 FROM public.moderation_content_state mcs
                           WHERE mcs.target_id = p.id
                             AND mcs.target_type IN ('USER_PROFILE', 'USER')
                             AND mcs.state IN ('SOFT_HIDDEN', 'BLOCKED')
                       ) AS profile_hidden,
                       EXISTS (
                           SELECT 1 FROM public.moderation_restrictions mr
                           WHERE mr.user_id = p.id
                             AND mr.status = 'ACTIVE'
                             AND mr.starts_at <= NOW()
                             AND (mr.expires_at IS NULL OR mr.expires_at > NOW())
                             AND mr.restriction_type IN ('SOCIAL_DISABLED', 'PROVISIONAL_SOCIAL_SUSPENSION')
                       ) AS owner_restricted
                FROM public.profiles p
                LEFT JOIN public.account_lifecycle al ON al.user_id = p.id
                WHERE p.id = %s::uuid
                LIMIT 1
                """,
                (canonical_owner_id,),
            )
            owner_row = cur.fetchone()
            if (
                not owner_row
                or owner_row["is_deleted"]
                or owner_row["is_deactivated"]
                or owner_row["lifecycle_status"] != "active"
                or not owner_row["has_active_link"]
                or owner_row["profile_hidden"]
                or owner_row["owner_restricted"]
            ):
                return False

            if owner_row["is_private"] and not _viewer_is_connected_to_owner(
                cur, canonical_viewer_id, canonical_owner_id
            ):
                return False

            access = ModerationAccessService()
            if access.check_user_block(canonical_viewer_id, canonical_owner_id):
                return False

            if purpose_dir == "backgrounds":
                cur.execute(
                    """
                    SELECT bc.header_bg_image_url
                    FROM public.board_configs bc
                    WHERE bc.user_id IN (
                        SELECT %s::uuid UNION
                        SELECT auth_user_id FROM public.user_identity_links WHERE canonical_user_id = %s::uuid
                    )
                      AND bc.header_bg_image_url IS NOT NULL
                    """,
                    (canonical_owner_id, canonical_owner_id),
                )
                return any(
                    extract_object_path(str(r["header_bg_image_url"]), bucket_name) == clean_key
                    for r in cur.fetchall()
                )

            # purpose_dir == "posts"
            content_id = get_attached_board_post_for_object(bucket_name, clean_key)
            if content_id is None:
                cur.execute(
                    """
                    SELECT bp.id::text AS id, bp.image_url
                    FROM public.board_posts bp
                    WHERE bp.user_id IN (
                        SELECT %s::uuid UNION
                        SELECT auth_user_id FROM public.user_identity_links WHERE canonical_user_id = %s::uuid
                    )
                      AND bp.image_url IS NOT NULL
                    """,
                    (canonical_owner_id, canonical_owner_id),
                )
                matches = [
                    r["id"]
                    for r in cur.fetchall()
                    if extract_object_path(str(r["image_url"]), bucket_name) == clean_key
                ]
                if len(matches) != 1:
                    return False
                content_id = matches[0]

            return access.can_view_content(canonical_viewer_id, "BOARD_POST", content_id)
    finally:
        conn.close()


def attach_verified_media(*, bucket_name: str, object_key: str, uploader_user_id: str,
                          expected_purpose: str, target_type: str, target_id: str,
                          s3_content_type: str, s3_byte_size: int) -> bool:
    """CAS attachment: only an uploaded, unexpired, same-owner intent can attach once.

    A caller MUST verify object HEAD before this operation and ensure its target
    belongs to the authenticated canonical uploader in the same publish workflow.
    This helper alone does not authorize target ownership.
    """
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute("""
                UPDATE public.moderation_media_upload_intents
                SET status = 'ATTACHED', attached_target_type = %s,
                    attached_target_id = %s::uuid, attached_at = now()
                WHERE bucket_name = %s AND object_key = %s
                  AND uploader_user_id = %s::uuid AND purpose = %s
                  AND status = 'UPLOADED' AND expires_at > now()
                  AND (content_type IS NULL OR content_type = %s)
                  AND (expected_byte_size IS NULL OR expected_byte_size = %s)
                  AND attached_target_type IS NULL AND attached_target_id IS NULL
                RETURNING id
            """, (target_type, target_id, bucket_name, object_key,
                  uploader_user_id, expected_purpose, s3_content_type, s3_byte_size))
            ok = cur.fetchone() is not None
        if ok:
            conn.commit()
        else:
            conn.rollback()
        return ok
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


# Stage 1D.5: optional presigned PUT upload-intent issuance.
def issue_presigned_media_intent(*, uploader_user_id: str, bucket_name: str,
                                 object_key: str, purpose: str,
                                 content_type: str = "image/jpeg", ttl_seconds: int = 300,
                                 expected_byte_size: Optional[int] = None,
                                 request_id: Optional[str] = None) -> str:
    """Persist ISSUED intent before returning a signed upload URL."""
    allowed = {"image/jpeg", "image/png", "image/webp", "image/gif"}
    if purpose == "STORY":
        allowed |= {"video/mp4", "video/quicktime", "video/webm"}
    if purpose not in {"BOARD_POST", "SNAPSHOT", "STORY"} or content_type not in allowed:
        raise ValueError("Unsupported upload intent purpose or MIME")
    if not (60 <= ttl_seconds <= 900):
        raise ValueError("Invalid upload TTL")
    if expected_byte_size is not None and expected_byte_size <= 0:
        raise ValueError("Invalid expected upload size")
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute("""
                INSERT INTO public.moderation_media_upload_intents
                    (uploader_user_id, request_id, bucket_name, object_key, purpose,
                     status, content_type, expected_byte_size, expires_at)
                VALUES (%s::uuid, %s::uuid, %s, %s, %s, 'ISSUED', %s, %s,
                        now() + (%s * interval '1 second'))
                ON CONFLICT (uploader_user_id, request_id) WHERE request_id IS NOT NULL
                DO UPDATE SET id = public.moderation_media_upload_intents.id
                WHERE public.moderation_media_upload_intents.bucket_name = EXCLUDED.bucket_name
                  AND public.moderation_media_upload_intents.object_key = EXCLUDED.object_key
                  AND public.moderation_media_upload_intents.purpose = EXCLUDED.purpose
                  AND public.moderation_media_upload_intents.content_type = EXCLUDED.content_type
                  AND public.moderation_media_upload_intents.expected_byte_size IS NOT DISTINCT FROM EXCLUDED.expected_byte_size
                RETURNING id
            """, (uploader_user_id, request_id, bucket_name, object_key, purpose,
                  content_type, expected_byte_size, ttl_seconds))
            row = cur.fetchone()
            if not row:
                raise ValueError('Upload request ID conflicts with an existing intent')
            intent_id = str(row[0])
        conn.commit()
        return intent_id
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


def revoke_presigned_media_intent(intent_id: str, uploader_user_id: str) -> bool:
    """Revoke a newly issued intent when URL signing fails."""
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute("""
                UPDATE public.moderation_media_upload_intents
                SET status = 'REVOKED', revoked_at = now()
                WHERE id = %s::uuid AND uploader_user_id = %s::uuid
                  AND status = 'ISSUED' RETURNING id
            """, (intent_id, uploader_user_id))
            updated = cur.fetchone() is not None
        conn.commit()
        return updated
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


# Stage 1D.5B — database-local, compare-and-set upload confirmation.
def mark_presigned_media_uploaded(*, bucket_name: str, object_key: str,
                                 uploader_user_id: str, expected_purpose: str,
                                 s3_content_type: str, s3_byte_size: int) -> bool:
    """Advance an ISSUED, unexpired upload after a successful S3 HEAD.

    This does not create content or attach media. The caller must validate
    the S3 object first, and never trust client-reported metadata.
    """
    if s3_byte_size <= 0:
        raise ValueError("Upload object must not be empty")
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute("""
                UPDATE public.moderation_media_upload_intents
                   SET status = 'UPLOADED', uploaded_at = now()
                 WHERE bucket_name = %s AND object_key = %s
                   AND uploader_user_id = %s::uuid AND purpose = %s
                   AND status = 'ISSUED' AND expires_at > now()
                   AND content_type = %s
                   AND (expected_byte_size IS NULL OR expected_byte_size = %s)
                   AND attached_target_id IS NULL AND attached_target_type IS NULL
                RETURNING id
            """, (bucket_name, object_key, uploader_user_id, expected_purpose,
                  s3_content_type, s3_byte_size))
            updated = cur.fetchone() is not None
        if updated:
            conn.commit()
        else:
            conn.rollback()
        return updated
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()
