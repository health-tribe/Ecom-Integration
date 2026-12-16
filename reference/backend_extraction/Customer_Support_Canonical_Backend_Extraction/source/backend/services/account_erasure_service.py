from __future__ import annotations
import json
import os
import re
from uuid import UUID
import boto3

from botocore.exceptions import ClientError
import logging
from dataclasses import dataclass
from typing import Iterable

from psycopg2.extras import RealDictCursor

from canonical_identity import get_linked_user_ids, resolve_canonical_user_id
from integrations.storage import (
    delete_object,
    extract_object_path,
    list_objects,
    private_asset_api_url,
    private_document_api_url,
    public_media_api_url,
    storage_key,
)
from repositories.profiles import _get_connection


logger = logging.getLogger("healthtribe.account_erasure")


DELETE = "DELETE"
ANONYMIZE = "ANONYMIZE"
RETAIN = "RETAIN"
RETAIN_IF_HOLD = "RETAIN_IF_HOLD"
IGNORE = "IGNORE"


@dataclass(frozen=True)
class ErasureTarget:
    domain: str
    table: str
    columns: tuple[str, ...]
    action: str
    identity_type: str = "uuid"
    anonymize_values: tuple[tuple[str, object], ...] = ()


ERASURE_TARGETS: tuple[ErasureTarget, ...] = (
    # Profile - real erasure must process this last
    ErasureTarget(
        "profile",
        "profiles",
        ("id",),
        DELETE,
    ),

    # Auth
    ErasureTarget(
        "auth",
        "auth_identities",
        ("user_id",),
        DELETE,
    ),
    ErasureTarget(
        "auth",
        "user_identity_links",
        ("auth_user_id", "canonical_user_id"),
        DELETE,
    ),
    ErasureTarget(
        "auth",
        "password_reset_otps",
        ("user_id",),
        DELETE,
    ),
    ErasureTarget(
        "auth",
        "ap_push_tokens",
        ("user_id",),
        DELETE,
    ),
    ErasureTarget(
        "auth",
        "user_roles",
        ("user_id",),
        DELETE,
    ),

    # Nutrition
    ErasureTarget("nutrition", "nutrition_diary", ("user_id",), DELETE),
    ErasureTarget("nutrition", "nutrition_goals", ("user_id",), DELETE),
    ErasureTarget("nutrition", "food_recommendations", ("user_id",), DELETE),

    # Fitness
    ErasureTarget("fitness", "user_daily_steps", ("user_id",), DELETE),
    ErasureTarget("fitness", "tf_user_favorites", ("user_id",), DELETE),
    ErasureTarget("fitness", "tf_workout_plans", ("user_id",), DELETE),
    ErasureTarget("fitness", "workout_sessions", ("user_id",), DELETE),
    ErasureTarget("fitness", "user_progress", ("user_id",), DELETE),

    # Health
    ErasureTarget("health", "disease_profiles", ("user_id",), DELETE),
    ErasureTarget("health", "health_insights", ("user_id",), DELETE),
    ErasureTarget("health", "user_vitals", ("user_id",), DELETE),
    ErasureTarget("health", "vital_sharing", ("user_id", "expert_id"), DELETE),
    ErasureTarget(
        "health",
        "expert_data_permissions",
        ("expert_id",),
        DELETE,
    ),
    ErasureTarget(
        "health",
        "health_comments",
        ("user_id", "expert_id", "author_id"),
        DELETE,
    ),

    # Retained clinical records
    ErasureTarget(
        "health",
        "appointments",
        ("user_id", "expert_id"),
        RETAIN,
    ),
    ErasureTarget(
        "health",
        "appointment_remarks",
        ("expert_id",),
        RETAIN,
    ),

    # Documents
    ErasureTarget("documents", "user_documents", ("user_id",), DELETE),
    ErasureTarget(
        "documents",
        "document_sharing",
        ("expert_id",),
        DELETE,
    ),

    # Private AI/session data
    ErasureTarget("sessions", "ai_chat_messages", ("user_id",), DELETE),
    ErasureTarget("sessions", "ai_conversations", ("user_id",), DELETE),
    ErasureTarget("sessions", "ai_inferences", ("user_id",), DELETE),
    ErasureTarget("sessions", "chat_history", ("user_id",), DELETE),
    ErasureTarget("sessions", "pb_dialogs", ("user_id",), DELETE),
    ErasureTarget("sessions", "pb_game_state", ("user_id",), DELETE),
    ErasureTarget("sessions", "pb_grid_plots", ("user_id",), DELETE),
    ErasureTarget("sessions", "mm_user_history", ("user_id",), DELETE),

    # Notifications
    ErasureTarget("notifications", "notifications", ("user_id",), DELETE),
    ErasureTarget("notifications", "ap_notifications", ("user_id",), DELETE),

    # Social graph
    ErasureTarget("social_graph", "buddies", ("user_id",), DELETE),
    ErasureTarget(
        "social_graph",
        "user_relationships",
        ("follower_id", "following_id"),
        DELETE,
    ),
    ErasureTarget("social_graph", "tribe_members", ("user_id",), DELETE),
    ErasureTarget(
        "social_graph",
        "challenge_participants",
        ("user_id",),
        DELETE,
    ),
    ErasureTarget(
        "social_graph",
        "discovery_filter_items",
        ("profile_id",),
        DELETE,
    ),

    # Challenges/program participation
    ErasureTarget(
        "challenges",
        "ap_challenge_items",
        ("user_id",),
        DELETE,
    ),
    ErasureTarget(
        "programs",
        "program_enrollments",
        ("user_id",),
        DELETE,
    ),
    ErasureTarget(
        "programs",
        "program_expert_requests",
        ("user_id",),
        DELETE,
    ),
    ErasureTarget(
        "programs",
        "program_session_participants",
        ("user_id",),
        DELETE,
    ),
    ErasureTarget(
        "programs",
        "user_masterclass_access",
        ("user_id",),
        DELETE,
    ),

    # Board private configs/profiles
    ErasureTarget("board", "board_configs", ("user_id",), DELETE),
    ErasureTarget("board", "board_profiles", ("user_id",), DELETE),

    # Shared/social content
    ErasureTarget("stories", "stories", ("user_id",), DELETE),
    ErasureTarget(
        "stories",
        "story_comments",
        ("user_id",),
        ANONYMIZE,
    ),
    ErasureTarget("stories", "story_likes", ("user_id",), DELETE),
    ErasureTarget("stories", "story_fires", ("user_id",), DELETE),
    ErasureTarget("stories", "tribe_posts", ("user_id",), ANONYMIZE),
    ErasureTarget("stories", "board_posts", ("user_id",), ANONYMIZE),

    # Analytics/activity
    ErasureTarget("analytics", "user_events", ("user_id",), DELETE),
    ErasureTarget("analytics", "user_activity_log", ("user_id",), DELETE),

    # Support / business / operational records
    ErasureTarget(
        "support",
        "reviews",
        ("user_id",),
        ANONYMIZE,
        anonymize_values=(
            ("user_id", None),
            ("reviewer_name", "Deleted user"),
        ),
    ),

    ErasureTarget(
        "support",
        "bug_reports",
        ("user_id",),
        ANONYMIZE,
    ),

    ErasureTarget(
        "support",
        "consultation_requests",
        ("user_id",),
        ANONYMIZE,
        anonymize_values=(
            ("user_id", None),
            ("full_name", "Deleted user"),
            ("email", "deleted@invalid.local"),
            ("phone", None),
            ("message", None),
        ),
    ),

    ErasureTarget(
        "support",
        "leads",
        ("user_id",),
        ANONYMIZE,
        anonymize_values=(
            ("user_id", None),
            ("full_name", None),
            ("email", None),
            ("phone", None),
            ("survey_responses", None),
            ("key_findings", None),
            ("conversation_summary", None),
            ("lost_reason", None),
            ("what_would_convert", None),
        ),
    ),

    ErasureTarget(
        "support",
        "sharing_audit_log",
        ("user_id", "expert_id"),
        RETAIN,
    ),

    ErasureTarget(
        "support",
        "msg91_webhook_events",
        ("sender_id",),
        RETAIN,
        identity_type="text",
    ),

    ErasureTarget(
        "support",
        "certificates",
        ("user_id",),
        RETAIN,
    ),

    ErasureTarget(
        "support",
        "seller_registration_applications",
        ("applicant_user_id",),
        ANONYMIZE,
    ),

    # Shared/admin objects - preserve object, later disassociate creator
    ErasureTarget(
        "shared",
        "challenges",
        ("created_by",),
        ANONYMIZE,
        anonymize_values=(
            ("created_by", None),
        ),
    ),

    ErasureTarget(
        "shared",
        "challenges",
        ("withdrawn_by",),
        ANONYMIZE,
        anonymize_values=(
            ("withdrawn_by", None),
        ),
    ),

    ErasureTarget(
        "shared",
        "challenge_config_versions",
        ("created_by",),
        ANONYMIZE,
        anonymize_values=(
            ("created_by", None),
        ),
    ),

    ErasureTarget(
        "shared",
        "tribes",
        ("created_by",),
        ANONYMIZE,
        anonymize_values=(
            ("created_by", None),
        ),
    ),

    ErasureTarget(
        "shared",
        "discount_codes",
        ("user_id", "created_by"),
        ANONYMIZE,
    ),

    ErasureTarget(
        "shared",
        "registration_campaigns",
        ("created_by",),
        ANONYMIZE,
    ),

    ErasureTarget(
        "shared",
        "error_pages",
        ("created_by",),
        ANONYMIZE,
        anonymize_values=(
            ("created_by", None),
        ),
    ),

    ErasureTarget(
        "shared",
        "lead_notes",
        ("author_id",),
        ANONYMIZE,
    ),

    ErasureTarget(
        "shared",
        "snapshots",
        ("author_id",),
        ANONYMIZE,
    ),

    # Discovery filters & audit logs - preserve tabs/history, disassociate deleted actors
    ErasureTarget(
        "shared",
        "discovery_filters",
        ("created_by",),
        ANONYMIZE,
        anonymize_values=(
            ("created_by", None),
        ),
    ),

    ErasureTarget(
        "shared",
        "discovery_filters",
        ("updated_by",),
        ANONYMIZE,
        anonymize_values=(
            ("updated_by", None),
        ),
    ),

    ErasureTarget(
        "shared",
        "discovery_filters",
        ("deleted_by",),
        ANONYMIZE,
        anonymize_values=(
            ("deleted_by", None),
        ),
    ),

    ErasureTarget(
        "shared",
        "discovery_filter_items",
        ("added_by",),
        ANONYMIZE,
        anonymize_values=(
            ("added_by", None),
        ),
    ),

    ErasureTarget(
        "shared",
        "discovery_filter_audit_log",
        ("actor_user_id",),
        ANONYMIZE,
        anonymize_values=(
            ("actor_user_id", None),
        ),
    ),
)

