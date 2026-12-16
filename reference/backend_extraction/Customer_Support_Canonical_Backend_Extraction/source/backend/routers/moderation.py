"""Staged HealthTribe moderation B2 API. Never activate before RDS v5 grants/seeds.

Report targets are resolved server-side; authenticated callers cannot choose an owner.
Unsupported target classes are intentionally rejected until individual resolvers exist.
"""
import os
from uuid import UUID
from fastapi import APIRouter, Depends, HTTPException, Query, Request, Response
from psycopg2.extras import RealDictCursor
from auth_deps import get_current_user
from canonical_identity import resolve_canonical_user_id
from moderation_schemas.moderation import ModerationReportCreate
from repositories.profiles import _get_connection
from repositories import moderation as modrepo
from services import moderation_transactions as transactions
from services.moderation_transactions import ReportIdempotencyConflict
from services.moderation_access import ModerationAccessService

router = APIRouter()


def _enabled():
    if os.getenv("HT_MODERATION_B2_API_ENABLED", "0") != "1":
        raise HTTPException(status_code=503, detail="Moderation API not enabled")


def _uuid(value):
    try:
        return str(UUID(str(value)))
    except (ValueError, TypeError, AttributeError) as exc:
        raise HTTPException(status_code=422, detail="Invalid UUID") from exc


def _canonical(value):
    """Resolve auth UUID to authoritative application UUID."""
    return _uuid(resolve_canonical_user_id(_uuid(value)))


def _subject_for_report(target_type, target_id):
    """Only verified persisted targets; add new types with explicit source adapters."""
    if target_type == "STORY":
        return modrepo.get_story_owner(target_id)
    if target_type == "BOARD_POST":
        return modrepo.get_board_post_owner(target_id)
    if target_type == "SNAPSHOT":
        row = modrepo.get_snapshot_owner_and_scope(target_id)
        return row[0] if row else None
    if target_type == "USER":
        conn = _get_connection()
        try:
            with conn.cursor() as cur:
                cur.execute("SELECT id FROM public.profiles WHERE id=%s::uuid", (target_id,))
                row = cur.fetchone()
                return str(row[0]) if row else None
        finally:
            conn.close()
    raise HTTPException(status_code=422, detail="Report target type is not supported yet")


@router.post("/reports", status_code=201, dependencies=[Depends(_enabled)])
def submit_report(body: ModerationReportCreate, user_id: str = Depends(get_current_user)):
    viewer = _canonical(user_id)
    kind, target = body.target_type.value, _uuid(body.target_id)
    if kind == "USER":
        target = _canonical(target)
    owner = _subject_for_report(kind, target)
    if not owner:
        raise HTTPException(status_code=404, detail="Report target not found")
    if viewer == str(owner):
        raise HTTPException(status_code=400, detail="Self-report prohibited")
    # Privacy must be checked before the intake transaction; do not expose private targets.
    if kind != "USER" and not ModerationAccessService().can_view_content(viewer, kind, target):
        raise HTTPException(status_code=404, detail="Report target not found")
    try:
        result = transactions.record_report(
            reporter_id=viewer, subject_id=_uuid(owner), target_type=kind,
            target_id=target, category_code=body.category_code,
            details=body.details, client_request_id=body.client_request_id)
    except ReportIdempotencyConflict as exc:
        raise HTTPException(status_code=409, detail=str(exc)) from exc
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    return result


@router.get("/reports/me", dependencies=[Depends(_enabled)])
def my_reports(user_id: str = Depends(get_current_user), limit: int = Query(30, ge=1, le=100)):
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute("""SELECT id,target_type,target_id,category_code,status,submitted_at,resolved_at
                FROM public.moderation_reports WHERE reporter_user_id=%s::uuid
                ORDER BY submitted_at DESC LIMIT %s""", (_canonical(user_id), limit))
            return {"items": [dict(r) for r in cur.fetchall()]}
    finally:
        conn.close()


@router.get("/restrictions/me", dependencies=[Depends(_enabled)])
def my_restrictions(user_id: str = Depends(get_current_user)):
    # Existing repository selects only effective, active restrictions.
    return {"items": modrepo.get_active_restrictions(_canonical(user_id))}


@router.get("/strikes/me", dependencies=[Depends(_enabled)])
def my_strikes(user_id: str = Depends(get_current_user)):
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute("""SELECT id,status,reason_code,issued_at,expires_at
                FROM public.moderation_strikes WHERE user_id=%s::uuid
                ORDER BY issued_at DESC LIMIT 100""", (_canonical(user_id),))
            return {"items": [dict(r) for r in cur.fetchall()]}
    finally:
        conn.close()