def _canonical_user_id(user_id: str) -> str:
    return resolve_canonical_user_id(str(user_id).strip())


@dataclass(frozen=True)
class _MediaRefSpec:
    domain: str
    table: str
    owner_column: str
    media_column: str
    source_bucket: str
    is_private: bool
    is_array: bool = False
    required_prefix: str = ""


_MEDIA_ERASURE_SPECS: tuple[_MediaRefSpec, ...] = (
    _MediaRefSpec("profile", "profiles", "id", "avatar_url", "profile-images", False),
    _MediaRefSpec("nutrition", "nutrition_diary", "user_id", "image_url", "nutrition-images", True),
    _MediaRefSpec("sessions", "ai_inferences", "user_id", "image_url", "nutrition-images", True),
    _MediaRefSpec("documents", "user_documents", "user_id", "file_url", "documents", True),
    _MediaRefSpec("stories", "stories", "user_id", "image_urls", "story-assets", True, is_array=True),
    _MediaRefSpec("board", "board_configs", "user_id", "header_bg_image_url", "board-assets", True),
    _MediaRefSpec("fitness", "tf_workout_plans", "user_id", "hero_image_uri", "media", False, required_prefix="custom-plans/"),
)

_ORPHAN_SCAN_BUCKETS: tuple[tuple[str, bool], ...] = (
    ("profile-images", False),
    ("nutrition-images", True),
    ("documents", True),
    ("story-assets", True),
    ("board-assets", True),
)


def _iter_media_values(raw_value) -> list[str]:
    if not raw_value:
        return []
    if isinstance(raw_value, str):
        stripped = raw_value.strip()
        if stripped.startswith("["):
            try:
                parsed = json.loads(stripped)
                if isinstance(parsed, list):
                    return [str(item).strip() for item in parsed if item]
            except (TypeError, json.JSONDecodeError):
                pass
        return [stripped] if stripped else []
    if isinstance(raw_value, (list, tuple)):
        return [str(item).strip() for item in raw_value if item]
    return []


def _resolve_erasure_bucket_and_path(
    raw_ref: str,
    spec: _MediaRefSpec,
    linked_ids: list[str],
) -> tuple[str, str, bool] | None:
    if not raw_ref or "\\" in raw_ref:
        return None
    bucket = spec.source_bucket
    is_private = spec.is_private
    if spec.table == "stories" and (
        "/storage/v1/object/public/stories/" in raw_ref
        or "/api/v1/media/stories/" in raw_ref
        or raw_ref.lstrip("/").startswith("stories/")
    ):
        bucket = "stories"
        is_private = False

    if raw_ref.startswith(("http://", "https://")) and all(
        marker not in raw_ref
        for marker in ("/api/", "/storage/v1/object/")
    ):
        return None

    object_path = extract_object_path(raw_ref, bucket)
    if not object_path or "\\" in object_path or ".." in object_path.split("/"):
        return None

    if spec.required_prefix:
        if not any(object_path.startswith(f"{spec.required_prefix}{uid}/") for uid in linked_ids):
            return None
    elif bucket in {"profile-images", "nutrition-images", "story-assets"}:
        if not any(object_path.startswith(f"{uid}/") for uid in linked_ids):
            return None
    elif bucket == "documents":
        if not any(object_path.startswith(f"health-documents/{uid}/") for uid in linked_ids):
            return None
    return (bucket, object_path, is_private)


def _collect_domain_media_refs(
    cur,
    canonical_user_id: str,
    linked_ids: list[str],
    domain: str,
) -> int:
    if not _table_exists(cur, "media_erasure_outbox"):
        return 0
    enqueued = 0
    for spec in _MEDIA_ERASURE_SPECS:
        if spec.domain != domain or not _table_exists(cur, spec.table):
            continue
        cols = _existing_columns(cur, spec.table)
        if spec.owner_column not in cols or spec.media_column not in cols:
            continue
        cur.execute(
            f'SELECT "{spec.media_column}" AS media_val FROM public."{spec.table}" WHERE "{spec.owner_column}" = ANY(%s::uuid[])',
            (linked_ids,),
        )
        for row in cur.fetchall():
            for raw_ref in _iter_media_values(row.get("media_val")):
                resolved = _resolve_erasure_bucket_and_path(raw_ref, spec, linked_ids)
                if not resolved:
                    continue
                bucket, object_path, is_private = resolved
                cur.execute(
                    """
                    INSERT INTO public.media_erasure_outbox
                        (canonical_user_id, domain, source_bucket, object_path, is_private)
                    VALUES (%s::uuid, %s, %s, %s, %s)
                    ON CONFLICT (source_bucket, object_path) DO NOTHING
                    """,
                    (canonical_user_id, domain, bucket, object_path, is_private),
                )
                enqueued += cur.rowcount
    return enqueued


def _candidate_media_refs(source_bucket: str, object_path: str) -> list[str]:
    refs = {object_path, storage_key(source_bucket, object_path)}
    if source_bucket == "documents":
        refs.add(private_document_api_url(object_path))
    elif source_bucket in {"nutrition-images", "story-assets", "board-assets", "snapshots", "prescription-attachments"}:
        refs.add(private_asset_api_url(source_bucket, object_path))
    elif source_bucket in {"seller-documents", "commerce-media"}:
        pass
    else:
        refs.add(public_media_api_url(source_bucket, object_path))
    return [r for r in refs if r]