# Stage B2.2/B2.3: all endpoints share _enabled and verified bearer identity.
from moderation_schemas.moderation import AppealCreate, CaseDecisionRequest, AppealDecisionRequest


def _valid_target_user(cur, target_user_id):
    cur.execute("SELECT 1 FROM public.profiles WHERE id=%s::uuid", (target_user_id,))
    if not cur.fetchone():
        raise HTTPException(status_code=404, detail="User not found")


def _relationship_change(*, actor, target, block, enabled):
    actor, target = _uuid(actor), _uuid(target)

    if actor == target:
        raise HTTPException(status_code=400, detail="Cannot target yourself")

    if block:
        from services.social_relationship_transactions import (
            block_atomic,
            unblock_atomic,
            SocialRelationshipError,
            SocialRelationshipNotFound,
        )

        try:
            if enabled:
                return block_atomic(actor, target)
            return unblock_atomic(actor, target)
        except SocialRelationshipNotFound as exc:
            raise HTTPException(status_code=404, detail=str(exc)) from exc
        except SocialRelationshipError as exc:
            code = 400 if str(exc) == "Cannot target yourself" else 409
            raise HTTPException(status_code=code, detail=str(exc)) from exc

    # Mutes do not use the social transaction helper: canonicalize explicitly.
    actor, target = _canonical(actor), _canonical(target)
    if actor == target:
        raise HTTPException(status_code=400, detail="Cannot mute yourself")
    table = "user_mutes"
    conn = _get_connection()

    try:
        with conn.cursor() as cur:
            _valid_target_user(cur, target)

            if enabled:
                cur.execute(
                    """
                    INSERT INTO public.user_mutes
                        (muter_user_id, muted_user_id)
                    VALUES (%s::uuid, %s::uuid)
                    ON CONFLICT DO NOTHING
                    """,
                    (actor, target),
                )
            else:
                cur.execute(
                    """
                    DELETE FROM public.user_mutes
                    WHERE muter_user_id=%s::uuid
                      AND muted_user_id=%s::uuid
                    """,
                    (actor, target),
                )

        conn.commit()

    except Exception:
        conn.rollback()
        raise

    finally:
        conn.close()

    return {"user_id": target, "active": enabled}


async def _after_relationship_change(request: Request, actor: str, target: str):
    """Evict user and graph projections after committed relationship changes.

    Cache invalidation is advisory; DB authorization must never depend on cache.
    """
    from routers.users import _invalidate_social_projections, _invalidate_user_cache
    actor, target = _canonical(actor), _canonical(target)
    await _invalidate_user_cache(actor)
    await _invalidate_user_cache(target)
    await _invalidate_social_projections(
        request, actor, target,
        relationship_pairs=[(actor, target), (target, actor)],
        privacy_changed=True,
    )


@router.get("/blocks", dependencies=[Depends(_enabled)])
def my_blocks(user_id: str = Depends(get_current_user), limit: int = Query(50, ge=1, le=100), offset: int = Query(0, ge=0)):
    return {"items": modrepo.list_blocks(_canonical(user_id), limit=limit, offset=offset)}


@router.put("/blocks/{target_user_id}", dependencies=[Depends(_enabled)])
async def block_user(request: Request, target_user_id: str, user_id: str = Depends(get_current_user)):
    result = _relationship_change(actor=user_id, target=target_user_id, block=True, enabled=True)
    await _after_relationship_change(request, _uuid(user_id), _uuid(target_user_id))
    return result


@router.delete("/blocks/{target_user_id}", dependencies=[Depends(_enabled)])
async def unblock_user(request: Request, target_user_id: str, user_id: str = Depends(get_current_user)):
    result = _relationship_change(actor=user_id, target=target_user_id, block=True, enabled=False)
    await _after_relationship_change(request, _uuid(user_id), _uuid(target_user_id))
    return result


@router.get("/mutes", dependencies=[Depends(_enabled)])
def my_mutes(user_id: str = Depends(get_current_user), limit: int = Query(50, ge=1, le=100), offset: int = Query(0, ge=0)):
    return {"items": modrepo.list_mutes(_canonical(user_id), limit=limit, offset=offset)}


@router.put("/mutes/{target_user_id}", dependencies=[Depends(_enabled)])
async def mute_user(request: Request, target_user_id: str, user_id: str = Depends(get_current_user)):
    result = _relationship_change(actor=user_id, target=target_user_id, block=False, enabled=True)
    await _after_relationship_change(request, _uuid(user_id), _uuid(target_user_id))
    return result