def _is_media_still_referenced(cur, source_bucket: str, object_path: str) -> bool:
    candidates = _candidate_media_refs(source_bucket, object_path)
    checks: list[tuple[str, str, bool]] = [
        ("profiles", "avatar_url", False),
        ("nutrition_diary", "image_url", False),
        ("ai_inferences", "image_url", False),
        ("user_documents", "file_url", False),
        ("stories", "image_urls", True),
        ("board_configs", "header_bg_image_url", False),
        ("board_posts", "media_urls", True),
        ("snapshots", "image_url", False),
        ("tf_workout_plans", "hero_image_uri", False),
        ("seller_registration_application_documents", "storage_object_path", False),
    ]
    for table, col, is_array in checks:
        if not _table_exists(cur, table) or col not in _existing_columns(cur, table):
            continue
        if is_array:
            cur.execute(
                f'SELECT "{col}" AS val FROM public."{table}" WHERE "{col}" IS NOT NULL',
            )
            for row in cur.fetchall():
                for ref in _iter_media_values(row.get("val")):
                    if extract_object_path(ref, source_bucket) == object_path:
                        return True
        else:
            cur.execute(
                f'SELECT 1 FROM public."{table}" WHERE "{col}" = ANY(%s) LIMIT 1',
                (candidates,),
            )
            if cur.fetchone() is not None:
                return True
    return False


def process_pending_media_erasures(
    canonical_user_id: str | None = None,
    domain: str | None = None,
) -> dict:
    """Idempotently execute pending/failed media deletions from media_erasure_outbox."""
    conn = _get_connection()
    counts = {"processed": 0, "deleted": 0, "skipped_referenced": 0, "failed": 0}
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            if not _table_exists(cur, "media_erasure_outbox"):
                return counts
            filters = ["status IN ('pending', 'failed')"]
            params: list = []
            if canonical_user_id:
                filters.append("canonical_user_id = %s::uuid")
                params.append(canonical_user_id)
            if domain:
                filters.append("domain = %s")
                params.append(domain)
            cur.execute(
                f"""
                SELECT id, source_bucket, object_path, is_private
                FROM public.media_erasure_outbox
                WHERE {' AND '.join(filters)}
                ORDER BY created_at ASC
                FOR UPDATE SKIP LOCKED
                """,
                params,
            )
            rows = cur.fetchall()
            for row in rows:
                counts["processed"] += 1
                outbox_id = row["id"]
                bucket = row["source_bucket"]
                obj_path = row["object_path"]
                is_private = bool(row["is_private"])
                try:
                    if _is_media_still_referenced(cur, bucket, obj_path):
                        cur.execute(
                            """
                            UPDATE public.media_erasure_outbox
                            SET status = 'skipped_referenced', attempts = attempts + 1, last_error = NULL, updated_at = now()
                            WHERE id = %s::uuid
                            """,
                            (outbox_id,),
                        )
                        counts["skipped_referenced"] += 1
                        continue
                    delete_object(bucket, obj_path, private=is_private)
                    cur.execute(
                        """
                        UPDATE public.media_erasure_outbox
                        SET status = 'deleted', attempts = attempts + 1, last_error = NULL, updated_at = now()
                        WHERE id = %s::uuid
                        """,
                        (outbox_id,),
                    )
                    counts["deleted"] += 1
                except Exception as exc:
                    logger.warning("Media erasure failed for %s/%s: %s", bucket, obj_path, exc)
                    cur.execute(
                        """
                        UPDATE public.media_erasure_outbox
                        SET status = 'failed', attempts = attempts + 1, last_error = %s, updated_at = now()
                        WHERE id = %s::uuid
                        """,
                        (str(exc)[:500], outbox_id),
                    )
                    counts["failed"] += 1
        conn.commit()
        return counts
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


def find_orphaned_media_objects(
    buckets: Iterable[tuple[str, bool]] | None = None,
) -> list[dict]:
    """Read-only scan for storage objects with no remaining DB reference. Never deletes."""
    target_buckets = tuple(buckets) if buckets is not None else _ORPHAN_SCAN_BUCKETS
    referenced: set[tuple[str, str]] = set()
    ref_sources: tuple[tuple[str, str, str, bool], ...] = (
        ("profiles", "avatar_url", "profile-images", False),
        ("nutrition_diary", "image_url", "nutrition-images", False),
        ("ai_inferences", "image_url", "nutrition-images", False),
        ("user_documents", "file_url", "documents", False),
        ("stories", "image_urls", "story-assets", True),
        ("board_configs", "header_bg_image_url", "board-assets", False),
        ("board_posts", "media_urls", "board-assets", True),
        ("snapshots", "image_url", "snapshots", False),
        ("tf_workout_plans", "hero_image_uri", "media", False),
    )
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            for table, col, bucket, _ in ref_sources:
                if not _table_exists(cur, table) or col not in _existing_columns(cur, table):
                    continue
                cur.execute(f'SELECT "{col}" AS val FROM public."{table}" WHERE "{col}" IS NOT NULL')
                for row in cur.fetchall():
                    for ref in _iter_media_values(row.get("val")):
                        extracted = extract_object_path(ref, bucket)
                        if extracted:
                            referenced.add((bucket, extracted))
    finally:
        conn.close()

    orphans: list[dict] = []
    for bucket, is_private in target_buckets:
        for obj_path in list_objects(bucket, private=is_private):
            if (bucket, obj_path) not in referenced:
                orphans.append({
                    "bucket": bucket,
                    "object_path": obj_path,
                    "key": storage_key(bucket, obj_path),
                    "private": is_private,
                })
    return orphans


def _linked_ids(canonical_user_id: str) -> list[str]:
    values = get_linked_user_ids(canonical_user_id)

    result: list[str] = []
    seen: set[str] = set()

    for value in values:
        item = str(value).strip()
        if item and item not in seen:
            seen.add(item)
            result.append(item)

    if canonical_user_id not in seen:
        result.insert(0, canonical_user_id)

    return result


def _table_exists(cur, table: str) -> bool:
    cur.execute(
        """
        SELECT EXISTS (
            SELECT 1
            FROM information_schema.tables
            WHERE table_schema = 'public'
              AND table_name = %s
        ) AS exists_flag
        """,
        (table,),
    )

    row = cur.fetchone()
    return bool(row["exists_flag"])


def _existing_columns(cur, table: str) -> set[str]:
    cur.execute(
        """
        SELECT column_name
        FROM information_schema.columns
        WHERE table_schema = 'public'
          AND table_name = %s
        """,
        (table,),
    )

    return {
        row["column_name"]
        for row in cur.fetchall()
    }


def _count_matches(
    cur,
    table: str,
    columns: Iterable[str],
    linked_ids: list[str],
    identity_type: str = "uuid",
) -> int:
    usable_columns = list(columns)

    if not usable_columns or not linked_ids:
        return 0

    if identity_type == "uuid":
        placeholders = ", ".join(
            ["%s::uuid"] * len(linked_ids)
        )
    else:
        placeholders = ", ".join(
            ["%s"] * len(linked_ids)
        )

    predicates = [
        f'"{column}" IN ({placeholders})'
        for column in usable_columns
    ]

    params: list[str] = []

    for _column in usable_columns:
        params.extend(linked_ids)

    sql = f"""
        SELECT COUNT(*) AS row_count
        FROM public."{table}"
        WHERE {" OR ".join(predicates)}
    """

    cur.execute(sql, params)

    row = cur.fetchone()
    return int(row["row_count"])


def _active_retention_holds(
    cur,
    user_id: str,
) -> list[dict]:
    cur.execute(
        """
        SELECT
            id,
            data_category,
            legal_basis,
            reason,
            retain_until,
            case_reference
        FROM public.account_retention_holds
        WHERE user_id = %s::uuid
          AND active = TRUE
          AND (
              retain_until IS NULL
              OR retain_until >= NOW()
          )
        ORDER BY data_category, created_at
        """,
        (user_id,),
    )

    return [
        dict(row)
        for row in cur.fetchall()
    ]


def build_erasure_preview(user_id: str) -> dict:
    canonical_user_id = _canonical_user_id(user_id)
    linked_ids = _linked_ids(canonical_user_id)

    conn = _get_connection()

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            holds = _active_retention_holds(
                cur,
                canonical_user_id,
            )

            hold_domains = {
                str(item["data_category"]).strip().lower()
                for item in holds
            }

            results = []

            for target in ERASURE_TARGETS:
                if not _table_exists(cur, target.table):
                    results.append({
                        "domain": target.domain,
                        "table": target.table,
                        "action": IGNORE,
                        "reason": "table_missing",
                        "row_count": 0,
                    })
                    continue

                available = _existing_columns(
                    cur,
                    target.table,
                )

                usable_columns = tuple(
                    column
                    for column in target.columns
                    if column in available
                )

                if not usable_columns:
                    results.append({
                        "domain": target.domain,
                        "table": target.table,
                        "action": IGNORE,
                        "reason": "identity_columns_missing",
                        "row_count": 0,
                    })
                    continue

                row_count = _count_matches(
                    cur,
                    target.table,
                    usable_columns,
                    linked_ids,
                    identity_type=target.identity_type,
                )

                action = target.action
                reason = None

                if target.domain.lower() in hold_domains:
                    action = RETAIN
                    reason = "active_retention_hold"

                results.append({
                    "domain": target.domain,
                    "table": target.table,
                    "identity_columns": list(usable_columns),
                    "action": action,
                    "reason": reason,
                    "row_count": row_count,
                })

            return {
                "dry_run": True,
                "canonical_user_id": canonical_user_id,
                "linked_user_ids": linked_ids,
                "retention_holds": holds,
                "targets": results,
            }

    finally:
        conn.close()

def _cognito_pool_id() -> str:
    pool_id = (
        os.environ.get("COGNITO_USER_POOL_ID")
        or ""
    ).strip()

    if not pool_id:
        raise RuntimeError(
            "COGNITO_USER_POOL_ID is not configured"
        )

    return pool_id


def _cognito_region() -> str:
    pool_id = _cognito_pool_id()

    if "_" not in pool_id:
        raise RuntimeError(
            "Invalid Cognito user pool configuration"
        )

    return pool_id.split("_", 1)[0]


def _delete_cognito_identity_for_user(
    cur,
    user_id: str,
) -> None:
    """
    Delete Cognito identity before the local auth mapping is erased.

    UserNotFoundException is treated as success so retries are
    idempotent.
    """
    cur.execute(
        """
        SELECT
            provider_user_id,
            email,
            mobile_no
        FROM public.auth_identities
        WHERE provider = 'cognito'
          AND user_id = %s::uuid
        LIMIT 1
        """,
        (user_id,),
    )

    identity = cur.fetchone()

    if not identity:
        return

    email = str(
        identity.get("email") or ""
    ).strip().lower()

    if not email:
        raise RuntimeError(
            "Cognito identity has no username/email mapping"
        )

    client = boto3.client(
        "cognito-idp",
        region_name=_cognito_region(),
    )

    try:
        client.admin_delete_user(
            UserPoolId=_cognito_pool_id(),
            Username=email,
        )

    except ClientError as exc:
        code = (
            exc.response
            .get("Error", {})
            .get("Code")
        )

        if code != "UserNotFoundException":
            raise