@router.delete("/mutes/{target_user_id}", dependencies=[Depends(_enabled)])
async def unmute_user(request: Request, target_user_id: str, user_id: str = Depends(get_current_user)):
    result = _relationship_change(actor=user_id, target=target_user_id, block=False, enabled=False)
    await _after_relationship_change(request, _uuid(user_id), _uuid(target_user_id))
    return result


_APPEAL_OWNER_QUERIES = {
    "case_id": "SELECT subject_user_id FROM public.moderation_cases WHERE id=%s::uuid",
    "strike_id": "SELECT user_id FROM public.moderation_strikes WHERE id=%s::uuid",
    "restriction_id": "SELECT user_id FROM public.moderation_restrictions WHERE id=%s::uuid",
    "action_id": "SELECT subject_user_id FROM public.moderation_actions WHERE id=%s::uuid",
}


@router.post("/appeals", status_code=201, dependencies=[Depends(_enabled)])
def submit_appeal(body: AppealCreate, user_id: str = Depends(get_current_user)):
    actor = _canonical(user_id)
    chosen = [(field, getattr(body, field)) for field in _APPEAL_OWNER_QUERIES if getattr(body, field) is not None]
    if len(chosen) != 1:
        raise HTTPException(status_code=422, detail="Exactly one appeal target required")
    field, target = chosen[0]
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(_APPEAL_OWNER_QUERIES[field], (_uuid(target),))
            owned = cur.fetchone()
            if not owned or str(next(iter(owned.values()))) != actor:
                raise HTTPException(status_code=404, detail="Appeal target not found")
            # Serialize submissions per owner/target to prevent duplicate pending appeals.
            cur.execute("SELECT pg_advisory_xact_lock(hashtextextended(%s,0))", (f"appeal:{field}:{target}:{actor}",))
            cur.execute(f"""SELECT id FROM public.moderation_appeals WHERE appellant_user_id=%s::uuid
                AND {field}=%s::uuid AND status IN ('PENDING','UNDER_REVIEW') LIMIT 1""", (actor, target))
            prior = cur.fetchone()
            if prior:
                conn.commit()
                return {"appeal_id": str(prior["id"]), "duplicate": True}
            cur.execute(f"""INSERT INTO public.moderation_appeals(appellant_user_id,{field},appeal_reason)
                VALUES (%s::uuid,%s::uuid,%s) RETURNING id""", (actor, target, body.reason))
            appeal_id = str(cur.fetchone()["id"])
            cur.execute("""INSERT INTO public.moderation_outbox
                (event_type,aggregate_type,aggregate_id,idempotency_key,payload)
                VALUES ('APPEAL_RECEIVED','APPEAL',%s::uuid,%s,%s::jsonb)""",
                (appeal_id, f"appeal-created:{appeal_id}", __import__('json').dumps({"appellant_user_id": actor})))
        conn.commit()
        return {"appeal_id": appeal_id, "duplicate": False}
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


@router.get("/appeals/me", dependencies=[Depends(_enabled)])
def my_appeals(user_id: str = Depends(get_current_user), limit: int = Query(30, ge=1, le=100)):
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute("""SELECT id,status,case_id,strike_id,restriction_id,action_id,created_at,decided_at
                FROM public.moderation_appeals WHERE appellant_user_id=%s::uuid
                ORDER BY created_at DESC LIMIT %s""", (_canonical(user_id), limit))
            return {"items": [dict(row) for row in cur.fetchall()]}
    finally:
        conn.close()


def _require_moderator(user_id: str = Depends(get_current_user)):
    """Only server-side role mappings; deny unknown roles and DB lookup errors."""
    actor = _uuid(user_id)
    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute("""SELECT 1 FROM public.user_roles
                WHERE user_id=%s::uuid AND role::text IN ('admin','moderator') LIMIT 1""", (actor,))
            allowed = cur.fetchone() is not None
    finally:
        conn.close()
    if not allowed:
        raise HTTPException(status_code=403, detail="Moderator role required")
    return actor


# Moderator review queue: server-authorized and bounded. No contact/health
# fields or full report narratives are sent to the triage list.
_CASE_STATUSES = frozenset({
    "OPEN", "PRIORITY", "CRITICAL", "UNDER_REVIEW", "RESOLVED", "CLOSED",
})
_APPEAL_STATUSES = frozenset({
    "PENDING", "UNDER_REVIEW", "APPROVED", "REJECTED", "WITHDRAWN",
})


def _moderator_queue_status(status: str | None, allowed: frozenset[str]) -> str | None:
    if status is None:
        return None
    value = status.strip().upper()
    if value not in allowed:
        raise HTTPException(status_code=422, detail="Unsupported queue status")
    return value