def _scrub_erased_uuids(value, erased_lower: set[str]):
    if isinstance(value, str):
        if value.strip().lower() in erased_lower:
            return "[erased]"
        return value
    if isinstance(value, list):
        return [_scrub_erased_uuids(item, erased_lower) for item in value]
    if isinstance(value, dict):
        return {
            key: _scrub_erased_uuids(item, erased_lower)
            for key, item in value.items()
        }
    return value


def _redact_discovery_audit_identifiers(
    cur,
    identifier_values: Iterable[str],
) -> int:
    """Scrub erased user/alias/content UUIDs from discovery_filter_audit_log JSONB."""
    if not _table_exists(cur, "discovery_filter_audit_log"):
        return 0

    normalized_ids: list[str] = []
    seen: set[str] = set()
    for raw in identifier_values:
        try:
            canonical_hex = str(UUID(str(raw).strip())).lower()
        except (ValueError, TypeError, AttributeError):
            continue
        if canonical_hex not in seen:
            seen.add(canonical_hex)
            normalized_ids.append(canonical_hex)

    if not normalized_ids:
        return 0

    pattern = "(" + "|".join(re.escape(item) for item in normalized_ids) + ")"
    cur.execute(
        """
        SELECT id, old_values, new_values
        FROM public.discovery_filter_audit_log
        WHERE (old_values IS NOT NULL AND old_values::text ~* %s)
           OR (new_values IS NOT NULL AND new_values::text ~* %s)
        FOR UPDATE
        """,
        (pattern, pattern),
    )

    updated = 0
    for row in cur.fetchall():
        old_val = row["old_values"]
        new_val = row["new_values"]
        scrubbed_old = _scrub_erased_uuids(old_val, seen) if old_val is not None else None
        scrubbed_new = _scrub_erased_uuids(new_val, seen) if new_val is not None else None
        if scrubbed_old != old_val or scrubbed_new != new_val:
            cur.execute(
                """
                UPDATE public.discovery_filter_audit_log
                SET old_values = %s::jsonb,
                    new_values = %s::jsonb
                WHERE id = %s::uuid
                """,
                (
                    json.dumps(scrubbed_old) if scrubbed_old is not None else None,
                    json.dumps(scrubbed_new) if scrubbed_new is not None else None,
                    row["id"],
                ),
            )
            updated += cur.rowcount
    return updated


def _erase_seller_registration_applications(
    cur,
    linked_ids: list[str],
    available_cols: set[str],
    hold_domains: set[str],
) -> dict:
    """Erase PII/secrets from seller applications while preserving immutable audit history."""
    if hold_domains & {"support", "commerce", "seller_registration"}:
        return {
            "table": "seller_registration_applications",
            "action": RETAIN,
            "reason": "retention_policy",
            "affected_rows": 0,
        }

    if "erased_at" not in available_cols:
        raise RuntimeError(
            "Migration 20261209_04_seller_reg_app_privacy_erasure.sql must be applied "
            "before erasing seller_registration_applications"
        )

    cur.execute(
        """
        SELECT id::text AS id, status
          FROM public.seller_registration_applications
         WHERE applicant_user_id = ANY(%s::uuid[])
         FOR UPDATE
        """,
        (linked_ids,),
    )
    app_rows = cur.fetchall()
    app_ids = [row["id"] for row in app_rows]

    if app_ids:
        if _table_exists(cur, "seller_registration_application_documents"):
            cur.execute(
                """
                SELECT storage_bucket, storage_object_path
                  FROM public.seller_registration_application_documents
                 WHERE application_id = ANY(%s::uuid[])
                   AND storage_object_path IS NOT NULL
                 FOR UPDATE
                """,
                (app_ids,),
            )
            doc_paths = cur.fetchall()
            if _table_exists(cur, "media_erasure_outbox"):
                for drow in doc_paths:
                    cur.execute(
                        """
                        INSERT INTO public.media_erasure_outbox (
                            canonical_user_id, domain, source_bucket, object_path, is_private, status
                        )
                        VALUES (%s::uuid, 'support', %s, %s, true, 'pending')
                        """,
                        (linked_ids[0], drow["storage_bucket"], drow["storage_object_path"]),
                    )
            cur.execute(
                """
                UPDATE public.seller_registration_application_documents
                   SET status = 'ERASED',
                       is_current = false,
                       applicant_user_id = NULL,
                       storage_object_path = NULL,
                       original_filename = 'erased',
                       erased_at = NOW(),
                       updated_at = NOW()
                 WHERE application_id = ANY(%s::uuid[])
                """,
                (app_ids,),
            )
        if _table_exists(cur, "seller_registration_application_verifications"):
            cur.execute(
                """
                UPDATE public.seller_registration_application_verifications
                   SET notes = NULL,
                       verified_value_sha256 = NULL,
                       reviewed_by = NULL,
                       updated_at = NOW()
                 WHERE application_id = ANY(%s::uuid[])
                """,
                (app_ids,),
            )
        cur.execute(
            """
            DELETE FROM public.seller_registration_application_sensitive_values
             WHERE application_id = ANY(%s::uuid[])
            """,
            (app_ids,),
        )
        cur.execute(
            """
            UPDATE public.seller_registration_applications
               SET applicant_user_id = NULL,
                   answers_json = '{}'::jsonb,
                   completeness_json = '{}'::jsonb,
                   status = CASE
                       WHEN status IN ('DRAFT', 'SUBMITTED', 'UNDER_REVIEW', 'CHANGES_REQUESTED')
                       THEN 'WITHDRAWN'
                       ELSE status
                   END,
                   erased_at = NOW(),
                   updated_at = NOW()
             WHERE id = ANY(%s::uuid[])
            """,
            (app_ids,),
        )
        for row in app_rows:
            old_st = row["status"]
            new_st = (
                "WITHDRAWN"
                if old_st in ("DRAFT", "SUBMITTED", "UNDER_REVIEW", "CHANGES_REQUESTED")
                else old_st
            )
            cur.execute(
                """
                INSERT INTO public.seller_registration_application_audit_log (
                    application_id, actor_user_id, action, old_status, new_status,
                    changed_field_paths, details_json
                )
                VALUES (%s::uuid, NULL, 'ACCOUNT_ERASED', %s, %s, '[]'::jsonb, '{"reason":"account_erasure"}'::jsonb)
                """,
                (row["id"], old_st, new_st),
            )

    if _table_exists(cur, "seller_registration_application_audit_log"):
        cur.execute(
            """
            UPDATE public.seller_registration_application_audit_log
               SET actor_user_id = NULL
             WHERE actor_user_id = ANY(%s::uuid[])
            """,
            (linked_ids,),
        )
    if _table_exists(cur, "seller_registration_verification_history"):
        cur.execute(
            """
            UPDATE public.seller_registration_verification_history
               SET actor_user_id = NULL
             WHERE actor_user_id = ANY(%s::uuid[])
            """,
            (linked_ids,),
        )
    if _table_exists(cur, "seller_registration_approval_snapshots"):
        cur.execute(
            """
            UPDATE public.seller_registration_approval_snapshots
               SET approved_by = NULL
             WHERE approved_by = ANY(%s::uuid[])
            """,
            (linked_ids,),
        )
    if _table_exists(cur, "commerce_seller_members"):
        cur.execute(
            """
            DELETE FROM public.commerce_seller_members
             WHERE user_id = ANY(%s::uuid[])
            """,
            (linked_ids,),
        )
    if _table_exists(cur, "commerce_seller_brands"):
        cur.execute(
            """
            UPDATE public.commerce_seller_brands
               SET approved_by = NULL
             WHERE approved_by = ANY(%s::uuid[])
            """,
            (linked_ids,),
        )

    if not app_ids:
        return {
            "table": "seller_registration_applications",
            "action": ANONYMIZE,
            "affected_rows": 0,
            "reason": "no_matching_rows",
        }
    return {
        "table": "seller_registration_applications",
        "action": ANONYMIZE,
        "affected_rows": len(app_ids),
    }