@router.get("/moderator/cases", dependencies=[Depends(_enabled)])
def moderator_list_cases(
    status: str | None = Query(None),
    limit: int = Query(30, ge=1, le=100),
    offset: int = Query(0, ge=0, le=10000),
    moderator_id: str = Depends(_require_moderator),
):
    """Paginated triage queue; authenticated moderator/admin only."""
    status = _moderator_queue_status(status, _CASE_STATUSES)
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """SELECT id, target_type, target_id, subject_user_id,
                          status, priority, updated_at
                   FROM public.moderation_cases
                   WHERE (%s::text IS NULL OR status::text = %s::text)
                   ORDER BY updated_at DESC, id DESC
                   LIMIT %s OFFSET %s""",
                (status, status, limit + 1, offset),
            )
            records = [dict(row) for row in cur.fetchall()]
        has_more = len(records) > limit
        return {
            "items": records[:limit],
            "next_offset": offset + limit if has_more else None,
        }
    finally:
        conn.close()


@router.get("/moderator/appeals", dependencies=[Depends(_enabled)])
def moderator_list_appeals(
    status: str | None = Query(None),
    limit: int = Query(30, ge=1, le=100),
    offset: int = Query(0, ge=0, le=10000),
    moderator_id: str = Depends(_require_moderator),
):
    """Appeal triage queue without private appeal explanations."""
    status = _moderator_queue_status(status, _APPEAL_STATUSES)
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """SELECT id, appellant_user_id, case_id, strike_id,
                          restriction_id, action_id, status, created_at, decided_at
                   FROM public.moderation_appeals
                   WHERE (%s::text IS NULL OR status::text = %s::text)
                   ORDER BY created_at DESC, id DESC
                   LIMIT %s OFFSET %s""",
                (status, status, limit + 1, offset),
            )
            records = [dict(row) for row in cur.fetchall()]
        has_more = len(records) > limit
        return {
            "items": records[:limit],
            "next_offset": offset + limit if has_more else None,
        }
    finally:
        conn.close()


# Moderator detail APIs: separate from public report histories. Decisions use
# these read-only projections only; all writes stay in transactional services.
@router.get("/moderator/cases/{case_id}", dependencies=[Depends(_enabled)])
def moderator_case_detail(
    case_id: str,
    limit: int = Query(30, ge=1, le=50),
    offset: int = Query(0, ge=0, le=10000),
    moderator_id: str = Depends(_require_moderator),
):
    """Case evidence preview; never disclose reporter identity in this response."""
    case_id = _uuid(case_id)
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """SELECT id,target_type,target_id,subject_user_id,status,
                          priority,opened_reason,decision,decision_reason,
                          updated_at,decided_at
                   FROM public.moderation_cases
                   WHERE id=%s::uuid""",
                (case_id,),
            )
            record = cur.fetchone()
            if not record:
                raise HTTPException(status_code=404, detail="Case not found")
            cur.execute(
                """SELECT id,category_code,severity_snapshot,status,
                          LEFT(details,1500) AS details_preview,submitted_at
                   FROM public.moderation_reports
                   WHERE case_id=%s::uuid
                   ORDER BY submitted_at DESC,id DESC
                   LIMIT %s OFFSET %s""",
                (case_id, limit + 1, offset),
            )
            reports = [dict(item) for item in cur.fetchall()]
            has_more = len(reports) > limit
            return {
                "case": dict(record),
                "reports": reports[:limit],
                "next_offset": offset + limit if has_more else None,
            }
    finally:
        conn.close()