def execute_erasure_domain(
    user_id: str,
    domain: str,
) -> dict:
    canonical_user_id = _canonical_user_id(user_id)
    linked_ids = _linked_ids(canonical_user_id)

    conn = _get_connection()

    results = []

    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            holds = _active_retention_holds(
                cur,
                canonical_user_id,
            )

            hold_domains = {
                str(item["data_category"]).strip().lower()
                for item in holds
            }

            targets = [
                target
                for target in ERASURE_TARGETS
                if target.domain == domain
            ]

            # Delete the AWS Cognito identity before removing
            # local auth identity mappings.
            #
            # This is intentionally executed before the DB DELETEs.
            # The helper treats UserNotFoundException as success,
            # making retries idempotent.
            if domain == "auth":
                _delete_cognito_identity_for_user(
                    cur,
                    canonical_user_id,
                )
            if not targets:
                return {
                    "domain": domain,
                    "implemented": False,
                    "results": [],
                }

            if domain.lower() not in hold_domains:
                _collect_domain_media_refs(cur, canonical_user_id, linked_ids, domain)
                if domain == "stories" and _table_exists(cur, "stories"):
                    cur.execute(
                        """
                        SELECT id::text AS id
                        FROM public.stories
                        WHERE user_id = ANY(%s::uuid[])
                        """,
                        (linked_ids,),
                    )
                    story_ids = [row["id"] for row in cur.fetchall() if row.get("id")]
                    _redact_discovery_audit_identifiers(cur, [*linked_ids, *story_ids])
                elif domain in {"social_graph", "shared"}:
                    _redact_discovery_audit_identifiers(cur, linked_ids)

            for target in targets:
                if not _table_exists(cur, target.table):
                    results.append({
                        "table": target.table,
                        "action": IGNORE,
                        "reason": "table_missing",
                        "affected_rows": 0,
                    })
                    continue

                available = _existing_columns(
                    cur,
                    target.table,
                )

                identity_columns = tuple(
                    column
                    for column in target.columns
                    if column in available
                )

                if not identity_columns:
                    results.append({
                        "table": target.table,
                        "action": IGNORE,
                        "reason": "identity_columns_missing",
                        "affected_rows": 0,
                    })
                    continue

                action = target.action

                if domain.lower() in hold_domains:
                    action = RETAIN

                if action == RETAIN:
                    results.append({
                        "table": target.table,
                        "action": RETAIN,
                        "reason": "retention_policy",
                        "affected_rows": 0,
                    })
                    continue

                if action == IGNORE:
                    results.append({
                        "table": target.table,
                        "action": IGNORE,
                        "affected_rows": 0,
                    })
                    continue

                placeholders = ", ".join(
                    ["%s::uuid"] * len(linked_ids)
                    if target.identity_type == "uuid"
                    else ["%s"] * len(linked_ids)
                )

                predicates = [
                    f'"{column}" IN ({placeholders})'
                    for column in identity_columns
                ]

                params = []

                for _column in identity_columns:
                    params.extend(linked_ids)

                where_sql = " OR ".join(predicates)

                if action == DELETE:
                    if target.table == "user_identity_links":
                        # Never orphan active challenge_participants rows if auth domain runs out of order.
                        cur.execute(
                            """
                            SELECT COUNT(*) AS row_count
                              FROM public.challenge_participants
                             WHERE user_id = ANY(%s::uuid[])
                            """,
                            (linked_ids,),
                        )
                        if int(cur.fetchone()["row_count"]) > 0:
                            raise RuntimeError(
                                "Cannot erase user_identity_links while challenge_participants rows exist"
                            )

                    if target.table == "challenge_participants":
                        # Official Challenges V2 child tables use ON DELETE RESTRICT against participant_id;
                        # delete non-financial participant logs/progress first (preserving reward/coin ledgers).
                        for child_sql in (
                            """
                            DELETE FROM public.challenge_daily_progress
                             WHERE participant_id IN (
                                 SELECT id FROM public.challenge_participants WHERE user_id = ANY(%s::uuid[])
                             )
                            """,
                            """
                            DELETE FROM public.challenge_activity_logs
                             WHERE participant_id IN (
                                 SELECT id FROM public.challenge_participants WHERE user_id = ANY(%s::uuid[])
                             )
                            """,
                            """
                            DELETE FROM public.challenge_streak_recoveries
                             WHERE participant_id IN (
                                 SELECT id FROM public.challenge_participants WHERE user_id = ANY(%s::uuid[])
                             )
                               AND coin_transaction_id IS NULL
                            """,
                        ):
                            cur.execute(child_sql, (linked_ids,))

                    if (
                        target.table == "profiles"
                        and (hold_domains & {"support", "commerce", "seller_registration"})
                    ):
                        has_hold_dep = False
                        if _table_exists(cur, "seller_registration_applications"):
                            cur.execute(
                                """
                                SELECT 1
                                  FROM public.seller_registration_applications
                                 WHERE applicant_user_id = ANY(%s::uuid[])
                                 LIMIT 1
                                """,
                                (linked_ids,),
                            )
                            has_hold_dep = bool(cur.fetchone())
                        if not has_hold_dep and _table_exists(cur, "commerce_seller_members"):
                            cur.execute(
                                """
                                SELECT 1
                                  FROM public.commerce_seller_members
                                 WHERE user_id = ANY(%s::uuid[])
                                 LIMIT 1
                                """,
                                (linked_ids,),
                            )
                            has_hold_dep = bool(cur.fetchone())
                        if has_hold_dep:
                            results.append({
                                "table": "profiles",
                                "action": RETAIN,
                                "reason": "retention_hold_dependency",
                                "affected_rows": 0,
                            })
                            continue

                    cur.execute(
                        f'''
                        DELETE FROM public."{target.table}"
                        WHERE {where_sql}
                        ''',
                        params,
                    )

                    results.append({
                        "table": target.table,
                        "action": DELETE,
                        "affected_rows": cur.rowcount,
                    })

                    continue

                if target.table == "seller_registration_applications":
                    results.append(
                        _erase_seller_registration_applications(
                            cur,
                            linked_ids,
                            available,
                            hold_domains,
                        )
                    )
                    continue

                if action == ANONYMIZE:
                    matching_rows = _count_matches(
                        cur,
                        target.table,
                        identity_columns,
                        linked_ids,
                        identity_type=target.identity_type,
                    )
                    if matching_rows == 0:
                        results.append({
                            "table": target.table,
                            "action": ANONYMIZE,
                            "affected_rows": 0,
                            "reason": "no_matching_rows",
                        })
                        continue

                    if not target.anonymize_values:
                        raise RuntimeError(
                            f"ANONYMIZE mapping not configured "
                            f"for {target.table}"
                        )

                    usable_values = [
                        (column, value)
                        for column, value in target.anonymize_values
                        if column in available
                    ]

                    if not usable_values:
                        raise RuntimeError(
                            f"No valid anonymization columns "
                            f"for {target.table}"
                        )

                    assignments = ", ".join(
                        f'"{column}" = %s'
                        for column, _value in usable_values
                    )

                    update_params = [
                        value
                        for _column, value in usable_values
                    ]

                    update_params.extend(params)

                    cur.execute(
                        f'''
                        UPDATE public."{target.table}"
                        SET {assignments}
                        WHERE {where_sql}
                        ''',
                        update_params,
                    )

                    results.append({
                        "table": target.table,
                        "action": ANONYMIZE,
                        "affected_rows": cur.rowcount,
                    })
            conn.commit()
            media_cleanup = process_pending_media_erasures(
                canonical_user_id=canonical_user_id,
                domain=domain,
            )

            return {
                "domain": domain,
                "implemented": True,
                "canonical_user_id": canonical_user_id,
                "results": results,
                "media_cleanup": media_cleanup,
            }

    except Exception:
        conn.rollback()
        raise

    finally:
        conn.close()