# B5: bounded, role-gated source evidence. Story media URLs are signed per
# request, not stored in moderation records, and must originate from the
# recorded story-assets bucket. This is not a general content browsing API.
@router.get("/moderator/cases/{case_id}/evidence", dependencies=[Depends(_enabled)])
def moderator_case_evidence(
    case_id: str,
    response: Response,
    moderator_id: str = Depends(_require_moderator),
):
    """Review reported STORY text/images; never grant public/private-feed access."""
    response.headers["Cache-Control"] = "private, no-store, max-age=0"
    response.headers["Pragma"] = "no-cache"
    response.headers["Referrer-Policy"] = "no-referrer"
    case_id = _uuid(case_id)
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """SELECT id, target_type, target_id
                   FROM public.moderation_cases
                   WHERE id = %s::uuid""",
                (case_id,),
            )
            case = cur.fetchone()
            if not case:
                raise HTTPException(status_code=404, detail="Case not found")
            target_type = str(case["target_type"]).upper()
            if target_type != "STORY":
                # Fail closed for other content models until reviewed adapters
                # (board posts, snapshots) have explicit authorization/tests.
                return {
                    "target_type": target_type,
                    "available": False,
                    "deleted": False,
                    "caption": None,
                    "author_user_id": None,
                    "created_at": None,
                    "audience": None,
                    "media": [],
                    "media_count": 0,
                    "unavailable_media_count": 0,
                    "note": "Content preview for this target type is not implemented yet.",
                }
            cur.execute(
                """SELECT id, user_id, caption, audience, image_urls,
                          created_at, deleted_at
                   FROM public.stories
                   WHERE id = %s::uuid""",
                (str(case["target_id"]),),
            )
            story = cur.fetchone()
    finally:
        conn.close()

    if not story or story.get("deleted_at") is not None:
        return {
            "target_type": "STORY",
            "available": False,
            "deleted": bool(story),
            "caption": None,
            "author_user_id": None,
            "created_at": None,
            "audience": None,
            "media": [],
            "media_count": 0,
            "unavailable_media_count": 0,
            "note": "Story deleted or no longer available. Review preserved report evidence.",
        }

    from storage_service import extract_object_path, presigned_get_url
    from urllib.parse import urlsplit

    references = story.get("image_urls") or []
    if not isinstance(references, (list, tuple)):
        references = []
    # The StoryCreate contract allows at most five images. Bound old data too.
    references = references[:5]
    media = []
    missing = 0
    for reference in references:
        if not isinstance(reference, str) or not reference.strip():
            missing += 1
            continue
        try:
            object_path = extract_object_path(reference.strip(), "story-assets")
            if not object_path or object_path.startswith("/") or ".." in object_path.split("/"):
                missing += 1
                continue
            signed_url = presigned_get_url(
                "story-assets", object_path, private=True, expires_in=120,
            )
            if urlsplit(signed_url).scheme != "https":
                missing += 1
                continue
            media.append({"url": signed_url, "expires_in": 120})
        except Exception:
            # Missing S3 object/credentials must never expose original URL,
            # crash case review, or bypass server-authorized media signing.
            missing += 1

    return {
        "target_type": "STORY",
        "available": True,
        "deleted": False,
        "caption": str(story.get("caption") or "")[:10000],
        "author_user_id": str(story["user_id"]),
        "created_at": story.get("created_at"),
        "audience": story.get("audience"),
        "media": media,
        "media_count": len(references),
        "unavailable_media_count": missing,
        "note": ("Some images cannot be securely previewed." if missing else None),
    }


@router.get("/moderator/appeals/{appeal_id}", dependencies=[Depends(_enabled)])
def moderator_appeal_detail(
    appeal_id: str,
    moderator_id: str = Depends(_require_moderator),
):
    """Read-only, RBAC-gated appeal evidence, without profile contact fields."""
    appeal_id = _uuid(appeal_id)
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                """SELECT id,appellant_user_id,case_id,strike_id,
                          restriction_id,action_id,status,appeal_reason,
                          decision_notes,created_at,decided_at
                   FROM public.moderation_appeals
                   WHERE id=%s::uuid""",
                (appeal_id,),
            )
            record = cur.fetchone()
            if not record:
                raise HTTPException(status_code=404, detail="Appeal not found")
            return {"appeal": dict(record)}
    finally:
        conn.close()


@router.post("/moderator/cases/{case_id}/decide", dependencies=[Depends(_enabled)])
def moderator_decide_case(case_id: str, body: CaseDecisionRequest, moderator_id: str = Depends(_require_moderator)):
    if body.decision.value not in ('CONFIRMED','DISMISSED','NO_ACTION'):
        raise HTTPException(status_code=422, detail="Unsupported decision")
    try:
        return transactions.decide_case(case_id=_uuid(case_id), moderator_id=moderator_id,
                                        decision=body.decision.value, reason=body.reason)
    except ValueError as exc:
        raise HTTPException(status_code=409, detail=str(exc)) from exc


@router.post("/moderator/appeals/{appeal_id}/decide", dependencies=[Depends(_enabled)])
def moderator_decide_appeal(appeal_id: str, body: AppealDecisionRequest, moderator_id: str = Depends(_require_moderator)):
    if not body.notes or len(body.notes.strip()) < 5:
        raise HTTPException(status_code=422, detail="Decision notes must be at least five characters")
    try:
        return transactions.decide_appeal(appeal_id=_uuid(appeal_id), reviewer_id=moderator_id,
                                          approved=body.decision.value == 'APPROVED', reason=body.notes)
    except ValueError as exc:
        raise HTTPException(status_code=409, detail=str(exc)) from exc
